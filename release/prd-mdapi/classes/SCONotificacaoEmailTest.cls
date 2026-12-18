/**
 * CLICKUP-12145 (US-07) — Notificações e alertas por e-mail da S Company.
 * Cobre SCONotificacaoEmailService, SCONotificacaoEmailInvocable e os flows
 * SCO_Notificar_Tarefa_Criada, SCO_Tarefa_Calcular_Alerta_Metade,
 * SCO_Notificar_Executivo, SCO_Oportunidade_Marcar_Movimentacao,
 * SCO_Oportunidade_Movimentacao_Por_Tarefa e
 * SCO_Oportunidade_Movimentacao_Por_Evento. Os scheduled paths
 * (SCO_Tarefa_Alerta_Metade_Prazo e SCO_Oportunidade_Parada) não rodam em
 * Apex: o serviço é chamado direto com o tipo e os Ids.
 *
 * E-mails são medidos pela diferença de Limits.getEmailInvocations() em volta
 * da ação e pelas mensagens montadas (SCONotificacaoEmailService.mensagensMontadas),
 * filtradas por destinatário e assunto: outras automações (CLICKUP-12159,
 * 12161) também enviam e-mails na mesma transação.
 *
 * API 67.0: Apex roda em user context. Verificações em WITH SYSTEM_MODE;
 * preparo de dados com campos sem FLS do admin em `as system`; acesso por
 * persona provado em System.runAs + USER_MODE.
 */
@IsTest
private class SCONotificacaoEmailTest {
  private static final String PREFIXO = 't12145.';
  private static final String DOMINIO = '@arnone.notif12145.test.invalid';
  private static final String GRUPO_EXEC = 'T12145_Rodizio_Exec';
  private static final String FUSO = 'America/Sao_Paulo';
  private static final String FORMATO = 'dd/MM/yyyy HH:mm';
  private static final String ASSUNTO_AGENDAR = 'S Company — Nova tarefa: Agendar reunião';

  // ---------------------------------------------------------------- setup

  @TestSetup
  static void setup() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Id perfilPadrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id;
      Map<String, Id> papeis = new Map<String, Id>();
      for (UserRole r : [
        SELECT Id, DeveloperName
        FROM UserRole
        WHERE DeveloperName IN ('Comercial_SCO', 'Diretoria_SCO', 'Comercial_SOL')
      ]) {
        papeis.put(r.DeveloperName, r.Id);
      }
      List<User> us = new List<User>{
        usuario('bdra', perfilPadrao, papeis.get('Comercial_SCO'), 'SCO'),
        usuario('bdrb', perfilPadrao, papeis.get('Comercial_SCO'), 'SCO'),
        usuario('execa', perfilPadrao, papeis.get('Comercial_SCO'), 'SCO'),
        usuario('execb', perfilPadrao, papeis.get('Comercial_SCO'), 'SCO'),
        usuario('diretora', perfilPadrao, papeis.get('Diretoria_SCO'), 'SCO'),
        usuario('sol', perfilPadrao, papeis.get('Comercial_SOL'), 'SOL')
      };
      insert us;

      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor', 'PS_Cargo_Gestor', 'PS_SOL_Comercial')
      ]) {
        ps.put(p.Name, p.Id);
      }
      List<PermissionSetAssignment> psa = new List<PermissionSetAssignment>();
      for (User u : us) {
        if (u.Username.startsWith(PREFIXO + 'sol')) {
          if (ps.containsKey('PS_SOL_Comercial')) {
            psa.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_SOL_Comercial')));
          }
          continue;
        }
        psa.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_SCO_Comercial')));
        psa.add(
          new PermissionSetAssignment(
            AssigneeId = u.Id,
            PermissionSetId = u.Username.startsWith(PREFIXO + 'diretora') ? ps.get('PS_Cargo_Gestor') : ps.get('PS_Cargo_Vendedor')
          )
        );
      }
      insert psa;

      // Grupo de teste do rodízio de executivos (CLICKUP-12161) só com o Executivo A.
      Group g = new Group(Name = 'T12145 Rodizio Exec', DeveloperName = GRUPO_EXEC, Type = 'Regular');
      insert g;
      insert new GroupMember(GroupId = g.Id, UserOrGroupId = us[2].Id);
    }
  }

  private static User usuario(String apelido, Id perfil, Id papel, String departamento) {
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'T12145',
      LastName = 'Notif ' + apelido,
      Alias = ('t5' + apelido).left(8),
      Email = 't12145.' + apelido + '@arnone.invalid',
      Username = PREFIXO + apelido + '.' + unico + DOMINIO,
      ProfileId = perfil,
      UserRoleId = papel,
      Department = departamento,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  // ---------------------------------------------------------------- apoio

  private static User persona(String apelido) {
    return [SELECT Id FROM User WHERE Username LIKE :(PREFIXO + apelido + '.%') LIMIT 1];
  }

  private static Id rtLead(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Lead novoLead(Integer i) {
    return new Lead(
      RecordTypeId = rtLead('SCO'),
      FirstName = 'T12145',
      LastName = 'Lead ' + i,
      Company = 'Empresa 12145 ' + i,
      Email = 'lead12145.' + i + '.' + Math.abs(Crypto.getRandomInteger()) + '@notif12145.invalid',
      LeadSource = 'Lista_Outbound',
      Status = 'Novo'
    );
  }

  /** Lead SCO cadastrado pelo BDR A (fica com ele: Lista_Outbound está fora do rodízio). */
  private static Lead leadDoBdr(Integer i) {
    Lead l = novoLead(i);
    System.runAs(persona('bdra')) {
      insert l;
    }
    return l;
  }

  private static Opportunity novaOpp(String rt, String nome, Id dono) {
    Opportunity o = new Opportunity(
      RecordTypeId = rtOpp(rt),
      Name = nome,
      StageName = 'Qualificação',
      CloseDate = Date.today().addDays(30),
      OwnerId = dono
    );
    insert as system o;
    return o;
  }

  private static Integer contar(Id destinatario, String assunto) {
    return mensagens(destinatario, assunto).size();
  }

  private static List<Messaging.SingleEmailMessage> mensagens(Id destinatario, String assunto) {
    List<Messaging.SingleEmailMessage> ms = new List<Messaging.SingleEmailMessage>();
    for (Messaging.SingleEmailMessage m : SCONotificacaoEmailService.mensagensMontadas) {
      if (m.getTargetObjectId() == destinatario && m.getSubject() == assunto) {
        ms.add(m);
      }
    }
    return ms;
  }

  private static Integer contarAssunto(String assunto) {
    Integer n = 0;
    for (Messaging.SingleEmailMessage m : SCONotificacaoEmailService.mensagensMontadas) {
      if (m.getSubject() == assunto) {
        n++;
      }
    }
    return n;
  }

  private static String link(Id registro) {
    return URL.getOrgDomainUrl().toExternalForm() + '/' + registro;
  }

  private static Task lerTarefa(Id tarefaId) {
    return [
      SELECT Id, CreatedDate, Status, SCO_Prazo__c, SCO_Alerta_Metade_Prazo__c, SCO_Alerta_Metade_Enviado__c, BU_Atividade__c
      FROM Task
      WHERE Id = :tarefaId
      WITH SYSTEM_MODE
    ];
  }

  private static Datetime ultimaMovimentacao(Id oppId) {
    return [SELECT SCO_Ultima_Movimentacao__c FROM Opportunity WHERE Id = :oppId WITH SYSTEM_MODE].SCO_Ultima_Movimentacao__c;
  }

  private static Datetime metade(Datetime inicio, Datetime prazo) {
    SCOMetadePrazoInvocable.Entrada e = new SCOMetadePrazoInvocable.Entrada();
    e.inicio = inicio;
    e.prazo = prazo;
    return SCOMetadePrazoInvocable.calcular(new List<SCOMetadePrazoInvocable.Entrada>{ e })[0].momento;
  }

  private static Boolean semRemetentePadrao() {
    return [
      SELECT COUNT()
      FROM OrgWideEmailAddress
      WHERE Purpose IN ('DefaultNoreply', 'UserSelectionAndDefaultNoReply')
      WITH SYSTEM_MODE
    ] == 0;
  }

  // ---------------------------------------------------------------- tarefa criada

  // E1. SCO_Tarefa_Agendar_Reuniao cria a tarefa (Novo -> Em contato) -> 1 e-mail ao dono.
  @IsTest
  static void e01TarefaAutomaticaEnviaAoDono() {
    User a = persona('bdra');
    Lead l = leadDoBdr(1);
    Integer chamadas;

    Test.startTest();
    System.runAs(a) {
      Integer antes = Limits.getEmailInvocations();
      update new Lead(Id = l.Id, Status = 'Em contato');
      chamadas = Limits.getEmailInvocations() - antes;
    }
    Test.stopTest();

    Task t = [
      SELECT Id, SCO_Prazo__c
      FROM Task
      WHERE WhoId = :l.Id AND SCO_Tipo_Tarefa__c = 'Agendamento de reunião'
      WITH SYSTEM_MODE
    ];
    List<Messaging.SingleEmailMessage> ms = mensagens(a.Id, ASSUNTO_AGENDAR);
    Assert.areEqual(1, ms.size(), 'E1: um e-mail ao dono da tarefa.');
    Assert.areEqual(1, chamadas, 'E1: uma chamada de sendEmail.');
    String corpo = ms[0].getPlainTextBody();
    String nome = [SELECT Name FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE].Name;
    Assert.isTrue(corpo.contains('Assunto: Agendar reunião'), 'E1: assunto no corpo. ' + corpo);
    Assert.isTrue(corpo.contains('Tipo: Agendamento de reunião'), 'E1: tipo no corpo. ' + corpo);
    Assert.isTrue(corpo.contains('Prazo: ' + t.SCO_Prazo__c.format(FORMATO, FUSO)), 'E1: prazo em São Paulo. ' + corpo);
    Assert.isTrue(corpo.contains('Registro: ' + nome), 'E1: nome do Lead. ' + corpo);
    Assert.isTrue(corpo.contains(link(l.Id)), 'E1: link do Lead. ' + corpo);
    Assert.isFalse(ms[0].getSaveAsActivity(), 'E1: sem registrar atividade.');
  }

  // E2. Diretora cria tarefa manual para o BDR A -> 1 e-mail ao BDR A.
  // E5. Editar a tarefa não reenvia.
  @IsTest
  static void e02e05ManualDeOutraPessoaEnviaEEdicaoNaoReenvia() {
    User a = persona('bdra');
    Lead l = leadDoBdr(2);
    String assunto = 'T12145 Manual Diretora';
    Task t = new Task(Subject = assunto, OwnerId = a.Id, WhoId = l.Id, ActivityDate = Date.newInstance(2027, 3, 4));

    Test.startTest();
    System.runAs(persona('diretora')) {
      insert t;
    }
    Integer depoisCriacao = SCONotificacaoEmailService.mensagensMontadas.size();
    Integer chamadasEdicao;
    System.runAs(persona('diretora')) {
      Integer antes = Limits.getEmailInvocations();
      update new Task(Id = t.Id, Description = 'Edição 12145');
      chamadasEdicao = Limits.getEmailInvocations() - antes;
    }
    Test.stopTest();

    List<Messaging.SingleEmailMessage> ms = mensagens(a.Id, 'S Company — Nova tarefa: ' + assunto);
    Assert.areEqual(1, ms.size(), 'E2: um e-mail ao BDR A.');
    String corpo = ms[0].getPlainTextBody();
    Assert.isTrue(corpo.contains('Tipo: Manual'), 'E2: tarefa manual. ' + corpo);
    Assert.isTrue(corpo.contains('Prazo: 04/03/2027'), 'E2: sem SCO_Prazo__c usa a Data de vencimento. ' + corpo);
    Assert.areEqual(depoisCriacao, SCONotificacaoEmailService.mensagensMontadas.size(), 'E5: edição não monta e-mail.');
    Assert.areEqual(0, chamadasEdicao, 'E5: edição não chama sendEmail.');
  }

  // E3. BDR A cria tarefa para si mesmo -> 0 e-mail.
  // E4. Registro de ligação já concluído, atribuído por outra pessoa -> 0 e-mail.
  @IsTest
  static void e03e04PropriaEConcluidaNaoEnviam() {
    User a = persona('bdra');
    Lead l = leadDoBdr(3);

    Test.startTest();
    System.runAs(a) {
      insert new Task(Subject = 'T12145 Propria', OwnerId = a.Id, WhoId = l.Id);
    }
    System.runAs(persona('diretora')) {
      insert new Task(Subject = 'T12145 Ligacao', OwnerId = a.Id, WhoId = l.Id, Status = 'Completed', TaskSubtype = 'Call');
    }
    Test.stopTest();

    Assert.areEqual(0, contarAssunto('S Company — Nova tarefa: T12145 Propria'), 'E3: tarefa própria não gera e-mail.');
    Assert.areEqual(0, contarAssunto('S Company — Nova tarefa: T12145 Ligacao'), 'E4: ligação concluída não gera e-mail.');
  }

  // E6. Tarefa ligada a Oportunidade SCO -> e-mail com o link da Oportunidade.
  @IsTest
  static void e06TarefaEmOportunidadeSco() {
    User a = persona('bdra');
    Opportunity o = novaOpp('SCO', 'T12145 Opp E6', a.Id);

    Test.startTest();
    System.runAs(persona('diretora')) {
      insert new Task(Subject = 'T12145 Opp', OwnerId = a.Id, WhatId = o.Id);
    }
    Test.stopTest();

    List<Messaging.SingleEmailMessage> ms = mensagens(a.Id, 'S Company — Nova tarefa: T12145 Opp');
    Assert.areEqual(1, ms.size(), 'E6: um e-mail.');
    Assert.isTrue(ms[0].getPlainTextBody().contains(link(o.Id)), 'E6: link da Oportunidade.');
    Assert.isTrue(ms[0].getPlainTextBody().contains('Registro: T12145 Opp E6'), 'E6: nome da Oportunidade.');
    Assert.isTrue(ms[0].getPlainTextBody().contains('Prazo: sem prazo'), 'E6: sem prazo.');
  }

  // E7. Tarefa em Lead SOL e tarefa sem Lead/Oportunidade -> 0 e-mail.
  @IsTest
  static void e07OutraBuESemRegistroNaoEnviam() {
    User a = persona('bdra');
    User sol = persona('sol');
    Lead leadSol = new Lead(RecordTypeId = rtLead('SOL'), LastName = 'T12145 Sol', Company = 'Empresa Sol 12145', CNPJ__c = '11.222.333/0001-81', OwnerId = sol.Id);
    insert as system leadSol;
    Task semRegistro = new Task(Subject = 'T12145 Solta', OwnerId = a.Id);

    Test.startTest();
    insert as system new Task(Subject = 'T12145 Lead SOL', OwnerId = sol.Id, WhoId = leadSol.Id);
    insert as system semRegistro;
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.TAREFA_CRIADA,
      new List<Id>{ semRegistro.Id }
    );
    Test.stopTest();

    Assert.areEqual('SCO', lerTarefa(semRegistro.Id).BU_Atividade__c, 'E7: pré-condição, BU SCO pelo Department do dono.');
    Assert.areEqual(0, r.montados, 'E7: serviço recusa tarefa sem Lead/Oportunidade SCO.');
    Assert.areEqual(0, contarAssunto('S Company — Nova tarefa: T12145 Lead SOL'), 'E7: Lead SOL não gera e-mail.');
    Assert.areEqual(0, contarAssunto('S Company — Nova tarefa: T12145 Solta'), 'E7: tarefa solta não gera e-mail.');
  }

  // ---------------------------------------------------------------- metade do prazo

  // E8. Tarefa com SCO_Prazo__c -> alerta calculado; prazo alterado -> recalculado a partir da criação.
  @IsTest
  static void e08AlertaCalculadoERecalculado() {
    User a = persona('bdra');
    Lead l = leadDoBdr(8);
    Datetime prazo1 = Datetime.now().addDays(3);
    Datetime prazo2 = Datetime.now().addDays(6);
    Task t = new Task(Subject = 'T12145 Prazo', OwnerId = a.Id, WhoId = l.Id, SCO_Prazo__c = prazo1);

    Test.startTest();
    insert as system t;
    Task lida1 = lerTarefa(t.Id);
    update as system new Task(Id = t.Id, SCO_Prazo__c = prazo2);
    Test.stopTest();

    Task lida2 = lerTarefa(t.Id);
    Assert.areEqual(metade(lida1.CreatedDate, prazo1), lida1.SCO_Alerta_Metade_Prazo__c, 'E8: alerta na criação.');
    Assert.areEqual(metade(lida2.CreatedDate, prazo2), lida2.SCO_Alerta_Metade_Prazo__c, 'E8: recalculado a partir da criação.');
    Assert.areNotEqual(lida1.SCO_Alerta_Metade_Prazo__c, lida2.SCO_Alerta_Metade_Prazo__c, 'E8: o momento mudou.');
  }

  /** Tarefa SCO com prazo e alerta já vencido (preparo do scheduled path). */
  private static Task tarefaComAlertaVencido(Lead l, Id dono, String status) {
    Task t = new Task(Subject = 'T12145 Metade', OwnerId = dono, WhoId = l.Id, SCO_Prazo__c = Datetime.now().addDays(2));
    insert as system t;
    update as system new Task(Id = t.Id, SCO_Alerta_Metade_Prazo__c = Datetime.now().addHours(-1), Status = status);
    return t;
  }

  // E9. METADE_PRAZO com tarefa aberta e momento passado -> 1 e-mail e enviado = true; segunda chamada -> 0.
  @IsTest
  static void e09MetadeEnviaUmaVez() {
    User a = persona('bdra');
    Task t = tarefaComAlertaVencido(leadDoBdr(9), a.Id, 'Open');
    List<Id> ids = new List<Id>{ t.Id };

    Test.startTest();
    Integer antes = Limits.getEmailInvocations();
    SCONotificacaoEmailService.Resultado r1 = SCONotificacaoEmailService.enviar(SCONotificacaoEmailService.METADE_PRAZO, ids);
    Integer chamadas = Limits.getEmailInvocations() - antes;
    SCONotificacaoEmailService.Resultado r2 = SCONotificacaoEmailService.enviar(SCONotificacaoEmailService.METADE_PRAZO, ids);
    Test.stopTest();

    Assert.areEqual(1, r1.enviados, 'E9: um alerta enviado.');
    Assert.areEqual(1, chamadas, 'E9: uma chamada de sendEmail.');
    Assert.areEqual(1, contar(a.Id, 'S Company — Metade do prazo: T12145 Metade'), 'E9: assunto e destinatário.');
    Assert.isTrue(lerTarefa(t.Id).SCO_Alerta_Metade_Enviado__c, 'E9: alerta marcado como enviado.');
    Assert.areEqual(0, r2.montados, 'E9: segunda chamada não reenvia.');
  }

  // E10. METADE_PRAZO com tarefa concluída -> 0 e-mail.
  @IsTest
  static void e10MetadeTarefaConcluidaNaoEnvia() {
    Task t = tarefaComAlertaVencido(leadDoBdr(10), persona('bdra').Id, 'Completed');

    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.METADE_PRAZO,
      new List<Id>{ t.Id }
    );
    Test.stopTest();

    Assert.areEqual(0, r.montados, 'E10: tarefa concluída não recebe alerta.');
    Assert.isFalse(lerTarefa(t.Id).SCO_Alerta_Metade_Enviado__c, 'E10: não marcado.');
  }

  // ---------------------------------------------------------------- executivo

  // E11. O 12161 preenche o Executivo -> 1 e-mail ao executivo.
  // E12. Diretora troca o Executivo -> 1 e-mail ao novo.
  @IsTest
  static void e11e12ExecutivoAutomaticoETroca() {
    SCORodizioService.grupoOverride = GRUPO_EXEC;
    User execA = persona('execa');
    User execB = persona('execb');
    Lead l = leadDoBdr(11);
    Datetime reuniao = Datetime.now().addDays(2);
    String assunto = 'S Company — Você é o executivo da reunião com Empresa 12145 11';

    Test.startTest();
    System.runAs(persona('bdra')) {
      update new Lead(Id = l.Id, Status = 'Reunião agendada', SCO_Data_Reuniao_Agendada__c = reuniao);
    }
    Id definido = [SELECT SCO_Executivo_Responsavel__c FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE].SCO_Executivo_Responsavel__c;
    System.runAs(persona('diretora')) {
      update new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = execB.Id);
    }
    Test.stopTest();

    Assert.areEqual(execA.Id, definido, 'E11: pré-condição, o rodízio de teste define o Executivo A.');
    List<Messaging.SingleEmailMessage> ms = mensagens(execA.Id, assunto);
    Assert.areEqual(1, ms.size(), 'E11: um e-mail ao executivo definido pela automação.');
    String corpo = ms[0].getPlainTextBody();
    Assert.isTrue(corpo.contains('Empresa: Empresa 12145 11'), 'E11: empresa. ' + corpo);
    Assert.isTrue(corpo.contains('Reunião agendada: ' + reuniao.format(FORMATO, FUSO)), 'E11: data da reunião. ' + corpo);
    Assert.isTrue(corpo.contains(link(l.Id)), 'E11: link do Lead. ' + corpo);
    Assert.areEqual(1, contar(execB.Id, assunto), 'E12: um e-mail ao novo executivo.');
    Assert.areEqual(1, ms.size(), 'E12: o executivo anterior não recebe de novo.');
  }

  // ---------------------------------------------------------------- oportunidade

  // E13. Criação, mudança de etapa, Task e Event ligados à Oportunidade SCO atualizam a última movimentação.
  @IsTest
  static void e13MovimentacaoDaOportunidade() {
    User a = persona('bdra');
    Opportunity o = novaOpp('SCO', 'T12145 Opp E13', a.Id);
    Datetime criada = ultimaMovimentacao(o.Id);
    Datetime antiga = Datetime.now().addDays(-3);

    Test.startTest();
    update as system new Opportunity(Id = o.Id, SCO_Ultima_Movimentacao__c = antiga);
    Datetime semMudancaDeEtapa = ultimaMovimentacao(o.Id);
    update as system new Opportunity(Id = o.Id, StageName = 'Diagnóstico');
    Datetime porEtapa = ultimaMovimentacao(o.Id);

    update as system new Opportunity(Id = o.Id, SCO_Ultima_Movimentacao__c = antiga);
    Task t = new Task(Subject = 'T12145 Mov', OwnerId = a.Id, WhatId = o.Id);
    insert as system t;
    Datetime porTarefa = ultimaMovimentacao(o.Id);

    update as system new Opportunity(Id = o.Id, SCO_Ultima_Movimentacao__c = antiga);
    update as system new Task(Id = t.Id, Description = 'Edição sem concluir');
    Datetime porEdicao = ultimaMovimentacao(o.Id);
    update as system new Task(Id = t.Id, Status = 'Completed');
    Datetime porConclusao = ultimaMovimentacao(o.Id);

    update as system new Opportunity(Id = o.Id, SCO_Ultima_Movimentacao__c = antiga);
    insert as system new Event(
      Subject = 'T12145 Reunião',
      OwnerId = a.Id,
      WhatId = o.Id,
      StartDateTime = Datetime.now().addDays(1),
      EndDateTime = Datetime.now().addDays(1).addHours(1)
    );
    Datetime porEvento = ultimaMovimentacao(o.Id);
    Test.stopTest();

    Assert.isNotNull(criada, 'E13: preenchido na criação.');
    Assert.areEqual(antiga, semMudancaDeEtapa, 'E13: update sem mudança de etapa não move.');
    Assert.isTrue(porEtapa > antiga, 'E13: mudança de etapa move.');
    Assert.isTrue(porTarefa > antiga, 'E13: Task criada move.');
    Assert.areEqual(antiga, porEdicao, 'E13: Task editada sem concluir não move.');
    Assert.isTrue(porConclusao > antiga, 'E13: Task concluída move.');
    Assert.isTrue(porEvento > antiga, 'E13: Event criado move.');
  }

  // E14. OPORTUNIDADE_PARADA: 8 dias -> 1 e-mail; 2 dias -> 0; etapa pausada (simulada) ou fechada -> 0.
  @IsTest
  static void e14OportunidadeParada() {
    User a = persona('bdra');
    Opportunity parada = novaOpp('SCO', 'T12145 Parada', a.Id);
    Opportunity recente = novaOpp('SCO', 'T12145 Recente', a.Id);
    Opportunity fechada = novaOpp('SCO', 'T12145 Fechada', a.Id);
    // CLICKUP-12148: o Perdido SCO exige fato gerador e motivo da perda.
    update as system new Opportunity(
      Id = fechada.Id,
      StageName = 'Perdido',
      SCO_Fato_Gerador_Perda__c = 'Cancelado',
      SCO_Motivo_Perda__c = 'Budget'
    );
    update as system new List<Opportunity>{
      new Opportunity(Id = parada.Id, SCO_Ultima_Movimentacao__c = Datetime.now().addDays(-8)),
      new Opportunity(Id = recente.Id, SCO_Ultima_Movimentacao__c = Datetime.now().addDays(-2)),
      new Opportunity(Id = fechada.Id, SCO_Ultima_Movimentacao__c = Datetime.now().addDays(-8))
    };
    List<Id> ids = new List<Id>{ parada.Id, recente.Id, fechada.Id };

    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(SCONotificacaoEmailService.OPORTUNIDADE_PARADA, ids);
    // "Proposta Pausada" ainda não existe no funil SCO (US-08/09): simulada com a etapa atual da Oportunidade parada.
    SCONotificacaoEmailService.etapaPausada = 'Qualificação';
    SCONotificacaoEmailService.Resultado pausada = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.OPORTUNIDADE_PARADA,
      new List<Id>{ parada.Id }
    );
    Test.stopTest();

    Assert.areEqual(1, r.enviados, 'E14: só a Oportunidade parada há 8 dias.');
    Assert.isTrue(r.registrosEnviados.contains(parada.Id), 'E14: a parada recebe.');
    List<Messaging.SingleEmailMessage> ms = mensagens(a.Id, 'S Company — Oportunidade parada há 7 dias: T12145 Parada');
    Assert.areEqual(1, ms.size(), 'E14: e-mail ao dono.');
    Assert.isTrue(ms[0].getPlainTextBody().contains('Etapa: '), 'E14: etapa no corpo.');
    Assert.isTrue(ms[0].getPlainTextBody().contains('Última movimentação: '), 'E14: data no corpo.');
    Assert.isTrue(ms[0].getPlainTextBody().contains(link(parada.Id)), 'E14: link.');
    Assert.areEqual(0, pausada.montados, 'E14: etapa pausada não recebe.');
  }

  // E15. Oportunidade de outra BU -> campo vazio e 0 e-mail.
  @IsTest
  static void e15OportunidadeOutraBu() {
    Opportunity o = novaOpp('ESG', 'T12145 ESG', persona('bdra').Id);

    Test.startTest();
    update as system new Opportunity(Id = o.Id, StageName = 'Diagnóstico');
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.OPORTUNIDADE_PARADA,
      new List<Id>{ o.Id }
    );
    Test.stopTest();

    Assert.isNull(ultimaMovimentacao(o.Id), 'E15: outra BU não marca movimentação.');
    Assert.areEqual(0, r.montados, 'E15: outra BU não recebe.');
  }

  // E19. CLICKUP-12164 — CADENCIA_SEM_RESPOSTA: emissão há 31 e há 30 dias sem resposta -> 1 e-mail cada;
  // há 29 dias -> 0; com um "Com resposta" -> 0; fora de "Proposta Emitida" -> 0; outra BU -> 0.
  @IsTest
  static void e19CadenciaSemResposta() {
    User a = persona('bdra');
    Date hoje = SOLBusinessHoursHelper.dataEm(Datetime.now(), SOLBusinessHoursHelper.TZ_SAO_PAULO);
    Map<String, Opportunity> opps = new Map<String, Opportunity>();
    for (String nome : new List<String>{ 'T12164 Sem resposta', 'T12164 Trinta', 'T12164 Vinte e nove', 'T12164 Respondida', 'T12164 Em emissao' }) {
      opps.put(
        nome,
        new Opportunity(
          RecordTypeId = rtOpp('SCO'),
          Name = nome,
          StageName = 'Proposta Emitida',
          CloseDate = Date.today().addDays(30),
          OwnerId = a.Id
        )
      );
    }
    insert as system opps.values();
    // Os follow-ups padrão (SCO_Oportunidade_Cadencia_FollowUp) existem: responde o 1º da "Respondida".
    Task fu1 = [
      SELECT Id
      FROM Task
      WHERE WhatId = :opps.get('T12164 Respondida').Id AND Subject = 'Follow-up 1'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    update as system new Task(Id = fu1.Id, Status = 'Completed', SCO_Resultado_Follow_Up__c = 'Com resposta');
    update as system new Opportunity(Id = opps.get('T12164 Em emissao').Id, StageName = 'Proposta em Emissão');
    update as system new List<Opportunity>{
      new Opportunity(Id = opps.get('T12164 Sem resposta').Id, SCO_Data_Emissao_Proposta__c = hoje.addDays(-31)),
      new Opportunity(Id = opps.get('T12164 Trinta').Id, SCO_Data_Emissao_Proposta__c = hoje.addDays(-30)),
      new Opportunity(Id = opps.get('T12164 Vinte e nove').Id, SCO_Data_Emissao_Proposta__c = hoje.addDays(-29)),
      new Opportunity(Id = opps.get('T12164 Respondida').Id, SCO_Data_Emissao_Proposta__c = hoje.addDays(-31)),
      new Opportunity(Id = opps.get('T12164 Em emissao').Id, SCO_Data_Emissao_Proposta__c = hoje.addDays(-31))
    };
    Opportunity esg = novaOpp('ESG', 'T12164 ESG', a.Id);
    List<Id> ids = new List<Id>();
    for (Opportunity o : opps.values()) {
      ids.add(o.Id);
    }
    ids.add(esg.Id);

    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(SCONotificacaoEmailService.CADENCIA_SEM_RESPOSTA, ids);
    Test.stopTest();

    Assert.areEqual(2, r.montados, 'E19: só as emitidas há 30 e 31 dias sem resposta.');
    Assert.isTrue(r.registrosEnviados.contains(opps.get('T12164 Sem resposta').Id), 'E19: 31 dias recebe.');
    Assert.isTrue(r.registrosEnviados.contains(opps.get('T12164 Trinta').Id), 'E19: 30 dias (limiar) recebe.');
    List<Messaging.SingleEmailMessage> ms = mensagens(a.Id, 'S Company — Cadência encerrada sem resposta: T12164 Sem resposta');
    Assert.areEqual(1, ms.size(), 'E19: e-mail ao dono com o assunto do card.');
    String corpo = ms[0].getPlainTextBody();
    Assert.isTrue(corpo.contains('Etapa: Proposta Emitida'), 'E19: etapa no corpo.');
    Date emissao = hoje.addDays(-31);
    String emissaoTexto =
      String.valueOf(emissao.day()).leftPad(2, '0') +
      '/' +
      String.valueOf(emissao.month()).leftPad(2, '0') +
      '/' +
      emissao.year();
    Assert.isTrue(corpo.contains('Data de emissão da proposta: ' + emissaoTexto), 'E19: data de emissão no corpo: ' + corpo);
    Assert.isTrue(corpo.contains(link(opps.get('T12164 Sem resposta').Id)), 'E19: link.');
    Assert.areEqual(0, contar(a.Id, 'S Company — Cadência encerrada sem resposta: T12164 Vinte e nove'), 'E19: 29 dias não recebe.');
    Assert.areEqual(0, contar(a.Id, 'S Company — Cadência encerrada sem resposta: T12164 Respondida'), 'E19: respondida não recebe.');
    Assert.areEqual(0, contar(a.Id, 'S Company — Cadência encerrada sem resposta: T12164 Em emissao'), 'E19: fora da etapa não recebe.');
    Assert.areEqual(0, contar(a.Id, 'S Company — Cadência encerrada sem resposta: T12164 ESG'), 'E19: outra BU não recebe.');
    Assert.areEqual(
      'Proposta Emitida',
      [SELECT StageName FROM Opportunity WHERE Id = :opps.get('T12164 Sem resposta').Id WITH SYSTEM_MODE].StageName,
      'E19: a etapa não muda.'
    );
  }

  // E20. CLICKUP-12165 — PAUSA_11_MESES: pausada com dono inativo -> só a Diretoria SCO recebe, com datas e link;
  // dono que também é da Diretoria recebe uma vez só; fora da pausa -> 0.
  @IsTest
  static void e20PausaPertoDoLimite() {
    User b = persona('bdrb');
    User d = persona('diretora');
    Map<String, Opportunity> opps = new Map<String, Opportunity>{
      'T12165 Inativo' => new Opportunity(
        RecordTypeId = rtOpp('SCO'),
        Name = 'T12165 Inativo',
        StageName = 'Proposta Emitida',
        CloseDate = Date.today().addDays(30),
        OwnerId = b.Id
      ),
      'T12165 Diretora' => new Opportunity(
        RecordTypeId = rtOpp('SCO'),
        Name = 'T12165 Diretora',
        StageName = 'Proposta Emitida',
        CloseDate = Date.today().addDays(30),
        OwnerId = d.Id
      ),
      'T12165 Emitida' => new Opportunity(
        RecordTypeId = rtOpp('SCO'),
        Name = 'T12165 Emitida',
        StageName = 'Proposta Emitida',
        CloseDate = Date.today().addDays(30),
        OwnerId = b.Id
      )
    };
    insert as system opps.values();
    Date retomada = Date.today().addDays(20);
    update as system new List<Opportunity>{
      new Opportunity(
        Id = opps.get('T12165 Inativo').Id,
        StageName = 'Proposta Pausada',
        SCO_Motivo_Pausa__c = 'Aguardando budget do cliente',
        SCO_Data_Prevista_Retomada__c = retomada
      ),
      new Opportunity(
        Id = opps.get('T12165 Diretora').Id,
        StageName = 'Proposta Pausada',
        SCO_Motivo_Pausa__c = 'Aguardando budget do cliente',
        SCO_Data_Prevista_Retomada__c = retomada
      )
    };
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = b.Id, IsActive = false);
    }
    List<Id> ids = new List<Id>();
    for (Opportunity o : opps.values()) {
      ids.add(o.Id);
    }

    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(SCONotificacaoEmailService.PAUSA_11_MESES, ids);
    Test.stopTest();

    String assuntoInativo = 'S Company — Pausa perto do limite: T12165 Inativo';
    Assert.areEqual(0, contar(b.Id, assuntoInativo), 'E20: dono inativo não recebe.');
    List<Messaging.SingleEmailMessage> ms = mensagens(d.Id, assuntoInativo);
    Assert.areEqual(1, ms.size(), 'E20: a Diretoria recebe.');
    Date hoje = Date.today();
    String corpo = ms[0].getPlainTextBody();
    String entradaTexto = String.valueOf(hoje.day()).leftPad(2, '0') + '/' + String.valueOf(hoje.month()).leftPad(2, '0') + '/' + hoje.year();
    String retomadaTexto =
      String.valueOf(retomada.day()).leftPad(2, '0') +
      '/' +
      String.valueOf(retomada.month()).leftPad(2, '0') +
      '/' +
      retomada.year();
    Assert.isTrue(corpo.contains('Data de entrada na pausa: ' + entradaTexto), 'E20: data de entrada no corpo: ' + corpo);
    Assert.isTrue(corpo.contains('Data prevista de retomada: ' + retomadaTexto), 'E20: data de retomada no corpo: ' + corpo);
    Assert.isTrue(corpo.contains(link(opps.get('T12165 Inativo').Id)), 'E20: link.');
    Assert.areEqual(1, contar(d.Id, 'S Company — Pausa perto do limite: T12165 Diretora'), 'E20: dono da Diretoria recebe uma vez.');
    Assert.areEqual(0, contarAssunto('S Company — Pausa perto do limite: T12165 Emitida'), 'E20: fora da pausa não avisa.');
    Assert.isFalse(r.registrosEnviados.contains(opps.get('T12165 Emitida').Id), 'E20: emitida fora do resultado.');
  }

  // ---------------------------------------------------------------- regras gerais

  // E16. Destinatário inativo -> 0 e-mail, sem exceção.
  @IsTest
  static void e16DestinatarioInativo() {
    User b = persona('bdrb');
    Lead l = leadDoBdr(16);
    Task t = new Task(Subject = 'T12145 Inativo', OwnerId = b.Id, WhoId = l.Id);
    System.runAs(persona('diretora')) {
      insert t;
    }
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = b.Id, IsActive = false);
    }

    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.TAREFA_CRIADA,
      new List<Id>{ t.Id }
    );
    Test.stopTest();

    Assert.areEqual(0, r.montados, 'E16: inativo não recebe.');
    Assert.isNull(r.motivoNaoEnvio, 'E16: sem exceção.');
  }

  // E17. 200 Leads "Novo" -> "Em contato" num update -> 200 e-mails numa só chamada.
  @IsTest
  static void e17VolumeUmaChamada() {
    User a = persona('bdra');
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      leads.add(novoLead(1700 + i));
    }
    System.runAs(a) {
      insert leads;
    }
    List<Lead> paraContato = new List<Lead>();
    for (Lead l : leads) {
      paraContato.add(new Lead(Id = l.Id, Status = 'Em contato'));
    }
    Integer chamadas;

    Test.startTest();
    System.runAs(a) {
      Integer antes = Limits.getEmailInvocations();
      update paraContato;
      chamadas = Limits.getEmailInvocations() - antes;
    }
    Test.stopTest();

    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Task WHERE WhoId IN :leads AND SCO_Tipo_Tarefa__c = 'Agendamento de reunião' WITH SYSTEM_MODE],
      'E17: 200 tarefas automáticas.'
    );
    Assert.areEqual(200, contar(a.Id, ASSUNTO_AGENDAR), 'E17: 200 e-mails montados.');
    Assert.areEqual(1, chamadas, 'E17: uma única chamada de sendEmail.');
  }

  // E18. Sem Org-Wide Address e fora do Automated Process -> envia sem remetente;
  //      como Automated Process -> não envia, registra o motivo e não lança exceção.
  @IsTest
  static void e18RemetentePadrao() {
    User a = persona('bdra');
    Lead l = leadDoBdr(18);
    Task t = new Task(Subject = 'T12145 Remetente', OwnerId = a.Id, WhoId = l.Id);
    insert as system t;
    Boolean semOwa = semRemetentePadrao();
    SCONotificacaoEmailService.mensagensMontadas.clear();

    Test.startTest();
    SCONotificacaoEmailService.Resultado usuario = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.TAREFA_CRIADA,
      new List<Id>{ t.Id }
    );
    SCONotificacaoEmailService.simularAutomatedProcess = true;
    SCONotificacaoEmailService.Resultado automatizado = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.TAREFA_CRIADA,
      new List<Id>{ t.Id }
    );
    Test.stopTest();

    Assert.areEqual(1, usuario.enviados, 'E18: enviado pelo usuário.');
    Messaging.SingleEmailMessage m = mensagens(a.Id, 'S Company — Nova tarefa: T12145 Remetente')[0];
    if (semOwa) {
      Assert.isNull(m.getOrgWideEmailAddressId(), 'E18: sem Org-Wide Address, sai sem remetente fixo.');
      Assert.areEqual(1, automatizado.montados, 'E18: montado como Automated Process.');
      Assert.areEqual(0, automatizado.enviados, 'E18: Automated Process sem remetente não envia.');
      Assert.areEqual(SCONotificacaoEmailService.MOTIVO_SEM_REMETENTE, automatizado.motivoNaoEnvio, 'E18: motivo registrado.');
    } else {
      Assert.isNotNull(m.getOrgWideEmailAddressId(), 'E18: com Org-Wide Address, usa o Default No-Reply.');
      Assert.areEqual(1, automatizado.enviados, 'E18: com remetente, o Automated Process envia.');
    }
  }

  // Invocable: agrupa por tipo (sem diferenciar maiúsculas), ignora entradas vazias e tipo desconhecido.
  @IsTest
  static void invocableAgrupaEIgnoraInvalidos() {
    User a = persona('bdra');
    Lead l = leadDoBdr(19);
    Task t = new Task(Subject = 'T12145 Invocable', OwnerId = a.Id, WhoId = l.Id);
    insert as system t;
    SCONotificacaoEmailService.mensagensMontadas.clear();

    List<SCONotificacaoEmailInvocable.Entrada> es = new List<SCONotificacaoEmailInvocable.Entrada>();
    for (String tipo : new List<String>{ 'tarefa_criada', 'TAREFA_CRIADA', 'DESCONHECIDO', null }) {
      SCONotificacaoEmailInvocable.Entrada e = new SCONotificacaoEmailInvocable.Entrada();
      e.tipo = tipo;
      e.recordId = t.Id;
      es.add(e);
    }
    es.add(null);

    Test.startTest();
    SCONotificacaoEmailInvocable.enviar(es);
    Test.stopTest();

    Assert.areEqual(1, contar(a.Id, 'S Company — Nova tarefa: T12145 Invocable'), 'Invocable: um e-mail por registro.');
  }

  // Persona: BDR lê os 3 campos novos e não os edita (FLS do PS_SCO_Comercial).
  @IsTest
  static void personaLeituraSemEdicao() {
    User a = persona('bdra');
    Opportunity o = novaOpp('SCO', 'T12145 Persona', a.Id);
    Boolean leTarefa;
    Boolean editaTarefa;
    Boolean leEnviado;
    Boolean leOpp;
    Boolean editaOpp;
    Integer lidas;

    Test.startTest();
    System.runAs(a) {
      leTarefa = Schema.SObjectType.Task.fields.SCO_Alerta_Metade_Prazo__c.isAccessible();
      editaTarefa = Schema.SObjectType.Task.fields.SCO_Alerta_Metade_Prazo__c.isUpdateable();
      leEnviado = Schema.SObjectType.Task.fields.SCO_Alerta_Metade_Enviado__c.isAccessible();
      leOpp = Schema.SObjectType.Opportunity.fields.SCO_Ultima_Movimentacao__c.isAccessible();
      editaOpp = Schema.SObjectType.Opportunity.fields.SCO_Ultima_Movimentacao__c.isUpdateable();
      lidas = [SELECT Id, SCO_Ultima_Movimentacao__c FROM Opportunity WHERE Id = :o.Id WITH USER_MODE].size();
    }
    Test.stopTest();

    Assert.isTrue(leTarefa, 'BDR lê o momento do alerta.');
    Assert.isFalse(editaTarefa, 'BDR não edita o momento do alerta.');
    Assert.isTrue(leEnviado, 'BDR lê o alerta enviado.');
    Assert.isTrue(leOpp, 'BDR lê a última movimentação.');
    Assert.isFalse(editaOpp, 'BDR não edita a última movimentação.');
    Assert.areEqual(1, lidas, 'BDR consulta a última movimentação em USER_MODE.');
  }
}
