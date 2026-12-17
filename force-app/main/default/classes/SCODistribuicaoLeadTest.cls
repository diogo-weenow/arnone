/**
 * CLICKUP-12157 — Rodízio de Leads inbound entre BDRs (S Company).
 * Cobre o Flow SCO_Distribuir_Lead, o SCODistribuicaoLeadInvocable e o
 * SCODistribuicaoLeadService, ponta a ponta pelo DML do Lead.
 *
 * Decisão do PO (substitui o canal de entrada do handoff): todo Lead SCO com
 * origem inbound entra no rodízio, quem quer que o tenha criado.
 *
 * Usa um grupo de teste via override (SCORodizioService.grupoOverride) com os
 * BDRs A < B < C por Id; não depende dos membros reais do SCO_Rodizio_BDR.
 * As asserções filtram sempre pelos campos deste card (dono,
 * SCO_Distribuicao__c e estado SCO_BDR), nunca pelo total de Tasks do Lead.
 */
@IsTest
private class SCODistribuicaoLeadTest {
  private static final String GRUPO_TESTE = 'SCO_Rodizio_Teste_Lead';
  private static final String CHAVE = 'SCO_BDR';
  private static final String PREFIXO = 'sco.rod12157.';
  private static final String DOMINIO = '@arnone.rod12157.test.invalid';

  // ---------------------------------------------------------------- setup

  @TestSetup
  static void setup() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Id perfil = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id;
      Map<String, Id> papeis = new Map<String, Id>();
      for (UserRole r : [
        SELECT Id, DeveloperName
        FROM UserRole
        WHERE DeveloperName IN ('Comercial_SCO', 'Diretoria_SCO', 'Diretoria_Grupo')
      ]) {
        papeis.put(r.DeveloperName, r.Id);
      }
      List<User> us = new List<User>{
        usuario('bdr1', perfil, papeis.get('Comercial_SCO')),
        usuario('bdr2', perfil, papeis.get('Comercial_SCO')),
        usuario('bdr3', perfil, papeis.get('Comercial_SCO')),
        usuario('diretora', perfil, papeis.get('Diretoria_SCO')),
        usuario('marketing', perfil, papeis.get('Diretoria_Grupo'))
      };
      insert us;

      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor', 'PS_Cargo_Gestor')
      ]) {
        ps.put(p.Name, p.Id);
      }
      List<PermissionSetAssignment> psa = new List<PermissionSetAssignment>();
      for (User u : us) {
        psa.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_SCO_Comercial')));
        if (u.Username.startsWith(PREFIXO + 'bdr')) {
          psa.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')));
        }
        if (u.Username.startsWith(PREFIXO + 'diretora')) {
          psa.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_Cargo_Gestor')));
        }
      }
      insert psa;

      Group g = new Group(Name = 'Rodizio Teste Lead', DeveloperName = GRUPO_TESTE, Type = 'Regular');
      insert g;
      List<GroupMember> gms = new List<GroupMember>();
      for (User u : bdrs()) {
        gms.add(new GroupMember(GroupId = g.Id, UserOrGroupId = u.Id));
      }
      insert gms;
    }
  }

  private static User usuario(String apelido, Id perfil, Id papel) {
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'Rod',
      LastName = apelido,
      Alias = ('r' + apelido).left(8),
      Email = apelido + '@arnone.invalid',
      Username = PREFIXO + apelido + '.' + unico + DOMINIO,
      ProfileId = perfil,
      UserRoleId = papel,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  /** BDRs A, B, C em ordem crescente de Id. */
  private static List<User> bdrs() {
    return [
      SELECT Id
      FROM User
      WHERE Username LIKE :(PREFIXO + 'bdr%')
      ORDER BY Id ASC
    ];
  }

  private static User persona(String apelido) {
    return [SELECT Id FROM User WHERE Username LIKE :(PREFIXO + apelido + '.%') LIMIT 1];
  }

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id filaSco() {
    return [SELECT Id FROM Group WHERE DeveloperName = 'Fila_Leads_SCO' AND Type = 'Queue'].Id;
  }

  private static Lead novoLead(String origem, Integer i) {
    return new Lead(
      RecordTypeId = rt('SCO'),
      FirstName = 'Rod',
      LastName = 'Lead 12157 ' + i,
      Company = 'Empresa Rodizio 12157 ' + i,
      Email = 'lead12157.' + i + '.' + Math.abs(Crypto.getRandomInteger()) + '@rod12157.invalid',
      LeadSource = origem,
      Status = 'Novo'
    );
  }

  private static void ponteiro(Id usuarioId, Boolean ativo) {
    insert new SOL_Distribuicao_Estado__c(
      Name = CHAVE,
      Chave__c = CHAVE,
      Ativo__c = ativo,
      Ultimo_Usuario__c = usuarioId,
      Total_Distribuido__c = 0,
      Inicio_Vigencia__c = System.now().addDays(-1)
    );
  }

  private static SOL_Distribuicao_Estado__c estado() {
    List<SOL_Distribuicao_Estado__c> es = [
      SELECT Id, Ultimo_Usuario__c, Total_Distribuido__c, Ativo__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :CHAVE
    ];
    return es.isEmpty() ? null : es[0];
  }

  private static Lead ler(Id leadId) {
    return [SELECT Id, OwnerId, SCO_Distribuicao__c, Status FROM Lead WHERE Id = :leadId];
  }

  private static void usarGrupoTeste() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
  }

  // ---------------------------------------------------------------- cenários

  // T1. Ponteiro = A; Marketing cria Lead "Pago" -> B, "Rodízio".
  @IsTest
  static void t01MarketingPagoVaiParaProximoBdr() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    Lead l = novoLead('Pago', 1);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(b[1].Id, d.OwnerId, 'Ponteiro em A: o próximo é B.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado gravado.');
    Assert.areEqual(b[1].Id, estado().Ultimo_Usuario__c, 'Ponteiro avança para B.');
    Assert.areEqual(1, estado().Total_Distribuido__c, 'Total soma 1.');
  }

  // T2. B removido do grupo e ponteiro = A -> C.
  @IsTest
  static void t02BdrRemovidoEPulado() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    System.runAs(new User(Id = UserInfo.getUserId())) {
      delete [SELECT Id FROM GroupMember WHERE Group.DeveloperName = :GRUPO_TESTE AND UserOrGroupId = :b[1].Id];
    }
    Lead l = novoLead('Pago', 2);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Assert.areEqual(b[2].Id, ler(l.Id).OwnerId, 'B fora do grupo: vai para C.');
  }

  // T3. Grupo vazio -> fila, "Contingência", um e-mail.
  @IsTest
  static void t03GrupoVazioContingenciaComEmail() {
    usarGrupoTeste();
    System.runAs(new User(Id = UserInfo.getUserId())) {
      delete [SELECT Id FROM GroupMember WHERE Group.DeveloperName = :GRUPO_TESTE];
    }
    Lead l = novoLead('Pago', 3);
    Integer emails;

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    emails = Limits.getEmailInvocations();
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(filaSco(), d.OwnerId, 'Sem BDR: fila S Company — Inbound.');
    Assert.areEqual('Contingência', d.SCO_Distribuicao__c, 'Resultado contingência.');
    Assert.areEqual(1, emails, 'Um envio de e-mail por transação para a Diretoria S Company.');
    Assert.isNull(estado().Ultimo_Usuario__c, 'Contingência não move o ponteiro.');
  }

  // T4. Marketing cria "Lista_Outbound" -> dono Marketing, "Fora do rodízio".
  @IsTest
  static void t04OutboundForaDoRodizio() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    User mkt = persona('marketing');
    Lead l = novoLead('Lista_Outbound', 4);

    Test.startTest();
    System.runAs(mkt) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(mkt.Id, d.OwnerId, 'Outbound: dono inalterado.');
    Assert.areEqual('Fora do rodízio', d.SCO_Distribuicao__c, 'Resultado fora do rodízio.');
    Assert.areEqual(b[0].Id, estado().Ultimo_Usuario__c, 'Ponteiro inalterado.');
    Assert.areEqual(0, estado().Total_Distribuido__c, 'Total inalterado.');
  }

  // T4b. "Carteira_Vendedor" também fica fora.
  @IsTest
  static void t04bCarteiraVendedorForaDoRodizio() {
    usarGrupoTeste();
    User a = bdrs()[0];
    Lead l = novoLead('Carteira_Vendedor', 41);

    Test.startTest();
    System.runAs(a) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(a.Id, d.OwnerId, 'Carteira do vendedor: dono inalterado.');
    Assert.areEqual('Fora do rodízio', d.SCO_Distribuicao__c, 'Resultado fora do rodízio.');
    Assert.isNull(estado().Ultimo_Usuario__c, 'Outbound não move o ponteiro.');
    Assert.areEqual(0, estado().Total_Distribuido__c, 'Outbound não soma no total.');
  }

  // T5 (decisão do PO). BDR A cria "Indicacao" -> entra no rodízio (B).
  @IsTest
  static void t05BdrCriaInboundEntraNoRodizio() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    Lead l = novoLead('Indicacao', 5);

    Test.startTest();
    System.runAs(b[0]) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(b[1].Id, d.OwnerId, 'Inbound criado pelo BDR A também vai para o BDR da vez (B).');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado rodízio.');
    Assert.areEqual(b[1].Id, estado().Ultimo_Usuario__c, 'Ponteiro avança.');
  }

  // T6. BDR A cria "Pago" com assignment rule -> BDR do rodízio, não a fila.
  @IsTest
  static void t06BdrComAssignmentRuleTerminaNoRodizio() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    Lead l = novoLead('Pago', 6);
    // A regra de atribuição manda para a fila e a plataforma troca o RT para o
    // padrão da fila (vazio); com Unidade de origem SCO, o
    // Lead_AfterCreate_DefinirUnidade devolve o RT SCO na mesma transação
    // (é o canal real: formulário/integração). Ver pacote do 12157.
    l.Unidade_Origem__c = 'SCO';
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.assignmentRuleHeader.useDefaultRule = true;
    l.setOptions(dmo);

    Test.startTest();
    System.runAs(b[0]) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(b[1].Id, d.OwnerId, 'Rodízio prevalece sobre a fila da assignment rule.');
    Assert.areNotEqual(filaSco(), d.OwnerId, 'Não termina na fila.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado rodízio.');
  }

  // T7. Marketing cria "Pago" com assignment rule -> BDR do rodízio.
  @IsTest
  static void t07MarketingComAssignmentRuleTerminaNoRodizio() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    Lead l = novoLead('Pago', 7);
    // A regra de atribuição manda para a fila e a plataforma troca o RT para o
    // padrão da fila (vazio); com Unidade de origem SCO, o
    // Lead_AfterCreate_DefinirUnidade devolve o RT SCO na mesma transação
    // (é o canal real: formulário/integração). Ver pacote do 12157.
    l.Unidade_Origem__c = 'SCO';
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.assignmentRuleHeader.useDefaultRule = true;
    l.setOptions(dmo);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(b[1].Id, d.OwnerId, 'Depois da regra de atribuição, o rodízio dá a palavra final.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado rodízio.');
  }

  // T8. 200 Leads num insert: 67/67/66, A, B, C... sem repetição consecutiva.
  @IsTest
  static void t08Volume200() {
    usarGrupoTeste();
    List<User> b = bdrs();
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      ls.add(novoLead('Pago', 1000 + i));
    }

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert ls;
    }
    Test.stopTest();

    Map<Id, Lead> porId = new Map<Id, Lead>([SELECT Id, OwnerId, SCO_Distribuicao__c FROM Lead WHERE Id IN :ls]);
    Map<Id, Integer> contagem = new Map<Id, Integer>();
    Id anterior = null;
    for (Integer i = 0; i < ls.size(); i++) {
      Lead d = porId.get(ls[i].Id);
      Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Todos no rodízio.');
      Assert.areEqual(b[Math.mod(i, 3)].Id, d.OwnerId, 'Sequência A, B, C na ordem de criação (posição ' + i + ').');
      Assert.areNotEqual(anterior, d.OwnerId, 'Sem repetição consecutiva.');
      anterior = d.OwnerId;
      contagem.put(d.OwnerId, (contagem.containsKey(d.OwnerId) ? contagem.get(d.OwnerId) : 0) + 1);
    }
    Assert.areEqual(67, contagem.get(b[0].Id), 'A recebe 67.');
    Assert.areEqual(67, contagem.get(b[1].Id), 'B recebe 67.');
    Assert.areEqual(66, contagem.get(b[2].Id), 'C recebe 66.');
    Assert.areEqual(b[1].Id, estado().Ultimo_Usuario__c, 'Ponteiro final no 200º (B).');
    Assert.areEqual(200, estado().Total_Distribuido__c, 'Total = 200.');
  }

  // ---------------------------------------------------------------- Formulário (correção 17/12/2026)

  /** Usuário de integração com o perfil System Administrator (quem grava o Lead do formulário). */
  private static User integracao() {
    User u;
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Id perfil = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id;
      u = usuario('integracao', perfil, null);
      insert u;
    }
    return u;
  }

  // T19. Integração (System Administrator) cria Lead "Formulário" -> B, "Rodízio".
  @IsTest
  static void t19FormularioDaIntegracaoEntraNoRodizio() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    User integ = integracao();
    Lead l = novoLead('Formulário', 19);

    Test.startTest();
    System.runAs(integ) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.isTrue(SCODistribuicaoLeadService.ORIGENS_INBOUND.contains('Formulário'), 'Formulário é origem inbound.');
    Assert.areEqual(b[1].Id, d.OwnerId, 'Formulário vai para o próximo BDR do rodízio (B).');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Formulário: resultado Rodízio.');
    Assert.areNotEqual(integ.Id, d.OwnerId, 'O usuário de integração não fica como dono.');
    Assert.areEqual(1, estado().Total_Distribuido__c, 'Total soma 1.');
  }

  // T20. Integração cria "Lista_Outbound" -> continua "Fora do rodízio", dono inalterado.
  @IsTest
  static void t20OutboundDaIntegracaoContinuaFora() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    User integ = integracao();
    Lead l = novoLead('Lista_Outbound', 20);

    Test.startTest();
    System.runAs(integ) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Fora do rodízio', d.SCO_Distribuicao__c, 'Lista_Outbound continua fora do rodízio.');
    Assert.areEqual(integ.Id, d.OwnerId, 'Outbound: dono inalterado.');
    Assert.areEqual(0, estado().Total_Distribuido__c, 'Total inalterado.');
  }

  // T21. Lote de 200 "Formulário" pela integração: todos no rodízio, sem erro.
  @IsTest
  static void t21Volume200Formulario() {
    usarGrupoTeste();
    List<User> b = bdrs();
    User integ = integracao();
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      ls.add(novoLead('Formulário', 2000 + i));
    }

    Test.startTest();
    List<Database.SaveResult> rs;
    System.runAs(integ) {
      rs = Database.insert(ls, false);
    }
    Test.stopTest();

    for (Database.SaveResult r : rs) {
      Assert.isTrue(r.isSuccess(), 'Lote de 200 sem erro: ' + r.getErrors());
    }
    Set<Id> donos = new Set<Id>{ b[0].Id, b[1].Id, b[2].Id };
    Integer noRodizio = 0;
    for (Lead d : [SELECT OwnerId, SCO_Distribuicao__c FROM Lead WHERE Id IN :ls]) {
      Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Todos os 200 no rodízio.');
      Assert.isTrue(donos.contains(d.OwnerId), 'Dono é um BDR do rodízio.');
      noRodizio++;
    }
    Assert.areEqual(200, noRodizio, '200 Leads distribuídos.');
    Assert.areEqual(200, estado().Total_Distribuido__c, 'Total = 200.');
  }

  // T9. Dois inserts em sequência: o segundo continua do seguinte.
  @IsTest
  static void t09DoisInsertsContinuamARotacao() {
    usarGrupoTeste();
    List<User> b = bdrs();
    List<Lead> lote1 = new List<Lead>{ novoLead('Pago', 91), novoLead('Organico_Site', 92) };
    Lead l3 = novoLead('Evento_Webinar', 93);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert lote1;
      insert l3;
    }
    Test.stopTest();

    Assert.areEqual(b[0].Id, ler(lote1[0].Id).OwnerId, '1º lote: A.');
    Assert.areEqual(b[1].Id, ler(lote1[1].Id).OwnerId, '1º lote: B.');
    Assert.areEqual(b[2].Id, ler(l3.Id).OwnerId, '2º insert começa no seguinte (C).');
  }

  // T10. Membro inativo é pulado.
  @IsTest
  static void t10MembroInativoPulado() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = b[1].Id, IsActive = false);
    }
    Lead l = novoLead('Parceiro', 10);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Assert.areEqual(b[2].Id, ler(l.Id).OwnerId, 'B inativo é pulado: C.');
  }

  // T11. Lead de outra BU alterado para SCO -> distribuído uma vez.
  @IsTest
  static void t11MudancaDeRecordTypeDistribuiUmaVez() {
    usarGrupoTeste();
    List<User> b = bdrs();
    Lead l = novoLead('Pago', 11);
    l.RecordTypeId = rt('ADV');
    insert l;
    Assert.isNull(ler(l.Id).SCO_Distribuicao__c, 'Lead ADV não é distribuído.');

    Test.startTest();
    update new Lead(Id = l.Id, RecordTypeId = rt('SCO'));
    update new Lead(Id = l.Id, FirstName = 'Rod editado');
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(b[0].Id, d.OwnerId, 'Distribuído ao passar para SCO.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado rodízio.');
    Assert.areEqual(1, estado().Total_Distribuido__c, 'Distribuído uma única vez.');
  }

  // T12. Lead já distribuído com Status alterado -> nada muda.
  @IsTest
  static void t12JaDistribuidoNaoReprocessa() {
    usarGrupoTeste();
    Lead l = novoLead('Pago', 12);
    System.runAs(persona('marketing')) {
      insert l;
    }
    Lead antes = ler(l.Id);
    SOL_Distribuicao_Estado__c eAntes = estado();

    Test.startTest();
    update new Lead(Id = l.Id, Status = 'Em contato');
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(antes.OwnerId, d.OwnerId, 'Dono inalterado.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado inalterado.');
    Assert.areEqual(eAntes.Ultimo_Usuario__c, estado().Ultimo_Usuario__c, 'Ponteiro inalterado.');
    Assert.areEqual(eAntes.Total_Distribuido__c, estado().Total_Distribuido__c, 'Total inalterado.');
  }

  // T13. Lead SOL -> SCO_Distribuicao__c vazio e estado SCO_BDR intocado.
  @IsTest
  static void t13LeadSolIgnorado() {
    usarGrupoTeste();
    Lead l = novoLead('Pago', 13);
    l.RecordTypeId = rt('SOL');
    // VR da Arnone Soluções exige CNPJ (dígitos verificadores válidos).
    l.CNPJ__c = '11222333000181';

    Test.startTest();
    insert l;
    Test.stopTest();

    Assert.isNull(ler(l.Id).SCO_Distribuicao__c, 'Lead SOL não recebe resultado.');
    Assert.isNull(estado(), 'Estado SCO_BDR intocado (nem criado).');
  }

  // T14. Estado inativo -> "Contingência".
  @IsTest
  static void t14EstadoInativoContingencia() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, false);
    Lead l = novoLead('Pago', 14);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Contingência', d.SCO_Distribuicao__c, 'Kill-switch: contingência.');
    Assert.areEqual(filaSco(), d.OwnerId, 'Fila S Company — Inbound.');
    Assert.areEqual(b[0].Id, estado().Ultimo_Usuario__c, 'Ponteiro intocado.');
  }

  // T15. Grupo inexistente -> "Contingência", Lead salvo sem exceção.
  @IsTest
  static void t15GrupoInexistenteContingencia() {
    SCORodizioService.grupoOverride = 'Grupo_Inexistente_12157';
    Lead l = novoLead('Pago', 15);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Contingência', d.SCO_Distribuicao__c, 'Grupo inexistente: contingência.');
    Assert.areEqual(filaSco(), d.OwnerId, 'Fila S Company — Inbound.');
  }

  // T16. Lead anterior à vigência, com o campo vazio, editado -> nada muda.
  @IsTest
  static void t16LeadAnteriorAVigenciaNaoDistribui() {
    usarGrupoTeste();
    List<User> b = bdrs();
    User mkt = persona('marketing');
    // Vigência no futuro: todo Lead criado agora é "anterior" a ela.
    insert new SOL_Distribuicao_Estado__c(
      Name = CHAVE,
      Chave__c = CHAVE,
      Ativo__c = true,
      Ultimo_Usuario__c = b[0].Id,
      Total_Distribuido__c = 7,
      Inicio_Vigencia__c = System.now().addDays(1)
    );
    Lead l = novoLead('Pago', 16);
    l.OwnerId = mkt.Id;
    insert l;
    Assert.isNull(ler(l.Id).SCO_Distribuicao__c, 'Criado antes da vigência: não distribui nem na criação.');

    Test.startTest();
    update new Lead(Id = l.Id, Status = 'Em contato');
    update new Lead(Id = l.Id, FirstName = 'Rod editado');
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.isNull(d.SCO_Distribuicao__c, 'Lead antigo editado: campo continua vazio.');
    Assert.areEqual(mkt.Id, d.OwnerId, 'Dono inalterado.');
    Assert.areEqual(b[0].Id, estado().Ultimo_Usuario__c, 'Ponteiro intacto.');
    Assert.areEqual(7, estado().Total_Distribuido__c, 'Total intacto.');
  }

  // T16b. Lead com CreatedDate retroativo (Test.setCreatedDate) editado -> nada muda.
  @IsTest
  static void t16bCreatedDateRetroativoNaoDistribui() {
    usarGrupoTeste();
    User mkt = persona('marketing');
    Lead l = novoLead('Lista_Outbound', 161);
    insert l;
    // Simula Lead histórico: criado há 30 dias, ainda sem resultado.
    Test.setCreatedDate(l.Id, System.now().addDays(-30));
    update new Lead(Id = l.Id, SCO_Distribuicao__c = null, OwnerId = mkt.Id, LeadSource = 'Pago');
    SOL_Distribuicao_Estado__c eAntes = estado();

    Test.startTest();
    update new Lead(Id = l.Id, Status = 'Em contato');
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.isNull(d.SCO_Distribuicao__c, 'Lead histórico não é reinterpretado.');
    Assert.areEqual(mkt.Id, d.OwnerId, 'Dono inalterado.');
    Assert.areEqual(eAntes.Total_Distribuido__c, estado().Total_Distribuido__c, 'Total inalterado.');
  }

  // T17. "Pago" com OwnerId explícito de um BDR fora do grupo -> rodízio.
  @IsTest
  static void t17DonoExplicitoForaDoGrupoVaiParaRodizio() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    User foraDoGrupo = persona('diretora');
    Lead l = novoLead('Pago', 17);
    l.OwnerId = foraDoGrupo.Id;

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(b[1].Id, d.OwnerId, 'Dono explícito não segura o Lead inbound: vai para o BDR da vez.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado rodízio.');
  }

  // T18. Estado sem vigência -> a primeira chamada grava a vigência e distribui.
  @IsTest
  static void t18EstadoSemVigenciaGravaEDistribui() {
    usarGrupoTeste();
    List<User> b = bdrs();
    insert new SOL_Distribuicao_Estado__c(Name = CHAVE, Chave__c = CHAVE, Ativo__c = true, Total_Distribuido__c = 0);
    Lead l = novoLead('Pago', 18);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    SOL_Distribuicao_Estado__c e = [
      SELECT Inicio_Vigencia__c, Ultimo_Usuario__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :CHAVE
    ];
    Assert.isNotNull(e.Inicio_Vigencia__c, 'Vigência gravada na primeira chamada.');
    Assert.isTrue(e.Inicio_Vigencia__c <= System.now(), 'Vigência no passado (agora - 1 min).');
    Lead d = ler(l.Id);
    Assert.areEqual(b[0].Id, d.OwnerId, 'Lead da própria transação distribuído.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Resultado rodízio.');
  }

  // Erro inesperado -> fila e "Contingência" (best-effort), sem exceção.
  @IsTest
  static void erroInesperadoVaiParaContingencia() {
    usarGrupoTeste();
    List<User> b = bdrs();
    ponteiro(b[0].Id, true);
    SCODistribuicaoLeadService.forcarErro = true;
    Lead l = novoLead('Pago', 17);

    Test.startTest();
    System.runAs(persona('marketing')) {
      insert l;
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Contingência', d.SCO_Distribuicao__c, 'Erro: contingência.');
    Assert.areEqual(filaSco(), d.OwnerId, 'Erro: fila S Company — Inbound.');
    Assert.areEqual(b[0].Id, estado().Ultimo_Usuario__c, 'Rollback: o ponteiro não avança.');
  }

  // Invocable direto: entradas nulas/duplicadas não falham.
  @IsTest
  static void invocableToleraEntradasVazias() {
    SCODistribuicaoLeadInvocable.distribuir(null);
    SCODistribuicaoLeadInvocable.distribuir(new List<SCODistribuicaoLeadInvocable.Entrada>{ new SCODistribuicaoLeadInvocable.Entrada() });
    SCODistribuicaoLeadService.distribuir(new List<Id>());
    Assert.isNull(estado(), 'Nada processado, nenhum estado criado.');
  }

  // Acesso da persona: o comercial lê o campo, mas não edita.
  @IsTest
  static void comercialLeMasNaoEditaOCampo() {
    System.runAs(bdrs()[0]) {
      Schema.DescribeFieldResult f = Lead.SCO_Distribuicao__c.getDescribe();
      Assert.isTrue(f.isAccessible(), 'PS_SCO_Comercial dá leitura.');
      Assert.isFalse(f.isUpdateable(), 'Somente leitura para o comercial.');
    }
  }
}
