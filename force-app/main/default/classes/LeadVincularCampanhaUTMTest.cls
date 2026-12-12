/**
 * CLICKUP-12798 (ESG Academy, F0-B) — testes do Flow Lead_Vincular_Campanha_Por_UTM
 * e do mapeamento UTM Lead -> Contact no LeadConvertSettings.
 *
 * O Flow e versionado exatamente como esta em producao (record-triggered after-save,
 * so na criacao, filtro UTM_Campaign__c nao vazio, fault path silencioso). Estes testes
 * fixam o comportamento atual com Leads do RT ESG, sem alterar o Flow:
 *  T1 casa UTM com ID externo -> 1 CampaignMember;
 *  T2 UTM sem Campanha -> Lead criado, 0 CampaignMember, sem excecao;
 *  T3 UTM vazio -> 0 CampaignMember;
 *  T4 update de UTM em Lead existente -> nenhum CampaignMember (so dispara na criacao);
 *  T5 200 Leads num insert -> 200 CampaignMember, sem estouro de limite;
 *  T6 caixa diferente entre UTM e ID externo -> comportamento observado registrado;
 *  T7 conversao -> os 6 UTM chegam ao Contact.
 *
 * Access mode explicito: na API 67.0 o Apex roda em user mode por padrao, e os
 * campos de UTM so tem FLS no PS_Marketing_UTM (somente leitura no Lead). O Lead
 * real nasce pelo Web-to-Lead, em contexto de sistema; por isso o DML de Lead e as
 * consultas de verificacao usam SYSTEM_MODE. A Campanha e criada em user mode pela
 * persona de marketing (Marketing User + PS_Marketing_UTM), como na operacao.
 */
@IsTest
private class LeadVincularCampanhaUTMTest {
  private static final String PREFIXO = 'F0B12798';
  private static final String ID_EXTERNO = 'F0B12798-CAMP-ESG';
  private static final String ID_EXTERNO_CAIXA = 'F0B12798-Caixa-Mista';
  private static final Id RT_LEAD_ESG = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName()
    .get('ESG')
    .getRecordTypeId();

  @TestSetup
  static void setup() {
    // Inserir Campaign exige a flag Marketing User no usuario corrente, mesmo em
    // Apex ("DML operation INSERT not allowed on Campaign"). O usuario que roda os
    // testes no deploy pode nao ter a flag, entao a Campanha nasce por um usuario
    // de teste com o mesmo perfil e a flag ligada (papel de quem cadastra o ID).
    User marketing = new User(
      ProfileId = UserInfo.getProfileId(),
      LastName = PREFIXO + ' Marketing',
      Alias = 'f0bmkt',
      Email = 'f0b12798.marketing@exemplo.invalid',
      Username = 'f0b12798.marketing.' + System.currentTimeMillis() + '@exemplo.invalid',
      UserPermissionsMarketingUser = true,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      LanguageLocaleKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8'
    );
    insert as system marketing;
    // O ID Externo da Campanha so tem FLS no PS_Marketing_UTM (versao de producao).
    insert as system new PermissionSetAssignment(
      AssigneeId = marketing.Id,
      PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'PS_Marketing_UTM' WITH SYSTEM_MODE LIMIT 1].Id
    );
    System.runAs(marketing) {
      insert new List<Campaign>{
        new Campaign(Name = PREFIXO + ' Campanha ESG', IsActive = true, ID_Externo_Campanha__c = ID_EXTERNO),
        new Campaign(Name = PREFIXO + ' Campanha Caixa', IsActive = true, ID_Externo_Campanha__c = ID_EXTERNO_CAIXA)
      };
    }
  }

  // ------------------------------------------------------------------ T1

  @IsTest
  static void t1LeadComUtmIgualAoIdExternoViraMembroDaCampanha() {
    Lead l = novoLead(1, ID_EXTERNO);

    Test.startTest();
    insert as system l;
    Test.stopTest();

    List<CampaignMember> membros = [
      SELECT Id, CampaignId
      FROM CampaignMember
      WHERE LeadId = :l.Id
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(1, membros.size(), 'T1: o Lead com UTM igual ao ID externo deve gerar exatamente 1 CampaignMember.');
    Assert.areEqual(campanha(ID_EXTERNO), membros[0].CampaignId, 'T1: o vinculo deve ser com a Campanha do ID externo.');
  }

  // ------------------------------------------------------------------ T2

  @IsTest
  static void t2UtmSemCampanhaCriaLeadSemVinculoESemExcecao() {
    Lead l = novoLead(2, 'F0B12798-NAO-EXISTE');

    Test.startTest();
    Database.SaveResult sr = Database.insert(l, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Assert.isTrue(sr.isSuccess(), 'T2: o Lead deve ser criado mesmo sem Campanha correspondente. Erros: ' + sr.getErrors());
    Assert.areEqual(0, membrosDoLead(l.Id), 'T2: sem Campanha correspondente nao pode haver CampaignMember.');
  }

  // ------------------------------------------------------------------ T3

  @IsTest
  static void t3UtmVazioNaoGeraMembro() {
    Lead l = novoLead(3, null);

    Test.startTest();
    insert as system l;
    Test.stopTest();

    Assert.areEqual(0, membrosDoLead(l.Id), 'T3: Lead sem UTM Campaign nao pode gerar CampaignMember.');
  }

  // ------------------------------------------------------------------ T4

  @IsTest
  static void t4UpdateDeUtmNaoGeraMembro() {
    Lead l = novoLead(4, null);
    insert as system l;

    Test.startTest();
    update as system new Lead(Id = l.Id, UTM_Campaign__c = ID_EXTERNO);
    Test.stopTest();

    Assert.areEqual(
      0,
      membrosDoLead(l.Id),
      'T4: o Flow dispara so na criacao; preencher o UTM depois nao pode gerar CampaignMember.'
    );
  }

  // ------------------------------------------------------------------ T5

  @IsTest
  static void t5DuzentosLeadsNumInsertGeram200Membros() {
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      leads.add(novoLead(1000 + i, ID_EXTERNO));
    }

    Test.startTest();
    insert as system leads;
    Test.stopTest();

    Integer membros = [
      SELECT COUNT()
      FROM CampaignMember
      WHERE CampaignId = :campanha(ID_EXTERNO) AND Lead.LastName LIKE :(PREFIXO + '%')
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(200, membros, 'T5: 200 Leads com o mesmo UTM devem gerar 200 CampaignMember sem erro de limite.');
  }

  // ------------------------------------------------------------------ T6

  /**
   * Comportamento observado: o Get Records do Flow filtra Campaign por
   * ID_Externo_Campanha__c = UTM com operador EqualTo, que vira igualdade de
   * texto em SOQL (insensivel a caixa); o campo tambem e unique com
   * caseSensitive=false. Logo, UTM em caixa diferente CASA com a Campanha.
   */
  @IsTest
  static void t6CaixaDiferenteEntreUtmEIdExternoCasa() {
    Lead l = novoLead(6, ID_EXTERNO_CAIXA.toLowerCase());

    Test.startTest();
    insert as system l;
    Test.stopTest();

    List<CampaignMember> membros = [SELECT CampaignId FROM CampaignMember WHERE LeadId = :l.Id WITH SYSTEM_MODE];
    Assert.areEqual(
      1,
      membros.size(),
      'T6 (observado): UTM "' + l.UTM_Campaign__c + '" casa com o ID externo "' + ID_EXTERNO_CAIXA +
      '" mesmo com caixa diferente (comparacao insensivel a caixa).'
    );
    Assert.areEqual(campanha(ID_EXTERNO_CAIXA), membros[0].CampaignId, 'T6: vinculo com a Campanha de caixa mista.');
  }

  // ------------------------------------------------------------------ T7

  @IsTest
  static void t7ConversaoLevaOsSeisUtmAoContato() {
    Lead l = novoLead(7, 'F0B12798-SEM-CAMPANHA');
    l.UTM_Source__c = 'meta';
    l.UTM_Medium__c = 'cpc';
    l.UTM_Content__c = 'criativo-a';
    l.UTM_Term__c = 'gestao esg';
    l.UTM_Campaign_Name__c = 'Academy Dezembro';
    // CLICKUP-12718 (massa): Lead ESG com e-mail recém-criado fica "in use by
    // workflow" (caminho assíncrono do ESG_Lead_Deduplicar_Entrada, que não roda
    // em teste) e não converte na mesma transação. Nasce em outro RT e passa a
    // ESG por update; o Flow de unificação só age na criação.
    l.RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get('ADV').getRecordTypeId();
    insert as system l;
    update as system new Lead(Id = l.Id, RecordTypeId = RT_LEAD_ESG);

    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(l.Id);
    // CLICKUP-12709: a ESG usa o processo Captacao_ESG, cujo status convertido é Convertido.
    lc.setConvertedStatus('Convertido');
    lc.setDoNotCreateOpportunity(true);

    Test.startTest();
    Database.LeadConvertResult res = Database.convertLead(lc, true, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Assert.isTrue(res.isSuccess(), 'T7: a conversao deve ter sucesso. Erros: ' + res.getErrors());
    Contact c = [
      SELECT UTM_Source__c, UTM_Medium__c, UTM_Campaign__c, UTM_Content__c, UTM_Term__c, UTM_Campaign_Name__c
      FROM Contact
      WHERE Id = :res.getContactId()
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(l.UTM_Source__c, c.UTM_Source__c, 'T7: UTM_Source__c deve ir do Lead ao Contato.');
    Assert.areEqual(l.UTM_Medium__c, c.UTM_Medium__c, 'T7: UTM_Medium__c deve ir do Lead ao Contato.');
    Assert.areEqual(l.UTM_Campaign__c, c.UTM_Campaign__c, 'T7: UTM_Campaign__c deve ir do Lead ao Contato.');
    Assert.areEqual(l.UTM_Content__c, c.UTM_Content__c, 'T7: UTM_Content__c deve ir do Lead ao Contato.');
    Assert.areEqual(l.UTM_Term__c, c.UTM_Term__c, 'T7: UTM_Term__c deve ir do Lead ao Contato.');
    Assert.areEqual(l.UTM_Campaign_Name__c, c.UTM_Campaign_Name__c, 'T7: UTM_Campaign_Name__c deve ir do Lead ao Contato.');
  }

  // ------------------------------------------------------------------ helpers

  private static Lead novoLead(Integer n, String utmCampaign) {
    return new Lead(
      RecordTypeId = RT_LEAD_ESG,
      FirstName = 'Teste',
      LastName = PREFIXO + ' Lead ' + n,
      Company = PREFIXO + ' Empresa ' + n,
      Email = 'f0b12798.lead' + n + '@exemplo.invalid',
      UTM_Campaign__c = utmCampaign
    );
  }

  private static Id campanha(String idExterno) {
    return [SELECT Id FROM Campaign WHERE ID_Externo_Campanha__c = :idExterno WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Integer membrosDoLead(Id leadId) {
    return [SELECT COUNT() FROM CampaignMember WHERE LeadId = :leadId WITH SYSTEM_MODE];
  }
}
