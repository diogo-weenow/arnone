/**
 * CLICKUP-12165 (US-17) — Automações da Proposta Pausada da Oportunidade S Company.
 *
 * Cobre:
 * - o flow before-save SCO_Oportunidade_Pausa_Datas (data de entrada e dias em pausa);
 * - a VR SCO_Pausa_Limite_12_Meses;
 * - o subflow SCO_Oportunidade_Criar_Tarefa_Retomada, chamado por Flow.Interview:
 *   os caminhos agendados de SCO_Oportunidade_Pausa_Agendamentos não rodam em Apex
 *   (aqui se prova só a condição de entrada);
 * - o tipo PAUSA_11_MESES do SCONotificacaoEmailService;
 * - a FLS de leitura do PS_SCO_Comercial nos campos novos.
 *
 * API 67.0: Apex roda em user context. Preparo de dados em `as system`,
 * verificações em WITH SYSTEM_MODE; acesso do Executivo provado com
 * System.runAs + describe/USER_MODE.
 */
@IsTest
private class SCOPropostaPausadaTest {
  private static final String SUBFLOW = 'SCO_Oportunidade_Criar_Tarefa_Retomada';
  private static final String TIPO_RETOMADA = 'Retomada de proposta';
  private static final String PAUSADA = 'Proposta Pausada';
  private static final String EMITIDA = 'Proposta Emitida';
  private static final String MOTIVO = 'Aguardando budget do cliente';
  private static final String CONTA = 'Conta SCO12165';
  private static final String MSG_LIMITE = 'O limite de 12 meses em pausa foi atingido: retome ou encerre a oportunidade.';
  private static final String ASSUNTO_AVISO = 'S Company — Pausa perto do limite: ';
  private static Id contaCache;
  private static User executivoCache;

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
      User exec = usuario('Executivo', 'sco165e', unico, padrao.Id, papeis.get('Comercial_SCO'));
      User dir = usuario('Diretora', 'sco165d', unico, padrao.Id, papeis.get('Diretoria_SCO'));
      insert as system new List<User>{ exec, dir };
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')]) {
        psas.add(new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = ps.Id));
        psas.add(new PermissionSetAssignment(AssigneeId = dir.Id, PermissionSetId = ps.Id));
      }
      Assert.areEqual(4, psas.size(), 'PS_SCO_Comercial e PS_Cargo_Vendedor precisam existir.');
      insert as system psas;
    }
    insert as system new Account(Name = CONTA);
  }

  // ============================================================ helpers

  private static User usuario(String sobrenome, String alias, String unico, Id perfil, Id papel) {
    return new User(
      FirstName = 'SCO12165',
      LastName = sobrenome,
      CommunityNickname = (alias + unico).left(40),
      Alias = alias,
      Email = alias + '@arnone.invalid',
      Username = alias + unico + '@arnone.pausa12165.test.invalid',
      ProfileId = perfil,
      UserRoleId = papel,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User executivo() {
    if (executivoCache == null) {
      executivoCache = [SELECT Id FROM User WHERE FirstName = 'SCO12165' AND LastName = 'Executivo' WITH SYSTEM_MODE LIMIT 1];
    }
    return executivoCache;
  }

  private static User diretora() {
    return [SELECT Id FROM User WHERE FirstName = 'SCO12165' AND LastName = 'Diretora' WITH SYSTEM_MODE LIMIT 1];
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /** Uma consulta por transação (o fixture de volume monta 200 Oportunidades). */
  private static Id contaId() {
    if (contaCache == null) {
      contaCache = [SELECT Id FROM Account WHERE Name = :CONTA WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return contaCache;
  }

  private static Opportunity novaEmitida(String nome) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = nome,
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = EMITIDA,
      OwnerId = executivo().Id
    );
  }

  private static Opportunity emitida(String nome) {
    Opportunity o = novaEmitida(nome);
    insert as system o;
    return o;
  }

  private static Opportunity pausa(Id oppId, Date retomada) {
    return new Opportunity(Id = oppId, StageName = PAUSADA, SCO_Motivo_Pausa__c = MOTIVO, SCO_Data_Prevista_Retomada__c = retomada);
  }

  private static Opportunity pausada(String nome, Date retomada) {
    Opportunity o = emitida(nome);
    update as system pausa(o.Id, retomada);
    return o;
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT Id, StageName, SCO_Data_Entrada_Pausa__c, SCO_Dias_Em_Pausa__c, SCO_Data_Prevista_Retomada__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static List<Task> retomadas(Id oppId) {
    return [
      SELECT Id, Subject, OwnerId, ActivityDate, WhatId, Status, SCO_Tipo_Tarefa__c
      FROM Task
      WHERE WhatId = :oppId AND SCO_Tipo_Tarefa__c = :TIPO_RETOMADA
      WITH SYSTEM_MODE
    ];
  }

  private static void criarTarefa(Id oppId) {
    Flow.Interview fi = Flow.Interview.createInterview(SUBFLOW, new Map<String, Object>{ 'recordId' => String.valueOf(oppId) });
    fi.start();
  }

  private static Integer mensagens(Id destinatario, String assunto) {
    Integer n = 0;
    for (Messaging.SingleEmailMessage m : SCONotificacaoEmailService.mensagensMontadas) {
      if (m.getTargetObjectId() == destinatario && m.getSubject() == assunto) {
        n++;
      }
    }
    return n;
  }

  private static String erro(Database.SaveResult r) {
    return r.isSuccess() ? null : r.getErrors()[0].getMessage();
  }

  // ============================================================ datas da pausa

  /** T1. "Proposta Emitida" -> "Proposta Pausada": data de entrada = hoje; dias em pausa intocado. */
  @IsTest
  static void t01EntradaGravaData() {
    Opportunity o = emitida('Opp SCO12165 T1');

    Test.startTest();
    update as system pausa(o.Id, Date.today().addDays(10));
    Test.stopTest();

    Opportunity depois = ler(o.Id);
    Assert.areEqual(PAUSADA, depois.StageName, 'T1: pausada.');
    Assert.areEqual(Date.today(), depois.SCO_Data_Entrada_Pausa__c, 'T1: data de entrada = hoje.');
    Assert.isNull(depois.SCO_Dias_Em_Pausa__c, 'T1: dias em pausa só muda na saída.');
  }

  /** T2. Saída após 30 dias -> 30; nova pausa de 10 dias e saída -> 40 (acumula). */
  @IsTest
  static void t02DiasEmPausaAcumula() {
    Opportunity o = pausada('Opp SCO12165 T2', Date.today().addDays(10));
    update as system new Opportunity(Id = o.Id, SCO_Data_Entrada_Pausa__c = Date.today().addDays(-30));

    Test.startTest();
    update as system new Opportunity(Id = o.Id, StageName = EMITIDA);
    Assert.areEqual(30, ler(o.Id).SCO_Dias_Em_Pausa__c, 'T2: primeira pausa de 30 dias.');

    update as system pausa(o.Id, Date.today().addDays(5));
    Assert.areEqual(Date.today(), ler(o.Id).SCO_Data_Entrada_Pausa__c, 'T2: nova entrada = hoje.');
    update as system new Opportunity(Id = o.Id, SCO_Data_Entrada_Pausa__c = Date.today().addDays(-10));
    update as system new Opportunity(Id = o.Id, StageName = EMITIDA);
    Test.stopTest();

    Assert.areEqual(40, ler(o.Id).SCO_Dias_Em_Pausa__c, 'T2: 30 + 10 = 40.');
  }

  // ============================================================ tarefa Retomar proposta

  /** T3. Subflow com a Oportunidade pausada: 1 tarefa para o dono, vencendo na retomada; 2ª chamada não duplica. */
  @IsTest
  static void t03TarefaRetomadaIdempotente() {
    Date retomada = Date.today().addDays(7);
    Opportunity o = pausada('Opp SCO12165 T3', retomada);

    Test.startTest();
    criarTarefa(o.Id);
    criarTarefa(o.Id);
    Test.stopTest();

    List<Task> ts = retomadas(o.Id);
    Assert.areEqual(1, ts.size(), 'T3: uma tarefa por período de pausa.');
    Assert.areEqual('Retomar proposta', ts[0].Subject, 'T3: assunto.');
    Assert.areEqual(executivo().Id, ts[0].OwnerId, 'T3: dono da Oportunidade.');
    Assert.areEqual(retomada, ts[0].ActivityDate, 'T3: vence na data prevista de retomada.');
    Assert.areEqual(o.Id, ts[0].WhatId, 'T3: ligada à Oportunidade.');
  }

  /** T4. Dono inativo: a tarefa vai para o primeiro usuário ativo da Diretoria SCO (ordem de Id). */
  @IsTest
  static void t04DonoInativoVaiParaDiretoria() {
    Opportunity o = pausada('Opp SCO12165 T4', Date.today().addDays(7));
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update as system new User(Id = executivo().Id, IsActive = false);
    }
    Id esperado = [
      SELECT Id
      FROM User
      WHERE IsActive = TRUE AND UserRole.DeveloperName = 'Diretoria_SCO'
      WITH SYSTEM_MODE
      ORDER BY Id
      LIMIT 1
    ]
    .Id;

    Test.startTest();
    criarTarefa(o.Id);
    Test.stopTest();

    List<Task> ts = retomadas(o.Id);
    Assert.areEqual(1, ts.size(), 'T4: tarefa criada.');
    Assert.areEqual(esperado, ts[0].OwnerId, 'T4: primeiro usuário ativo da Diretoria SCO.');
    Assert.areNotEqual(executivo().Id, ts[0].OwnerId, 'T4: nunca o dono inativo.');
  }

  /** T5. Oportunidade que saiu da pausa (ou nunca entrou): nenhuma tarefa. */
  @IsTest
  static void t05NaoPausadaSemTarefa() {
    Opportunity nunca = emitida('Opp SCO12165 T5a');
    Opportunity saiu = pausada('Opp SCO12165 T5b', Date.today().addDays(7));
    update as system new Opportunity(Id = saiu.Id, StageName = EMITIDA);

    Test.startTest();
    criarTarefa(nunca.Id);
    criarTarefa(saiu.Id);
    Test.stopTest();

    Assert.areEqual(0, retomadas(nunca.Id).size(), 'T5: nunca pausada, sem tarefa.');
    Assert.areEqual(0, retomadas(saiu.Id).size(), 'T5: retomada antes da data, sem tarefa.');
  }

  // ============================================================ limite de 12 meses

  /** T6. Pausada há 12 meses: adiar a retomada é bloqueado; antecipar salva. Limiar de 11 meses e 30 dias não bloqueia. */
  @IsTest
  static void t06Limite12Meses() {
    Opportunity o = pausada('Opp SCO12165 T6', Date.today().addDays(30));
    Opportunity abaixo = pausada('Opp SCO12165 T6b', Date.today().addDays(30));
    update as system new List<Opportunity>{
      new Opportunity(Id = o.Id, SCO_Data_Entrada_Pausa__c = Date.today().addMonths(-12)),
      new Opportunity(Id = abaixo.Id, SCO_Data_Entrada_Pausa__c = Date.today().addMonths(-12).addDays(1))
    };

    Test.startTest();
    String adiar = erro(
      Database.update(new Opportunity(Id = o.Id, SCO_Data_Prevista_Retomada__c = Date.today().addDays(60)), false, AccessLevel.SYSTEM_MODE)
    );
    String antecipar = erro(
      Database.update(new Opportunity(Id = o.Id, SCO_Data_Prevista_Retomada__c = Date.today().addDays(10)), false, AccessLevel.SYSTEM_MODE)
    );
    String adiarAbaixo = erro(
      Database.update(new Opportunity(Id = abaixo.Id, SCO_Data_Prevista_Retomada__c = Date.today().addDays(60)), false, AccessLevel.SYSTEM_MODE)
    );
    Test.stopTest();

    Assert.areEqual(MSG_LIMITE, adiar, 'T6: adiar com 12 meses em pausa é bloqueado.');
    Assert.isNull(antecipar, 'T6: antecipar salva.');
    Assert.areEqual(Date.today().addDays(10), ler(o.Id).SCO_Data_Prevista_Retomada__c, 'T6: data antecipada gravada.');
    Assert.areEqual(PAUSADA, ler(o.Id).StageName, 'T6: o limite não muda a etapa.');
    Assert.isNull(adiarAbaixo, 'T6: um dia antes do limite, adiar ainda salva.');
  }

  // ============================================================ aviso de 11 meses

  /** T7. PAUSA_11_MESES: pausada -> e-mail ao dono e à Diretora; não pausada -> nenhum. */
  @IsTest
  static void t07Aviso11Meses() {
    Opportunity p = pausada('Opp SCO12165 T7', Date.today().addDays(30));
    Opportunity e = emitida('Opp SCO12165 T7 emitida');
    Id d = diretora().Id;

    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.PAUSA_11_MESES,
      new List<Id>{ p.Id, e.Id }
    );
    Test.stopTest();

    Assert.areEqual(1, mensagens(executivo().Id, ASSUNTO_AVISO + 'Opp SCO12165 T7'), 'T7: dono recebe.');
    Assert.areEqual(1, mensagens(d, ASSUNTO_AVISO + 'Opp SCO12165 T7'), 'T7: Diretora recebe.');
    Assert.areEqual(0, mensagens(executivo().Id, ASSUNTO_AVISO + 'Opp SCO12165 T7 emitida'), 'T7: não pausada não avisa.');
    Assert.areEqual(0, mensagens(d, ASSUNTO_AVISO + 'Opp SCO12165 T7 emitida'), 'T7: não pausada não avisa a Diretora.');
    Assert.isTrue(r.montados >= 2, 'T7: ao menos dono e Diretora montados: ' + r.montados);
  }

  // ============================================================ outra BU, volume, persona, condição do agendamento

  /** T8. Oportunidade SOL: nem datas, nem tarefa, nem e-mail. */
  @IsTest
  static void t08OutraBuIgnorada() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL SCO12165',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico'
    );
    insert as system sol;

    Test.startTest();
    update as system new Opportunity(Id = sol.Id, SCO_Data_Prevista_Retomada__c = Date.today().addDays(5));
    criarTarefa(sol.Id);
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.PAUSA_11_MESES,
      new List<Id>{ sol.Id }
    );
    Test.stopTest();

    Assert.isNull(ler(sol.Id).SCO_Data_Entrada_Pausa__c, 'T8: SOL sem data de entrada.');
    Assert.areEqual(0, retomadas(sol.Id).size(), 'T8: SOL sem tarefa.');
    Assert.areEqual(0, r.montados, 'T8: SOL sem e-mail.');
  }

  /** T9. Volume: 200 pausas e 200 retomadas sem erro de limite. */
  @IsTest
  static void t09Volume200() {
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      opps.add(novaEmitida('Opp SCO12165 volume ' + i));
    }
    insert as system opps;
    List<Opportunity> pausar = new List<Opportunity>();
    List<Opportunity> retomar = new List<Opportunity>();
    for (Opportunity o : opps) {
      pausar.add(pausa(o.Id, Date.today().addDays(10)));
      retomar.add(new Opportunity(Id = o.Id, StageName = EMITIDA));
    }
    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();

    Test.startTest();
    update as system pausar;
    Integer pausadas = [SELECT COUNT() FROM Opportunity WHERE Id IN :ids AND SCO_Data_Entrada_Pausa__c = TODAY WITH SYSTEM_MODE];
    update as system retomar;
    Integer soql = Limits.getQueries();
    Integer dml = Limits.getDmlStatements();
    Test.stopTest();

    Assert.areEqual(200, pausadas, 'T9: 200 datas de entrada gravadas.');
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :ids AND StageName = :EMITIDA AND SCO_Dias_Em_Pausa__c = 0 WITH SYSTEM_MODE],
      'T9: 200 retomadas no mesmo dia somam 0 dia.'
    );
    Assert.isTrue(soql < Limits.getLimitQueries(), 'T9: sem estouro de SOQL: ' + soql);
    Assert.isTrue(dml < Limits.getLimitDmlStatements(), 'T9: sem estouro de DML: ' + dml);
  }

  /** T10. Persona: o Executivo lê os dois campos novos e não os edita. */
  @IsTest
  static void t10AcessoDoExecutivo() {
    Opportunity o = pausada('Opp SCO12165 T10', Date.today().addDays(10));
    Boolean entradaLe;
    Boolean entradaEdita;
    Boolean diasLe;
    Boolean diasEdita;
    Opportunity vista;
    String editar;
    Test.startTest();
    System.runAs(executivo()) {
      entradaLe = Schema.SObjectType.Opportunity.fields.SCO_Data_Entrada_Pausa__c.isAccessible();
      entradaEdita = Schema.SObjectType.Opportunity.fields.SCO_Data_Entrada_Pausa__c.isUpdateable();
      diasLe = Schema.SObjectType.Opportunity.fields.SCO_Dias_Em_Pausa__c.isAccessible();
      diasEdita = Schema.SObjectType.Opportunity.fields.SCO_Dias_Em_Pausa__c.isUpdateable();
      vista = [SELECT Id, SCO_Data_Entrada_Pausa__c, SCO_Dias_Em_Pausa__c FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      try {
        editar = erro(Database.update(new Opportunity(Id = o.Id, SCO_Dias_Em_Pausa__c = 99), false, AccessLevel.USER_MODE));
      } catch (Exception e) {
        editar = e.getTypeName() + ': ' + e.getMessage();
      }
    }
    Test.stopTest();

    Assert.isTrue(entradaLe, 'T10: Data de entrada na pausa legível.');
    Assert.isFalse(entradaEdita, 'T10: Data de entrada na pausa somente leitura.');
    Assert.isTrue(diasLe, 'T10: Dias em pausa legível.');
    Assert.isFalse(diasEdita, 'T10: Dias em pausa somente leitura.');
    Assert.areEqual(Date.today(), vista.SCO_Data_Entrada_Pausa__c, 'T10: lê a data em USER_MODE.');
    Assert.isNotNull(editar, 'T10: não edita em USER_MODE.');
    Assert.isNull(ler(o.Id).SCO_Dias_Em_Pausa__c, 'T10: valor intacto.');
  }

  /** T11. Pausada atende à condição de entrada do SCO_Oportunidade_Pausa_Agendamentos (RT SCO, etapa e data de entrada). */
  @IsTest
  static void t11CondicaoAgendamentos() {
    Opportunity o = pausada('Opp SCO12165 T11', Date.today().addDays(10));
    Test.startTest();
    Opportunity depois = [
      SELECT RecordType.DeveloperName, StageName, SCO_Data_Entrada_Pausa__c, SCO_Data_Prevista_Retomada__c
      FROM Opportunity
      WHERE Id = :o.Id
      WITH SYSTEM_MODE
    ];
    Test.stopTest();
    Assert.areEqual('SCO', depois.RecordType.DeveloperName, 'T11: RT SCO.');
    Assert.areEqual(PAUSADA, depois.StageName, 'T11: etapa.');
    Assert.isNotNull(depois.SCO_Data_Entrada_Pausa__c, 'T11: time source do caminho 11 meses.');
    Assert.isNotNull(depois.SCO_Data_Prevista_Retomada__c, 'T11: time source do caminho Retomada.');
  }
}
