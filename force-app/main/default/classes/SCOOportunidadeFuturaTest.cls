/**
 * CLICKUP-12166 (US-18) — Retomada futura: nova Oportunidade vinculada (S Company).
 *
 * Cobre:
 * - as VRs SCO_Proxima_Rodada_So_Timing_Concorr e SCO_Proxima_Rodada_Futura;
 * - o subflow SCO_Oportunidade_Criar_Futura, chamado por Flow.Interview e, no
 *   volume, por Invocable.Action (uma chamada com várias invocações, como o
 *   caminho agendado faz em lote). O caminho agendado de
 *   SCO_Oportunidade_Futura_Agendar não roda em Apex: aqui se prova só a
 *   condição de entrada;
 * - o flow before-save SCO_Oportunidade_Futura_Desmarca;
 * - a FLS do PS_SCO_Comercial nos campos novos (persona Executivo).
 *
 * API 67.0: Apex roda em user context. Preparo de dados em `as system`,
 * verificações em WITH SYSTEM_MODE; acesso do Executivo com System.runAs +
 * describe/USER_MODE.
 */
@IsTest
private class SCOOportunidadeFuturaTest {
  private static final String SUBFLOW = 'SCO_Oportunidade_Criar_Futura';
  private static final String TIPO_ABORDAGEM = 'Abordagem de próxima rodada';
  private static final String ASSUNTO_ABORDAGEM = 'Abordar cliente — próxima rodada';
  private static final String SUFIXO = ' — próxima rodada';
  private static final String PERDIDO = 'Perdido';
  private static final String FATO = 'Perdido para concorrência';
  private static final String CONCORRENCIA = 'Concorrência';
  private static final String TIMING = 'Timing ou prioridade do cliente';
  private static final String PRECO = 'Preço';
  private static final String CONTA = 'Conta SCO12166';
  private static final String MSG_MOTIVO = 'A próxima rodada só se aplica a perdas por timing ou concorrência.';
  private static final String MSG_FUTURA = 'A data da próxima rodada deve ser futura.';
  private static Id contaCache;
  private static Map<String, User> usuariosCache = new Map<String, User>();

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
      Map<String, Id> papeis = new Map<String, Id>();
      for (UserRole r : [SELECT Id, DeveloperName FROM UserRole WHERE DeveloperName IN ('Comercial_SCO', 'Diretoria_SCO')]) {
        papeis.put(r.DeveloperName, r.Id);
      }
      Assert.areEqual(2, papeis.size(), 'Papéis Comercial_SCO e Diretoria_SCO precisam existir.');
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User exec = usuario('Executivo', 'sco166e', unico, padrao.Id, papeis.get('Comercial_SCO'));
      User execConta = usuario('ExecConta', 'sco166c', unico, padrao.Id, papeis.get('Comercial_SCO'));
      User dir = usuario('Diretora', 'sco166d', unico, padrao.Id, papeis.get('Diretoria_SCO'));
      insert as system new List<User>{ exec, execConta, dir };
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')]) {
        for (User u : new List<User>{ exec, execConta, dir }) {
          psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id));
        }
      }
      Assert.areEqual(6, psas.size(), 'PS_SCO_Comercial e PS_Cargo_Vendedor precisam existir.');
      insert as system psas;
    }
    insert as system new Account(Name = CONTA);
  }

  // ============================================================ helpers

  private static User usuario(String sobrenome, String alias, String unico, Id perfil, Id papel) {
    return new User(
      FirstName = 'SCO12166',
      LastName = sobrenome,
      CommunityNickname = (alias + unico).left(40),
      Alias = alias,
      Email = alias + '@arnone.invalid',
      Username = alias + unico + '@arnone.futura12166.test.invalid',
      ProfileId = perfil,
      UserRoleId = papel,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User pessoa(String sobrenome) {
    if (!usuariosCache.containsKey(sobrenome)) {
      usuariosCache.put(
        sobrenome,
        [SELECT Id FROM User WHERE FirstName = 'SCO12166' AND LastName = :sobrenome WITH SYSTEM_MODE LIMIT 1]
      );
    }
    return usuariosCache.get(sobrenome);
  }

  private static User executivo() {
    return pessoa('Executivo');
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id contaId() {
    if (contaCache == null) {
      contaCache = [SELECT Id FROM Account WHERE Name = :CONTA WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return contaCache;
  }

  /** Oportunidade SCO perdida (fato e motivo válidos), sem inserir. */
  private static Opportunity novaPerdida(String nome, String motivo, Date proximaRodada) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = nome,
      AccountId = contaId(),
      CloseDate = Date.today(),
      StageName = PERDIDO,
      SCO_Fato_Gerador_Perda__c = FATO,
      SCO_Motivo_Perda__c = motivo,
      SCO_Data_Proxima_Rodada__c = proximaRodada,
      LeadSource = 'Web',
      OwnerId = executivo().Id
    );
  }

  private static Opportunity perdida(String nome, Date proximaRodada) {
    Opportunity o = novaPerdida(nome, CONCORRENCIA, proximaRodada);
    insert as system o;
    return o;
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        Name,
        StageName,
        AccountId,
        OwnerId,
        CloseDate,
        LeadSource,
        RecordType.DeveloperName,
        SCO_Data_Proxima_Rodada__c,
        SCO_Oportunidade_Futura_Gerada__c,
        SCO_Oportunidade_Origem__c,
        SCO_Oportunidade_Futura__c,
        SCO_Motivo_Perda__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static List<Opportunity> futuras(Id origemId) {
    return [SELECT Id, OwnerId FROM Opportunity WHERE SCO_Oportunidade_Origem__c = :origemId WITH SYSTEM_MODE];
  }

  private static List<Task> abordagens(Id oppId) {
    return [
      SELECT Id, Subject, OwnerId, ActivityDate, WhatId, SCO_Tipo_Tarefa__c, SCO_Prazo__c
      FROM Task
      WHERE WhatId = :oppId AND SCO_Tipo_Tarefa__c = :TIPO_ABORDAGEM
      WITH SYSTEM_MODE
    ];
  }

  private static void criarFutura(Id oppId) {
    Flow.Interview fi = Flow.Interview.createInterview(SUBFLOW, new Map<String, Object>{ 'recordId' => String.valueOf(oppId) });
    fi.start();
  }

  /** Prazo esperado: 9 horas úteis a partir da origem (mesma ação que o subflow usa). */
  private static SCOPrazoHorasUteisInvocable.Saida prazo(Datetime origem) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = origem;
    e.horas = 9;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0];
  }

  private static String erro(Database.SaveResult r) {
    return r.isSuccess() ? null : r.getErrors()[0].getMessage();
  }

  private static void desativar(Id userId) {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update as system new User(Id = userId, IsActive = false);
    }
  }

  // ============================================================ VRs

  /** T1. Perdida por Concorrência com próxima rodada em +200 dias salva; o controle continua vazio. Timing também vale. */
  @IsTest
  static void t01PerdaConcorrenciaSalva() {
    Opportunity o = novaPerdida('Opp SCO12166 T1', CONCORRENCIA, Date.today().addDays(200));
    Opportunity t = novaPerdida('Opp SCO12166 T1 timing', TIMING, Date.today().addDays(200));

    Test.startTest();
    String r1 = erro(Database.insert(o, false, AccessLevel.SYSTEM_MODE));
    String r2 = erro(Database.insert(t, false, AccessLevel.SYSTEM_MODE));
    Test.stopTest();

    Assert.isNull(r1, 'T1: Concorrência com data futura salva.');
    Assert.isNull(r2, 'T1: Timing com data futura salva.');
    Opportunity depois = ler(o.Id);
    Assert.areEqual(Date.today().addDays(200), depois.SCO_Data_Proxima_Rodada__c, 'T1: data gravada.');
    Assert.isNull(depois.SCO_Oportunidade_Futura_Gerada__c, 'T1: nada criado agora (caminho agendado).');
    Assert.areEqual(0, futuras(o.Id).size(), 'T1: nenhuma Oportunidade futura no save.');
  }

  /** T2. Perdida por Preço com a data -> bloqueio; fora de Perdido -> bloqueio; apagar a data é permitido. */
  @IsTest
  static void t02MotivoNaoElegivelBloqueia() {
    Opportunity preco = novaPerdida('Opp SCO12166 T2', PRECO, null);
    insert as system preco;
    Opportunity aberta = new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'Opp SCO12166 T2 aberta',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Oportunidade',
      OwnerId = executivo().Id
    );
    insert as system aberta;
    Opportunity ok = perdida('Opp SCO12166 T2 ok', Date.today().addDays(90));

    Test.startTest();
    String rPreco = erro(
      Database.update(new Opportunity(Id = preco.Id, SCO_Data_Proxima_Rodada__c = Date.today().addDays(90)), false, AccessLevel.SYSTEM_MODE)
    );
    String rAberta = erro(
      Database.update(new Opportunity(Id = aberta.Id, SCO_Data_Proxima_Rodada__c = Date.today().addDays(90)), false, AccessLevel.SYSTEM_MODE)
    );
    String rApagar = erro(Database.update(new Opportunity(Id = ok.Id, SCO_Data_Proxima_Rodada__c = null), false, AccessLevel.SYSTEM_MODE));
    Test.stopTest();

    Assert.areEqual(MSG_MOTIVO, rPreco, 'T2: Preço bloqueia.');
    Assert.areEqual(MSG_MOTIVO, rAberta, 'T2: fora de Perdido bloqueia.');
    Assert.isNull(rApagar, 'T2: apagar a data é permitido.');
    Assert.isNull(ler(preco.Id).SCO_Data_Proxima_Rodada__c, 'T2: data não gravada.');
  }

  /** T3. Data passada ou hoje -> bloqueio; amanhã salva (limiar). */
  @IsTest
  static void t03DataPassadaBloqueia() {
    Test.startTest();
    String passada = erro(Database.insert(novaPerdida('Opp SCO12166 T3a', CONCORRENCIA, Date.today().addDays(-1)), false, AccessLevel.SYSTEM_MODE));
    String hoje = erro(Database.insert(novaPerdida('Opp SCO12166 T3b', CONCORRENCIA, Date.today()), false, AccessLevel.SYSTEM_MODE));
    String amanha = erro(Database.insert(novaPerdida('Opp SCO12166 T3c', CONCORRENCIA, Date.today().addDays(1)), false, AccessLevel.SYSTEM_MODE));
    Test.stopTest();

    Assert.areEqual(MSG_FUTURA, passada, 'T3: data passada bloqueia.');
    Assert.areEqual(MSG_FUTURA, hoje, 'T3: hoje bloqueia.');
    Assert.isNull(amanha, 'T3: amanhã salva.');
  }

  // ============================================================ subflow

  /** T4 + T5. Subflow com perdida válida: nova Oportunidade, tarefa de 1 dia útil, controle preenchido. 2ª chamada não cria nada. */
  @IsTest
  static void t04CriaFuturaEUmaVez() {
    Date rodada = Date.today().addDays(30);
    Opportunity o = perdida('Opp SCO12166 T4', rodada);

    Test.startTest();
    Datetime inicio = Datetime.now();
    criarFutura(o.Id);
    criarFutura(o.Id);
    Datetime fim = Datetime.now();
    Test.stopTest();

    List<Opportunity> novas = futuras(o.Id);
    Assert.areEqual(1, novas.size(), 'T5: uma única Oportunidade futura.');
    Opportunity nova = ler(novas[0].Id);
    Assert.areEqual('SCO', nova.RecordType.DeveloperName, 'T4: RT SCO.');
    Assert.areEqual('Opp SCO12166 T4' + SUFIXO, nova.Name, 'T4: nome.');
    Assert.areEqual('Oportunidade', nova.StageName, 'T4: etapa Oportunidade.');
    Assert.isTrue(nova.SCO_Oportunidade_Futura__c, 'T4: marcada como futura.');
    Assert.areEqual(o.Id, nova.SCO_Oportunidade_Origem__c, 'T4: origem = a perdida.');
    Assert.areEqual(rodada, nova.CloseDate, 'T4: CloseDate = próxima rodada.');
    Assert.areEqual(executivo().Id, nova.OwnerId, 'T4: dono = dono da perdida.');
    Assert.areEqual(contaId(), nova.AccountId, 'T4: mesma Conta.');
    Assert.areEqual('Web', nova.LeadSource, 'T4: mesma origem do lead.');

    List<Task> ts = abordagens(nova.Id);
    Assert.areEqual(1, ts.size(), 'T4/T5: uma tarefa de abordagem.');
    Assert.areEqual(ASSUNTO_ABORDAGEM, ts[0].Subject, 'T4: assunto.');
    Assert.areEqual(executivo().Id, ts[0].OwnerId, 'T4: tarefa para o dono da nova.');
    Assert.isNotNull(ts[0].SCO_Prazo__c, 'T4: prazo em horas úteis gravado.');
    SCOPrazoHorasUteisInvocable.Saida antes = prazo(inicio);
    SCOPrazoHorasUteisInvocable.Saida depoisPrazo = prazo(fim);
    Assert.isTrue(
      ts[0].SCO_Prazo__c >= antes.prazo && ts[0].SCO_Prazo__c <= depoisPrazo.prazo,
      'T4: prazo = agora + 9h úteis: ' + ts[0].SCO_Prazo__c + ' entre ' + antes.prazo + ' e ' + depoisPrazo.prazo
    );
    Assert.isTrue(
      ts[0].ActivityDate >= antes.dataVencimento && ts[0].ActivityDate <= depoisPrazo.dataVencimento,
      'T4: ActivityDate = dataVencimento do prazo.'
    );

    Opportunity depois = ler(o.Id);
    Assert.areEqual(nova.Id, depois.SCO_Oportunidade_Futura_Gerada__c, 'T4: controle preenchido na perdida.');
    Assert.areEqual(PERDIDO, depois.StageName, 'T4: a perdida continua perdida.');
    Assert.areEqual(CONCORRENCIA, depois.SCO_Motivo_Perda__c, 'T4: motivo intacto.');
  }

  /** T6. Dono inativo -> Executivo da Conta; Executivo vazio -> Diretoria SCO (primeiro ativo por Id). */
  @IsTest
  static void t06EscolhaDoDono() {
    Opportunity comExec = perdida('Opp SCO12166 T6a', Date.today().addDays(30));
    Account semExec = new Account(Name = 'Conta SCO12166 sem executivo');
    insert as system semExec;
    Opportunity semExecOpp = novaPerdida('Opp SCO12166 T6b', CONCORRENCIA, Date.today().addDays(30));
    semExecOpp.AccountId = semExec.Id;
    insert as system semExecOpp;
    update as system new Account(Id = contaId(), SCO_Executivo__c = pessoa('ExecConta').Id);
    desativar(executivo().Id);
    Id esperadoDiretoria = [
      SELECT Id
      FROM User
      WHERE IsActive = TRUE AND UserRole.DeveloperName = 'Diretoria_SCO'
      WITH SYSTEM_MODE
      ORDER BY Id
      LIMIT 1
    ]
    .Id;

    Test.startTest();
    criarFutura(comExec.Id);
    criarFutura(semExecOpp.Id);
    Test.stopTest();

    List<Opportunity> a = futuras(comExec.Id);
    List<Opportunity> b = futuras(semExecOpp.Id);
    Assert.areEqual(1, a.size(), 'T6: criada com o Executivo da Conta.');
    Assert.areEqual(pessoa('ExecConta').Id, a[0].OwnerId, 'T6: dono = Executivo da Conta.');
    Assert.areEqual(pessoa('ExecConta').Id, abordagens(a[0].Id)[0].OwnerId, 'T6: tarefa para o Executivo da Conta.');
    Assert.areEqual(1, b.size(), 'T6: criada com a Diretoria.');
    Assert.areEqual(esperadoDiretoria, b[0].OwnerId, 'T6: dono = primeiro usuário ativo da Diretoria SCO.');
  }

  /** T6b. Executivo da Conta também inativo -> Diretoria SCO. */
  @IsTest
  static void t06bExecutivoInativoVaiParaDiretoria() {
    Opportunity o = perdida('Opp SCO12166 T6c', Date.today().addDays(30));
    update as system new Account(Id = contaId(), SCO_Executivo__c = pessoa('ExecConta').Id);
    desativar(executivo().Id);
    desativar(pessoa('ExecConta').Id);

    Test.startTest();
    criarFutura(o.Id);
    Test.stopTest();

    List<Opportunity> n = futuras(o.Id);
    Assert.areEqual(1, n.size(), 'T6b: criada.');
    Assert.areNotEqual(executivo().Id, n[0].OwnerId, 'T6b: nunca o dono inativo.');
    Assert.areNotEqual(pessoa('ExecConta').Id, n[0].OwnerId, 'T6b: nunca o Executivo inativo.');
    Assert.areEqual(
      'Diretoria_SCO',
      [SELECT UserRole.DeveloperName FROM User WHERE Id = :n[0].OwnerId WITH SYSTEM_MODE].UserRole.DeveloperName,
      'T6b: dono é da Diretoria SCO.'
    );
  }

  /**
   * T6c. Ninguém ativo (dono, Executivo da Conta e Diretoria): não cria e o controle fica vazio.
   * Se a org tiver outro usuário ativo na Diretoria SCO, ele vira o dono (regra T6).
   */
  @IsTest
  static void t06cSemDonoNaoCria() {
    Opportunity o = perdida('Opp SCO12166 T6d', Date.today().addDays(30));
    desativar(executivo().Id);
    desativar(pessoa('Diretora').Id);
    Integer outrasDiretorias = [
      SELECT COUNT()
      FROM User
      WHERE IsActive = TRUE AND UserRole.DeveloperName = 'Diretoria_SCO'
      WITH SYSTEM_MODE
    ];

    Test.startTest();
    criarFutura(o.Id);
    Test.stopTest();

    if (outrasDiretorias == 0) {
      Assert.areEqual(0, futuras(o.Id).size(), 'T6c: sem dono possível, nada é criado.');
      Assert.isNull(ler(o.Id).SCO_Oportunidade_Futura_Gerada__c, 'T6c: controle vazio.');
    } else {
      Assert.areEqual(1, futuras(o.Id).size(), 'T6c: outra Diretora ativa assume.');
    }
  }

  /** T7. Perdida com contatos: copia o primário (com papel). Sem primário: o primeiro. Sem contato: nova sem contato. */
  @IsTest
  static void t07CopiaContato() {
    List<Contact> cs = new List<Contact>{
      new Contact(LastName = 'SCO12166 Um', AccountId = contaId()),
      new Contact(LastName = 'SCO12166 Dois', AccountId = contaId())
    };
    insert as system cs;
    Opportunity comPrimario = perdida('Opp SCO12166 T7a', Date.today().addDays(30));
    Opportunity semPrimario = perdida('Opp SCO12166 T7b', Date.today().addDays(30));
    Opportunity semContato = perdida('Opp SCO12166 T7c', Date.today().addDays(30));
    insert as system new List<OpportunityContactRole>{
      new OpportunityContactRole(OpportunityId = comPrimario.Id, ContactId = cs[0].Id, Role = 'Influencer', IsPrimary = false),
      new OpportunityContactRole(OpportunityId = comPrimario.Id, ContactId = cs[1].Id, Role = 'Decision Maker', IsPrimary = true)
    };
    insert as system new OpportunityContactRole(OpportunityId = semPrimario.Id, ContactId = cs[0].Id, Role = 'Evaluator', IsPrimary = false);

    Test.startTest();
    criarFutura(comPrimario.Id);
    criarFutura(semPrimario.Id);
    criarFutura(semContato.Id);
    Test.stopTest();

    Id novaA = futuras(comPrimario.Id)[0].Id;
    Id novaB = futuras(semPrimario.Id)[0].Id;
    Id novaC = futuras(semContato.Id)[0].Id;
    List<OpportunityContactRole> a = [SELECT ContactId, Role, IsPrimary FROM OpportunityContactRole WHERE OpportunityId = :novaA WITH SYSTEM_MODE];
    List<OpportunityContactRole> b = [SELECT ContactId, Role, IsPrimary FROM OpportunityContactRole WHERE OpportunityId = :novaB WITH SYSTEM_MODE];
    Assert.areEqual(1, a.size(), 'T7: um contato copiado.');
    Assert.areEqual(cs[1].Id, a[0].ContactId, 'T7: o primário.');
    Assert.areEqual('Decision Maker', a[0].Role, 'T7: mesmo papel.');
    Assert.isTrue(a[0].IsPrimary, 'T7: continua primário.');
    Assert.areEqual(1, b.size(), 'T7: sem primário, copia um contato.');
    Assert.areEqual(cs[0].Id, b[0].ContactId, 'T7: o primeiro contato.');
    Assert.areEqual('Evaluator', b[0].Role, 'T7: mesmo papel.');
    Assert.areEqual(0, [SELECT COUNT() FROM OpportunityContactRole WHERE OpportunityId = :novaC WITH SYSTEM_MODE], 'T7: sem contato, nova sem contato.');
    Assert.areEqual(1, abordagens(novaC).size(), 'T7: sem contato, a tarefa é criada mesmo assim.');
  }

  // ============================================================ desmarcação, controle, outra BU, volume

  /** T8. Nova Oportunidade em "Proposta em Emissão" -> futura = false. Outra etapa mantém a marca. */
  @IsTest
  static void t08DesmarcaNaEmissao() {
    Opportunity o = perdida('Opp SCO12166 T8', Date.today().addDays(30));
    criarFutura(o.Id);
    Id nova = futuras(o.Id)[0].Id;

    Test.startTest();
    update as system new Opportunity(Id = nova, Description = 'edição sem mudar etapa');
    Boolean aposEdicao = ler(nova).SCO_Oportunidade_Futura__c;
    update as system new Opportunity(Id = nova, StageName = 'Proposta em Emissão');
    Test.stopTest();

    Assert.isTrue(aposEdicao, 'T8: edição sem mudar a etapa mantém a marca.');
    Assert.isFalse(ler(nova).SCO_Oportunidade_Futura__c, 'T8: Proposta em Emissão desmarca.');
  }

  /** T9. Controle preenchido e data alterada: nenhuma nova criação, e a perdida fora da condição de entrada do agendamento. */
  @IsTest
  static void t09ControlePreenchidoNaoRecria() {
    Opportunity o = perdida('Opp SCO12166 T9', Date.today().addDays(30));
    criarFutura(o.Id);

    Test.startTest();
    update as system new Opportunity(Id = o.Id, SCO_Data_Proxima_Rodada__c = Date.today().addDays(120));
    criarFutura(o.Id);
    Test.stopTest();

    Assert.areEqual(1, futuras(o.Id).size(), 'T9: nada novo criado.');
    Opportunity depois = ler(o.Id);
    Assert.areEqual(Date.today().addDays(120), depois.SCO_Data_Proxima_Rodada__c, 'T9: a data pode ser alterada.');
    Assert.isNotNull(depois.SCO_Oportunidade_Futura_Gerada__c, 'T9: controle preenchido tira a perdida da condição do agendamento.');
  }

  /** T10. Oportunidade SOL: nem VR nem criação. */
  @IsTest
  static void t10OutraBuIgnorada() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL SCO12166',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico'
    );
    insert as system sol;

    Test.startTest();
    String r = erro(
      Database.update(new Opportunity(Id = sol.Id, SCO_Data_Proxima_Rodada__c = Date.today().addDays(5)), false, AccessLevel.SYSTEM_MODE)
    );
    criarFutura(sol.Id);
    Test.stopTest();

    Assert.isNull(r, 'T10: VR da S Company não vale para SOL.');
    Assert.areEqual(0, futuras(sol.Id).size(), 'T10: SOL não gera Oportunidade futura.');
    Assert.isNull(ler(sol.Id).SCO_Oportunidade_Futura_Gerada__c, 'T10: SOL sem controle.');
  }

  /** T11. Volume: subflow com 100 perdidas numa só chamada em lote -> 100 futuras, 100 tarefas, sem erro de limite. */
  @IsTest
  static void t11Volume100() {
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 100; i++) {
      opps.add(novaPerdida('Opp SCO12166 volume ' + i, CONCORRENCIA, Date.today().addDays(30)));
    }
    insert as system opps;
    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();

    Test.startTest();
    Invocable.Action acao = Invocable.Action.createCustomAction('flow', SUBFLOW);
    acao.setInvocationParameter('recordId', String.valueOf(opps[0].Id));
    for (Integer i = 1; i < opps.size(); i++) {
      acao.addInvocation().setInvocationParameter('recordId', String.valueOf(opps[i].Id));
    }
    List<Invocable.Action.Result> rs = acao.invoke();
    Integer soql = Limits.getQueries();
    Integer dml = Limits.getDmlStatements();
    Test.stopTest();

    Integer falhas = 0;
    String primeiraFalha;
    for (Invocable.Action.Result r : rs) {
      if (!r.isSuccess()) {
        falhas++;
        primeiraFalha = primeiraFalha == null ? String.valueOf(r.getErrors()) : primeiraFalha;
      }
    }
    Assert.areEqual(100, rs.size(), 'T11: 100 invocações.');
    Assert.areEqual(0, falhas, 'T11: nenhuma falha: ' + primeiraFalha);
    Assert.areEqual(100, [SELECT COUNT() FROM Opportunity WHERE SCO_Oportunidade_Origem__c IN :ids WITH SYSTEM_MODE], 'T11: 100 futuras.');
    Assert.areEqual(
      100,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :ids AND SCO_Oportunidade_Futura_Gerada__c != NULL WITH SYSTEM_MODE],
      'T11: 100 controles preenchidos.'
    );
    Assert.areEqual(
      100,
      [SELECT COUNT() FROM Task WHERE What.Type = 'Opportunity' AND SCO_Tipo_Tarefa__c = :TIPO_ABORDAGEM AND WhatId IN (SELECT Id FROM Opportunity WHERE SCO_Oportunidade_Origem__c IN :ids) WITH SYSTEM_MODE],
      'T11: 100 tarefas de abordagem.'
    );
    Assert.isTrue(soql < Limits.getLimitQueries(), 'T11: sem estouro de SOQL: ' + soql);
    Assert.isTrue(dml < Limits.getLimitDmlStatements(), 'T11: sem estouro de DML: ' + dml);
  }

  // ============================================================ persona e condição do agendamento

  /** T12. Persona: o Executivo edita a data da próxima rodada e só lê os outros 3 campos. */
  @IsTest
  static void t12AcessoDoExecutivo() {
    Opportunity o = perdida('Opp SCO12166 T12', Date.today().addDays(30));
    Map<String, Boolean> le = new Map<String, Boolean>();
    Map<String, Boolean> edita = new Map<String, Boolean>();
    String editarData;
    String editarControle;
    Test.startTest();
    System.runAs(executivo()) {
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Opportunity.fields.getMap();
      for (String f : new List<String>{
        'SCO_Data_Proxima_Rodada__c',
        'SCO_Oportunidade_Origem__c',
        'SCO_Oportunidade_Futura_Gerada__c',
        'SCO_Oportunidade_Futura__c'
      }) {
        Schema.DescribeFieldResult d = campos.get(f).getDescribe();
        le.put(f, d.isAccessible());
        edita.put(f, d.isUpdateable());
      }
      editarData = erro(
        Database.update(new Opportunity(Id = o.Id, SCO_Data_Proxima_Rodada__c = Date.today().addDays(45)), false, AccessLevel.USER_MODE)
      );
      try {
        editarControle = erro(Database.update(new Opportunity(Id = o.Id, SCO_Oportunidade_Futura__c = true), false, AccessLevel.USER_MODE));
      } catch (Exception e) {
        editarControle = e.getTypeName() + ': ' + e.getMessage();
      }
    }
    Test.stopTest();

    for (String f : le.keySet()) {
      Assert.isTrue(le.get(f), 'T12: ' + f + ' legível.');
    }
    Assert.isTrue(edita.get('SCO_Data_Proxima_Rodada__c'), 'T12: data da próxima rodada editável.');
    Assert.isFalse(edita.get('SCO_Oportunidade_Origem__c'), 'T12: origem somente leitura.');
    Assert.isFalse(edita.get('SCO_Oportunidade_Futura_Gerada__c'), 'T12: futura gerada somente leitura.');
    Assert.isFalse(edita.get('SCO_Oportunidade_Futura__c'), 'T12: marcação somente leitura.');
    Assert.isNull(editarData, 'T12: o Executivo grava a data em USER_MODE.');
    Assert.isNotNull(editarControle, 'T12: o Executivo não grava a marcação em USER_MODE.');
    Assert.isFalse(ler(o.Id).SCO_Oportunidade_Futura__c, 'T12: marcação intacta.');
  }

  /** T13. Perdida elegível atende à condição de entrada do SCO_Oportunidade_Futura_Agendar (RT, etapa, data e controle vazio). */
  @IsTest
  static void t13CondicaoAgendamento() {
    Opportunity o = perdida('Opp SCO12166 T13', Date.today().addDays(200));
    Test.startTest();
    Opportunity depois = ler(o.Id);
    Test.stopTest();
    Assert.areEqual('SCO', depois.RecordType.DeveloperName, 'T13: RT SCO.');
    Assert.areEqual(PERDIDO, depois.StageName, 'T13: etapa.');
    Assert.isNotNull(depois.SCO_Data_Proxima_Rodada__c, 'T13: time source do caminho 60 dias antes.');
    Assert.isNull(depois.SCO_Oportunidade_Futura_Gerada__c, 'T13: controle vazio.');
  }
}
