/**
 * CLICKUP-12144 (US-06) — Tarefas automáticas de prazo da S Company.
 * Cobre os flows SCO_Tarefa_Primeiro_Contato, SCO_Tarefa_Agendar_Reuniao e
 * SCO_Tarefa_Emitir_Proposta, a FLS dos campos novos por persona e o carimbo de
 * BU existente (Acesso_BU_Tarefa_Carimbar).
 *
 * Os Leads são criados por um BDR com papel Comercial_SCO e o dono é trocado
 * por DML: o Lead fica com quem cadastrou, sem interferência do rodízio
 * (CLICKUP-12157). As tarefas são sempre filtradas por SCO_Tipo_Tarefa__c. O
 * prazo esperado é recalculado pela própria SCOPrazoHorasUteisInvocable entre
 * os instantes anterior e posterior ao DML (o flow usa $Flow.CurrentDateTime).
 */
@IsTest
private class SCOTarefasPrazoTest {
  private static final String TIPO_PRIMEIRO = 'Primeiro contato';
  private static final String TIPO_AGENDAR = 'Agendamento de reunião';
  private static final String TIPO_PROPOSTA = 'Emissão de proposta';

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      List<User> us = new List<User>{ novoUsuario('bdra'), novoUsuario('bdrb'), novoUsuario('exec') };
      insert us;
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')]) {
        for (User u : us) {
          psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id));
        }
      }
      // O usuário que roda o teste (admin) não tem FLS nos campos SCO: por
      // convenção, a FLS de campo de BU fica só no PS da BU. Sem ela, o SOQL de
      // verificação acusa "No such column". Recebe o mesmo PS, só no teste.
      Id psSco = [SELECT Id FROM PermissionSet WHERE Name = 'PS_SCO_Comercial'].Id;
      if ([SELECT COUNT() FROM PermissionSetAssignment WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSetId = :psSco] == 0) {
        psas.add(new PermissionSetAssignment(AssigneeId = UserInfo.getUserId(), PermissionSetId = psSco));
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
      FirstName = 'T12144',
      LastName = 'Sco ' + apelido,
      CommunityNickname = ('t12144' + apelido + unico).left(40),
      Alias = ('t4' + apelido).left(8),
      Email = 't12144.' + apelido + '@arnone.invalid',
      Username = 't12144.' + apelido + unico + '@arnone.tarefasprazo.test.invalid',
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
    return [SELECT Id FROM User WHERE LastName = :('Sco ' + apelido) AND FirstName = 'T12144' LIMIT 1];
  }

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id filaSco() {
    return [SELECT Id FROM Group WHERE DeveloperName = 'Fila_Leads_SCO' AND Type = 'Queue' LIMIT 1].Id;
  }

  private static Lead novoLeadSco(String origem, String status) {
    return new Lead(
      RecordTypeId = rt('SCO'),
      LastName = 'T12144 Lead',
      Company = 'T12144 Empresa',
      LeadSource = origem,
      Status = status
    );
  }

  /** BDR cadastra o Lead: fica com ele (dono = criador). */
  private static Lead criarComo(User u, Lead l) {
    System.runAs(u) {
      insert l;
    }
    return l;
  }

  private static List<Task> tarefas(Id whoOuWhat, String tipo) {
    return [
      SELECT Id, OwnerId, Subject, Status, ActivityDate, SCO_Prazo__c, SCO_Tipo_Tarefa__c, WhoId, WhatId, BU_Atividade__c
      FROM Task
      WHERE (WhoId = :whoOuWhat OR WhatId = :whoOuWhat) AND SCO_Tipo_Tarefa__c = :tipo
    ];
  }

  private static Datetime prazo(Datetime origem, Date dataOrigem, Integer horas) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = origem;
    e.dataOrigem = dataOrigem;
    e.horas = horas;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0].prazo;
  }

  /** Prazo dentro da janela [antes, depois] recalculada e Data de vencimento = dia do prazo em São Paulo. */
  private static void assertPrazoNaJanela(Task t, Datetime antes, Datetime depois, Integer horas) {
    Assert.isNotNull(t.SCO_Prazo__c, 'Prazo preenchido.');
    Datetime minimo = prazo(antes, null, horas);
    Datetime maximo = prazo(depois, null, horas);
    Assert.isTrue(
      t.SCO_Prazo__c >= minimo && t.SCO_Prazo__c <= maximo,
      'Prazo ' + t.SCO_Prazo__c + ' fora da janela [' + minimo + ', ' + maximo + '].'
    );
    Assert.areEqual(
      SOLBusinessHoursHelper.dataEm(t.SCO_Prazo__c, 'America/Sao_Paulo'),
      t.ActivityDate,
      'Data de vencimento = dia do prazo em São Paulo.'
    );
  }

  private static Database.LeadConvertResult converter(Id leadId, Id donoId, Boolean semOportunidade) {
    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(leadId);
    lc.setConvertedStatus('Convertido');
    lc.setOwnerId(donoId);
    lc.setDoNotCreateOpportunity(semOportunidade);
    Database.LeadConvertResult r = Database.convertLead(lc, false);
    Assert.isTrue(r.isSuccess(), 'Conversão: ' + String.valueOf(r.getErrors()));
    return r;
  }

  // ============================================================ Primeiro contato

  // T1. BDR cadastra Lead "Pago": dono = criador, nenhuma tarefa.
  // T2. Dono trocado para BDR B: 1 tarefa para B, com tipo, prazo e vencimento.
  // T3. Segunda troca de dono: continua 1 tarefa.
  // T14. A tarefa recebe BU_Atividade__c = SCO (carimbo existente).
  @IsTest
  static void t1t2t3t14PrimeiroContato() {
    User a = usuario('bdra');
    User b = usuario('bdrb');
    User exec = usuario('exec');
    Lead l = criarComo(a, novoLeadSco('Pago', 'Novo'));
    Assert.areEqual(a.Id, [SELECT OwnerId FROM Lead WHERE Id = :l.Id].OwnerId, 'T1: Lead fica com quem cadastrou.');
    Assert.areEqual(0, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T1: dono = criador não gera tarefa.');

    Test.startTest();
    Datetime antes = Datetime.now();
    update new Lead(Id = l.Id, OwnerId = b.Id);
    Datetime depois = Datetime.now();
    List<Task> ts = tarefas(l.Id, TIPO_PRIMEIRO);
    Assert.areEqual(1, ts.size(), 'T2: uma tarefa "Primeiro contato".');

    update new Lead(Id = l.Id, OwnerId = exec.Id);
    Test.stopTest();

    Task t = ts[0];
    Assert.areEqual(b.Id, t.OwnerId, 'T2: dono da tarefa = novo dono do Lead.');
    Assert.areEqual('Primeiro contato', t.Subject, 'T2: Subject.');
    Assert.areEqual(TIPO_PRIMEIRO, t.SCO_Tipo_Tarefa__c, 'T2: tipo.');
    Assert.areEqual(l.Id, t.WhoId, 'T2: vinculada ao Lead.');
    Assert.areEqual('Open', t.Status, 'T2: status padrão da org.');
    assertPrazoNaJanela(t, antes, depois, 9);
    Assert.areEqual('SCO', t.BU_Atividade__c, 'T14: BU carimbada pelo Acesso_BU_Tarefa_Carimbar.');
    Assert.areEqual(1, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T3: segunda troca de dono não duplica.');
  }

  // T4. Origem outbound com troca de dono: nenhuma tarefa.
  @IsTest
  static void t4OutboundNaoGera() {
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Lista_Outbound', 'Novo'));
    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = usuario('bdrb').Id);
    Test.stopTest();
    Assert.areEqual(0, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T4: outbound nunca gera "Primeiro contato".');
  }

  // T5. Lead colocado na fila por update; BDR B assume: 1 tarefa para B.
  @IsTest
  static void t5AssumirDaFila() {
    User b = usuario('bdrb');
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Organico_Site', 'Novo'));
    update new Lead(Id = l.Id, OwnerId = filaSco());
    Assert.areEqual(0, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T5: Lead na fila não gera.');

    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = b.Id);
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_PRIMEIRO);
    Assert.areEqual(1, ts.size(), 'T5: BDR assume da fila gera 1 tarefa.');
    Assert.areEqual(b.Id, ts[0].OwnerId, 'T5: dono = BDR que assumiu.');
  }

  // ============================================================ Agendar reunião

  // T6. "Novo" -> "Em contato": 1 tarefa "Agendar reunião" para o dono, +18h úteis.
  // T7. "Em contato" -> "Em nutrição" -> "Em contato": continua 1 tarefa.
  @IsTest
  static void t6t7AgendarReuniao() {
    User a = usuario('bdra');
    Lead l = criarComo(a, novoLeadSco('Indicacao', 'Novo'));

    Test.startTest();
    Datetime antes = Datetime.now();
    System.runAs(a) {
      update new Lead(Id = l.Id, Status = 'Em contato');
    }
    Datetime depois = Datetime.now();
    System.runAs(a) {
      update new Lead(
        Id = l.Id,
        Status = 'Em nutrição',
        SCO_Motivo_Nutricao__c = 'Sem retorno',
        SCO_Data_Retomada__c = Date.today().addDays(30)
      );
      update new Lead(Id = l.Id, Status = 'Em contato');
    }
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_AGENDAR);
    Assert.areEqual(1, ts.size(), 'T6/T7: uma única tarefa "Agendar reunião".');
    Assert.areEqual(a.Id, ts[0].OwnerId, 'T6: dono = dono do Lead.');
    Assert.areEqual('Agendar reunião', ts[0].Subject, 'T6: Subject.');
    assertPrazoNaJanela(ts[0], antes, depois, 18);
    Assert.areEqual('Em contato', [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'T7: Lead voltou a "Em contato".');
  }

  // T8. Lead na fila entra em "Em contato": nenhuma tarefa; BDR assume: 1 tarefa.
  @IsTest
  static void t8FilaEmContatoDepoisAssume() {
    User b = usuario('bdrb');
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Lista_Outbound', 'Novo'));
    update new Lead(Id = l.Id, OwnerId = filaSco());
    update new Lead(Id = l.Id, Status = 'Em contato');
    Assert.areEqual(0, tarefas(l.Id, TIPO_AGENDAR).size(), 'T8: Lead em fila não gera.');

    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = b.Id);
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_AGENDAR);
    Assert.areEqual(1, ts.size(), 'T8: BDR assume e a tarefa nasce.');
    Assert.areEqual(b.Id, ts[0].OwnerId, 'T8: dono = BDR que assumiu.');
  }

  // ============================================================ Emitir proposta

  // T9. Conversão com Oportunidade e reunião realizada no passado: 1 tarefa na
  // Oportunidade, WhoId = Contato, dono = dono da Oportunidade, vence às 17h do
  // dia útil seguinte à reunião. Prova que o flow after-save roda no convertLead.
  @IsTest
  static void t9ConversaoComOportunidade() {
    User exec = usuario('exec');
    Date reuniao = Date.today().addDays(-3);
    Lead l = novoLeadSco('Parceiro', 'Em contato');
    l.SCO_Data_Reuniao_Realizada__c = reuniao;
    criarComo(usuario('bdra'), l);

    Test.startTest();
    Database.LeadConvertResult r = converter(l.Id, exec.Id, false);
    Test.stopTest();

    List<Task> ts = tarefas(r.getOpportunityId(), TIPO_PROPOSTA);
    Assert.areEqual(1, ts.size(), 'T9: uma tarefa "Emitir proposta" — o flow disparou na conversão.');
    Task t = ts[0];
    Opportunity o = [SELECT OwnerId FROM Opportunity WHERE Id = :r.getOpportunityId()];
    Assert.areEqual(r.getOpportunityId(), t.WhatId, 'T9: WhatId = Oportunidade.');
    Assert.areEqual(r.getContactId(), t.WhoId, 'T9: WhoId = Contato convertido.');
    Assert.areEqual(o.OwnerId, t.OwnerId, 'T9: dono = dono da Oportunidade.');
    Assert.areEqual(exec.Id, t.OwnerId, 'T9: dono informado na conversão.');
    Assert.areEqual('Emitir proposta', t.Subject, 'T9: Subject.');
    Assert.areEqual(prazo(null, reuniao, 9), t.SCO_Prazo__c, 'T9: prazo recalculado pela invocable.');
    Assert.areEqual('17:00', t.SCO_Prazo__c.format('HH:mm', 'America/Sao_Paulo'), 'T9: vence às 17h.');
    Assert.isTrue(t.ActivityDate > reuniao, 'T9: vencimento depois do dia da reunião.');
    Assert.isTrue(
      SOLBusinessHoursHelper.ehDiaUtil(
        [SELECT Id FROM BusinessHours WHERE Name = :SCOPrazoHorasUteisInvocable.HORARIO_PADRAO].Id,
        t.ActivityDate
      ),
      'T9: vencimento em dia útil.'
    );
  }

  // T10. Conversão sem Oportunidade: nenhuma tarefa "Emissão de proposta".
  @IsTest
  static void t10ConversaoSemOportunidade() {
    Lead l = novoLeadSco('Pago', 'Em contato');
    l.SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-1);
    criarComo(usuario('bdra'), l);

    Test.startTest();
    Database.LeadConvertResult r = converter(l.Id, usuario('exec').Id, true);
    Test.stopTest();

    Assert.isNull(r.getOpportunityId(), 'T10: sem Oportunidade.');
    Assert.areEqual(0, tarefas(r.getContactId(), TIPO_PROPOSTA).size(), 'T10: sem tarefa.');
  }

  // T11. Conversão com data da reunião vazia: prazo a partir da data da conversão.
  @IsTest
  static void t11ConversaoSemDataReuniao() {
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Pago', 'Em contato'));

    Test.startTest();
    Database.LeadConvertResult r = converter(l.Id, usuario('exec').Id, false);
    Test.stopTest();

    List<Task> ts = tarefas(r.getOpportunityId(), TIPO_PROPOSTA);
    Assert.areEqual(1, ts.size(), 'T11: uma tarefa.');
    Assert.areEqual(prazo(null, Date.today(), 9), ts[0].SCO_Prazo__c, 'T11: prazo a partir da data da conversão.');
  }

  // ============================================================ isolamento, volume e acesso

  // T12. Lead SOL com troca de dono e mudança de status: nenhuma tarefa SCO.
  @IsTest
  static void t12LeadSolNaoGera() {
    Lead l = new Lead(
      RecordTypeId = rt('SOL'),
      LastName = 'T12144 Lead SOL',
      Company = 'T12144 Empresa SOL',
      LeadSource = 'Pago',
      Status = 'Recebido - MQL',
      CNPJ__c = '11222333000181'
    );
    insert l;

    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = usuario('bdrb').Id);
    update new Lead(Id = l.Id, Status = 'Captação - Contato');
    Test.stopTest();

    Assert.areEqual(
      0,
      [SELECT COUNT() FROM Task WHERE WhoId = :l.Id AND SCO_Tipo_Tarefa__c != NULL],
      'T12: Lead SOL nunca gera tarefa SCO.'
    );
  }

  // T13. 200 Leads "Novo" -> "Em contato" num único update: 200 tarefas.
  @IsTest
  static void t13Volume200() {
    User a = usuario('bdra');
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      Lead l = novoLeadSco('Lista_Outbound', 'Novo');
      l.LastName = 'T12144 Lead ' + i;
      ls.add(l);
    }
    System.runAs(a) {
      insert ls;
      for (Lead l : ls) {
        l.Status = 'Em contato';
      }

      Test.startTest();
      update ls;
      Test.stopTest();
    }

    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Task WHERE WhoId IN :ls AND SCO_Tipo_Tarefa__c = :TIPO_AGENDAR],
      'T13: 200 tarefas "Agendar reunião".'
    );
  }

  // Persona: BDR lê os campos novos, sem poder editá-los (FLS por DML no PS_SCO_Comercial).
  @IsTest
  static void personaLeSemEditar() {
    User b = usuario('bdrb');
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Pago', 'Novo'));
    update new Lead(Id = l.Id, OwnerId = b.Id);

    System.runAs(b) {
      Assert.isTrue(Schema.SObjectType.Task.fields.SCO_Prazo__c.isAccessible(), 'BDR lê o Prazo.');
      Assert.isTrue(Schema.SObjectType.Task.fields.SCO_Tipo_Tarefa__c.isAccessible(), 'BDR lê o Tipo.');
      Assert.isFalse(Schema.SObjectType.Task.fields.SCO_Prazo__c.isUpdateable(), 'BDR não edita o Prazo.');
      Assert.isFalse(Schema.SObjectType.Task.fields.SCO_Tipo_Tarefa__c.isUpdateable(), 'BDR não edita o Tipo.');
      List<Task> ts = [
        SELECT Id, SCO_Prazo__c, SCO_Tipo_Tarefa__c
        FROM Task
        WHERE WhoId = :l.Id AND SCO_Tipo_Tarefa__c = :TIPO_PRIMEIRO
        WITH USER_MODE
      ];
      Assert.areEqual(1, ts.size(), 'BDR vê a própria tarefa em user mode.');
      Assert.isNotNull(ts[0].SCO_Prazo__c, 'BDR lê o prazo em user mode.');
    }
  }
}
