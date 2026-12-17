/**
 * CLICKUP-12162 — US-20: mudança automática de status do Lead da S Company.
 * Cobre os flows SCO_Lead_Em_Contato_Por_Atividade (Task concluída leva o Lead de
 * "Novo" a "Em contato") e SCO_Lead_Reuniao_Agendada_Por_Evento (Event criado leva
 * o Lead de "Novo" ou "Em contato" a "Reunião agendada" e grava a data da reunião).
 *
 * Os cenários rodam como BDR (Standard User + PS_SCO_Comercial + PS_Cargo_Vendedor,
 * papel Comercial_SCO). Leads com origem Lista_Outbound para não acionar o rodízio.
 * Não conta o total de Tasks do Lead nem verifica o Executivo: outras automações
 * da org (CLICKUP-12144 e 12161) reagem à mudança de status.
 */
@IsTest
private class SCOStatusAutomaticoLeadTest {
  private static final String USERNAME_SUFIXO = '@arnone.sco12162.test.invalid';
  private static final String NOVO = 'Novo';
  private static final String EM_CONTATO = 'Em contato';
  private static final String REUNIAO = 'Reunião agendada';
  private static final String DESQUALIFICADO = 'Desqualificado';

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User bdr = new User(
        FirstName = 'SCO',
        LastName = 'BDR 12162',
        CommunityNickname = ('sco12162' + unico).left(40),
        Alias = 'sco12162',
        Email = 'sco.bdr12162@arnone.invalid',
        Username = 'sco.bdr.' + unico + USERNAME_SUFIXO,
        ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id,
        UserRoleId = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1].Id,
        TimeZoneSidKey = 'America/Sao_Paulo',
        LocaleSidKey = 'pt_BR',
        EmailEncodingKey = 'UTF-8',
        LanguageLocaleKey = 'pt_BR'
      );
      insert bdr;
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [
        SELECT Id
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')
      ]) {
        psas.add(new PermissionSetAssignment(AssigneeId = bdr.Id, PermissionSetId = ps.Id));
      }
      Assert.areEqual(2, psas.size(), 'Os PS do BDR devem existir na org.');
      insert psas;
    }
    // Conta e Contato para o cenário de atividade ligada a Contato (T13).
    Account conta = new Account(Name = 'SCO 12162 Conta Teste');
    insert conta;
    insert new Contact(LastName = 'SCO 12162 Contato', AccountId = conta.Id);
  }

  // ============================================================ apoio

  private static User bdr() {
    return [SELECT Id FROM User WHERE Username LIKE :('%' + USERNAME_SUFIXO) LIMIT 1];
  }

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Lead novoLeadSco(String status, Integer i) {
    return new Lead(
      RecordTypeId = rt('SCO'),
      LastName = 'Lead 12162 ' + i,
      Company = 'Empresa 12162 ' + i,
      LeadSource = 'Lista_Outbound',
      Status = status
    );
  }

  private static Lead leadSco(String status) {
    return leadSco(status, 'Fora do perfil');
  }

  /** Lead SCO no status; em Desqualificado, grava o motivo informado (ex.: "Sem retorno", motivo de agora não). */
  private static Lead leadSco(String status, String motivoDesqualificacao) {
    Lead l = novoLeadSco(status, 0);
    if (status == DESQUALIFICADO) {
      l.SCO_Motivo_Desqualificacao__c = motivoDesqualificacao;
    }
    insert l;
    return l;
  }

  private static Lead recarregar(Id leadId) {
    return [
      SELECT Id, Status, OwnerId, IsConverted, SCO_BDR_Responsavel__c, SCO_Data_Reuniao_Agendada__c
      FROM Lead
      WHERE Id = :leadId
    ];
  }

  private static Task tarefa(Id whoId, String status, String subtipo) {
    Task t = new Task(
      Subject = 'Contato 12162',
      WhoId = whoId,
      Status = status,
      ActivityDate = Date.today()
    );
    if (subtipo != null) {
      t.TaskSubtype = subtipo;
    }
    return t;
  }

  private static Event evento(Id whoId, Datetime inicio) {
    return new Event(Subject = 'Reunião 12162', WhoId = whoId, StartDateTime = inicio, EndDateTime = inicio.addHours(1));
  }

  /** Dia D+n às 10h no fuso do usuário (sem segundos, para comparar com o campo gravado). */
  private static Datetime dezHoras(Integer dias) {
    return Datetime.newInstance(Date.today().addDays(dias), Time.newInstance(10, 0, 0, 0));
  }

  /** Próxima quinta-feira às 10h no fuso do usuário em execução (o BDR está em America/Sao_Paulo). */
  private static Datetime proximaQuintaDezHoras() {
    Date d = Date.today().addDays(1);
    while (Datetime.newInstance(d, Time.newInstance(12, 0, 0, 0)).format('u') != '4') {
      d = d.addDays(1);
    }
    return Datetime.newInstance(d, Time.newInstance(10, 0, 0, 0));
  }

  // ============================================================ Task -> Em contato

  // T1. Tarefa aberta concluída depois leva o Lead a "Em contato" e grava o BDR (regressão 11812).
  @IsTest
  static void t1TarefaConcluidaDepoisLevaAEmContato() {
    User u = bdr();
    System.runAs(u) {
      Lead l = leadSco(NOVO);
      Task t = tarefa(l.Id, 'Open', null);
      insert t;
      Assert.areEqual(NOVO, recarregar(l.Id).Status, 'Tarefa aberta não muda o status.');

      Test.startTest();
      t.Status = 'Completed';
      update t;
      Test.stopTest();

      Lead depois = recarregar(l.Id);
      Assert.areEqual(EM_CONTATO, depois.Status, 'Concluir a tarefa leva o Lead a Em contato.');
      Assert.areEqual(u.Id, depois.SCO_BDR_Responsavel__c, 'O BDR responsável é gravado no mesmo save.');
    }
  }

  // T2. Ligação registrada (tarefa já concluída, subtipo Call).
  @IsTest
  static void t2LigacaoRegistradaLevaAEmContato() {
    System.runAs(bdr()) {
      Lead l = leadSco(NOVO);
      Test.startTest();
      insert tarefa(l.Id, 'Completed', 'Call');
      Test.stopTest();
      Assert.areEqual(EM_CONTATO, recarregar(l.Id).Status, 'Ligação registrada leva a Em contato.');
    }
  }

  // T3. E-mail enviado (tarefa concluída, subtipo Email).
  @IsTest
  static void t3EmailLevaAEmContato() {
    System.runAs(bdr()) {
      Lead l = leadSco(NOVO);
      Test.startTest();
      insert tarefa(l.Id, 'Completed', 'Email');
      Test.stopTest();
      Assert.areEqual(EM_CONTATO, recarregar(l.Id).Status, 'E-mail registrado leva a Em contato.');
    }
  }

  // T4. Tarefa não concluída atualizada (sem passar a Completed) não conta.
  // "Cancelada" é exclusivo das tarefas de automação SOL (VR SOL de Task), então o
  // cenário de não concluída usa a atualização de uma tarefa que segue aberta.
  @IsTest
  static void t4TarefaAtualizadaSemConcluirNaoMuda() {
    System.runAs(bdr()) {
      Lead l = leadSco(NOVO);
      Task t = tarefa(l.Id, 'Open', 'Call');
      insert t;
      Test.startTest();
      t.Subject = 'Contato 12162 reagendado';
      t.ActivityDate = Date.today().addDays(1);
      t.Priority = 'High';
      update t;
      Test.stopTest();
      Assert.areEqual(NOVO, recarregar(l.Id).Status, 'Tarefa atualizada sem concluir não muda o status.');
    }
  }

  // T5. Tarefa aberta não conta.
  @IsTest
  static void t5TarefaAbertaNaoMuda() {
    System.runAs(bdr()) {
      Lead l = leadSco(NOVO);
      Test.startTest();
      insert tarefa(l.Id, 'Open', null);
      Test.stopTest();
      Assert.areEqual(NOVO, recarregar(l.Id).Status, 'Tarefa aberta não muda o status.');
    }
  }

  // T6. Lead Desqualificado com motivo de agora não ("Sem retorno") não retrocede.
  //     (14/12/2026: "Em nutrição" saiu do funil SCO; o caso equivalente é o Desqualificado.)
  @IsTest
  static void t6NutricaoNaoRetrocede() {
    System.runAs(bdr()) {
      Lead l = leadSco(DESQUALIFICADO, 'Sem retorno');
      Test.startTest();
      insert tarefa(l.Id, 'Completed', 'Call');
      Test.stopTest();
      Assert.areEqual(DESQUALIFICADO, recarregar(l.Id).Status, 'Desqualificado (Sem retorno) não volta para Em contato.');
    }
  }

  // T7. Lead em reunião agendada não retrocede.
  @IsTest
  static void t7ReuniaoAgendadaNaoRetrocede() {
    System.runAs(bdr()) {
      Lead l = novoLeadSco(REUNIAO, 0);
      Datetime d = dezHoras(3);
      l.SCO_Data_Reuniao_Agendada__c = d;
      insert l;
      Test.startTest();
      insert tarefa(l.Id, 'Completed', null);
      Test.stopTest();
      Lead depois = recarregar(l.Id);
      Assert.areEqual(REUNIAO, depois.Status, 'Reunião agendada não volta para Em contato.');
      Assert.areEqual(d, depois.SCO_Data_Reuniao_Agendada__c, 'A data da reunião não muda.');
    }
  }

  // ============================================================ Event -> Reunião agendada

  // T8. Lead em contato + evento na próxima quinta às 10h.
  @IsTest
  static void t8EventoEmContatoLevaAReuniao() {
    System.runAs(bdr()) {
      Lead l = leadSco(EM_CONTATO);
      Datetime inicio = proximaQuintaDezHoras();
      Test.startTest();
      insert evento(l.Id, inicio);
      Test.stopTest();
      Lead depois = recarregar(l.Id);
      Assert.areEqual(REUNIAO, depois.Status, 'Evento leva Em contato a Reunião agendada.');
      Assert.areEqual(inicio, depois.SCO_Data_Reuniao_Agendada__c, 'Data da reunião = início do evento.');
      Assert.areEqual(
        '10:00',
        depois.SCO_Data_Reuniao_Agendada__c.format('HH:mm', 'America/Sao_Paulo'),
        'Início às 10h no fuso de São Paulo.'
      );
    }
  }

  // T9. Lead em Novo também avança com o evento (confirmado pelo PO, pergunta 3, opção a).
  @IsTest
  static void t9EventoNovoLevaAReuniao() {
    System.runAs(bdr()) {
      Lead l = leadSco(NOVO);
      Datetime inicio = dezHoras(2);
      Test.startTest();
      insert evento(l.Id, inicio);
      Test.stopTest();
      Lead depois = recarregar(l.Id);
      Assert.areEqual(REUNIAO, depois.Status, 'Evento leva Novo a Reunião agendada.');
      Assert.areEqual(inicio, depois.SCO_Data_Reuniao_Agendada__c, 'Data da reunião = início do evento.');
    }
  }

  // T10 (SN-T4). Desqualificado com motivo de agora não ("Sem retorno") e com motivo
  //      definitivo não mudam com evento: nem Status nem data agendada.
  @IsTest
  static void t10NutricaoEDesqualificadoNaoMudam() {
    System.runAs(bdr()) {
      Lead leadAgoraNao = leadSco(DESQUALIFICADO, 'Sem retorno');
      Lead leadDesq = leadSco(DESQUALIFICADO);
      Test.startTest();
      insert new List<Event>{
        evento(leadAgoraNao.Id, dezHoras(2)),
        evento(leadDesq.Id, dezHoras(2))
      };
      Test.stopTest();
      Lead n = recarregar(leadAgoraNao.Id);
      Lead d = recarregar(leadDesq.Id);
      Assert.areEqual(DESQUALIFICADO, n.Status, 'Desqualificado (Sem retorno) não muda.');
      Assert.isNull(n.SCO_Data_Reuniao_Agendada__c, 'Desqualificado (Sem retorno) não ganha data.');
      Assert.areEqual(DESQUALIFICADO, d.Status, 'Desqualificado não muda.');
      Assert.isNull(d.SCO_Data_Reuniao_Agendada__c, 'Desqualificado não ganha data.');
    }
  }

  // T11. Novo evento em Lead já em reunião agendada não muda a data.
  @IsTest
  static void t11NovoEventoNaoMudaData() {
    System.runAs(bdr()) {
      Lead l = novoLeadSco(REUNIAO, 0);
      Datetime d = dezHoras(3);
      l.SCO_Data_Reuniao_Agendada__c = d;
      insert l;
      Test.startTest();
      insert evento(l.Id, d.addDays(2));
      Test.stopTest();
      Lead depois = recarregar(l.Id);
      Assert.areEqual(REUNIAO, depois.Status, 'Status continua Reunião agendada.');
      Assert.areEqual(d, depois.SCO_Data_Reuniao_Agendada__c, 'A data continua D.');
    }
  }

  // T12. Remarcar o evento (update do início) não muda a data nem o status.
  @IsTest
  static void t12RemarcarEventoNaoMudaData() {
    System.runAs(bdr()) {
      Lead l = leadSco(EM_CONTATO);
      Datetime inicio = proximaQuintaDezHoras();
      Event e = evento(l.Id, inicio);
      insert e;
      Assert.areEqual(inicio, recarregar(l.Id).SCO_Data_Reuniao_Agendada__c, 'Pré-condição: data gravada.');

      Test.startTest();
      e.StartDateTime = inicio.addDays(1);
      e.EndDateTime = inicio.addDays(1).addHours(1);
      update e;
      Test.stopTest();

      Lead depois = recarregar(l.Id);
      Assert.areEqual(REUNIAO, depois.Status, 'Status inalterado.');
      Assert.areEqual(inicio, depois.SCO_Data_Reuniao_Agendada__c, 'Remarcar não muda a data.');
    }
  }

  // ============================================================ isolamento

  // T13. Tarefa concluída e evento ligados a Contato: nenhum erro.
  @IsTest
  static void t13AtividadeDeContatoSemErro() {
    Id contatoId = [SELECT Id FROM Contact WHERE LastName = 'SCO 12162 Contato' LIMIT 1].Id;
    System.runAs(bdr()) {
      Task t = tarefa(contatoId, 'Completed', 'Call');
      Event e = evento(contatoId, dezHoras(2));
      Test.startTest();
      Database.SaveResult rt = Database.insert(t, false);
      Database.SaveResult re = Database.insert(e, false);
      Test.stopTest();
      Assert.isTrue(rt.isSuccess(), 'Tarefa de Contato salva sem erro: ' + rt.getErrors());
      Assert.isTrue(re.isSuccess(), 'Evento de Contato salvo sem erro: ' + re.getErrors());
    }
  }

  // T14. Lead SOL: este flow nunca leva a "Em contato".
  @IsTest
  static void t14LeadSolNaoVaiParaEmContato() {
    Lead sol = new Lead(
      RecordTypeId = rt('SOL'),
      LastName = 'Lead SOL 12162',
      Company = 'Empresa SOL 12162',
      Status = 'Recebido - MQL',
      CNPJ__c = '11222333000181'
    );
    insert sol;
    Test.startTest();
    insert tarefa(sol.Id, 'Completed', 'Call');
    Test.stopTest();
    Assert.areNotEqual(EM_CONTATO, recarregar(sol.Id).Status, 'Lead SOL não vira Em contato por este flow.');
  }

  // ============================================================ volume

  // T15a. 200 Leads em Novo + 200 tarefas concluídas num único insert.
  @IsTest
  static void t15VolumeTarefas() {
    System.runAs(bdr()) {
      List<Lead> leads = new List<Lead>();
      for (Integer i = 0; i < 200; i++) {
        leads.add(novoLeadSco(NOVO, i));
      }
      insert leads;
      List<Task> tarefas = new List<Task>();
      for (Lead l : leads) {
        tarefas.add(tarefa(l.Id, 'Completed', 'Call'));
      }
      Test.startTest();
      insert tarefas;
      Test.stopTest();
      Assert.areEqual(
        200,
        [SELECT COUNT() FROM Lead WHERE Id IN :leads AND Status = :EM_CONTATO],
        '200 Leads em Em contato.'
      );
    }
  }

  // T15b. 200 Leads em Novo + 200 eventos num único insert.
  @IsTest
  static void t15VolumeEventos() {
    System.runAs(bdr()) {
      List<Lead> leads = new List<Lead>();
      for (Integer i = 0; i < 200; i++) {
        leads.add(novoLeadSco(NOVO, i));
      }
      insert leads;
      Datetime inicio = dezHoras(2);
      List<Event> eventos = new List<Event>();
      for (Lead l : leads) {
        eventos.add(evento(l.Id, inicio));
      }
      Test.startTest();
      insert eventos;
      Test.stopTest();
      Assert.areEqual(
        200,
        [SELECT COUNT() FROM Lead WHERE Id IN :leads AND Status = :REUNIAO AND SCO_Data_Reuniao_Agendada__c = :inicio],
        '200 Leads em Reunião agendada com a data.'
      );
    }
  }
}
