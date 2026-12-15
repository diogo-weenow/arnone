/**
 * CLICKUP-12159 (US-14) — Confirmação de comparecimento e reagendamento da
 * reunião do Lead S Company.
 *
 * Cobre:
 * - o subflow SCO_Lead_Criar_Confirmacao_Reuniao (chamado por Flow.Interview:
 *   o caminho agendado "Na hora da reunião" do SCO_Lead_Agendar_Confirmacao_Reuniao
 *   não é executável em Apex; por isso os Leads têm a reunião no passado);
 * - o flow SCO_Processar_Confirmacao_Reuniao (conclusão da tarefa);
 * - o flow before-save SCO_Lead_Reagendar_Por_Data;
 * - as VRs SCO_Confirmacao_Exige_Resultado, SCO_Confirmacao_Concluida_Imutavel,
 *   SCO_Resultado_So_Na_Confirmacao, SCO_Reagendamento_Exige_Nova_Data e a
 *   SOL_Cancelada_Exige_Classificacao ajustada;
 * - o acesso por persona (BDR, Executivo, Diretora).
 *
 * API 67.0: Apex roda em user context por padrão e o admin que executa o teste
 * não tem FLS nos campos de BU (só no PS da BU). Por isso o preparo grava
 * em system mode (`as system`), as VERIFICAÇÕES consultam WITH SYSTEM_MODE e o
 * acesso por persona é provado à parte, em USER_MODE dentro de System.runAs.
 * Leads com origem Lista_Outbound: ficam fora do rodízio de BDR (CLICKUP-12157).
 * O Executivo é preenchido no próprio insert, então o executivo automático
 * (CLICKUP-12161) não age. Os e-mails do CLICKUP-12145 não são medidos aqui.
 * Datas fixas: semana de 09 a 13/11/2026, sem feriado; São Paulo é UTC-3 o
 * ano inteiro, então o instante é montado em GMT + 3h.
 */
@IsTest
private class SCOConfirmacaoReuniaoTest {
  private static final String TIPO_CONFIRMACAO = 'Confirmação de reunião';
  private static final String TIPO_REAGENDAMENTO = 'Reagendamento de reunião';
  private static final String SUBFLOW = 'SCO_Lead_Criar_Confirmacao_Reuniao';
  private static final String MSG_EXIGE_RESULTADO = 'Informe o resultado da reunião antes de concluir a tarefa.';
  private static final String MSG_IMUTAVEL = 'A confirmação de reunião já foi concluída e não pode ser alterada.';
  private static final String MSG_SO_CONFIRMACAO = 'O resultado da reunião só se aplica à tarefa Confirmar reunião.';
  private static final String MSG_NOVA_DATA = 'Informe a nova data da reunião.';

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      User bdr = novoUsuario('bdr', 'Comercial_SCO');
      User bdr2 = novoUsuario('bdr2', 'Comercial_SCO');
      User exec = novoUsuario('exec', 'Comercial_SCO');
      User inativo = novoUsuario('inativo', 'Comercial_SCO');
      User diretora = novoUsuario('diretora', 'Diretoria_SCO');
      List<User> us = new List<User>{ bdr, bdr2, exec, inativo, diretora };
      insert us;

      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor', 'PS_Cargo_Gestor')
      ]) {
        ps.put(p.Name, p.Id);
      }
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (User u : new List<User>{ bdr, bdr2, exec, inativo }) {
        psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_SCO_Comercial')));
        psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')));
      }
      psas.add(new PermissionSetAssignment(AssigneeId = diretora.Id, PermissionSetId = ps.get('PS_SCO_Comercial')));
      psas.add(new PermissionSetAssignment(AssigneeId = diretora.Id, PermissionSetId = ps.get('PS_Cargo_Gestor')));
      insert psas;

      inativo.IsActive = false;
      update inativo;
    }
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole r = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'T12159',
      LastName = 'Sco ' + apelido,
      CommunityNickname = ('t12159' + apelido + unico).left(40),
      Alias = ('t9' + apelido).left(8),
      Email = 't12159.' + apelido + '@arnone.invalid',
      Username = 't12159.' + apelido + unico + '@arnone.confirmacao.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = r.Id,
      Department = 'SCO',
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuario(String apelido) {
    return [SELECT Id FROM User WHERE LastName = :('Sco ' + apelido) AND FirstName = 'T12159' LIMIT 1];
  }

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /** Instante de parede em São Paulo (UTC-3). */
  private static Datetime sp(Integer ano, Integer mes, Integer dia, Integer hora, Integer minuto) {
    return Datetime.newInstanceGmt(ano, mes, dia, hora, minuto, 0).addHours(3);
  }

  /** Lead SCO em "Reunião agendada", outbound, com Executivo já preenchido. */
  private static Lead novoLeadReuniao(Datetime reuniao, Id executivo) {
    return new Lead(
      RecordTypeId = rt('SCO'),
      LastName = 'T12159 Lead',
      Company = 'T12159 Empresa',
      LeadSource = 'Lista_Outbound',
      Status = 'Reunião agendada',
      SCO_Data_Reuniao_Agendada__c = reuniao,
      SCO_Executivo_Responsavel__c = executivo
    );
  }

  /** O BDR cadastra (dono = BDR). Preparo em system mode (FLS do admin). */
  private static List<Lead> criar(List<Lead> ls) {
    System.runAs(usuario('bdr')) {
      insert as system ls;
    }
    return ls;
  }

  private static Lead criar(Lead l) {
    criar(new List<Lead>{ l });
    return l;
  }

  private static void rodarSubflow(Id leadId) {
    Flow.Interview fi = Flow.Interview.createInterview(SUBFLOW, new Map<String, Object>{ 'recordId' => String.valueOf(leadId) });
    fi.start();
  }

  private static Lead ler(Id leadId) {
    return [
      SELECT
        Id,
        OwnerId,
        Status,
        SCO_Reagendamentos__c,
        SCO_Data_Reuniao_Realizada__c,
        SCO_Motivo_Nutricao__c,
        SCO_Data_Retomada__c,
        SCO_Motivo_Desqualificacao__c,
        SCO_Executivo_Responsavel__c
      FROM Lead
      WHERE Id = :leadId
      WITH SYSTEM_MODE
    ];
  }

  private static List<Task> tarefas(Id leadId, String tipo) {
    return [
      SELECT Id, OwnerId, Subject, Status, ActivityDate, SCO_Prazo__c, SCO_Tipo_Tarefa__c, SCO_Resultado_Reuniao__c, Description, WhoId
      FROM Task
      WHERE WhoId = :leadId AND SCO_Tipo_Tarefa__c = :tipo
      WITH SYSTEM_MODE
      ORDER BY CreatedDate, Id
    ];
  }

  private static List<Task> abertas(Id leadId, String tipo) {
    List<Task> r = new List<Task>();
    for (Task t : tarefas(leadId, tipo)) {
      if (t.Status == 'Open') {
        r.add(t);
      }
    }
    return r;
  }

  /** Confirmação criada direto (preparo), para os testes da conclusão. */
  private static Task novaConfirmacao(Id leadId, Id dono) {
    return new Task(
      Subject = 'Confirmar reunião',
      WhoId = leadId,
      OwnerId = dono,
      ActivityDate = Date.today(),
      SCO_Tipo_Tarefa__c = TIPO_CONFIRMACAO
    );
  }

  private static Task criarConfirmacao(Id leadId, Id dono) {
    Task t = novaConfirmacao(leadId, dono);
    insert as system t;
    return t;
  }

  /** Conclusão pelo usuário, em USER_MODE, sem lançar exceção. */
  private static Database.SaveResult concluir(User u, Id taskId, String resultado) {
    Database.SaveResult r;
    System.runAs(u) {
      r = Database.update(
        new Task(Id = taskId, Status = 'Completed', SCO_Resultado_Reuniao__c = resultado),
        false,
        AccessLevel.USER_MODE
      );
    }
    return r;
  }

  private static String erros(Database.SaveResult r) {
    List<String> ms = new List<String>();
    for (Database.Error e : r.getErrors()) {
      ms.add(e.getMessage());
    }
    return String.join(ms, ' | ');
  }

  private static Datetime prazo(Datetime origem, Integer horas) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = origem;
    e.horas = horas;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0].prazo;
  }

  // ============================================================ criação da confirmação

  // T1. Reunião terça 10/11/2026 10h, Executivo E -> 1 "Confirmar reunião" para E,
  //     vencendo quarta 11/11, prazo quarta 17h. O caminho imediato não cria nada.
  // T2. Subflow de novo -> continua 1 tarefa (idempotência).
  @IsTest
  static void t1t2CriaConfirmacaoParaExecutivoUmaVez() {
    User exec = usuario('exec');
    Lead l = criar(novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id));
    Assert.areEqual(0, tarefas(l.Id, TIPO_CONFIRMACAO).size(), 'T1: o caminho imediato não cria a tarefa.');

    Test.startTest();
    rodarSubflow(l.Id);
    rodarSubflow(l.Id);
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_CONFIRMACAO);
    Assert.areEqual(1, ts.size(), 'T1/T2: uma única tarefa "Confirmar reunião".');
    Task t = ts[0];
    Assert.areEqual(exec.Id, t.OwnerId, 'T1: dono = Executivo responsável.');
    Assert.areEqual('Confirmar reunião', t.Subject, 'T1: Subject.');
    Assert.areEqual('Open', t.Status, 'T1: aberta.');
    Assert.areEqual(l.Id, t.WhoId, 'T1: ligada ao Lead.');
    Assert.areEqual(Date.newInstance(2026, 11, 11), t.ActivityDate, 'T1: vence na quarta.');
    Assert.areEqual(sp(2026, 11, 11, 17, 0), t.SCO_Prazo__c, 'T1: prazo quarta 17h.');
    Assert.areEqual('Informe o resultado da reunião: Realizada ou Não compareceu.', t.Description, 'T1: Description.');
  }

  // T3. Sem Executivo -> tarefa para o dono do Lead. Executivo inativo -> idem.
  @IsTest
  static void t3SemExecutivoOuInativoVaiParaDono() {
    User bdr = usuario('bdr');
    User exec = usuario('exec');
    Lead semExec = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    Lead execInativo = novoLeadReuniao(sp(2026, 11, 10, 10, 0), usuario('inativo').Id);
    criar(new List<Lead>{ semExec, execInativo });
    // Só a Diretoria S Company limpa o Executivo (VR SCO_Executivo_Troca_So_Diretoria).
    System.runAs(usuario('diretora')) {
      update as system new Lead(Id = semExec.Id, SCO_Executivo_Responsavel__c = null);
    }
    Assert.isNull(ler(semExec.Id).SCO_Executivo_Responsavel__c, 'T3: pré-condição, sem Executivo.');

    Test.startTest();
    rodarSubflow(semExec.Id);
    rodarSubflow(execInativo.Id);
    Test.stopTest();

    List<Task> a = tarefas(semExec.Id, TIPO_CONFIRMACAO);
    List<Task> b = tarefas(execInativo.Id, TIPO_CONFIRMACAO);
    Assert.areEqual(1, a.size(), 'T3: sem Executivo, uma tarefa.');
    Assert.areEqual(bdr.Id, a[0].OwnerId, 'T3: sem Executivo, dono do Lead.');
    Assert.areEqual(1, b.size(), 'T3: Executivo inativo, uma tarefa.');
    Assert.areEqual(bdr.Id, b[0].OwnerId, 'T3: Executivo inativo, dono do Lead.');
  }

  // T4. Lead fora de "Reunião agendada" -> nenhuma tarefa.
  @IsTest
  static void t4ForaDeReuniaoAgendadaNaoCria() {
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), usuario('exec').Id);
    l.Status = 'Em contato';
    criar(l);

    Test.startTest();
    rodarSubflow(l.Id);
    Test.stopTest();

    Assert.areEqual(0, tarefas(l.Id, TIPO_CONFIRMACAO).size(), 'T4: fora de "Reunião agendada" não cria.');
  }

  // T4b. Reunião ainda no futuro (subflow chamado antes da hora) -> nenhuma tarefa.
  @IsTest
  static void t4bReuniaoFuturaNaoCria() {
    Lead l = criar(novoLeadReuniao(System.now().addHours(2), usuario('exec').Id));

    Test.startTest();
    rodarSubflow(l.Id);
    Test.stopTest();

    Assert.areEqual(0, tarefas(l.Id, TIPO_CONFIRMACAO).size(), 'T4b: antes do horário da reunião não cria.');
  }

  // T5. Data alterada para outro dia e subflow de novo -> a anterior fica
  //     "Cancelada" (prova a SOL_Cancelada_Exige_Classificacao ajustada) e há 1
  //     aberta com a nova data.
  @IsTest
  static void t5NovaDataCancelaAnterior() {
    Lead l = criar(novoLeadReuniao(sp(2026, 11, 10, 10, 0), usuario('exec').Id));
    rodarSubflow(l.Id);
    Id anterior = tarefas(l.Id, TIPO_CONFIRMACAO)[0].Id;

    Test.startTest();
    update as system new Lead(Id = l.Id, SCO_Data_Reuniao_Agendada__c = sp(2026, 11, 12, 10, 0));
    rodarSubflow(l.Id);
    Test.stopTest();

    List<Task> ts = tarefas(l.Id, TIPO_CONFIRMACAO);
    Assert.areEqual(2, ts.size(), 'T5: a anterior e a nova.');
    for (Task t : ts) {
      if (t.Id == anterior) {
        Assert.areEqual('Cancelada', t.Status, 'T5: a anterior foi cancelada.');
      } else {
        Assert.areEqual('Open', t.Status, 'T5: a nova está aberta.');
        Assert.areEqual(Date.newInstance(2026, 11, 13), t.ActivityDate, 'T5: vence no dia útil seguinte à nova data.');
      }
    }
    Assert.areEqual(1, abertas(l.Id, TIPO_CONFIRMACAO).size(), 'T5: só uma aberta.');
  }

  // ============================================================ conclusão

  // T6. Executivo conclui sem resultado -> bloqueio.
  @IsTest
  static void t6ConcluirSemResultadoBloqueia() {
    User exec = usuario('exec');
    Lead l = criar(novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id));
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, null);
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T6: conclusão sem resultado barrada.');
    Assert.isTrue(erros(r).contains(MSG_EXIGE_RESULTADO), 'T6: mensagem. Veio: ' + erros(r));
    Assert.areEqual('Reunião agendada', ler(l.Id).Status, 'T6: Lead inalterado.');
  }

  // T7. "Realizada" com reunião às 22h de terça (quarta em GMT) -> Data da reunião
  //     realizada = terça (dia em São Paulo); Status inalterado.
  @IsTest
  static void t7RealizadaGravaDiaEmSaoPaulo() {
    User exec = usuario('exec');
    Datetime reuniao = sp(2026, 11, 10, 22, 0);
    Assert.areEqual(Date.newInstance(2026, 11, 11), reuniao.dateGmt(), 'T7: pré-condição, em GMT já é quarta.');
    Lead l = criar(novoLeadReuniao(reuniao, exec.Id));
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, 'Realizada');
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T7: conclusão aceita. ' + erros(r));
    Lead d = ler(l.Id);
    Assert.areEqual(Date.newInstance(2026, 11, 10), d.SCO_Data_Reuniao_Realizada__c, 'T7: dia da reunião em São Paulo.');
    Assert.areEqual('Reunião agendada', d.Status, 'T7: Status não muda.');
    Assert.areEqual(0, tarefas(l.Id, TIPO_REAGENDAMENTO).size(), 'T7: sem tarefa de reagendamento.');
  }

  // T8. "Realizada" com a data realizada já preenchida -> não muda.
  @IsTest
  static void t8RealizadaNaoSobrescreve() {
    User exec = usuario('exec');
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    l.SCO_Data_Reuniao_Realizada__c = Date.newInstance(2026, 11, 5);
    criar(l);
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, 'Realizada');
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T8: conclusão aceita. ' + erros(r));
    Assert.areEqual(Date.newInstance(2026, 11, 5), ler(l.Id).SCO_Data_Reuniao_Realizada__c, 'T8: data já preenchida não muda.');
  }

  // T8b. "Realizada" antes do dia da reunião -> a VR SCO_Reuniao_Realizada_Nao_Futura
  //      barra e a mensagem dela aparece na tarefa.
  @IsTest
  static void t8bRealizadaAntesDoDiaBloqueia() {
    User exec = usuario('exec');
    Lead l = criar(novoLeadReuniao(System.now().addDays(3), exec.Id));
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, 'Realizada');
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T8b: "Realizada" antes do dia é barrada.');
    Assert.isTrue(erros(r).contains('Não foi possível processar a confirmação de reunião no Lead'), 'T8b: mensagem do flow. Veio: ' + erros(r));
    Assert.isNull(ler(l.Id).SCO_Data_Reuniao_Realizada__c, 'T8b: Lead inalterado.');
    Assert.areEqual('Open', tarefas(l.Id, TIPO_CONFIRMACAO)[0].Status, 'T8b: tarefa continua aberta.');
  }

  // T9. "Não compareceu" com contador 1 -> "Em contato", contador 2, 1 "Reagendar
  //     reunião" para o BDR responsável, prazo de 18h úteis, Description "2 de 3".
  @IsTest
  static void t9NaoCompareceuReagenda() {
    User exec = usuario('exec');
    User bdr2 = usuario('bdr2');
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    l.SCO_Reagendamentos__c = 1;
    l.SCO_BDR_Responsavel__c = bdr2.Id;
    criar(l);
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Datetime antes = Datetime.now();
    Database.SaveResult r = concluir(exec, t.Id, 'Não compareceu');
    Datetime depois = Datetime.now();
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T9: conclusão aceita. ' + erros(r));
    Lead d = ler(l.Id);
    Assert.areEqual('Em contato', d.Status, 'T9: Lead volta para "Em contato".');
    Assert.areEqual(2, d.SCO_Reagendamentos__c, 'T9: contador soma 1.');
    List<Task> ts = tarefas(l.Id, TIPO_REAGENDAMENTO);
    Assert.areEqual(1, ts.size(), 'T9: uma tarefa "Reagendar reunião".');
    Assert.areEqual(bdr2.Id, ts[0].OwnerId, 'T9: dono = BDR responsável.');
    Assert.areEqual('Reagendar reunião', ts[0].Subject, 'T9: Subject.');
    Assert.areEqual('O cliente não compareceu à reunião. Reagendamento 2 de 3.', ts[0].Description, 'T9: Description.');
    Assert.isTrue(
      ts[0].SCO_Prazo__c >= prazo(antes, 18) && ts[0].SCO_Prazo__c <= prazo(depois, 18),
      'T9: prazo de 18h úteis a partir da conclusão. Veio ' + ts[0].SCO_Prazo__c
    );
    Assert.areEqual(
      SOLBusinessHoursHelper.dataEm(ts[0].SCO_Prazo__c, 'America/Sao_Paulo'),
      ts[0].ActivityDate,
      'T9: vencimento = dia do prazo em São Paulo.'
    );
  }

  // T10. "Não compareceu" com contador 0 (vazio) e sem BDR responsável -> tarefa
  //      para o dono do Lead.
  @IsTest
  static void t10SemBdrVaiParaDono() {
    User exec = usuario('exec');
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    l.SCO_Reagendamentos__c = null;
    criar(l);
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, 'Não compareceu');
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T10: conclusão aceita. ' + erros(r));
    Lead d = ler(l.Id);
    Assert.areEqual(1, d.SCO_Reagendamentos__c, 'T10: vazio conta como 0 e vira 1.');
    List<Task> ts = tarefas(l.Id, TIPO_REAGENDAMENTO);
    Assert.areEqual(1, ts.size(), 'T10: uma tarefa.');
    Assert.areEqual(usuario('bdr').Id, ts[0].OwnerId, 'T10: dono do Lead.');
    Assert.isTrue(ts[0].Description.contains('1 de 3'), 'T10: Description "1 de 3".');
  }

  // T11 (SN-T3, 14/12/2026). "Não compareceu" com contador 3 -> "Desqualificado" com
  //      motivo "Não compareceu à reunião"; data de retomada e motivo de nutrição
  //      inalterados; contador 3; sem tarefa de reagendamento. ("Em nutrição" saiu do funil.)
  @IsTest
  static void t11TerceiroReagendamentoDesqualifica() {
    User exec = usuario('exec');
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    l.SCO_Reagendamentos__c = 3;
    criar(l);
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, 'Não compareceu');
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T11: conclusão aceita. ' + erros(r));
    Lead d = ler(l.Id);
    Assert.areEqual('Desqualificado', d.Status, 'T11: Lead desqualificado.');
    Assert.areEqual('Não compareceu à reunião', d.SCO_Motivo_Desqualificacao__c, 'T11: motivo da desqualificação.');
    Assert.isNull(d.SCO_Motivo_Nutricao__c, 'T11: motivo da nutrição não é gravado.');
    Assert.isNull(d.SCO_Data_Retomada__c, 'T11: data de retomada não é gravada.');
    Assert.areEqual(3, d.SCO_Reagendamentos__c, 'T11: contador fica em 3.');
    Assert.areEqual(0, tarefas(l.Id, TIPO_REAGENDAMENTO).size(), 'T11: sem tarefa de reagendamento.');
  }

  // T12. Reabrir ou mudar o resultado de uma confirmação concluída -> bloqueio.
  @IsTest
  static void t12ConcluidaImutavel() {
    User exec = usuario('exec');
    Lead l = criar(novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id));
    Task t = criarConfirmacao(l.Id, exec.Id);
    Assert.isTrue(concluir(exec, t.Id, 'Realizada').isSuccess(), 'T12: pré-condição, concluída.');

    Test.startTest();
    Database.SaveResult reabrir;
    Database.SaveResult trocar;
    System.runAs(exec) {
      reabrir = Database.update(new Task(Id = t.Id, Status = 'Open'), false, AccessLevel.USER_MODE);
      trocar = Database.update(new Task(Id = t.Id, SCO_Resultado_Reuniao__c = 'Não compareceu'), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    Assert.isFalse(reabrir.isSuccess(), 'T12: reabrir barrado.');
    Assert.isTrue(erros(reabrir).contains(MSG_IMUTAVEL), 'T12: mensagem ao reabrir. Veio: ' + erros(reabrir));
    Assert.isFalse(trocar.isSuccess(), 'T12: trocar o resultado barrado.');
    Assert.isTrue(erros(trocar).contains(MSG_IMUTAVEL), 'T12: mensagem ao trocar. Veio: ' + erros(trocar));
  }

  // T13. Resultado preenchido numa tarefa de outro tipo -> bloqueio.
  @IsTest
  static void t13ResultadoSoNaConfirmacao() {
    Lead l = criar(novoLeadReuniao(sp(2026, 11, 10, 10, 0), usuario('exec').Id));
    Task outra = new Task(Subject = 'Ligar', WhoId = l.Id, SCO_Resultado_Reuniao__c = 'Realizada');

    Test.startTest();
    Database.SaveResult r = Database.insert(outra, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T13: resultado em outra tarefa barrado.');
    Assert.isTrue(erros(r).contains(MSG_SO_CONFIRMACAO), 'T13: mensagem. Veio: ' + erros(r));
  }

  // ============================================================ novo agendamento

  // T14. Lead em "Em contato" com contador 1 recebe nova data futura -> "Reunião
  //      agendada" (before-save). O Executivo continua o mesmo.
  @IsTest
  static void t14NovaDataVoltaParaReuniaoAgendada() {
    User exec = usuario('exec');
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    l.Status = 'Em contato';
    l.SCO_Reagendamentos__c = 1;
    criar(l);

    Test.startTest();
    System.runAs(usuario('bdr')) {
      Database.update(new Lead(Id = l.Id, SCO_Data_Reuniao_Agendada__c = System.now().addDays(2)), AccessLevel.USER_MODE);
    }
    Test.stopTest();

    Lead d = ler(l.Id);
    Assert.areEqual('Reunião agendada', d.Status, 'T14: volta sozinho para "Reunião agendada".');
    Assert.areEqual(exec.Id, d.SCO_Executivo_Responsavel__c, 'T14: Executivo não muda.');
    Assert.areEqual(1, d.SCO_Reagendamentos__c, 'T14: contador não muda.');
  }

  // T14b. Nova data no passado: não volta para "Reunião agendada".
  @IsTest
  static void t14bNovaDataPassadaNaoMuda() {
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), usuario('exec').Id);
    l.Status = 'Em contato';
    l.SCO_Reagendamentos__c = 1;
    criar(l);

    Test.startTest();
    update as system new Lead(Id = l.Id, SCO_Data_Reuniao_Agendada__c = sp(2026, 11, 12, 10, 0));
    Test.stopTest();

    Assert.areEqual('Em contato', ler(l.Id).Status, 'T14b: data passada não reagenda.');
  }

  // T15. Contador 1 e mudança para "Reunião agendada" sem nova data -> bloqueio.
  @IsTest
  static void t15ReagendarSemNovaDataBloqueia() {
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), usuario('exec').Id);
    l.Status = 'Em contato';
    l.SCO_Reagendamentos__c = 1;
    criar(l);

    Test.startTest();
    Database.SaveResult r;
    System.runAs(usuario('bdr')) {
      r = Database.update(new Lead(Id = l.Id, Status = 'Reunião agendada'), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T15: sem nova data é barrado.');
    Assert.isTrue(erros(r).contains(MSG_NOVA_DATA), 'T15: mensagem. Veio: ' + erros(r));
  }

  // T16. Lead já em "Em nutrição" quando a confirmação é concluída com "Não
  //      compareceu" -> Lead inalterado, tarefa concluída.
  @IsTest
  static void t16LeadForaDeReuniaoNaoMuda() {
    User exec = usuario('exec');
    Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
    l.Status = 'Em nutrição';
    l.SCO_Motivo_Nutricao__c = 'Sem retorno';
    l.SCO_Data_Retomada__c = Date.today().addDays(30);
    l.SCO_Reagendamentos__c = 1;
    criar(l);
    Task t = criarConfirmacao(l.Id, exec.Id);

    Test.startTest();
    Database.SaveResult r = concluir(exec, t.Id, 'Não compareceu');
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T16: tarefa conclui normalmente. ' + erros(r));
    Lead d = ler(l.Id);
    Assert.areEqual('Em nutrição', d.Status, 'T16: Status inalterado.');
    Assert.areEqual(1, d.SCO_Reagendamentos__c, 'T16: contador inalterado.');
    Assert.areEqual('Completed', tarefas(l.Id, TIPO_CONFIRMACAO)[0].Status, 'T16: tarefa concluída.');
    Assert.areEqual(0, tarefas(l.Id, TIPO_REAGENDAMENTO).size(), 'T16: sem reagendamento.');
  }

  // ============================================================ acesso, volume e regressão

  // T17. BDR lê e não edita o contador; Executivo conclui a própria confirmação
  //      em USER_MODE; Diretora vê a confirmação do Executivo.
  @IsTest
  static void t17AcessoPorPersona() {
    User bdr = usuario('bdr');
    User exec = usuario('exec');
    Lead l = criar(novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id));
    rodarSubflow(l.Id);
    Id confirmacao = tarefas(l.Id, TIPO_CONFIRMACAO)[0].Id;
    Decimal contadorAntes = ler(l.Id).SCO_Reagendamentos__c;

    Test.startTest();
    Boolean bdrBarrado = false;
    System.runAs(bdr) {
      Assert.isTrue(Schema.SObjectType.Lead.fields.SCO_Reagendamentos__c.isAccessible(), 'T17: BDR lê o contador.');
      Assert.isFalse(Schema.SObjectType.Lead.fields.SCO_Reagendamentos__c.isUpdateable(), 'T17: BDR não edita o contador.');
      Lead lido = [SELECT Id, SCO_Reagendamentos__c FROM Lead WHERE Id = :l.Id WITH USER_MODE];
      Assert.areEqual(contadorAntes, lido.SCO_Reagendamentos__c, 'T17: BDR lê o contador em user mode.');
      try {
        Database.update(new Lead(Id = l.Id, SCO_Reagendamentos__c = 2), AccessLevel.USER_MODE);
      } catch (Exception e) {
        bdrBarrado = true;
      }
    }
    Integer diretoraVe;
    User diretora = usuario('diretora');
    System.runAs(diretora) {
      diretoraVe = [SELECT COUNT() FROM Task WHERE Id = :confirmacao WITH USER_MODE];
    }
    Database.SaveResult r;
    System.runAs(exec) {
      Assert.isTrue(Schema.SObjectType.Task.fields.SCO_Resultado_Reuniao__c.isUpdateable(), 'T17: Executivo edita o resultado.');
      r = Database.update(
        new Task(Id = confirmacao, Status = 'Completed', SCO_Resultado_Reuniao__c = 'Realizada'),
        false,
        AccessLevel.USER_MODE
      );
    }
    Test.stopTest();

    Assert.isTrue(bdrBarrado, 'T17: BDR em USER_MODE não altera o contador.');
    Assert.areEqual(contadorAntes, ler(l.Id).SCO_Reagendamentos__c, 'T17: contador intacto.');
    Assert.areEqual(1, diretoraVe, 'T17: Diretora vê a confirmação do Executivo.');
    Assert.isTrue(r.isSuccess(), 'T17: Executivo conclui a própria confirmação. ' + erros(r));
  }

  // T18. 200 confirmações concluídas como "Não compareceu" num único update ->
  //      200 Leads em "Em contato" e 200 tarefas de reagendamento.
  @IsTest
  static void t18Volume200() {
    User exec = usuario('exec');
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      Lead l = novoLeadReuniao(sp(2026, 11, 10, 10, 0), exec.Id);
      l.LastName = 'T12159 Lead ' + i;
      ls.add(l);
    }
    criar(ls);
    List<Task> ts = new List<Task>();
    for (Lead l : ls) {
      ts.add(novaConfirmacao(l.Id, exec.Id));
    }
    insert as system ts;
    for (Task t : ts) {
      t.Status = 'Completed';
      t.SCO_Resultado_Reuniao__c = 'Não compareceu';
    }

    Test.startTest();
    update as system ts;
    Test.stopTest();

    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Lead WHERE Id IN :ls AND Status = 'Em contato' AND SCO_Reagendamentos__c = 1 WITH SYSTEM_MODE],
      'T18: 200 Leads em "Em contato" com 1 reagendamento.'
    );
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Task WHERE WhoId IN :ls AND SCO_Tipo_Tarefa__c = :TIPO_REAGENDAMENTO WITH SYSTEM_MODE],
      'T18: 200 tarefas "Reagendar reunião".'
    );
  }

  // T19. Regressão: Task sem tipo SCO cancelada sem motivo continua barrada pela
  //      SOL_Cancelada_Exige_Classificacao.
  @IsTest
  static void t19CanceladaSemTipoContinuaBarrada() {
    Test.startTest();
    Database.SaveResult r = Database.insert(
      new Task(Subject = 'T12159 manual', Status = 'Cancelada'),
      false,
      AccessLevel.SYSTEM_MODE
    );
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T19: "Cancelada" sem tipo SCO segue barrada.');
    Assert.isTrue(erros(r).contains('exclusivo das tarefas de automação Arnone Soluções'), 'T19: mensagem SOL. Veio: ' + erros(r));
  }
}
