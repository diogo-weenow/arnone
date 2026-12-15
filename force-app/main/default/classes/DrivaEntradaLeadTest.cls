/**
 * CLICKUP-12673 — Entrada de leads do Driva por B.U escolhida.
 *
 * Cobre, ponta a ponta pelo DML do Lead (usuário System Administrator que roda
 * o teste, como o Luiz Leme na integração do Driva):
 * - flow before-save Lead_BeforeCreate_Driva_Entrada: Record Type, fila
 *   Fila_Leads_<sigla>, Unidade de Origem e origem Lista_Outbound; SOL nasce
 *   Aguardando_Enriquecimento, sem vendedor e sem Task "1ª Ligação";
 * - VRs Driva_Exige_BU_Escolhida e BU_Escolhida_Sem_Mapeamento;
 * - as 5 entradas da regra Atribuicao_Leads (useDefaultRule = true) e a
 *   regressão das entradas STE Formulário e SCO inbound;
 * - filtro do SOL_Distribuir_Lead (regressão 9394) e volume de 200 leads.
 *
 * As filas reais Fila_Leads_<sigla> e os Record Types são metadados da org
 * (visíveis sem SeeAllData). Nenhum Id fixo.
 */
@IsTest
private class DrivaEntradaLeadTest {
  private static final String AGUARDANDO = SOLDistribuicaoService.STATUS_AGUARDANDO_ENRIQUECIMENTO;
  private static final String LISTA = 'Lista Teste CLICKUP-12673';
  private static final String MSG_SEM_BU = 'O nome da lista do Driva precisa começar com a B.U: Soluções, Stech, Advogados, Scompany ou ESG (ex.: “Soluções - Indústria SP”).';
  private static Long seqCnpj = 880000000000L;
  private static Integer seq = 0;
  private static String statusCache;

  private static String statusPadrao() {
    if (statusCache == null) {
      statusCache = ImportacaoLeadsTestFactory.statusPadrao();
    }
    return statusCache;
  }

  @TestSetup
  static void semear() {
    ImportacaoLeadsTestFactory.semearSingleton();
  }

  // ---------------------------------------------------------------- helpers

  private static String cnpj() {
    seqCnpj++;
    return ImportacaoLeadsTestFactory.cnpjValido(seqCnpj);
  }

  private static Lead driva(String bu) {
    seq++;
    return new Lead(
      FirstName = 'Driva',
      LastName = 'Lead 12673 ' + seq,
      Company = 'Empresa Driva 12673 ' + seq,
      CNPJ__c = cnpj(),
      BUEscolhida__c = bu,
      NomeLista_Driva__c = LISTA,
      Status = statusPadrao()
    );
  }

  private static Id fila(String developerName) {
    return [
      SELECT Id
      FROM Group
      WHERE Type = 'Queue' AND DeveloperName = :developerName
      LIMIT 1
    ]
    .Id;
  }

  private static Lead ler(Id leadId) {
    return [
      SELECT
        Id,
        OwnerId,
        RecordTypeId,
        RecordType.DeveloperName,
        Unidade_Origem__c,
        LeadSource,
        SOL_Status_Distribuicao__c,
        SCO_Distribuicao__c,
        BUEscolhida__c
      FROM Lead
      WHERE Id = :leadId
    ];
  }

  private static Integer tarefasPrimeiraLigacao(Set<Id> leadIds) {
    return [
      SELECT COUNT()
      FROM Task
      WHERE WhoId IN :leadIds AND Subject = '1ª Ligação'
    ];
  }

  private static void comRegraPadrao(SObject registro) {
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.assignmentRuleHeader.useDefaultRule = true;
    registro.setOptions(dmo);
  }

  private static void assertEntrada(Lead d, String sigla, String rotulo) {
    Assert.areEqual(sigla, d.RecordType.DeveloperName, rotulo + ': Record Type da BU.');
    Assert.areEqual(fila('Fila_Leads_' + sigla), d.OwnerId, rotulo + ': dono é a fila da BU.');
    Assert.areEqual(sigla, d.Unidade_Origem__c, rotulo + ': Unidade de Origem = sigla.');
    Assert.areEqual('Lista_Outbound', d.LeadSource, rotulo + ': origem Lista_Outbound.');
  }

  // ---------------------------------------------------------------- T1

  @IsTest
  static void t01SolucoesNasceAguardandoNaFilaSemTarefa() {
    Lead l = driva('Soluções');

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    assertEntrada(d, 'SOL', 'T1');
    Assert.areEqual(AGUARDANDO, d.SOL_Status_Distribuicao__c, 'T1: SOL nasce aguardando enriquecimento.');
    Assert.areEqual(0, tarefasPrimeiraLigacao(new Set<Id>{ l.Id }), 'T1: sem Task "1ª Ligação".');
    Assert.areEqual(0, [SELECT COUNT() FROM Task WHERE WhoId = :l.Id], 'T1: nenhuma Task.');
  }

  // ---------------------------------------------------------------- T2

  @IsTest
  static void t02DemaisBusVaoParaAFilaDaBu() {
    Map<String, String> siglaPorBu = new Map<String, String>{
      'Stech' => 'STE',
      'Advogados' => 'ADV',
      'Scompany' => 'SCO',
      'ESG Academy' => 'ESG'
    };
    Map<String, Lead> porBu = new Map<String, Lead>();
    for (String bu : siglaPorBu.keySet()) {
      porBu.put(bu, driva(bu));
    }
    // ESG_Lead_Exige_Email (CLICKUP-12709): Lead da ESG Academy exige e-mail.
    porBu.get('ESG Academy').Email = 'driva12673.t02.esg@exemplo.invalid';

    Test.startTest();
    insert porBu.values();
    Test.stopTest();

    for (String bu : siglaPorBu.keySet()) {
      Lead d = ler(porBu.get(bu).Id);
      assertEntrada(d, siglaPorBu.get(bu), 'T2 ' + bu);
      Assert.isNull(d.SOL_Status_Distribuicao__c, 'T2 ' + bu + ': status SOL vazio.');
    }
  }

  // ---------------------------------------------------------------- T3

  @IsTest
  static void t03ScompanyOrigemPagoViraOutboundForaDoRodizio() {
    Lead l = driva('Scompany');
    l.LeadSource = 'Pago';

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    assertEntrada(d, 'SCO', 'T3');
    Assert.areEqual(
      SCODistribuicaoLeadService.RESULTADO_FORA,
      d.SCO_Distribuicao__c,
      'T3: Lista_Outbound fica fora do rodízio SCO.'
    );
  }

  // ---------------------------------------------------------------- T4

  @IsTest
  static void t04UnidadeEnviadaEhSobrescrita() {
    Lead l = driva('Advogados');
    l.Unidade_Origem__c = 'SOL';

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    assertEntrada(d, 'ADV', 'T4');
    Assert.isNull(d.SOL_Status_Distribuicao__c, 'T4: não vira SOL.');
  }

  // ---------------------------------------------------------------- T5

  @IsTest
  static void t05ListaDoDrivaSemBuEhRecusada() {
    Lead l = driva(null);

    Test.startTest();
    Database.SaveResult sr = Database.insert(l, false);
    Test.stopTest();

    Assert.isFalse(sr.isSuccess(), 'T5: lead do Driva sem B.U é recusado.');
    Assert.areEqual(MSG_SEM_BU, sr.getErrors()[0].getMessage(), 'T5: mensagem 5(a).');
    Assert.isTrue(
      new Set<String>(sr.getErrors()[0].getFields()).contains('BUEscolhida__c'),
      'T5: erro no campo B.U escolhida.'
    );
  }

  @IsTest
  static void t05bSemListaESemBuNaoEhAfetado() {
    Lead l = driva(null);
    l.NomeLista_Driva__c = null;
    l.CNPJ__c = null;

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areNotEqual('Lista_Outbound', d.LeadSource, 'T5b: lead comum não recebe a origem do Driva.');
    Assert.isNull(d.SOL_Status_Distribuicao__c, 'T5b: lead comum sem status SOL.');
  }

  // ---------------------------------------------------------------- T6

  @IsTest
  static void t06ValorForaDoPicklistEhRecusadoPelaPlataforma() {
    Lead l = driva('BU Inexistente');

    Test.startTest();
    Database.SaveResult sr = Database.insert(l, false);
    Test.stopTest();

    Assert.isFalse(sr.isSuccess(), 'T6: valor fora do picklist restrito é recusado.');
    Assert.areEqual(
      StatusCode.INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST,
      sr.getErrors()[0].getStatusCode(),
      'T6: recusa da plataforma (picklist restrito).'
    );
  }

  // ---------------------------------------------------------------- T7

  @IsTest
  static void t07AlterarBuDepoisNaoMoveOLead() {
    Lead l = driva('Soluções');
    insert l;
    Lead antes = ler(l.Id);

    Test.startTest();
    update new Lead(Id = l.Id, BUEscolhida__c = 'Advogados');
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Advogados', d.BUEscolhida__c, 'T7: campo alterado.');
    Assert.areEqual(antes.RecordTypeId, d.RecordTypeId, 'T7: Record Type inalterado.');
    Assert.areEqual(antes.OwnerId, d.OwnerId, 'T7: dono inalterado.');
    Assert.areEqual('SOL', d.Unidade_Origem__c, 'T7: unidade inalterada.');
    Assert.areEqual(AGUARDANDO, d.SOL_Status_Distribuicao__c, 'T7: status inalterado.');
  }

  // ---------------------------------------------------------------- T8

  @IsTest
  static void t08LeadSolSemBuContinuaDistribuidoNaCriacao() {
    List<Id> vendedores = ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead l = driva(null);
    l.NomeLista_Driva__c = null;
    l.RecordTypeId = ImportacaoLeadsTestFactory.rt('SOL');

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Distribuido', d.SOL_Status_Distribuicao__c, 'T8: regressão 9394 — distribuído na criação.');
    Assert.isTrue(new Set<Id>(vendedores).contains(d.OwnerId), 'T8: dono é vendedor da fila.');
    Assert.areEqual(1, tarefasPrimeiraLigacao(new Set<Id>{ l.Id }), 'T8: uma Task "1ª Ligação".');
  }

  // ---------------------------------------------------------------- T9

  @IsTest
  static void t09SteFormularioSemBuContinuaNaFilaFria() {
    Lead l = new Lead(
      FirstName = 'Candidato',
      LastName = 'STE 12673',
      Company = 'Candidato STE 12673',
      Unidade_Origem__c = 'STE',
      LeadSource = 'Formulário',
      Status = statusPadrao()
    );
    comRegraPadrao(l);

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual(fila('Fila_STE_Fria'), d.OwnerId, 'T9: STE Formulário segue na Fila_STE_Fria.');
    Assert.areEqual('STE', d.RecordType.DeveloperName, 'T9: Record Type STE.');
    Assert.areEqual('Formulário', d.LeadSource, 'T9: origem preservada.');
  }

  // ---------------------------------------------------------------- T10

  @IsTest
  static void t10DrivaComRegraPadraoContinuaNaFilaComRtCorreto() {
    Lead sol = driva('Soluções');
    Lead sco = driva('Scompany');
    comRegraPadrao(sol);
    comRegraPadrao(sco);

    Test.startTest();
    insert new List<Lead>{ sol, sco };
    Test.stopTest();

    Lead dSol = ler(sol.Id);
    Lead dSco = ler(sco.Id);
    assertEntrada(dSol, 'SOL', 'T10 SOL');
    Assert.areEqual(AGUARDANDO, dSol.SOL_Status_Distribuicao__c, 'T10 SOL: continua aguardando.');
    Assert.areEqual(0, tarefasPrimeiraLigacao(new Set<Id>{ sol.Id }), 'T10 SOL: sem Task.');
    assertEntrada(dSco, 'SCO', 'T10 SCO');
    Assert.areEqual(SCODistribuicaoLeadService.RESULTADO_FORA, dSco.SCO_Distribuicao__c, 'T10 SCO: fora do rodízio.');
  }

  // ---------------------------------------------------------------- T11

  @IsTest
  static void t11ScoInboundSemBuSegueNoRodizioSco() {
    User bdr = new User(
      FirstName = 'BDR',
      LastName = 'Teste 12673',
      Alias = 'bdr12673',
      Email = 'bdr12673@arnone.invalid',
      Username = 'bdr12673.' + Math.abs(Crypto.getRandomInteger()) + '@arnone.driva12673.test.invalid',
      ProfileId = UserInfo.getProfileId(),
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert bdr;
      Group g = new Group(Name = 'Rodizio Teste 12673', DeveloperName = 'SCO_Rodizio_Teste_12673', Type = 'Regular');
      insert g;
      insert new GroupMember(GroupId = g.Id, UserOrGroupId = bdr.Id);
    }
    insert new SOL_Distribuicao_Estado__c(
      Name = SCODistribuicaoLeadService.CHAVE_ESTADO,
      Chave__c = SCODistribuicaoLeadService.CHAVE_ESTADO,
      Ativo__c = true,
      Total_Distribuido__c = 0,
      Inicio_Vigencia__c = System.now().addDays(-1)
    );
    SCORodizioService.grupoOverride = 'SCO_Rodizio_Teste_12673';

    Lead l = new Lead(
      FirstName = 'Inbound',
      LastName = 'SCO 12673',
      Company = 'Empresa Inbound SCO 12673',
      Email = 'inbound12673.' + Math.abs(Crypto.getRandomInteger()) + '@sco12673.invalid',
      Unidade_Origem__c = 'SCO',
      LeadSource = 'Pago',
      Status = statusPadrao()
    );
    comRegraPadrao(l);

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('SCO', d.RecordType.DeveloperName, 'T11: Record Type SCO.');
    Assert.areEqual('Pago', d.LeadSource, 'T11: origem inbound preservada.');
    Assert.areEqual(bdr.Id, d.OwnerId, 'T11: rodízio SCO como hoje.');
    Assert.areEqual(SCODistribuicaoLeadService.RESULTADO_RODIZIO, d.SCO_Distribuicao__c, 'T11: resultado rodízio.');
  }

  // ------------------------------------------- B.U pelo nome da lista (Driva)

  /** Payload como o Driva manda: só nome da lista + CNPJ, sem a B.U. */
  private static Lead soLista(String nomeLista) {
    Lead l = driva(null);
    l.NomeLista_Driva__c = nomeLista;
    return l;
  }

  // T1–T4 na variante só com o nome da lista: prefixos com e sem acento,
  // maiúsculas/minúsculas, espaço nas pontas e grafias alternativas.
  @IsTest
  static void t21NomeDaListaDefineABu() {
    Map<String, String> siglaPorLista = new Map<String, String>{
      'Soluções - Indústria SP' => 'SOL',
      'solucoes - x' => 'SOL',
      '  SOLUÇÕES/Varejo' => 'SOL',
      'Stech - V' => 'STE',
      'S Tech - V2' => 'STE',
      'S.Tech V3' => 'STE',
      'Advogados - W' => 'ADV',
      'Scompany - Y0' => 'SCO',
      'S Company - Y' => 'SCO',
      's.company y2' => 'SCO',
      'ESG - Z' => 'ESG'
    };
    Map<String, String> buPorSigla = new Map<String, String>{
      'SOL' => 'Soluções',
      'STE' => 'Stech',
      'ADV' => 'Advogados',
      'SCO' => 'Scompany',
      'ESG' => 'ESG Academy'
    };
    Map<String, Lead> porLista = new Map<String, Lead>();
    for (String nome : siglaPorLista.keySet()) {
      porLista.put(nome, soLista(nome));
    }
    // ESG_Lead_Exige_Email (CLICKUP-12709): Lead da ESG Academy exige e-mail.
    porLista.get('ESG - Z').Email = 'driva12673.t21.esg@exemplo.invalid';

    Test.startTest();
    insert porLista.values();
    Test.stopTest();

    for (String nome : siglaPorLista.keySet()) {
      String sigla = siglaPorLista.get(nome);
      Lead d = ler(porLista.get(nome).Id);
      assertEntrada(d, sigla, 'T21 "' + nome + '"');
      Assert.areEqual(buPorSigla.get(sigla), d.BUEscolhida__c, 'T21 "' + nome + '": B.U derivada gravada no campo.');
      Assert.areEqual(
        sigla == 'SOL' ? AGUARDANDO : null,
        d.SOL_Status_Distribuicao__c,
        'T21 "' + nome + '": status SOL só para Soluções.'
      );
    }
    Assert.areEqual(
      0,
      tarefasPrimeiraLigacao(new Map<Id, Lead>(porLista.values()).keySet()),
      'T21: nenhuma Task "1ª Ligação".'
    );
  }

  // T3 + T4 na variante só lista: origem e unidade enviadas são sobrescritas.
  @IsTest
  static void t22NomeDaListaSobrescreveOrigemEUnidade() {
    Lead l = soLista('S Company - Indústria');
    l.LeadSource = 'Pago';
    l.Unidade_Origem__c = 'SOL';

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    assertEntrada(d, 'SCO', 'T22');
    Assert.areEqual(SCODistribuicaoLeadService.RESULTADO_FORA, d.SCO_Distribuicao__c, 'T22: fora do rodízio SCO.');
  }

  // B.U no meio do nome (não no início) -> recusado pela VR.
  @IsTest
  static void t23BuNoMeioDoNomeEhRecusada() {
    Test.startTest();
    Database.SaveResult sr = Database.insert(soLista('Lista Indústria Soluções'), false);
    Test.stopTest();

    Assert.isFalse(sr.isSuccess(), 'T23: só prefixo vale; B.U no meio é recusada.');
    Assert.areEqual(MSG_SEM_BU, sr.getErrors()[0].getMessage(), 'T23: mensagem com a convenção de nome.');
  }

  // Nome da lista com uma B.U e campo preenchido com outra -> vale o campo.
  @IsTest
  static void t24CampoPrevaleceSobreONomeDaLista() {
    Lead l = driva('Advogados');
    l.NomeLista_Driva__c = 'Soluções - Indústria SP';

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    assertEntrada(d, 'ADV', 'T24');
    Assert.areEqual('Advogados', d.BUEscolhida__c, 'T24: B.U informada prevalece.');
    Assert.isNull(d.SOL_Status_Distribuicao__c, 'T24: não vira SOL.');
  }

  // Regressão: sem nome de lista e sem B.U, nada muda (mesmo com a regra padrão).
  @IsTest
  static void t25SemListaESemBuNadaMuda() {
    Lead l = driva(null);
    l.NomeLista_Driva__c = null;
    l.CNPJ__c = null;
    l.LeadSource = 'Website';
    comRegraPadrao(l);

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.isNull(d.BUEscolhida__c, 'T25: B.U não é inventada.');
    Assert.areEqual('Website', d.LeadSource, 'T25: origem preservada.');
    Assert.isNull(d.Unidade_Origem__c, 'T25: unidade não é inventada.');
    Assert.isNull(d.SOL_Status_Distribuicao__c, 'T25: sem status SOL.');
  }

  // ---------------------------------------------------------------- acesso

  // Vendedor SOL (PS_SOL_Comercial): lê a B.U escolhida, não edita. Estrutural
  // (describe) e efetivo (update em user mode recusado).
  @IsTest
  static void t20VendedorSolLeMasNaoEditaBuEscolhida() {
    User vendedor = ImportacaoLeadsTestFactory.persona(
      'v12673',
      new List<String>{ ImportacaoLeadsTestFactory.PS_SOL }
    );
    Lead l = driva('Soluções');
    insert l;
    insert new LeadShare(LeadId = l.Id, UserOrGroupId = vendedor.Id, LeadAccessLevel = 'Edit');

    Boolean le;
    Boolean edita;
    Boolean gravou = true;
    Test.startTest();
    System.runAs(vendedor) {
      Schema.DescribeFieldResult f = Schema.SObjectType.Lead.fields.BUEscolhida__c;
      le = f.isAccessible();
      edita = f.isUpdateable();
      try {
        Database.update(new Lead(Id = l.Id, BUEscolhida__c = 'Advogados'), true, AccessLevel.USER_MODE);
      } catch (Exception e) {
        gravou = false;
      }
    }
    Test.stopTest();

    Assert.isTrue(le, 'Vendedor SOL lê a B.U escolhida.');
    Assert.isFalse(edita, 'Vendedor SOL não edita a B.U escolhida.');
    Assert.isFalse(gravou, 'Update em user mode da B.U escolhida é recusado.');
    Assert.areEqual('Soluções', ler(l.Id).BUEscolhida__c, 'Valor intacto.');
  }

  // ---------------------------------------------------------------- T17 (criação)

  @IsTest
  static void t17DuzentosLeadsDrivaSolNascemAguardando() {
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      ls.add(driva('Soluções'));
    }

    Test.startTest();
    insert ls;
    Integer soql = Limits.getQueries();
    Test.stopTest();

    Set<Id> ids = new Map<Id, Lead>(ls).keySet();
    Id filaSol = fila('Fila_Leads_SOL');
    Integer qtdAguardando = 0;
    for (Lead d : [
      SELECT OwnerId, RecordType.DeveloperName, SOL_Status_Distribuicao__c
      FROM Lead
      WHERE Id IN :ids
    ]) {
      if (
        d.OwnerId == filaSol &&
        d.RecordType.DeveloperName == 'SOL' &&
        d.SOL_Status_Distribuicao__c == AGUARDANDO
      ) {
        qtdAguardando++;
      }
    }
    Assert.areEqual(200, qtdAguardando, 'T17: os 200 nascem aguardando na Fila_Leads_SOL.');
    Assert.areEqual(0, tarefasPrimeiraLigacao(ids), 'T17: nenhuma Task.');
    Assert.isTrue(soql < 50, 'T17: SOQL não escala por lead: ' + soql);
  }
}
