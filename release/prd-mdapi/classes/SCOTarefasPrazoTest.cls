/**
 * CLICKUP-12144 (US-06) — Tarefas automáticas de prazo da S Company.
 * Cobre os flows SCO_Tarefa_Primeiro_Contato, SCO_Tarefa_Agendar_Reuniao e
 * SCO_Tarefa_Emitir_Proposta, a FLS dos campos novos por persona e o carimbo de
 * BU existente (Acesso_BU_Tarefa_Carimbar).
 *
 * Adendo (decisão 1b do PO): todo Lead SCO inbound passa pelo rodízio real do
 * CLICKUP-12157, aqui determinístico com grupos de teste via
 * SCORodizioService.grupoOverride. Leads que não tratam de "Primeiro contato"
 * usam origem Lista_Outbound ("Fora do rodízio": ficam com quem cadastrou).
 * API 67.0: Apex roda em user context por padrão e o admin que executa o
 * teste não tem FLS nos campos de BU (ficam só no PS da BU). Por isso as
 * consultas de VERIFICAÇÃO usam WITH SYSTEM_MODE; o acesso por persona é
 * provado à parte, em USER_MODE dentro de System.runAs.
 * As tarefas são sempre filtradas por SCO_Tipo_Tarefa__c. O
 * prazo esperado é recalculado pela própria SCOPrazoHorasUteisInvocable entre
 * os instantes anterior e posterior ao DML (o flow usa $Flow.CurrentDateTime).
 */
@IsTest
private class SCOTarefasPrazoTest {
  private static final String TIPO_PRIMEIRO = 'Primeiro contato';
  private static final String TIPO_AGENDAR = 'Agendamento de reunião';
  private static final String TIPO_PROPOSTA = 'Emissão de proposta';
  private static final String GRUPO_SO_A = 'T12144_Rodizio_So_A';
  private static final String GRUPO_SO_B = 'T12144_Rodizio_So_B';
  private static final String GRUPO_VAZIO = 'T12144_Rodizio_Vazio';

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
      insert psas;

      // Grupos de teste do rodízio (CLICKUP-12157), via SCORodizioService.grupoOverride:
      // não dependem dos membros reais do SCO_Rodizio_BDR.
      List<Group> gs = new List<Group>{
        new Group(Name = 'T12144 So B', DeveloperName = GRUPO_SO_B, Type = 'Regular'),
        new Group(Name = 'T12144 So A', DeveloperName = GRUPO_SO_A, Type = 'Regular'),
        new Group(Name = 'T12144 Vazio', DeveloperName = GRUPO_VAZIO, Type = 'Regular')
      };
      insert gs;
      Map<String, Id> porApelido = new Map<String, Id>();
      for (User u : us) {
        porApelido.put(u.LastName.removeStart('Sco '), u.Id);
      }
      insert new List<GroupMember>{
        new GroupMember(GroupId = gs[0].Id, UserOrGroupId = porApelido.get('bdrb')),
        new GroupMember(GroupId = gs[1].Id, UserOrGroupId = porApelido.get('bdra'))
      };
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

  /** Rodízio determinístico: grupo de teste e estado SCO_BDR ativo, em vigência desde ontem (12157). */
  private static void rodizioCom(String grupo) {
    rodizioCom(grupo, System.now().addDays(-1));
  }

  private static void rodizioCom(String grupo, Datetime inicioVigencia) {
    SCORodizioService.grupoOverride = grupo;
    // API 67.0: Apex roda em user context por padrão e o admin do teste não tem
    // FLS no estado do rodízio. Dado de preparo, então grava em system mode.
    insert as system new SOL_Distribuicao_Estado__c(
      Name = 'SCO_BDR',
      Chave__c = 'SCO_BDR',
      Ativo__c = true,
      Total_Distribuido__c = 0,
      Inicio_Vigencia__c = inicioVigencia
    );
  }

  private static Lead ler(Id leadId) {
    return [SELECT Id, OwnerId, SCO_Distribuicao__c FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE];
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
      WITH SYSTEM_MODE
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
    // CLICKUP-12122: a conversão roda como o dono do Lead (persona S Company, que tem acesso
    // ao Lead), cujo único tipo de Oportunidade é o S.Company; o admin tem vários tipos e o
    // padrão Master, que a VR Opportunity.SCO_Conversao_Exige_Tipo_SCO barra.
    Id donoLead = [SELECT OwnerId FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE].OwnerId;
    Database.LeadConvertResult r;
    System.runAs(new User(Id = donoLead)) {
      r = Database.convertLead(lc, false);
    }
    Assert.isTrue(r.isSuccess(), 'Conversão: ' + String.valueOf(r.getErrors()));
    return r;
  }

  // ============================================================ Primeiro contato

  // T1. BDR A cria Lead "Pago" -> o rodízio (grupo só com B) dá o Lead a B ->
  //     1 tarefa para B, com tipo, prazo e vencimento.
  // T3. Nova troca de dono: continua 1 tarefa (idempotência).
  // T14. A tarefa recebe BU_Atividade__c = SCO (carimbo existente).
  @IsTest
  static void t1t3t14RodizioDaAoBdrB() {
    User a = usuario('bdra');
    User b = usuario('bdrb');
    rodizioCom(GRUPO_SO_B);
    Test.startTest();
    Datetime antes = Datetime.now();
    Lead l = criarComo(a, novoLeadSco('Pago', 'Novo'));
    Datetime depois = Datetime.now();
    Lead d = ler(l.Id);
    Assert.areEqual(b.Id, d.OwnerId, 'T1: o rodízio dá o Lead a B.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'T1: distribuição "Rodízio".');
    List<Task> ts = tarefas(l.Id, TIPO_PRIMEIRO);
    Assert.areEqual(1, ts.size(), 'T1: uma tarefa "Primeiro contato".');

    update new Lead(Id = l.Id, OwnerId = usuario('exec').Id);
    Test.stopTest();

    Task t = ts[0];
    Assert.areEqual(b.Id, t.OwnerId, 'T1: dono da tarefa = BDR sorteado.');
    Assert.areEqual('Primeiro contato', t.Subject, 'T1: Subject.');
    Assert.areEqual(TIPO_PRIMEIRO, t.SCO_Tipo_Tarefa__c, 'T1: tipo.');
    Assert.areEqual(l.Id, t.WhoId, 'T1: vinculada ao Lead.');
    Assert.areEqual('Open', t.Status, 'T1: status padrão da org.');
    assertPrazoNaJanela(t, antes, depois, 9);
    Assert.areEqual('SCO', t.BU_Atividade__c, 'T14: BU carimbada pelo Acesso_BU_Tarefa_Carimbar.');
    Assert.areEqual(1, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T3: nova troca de dono não duplica.');
  }

  // T2. Grupo só com A; A cria Lead "Pago" -> o rodízio devolve a A -> 1 tarefa para A.
  @IsTest
  static void t2RodizioDevolveAoCriador() {
    User a = usuario('bdra');
    rodizioCom(GRUPO_SO_A);
    Test.startTest();
    Lead l = criarComo(a, novoLeadSco('Pago', 'Novo'));
    Test.stopTest();
    Lead d = ler(l.Id);
    Assert.areEqual(a.Id, d.OwnerId, 'T2: o rodízio devolve o Lead ao criador.');
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'T2: distribuição "Rodízio".');
    List<Task> ts = tarefas(l.Id, TIPO_PRIMEIRO);
    Assert.areEqual(1, ts.size(), 'T2: uma tarefa mesmo com dono = criador.');
    Assert.areEqual(a.Id, ts[0].OwnerId, 'T2: tarefa para A.');
  }

  // T4. "Lista_Outbound" ("Fora do rodízio") com troca de dono: nenhuma tarefa.
  @IsTest
  static void t4OutboundNaoGera() {
    rodizioCom(GRUPO_SO_B);
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Lista_Outbound', 'Novo'));
    Assert.areEqual('Fora do rodízio', ler(l.Id).SCO_Distribuicao__c, 'T4: outbound fica fora do rodízio.');
    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = usuario('bdrb').Id);
    Test.stopTest();
    Assert.areEqual(0, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T4: outbound nunca gera "Primeiro contato".');
  }

  // T5. Grupo vazio -> fila ("Contingência") sem tarefa; BDR B assume -> 1 tarefa para B.
  @IsTest
  static void t5ContingenciaDepoisAssume() {
    User b = usuario('bdrb');
    rodizioCom(GRUPO_VAZIO);
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Organico_Site', 'Novo'));
    Lead d = ler(l.Id);
    Assert.areEqual(filaSco(), d.OwnerId, 'T5: sem BDR no grupo, o Lead vai para a fila.');
    Assert.areEqual('Contingência', d.SCO_Distribuicao__c, 'T5: distribuição "Contingência".');
    Assert.areEqual(0, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T5: Lead na fila não gera.');

    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = b.Id);
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_PRIMEIRO);
    Assert.areEqual(1, ts.size(), 'T5: BDR assume da fila e a tarefa nasce.');
    Assert.areEqual(b.Id, ts[0].OwnerId, 'T5: dono = BDR que assumiu.');
  }

  // T5b. Lead "Pago" anterior à vigência do rodízio (SCO_Distribuicao__c vazio)
  //      com troca de dono: nenhuma tarefa. Mesmo padrão do SCODistribuicaoLeadTest
  //      (T16): vigência no futuro, então o Lead criado agora é "anterior" a ela.
  @IsTest
  static void t5bLeadAnteriorAVigenciaNaoGera() {
    rodizioCom(GRUPO_SO_B, System.now().addDays(1));
    User a = usuario('bdra');
    Lead l = criarComo(a, novoLeadSco('Pago', 'Novo'));
    Lead antes = ler(l.Id);
    Assert.isNull(antes.SCO_Distribuicao__c, 'T5b: anterior à vigência, sem distribuição.');
    Assert.areEqual(a.Id, antes.OwnerId, 'T5b: fica com quem cadastrou.');

    Test.startTest();
    update new Lead(Id = l.Id, OwnerId = usuario('bdrb').Id);
    Test.stopTest();

    Assert.isNull(ler(l.Id).SCO_Distribuicao__c, 'T5b: Lead antigo segue sem distribuição.');
    Assert.areEqual(0, tarefas(l.Id, TIPO_PRIMEIRO).size(), 'T5b: Lead antigo não gera.');
  }

  // ============================================================ Agendar reunião

  // T6. "Novo" -> "Em contato": 1 tarefa "Agendar reunião" para o dono, +18h úteis.
  // T7. "Em contato" -> "Desqualificado" (Sem retorno) -> "Em contato": continua 1 tarefa.
  @IsTest
  static void t6t7AgendarReuniao() {
    User a = usuario('bdra');
    Lead l = criarComo(a, novoLeadSco('Lista_Outbound', 'Novo'));

    Test.startTest();
    Datetime antes = Datetime.now();
    System.runAs(a) {
      update new Lead(Id = l.Id, Status = 'Em contato');
    }
    Datetime depois = Datetime.now();
    System.runAs(a) {
      // 14/12/2026: "Em nutrição" saiu do funil SCO; o "agora não" é Desqualificado com motivo "Sem retorno".
      update new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Sem retorno');
      update new Lead(Id = l.Id, Status = 'Em contato');
    }
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_AGENDAR);
    Assert.areEqual(1, ts.size(), 'T6/T7: uma única tarefa "Agendar reunião".');
    Assert.areEqual(a.Id, ts[0].OwnerId, 'T6: dono = dono do Lead.');
    Assert.areEqual('Agendar reunião', ts[0].Subject, 'T6: Subject.');
    assertPrazoNaJanela(ts[0], antes, depois, 18);
    Assert.areEqual('Em contato', [SELECT Status FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE].Status, 'T7: Lead voltou a "Em contato".');
  }

  // T8. Lead na fila por contingência entra em "Em contato": nenhuma "Agendar
  //     reunião"; BDR assume: 1 tarefa.
  @IsTest
  static void t8ContingenciaEmContatoDepoisAssume() {
    User b = usuario('bdrb');
    rodizioCom(GRUPO_VAZIO);
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Pago', 'Novo'));
    Assert.areEqual('Contingência', ler(l.Id).SCO_Distribuicao__c, 'T8: Lead em contingência.');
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
    Lead l = novoLeadSco('Lista_Outbound', 'Em contato');
    l.SCO_Data_Reuniao_Realizada__c = reuniao;
    criarComo(usuario('bdra'), l);

    Test.startTest();
    Database.LeadConvertResult r = converter(l.Id, exec.Id, false);
    Test.stopTest();

    List<Task> ts = tarefas(r.getOpportunityId(), TIPO_PROPOSTA);
    Assert.areEqual(1, ts.size(), 'T9: uma tarefa "Emitir proposta" — o flow disparou na conversão.');
    Task t = ts[0];
    Opportunity o = [SELECT OwnerId FROM Opportunity WHERE Id = :r.getOpportunityId() WITH SYSTEM_MODE];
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
    Lead l = novoLeadSco('Lista_Outbound', 'Em contato');
    l.SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-1);
    criarComo(usuario('bdra'), l);

    Test.startTest();
    Database.LeadConvertResult r = converter(l.Id, usuario('exec').Id, true);
    Test.stopTest();

    Assert.isNull(r.getOpportunityId(), 'T10: sem Oportunidade.');
    Assert.areEqual(0, tarefas(r.getContactId(), TIPO_PROPOSTA).size(), 'T10: sem tarefa.');
  }

  // T11. Reunião realizada no dia da conversão: prazo a partir da data da conversão.
  // CLICKUP-12122: a conversão sem a data da reunião realizada passou a ser barrada pela VR
  // Lead.SCO_Conversao_Exige_Reuniao_Realizada; o cenário "data vazia" deixou de existir.
  @IsTest
  static void t11ConversaoSemDataReuniao() {
    Lead l = novoLeadSco('Lista_Outbound', 'Em contato');
    l.SCO_Data_Reuniao_Realizada__c = Date.today();
    criarComo(usuario('bdra'), l);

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
      [SELECT COUNT() FROM Task WHERE WhoId = :l.Id AND SCO_Tipo_Tarefa__c != NULL WITH SYSTEM_MODE],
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
      [SELECT COUNT() FROM Task WHERE WhoId IN :ls AND SCO_Tipo_Tarefa__c = :TIPO_AGENDAR WITH SYSTEM_MODE],
      'T13: 200 tarefas "Agendar reunião".'
    );
  }

  // Persona: BDR lê os campos novos, sem poder editá-los (FLS por DML no PS_SCO_Comercial).
  @IsTest
  static void personaLeSemEditar() {
    User b = usuario('bdrb');
    rodizioCom(GRUPO_SO_B);
    Lead l = criarComo(usuario('bdra'), novoLeadSco('Pago', 'Novo'));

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
