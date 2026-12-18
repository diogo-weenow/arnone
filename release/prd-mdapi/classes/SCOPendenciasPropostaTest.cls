/**
 * CLICKUP-12163 (US-21) — Pendências da proposta da Oportunidade S Company.
 *
 * Cobre as VRs SCO_Pendencia_Exige_Data, SCO_Pendencia_Exige_Responsavel e
 * SCO_Responsavel_So_Na_Pendencia, os flows SCO_Pendencia_Contar_Abertas (after-save de Task)
 * e SCO_Pendencia_Recontar_Ao_Excluir (before-delete de Task), a ação rápida Opportunity.SCO_Nova_Pendencia
 * (valores predefinidos), a emissão sem bloqueio, o isolamento das outras BUs, o volume, o acesso do
 * Executivo e o e-mail de tarefa criada do 12145.
 *
 * API 67: o teste roda no contexto do usuário; o admin não tem FLS nos campos de BU. A massa usa
 * "as system" e toda conferência usa WITH SYSTEM_MODE; o acesso por persona é provado com
 * System.runAs + AccessLevel.USER_MODE e com QuickAction.performQuickAction como o Executivo.
 */
@IsTest
private class SCOPendenciasPropostaTest {
  private static final String TIPO = 'Pendência da proposta';
  private static final String MSG_DATA = 'Informe a data prevista de resolução.';
  private static final String MSG_RESP = 'Informe quem deve resolver a pendência.';
  private static final String MSG_SO_PENDENCIA = 'O responsável pela pendência só se aplica à pendência da proposta.';
  private static final String CONTA = 'Conta SCO12163';
  private static final String EM_EMISSAO = 'Proposta em Emissão';
  private static final String CONCLUIDA = 'Completed';
  private static final String ACAO = 'Opportunity.SCO_Nova_Pendencia';
  private static Id contaCache;

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
      UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1];
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User exec = new User(
        FirstName = 'SCO12163',
        LastName = 'Executivo',
        CommunityNickname = ('sco12163e' + unico).left(40),
        Alias = 'sco12163',
        Email = 'sco12163e@arnone.invalid',
        Username = 'sco12163e' + unico + '@arnone.pendencias.test.invalid',
        ProfileId = padrao.Id,
        UserRoleId = papel.Id,
        Department = 'SCO',
        TimeZoneSidKey = 'America/Sao_Paulo',
        LocaleSidKey = 'pt_BR',
        EmailEncodingKey = 'UTF-8',
        LanguageLocaleKey = 'pt_BR'
      );
      insert as system exec;

      List<PermissionSetAssignment> psa = new List<PermissionSetAssignment>();
      for (PermissionSet p : [SELECT Id FROM PermissionSet WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')]) {
        psa.add(new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = p.Id));
      }
      System.assertEquals(2, psa.size(), 'PS_SCO_Comercial e PS_Cargo_Vendedor precisam existir.');
      insert as system psa;
    }
    insert as system new Account(Name = CONTA);
  }

  // ============================================================ helpers

  private static User executivo() {
    return [SELECT Id FROM User WHERE FirstName = 'SCO12163' AND LastName = 'Executivo' WITH SYSTEM_MODE LIMIT 1];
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

  private static Opportunity novaOppSco(Id dono) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'Opp SCO12163 ' + Math.abs(Crypto.getRandomInteger()),
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = EM_EMISSAO,
      OwnerId = dono
    );
  }

  /** Oportunidade SCO em "Proposta em Emissão", do Executivo. */
  private static Opportunity oppSco() {
    Opportunity o = novaOppSco(executivo().Id);
    insert as system o;
    return o;
  }

  /** Sexta-feira da semana que vem: data prevista de resolução. */
  private static Date sexta() {
    Date base = Date.today().toStartOfWeek().addDays(7);
    Date d = base;
    while (Datetime.newInstance(d, Time.newInstance(12, 0, 0, 0)).format('u') != '5') {
      d = d.addDays(1);
    }
    return d;
  }

  private static Task pendencia(Id oppId, Id dono, String responsavel, Date data) {
    return new Task(
      WhatId = oppId,
      OwnerId = dono,
      Subject = TIPO,
      SCO_Tipo_Tarefa__c = TIPO,
      SCO_Responsavel_Pendencia__c = responsavel,
      ActivityDate = data
    );
  }

  private static Decimal contador(Id oppId) {
    Decimal v = [SELECT SCO_Pendencias_Abertas__c FROM Opportunity WHERE Id = :oppId WITH SYSTEM_MODE]
    .SCO_Pendencias_Abertas__c;
    return v == null ? 0 : v;
  }

  private static String erro(Database.SaveResult r) {
    if (r.isSuccess()) {
      return null;
    }
    List<String> msgs = new List<String>();
    for (Database.Error e : r.getErrors()) {
      msgs.add(e.getMessage());
    }
    return String.join(msgs, ' | ');
  }

  private static void assertErro(String obtido, String esperado) {
    Assert.isNotNull(obtido, 'Deveria falhar com: ' + esperado);
    Assert.isTrue(obtido.contains(esperado), 'Mensagem esperada "' + esperado + '", obtida: ' + obtido);
  }

  // ============================================================ T1–T4 criação e VRs

  /** T1. Pendência com "Cliente" e data de sexta é criada; o contador da Oportunidade vai a 1. */
  @IsTest
  static void t01PendenciaCriadaContaUm() {
    Opportunity o = oppSco();

    Test.startTest();
    insert as system pendencia(o.Id, executivo().Id, 'Cliente', sexta());
    Test.stopTest();

    Assert.areEqual(1, contador(o.Id), 'T1: contador = 1.');
    Task t = [SELECT SCO_Tipo_Tarefa__c, ActivityDate, IsClosed FROM Task WHERE WhatId = :o.Id WITH SYSTEM_MODE];
    Assert.areEqual(TIPO, t.SCO_Tipo_Tarefa__c, 'T1: tipo da pendência.');
    Assert.areEqual(sexta(), t.ActivityDate, 'T1: data prevista de resolução.');
    Assert.isFalse(t.IsClosed, 'T1: pendência aberta.');
  }

  /** T2. Pendência sem data é barrada. T3. Pendência sem responsável é barrada. */
  @IsTest
  static void t02t03PendenciaExigeDataEResponsavel() {
    Opportunity o = oppSco();
    Id dono = executivo().Id;

    Test.startTest();
    Database.SaveResult semData = Database.insert(pendencia(o.Id, dono, 'Cliente', null), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult semResp = Database.insert(pendencia(o.Id, dono, null, sexta()), false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    assertErro(erro(semData), MSG_DATA);
    assertErro(erro(semResp), MSG_RESP);
    Assert.areEqual(0, contador(o.Id), 'T2/T3: nada criado, contador 0.');
  }

  /** T4. Responsável preenchido em tarefa de outro tipo (ou sem tipo) é barrado. */
  @IsTest
  static void t04ResponsavelSoNaPendencia() {
    Opportunity o = oppSco();
    Id dono = executivo().Id;
    Task semTipo = new Task(WhatId = o.Id, OwnerId = dono, Subject = 'Comum', SCO_Responsavel_Pendencia__c = 'Interno');
    Task outroTipo = new Task(
      WhatId = o.Id,
      OwnerId = dono,
      Subject = 'Emitir proposta',
      SCO_Tipo_Tarefa__c = 'Emissão de proposta',
      SCO_Responsavel_Pendencia__c = 'Cliente'
    );

    Test.startTest();
    Database.SaveResult r1 = Database.insert(semTipo, false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult r2 = Database.insert(outroTipo, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    assertErro(erro(r1), MSG_SO_PENDENCIA);
    assertErro(erro(r2), MSG_SO_PENDENCIA);
  }

  // ============================================================ T5–T7 recálculo

  /** T5. Duas pendências e uma concluída: contador 1. Reaberta: 2. */
  @IsTest
  static void t05ConcluirEReabrir() {
    Opportunity o = oppSco();
    Id dono = executivo().Id;
    Task a = pendencia(o.Id, dono, 'Cliente', sexta());
    Task b = pendencia(o.Id, dono, 'Área técnica', sexta());
    insert as system new List<Task>{ a, b };
    Assert.areEqual(2, contador(o.Id), 'T5: duas abertas.');
    String abertaStatus = [SELECT Status FROM Task WHERE Id = :a.Id WITH SYSTEM_MODE].Status;

    Test.startTest();
    update as system new Task(Id = a.Id, Status = CONCLUIDA);
    Decimal aposConcluir = contador(o.Id);
    update as system new Task(Id = a.Id, Status = abertaStatus);
    Test.stopTest();

    Assert.areEqual(1, aposConcluir, 'T5: concluída sai do contador.');
    Assert.areEqual(2, contador(o.Id), 'T5: reaberta volta ao contador.');
  }

  /** T6. Pendência excluída: contador decrementado. Pendência concluída excluída: contador intacto. */
  @IsTest
  static void t06Excluir() {
    Opportunity o = oppSco();
    Id dono = executivo().Id;
    Task a = pendencia(o.Id, dono, 'Cliente', sexta());
    Task b = pendencia(o.Id, dono, 'Interno', sexta());
    Task c = pendencia(o.Id, dono, 'Interno', sexta());
    insert as system new List<Task>{ a, b, c };
    update as system new Task(Id = c.Id, Status = CONCLUIDA);
    Assert.areEqual(2, contador(o.Id), 'T6: duas abertas antes da exclusão.');

    Test.startTest();
    delete as system new Task(Id = a.Id);
    Decimal aposAberta = contador(o.Id);
    delete as system new Task(Id = c.Id);
    Test.stopTest();

    Assert.areEqual(1, aposAberta, 'T6: excluir pendência aberta decrementa.');
    Assert.areEqual(1, contador(o.Id), 'T6: excluir pendência concluída não muda o contador.');
  }

  /** T7. Pendência movida para outra Oportunidade: as duas são recontadas. */
  @IsTest
  static void t07TrocarOportunidade() {
    Id dono = executivo().Id;
    Opportunity a = novaOppSco(dono);
    Opportunity b = novaOppSco(dono);
    insert as system new List<Opportunity>{ a, b };
    Task p = pendencia(a.Id, dono, 'Cliente', sexta());
    insert as system p;
    Assert.areEqual(1, contador(a.Id), 'T7: começa na Oportunidade A.');

    Test.startTest();
    update as system new Task(Id = p.Id, WhatId = b.Id);
    Test.stopTest();

    Assert.areEqual(0, contador(a.Id), 'T7: A recontada para 0.');
    Assert.areEqual(1, contador(b.Id), 'T7: B recontada para 1.');
  }

  // ============================================================ T8–T10 emissão e isolamento

  /** T8. Com contador > 0, a Oportunidade vai para "Proposta Emitida" sem bloqueio. */
  @IsTest
  static void t08EmissaoSemBloqueio() {
    Opportunity o = oppSco();
    insert as system pendencia(o.Id, executivo().Id, 'Cliente', sexta());
    Assert.areEqual(1, contador(o.Id), 'T8: contador > 0 antes da emissão.');

    Test.startTest();
    Database.SaveResult r = Database.update(
      new Opportunity(Id = o.Id, StageName = 'Proposta Emitida'),
      false,
      AccessLevel.SYSTEM_MODE
    );
    Test.stopTest();

    Assert.isNull(erro(r), 'T8: emissão salva com pendência aberta: ' + erro(r));
    Opportunity depois = [
      SELECT StageName, SCO_Pendencias_Abertas__c, SCO_Status_Aprovacao_Desconto__c
      FROM Opportunity
      WHERE Id = :o.Id
      WITH SYSTEM_MODE
    ];
    Assert.areEqual('Proposta Emitida', depois.StageName, 'T8: etapa emitida.');
    Assert.areEqual(1, depois.SCO_Pendencias_Abertas__c, 'T8: contador continua 1 (aviso continua visível).');
    Assert.areEqual('Não necessária', depois.SCO_Status_Aprovacao_Desconto__c, 'T8: desconto não necessário.');
  }

  /** T9. Tarefa comum ligada à Oportunidade não muda o contador. */
  @IsTest
  static void t09TarefaComumNaoConta() {
    Opportunity o = oppSco();

    Test.startTest();
    insert as system new Task(WhatId = o.Id, OwnerId = executivo().Id, Subject = 'Ligar para o cliente', ActivityDate = sexta());
    Test.stopTest();

    Assert.areEqual(0, contador(o.Id), 'T9: tarefa comum não conta.');
  }

  /** T10. Pendência numa Oportunidade SOL: salva sem erro e nenhum contador SCO muda. */
  @IsTest
  static void t10OportunidadeSolIgnorada() {
    Opportunity sco = oppSco();
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL12163',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico',
      Pricebook2Id = Test.getStandardPricebookId()
    );
    insert as system sol;

    Test.startTest();
    Database.SaveResult r = Database.insert(
      pendencia(sol.Id, UserInfo.getUserId(), 'Cliente', sexta()),
      false,
      AccessLevel.SYSTEM_MODE
    );
    Test.stopTest();

    Assert.isNull(erro(r), 'T10: salva sem erro: ' + erro(r));
    Assert.areEqual(0, contador(sol.Id), 'T10: Oportunidade SOL sem contador.');
    Assert.areEqual(0, contador(sco.Id), 'T10: Oportunidade SCO intacta.');
  }

  // ============================================================ T11–T13 acesso, volume e e-mail

  /**
   * T11. Acesso do Executivo: FLS estrutural (responsável editável, tipo e contador só leitura) e a
   * ação rápida Nova pendência executada como ele, com os campos da ação; o tipo vem do valor predefinido.
   */
  @IsTest
  static void t11ExecutivoUsaAcao() {
    User exec = executivo();
    Opportunity o = oppSco();
    Boolean respEdit;
    Boolean tipoLe;
    Boolean contadorLe;
    Boolean contadorEdit;
    QuickAction.QuickActionResult res;
    Database.SaveResult semTipoUserMode;

    Test.startTest();
    System.runAs(exec) {
      respEdit =
        Schema.SObjectType.Task.fields.SCO_Responsavel_Pendencia__c.isCreateable() &&
        Schema.SObjectType.Task.fields.SCO_Responsavel_Pendencia__c.isUpdateable();
      tipoLe = Schema.SObjectType.Task.fields.SCO_Tipo_Tarefa__c.isAccessible();
      contadorLe = Schema.SObjectType.Opportunity.fields.SCO_Pendencias_Abertas__c.isAccessible();
      contadorEdit = Schema.SObjectType.Opportunity.fields.SCO_Pendencias_Abertas__c.isUpdateable();

      QuickAction.QuickActionRequest req = new QuickAction.QuickActionRequest();
      req.quickActionName = ACAO;
      req.contextId = o.Id;
      req.record = new Task(
        Subject = 'Aguardando contrato social',
        SCO_Responsavel_Pendencia__c = 'Cliente',
        OwnerId = exec.Id,
        ActivityDate = sexta(),
        Description = 'Cliente envia até sexta.'
      );
      res = QuickAction.performQuickAction(req);

      // Fora da ação, em USER_MODE, a tarefa comum do Executivo continua normal.
      semTipoUserMode = Database.insert(
        new Task(WhatId = o.Id, OwnerId = exec.Id, Subject = 'Tarefa comum 12163', ActivityDate = sexta()),
        false,
        AccessLevel.USER_MODE
      );
    }
    Test.stopTest();

    Assert.isTrue(respEdit, 'T11: Responsável pela pendência editável para o Executivo.');
    Assert.isTrue(tipoLe, 'T11: tipo legível.');
    Assert.isTrue(contadorLe, 'T11: contador legível.');
    Assert.isFalse(contadorEdit, 'T11: contador somente leitura.');
    Assert.isTrue(res.isSuccess(), 'T11: ação executada: ' + res.getErrors());
    Task t = [
      SELECT SCO_Tipo_Tarefa__c, SCO_Responsavel_Pendencia__c, OwnerId, CreatedById, WhatId, Subject, Description
      FROM Task
      WHERE Id = :res.getIds()[0]
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(TIPO, t.SCO_Tipo_Tarefa__c, 'T11: tipo predefinido pela ação.');
    Assert.areEqual('Cliente', t.SCO_Responsavel_Pendencia__c, 'T11: responsável informado.');
    Assert.areEqual(o.Id, t.WhatId, 'T11: ligada à Oportunidade.');
    Assert.areEqual(exec.Id, t.CreatedById, 'T11: criada pelo Executivo.');
    Assert.areEqual('Aguardando contrato social', t.Subject, 'T11: assunto informado prevalece.');
    Assert.isNull(erro(semTipoUserMode), 'T11: tarefa comum em USER_MODE: ' + erro(semTipoUserMode));
    Assert.areEqual(1, contador(o.Id), 'T11: contador = 1.');

    // A pendência é do próprio Executivo: ele a lê em USER_MODE.
    System.runAs(exec) {
      List<Task> vistas = [SELECT Id FROM Task WHERE Id = :t.Id WITH USER_MODE];
      Assert.areEqual(1, vistas.size(), 'T11: o Executivo vê a própria pendência.');
      Opportunity lida = [SELECT SCO_Pendencias_Abertas__c FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      Assert.areEqual(1, lida.SCO_Pendencias_Abertas__c, 'T11: o Executivo lê o contador.');
    }
  }

  /** T12. Volume: 200 pendências em 50 Oportunidades, numa só operação. */
  @IsTest
  static void t12Volume() {
    Id dono = executivo().Id;
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 50; i++) {
      opps.add(novaOppSco(dono));
    }
    insert as system opps;
    List<Task> ts = new List<Task>();
    for (Opportunity o : opps) {
      for (Integer j = 0; j < 4; j++) {
        ts.add(pendencia(o.Id, dono, 'Interno', sexta()));
      }
    }

    Test.startTest();
    insert as system ts;
    Test.stopTest();

    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();
    for (Opportunity o : [SELECT SCO_Pendencias_Abertas__c FROM Opportunity WHERE Id IN :ids WITH SYSTEM_MODE]) {
      Assert.areEqual(4, o.SCO_Pendencias_Abertas__c, 'T12: 4 pendências por Oportunidade.');
    }
  }

  /** T13. Pendência criada dispara o e-mail de tarefa criada do 12145 (diferença antes/depois). */
  @IsTest
  static void t13EmailTarefaCriada() {
    User exec = executivo();
    Opportunity o = oppSco();
    Integer chamadas;

    Test.startTest();
    System.runAs(exec) {
      Integer antes = Limits.getEmailInvocations();
      insert as system pendencia(o.Id, exec.Id, 'Cliente', sexta());
      chamadas = Limits.getEmailInvocations() - antes;
    }
    Test.stopTest();

    Assert.isTrue(chamadas > 0, 'T13: a pendência gera o e-mail de tarefa criada. Chamadas: ' + chamadas);
  }
}
