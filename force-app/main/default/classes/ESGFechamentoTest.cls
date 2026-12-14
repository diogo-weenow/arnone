/**
 * CLICKUP-12761 (US-41), CLICKUP-12762 (US-42), CLICKUP-12763 (US-43) e CLICKUP-12764 (US-44) — ESG Academy:
 * fechamento da venda como Ganho depois da confirmação da turma e data comercial.
 *
 * Cobre:
 *  - VRs ESG_Ganho_Exige_Turma_Confirmada, ESG_Ganho_Exige_Matricula, ESG_Ganho_PF_Exige_Pagamento e
 *    ESG_Ganho_PJ_Exige_Formalizacao (só na entrada em Ganho);
 *  - decisão (d) do Flow ESG_Oportunidade_Antes_Salvar: CloseDate = hoje na entrada em Ganho ou Perdido;
 *  - fórmula ESG_Dias_Matricula_Ate_Ganho__c;
 *  - desconto fora da alçada continua barrado pela VR da O2; isolamento SOL/ADV; personas; volume de 200.
 *
 * Massa por ESGTurmaTesteDados (sem SeeAllData). A massa de apoio roda "as system"; as ações de negócio das
 * personas rodam em System.runAs com AccessLevel.USER_MODE; as conferências usam WITH SYSTEM_MODE.
 */
@IsTest
private class ESGFechamentoTest {
  private static final String PREFIXO = 'T12761';
  private static final String NEGOCIACAO = ESGTurmaTesteDados.NEGOCIACAO;
  private static final String PAGA = ESGTurmaTesteDados.PAGA;
  private static final String MATRICULA = ESGTurmaTesteDados.MATRICULA;
  private static final String GANHO = ESGTurmaTesteDados.GANHO;
  private static final String PERDIDO = ESGTurmaTesteDados.PERDIDO;

  private static final String MSG_TURMA = 'A venda só pode ser ganha com a turma confirmada.';
  private static final String MSG_MATRICULA = 'Registre a matrícula antes do Ganho: passe pela etapa Paga (pessoa física) ou Matrícula Realizada (empresa).';
  private static final String MSG_PF = 'Venda para pessoa física só é ganha com o pagamento confirmado (Pago).';
  private static final String MSG_PJ = 'Venda para empresa só é ganha com o compromisso de compra formalizado. Boleto e nota fiscal não são exigidos.';
  private static final String MSG_AVANCO = 'O desconto está fora da alçada e não foi aprovado pela Diretoria Comercial.';
  private static final List<String> MSGS_GANHO = new List<String>{ MSG_TURMA, MSG_MATRICULA, MSG_PF, MSG_PJ };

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
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12761' + apelido + unico).left(40),
      Alias = ('t61' + apelido).left(8),
      Email = 't12761.' + apelido + '@arnone.invalid',
      Username = 't12761.' + apelido + unico + '@arnone.esgt3.test.invalid',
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

  private static Id curso() {
    if (cacheCurso == null) {
      cacheCurso = [SELECT Id FROM Product2 WHERE ProductCode = 'T12761-A' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheCurso;
  }

  private static Id contaPf() {
    if (cacheContaPf == null) {
      cacheContaPf = [SELECT Id FROM Account WHERE Name = 'T12761 Conta PF' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheContaPf;
  }

  private static Id contaPj() {
    if (cacheContaPj == null) {
      cacheContaPj = [SELECT Id FROM Account WHERE Name = 'T12761 Conta PJ' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheContaPj;
  }

  private static Id participante() {
    if (cacheParticipante == null) {
      cacheParticipante = [SELECT Id FROM Contact WHERE LastName = 'T12761 Participante' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheParticipante;
  }

  private static User dir() {
    return usuario('dir');
  }

  private static User vend() {
    return usuario('vend');
  }

  /** Uma venda PF paga em Paga, da vendedora, na turma. */
  private static Opportunity pfPaga(Id turmaId, String sufixo, Decimal desconto) {
    return ESGTurmaTesteDados.oppsPfPagas(1, contaPf(), participante(), turmaId, vend().Id, PREFIXO + ' ' + sufixo, desconto)[0];
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        CloseDate,
        IsWon,
        Description,
        ESG_Data_Matricula__c,
        ESG_Dias_Matricula_Ate_Ganho__c,
        ESG_Situacao_Pagamento__c,
        ESG_Alcada_Desconto__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static Database.SaveResult salvar(Opportunity o) {
    return o.Id == null ? Database.insert(o, false, AccessLevel.SYSTEM_MODE) : Database.update(o, false, AccessLevel.SYSTEM_MODE);
  }

  private static Database.SaveResult ganhoComo(User u, Id oppId) {
    Database.SaveResult sr;
    System.runAs(u) {
      sr = Database.update(new Opportunity(Id = oppId, StageName = GANHO), false, AccessLevel.USER_MODE);
    }
    return sr;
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

  private static void assertSemRegraDeGanho(Database.SaveResult sr, String cenario) {
    for (String m : MSGS_GANHO) {
      Assert.isFalse(erros(sr.getErrors()).contains(m), cenario + ': regra de Ganho ESG não deveria disparar. Erros: ' + erros(sr.getErrors()));
    }
  }

  // ============================================================ T3-01 (US-41 CA01)

  /** T3-01. PF paga, turma Confirmada: a vendedora fecha como Ganho; CloseDate = hoje; matrícula intacta; dias calculados. */
  @IsTest
  static void t01GanhoComTurmaConfirmada() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity o = pfPaga(turma, 'T01', null);
    Date matricula = Date.today().addDays(-3);
    update as system new Opportunity(Id = o.Id, ESG_Data_Matricula__c = matricula);

    Test.startTest();
    Database.SaveResult r = ganhoComo(vend(), o.Id);
    Test.stopTest();

    assertPassa(r, 'T3-01 Ganho');
    Opportunity d = ler(o.Id);
    Assert.areEqual(GANHO, d.StageName, 'T3-01: em Ganho.');
    Assert.isTrue(d.IsWon, 'T3-01: ganha.');
    Assert.areEqual(Date.today(), d.CloseDate, 'T3-01: data de fechamento = hoje.');
    Assert.areEqual(matricula, d.ESG_Data_Matricula__c, 'T3-01: data da matrícula inalterada.');
    Assert.areEqual(3, d.ESG_Dias_Matricula_Ate_Ganho__c, 'T3-01: dias da matrícula até o ganho = hoje - matrícula.');
  }

  // ============================================================ T3-02 (US-41 CA02)

  /** T3-02. Turma Aberta, Não confirmada ou ausente: Ganho recusado com a mensagem da turma. */
  @IsTest
  static void t02GanhoSemTurmaConfirmada() {
    Id aberta = ESGTurmaTesteDados.turma(dir(), curso(), ESGTurmaTesteDados.DIAS_ATE_INICIO);
    Id naoConfirmada = ESGTurmaTesteDados.turma(dir(), curso(), ESGTurmaTesteDados.DIAS_ATE_INICIO);
    Opportunity emAberta = pfPaga(aberta, 'T02 aberta', null);
    Opportunity emNaoConfirmada = pfPaga(naoConfirmada, 'T02 nao confirmada', null);
    ESGTurmaTesteDados.decidir(dir(), naoConfirmada, 'Não confirmada');
    Opportunity semTurma = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
      Name = PREFIXO + ' T02 sem turma',
      AccountId = contaPf(),
      OwnerId = vend().Id,
      CloseDate = Date.today().addDays(30),
      StageName = NEGOCIACAO,
      ESG_Tipo_Cliente__c = 'PF',
      ESG_Participante__c = participante(),
      ESG_Situacao_Pagamento__c = 'Pago',
      ESG_Data_Pagamento__c = Date.today(),
      ESG_Forma_Pagamento__c = 'Pix'
    );
    insert as system semTurma;

    Test.startTest();
    Database.SaveResult rAberta = ganhoComo(vend(), emAberta.Id);
    Database.SaveResult rNaoConfirmada = ganhoComo(vend(), emNaoConfirmada.Id);
    Database.SaveResult rSemTurma = ganhoComo(vend(), semTurma.Id);
    Test.stopTest();

    assertRecusa(rAberta, MSG_TURMA, 'T3-02 turma Aberta');
    assertRecusa(rNaoConfirmada, MSG_TURMA, 'T3-02 turma Não confirmada');
    assertRecusa(rSemTurma, MSG_TURMA, 'T3-02 sem turma');
    Assert.areEqual(PAGA, ler(emAberta.Id).StageName, 'T3-02: continua em Paga.');
  }

  // ============================================================ T3-03 (US-42)

  /** T3-03. CA01: Negociação -> Paga (Pago) -> Ganho passa. CA02: em Paga com a situação de volta a Aguardando: Ganho recusado. */
  @IsTest
  static void t03PessoaFisica() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity jornada = ESGTurmaTesteDados.oppsPfNegociacao(1, contaPf(), participante(), turma, vend().Id, PREFIXO + ' T03 jornada', null)[0];
    Opportunity voltou = pfPaga(turma, 'T03 voltou', null);
    update as system new Opportunity(Id = voltou.Id, ESG_Situacao_Pagamento__c = 'Aguardando_Pagamento', ESG_Data_Pagamento__c = null);

    Database.SaveResult rPaga;
    Database.SaveResult rGanho;
    Test.startTest();
    System.runAs(vend()) {
      rPaga = Database.update(new Opportunity(Id = jornada.Id, StageName = PAGA), false, AccessLevel.USER_MODE);
      rGanho = Database.update(new Opportunity(Id = jornada.Id, StageName = GANHO), false, AccessLevel.USER_MODE);
    }
    Database.SaveResult rVoltou = ganhoComo(vend(), voltou.Id);
    Test.stopTest();

    assertPassa(rPaga, 'T3-03 CA01 Negociação -> Paga');
    assertPassa(rGanho, 'T3-03 CA01 Paga -> Ganho');
    Assert.areEqual(Date.today(), ler(jornada.Id).ESG_Data_Matricula__c, 'T3-03: matrícula carimbada na Paga.');
    assertRecusa(rVoltou, MSG_PF, 'T3-03 CA02 pagamento Aguardando');
  }

  // ============================================================ T3-04 (US-43)

  /** T3-04. CA01: PJ formalizada sem pagamento nem NF ganha. CA02: PJ em Negociação sem compromisso direto para Ganho: recusada. */
  @IsTest
  static void t04Empresa() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity formalizada = ESGTurmaTesteDados.oppsPjFormalizadas(1, contaPj(), turma, vend().Id, PREFIXO + ' T04')[0];
    Opportunity semCompromisso = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
      Name = PREFIXO + ' T04 sem compromisso',
      AccountId = contaPj(),
      OwnerId = vend().Id,
      CloseDate = Date.today().addDays(30),
      StageName = NEGOCIACAO,
      ESG_Tipo_Cliente__c = 'PJ',
      ESG_Curso__c = curso(),
      ESG_Turma__c = turma
    );
    insert as system semCompromisso;

    Test.startTest();
    Database.SaveResult rFormalizada = ganhoComo(vend(), formalizada.Id);
    Database.SaveResult rSem = ganhoComo(vend(), semCompromisso.Id);
    Test.stopTest();

    assertPassa(rFormalizada, 'T3-04 CA01 PJ formalizada');
    Assert.areEqual('Aguardando_Pagamento', ler(formalizada.Id).ESG_Situacao_Pagamento__c, 'T3-04: ganha sem pagamento registrado.');
    assertRecusa(rSem, MSG_MATRICULA, 'T3-04 CA02 sem matrícula');
    assertRecusa(rSem, MSG_PJ, 'T3-04 CA02 sem compromisso');
  }

  // ============================================================ T3-05 (US-44)

  /** T3-05. Desconto fora da alçada barra o Ganho (VR da O2); aprovado passa; sem matrícula, recusado. */
  @IsTest
  static void t05DescontoEMatricula() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity exige = pfPaga(turma, 'T05 exige', 30);
    Opportunity aprovada = pfPaga(turma, 'T05 aprovada', 30);
    // Aprovação desfeita como sistema depois da Paga: a alçada volta a "Exige" sem mudar etapa nem desconto.
    update as system new Opportunity(Id = exige.Id, ESG_Status_Aprovacao_Desconto__c = 'Rejeitado');
    Opportunity semMatricula = ESGTurmaTesteDados.oppsPfNegociacao(1, contaPf(), participante(), turma, vend().Id, PREFIXO + ' T05 sem matricula', null)[0];

    Test.startTest();
    Database.SaveResult rExige = ganhoComo(vend(), exige.Id);
    Database.SaveResult rAprovada = ganhoComo(vend(), aprovada.Id);
    Database.SaveResult rSemMatricula = ganhoComo(vend(), semMatricula.Id);
    Test.stopTest();

    Assert.areEqual('Exige aprovação da Diretoria', ler(exige.Id).ESG_Alcada_Desconto__c, 'T3-05: a massa exige aprovação.');
    assertRecusa(rExige, MSG_AVANCO, 'T3-05 desconto fora da alçada');
    assertPassa(rAprovada, 'T3-05 desconto aprovado');
    assertRecusa(rSemMatricula, MSG_MATRICULA, 'T3-05 sem data da matrícula');
  }

  // ============================================================ T3-06 turma realizada

  /** T3-06. Turma Realizada (início hoje), PF paga: Ganho passa. */
  @IsTest
  static void t06TurmaRealizada() {
    Id turma = ESGTurmaTesteDados.turmaConfirmadaComecaHoje(dir(), curso());
    Opportunity o = pfPaga(turma, 'T06', null);
    ESGTurmaTesteDados.realizar(dir(), turma);

    Test.startTest();
    Database.SaveResult r = ganhoComo(vend(), o.Id);
    Test.stopTest();

    assertPassa(r, 'T3-06 turma Realizada');
  }

  // ============================================================ T3-07 efeito colateral

  /** T3-07. Perdido grava CloseDate = hoje; editar Opp já ganha não mexe na data nem dispara as VRs; SOL e ADV intactas. */
  @IsTest
  static void t07EfeitoColateral() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity perdida = ESGTurmaTesteDados.oppsPfNegociacao(1, contaPf(), participante(), turma, vend().Id, PREFIXO + ' T07 perdida', null)[0];
    Opportunity ganha = pfPaga(turma, 'T07 ganha', null);
    ESGTurmaTesteDados.mover(new List<Opportunity>{ ganha }, GANHO);
    Date antiga = Date.today().addDays(-2);
    update as system new Opportunity(Id = ganha.Id, CloseDate = antiga);
    Date futura = Date.today().addDays(30);
    Opportunity sol = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('SOL').getRecordTypeId(),
      Name = PREFIXO + ' T07 SOL',
      AccountId = contaPj(),
      CloseDate = futura,
      StageName = 'Diagnóstico'
    );
    Opportunity adv = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ADV').getRecordTypeId(),
      Name = PREFIXO + ' T07 ADV',
      AccountId = contaPj(),
      CloseDate = futura,
      StageName = 'Aguardando Assinatura',
      ADV_Area_Juridica__c = 'Trabalhista',
      ADV_Advogado_Responsavel__c = 'Ana Luiza'
    );
    insert as system new List<Opportunity>{ sol, adv };

    Test.startTest();
    Database.SaveResult rPerdido = salvar(new Opportunity(Id = perdida.Id, StageName = PERDIDO, ESG_Motivo_Perda__c = 'Desistência'));
    Database.SaveResult rEdicao = salvar(new Opportunity(Id = ganha.Id, Description = 'Pós-venda: certificado enviado.'));
    Database.SaveResult rSol = salvar(new Opportunity(Id = sol.Id, StageName = PERDIDO, SOL_Motivo_Perda__c = 'Sem retorno'));
    Database.SaveResult rAdv = salvar(new Opportunity(Id = adv.Id, StageName = PERDIDO, ADV_Motivo_Perda__c = 'Desistência'));
    Test.stopTest();

    assertPassa(rPerdido, 'T3-07 Perdido');
    Assert.areEqual(Date.today(), ler(perdida.Id).CloseDate, 'T3-07: Perdido grava a data de hoje.');
    assertPassa(rEdicao, 'T3-07 edição em Ganho');
    Assert.areEqual(antiga, ler(ganha.Id).CloseDate, 'T3-07: editar Opp ganha não muda a data.');
    for (Database.SaveResult r : new List<Database.SaveResult>{ rSol, rAdv }) {
      assertSemRegraDeGanho(r, 'T3-07 outra BU');
    }
    if (rSol.isSuccess()) {
      Assert.areEqual(futura, ler(sol.Id).CloseDate, 'T3-07: Opp SOL sem data alterada pelo flow ESG.');
    }
    if (rAdv.isSuccess()) {
      Assert.areEqual(futura, ler(adv.Id).CloseDate, 'T3-07: Opp ADV sem data alterada pelo flow ESG.');
    }
    System.debug(LoggingLevel.ERROR, 'T3-07 SOL ok=' + rSol.isSuccess() + ' ' + erros(rSol.getErrors()) + ' | ADV ok=' + rAdv.isSuccess() + ' ' + erros(rAdv.getErrors()));
  }

  // ============================================================ T3-08 personas (CA03)

  /** T3-08. Vendedor SOL não edita a Opp ESG; a vendedora não edita o indicador; a Diretoria fecha a Opp da vendedora. */
  @IsTest
  static void t08Personas() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity o = pfPaga(turma, 'T08', null);

    Database.SaveResult rSol;
    Boolean diasEditavel;
    Test.startTest();
    System.runAs(usuario('sol')) {
      rSol = Database.update(new Opportunity(Id = o.Id, StageName = GANHO), false, AccessLevel.USER_MODE);
    }
    System.runAs(vend()) {
      diasEditavel = Schema.SObjectType.Opportunity.fields.ESG_Dias_Matricula_Ate_Ganho__c.isUpdateable();
    }
    Database.SaveResult rDir = ganhoComo(dir(), o.Id);
    Test.stopTest();

    Assert.isFalse(rSol.isSuccess(), 'T3-08: o vendedor SOL não edita a Opp ESG.');
    Assert.isFalse(diasEditavel, 'T3-08: o indicador não é editável pela vendedora.');
    assertPassa(rDir, 'T3-08 Diretoria fecha a Opp da vendedora');
    Assert.areEqual(GANHO, ler(o.Id).StageName, 'T3-08: ganha pela Diretoria.');
  }

  // ============================================================ T3-09 idempotência

  /** T3-09. Opp já em Ganho regravada sem mudar a etapa: nada muda. */
  @IsTest
  static void t09Idempotencia() {
    Id turma = ESGTurmaTesteDados.turmaConfirmada(dir(), curso());
    Opportunity o = pfPaga(turma, 'T09', null);
    ESGTurmaTesteDados.mover(new List<Opportunity>{ o }, GANHO);
    Date antiga = Date.today().addDays(-1);
    update as system new Opportunity(Id = o.Id, CloseDate = antiga);
    Opportunity antes = ler(o.Id);

    Test.startTest();
    Database.SaveResult r = salvar(new Opportunity(Id = o.Id, StageName = GANHO));
    Test.stopTest();

    assertPassa(r, 'T3-09 regravar Ganho');
    Opportunity depois = ler(o.Id);
    Assert.areEqual(antes.CloseDate, depois.CloseDate, 'T3-09: data de fechamento inalterada.');
    Assert.areEqual(antes.ESG_Data_Matricula__c, depois.ESG_Data_Matricula__c, 'T3-09: matrícula inalterada.');
    Assert.areEqual(antes.ESG_Dias_Matricula_Ate_Ganho__c, depois.ESG_Dias_Matricula_Ate_Ganho__c, 'T3-09: indicador inalterado.');
  }

  // ============================================================ T3-10 volume

  /** T3-10. 200 PF pagas da mesma turma Confirmada (quórum real) para Ganho num DML: todas passam, CloseDate = hoje, vagas mantidas. */
  @IsTest
  static void t10Volume200() {
    Id turma = ESGTurmaTesteDados.turma(dir(), curso(), ESGTurmaTesteDados.DIAS_ATE_INICIO);
    List<Opportunity> os = ESGTurmaTesteDados.oppsPfPagas(200, contaPf(), participante(), turma, vend().Id, PREFIXO + ' Vol', null);
    ESGTurmaTesteDados.decidir(dir(), turma, 'Confirmada');
    List<Opportunity> ganhar = new List<Opportunity>();
    for (Opportunity o : os) {
      ganhar.add(new Opportunity(Id = o.Id, StageName = GANHO));
    }

    Test.startTest();
    Integer q0 = Limits.getQueries();
    List<Database.SaveResult> rs = Database.update(ganhar, false, AccessLevel.SYSTEM_MODE);
    Integer consultas = Limits.getQueries() - q0;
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
    System.debug(LoggingLevel.ERROR, 'T3-10 consultas=' + consultas);
    Assert.areEqual(200, aceitas, 'T3-10: as 200 ganham. Primeiro erro: ' + primeiroErro);
    Assert.areEqual(200, [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND StageName = :GANHO AND CloseDate = TODAY WITH SYSTEM_MODE], 'T3-10: 200 com data de hoje.');
    Assert.areEqual(200, [SELECT ESG_Vagas_Validas__c FROM ESG_Turma__c WHERE Id = :turma WITH SYSTEM_MODE].ESG_Vagas_Validas__c, 'T3-10: Ganho continua contando (contrato T2).');
    Assert.isTrue(consultas < 30, 'T3-10: menos de 30 consultas no lote. Consultas: ' + consultas);
  }
}
