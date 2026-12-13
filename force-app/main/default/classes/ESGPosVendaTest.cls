/**
 * CLICKUP-12769 (US-49), CLICKUP-12770 (US-50) e CLICKUP-12771 (US-51) — ESG Academy: pós-venda.
 *
 * Cobre:
 *  - VR ESG_Entrega_Exige_Ganho_Turma_Realizada (entrega só em venda ganha, turma Realizada, data entre o início e hoje);
 *  - VRs ESG_NF_So_Empresa_Ganha e ESG_NF_Emitida_Exige_Data_E_Numero (NF manual, só PJ ganha);
 *  - fórmula ESG_Valor_Em_Aberto__c (D27) e as VRs de pagamento da O3 em regressão;
 *  - personas, volume de 200 e não regressão das VRs de Ganho da T3.
 *
 * Massa por ESGTurmaTesteDados (sem SeeAllData). A massa de apoio roda "as system"; as ações de negócio das
 * personas rodam em System.runAs com AccessLevel.USER_MODE; as conferências usam WITH SYSTEM_MODE.
 */
@IsTest
private class ESGPosVendaTest {
  private static final String PREFIXO = 'T12769';
  private static final String NEGOCIACAO = ESGTurmaTesteDados.NEGOCIACAO;
  private static final String PAGA = ESGTurmaTesteDados.PAGA;
  private static final String MATRICULA = ESGTurmaTesteDados.MATRICULA;
  private static final String GANHO = ESGTurmaTesteDados.GANHO;

  private static final String MSG_ENTREGA = 'A entrega só é registrada em venda ganha, com a turma realizada e data entre o início da turma e hoje.';
  private static final String MSG_NF_EMPRESA = 'Nota fiscal é registrada só em venda ganha para empresa.';
  private static final String MSG_NF_DADOS = 'Nota emitida exige data (não futura) e número; data e número só com a nota Emitida.';
  private static final String MSG_PAGO = 'Para registrar o pagamento como Pago ou Estornado, informe a data do pagamento e a forma de pagamento.';
  private static final List<String> MSGS_GANHO_T3 = new List<String>{
    'A venda só pode ser ganha com a turma confirmada.',
    'Registre a matrícula antes do Ganho: passe pela etapa Paga (pessoa física) ou Matrícula Realizada (empresa).',
    'Venda para pessoa física só é ganha com o pagamento confirmado (Pago).',
    'Venda para empresa só é ganha com o compromisso de compra formalizado. Boleto e nota fiscal não são exigidos.'
  };

  private static Map<String, User> cacheUsuarios;
  private static Id cacheCurso;
  private static Id cacheContaPf;
  private static Id cacheContaPj;
  private static Id cacheParticipante;

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Map<String, User> us = new Map<String, User>{
        'vend' => novoUsuario('vend', 'Comercial_ESG'),
        'dir' => novoUsuario('dir', 'Diretoria_ESG'),
        'sol' => novoUsuario('sol', 'Comercial_SOL')
      };
      insert as system us.values();
      Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
        'vend' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'dir' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        'sol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' }
      };
      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_ESG_Comercial', 'PS_SOL_Comercial', 'PS_Cargo_Vendedor', 'PS_Cargo_Gestor')
      ]) {
        ps.put(p.Name, p.Id);
      }
      Assert.areEqual(4, ps.size(), 'Os PS de BU e de cargo precisam existir.');
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (String apelido : psPorUsuario.keySet()) {
        for (String nome : psPorUsuario.get(apelido)) {
          psas.add(new PermissionSetAssignment(AssigneeId = us.get(apelido).Id, PermissionSetId = ps.get(nome)));
        }
      }
      insert as system psas;
    }
    ESGTurmaTesteDados.curso(PREFIXO + '-A');
    Account pf = new Account(Name = PREFIXO + ' Conta PF');
    insert as system pf;
    ESGTurmaTesteDados.contaPj(PREFIXO + ' Conta PJ');
    ESGTurmaTesteDados.participante(pf.Id, PREFIXO + ' Participante');
    // Metade da massa do volume (T5-08): o arquivo do compromisso de 200 PJ não cabe num só contexto de limites
    // (cerca de 45 ms de CPU por arquivo). 100 PJ com linha e arquivo nascem aqui, numa turma Confirmada própria.
    User diretoria = [SELECT Id FROM User WHERE FirstName = :PREFIXO AND LastName = 'ESG dir' WITH SYSTEM_MODE LIMIT 1];
    Id cursoId = [SELECT Id FROM Product2 WHERE ProductCode = 'T12769-A' WITH SYSTEM_MODE LIMIT 1].Id;
    Id turmaVolume = ESGTurmaTesteDados.turmaConfirmada(diretoria, cursoId);
    Id contaPjId = [SELECT Id FROM Account WHERE Name = 'T12769 Conta PJ' WITH SYSTEM_MODE LIMIT 1].Id;
    ESGTurmaTesteDados.oppsPjComArquivo(100, contaPjId, turmaVolume, diretoria.Id, PREFIXO + ' Vol A');
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12769' + apelido + unico).left(40),
      Alias = ('t69' + apelido).left(8),
      Email = 't12769.' + apelido + '@arnone.invalid',
      Username = 't12769.' + apelido + unico + '@arnone.esgt5.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuario(String apelido) {
    if (cacheUsuarios == null) {
      cacheUsuarios = new Map<String, User>();
      for (User u : [SELECT Id, LastName FROM User WHERE FirstName = :PREFIXO WITH SYSTEM_MODE]) {
        cacheUsuarios.put(u.LastName.removeStart('ESG '), u);
      }
    }
    return cacheUsuarios.get(apelido);
  }

  private static User dir() {
    return usuario('dir');
  }

  private static User vend() {
    return usuario('vend');
  }

  private static Id curso() {
    if (cacheCurso == null) {
      cacheCurso = [SELECT Id FROM Product2 WHERE ProductCode = 'T12769-A' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheCurso;
  }

  private static Id contaPf() {
    if (cacheContaPf == null) {
      cacheContaPf = [SELECT Id FROM Account WHERE Name = 'T12769 Conta PF' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheContaPf;
  }

  private static Id contaPj() {
    if (cacheContaPj == null) {
      cacheContaPj = [SELECT Id FROM Account WHERE Name = 'T12769 Conta PJ' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheContaPj;
  }

  private static Id participante() {
    if (cacheParticipante == null) {
      cacheParticipante = [SELECT Id FROM Contact WHERE LastName = 'T12769 Participante' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheParticipante;
  }

  private static List<Opportunity> pfPagas(Integer n, Id turmaId, String sufixo) {
    return ESGTurmaTesteDados.oppsPfPagas(n, contaPf(), participante(), turmaId, vend().Id, PREFIXO + ' ' + sufixo, null);
  }

  private static List<Opportunity> pjFormalizadas(Integer n, Id turmaId, String sufixo) {
    return ESGTurmaTesteDados.oppsPjFormalizadas(n, contaPj(), turmaId, vend().Id, PREFIXO + ' ' + sufixo);
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        CloseDate,
        Amount,
        IsWon,
        ESG_Data_Entrega_Curso__c,
        ESG_Situacao_NF__c,
        ESG_Data_Emissao_NF__c,
        ESG_Numero_NF__c,
        ESG_Situacao_Pagamento__c,
        ESG_Valor_Em_Aberto__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static Database.SaveResult salvar(Opportunity o) {
    return Database.update(o, false, AccessLevel.SYSTEM_MODE);
  }

  private static String salvarComo(User u, Opportunity o) {
    String resultado;
    System.runAs(u) {
      try {
        Database.SaveResult r = Database.update(o, false, AccessLevel.USER_MODE);
        resultado = r.isSuccess() ? 'OK' : 'RECUSADO: ' + erros(r.getErrors());
      } catch (Exception e) {
        resultado = 'RECUSADO: ' + e.getTypeName() + ' ' + e.getMessage();
      }
    }
    return resultado;
  }

  private static Opportunity nfEmitida(Id oppId) {
    return new Opportunity(Id = oppId, ESG_Situacao_NF__c = 'Emitida', ESG_Data_Emissao_NF__c = Date.today(), ESG_Numero_NF__c = 'NF-0001');
  }

  private static String erros(List<Database.Error> es) {
    return ESGTurmaTesteDados.erros(es);
  }

  private static void assertRecusa(Database.SaveResult sr, String mensagem, String cenario) {
    Assert.isFalse(sr.isSuccess(), cenario + ': a operação deveria ser recusada.');
    Assert.isTrue(erros(sr.getErrors()).contains(mensagem), cenario + ': mensagem esperada "' + mensagem + '", obtida: ' + erros(sr.getErrors()));
  }

  private static void assertPassa(Database.SaveResult sr, String cenario) {
    Assert.isTrue(sr.isSuccess(), cenario + ': deveria passar. Erros: ' + erros(sr.getErrors()));
  }

  // ============================================================ T5-01 (US-49 CA01)

  /** T5-01. PF ganha com turma Realizada: entrega hoje passa; etapa, data de fechamento e valor inalterados. */
  @IsTest
  static void t01EntregaRegistrada() {
    Id turma = ESGTurmaTesteDados.turmaConfirmadaComecaHoje(dir(), curso());
    Opportunity o = pfPagas(1, turma, 'T01')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ o }, GANHO);
    ESGTurmaTesteDados.realizar(dir(), turma);
    Date fechamento = Date.today().addDays(-1);
    update as system new Opportunity(Id = o.Id, CloseDate = fechamento);
    Opportunity antes = ler(o.Id);

    Test.startTest();
    String r = salvarComo(vend(), new Opportunity(Id = o.Id, ESG_Data_Entrega_Curso__c = Date.today()));
    Test.stopTest();

    Assert.areEqual('OK', r, 'T5-01: a vendedora registra a entrega.');
    Opportunity d = ler(o.Id);
    Assert.areEqual(Date.today(), d.ESG_Data_Entrega_Curso__c, 'T5-01: entrega hoje.');
    Assert.areEqual(GANHO, d.StageName, 'T5-01: etapa inalterada.');
    Assert.areEqual(fechamento, d.CloseDate, 'T5-01: data de fechamento inalterada.');
    Assert.areEqual(antes.Amount, d.Amount, 'T5-01: valor inalterado.');
  }

  // ============================================================ T5-02 (US-49 CA02)

  /** T5-02. Turma só Confirmada, Opp em Paga, data futura e data anterior ao início: recusados. */
  @IsTest
  static void t02EntregaRecusada() {
    Id confirmada = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Id realizada = ESGTurmaTesteDados.turmaConfirmadaComecaHoje(dir(), curso());
    Opportunity emConfirmada = pfPagas(1, confirmada, 'T02 confirmada')[0];
    List<Opportunity> emRealizada = pfPagas(3, realizada, 'T02 realizada');
    ESGTurmaTesteDados.mover(new List<Opportunity>{ emConfirmada, emRealizada[0], emRealizada[1] }, GANHO);
    ESGTurmaTesteDados.realizar(dir(), realizada);

    Test.startTest();
    Database.SaveResult rConfirmada = salvar(new Opportunity(Id = emConfirmada.Id, ESG_Data_Entrega_Curso__c = Date.today()));
    Database.SaveResult rPaga = salvar(new Opportunity(Id = emRealizada[2].Id, ESG_Data_Entrega_Curso__c = Date.today()));
    Database.SaveResult rFutura = salvar(new Opportunity(Id = emRealizada[0].Id, ESG_Data_Entrega_Curso__c = Date.today().addDays(1)));
    Database.SaveResult rAntes = salvar(new Opportunity(Id = emRealizada[1].Id, ESG_Data_Entrega_Curso__c = Date.today().addDays(-1)));
    Test.stopTest();

    Assert.areEqual(PAGA, ler(emRealizada[2].Id).StageName, 'T5-02: massa em Paga.');
    assertRecusa(rConfirmada, MSG_ENTREGA, 'T5-02 turma Confirmada');
    assertRecusa(rPaga, MSG_ENTREGA, 'T5-02 Opp em Paga');
    assertRecusa(rFutura, MSG_ENTREGA, 'T5-02 data futura');
    assertRecusa(rAntes, MSG_ENTREGA, 'T5-02 data anterior ao início');
  }

  // ============================================================ T5-03 (US-50 CA01)

  /** T5-03. PJ ganha: NF Emitida com data de hoje e número passa. */
  @IsTest
  static void t03NfEmitida() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity o = pjFormalizadas(1, turma, 'T03')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ o }, GANHO);

    Test.startTest();
    String r = salvarComo(vend(), nfEmitida(o.Id));
    Test.stopTest();

    Assert.areEqual('OK', r, 'T5-03: a vendedora registra a NF.');
    Opportunity d = ler(o.Id);
    Assert.areEqual('Emitida', d.ESG_Situacao_NF__c, 'T5-03: NF Emitida.');
    Assert.areEqual('NF-0001', d.ESG_Numero_NF__c, 'T5-03: número gravado.');
    Assert.areEqual(GANHO, d.StageName, 'T5-03: continua em Ganho.');
  }

  // ============================================================ T5-04 (US-50 CA02)

  /** T5-04. Emitida sem número ou com data futura; Pendente com número; NF em PF; NF em PJ em Matrícula: recusados. */
  @IsTest
  static void t04NfRecusada() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    List<Opportunity> pjs = pjFormalizadas(4, turma, 'T04');
    ESGTurmaTesteDados.mover(new List<Opportunity>{ pjs[0], pjs[1], pjs[2] }, GANHO);
    Opportunity pf = pfPagas(1, turma, 'T04 PF')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ pf }, GANHO);

    Test.startTest();
    Database.SaveResult rSemNumero = salvar(new Opportunity(Id = pjs[0].Id, ESG_Situacao_NF__c = 'Emitida', ESG_Data_Emissao_NF__c = Date.today()));
    Database.SaveResult rFutura = salvar(
      new Opportunity(Id = pjs[1].Id, ESG_Situacao_NF__c = 'Emitida', ESG_Data_Emissao_NF__c = Date.today().addDays(1), ESG_Numero_NF__c = 'NF-2')
    );
    Database.SaveResult rPendente = salvar(new Opportunity(Id = pjs[2].Id, ESG_Situacao_NF__c = 'Pendente', ESG_Numero_NF__c = 'NF-3'));
    Database.SaveResult rPf = salvar(nfEmitida(pf.Id));
    Database.SaveResult rMatricula = salvar(nfEmitida(pjs[3].Id));
    Test.stopTest();

    Assert.areEqual(MATRICULA, ler(pjs[3].Id).StageName, 'T5-04: massa em Matrícula Realizada.');
    assertRecusa(rSemNumero, MSG_NF_DADOS, 'T5-04 Emitida sem número');
    assertRecusa(rFutura, MSG_NF_DADOS, 'T5-04 Emitida com data futura');
    assertRecusa(rPendente, MSG_NF_DADOS, 'T5-04 Pendente com número');
    assertRecusa(rPf, MSG_NF_EMPRESA, 'T5-04 NF em PF');
    assertRecusa(rMatricula, MSG_NF_EMPRESA, 'T5-04 NF em PJ em Matrícula Realizada');
  }

  // ============================================================ T5-05 (US-51 CA01)

  /** T5-05. PJ ganha com boleto emitido continua em Ganho; valor em aberto = Amount. */
  @IsTest
  static void t05BoletoEmitido() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity o = pjFormalizadas(1, turma, 'T05')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ o }, GANHO);

    Test.startTest();
    String r = salvarComo(vend(), new Opportunity(Id = o.Id, ESG_Situacao_Pagamento__c = 'Boleto_Emitido'));
    Test.stopTest();

    Assert.areEqual('OK', r, 'T5-05: a vendedora registra o boleto emitido.');
    Opportunity d = ler(o.Id);
    Assert.areEqual(GANHO, d.StageName, 'T5-05: continua em Ganho com o pagamento em aberto.');
    Assert.isTrue(d.Amount > 0, 'T5-05: a massa tem valor.');
    Assert.areEqual(d.Amount, d.ESG_Valor_Em_Aberto__c, 'T5-05: valor em aberto = Amount.');
  }

  // ============================================================ T5-06 (US-51 CA02)

  /** T5-06. Pago sem data recusado (O3); Pago com data e boleto zera o valor em aberto; Opp não ganha tem 0. */
  @IsTest
  static void t06Recebimento() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    List<Opportunity> pjs = pjFormalizadas(3, turma, 'T06');
    ESGTurmaTesteDados.mover(new List<Opportunity>{ pjs[0], pjs[1] }, GANHO);

    Test.startTest();
    Database.SaveResult rSemData = salvar(new Opportunity(Id = pjs[0].Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Forma_Pagamento__c = 'Boleto'));
    Database.SaveResult rPago = salvar(
      new Opportunity(Id = pjs[1].Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Data_Pagamento__c = Date.today(), ESG_Forma_Pagamento__c = 'Boleto')
    );
    Test.stopTest();

    assertRecusa(rSemData, MSG_PAGO, 'T5-06 Pago sem data (O3)');
    assertPassa(rPago, 'T5-06 Pago com data e boleto');
    Opportunity pago = ler(pjs[1].Id);
    Assert.areEqual(0, pago.ESG_Valor_Em_Aberto__c, 'T5-06: pago, valor em aberto 0.');
    Assert.areEqual(GANHO, pago.StageName, 'T5-06: continua em Ganho.');
    Opportunity naoGanha = ler(pjs[2].Id);
    Assert.isFalse(naoGanha.IsWon, 'T5-06: massa não ganha.');
    Assert.areEqual(0, naoGanha.ESG_Valor_Em_Aberto__c, 'T5-06: Opp não ganha tem valor em aberto 0.');
  }

  // ============================================================ T5-07 personas (CA03)

  /** T5-07. Vendedor SOL não altera; a vendedora não edita o valor em aberto; a Diretoria registra a NF da Opp da vendedora. */
  @IsTest
  static void t07Personas() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity o = pjFormalizadas(1, turma, 'T07')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ o }, GANHO);

    String rSol;
    Boolean valorEditavel;
    String rDir;
    Test.startTest();
    rSol = salvarComo(usuario('sol'), nfEmitida(o.Id));
    System.runAs(vend()) {
      valorEditavel = Schema.SObjectType.Opportunity.fields.ESG_Valor_Em_Aberto__c.isUpdateable();
    }
    rDir = salvarComo(dir(), nfEmitida(o.Id));
    Test.stopTest();

    Assert.isTrue(rSol.startsWith('RECUSADO'), 'T5-07: o vendedor SOL não altera a Opp ESG. Resultado: ' + rSol);
    Assert.isFalse(valorEditavel, 'T5-07: o valor em aberto não é editável pela vendedora.');
    Assert.areEqual('OK', rDir, 'T5-07: a Diretoria registra a NF da Opp da vendedora.');
    Assert.areEqual('Emitida', ler(o.Id).ESG_Situacao_NF__c, 'T5-07: NF Emitida pela Diretoria.');
  }

  // ============================================================ T5-08 volume

  /** T5-08. 200 PJ ganhas recebem NF Emitida num DML: todas passam. */
  @IsTest
  static void t08Volume200() {
    // Três contextos de limites: setup (100 PJ com arquivo), método (outras 100) e o contexto novo, que formaliza,
    // ganha e faz o DML único da NF das 200.
    Id turmaVolume = [SELECT ESG_Turma__c FROM Opportunity WHERE Name LIKE 'T12769 Vol A%' WITH SYSTEM_MODE LIMIT 1].ESG_Turma__c;
    List<Opportunity> os = [SELECT Id FROM Opportunity WHERE Name LIKE 'T12769 Vol A%' WITH SYSTEM_MODE];
    os.addAll(ESGTurmaTesteDados.oppsPjComArquivo(100, contaPj(), turmaVolume, dir().Id, PREFIXO + ' Vol B'));
    Assert.areEqual(200, os.size(), 'T5-08: massa de 200 PJ.');
    List<Opportunity> nfs = new List<Opportunity>();
    for (Opportunity o : os) {
      nfs.add(nfEmitida(o.Id));
    }

    Test.startTest();
    ESGTurmaTesteDados.formalizar(os);
    ESGTurmaTesteDados.mover(os, GANHO);
    Integer q0 = Limits.getQueries();
    List<Database.SaveResult> rs = Database.update(nfs, false, AccessLevel.SYSTEM_MODE);
    System.debug(LoggingLevel.ERROR, 'T5-08 consultas no DML da NF=' + (Limits.getQueries() - q0) + ' cpu=' + Limits.getCpuTime());
    Test.stopTest();

    Integer aceitas = 0;
    String primeiroErro = '';
    for (Database.SaveResult r : rs) {
      if (r.isSuccess()) {
        aceitas++;
      } else if (primeiroErro == '') {
        primeiroErro = erros(r.getErrors());
      }
    }
    Assert.areEqual(200, aceitas, 'T5-08: as 200 recebem a NF. Primeiro erro: ' + primeiroErro);
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND ESG_Situacao_NF__c = 'Emitida' AND StageName = :GANHO WITH SYSTEM_MODE],
      'T5-08: 200 com NF Emitida, em Ganho.'
    );
  }

  // ============================================================ T5-09 não regressão da T3

  /** T5-09. Entrega e NF numa Opp ganha, depois de a turma passar a Realizada, não reacionam as VRs de Ganho da T3. */
  @IsTest
  static void t09SemReacionarGanho() {
    Id turma = ESGTurmaTesteDados.turmaConfirmadaComecaHoje(dir(), curso());
    Opportunity o = pjFormalizadas(1, turma, 'T09')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ o }, GANHO);
    ESGTurmaTesteDados.realizar(dir(), turma);
    Opportunity registro = nfEmitida(o.Id);
    registro.ESG_Data_Entrega_Curso__c = Date.today();

    Test.startTest();
    Database.SaveResult r = salvar(registro);
    Test.stopTest();

    for (String m : MSGS_GANHO_T3) {
      Assert.isFalse(erros(r.getErrors()).contains(m), 'T5-09: VR de Ganho da T3 não deveria disparar. Erros: ' + erros(r.getErrors()));
    }
    assertPassa(r, 'T5-09 entrega e NF em Opp ganha');
    Opportunity d = ler(o.Id);
    Assert.areEqual(GANHO, d.StageName, 'T5-09: continua em Ganho.');
    Assert.areEqual(Date.today(), d.ESG_Data_Entrega_Curso__c, 'T5-09: entrega gravada.');
    Assert.areEqual('Emitida', d.ESG_Situacao_NF__c, 'T5-09: NF gravada.');
  }
}
