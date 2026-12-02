/**
 * CLICKUP-12515 — Encerramento automático da tarefa "Emitir proposta" da S Company.
 *
 * Cobre o ramo D do flow SCO_Oportunidade_Cadencia_FollowUp: quando a Oportunidade
 * SCO passa a "Proposta Emitida" ou "Ganho", as tarefas abertas de tipo
 * "Emissão de proposta" ficam Completed; quando passa a "Perdido", ficam Cancelada.
 * Tarefa fechada não muda, nada é reaberto nem recriado, outros tipos e outros RTs
 * não são tocados.
 *
 * Fixture real: o Lead SCO (origem Lista_Outbound, fora do rodízio do 12157, com a
 * data da reunião realizada exigida pelo 12122) é convertido pelo Executivo, que só
 * tem o PS_SCO_Comercial; a tarefa "Emitir proposta" nasce do SCO_Tarefa_Emitir_Proposta
 * (12144). No volume (T9) as Oportunidades e as tarefas são inseridas direto:
 * 200 conversões não cabem numa transação de teste.
 *
 * API 67.0: Apex roda em user context. Preparo em `as system`, verificações em
 * WITH SYSTEM_MODE; a emissão pelo Executivo (T1) roda em System.runAs + USER_MODE.
 */
@IsTest
private class SCOConcluirEmitirPropostaTest {
  private static final String TIPO_EMISSAO = 'Emissão de proposta';
  private static final String TIPO_FOLLOWUP = 'Follow-up da proposta';
  private static final String TIPO_PENDENCIA = 'Pendência da proposta';
  private static final String EM_EMISSAO = 'Proposta em Emissão';
  private static final String EMITIDA = 'Proposta Emitida';
  private static final String CONCLUIDA = 'Completed';
  private static final String CANCELADA = 'Cancelada';
  private static final String CONTA = 'Conta SCO12515';
  private static Id contaCache;
  private static User execCache;

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
      UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1];
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User exec = new User(
        FirstName = 'SCO12515',
        LastName = 'Executivo',
        CommunityNickname = ('sco12515exec' + unico).left(40),
        Alias = 'sco12515',
        Email = 'sco12515.exec@arnone.invalid',
        Username = 'sco12515.exec' + unico + '@arnone.emissao.test.invalid',
        ProfileId = padrao.Id,
        UserRoleId = papel.Id,
        Department = 'SCO',
        TimeZoneSidKey = 'America/Sao_Paulo',
        LocaleSidKey = 'pt_BR',
        EmailEncodingKey = 'UTF-8',
        LanguageLocaleKey = 'pt_BR'
      );
      insert as system exec;
      // Lição da fatia 5: a conversão roda como persona que só tem o PS_SCO_Comercial.
      PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'PS_SCO_Comercial' LIMIT 1];
      insert as system new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = ps.Id);
    }
    insert as system new Account(Name = CONTA);
  }

  // ============================================================ apoio

  private static User executivo() {
    if (execCache == null) {
      execCache = [SELECT Id FROM User WHERE FirstName = 'SCO12515' AND LastName = 'Executivo' WITH SYSTEM_MODE LIMIT 1];
    }
    return execCache;
  }

  private static Id contaId() {
    if (contaCache == null) {
      contaCache = [SELECT Id FROM Account WHERE Name = :CONTA WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return contaCache;
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /**
   * Oportunidade SCO real: Lead SCO convertido pelo Executivo, levado a "Proposta em Emissão".
   * A tarefa "Emitir proposta" é criada pelo SCO_Tarefa_Emitir_Proposta na conversão.
   */
  private static Id oppEmEmissao(Boolean licitacao) {
    User exec = executivo();
    Lead l = new Lead(
      RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get('SCO').getRecordTypeId(),
      FirstName = 'SCO12515',
      LastName = 'Lead ' + Math.abs(Crypto.getRandomInteger()),
      Company = 'SCO12515 Empresa ' + Math.abs(Crypto.getRandomInteger()),
      LeadSource = 'Lista_Outbound',
      Status = 'Em contato',
      OwnerId = exec.Id,
      SCO_Executivo_Responsavel__c = exec.Id,
      SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-2)
    );
    insert as system l;

    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(l.Id);
    lc.setConvertedStatus('Convertido');
    lc.setOwnerId(exec.Id);
    Database.LeadConvertResult r;
    System.runAs(exec) {
      r = Database.convertLead(lc, false);
    }
    Assert.isTrue(r.isSuccess(), 'Fixture: a conversão deve passar: ' + String.valueOf(r.getErrors()));
    Id oppId = r.getOpportunityId();
    Assert.isNotNull(oppId, 'Fixture: Oportunidade criada na conversão.');
    update as system new Opportunity(Id = oppId, StageName = EM_EMISSAO, SCO_Licitacao__c = licitacao);
    Assert.areEqual(1, tarefas(oppId, TIPO_EMISSAO).size(), 'Fixture: uma tarefa "Emitir proposta".');
    Assert.isFalse(tarefas(oppId, TIPO_EMISSAO)[0].IsClosed, 'Fixture: a tarefa "Emitir proposta" está aberta.');
    return oppId;
  }

  private static List<Task> tarefas(Id oppId, String tipo) {
    return [
      SELECT Id, Subject, Status, IsClosed, OwnerId, ActivityDate, SCO_Prazo__c, LastModifiedDate, SystemModstamp
      FROM Task
      WHERE WhatId = :oppId AND SCO_Tipo_Tarefa__c = :tipo
      WITH SYSTEM_MODE
      ORDER BY CreatedDate
    ];
  }

  private static Task emissao(Id oppId) {
    List<Task> ts = tarefas(oppId, TIPO_EMISSAO);
    Assert.areEqual(1, ts.size(), 'Uma única tarefa "Emitir proposta" na Oportunidade.');
    return ts[0];
  }

  private static Integer totalTarefas(Id oppId) {
    return [SELECT COUNT() FROM Task WHERE WhatId = :oppId WITH SYSTEM_MODE];
  }

  private static void mudarEtapa(Id oppId, String etapa) {
    update as system new Opportunity(Id = oppId, StageName = etapa);
  }

  private static void anexar(Id oppId, String tipo) {
    insert as system new ContentVersion(
      Title = 'SCO12515 ' + tipo,
      PathOnClient = 'SCO12515 ' + tipo + '.pdf',
      VersionData = Blob.valueOf('conteudo ' + tipo),
      FirstPublishLocationId = oppId,
      SCO_Tipo_Documento__c = tipo
    );
  }

  // ============================================================ cenários

  /** T1. Emissão pelo Executivo (USER_MODE): "Emitir proposta" Concluída, demais campos intactos e follow-ups do 12164 criados. */
  @IsTest
  static void t01EmissaoConcluiTarefa() {
    Id oppId = oppEmEmissao(false);
    Task antes = emissao(oppId);
    String erro;

    Test.startTest();
    System.runAs(executivo()) {
      Database.SaveResult r = Database.update(
        new Opportunity(Id = oppId, StageName = EMITIDA),
        false,
        AccessLevel.USER_MODE
      );
      erro = r.isSuccess() ? null : String.valueOf(r.getErrors());
    }
    Test.stopTest();

    Assert.isNull(erro, 'T1: o Executivo emite a proposta: ' + erro);
    Task depois = emissao(oppId);
    Assert.areEqual(CONCLUIDA, depois.Status, 'T1: "Emitir proposta" fica Concluída.');
    Assert.isTrue(depois.IsClosed, 'T1: tarefa fechada.');
    Assert.areEqual(antes.Subject, depois.Subject, 'T1: Subject intacto.');
    Assert.areEqual(antes.OwnerId, depois.OwnerId, 'T1: dono intacto.');
    Assert.areEqual(antes.ActivityDate, depois.ActivityDate, 'T1: vencimento intacto.');
    Assert.areEqual(antes.SCO_Prazo__c, depois.SCO_Prazo__c, 'T1: prazo intacto.');
    List<Task> fus = tarefas(oppId, TIPO_FOLLOWUP);
    Assert.areEqual(3, fus.size(), 'T1: os 3 follow-ups do 12164 continuam sendo criados.');
    for (Task f : fus) {
      Assert.isFalse(f.IsClosed, 'T1: follow-up aberto (' + f.Subject + ').');
    }
  }

  /** T2. Com licitação: "Emitir proposta" Concluída e nenhum follow-up. */
  @IsTest
  static void t02LicitacaoConcluiSemFollowUp() {
    Id oppId = oppEmEmissao(true);

    Test.startTest();
    mudarEtapa(oppId, EMITIDA);
    Test.stopTest();

    Assert.areEqual(CONCLUIDA, emissao(oppId).Status, 'T2: "Emitir proposta" Concluída com licitação.');
    Assert.areEqual(0, tarefas(oppId, TIPO_FOLLOWUP).size(), 'T2: licitação não gera follow-up.');
  }

  /** T3. "Proposta em Emissão" -> "Perdido" (fato e motivo do 12148): "Emitir proposta" Cancelada. */
  @IsTest
  static void t03PerdidoCancelaTarefa() {
    Id oppId = oppEmEmissao(false);

    Test.startTest();
    update as system new Opportunity(
      Id = oppId,
      StageName = 'Perdido',
      SCO_Fato_Gerador_Perda__c = 'Cancelado',
      SCO_Motivo_Perda__c = 'Budget'
    );
    Test.stopTest();

    Task t = emissao(oppId);
    Assert.areEqual(CANCELADA, t.Status, 'T3: "Emitir proposta" Cancelada no Perdido.');
    Assert.isTrue(t.IsClosed, 'T3: tarefa fechada.');
  }

  /** T4. "Proposta em Emissão" -> "Ganho" (com os dois anexos do 12148): "Emitir proposta" Concluída. */
  @IsTest
  static void t04GanhoConcluiTarefa() {
    Id oppId = oppEmEmissao(false);
    anexar(oppId, 'Documento assinado');
    anexar(oppId, 'Proposta comercial');

    Test.startTest();
    mudarEtapa(oppId, 'Ganho');
    Test.stopTest();

    Assert.areEqual('Ganho', [SELECT StageName FROM Opportunity WHERE Id = :oppId WITH SYSTEM_MODE].StageName, 'T4: Ganho salvo.');
    Assert.areEqual(CONCLUIDA, emissao(oppId).Status, 'T4: "Emitir proposta" Concluída no Ganho.');
  }

  /** T5. Tarefa já Concluída à mão: a emissão não a altera (LastModifiedDate e SystemModstamp iguais). */
  @IsTest
  static void t05TarefaFechadaNaoMuda() {
    Id oppId = oppEmEmissao(false);
    update as system new Task(Id = emissao(oppId).Id, Status = CONCLUIDA);
    Task antes = emissao(oppId);

    Test.startTest();
    mudarEtapa(oppId, EMITIDA);
    Test.stopTest();

    Task depois = emissao(oppId);
    Assert.areEqual(CONCLUIDA, depois.Status, 'T5: continua Concluída.');
    Assert.areEqual(antes.LastModifiedDate, depois.LastModifiedDate, 'T5: LastModifiedDate igual (não foi regravada).');
    Assert.areEqual(antes.SystemModstamp, depois.SystemModstamp, 'T5: SystemModstamp igual.');
  }

  /** T6. Emitida -> volta para "Proposta em Emissão": continua Concluída e nenhuma tarefa nova. */
  @IsTest
  static void t06VoltarNaoReabreNemRecria() {
    Id oppId = oppEmEmissao(false);
    mudarEtapa(oppId, EMITIDA);
    Integer totalAntes = totalTarefas(oppId);

    Test.startTest();
    mudarEtapa(oppId, EM_EMISSAO);
    Test.stopTest();

    Assert.areEqual(CONCLUIDA, emissao(oppId).Status, 'T6: "Emitir proposta" continua Concluída.');
    Assert.areEqual(totalAntes, totalTarefas(oppId), 'T6: nenhuma tarefa nova na Oportunidade.');
  }

  /** T7. Pendência aberta (outro tipo) na emissão: continua aberta; só a "Emitir proposta" fecha. */
  @IsTest
  static void t07OutroTipoNaoMuda() {
    Id oppId = oppEmEmissao(false);
    Task pendencia = new Task(
      Subject = 'Pendência SCO12515',
      WhatId = oppId,
      OwnerId = executivo().Id,
      SCO_Tipo_Tarefa__c = TIPO_PENDENCIA,
      SCO_Responsavel_Pendencia__c = 'Cliente',
      ActivityDate = Date.today().addDays(5)
    );
    insert as system pendencia;

    Test.startTest();
    mudarEtapa(oppId, EMITIDA);
    Test.stopTest();

    Assert.areEqual(CONCLUIDA, emissao(oppId).Status, 'T7: "Emitir proposta" Concluída.');
    Task p = [SELECT Status, IsClosed FROM Task WHERE Id = :pendencia.Id WITH SYSTEM_MODE];
    Assert.isFalse(p.IsClosed, 'T7: a pendência continua aberta.');
    Assert.areEqual('Open', p.Status, 'T7: Status da pendência intacto.');
  }

  /** T8. Oportunidade SOL com tarefa do mesmo tipo: a mudança de etapa não a toca. */
  @IsTest
  static void t08OutroRtIgnorado() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL SCO12515',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico'
    );
    insert as system sol;
    Task t = new Task(Subject = 'Emitir proposta', WhatId = sol.Id, OwnerId = executivo().Id, SCO_Tipo_Tarefa__c = TIPO_EMISSAO);
    insert as system t;

    Test.startTest();
    mudarEtapa(sol.Id, 'Negociação');
    Test.stopTest();

    Task depois = [SELECT Status, IsClosed FROM Task WHERE Id = :t.Id WITH SYSTEM_MODE];
    Assert.areEqual('Negociação', [SELECT StageName FROM Opportunity WHERE Id = :sol.Id WITH SYSTEM_MODE].StageName, 'T8: etapa SOL salva.');
    Assert.isFalse(depois.IsClosed, 'T8: tarefa da Oportunidade SOL continua aberta.');
    Assert.areEqual('Open', depois.Status, 'T8: Status intacto.');
  }

  /** T9. Volume: 200 Oportunidades -> "Proposta Emitida" num único update: 200 tarefas Concluídas, sem estouro de limite. */
  @IsTest
  static void t09Volume200() {
    Id dono = executivo().Id;
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      opps.add(
        new Opportunity(
          RecordTypeId = rtOpp('SCO'),
          Name = 'Opp SCO12515 volume ' + i,
          AccountId = contaId(),
          CloseDate = Date.today().addDays(60),
          StageName = EM_EMISSAO,
          OwnerId = dono
        )
      );
    }
    insert as system opps;
    List<Task> ts = new List<Task>();
    List<Opportunity> emitir = new List<Opportunity>();
    for (Opportunity o : opps) {
      ts.add(new Task(Subject = 'Emitir proposta', WhatId = o.Id, OwnerId = dono, SCO_Tipo_Tarefa__c = TIPO_EMISSAO));
      emitir.add(new Opportunity(Id = o.Id, StageName = EMITIDA));
    }
    insert as system ts;

    Test.startTest();
    update as system emitir;
    Integer soql = Limits.getQueries();
    Integer dml = Limits.getDmlStatements();
    Test.stopTest();

    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Task WHERE WhatId IN :ids AND SCO_Tipo_Tarefa__c = :TIPO_EMISSAO AND Status = :CONCLUIDA WITH SYSTEM_MODE],
      'T9: 200 tarefas "Emitir proposta" Concluídas.'
    );
    Assert.areEqual(
      600,
      [SELECT COUNT() FROM Task WHERE WhatId IN :ids AND SCO_Tipo_Tarefa__c = :TIPO_FOLLOWUP WITH SYSTEM_MODE],
      'T9: 600 follow-ups do 12164 na mesma transação.'
    );
    Assert.isTrue(soql < Limits.getLimitQueries(), 'T9: sem estouro de SOQL: ' + soql);
    Assert.isTrue(dml < Limits.getLimitDmlStatements(), 'T9: sem estouro de DML: ' + dml);
  }
}
