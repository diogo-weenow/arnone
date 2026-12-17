/**
 * CLICKUP-12519 — S Company: conclusão automática das tarefas do Lead conforme a etapa.
 *
 * Cobre o flow SCO_Lead_Concluir_Tarefas_Etapa (after-save de Lead, triggerOrder 1950):
 * - "Em contato": "Primeiro contato" aberta passa a Completed;
 * - "Reunião agendada": "Agendamento de reunião" e "Reagendamento de reunião" abertas passam a Completed;
 * - "Desqualificado": as abertas desses três tipos passam a Cancelada;
 * - não toca tarefa fechada, "Confirmação de reunião", tarefa sem tipo SCO ("Retomar contato")
 *   nem Lead de outra BU; voltar o Status não reabre nem recria;
 * - 14/12/2026: "Em nutrição" saiu do funil SCO; Desqualificado com motivo de agora não (ex-nutrição)
 *   cancela as abertas dos três tipos, como qualquer Desqualificado (T6);
 * - só o Status da tarefa muda (dono, prazo e Subject ficam);
 * - volume de 200 Leads e regressão do CLICKUP-12162 (tarefa concluída não move o Lead).
 *
 * API 67.0: Apex roda em user context e o admin não tem FLS nos campos de BU. O preparo grava
 * em system mode (`as system`), as verificações consultam WITH SYSTEM_MODE e a persona BDR
 * (PS_SCO_Comercial + PS_Cargo_Vendedor, papel Comercial_SCO) é quem muda o Status do Lead.
 * Leads com origem Lista_Outbound: ficam fora do rodízio (CLICKUP-12157) e o dono é o BDR.
 * O Executivo já vem preenchido no insert, então o executivo automático (CLICKUP-12161) não age.
 */
@IsTest
private class SCOConcluirTarefasLeadTest {
  private static final String TIPO_PRIMEIRO = 'Primeiro contato';
  private static final String TIPO_AGENDAR = 'Agendamento de reunião';
  private static final String TIPO_REAGENDAR = 'Reagendamento de reunião';
  private static final String TIPO_CONFIRMAR = 'Confirmação de reunião';
  private static final String MARCA = 'T12519';

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      List<User> us = new List<User>{ novoUsuario('bdr'), novoUsuario('exec') };
      insert us;
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')]) {
        for (User u : us) {
          psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id));
        }
      }
      insert psas;
    }
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = MARCA,
      LastName = 'Sco ' + apelido,
      CommunityNickname = ('t12519' + apelido + unico).left(40),
      Alias = ('t5' + apelido).left(8),
      Email = 't12519.' + apelido + '@arnone.invalid',
      Username = 't12519.' + apelido + unico + '@arnone.tarefaslead.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = papel.Id,
      Department = 'SCO',
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuario(String apelido) {
    return [SELECT Id FROM User WHERE LastName = :('Sco ' + apelido) AND FirstName = :MARCA LIMIT 1];
  }

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /** Lead SCO outbound com Executivo já preenchido (não depende do executivo automático). */
  private static Lead novoLead(String status) {
    return new Lead(
      RecordTypeId = rt('SCO'),
      LastName = MARCA + ' Lead',
      Company = MARCA + ' Empresa',
      LeadSource = 'Lista_Outbound',
      Status = status,
      SCO_Executivo_Responsavel__c = usuario('exec').Id
    );
  }

  /** O BDR cadastra (dono = BDR). Preparo em system mode (FLS do admin nos campos de BU). */
  private static Lead criar(Lead l) {
    System.runAs(usuario('bdr')) {
      insert as system l;
    }
    return l;
  }

  private static Task novaTarefa(Id leadId, String tipo, String subject) {
    return new Task(
      Subject = subject,
      WhoId = leadId,
      OwnerId = usuario('bdr').Id,
      ActivityDate = Date.today().addDays(2),
      SCO_Tipo_Tarefa__c = tipo
    );
  }

  private static Task criarTarefa(Id leadId, String tipo, String subject) {
    Task t = novaTarefa(leadId, tipo, subject);
    insert as system t;
    return t;
  }

  /** Mudança de Status feita pelo BDR (o after-save roda no contexto dele). */
  private static void mudarComoBdr(Lead mudanca) {
    System.runAs(usuario('bdr')) {
      update as system mudanca;
    }
  }

  private static Task ler(Id taskId) {
    return [
      SELECT Id, Status, OwnerId, ActivityDate, Subject, SCO_Tipo_Tarefa__c, SystemModstamp
      FROM Task
      WHERE Id = :taskId
      WITH SYSTEM_MODE
    ];
  }

  private static List<Task> doTipo(Id leadId, String tipo) {
    return [
      SELECT Id, Status
      FROM Task
      WHERE WhoId = :leadId AND SCO_Tipo_Tarefa__c = :tipo
      WITH SYSTEM_MODE
      ORDER BY CreatedDate, Id
    ];
  }

  private static String statusLead(Id leadId) {
    return [SELECT Status FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE].Status;
  }

  private static Datetime amanha() {
    return Datetime.now().addDays(1);
  }

  // ============================================================ ramos

  // T1. "Novo" com "Primeiro contato" aberta -> "Em contato" (BDR, USER_MODE): tarefa Completed,
  // dono, prazo e Subject intactos. T9: o Lead continua "Em contato".
  @IsTest
  static void t1EmContatoConcluiPrimeiroContato() {
    Lead l = criar(novoLead('Novo'));
    Task t = criarTarefa(l.Id, TIPO_PRIMEIRO, 'Primeiro contato');
    Task antes = ler(t.Id);

    Test.startTest();
    Database.SaveResult r;
    System.runAs(usuario('bdr')) {
      r = Database.update(new Lead(Id = l.Id, Status = 'Em contato'), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T1: o BDR muda o Status em USER_MODE: ' + r.getErrors());
    Task depois = ler(t.Id);
    Assert.areEqual('Completed', depois.Status, 'T1: "Primeiro contato" concluída.');
    Assert.areEqual(antes.OwnerId, depois.OwnerId, 'T1: dono intacto.');
    Assert.areEqual(antes.ActivityDate, depois.ActivityDate, 'T1: prazo intacto.');
    Assert.areEqual(antes.Subject, depois.Subject, 'T1: Subject intacto.');
    Assert.areEqual('Em contato', statusLead(l.Id), 'T9: a tarefa concluída não move o Lead.');
    for (Task a : doTipo(l.Id, TIPO_AGENDAR)) {
      Assert.areEqual('Open', a.Status, 'T1: a "Agendar reunião" criada pelo 12144 fica aberta.');
    }
  }

  // T2. "Em contato" com "Agendar reunião" aberta -> "Reunião agendada": Completed.
  @IsTest
  static void t2ReuniaoAgendadaConcluiAgendar() {
    Lead l = criar(novoLead('Em contato'));
    List<Task> agendar = doTipo(l.Id, TIPO_AGENDAR);
    if (agendar.isEmpty()) {
      agendar.add(criarTarefa(l.Id, TIPO_AGENDAR, 'Agendar reunião'));
    }

    Test.startTest();
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Reunião agendada', SCO_Data_Reuniao_Agendada__c = amanha()));
    Test.stopTest();

    for (Task t : doTipo(l.Id, TIPO_AGENDAR)) {
      Assert.areEqual('Completed', t.Status, 'T2: "Agendar reunião" concluída.');
    }
    Assert.areEqual('Reunião agendada', statusLead(l.Id), 'T2/T9: Lead continua em "Reunião agendada".');
  }

  // T3. Após não comparecimento, "Reagendar reunião" aberta -> "Reunião agendada" com nova data: Completed.
  @IsTest
  static void t3ReagendamentoConcluido() {
    Lead l = novoLead('Em contato');
    l.SCO_Reagendamentos__c = 1;
    l.SCO_Data_Reuniao_Agendada__c = Datetime.now().addDays(-1);
    criar(l);
    Task reag = criarTarefa(l.Id, TIPO_REAGENDAR, 'Reagendar reunião');

    Test.startTest();
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Reunião agendada', SCO_Data_Reuniao_Agendada__c = amanha()));
    Test.stopTest();

    Assert.areEqual('Completed', ler(reag.Id).Status, 'T3: "Reagendar reunião" concluída.');
    Assert.areEqual('Reunião agendada', statusLead(l.Id), 'T3: Lead em "Reunião agendada".');
  }

  // T4. "Desqualificado" com motivo: as abertas dos três tipos passam a Cancelada;
  // "Confirmar reunião" e tarefa sem tipo SCO ("Retomar contato") ficam abertas.
  @IsTest
  static void t4DesqualificadoCancelaTresTipos() {
    Lead l = criar(novoLead('Em contato'));
    List<Task> ts = new List<Task>{
      novaTarefa(l.Id, TIPO_PRIMEIRO, 'Primeiro contato'),
      novaTarefa(l.Id, TIPO_REAGENDAR, 'Reagendar reunião'),
      novaTarefa(l.Id, TIPO_CONFIRMAR, 'Confirmar reunião'),
      novaTarefa(l.Id, null, 'Retomar contato')
    };
    if (doTipo(l.Id, TIPO_AGENDAR).isEmpty()) {
      ts.add(novaTarefa(l.Id, TIPO_AGENDAR, 'Agendar reunião'));
    }
    insert as system ts;

    Test.startTest();
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Fora do perfil'));
    Test.stopTest();

    for (String tipo : new List<String>{ TIPO_PRIMEIRO, TIPO_AGENDAR, TIPO_REAGENDAR }) {
      List<Task> doT = doTipo(l.Id, tipo);
      Assert.isFalse(doT.isEmpty(), 'T4: existe tarefa do tipo ' + tipo + '.');
      for (Task t : doT) {
        Assert.areEqual('Cancelada', t.Status, 'T4: ' + tipo + ' cancelada.');
      }
    }
    Assert.areEqual('Open', ler(ts[2].Id).Status, 'T4: "Confirmar reunião" não é tocada.');
    Assert.areEqual('Open', ler(ts[3].Id).Status, 'T4: tarefa sem tipo SCO não é tocada.');
    Assert.areEqual('Desqualificado', statusLead(l.Id), 'T4/T9: Lead continua "Desqualificado".');
  }

  // T5. Tarefa já fechada não muda (Cancelada não vira Completed) e "Confirmar reunião" aberta
  // fica aberta. Voltar a "Em contato" não reabre nem recria.
  @IsTest
  static void t5FechadaEConfirmacaoInalteradas() {
    Lead l = criar(novoLead('Em contato'));
    List<Task> existentes = doTipo(l.Id, TIPO_AGENDAR);
    if (existentes.isEmpty()) {
      Task c = novaTarefa(l.Id, TIPO_AGENDAR, 'Agendar reunião');
      c.Status = 'Cancelada';
      insert as system c;
    } else {
      for (Task a : existentes) {
        a.Status = 'Cancelada';
      }
      update as system existentes;
    }
    Task fechada = doTipo(l.Id, TIPO_AGENDAR)[0];
    Datetime modAntes = ler(fechada.Id).SystemModstamp;
    Task conf = criarTarefa(l.Id, TIPO_CONFIRMAR, 'Confirmar reunião');

    Test.startTest();
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Reunião agendada', SCO_Data_Reuniao_Agendada__c = amanha()));
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Em contato'));
    Test.stopTest();

    Task depois = ler(fechada.Id);
    Assert.areEqual('Cancelada', depois.Status, 'T5: tarefa fechada não muda.');
    Assert.areEqual(modAntes, depois.SystemModstamp, 'T5: tarefa fechada nem é regravada.');
    Assert.areEqual('Open', ler(conf.Id).Status, 'T5: "Confirmar reunião" aberta não é tocada.');
    Assert.areEqual(1, doTipo(l.Id, TIPO_AGENDAR).size(), 'T5: voltar o Status não recria a tarefa.');
  }

  // T6. Desqualificado com motivo de agora não ("Sem retorno", ex-nutrição) cancela as abertas
  // de "Primeiro contato", "Agendamento de reunião" e "Reagendamento de reunião".
  @IsTest
  static void t6DesqualificadoAgoraNaoCancelaAbertas() {
    Lead l = criar(novoLead('Em contato'));
    criarTarefa(l.Id, TIPO_PRIMEIRO, 'Primeiro contato');
    criarTarefa(l.Id, TIPO_AGENDAR, 'Agendar reunião');
    criarTarefa(l.Id, TIPO_REAGENDAR, 'Reagendar reunião');

    Test.startTest();
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Sem retorno'));
    Test.stopTest();

    for (String tipo : new List<String>{ TIPO_PRIMEIRO, TIPO_AGENDAR, TIPO_REAGENDAR }) {
      List<Task> doT = doTipo(l.Id, tipo);
      Assert.isFalse(doT.isEmpty(), 'T6: existe tarefa do tipo ' + tipo + '.');
      for (Task t : doT) {
        Assert.areEqual('Cancelada', t.Status, 'T6: ' + tipo + ' cancelada.');
      }
    }
    Assert.areEqual('Desqualificado', statusLead(l.Id), 'T6: Lead continua "Desqualificado".');
  }

  // T7. Lead SOL indo para o mesmo status, com tarefa de tipo SCO aberta: nada muda.
  @IsTest
  static void t7LeadSolNaoMuda() {
    Lead l = new Lead(
      RecordTypeId = rt('SOL'),
      LastName = MARCA + ' Lead SOL',
      Company = MARCA + ' Empresa SOL',
      LeadSource = 'Pago',
      Status = 'Recebido - MQL',
      CNPJ__c = '11222333000181'
    );
    insert as system l;
    Task t = criarTarefa(l.Id, TIPO_PRIMEIRO, 'Primeiro contato');

    Test.startTest();
    update as system new Lead(Id = l.Id, Status = 'Em contato');
    Test.stopTest();

    Assert.areEqual('Open', ler(t.Id).Status, 'T7: Lead de outra BU não aciona o flow.');
  }

  // T8. Volume: 200 Leads "Novo" -> "Em contato" num único update, 200 "Primeiro contato".
  @IsTest
  static void t8Volume200() {
    User bdr = usuario('bdr');
    Id exec = usuario('exec').Id;
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      Lead l = new Lead(
        RecordTypeId = rt('SCO'),
        LastName = MARCA + ' Lead ' + i,
        Company = MARCA + ' Empresa ' + i,
        LeadSource = 'Lista_Outbound',
        Status = 'Novo',
        SCO_Executivo_Responsavel__c = exec
      );
      ls.add(l);
    }
    System.runAs(bdr) {
      insert as system ls;
    }
    List<Task> ts = new List<Task>();
    for (Lead l : ls) {
      Task t = new Task(
        Subject = 'Primeiro contato',
        WhoId = l.Id,
        OwnerId = bdr.Id,
        ActivityDate = Date.today().addDays(2),
        SCO_Tipo_Tarefa__c = TIPO_PRIMEIRO
      );
      ts.add(t);
    }
    insert as system ts;
    for (Lead l : ls) {
      l.Status = 'Em contato';
    }

    Test.startTest();
    System.runAs(bdr) {
      update as system ls;
    }
    Test.stopTest();

    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Task WHERE WhoId IN :ls AND SCO_Tipo_Tarefa__c = :TIPO_PRIMEIRO AND Status = 'Completed' WITH SYSTEM_MODE],
      'T8: 200 "Primeiro contato" concluídas.'
    );
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Lead WHERE Id IN :ls AND Status = 'Em contato' WITH SYSTEM_MODE],
      'T8/T9: os 200 Leads continuam em "Em contato".'
    );
  }

  // T9. "Novo" -> "Reunião agendada" com "Agendar reunião" aberta: ela é concluída e a
  // conclusão (que aciona o SCO_Lead_Em_Contato_Por_Atividade, 12162) não move o Lead.
  @IsTest
  static void t9ConclusaoNaoMoveLead() {
    Lead l = criar(novoLead('Novo'));
    Task a = criarTarefa(l.Id, TIPO_AGENDAR, 'Agendar reunião');
    Task p = criarTarefa(l.Id, TIPO_PRIMEIRO, 'Primeiro contato');

    Test.startTest();
    mudarComoBdr(new Lead(Id = l.Id, Status = 'Reunião agendada', SCO_Data_Reuniao_Agendada__c = amanha()));
    Test.stopTest();

    Assert.areEqual('Completed', ler(a.Id).Status, 'T9: "Agendar reunião" concluída.');
    Assert.areEqual('Open', ler(p.Id).Status, 'T9: "Primeiro contato" não é do ramo "Reunião agendada".');
    Assert.areEqual('Reunião agendada', statusLead(l.Id), 'T9: Lead não volta para "Em contato".');
  }
}
