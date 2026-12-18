/**
 * CLICKUP-12164 (US-16) — Cadência de follow-up da proposta da Oportunidade S Company.
 *
 * Cobre os flows SCO_Oportunidade_Cadencia_FollowUp (ramos A, B e C) e
 * SCO_FollowUp_Resposta_Cancela_Padrao, as VRs SCO_FollowUp_Exige_Resultado,
 * SCO_FollowUp_Resultado_Imutavel, SCO_Resultado_FollowUp_So_No_FollowUp e
 * SCO_Proximo_FollowUp_Futuro e a FLS do PS_SCO_Comercial nos campos novos.
 * O scheduled path de SCO_Oportunidade_Fim_Cadencia não roda em Apex: o tipo
 * CADENCIA_SEM_RESPOSTA do serviço é coberto em SCONotificacaoEmailTest (E19);
 * aqui (T11) só se prova que a Oportunidade entra na condição do flow.
 *
 * API 67.0: Apex roda em user context. Preparo de dados em `as system`,
 * verificações em WITH SYSTEM_MODE; acesso do Executivo provado com
 * System.runAs + AccessLevel.USER_MODE.
 */
@IsTest
private class SCOCadenciaFollowUpTest {
  private static final String TIPO_PADRAO = 'Follow-up da proposta';
  private static final String TIPO_COMBINADO = 'Follow-up combinado';
  private static final String COM_RESPOSTA = 'Com resposta';
  private static final String SEM_RESPOSTA = 'Sem resposta';
  private static final String CONTA = 'Conta SCO12164';
  private static final String MSG_EXIGE = 'Informe o resultado do follow-up.';
  private static final String MSG_IMUTAVEL = 'O resultado do follow-up não pode ser alterado.';
  private static final String MSG_SO_FOLLOWUP = 'O resultado do follow-up só se aplica aos follow-ups.';
  private static final String MSG_FUTURA = 'A data do próximo follow-up deve ser futura.';
  private static Id contaCache;

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
      UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1];
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User exec = new User(
        FirstName = 'SCO12164',
        LastName = 'Executivo',
        CommunityNickname = ('sco12164exec' + unico).left(40),
        Alias = 'sco12164',
        Email = 'sco12164.exec@arnone.invalid',
        Username = 'sco12164.exec' + unico + '@arnone.cadencia.test.invalid',
        ProfileId = padrao.Id,
        UserRoleId = papel.Id,
        TimeZoneSidKey = 'America/Sao_Paulo',
        LocaleSidKey = 'pt_BR',
        EmailEncodingKey = 'UTF-8',
        LanguageLocaleKey = 'pt_BR'
      );
      insert as system exec;
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')]) {
        psas.add(new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = ps.Id));
      }
      System.assertEquals(2, psas.size(), 'PS_SCO_Comercial e PS_Cargo_Vendedor precisam existir.');
      insert as system psas;
    }
    insert as system new Account(Name = CONTA);
  }

  // ============================================================ helpers

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /** Uma consulta por transação (os fixtures de volume montam 200 Oportunidades). */
  private static Id contaId() {
    if (contaCache == null) {
      contaCache = [SELECT Id FROM Account WHERE Name = :CONTA WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return contaCache;
  }

  private static User executivo() {
    return [SELECT Id FROM User WHERE FirstName = 'SCO12164' AND LastName = 'Executivo' WITH SYSTEM_MODE LIMIT 1];
  }

  private static Opportunity novaOpp(String etapa, Boolean licitacao, Id dono) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'Opp SCO12164 ' + Math.abs(Crypto.getRandomInteger()),
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = etapa,
      SCO_Licitacao__c = licitacao,
      OwnerId = dono
    );
  }

  /** Oportunidade SCO em "Proposta em Emissão", pronta para emitir. */
  private static Opportunity oppEmEmissao(Boolean licitacao) {
    Opportunity o = novaOpp('Oportunidade', licitacao, executivo().Id);
    insert as system o;
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta em Emissão');
    return o;
  }

  private static void emitir(Id oppId) {
    update as system new Opportunity(Id = oppId, StageName = 'Proposta Emitida');
  }

  /** Oportunidade SCO já em "Proposta Emitida", sem licitação (com os 3 follow-ups). */
  private static Opportunity oppEmitida() {
    Opportunity o = oppEmEmissao(false);
    emitir(o.Id);
    return o;
  }

  private static List<Task> followUps(Id oppId) {
    return [
      SELECT Id, Subject, ActivityDate, Status, IsClosed, OwnerId, WhatId, SCO_Tipo_Tarefa__c, SCO_Prazo__c, SCO_Resultado_Follow_Up__c
      FROM Task
      WHERE WhatId = :oppId AND SCO_Tipo_Tarefa__c IN (:TIPO_PADRAO, :TIPO_COMBINADO)
      WITH SYSTEM_MODE
      ORDER BY Subject
    ];
  }

  private static Task porAssunto(List<Task> tarefas, String assunto) {
    for (Task t : tarefas) {
      if (t.Subject == assunto) {
        return t;
      }
    }
    Assert.fail('Tarefa "' + assunto + '" não encontrada.');
    return null;
  }

  private static Opportunity recarregar(Id oppId) {
    return [
      SELECT Id, StageName, SCO_Follow_Ups_Gerados__c, SCO_Data_Emissao_Proposta__c, SCO_Data_Proximo_Follow_Up__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  /** Vencimento esperado: dataOrigem = emissão e horas = 9 x N (mesma regra do flow). */
  private static Date esperado(Date emissao, Integer diasUteis) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.dataOrigem = emissao;
    e.horas = 9 * diasUteis;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0].dataVencimento;
  }

  private static String erro(Database.SaveResult r) {
    return r.isSuccess() ? null : r.getErrors()[0].getMessage();
  }

  /** Atualiza como o Executivo, em USER_MODE (prova a FLS do PS_SCO_Comercial). */
  private static String atualizarComoExecutivo(SObject registro) {
    String mensagem;
    System.runAs(executivo()) {
      try {
        mensagem = erro(Database.update(registro, false, AccessLevel.USER_MODE));
      } catch (Exception e) {
        // Campo sem permissão de edição em USER_MODE lança exceção em vez de SaveResult.
        mensagem = e.getTypeName() + ': ' + e.getMessage();
      }
    }
    return mensagem;
  }

  private static void responder(Id tarefaId, String resultado) {
    update as system new Task(Id = tarefaId, Status = 'Completed', SCO_Resultado_Follow_Up__c = resultado);
  }

  private static Id anexar(Id local, String tipo) {
    ContentVersion cv = new ContentVersion(
      Title = 'SCO12164 ' + tipo,
      PathOnClient = 'SCO12164 ' + tipo + '.pdf',
      VersionData = Blob.valueOf('conteudo ' + tipo),
      FirstPublishLocationId = local,
      SCO_Tipo_Documento__c = tipo
    );
    insert as system cv;
    return cv.Id;
  }

  // ============================================================ ramo A — criação

  /** T1. Entrada em "Proposta Emitida" sem licitação: 3 follow-ups em D+1, D+7 e D+15 úteis; controle marcado. */
  @IsTest
  static void t01EmissaoCriaTresFollowUps() {
    Opportunity o = oppEmEmissao(false);
    Id dono = executivo().Id;

    Test.startTest();
    emitir(o.Id);
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.isNotNull(depois.SCO_Data_Emissao_Proposta__c, 'T1: data de emissão gravada pelo 12146.');
    Assert.isTrue(depois.SCO_Follow_Ups_Gerados__c, 'T1: controle marcado.');
    List<Task> tarefas = followUps(o.Id);
    Assert.areEqual(3, tarefas.size(), 'T1: 3 follow-ups.');
    Map<String, Integer> dias = new Map<String, Integer>{ 'Follow-up 1' => 1, 'Follow-up 2' => 7, 'Follow-up 3' => 15 };
    for (String assunto : dias.keySet()) {
      Task t = porAssunto(tarefas, assunto);
      Assert.areEqual(TIPO_PADRAO, t.SCO_Tipo_Tarefa__c, 'T1: tipo de ' + assunto);
      Assert.areEqual(dono, t.OwnerId, 'T1: dono = dono da Oportunidade em ' + assunto);
      Assert.areEqual(o.Id, t.WhatId, 'T1: ligada à Oportunidade em ' + assunto);
      Assert.isFalse(t.IsClosed, 'T1: aberta em ' + assunto);
      Assert.isNull(t.SCO_Prazo__c, 'T1: sem prazo exato (sem alerta de metade) em ' + assunto);
      Assert.areEqual(
        esperado(depois.SCO_Data_Emissao_Proposta__c, dias.get(assunto)),
        t.ActivityDate,
        'T1: vencimento D+' + dias.get(assunto) + ' úteis em ' + assunto
      );
    }
    Assert.isTrue(
      porAssunto(tarefas, 'Follow-up 1').ActivityDate > depois.SCO_Data_Emissao_Proposta__c,
      'T1: D+1 é depois da emissão.'
    );
    Assert.isTrue(
      porAssunto(tarefas, 'Follow-up 1').ActivityDate < porAssunto(tarefas, 'Follow-up 2').ActivityDate &&
      porAssunto(tarefas, 'Follow-up 2').ActivityDate < porAssunto(tarefas, 'Follow-up 3').ActivityDate,
      'T1: datas crescentes.'
    );
  }

  /** T1b. Regra de dias úteis: emissão numa segunda sem feriado vence terça, +7 e +15 dias úteis. */
  @IsTest
  static void t01bDiasUteisAPartirDeSegunda() {
    // Segunda-feira, 1º de março de 2027: semanas de 1/3 a 22/3 sem feriado nacional.
    Date segunda = Date.newInstance(2027, 3, 1);
    Test.startTest();
    Date d1 = esperado(segunda, 1);
    Date d7 = esperado(segunda, 7);
    Date d15 = esperado(segunda, 15);
    Test.stopTest();
    Assert.areEqual(Date.newInstance(2027, 3, 2), d1, 'T1b: D+1 = terça.');
    Assert.areEqual(Date.newInstance(2027, 3, 10), d7, 'T1b: D+7 úteis = quarta da semana seguinte.');
    Assert.areEqual(Date.newInstance(2027, 3, 22), d15, 'T1b: D+15 úteis = segunda, três semanas depois.');
  }

  /** T2. Com licitação: nenhum follow-up e controle desmarcado. */
  @IsTest
  static void t02LicitacaoNaoGera() {
    Opportunity o = oppEmEmissao(true);

    Test.startTest();
    emitir(o.Id);
    Test.stopTest();

    Assert.areEqual(0, followUps(o.Id).size(), 'T2: licitação não gera follow-up.');
    Assert.isFalse(recarregar(o.Id).SCO_Follow_Ups_Gerados__c, 'T2: controle desmarcado.');
  }

  /** T3. Sai para "Proposta em Emissão" e volta: continuam 3, nenhum novo e nenhum cancelado. */
  @IsTest
  static void t03ReentradaNaoRecria() {
    Opportunity o = oppEmitida();

    Test.startTest();
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta em Emissão');
    emitir(o.Id);
    Test.stopTest();

    List<Task> tarefas = followUps(o.Id);
    Assert.areEqual(3, tarefas.size(), 'T3: continuam 3 follow-ups.');
    for (Task t : tarefas) {
      Assert.areEqual('Open', t.Status, 'T3: nenhum cancelado (' + t.Subject + ').');
    }
    Assert.isTrue(recarregar(o.Id).SCO_Follow_Ups_Gerados__c, 'T3: controle continua marcado.');
  }

  // ============================================================ resultado do follow-up

  /** T4. Concluir sem resultado: bloqueio. Resultado em tarefa de outro tipo: bloqueio. */
  @IsTest
  static void t04ConcluirSemResultadoBloqueia() {
    Opportunity o = oppEmitida();
    Task fu1 = porAssunto(followUps(o.Id), 'Follow-up 1');
    Task comum = new Task(Subject = 'Ligação SCO12164', WhatId = o.Id, OwnerId = executivo().Id);
    insert as system comum;

    Test.startTest();
    String semResultado = atualizarComoExecutivo(new Task(Id = fu1.Id, Status = 'Completed'));
    String outroTipo = atualizarComoExecutivo(new Task(Id = comum.Id, SCO_Resultado_Follow_Up__c = COM_RESPOSTA));
    Test.stopTest();

    Assert.areEqual(MSG_EXIGE, semResultado, 'T4: exige o resultado.');
    Assert.areEqual(MSG_SO_FOLLOWUP, outroTipo, 'T4: resultado só nos follow-ups.');
    Assert.isFalse(porAssunto(followUps(o.Id), 'Follow-up 1').IsClosed, 'T4: continua aberto.');
  }

  /** T5. Primeiro "Com resposta" (pelo Executivo, USER_MODE): o 2º e o 3º ficam "Cancelada". */
  @IsTest
  static void t05ComRespostaCancelaPadrao() {
    Opportunity o = oppEmitida();
    Task fu1 = porAssunto(followUps(o.Id), 'Follow-up 1');

    Test.startTest();
    String r = atualizarComoExecutivo(new Task(Id = fu1.Id, Status = 'Completed', SCO_Resultado_Follow_Up__c = COM_RESPOSTA));
    Test.stopTest();

    Assert.isNull(r, 'T5: Executivo conclui com resultado: ' + r);
    List<Task> tarefas = followUps(o.Id);
    Assert.areEqual('Completed', porAssunto(tarefas, 'Follow-up 1').Status, 'T5: o 1º fica concluído.');
    Assert.areEqual(COM_RESPOSTA, porAssunto(tarefas, 'Follow-up 1').SCO_Resultado_Follow_Up__c, 'T5: resultado gravado.');
    Assert.areEqual('Cancelada', porAssunto(tarefas, 'Follow-up 2').Status, 'T5: o 2º é cancelado.');
    Assert.areEqual('Cancelada', porAssunto(tarefas, 'Follow-up 3').Status, 'T5: o 3º é cancelado.');
  }

  /** T5b. "Sem resposta" não cancela nada. */
  @IsTest
  static void t05bSemRespostaNaoCancela() {
    Opportunity o = oppEmitida();
    Task fu1 = porAssunto(followUps(o.Id), 'Follow-up 1');

    Test.startTest();
    responder(fu1.Id, SEM_RESPOSTA);
    Test.stopTest();

    List<Task> tarefas = followUps(o.Id);
    Assert.areEqual('Open', porAssunto(tarefas, 'Follow-up 2').Status, 'T5b: o 2º continua aberto.');
    Assert.areEqual('Open', porAssunto(tarefas, 'Follow-up 3').Status, 'T5b: o 3º continua aberto.');
  }

  /** T6. Resultado alterado depois da conclusão: bloqueio. */
  @IsTest
  static void t06ResultadoImutavel() {
    Opportunity o = oppEmitida();
    Task fu1 = porAssunto(followUps(o.Id), 'Follow-up 1');
    responder(fu1.Id, SEM_RESPOSTA);

    Test.startTest();
    String r = atualizarComoExecutivo(new Task(Id = fu1.Id, SCO_Resultado_Follow_Up__c = COM_RESPOSTA));
    Test.stopTest();

    Assert.areEqual(MSG_IMUTAVEL, r, 'T6: resultado imutável.');
    Assert.areEqual(SEM_RESPOSTA, porAssunto(followUps(o.Id), 'Follow-up 1').SCO_Resultado_Follow_Up__c, 'T6: resultado mantido.');
  }

  // ============================================================ ramo C — data combinada

  /** T7. Data do próximo follow-up = hoje + 20: o próximo aberto (menor vencimento) passa a vencer nessa data. */
  @IsTest
  static void t07DataCombinadaAjustaProximoAberto() {
    Opportunity o = oppEmitida();
    Date combinada = Date.today().addDays(20);

    Test.startTest();
    String r = atualizarComoExecutivo(new Opportunity(Id = o.Id, SCO_Data_Proximo_Follow_Up__c = combinada));
    Test.stopTest();

    Assert.isNull(r, 'T7: Executivo informa a data: ' + r);
    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(combinada, depois.SCO_Data_Proximo_Follow_Up__c, 'T7: data registrada no campo.');
    List<Task> tarefas = followUps(o.Id);
    Assert.areEqual(3, tarefas.size(), 'T7: nenhum follow-up novo.');
    Assert.areEqual(combinada, porAssunto(tarefas, 'Follow-up 1').ActivityDate, 'T7: o Follow-up 1 (menor vencimento) vence na data.');
    Assert.areEqual(
      esperado(depois.SCO_Data_Emissao_Proposta__c, 7),
      porAssunto(tarefas, 'Follow-up 2').ActivityDate,
      'T7: o Follow-up 2 não muda.'
    );
  }

  /** T8. Sem follow-up aberto, data preenchida: cria "Follow-up combinado" para o dono. */
  @IsTest
  static void t08SemAbertoCriaCombinado() {
    Opportunity o = oppEmitida();
    responder(porAssunto(followUps(o.Id), 'Follow-up 1').Id, COM_RESPOSTA);
    Date combinada = Date.today().addDays(20);

    Test.startTest();
    String r = atualizarComoExecutivo(new Opportunity(Id = o.Id, SCO_Data_Proximo_Follow_Up__c = combinada));
    Test.stopTest();

    Assert.isNull(r, 'T8: data salva: ' + r);
    List<Task> combinados = [
      SELECT Subject, ActivityDate, OwnerId, IsClosed
      FROM Task
      WHERE WhatId = :o.Id AND SCO_Tipo_Tarefa__c = :TIPO_COMBINADO
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(1, combinados.size(), 'T8: um Follow-up combinado.');
    Assert.areEqual('Follow-up combinado', combinados[0].Subject, 'T8: assunto.');
    Assert.areEqual(combinada, combinados[0].ActivityDate, 'T8: vence na data combinada.');
    Assert.areEqual(executivo().Id, combinados[0].OwnerId, 'T8: dono = dono da Oportunidade.');
    Assert.isFalse(combinados[0].IsClosed, 'T8: aberto.');
  }

  /** T8b. Nova data com o combinado aberto: ajusta o combinado, não cria outro. Concluí-lo exige resultado. */
  @IsTest
  static void t08bNovaDataAjustaCombinado() {
    Opportunity o = oppEmitida();
    responder(porAssunto(followUps(o.Id), 'Follow-up 1').Id, COM_RESPOSTA);
    update as system new Opportunity(Id = o.Id, SCO_Data_Proximo_Follow_Up__c = Date.today().addDays(20));

    Test.startTest();
    update as system new Opportunity(Id = o.Id, SCO_Data_Proximo_Follow_Up__c = Date.today().addDays(25));
    Task combinado = [SELECT Id FROM Task WHERE WhatId = :o.Id AND SCO_Tipo_Tarefa__c = :TIPO_COMBINADO WITH SYSTEM_MODE];
    String semResultado = atualizarComoExecutivo(new Task(Id = combinado.Id, Status = 'Completed'));
    Test.stopTest();

    List<Task> combinados = [SELECT ActivityDate FROM Task WHERE WhatId = :o.Id AND SCO_Tipo_Tarefa__c = :TIPO_COMBINADO WITH SYSTEM_MODE];
    Assert.areEqual(1, combinados.size(), 'T8b: continua um combinado.');
    Assert.areEqual(Date.today().addDays(25), combinados[0].ActivityDate, 'T8b: vencimento ajustado.');
    Assert.areEqual(MSG_EXIGE, semResultado, 'T8b: combinado também exige o resultado.');
  }

  /** T9. Data de hoje ou passada: bloqueio. */
  @IsTest
  static void t09DataPassadaBloqueia() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String hoje = atualizarComoExecutivo(new Opportunity(Id = o.Id, SCO_Data_Proximo_Follow_Up__c = Date.today()));
    String ontem = atualizarComoExecutivo(new Opportunity(Id = o.Id, SCO_Data_Proximo_Follow_Up__c = Date.today().addDays(-1)));
    Test.stopTest();

    Assert.areEqual(MSG_FUTURA, hoje, 'T9: hoje bloqueia.');
    Assert.areEqual(MSG_FUTURA, ontem, 'T9: ontem bloqueia.');
    Assert.isNull(recarregar(o.Id).SCO_Data_Proximo_Follow_Up__c, 'T9: campo não muda.');
  }

  // ============================================================ ramo B — saída da etapa

  /** T10. Pausada, Ganho (com os anexos) ou Perdido (com fato e motivo): follow-ups abertos dos dois tipos "Cancelada". */
  @IsTest
  static void t10SaidaDaEtapaCancelaAbertos() {
    Opportunity pausada = oppEmitida();
    Opportunity ganha = oppEmitida();
    Opportunity perdida = oppEmitida();
    // Na perdida, um combinado aberto: prova que os dois tipos são cancelados.
    responder(porAssunto(followUps(perdida.Id), 'Follow-up 1').Id, COM_RESPOSTA);
    update as system new Opportunity(Id = perdida.Id, SCO_Data_Proximo_Follow_Up__c = Date.today().addDays(20));
    anexar(ganha.Id, 'Documento assinado');
    anexar(ganha.Id, 'Proposta comercial');

    Test.startTest();
    update as system new List<Opportunity>{
      new Opportunity(
        Id = pausada.Id,
        StageName = 'Proposta Pausada',
        SCO_Motivo_Pausa__c = 'Aguardando budget do cliente',
        SCO_Data_Prevista_Retomada__c = Date.today().addMonths(3)
      ),
      new Opportunity(Id = ganha.Id, StageName = 'Ganho'),
      new Opportunity(Id = perdida.Id, StageName = 'Perdido', SCO_Fato_Gerador_Perda__c = 'Cancelado', SCO_Motivo_Perda__c = 'Budget')
    };
    Test.stopTest();

    for (Opportunity o : new List<Opportunity>{ pausada, ganha, perdida }) {
      for (Task t : followUps(o.Id)) {
        if (t.SCO_Resultado_Follow_Up__c == COM_RESPOSTA) {
          Assert.areEqual('Completed', t.Status, 'T10: o respondido continua concluído.');
        } else {
          Assert.areEqual('Cancelada', t.Status, 'T10: ' + t.Subject + ' cancelado em ' + recarregar(o.Id).StageName);
        }
      }
    }
    Assert.areEqual(
      1,
      [SELECT COUNT() FROM Task WHERE WhatId = :perdida.Id AND SCO_Tipo_Tarefa__c = :TIPO_COMBINADO AND Status = 'Cancelada' WITH SYSTEM_MODE],
      'T10: Follow-up combinado também cancelado.'
    );
    Assert.areEqual('Ganho', recarregar(ganha.Id).StageName, 'T10: Ganho salvo.');
  }

  // ============================================================ fim da cadência (condição do flow)

  /** T11. Oportunidade emitida com follow-ups atende a condição do Fim_Cadencia; o envio é coberto no E19. */
  @IsTest
  static void t11CondicaoFimCadencia() {
    Opportunity o = oppEmitida();
    Opportunity depois = [
      SELECT RecordType.DeveloperName, StageName, SCO_Follow_Ups_Gerados__c, SCO_Data_Emissao_Proposta__c
      FROM Opportunity
      WHERE Id = :o.Id
      WITH SYSTEM_MODE
    ];
    Test.startTest();
    SCONotificacaoEmailService.Resultado r = SCONotificacaoEmailService.enviar(
      SCONotificacaoEmailService.CADENCIA_SEM_RESPOSTA,
      new List<Id>{ o.Id }
    );
    Test.stopTest();
    Assert.areEqual('SCO', depois.RecordType.DeveloperName, 'T11: RT SCO.');
    Assert.areEqual('Proposta Emitida', depois.StageName, 'T11: etapa.');
    Assert.isTrue(depois.SCO_Follow_Ups_Gerados__c, 'T11: follow-ups gerados.');
    Assert.isNotNull(depois.SCO_Data_Emissao_Proposta__c, 'T11: time source preenchido.');
    Assert.areEqual(0, r.montados, 'T11: emitida hoje, antes dos 30 dias, não avisa.');
  }

  // ============================================================ volume, outra BU e persona

  /** T12. Volume: 200 Oportunidades entram em "Proposta Emitida" de uma vez: 600 follow-ups sem erro de limite. */
  @IsTest
  static void t12Volume200() {
    Id dono = executivo().Id;
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      Opportunity o = novaOpp('Proposta em Emissão', false, dono);
      o.Name = 'Opp SCO12164 volume ' + i;
      opps.add(o);
    }
    insert as system opps;
    List<Opportunity> emitir = new List<Opportunity>();
    for (Opportunity o : opps) {
      emitir.add(new Opportunity(Id = o.Id, StageName = 'Proposta Emitida'));
    }

    Test.startTest();
    update as system emitir;
    Integer soql = Limits.getQueries();
    Integer dml = Limits.getDmlStatements();
    Test.stopTest();

    Map<Id, Opportunity> ids = new Map<Id, Opportunity>(opps);
    Assert.areEqual(
      600,
      [SELECT COUNT() FROM Task WHERE WhatId IN :ids.keySet() AND SCO_Tipo_Tarefa__c = :TIPO_PADRAO WITH SYSTEM_MODE],
      'T12: 600 follow-ups.'
    );
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :ids.keySet() AND SCO_Follow_Ups_Gerados__c = TRUE WITH SYSTEM_MODE],
      'T12: 200 controles marcados.'
    );
    Assert.isTrue(soql < Limits.getLimitQueries(), 'T12: sem estouro de SOQL: ' + soql);
    Assert.isTrue(dml < Limits.getLimitDmlStatements(), 'T12: sem estouro de DML: ' + dml);
  }

  /** T13. Oportunidade SOL: nada acontece, nem com a data do próximo follow-up preenchida. */
  @IsTest
  static void t13OutraBuIgnorada() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL SCO12164',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico'
    );
    insert as system sol;

    Test.startTest();
    update as system new Opportunity(Id = sol.Id, SCO_Data_Proximo_Follow_Up__c = Date.today());
    Test.stopTest();

    Assert.areEqual(0, followUps(sol.Id).size(), 'T13: SOL não gera follow-up.');
    Assert.isFalse(recarregar(sol.Id).SCO_Follow_Ups_Gerados__c, 'T13: controle desmarcado.');
  }

  /** T14. Persona: o Executivo edita o resultado e a data combinada, só lê o controle e vê os próprios follow-ups. */
  @IsTest
  static void t14AcessoDoExecutivo() {
    Opportunity o = oppEmitida();
    Boolean resultadoEdit;
    Boolean dataEdit;
    Boolean controleLe;
    Boolean controleEdit;
    Integer vistos;
    Test.startTest();
    System.runAs(executivo()) {
      resultadoEdit = Schema.SObjectType.Task.fields.SCO_Resultado_Follow_Up__c.isUpdateable();
      dataEdit = Schema.SObjectType.Opportunity.fields.SCO_Data_Proximo_Follow_Up__c.isUpdateable();
      controleLe = Schema.SObjectType.Opportunity.fields.SCO_Follow_Ups_Gerados__c.isAccessible();
      controleEdit = Schema.SObjectType.Opportunity.fields.SCO_Follow_Ups_Gerados__c.isUpdateable();
      vistos = [
        SELECT COUNT()
        FROM Task
        WHERE WhatId = :o.Id AND SCO_Tipo_Tarefa__c = :TIPO_PADRAO AND SCO_Resultado_Follow_Up__c = NULL
        WITH USER_MODE
      ];
    }
    String editarControle = atualizarComoExecutivo(new Opportunity(Id = o.Id, SCO_Follow_Ups_Gerados__c = false));
    Test.stopTest();

    Assert.isTrue(resultadoEdit, 'T14: Resultado do follow-up editável.');
    Assert.isTrue(dataEdit, 'T14: Data do próximo follow-up editável.');
    Assert.isTrue(controleLe, 'T14: Follow-ups gerados legível.');
    Assert.isFalse(controleEdit, 'T14: Follow-ups gerados somente leitura.');
    Assert.areEqual(3, vistos, 'T14: o Executivo vê os 3 follow-ups em USER_MODE.');
    Assert.isNotNull(editarControle, 'T14: o Executivo não altera o controle em USER_MODE.');
    Assert.isTrue(recarregar(o.Id).SCO_Follow_Ups_Gerados__c, 'T14: controle intacto.');
  }
}
