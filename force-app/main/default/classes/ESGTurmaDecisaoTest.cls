/**
 * CLICKUP-12744 (US-34), CLICKUP-12745 (US-35), CLICKUP-12758 (US-38) e CLICKUP-12760 (US-40) —
 * ESG Academy: turma (curso + data de início), data de decisão D-10, registro da decisão e
 * bloqueio de cancelamento de turma confirmada.
 *
 * Cobre:
 *  - Flow ESG_Turma_Antes_Salvar (before-save): Name "Curso — dd/mm/aaaa", D-10, recálculo
 *    quando o início muda e carimbo de quem decidiu e quando.
 *  - As 11 VRs de ESG_Turma__c (alçada da Diretoria via custom permission ESG_Decidir_Turma,
 *    transições de situação, exceção com justificativa, curso imutável e ativo).
 *  - Lookup filters (curso ESG; turma do mesmo curso) e a VR de Opportunity
 *    ESG_Turma_Vinculo_Exige_Turma_Valida.
 *  - Acesso por persona: Diretoria ESG, vendedor ESG, gestor SOL e Diretor Global (PSG).
 *  - Volume: 200 turmas num DML.
 *
 * Massa própria (sem SeeAllData). O DML de negócio roda em System.runAs da persona e em
 * AccessLevel.USER_MODE; a massa de apoio (produtos, catálogo, conta, Oportunidade) roda em
 * runAs do executor (admin) em modo sistema. Datas relativas são calculadas dentro do runAs
 * (fuso America/Sao_Paulo, o mesmo do TODAY() das VRs).
 */
@IsTest
private class ESGTurmaDecisaoTest {
  private static final String PREFIXO = 'T12744';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String MSG_ALCADA = 'Só a Diretoria da ESG Academy cadastra turmas, altera datas e registra a decisão.';
  private static final String MSG_NASCE_ABERTA = 'Toda turma é cadastrada como Aberta.';
  private static final String MSG_CURSO_IMUTAVEL = 'O curso da turma não muda. Para outro curso, cadastre outra turma.';
  private static final String MSG_CURSO_ATIVO = 'Escolha um curso ativo do catálogo.';
  private static final String MSG_FILTRO_CURSO = 'Escolha um curso do catálogo da ESG Academy.';
  private static final String MSG_JUSTIFICATIVA = 'A data de decisão diferente do D-10 exige justificativa.';
  private static final String MSG_ANTES_INICIO = 'A data de decisão precisa ser anterior ao início da turma.';
  private static final String MSG_A_PARTIR_DA_DATA = 'A decisão só pode ser registrada a partir da data de decisão.';
  private static final String MSG_CONFIRMADA = 'Turma confirmada é definitiva e não pode voltar para Aberta nem Não confirmada.';
  private static final String MSG_FINAL = 'Turma não confirmada ou realizada não muda de situação.';
  private static final String MSG_REALIZADA = 'Só turma confirmada, a partir da data de início, pode ser marcada como realizada.';
  private static final String MSG_TRAVA = 'Depois da decisão, as datas e a justificativa da turma não mudam.';
  private static final String MSG_FILTRO_TURMA = 'Escolha uma turma do mesmo curso desta negociação.';
  private static final String MSG_VINCULO = 'Vincule a negociação a uma turma aberta ou confirmada.';
  private static final Decimal PRECO = 1500;

  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheProdutos;

  @TestSetup
  static void semear() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Map<String, User> us = new Map<String, User>{
        'dir' => novoUsuario('dir', 'Diretoria_ESG'),
        'vend' => novoUsuario('vend', 'Comercial_ESG'),
        'gsol' => novoUsuario('gsol', 'Diretoria_SOL'),
        'glob' => novoUsuario('glob', 'Diretoria_Grupo')
      };
      insert as system us.values();
      Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
        'dir' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        'vend' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'gsol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Gestor' }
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
      Id psgGlobal = [SELECT Id FROM PermissionSetGroup WHERE DeveloperName = 'PSG_Diretor_Global'].Id;
      Test.calculatePermissionSetGroup(psgGlobal);
      psas.add(new PermissionSetAssignment(AssigneeId = us.get('glob').Id, PermissionSetGroupId = psgGlobal));
      insert as system psas;
    }

    // Massa de apoio em runAs do executor (admin): catálogo com cursos ESG, um inativo e um de outra BU.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      List<Product2> produtos = new List<Product2>{
        new Product2(Name = 'Curso T1 A', ProductCode = PREFIXO + '-A', Unidade__c = 'ESG', IsActive = true),
        new Product2(Name = 'Curso T1 B', ProductCode = PREFIXO + '-B', Unidade__c = 'ESG', IsActive = true),
        new Product2(Name = 'Curso T1 Inativo', ProductCode = PREFIXO + '-INATIVO', Unidade__c = 'ESG', IsActive = false),
        new Product2(Name = 'Produto T1 SOL', ProductCode = PREFIXO + '-SOL', Unidade__c = 'SOL', IsActive = true)
      };
      insert as system produtos;
      Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
      insert as system catalogo;
      List<PricebookEntry> padrao = new List<PricebookEntry>();
      List<PricebookEntry> doCatalogo = new List<PricebookEntry>();
      for (Product2 p : produtos) {
        padrao.add(new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = PRECO, IsActive = true));
        doCatalogo.add(new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = p.Id, UnitPrice = PRECO, IsActive = true));
      }
      insert as system padrao;
      insert as system doCatalogo;
      insert as system new Account(Name = PREFIXO + ' Conta');
    }
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12744' + apelido + unico).left(40),
      Alias = ('t44' + apelido).left(8),
      Email = 't12744.' + apelido + '@arnone.invalid',
      Username = 't12744.' + apelido + unico + '@arnone.esgt1.test.invalid',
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

  private static Id produto(String sufixo) {
    if (cacheProdutos == null) {
      cacheProdutos = new Map<String, Id>();
      for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE 'T12744-%' WITH SYSTEM_MODE]) {
        cacheProdutos.put(p.ProductCode.removeStart(PREFIXO + '-'), p.Id);
      }
    }
    return cacheProdutos.get(sufixo);
  }

  private static ESG_Turma__c novaTurma(Id curso, Date inicio) {
    // O Name digitado é sempre substituído pelo Flow ("Curso — data").
    return new ESG_Turma__c(Name = 'Nome provisório', ESG_Curso__c = curso, ESG_Data_Inicio__c = inicio);
  }

  /** Cria a turma como Diretoria ESG (user mode) e devolve o Id. Chamar fora de outro runAs. */
  private static Id turmaDaDiretoria(Id curso, Integer diasAteInicio) {
    Id idCriado;
    System.runAs(usuario('dir')) {
      ESG_Turma__c t = novaTurma(curso, Date.today().addDays(diasAteInicio));
      Database.SaveResult sr = Database.insert(t, false, AccessLevel.USER_MODE);
      Assert.isTrue(sr.isSuccess(), 'Massa: a Diretoria cria a turma. Erros: ' + erros(sr.getErrors()));
      idCriado = sr.getId();
    }
    return idCriado;
  }

  /**
   * Massa (T2, CLICKUP-12759): quórum mínimo 0 na turma, para que a VR ESG_Turma_Confirmacao_Exige_Quorum
   * não interfira nos testes de decisão da T1. O quórum é coberto em ESGTurmaQuorumTest.
   */
  private static void semQuorum(List<Id> turmas) {
    List<ESG_Turma__c> us = new List<ESG_Turma__c>();
    for (Id t : turmas) {
      us.add(new ESG_Turma__c(Id = t, ESG_Quorum_Minimo__c = 0));
    }
    update as system us;
  }

  /** Muda a situação como Diretoria ESG; devolve o SaveResult. Chamar dentro do runAs('dir'). */
  private static Database.SaveResult situacao(Id turmaId, String valor) {
    return Database.update(new ESG_Turma__c(Id = turmaId, ESG_Status__c = valor), false, AccessLevel.USER_MODE);
  }

  private static ESG_Turma__c ler(Id turmaId) {
    return [
      SELECT
        Id,
        Name,
        ESG_Curso__c,
        ESG_Data_Inicio__c,
        ESG_Data_Decisao__c,
        ESG_Data_Decisao_Padrao__c,
        ESG_Justificativa_Excecao__c,
        ESG_Status__c,
        ESG_Decisao_Em_Excecao__c,
        ESG_Decisao_Registrada_Em__c,
        ESG_Decisao_Registrada_Por__c
      FROM ESG_Turma__c
      WHERE Id = :turmaId
      WITH SYSTEM_MODE
    ];
  }

  private static String erros(List<Database.Error> es) {
    List<String> ms = new List<String>();
    for (Database.Error e : es) {
      ms.add(e.getMessage());
    }
    return String.join(ms, ' | ');
  }

  private static void assertRecusa(Database.SaveResult sr, String mensagem, String cenario) {
    Assert.isFalse(sr.isSuccess(), cenario + ': a operação deveria ser recusada.');
    if (mensagem != null) {
      Assert.isTrue(
        erros(sr.getErrors()).contains(mensagem),
        cenario + ': mensagem esperada "' + mensagem + '", obtida: ' + erros(sr.getErrors())
      );
    }
  }

  private static void assertAceita(Database.SaveResult sr, String cenario) {
    Assert.isTrue(sr.isSuccess(), cenario + ': a operação deveria ser aceita. Erros: ' + erros(sr.getErrors()));
  }

  private static String dataBr(Date d) {
    return String.valueOf(d.day()).leftPad(2, '0') + '/' + String.valueOf(d.month()).leftPad(2, '0') + '/' + String.valueOf(d.year());
  }

  // ============================================================ T01 cadastro e D-10

  /** T01. Diretoria cria turma Curso T1 A com início 21/12/2027: decisão 11/12/2027, Name "Curso T1 A — 21/12/2027", Aberta (US-35 CA01, US-34 CA01). */
  @IsTest
  static void t01CadastroDataDecisaoPadrao() {
    Id criada;
    Test.startTest();
    System.runAs(usuario('dir')) {
      // Sem informar a situação: o valor padrão do picklist (Aberta) é aplicado.
      Database.SaveResult sr = Database.insert(novaTurma(produto('A'), Date.newInstance(2027, 12, 21)), false, AccessLevel.USER_MODE);
      assertAceita(sr, 'T01');
      criada = sr.getId();
    }
    Test.stopTest();

    ESG_Turma__c t = ler(criada);
    Assert.areEqual(Date.newInstance(2027, 12, 11), t.ESG_Data_Decisao__c, 'T01: data de decisão = início − 10 dias.');
    Assert.areEqual(Date.newInstance(2027, 12, 11), t.ESG_Data_Decisao_Padrao__c, 'T01: data de decisão padrão = início − 10 dias.');
    Assert.areEqual('Curso T1 A — 21/12/2027', t.Name, 'T01: Name = "Curso — data de início".');
    Assert.areEqual('Aberta', t.ESG_Status__c, 'T01: a turma nasce Aberta.');
    Assert.isFalse(t.ESG_Decisao_Em_Excecao__c, 'T01: sem exceção.');
    Assert.isNull(t.ESG_Decisao_Registrada_Em__c, 'T01: sem carimbo de decisão.');
  }

  // ============================================================ T02 obrigatórios e curso

  /** T02. Sem curso e sem início: recusados (US-34 CA02); produto SOL recusado pelo filtro; curso inativo recusado pela VR. */
  @IsTest
  static void t02ObrigatoriosECursoValido() {
    Test.startTest();
    System.runAs(usuario('dir')) {
      Date inicio = Date.today().addDays(30);
      // Lookup para Product2 não pode ser obrigatório: o vazio é barrado pela VR ESG_Turma_Curso_Ativo.
      assertRecusa(Database.insert(novaTurma(null, inicio), false, AccessLevel.USER_MODE), MSG_CURSO_ATIVO, 'T02 sem curso');
      assertRecusa(Database.insert(novaTurma(produto('A'), null), false, AccessLevel.USER_MODE), null, 'T02 sem início');
      assertRecusa(Database.insert(novaTurma(produto('SOL'), inicio), false, AccessLevel.USER_MODE), MSG_FILTRO_CURSO, 'T02 produto SOL');
      assertRecusa(Database.insert(novaTurma(produto('INATIVO'), inicio), false, AccessLevel.USER_MODE), MSG_CURSO_ATIVO, 'T02 curso inativo');
    }
    Test.stopTest();
    Assert.areEqual(0, [SELECT COUNT() FROM ESG_Turma__c WITH SYSTEM_MODE], 'T02: nenhuma turma criada.');
  }

  // ============================================================ T03 vendedor não altera

  /** T03. Vendedor ESG: criar recusado (N22); vê a turma da Diretoria; alterar decisão, início e situação recusados (US-35 CA02, US-38 CA02). */
  @IsTest
  static void t03VendedorNaoCadastraNemAltera() {
    Id turma = turmaDaDiretoria(produto('A'), 5);
    Test.startTest();
    System.runAs(usuario('vend')) {
      assertRecusa(
        Database.insert(novaTurma(produto('A'), Date.today().addDays(40)), false, AccessLevel.USER_MODE),
        MSG_ALCADA,
        'T03 criar'
      );
      List<ESG_Turma__c> vistas = [SELECT Id FROM ESG_Turma__c WHERE Id = :turma WITH USER_MODE];
      Assert.areEqual(1, vistas.size(), 'T03: o vendedor vê a turma da Diretoria.');
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Data_Decisao__c = Date.today().addDays(-6), ESG_Justificativa_Excecao__c = 'x'), false, AccessLevel.USER_MODE),
        MSG_ALCADA,
        'T03 data de decisão'
      );
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Data_Inicio__c = Date.today().addDays(9)), false, AccessLevel.USER_MODE),
        MSG_ALCADA,
        'T03 data de início'
      );
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Status__c = 'Confirmada'), false, AccessLevel.USER_MODE),
        MSG_ALCADA,
        'T03 situação'
      );
    }
    Test.stopTest();
    Assert.areEqual(1, [SELECT COUNT() FROM ESG_Turma__c WITH SYSTEM_MODE], 'T03: só a turma da Diretoria existe.');
    Assert.areEqual('Aberta', ler(turma).ESG_Status__c, 'T03: a situação não mudou.');
  }

  // ============================================================ T04 exceção

  /** T04. Exceção: −2 dias sem justificativa recusada; com justificativa aceita e marca exceção; decisão = início recusada. */
  @IsTest
  static void t04ExcecaoExigeJustificativa() {
    Id turma = turmaDaDiretoria(produto('A'), 30);
    Test.startTest();
    System.runAs(usuario('dir')) {
      Date padrao = Date.today().addDays(20);
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Data_Decisao__c = padrao.addDays(-2)), false, AccessLevel.USER_MODE),
        MSG_JUSTIFICATIVA,
        'T04 sem justificativa'
      );
      assertAceita(
        Database.update(
          new ESG_Turma__c(Id = turma, ESG_Data_Decisao__c = padrao.addDays(-2), ESG_Justificativa_Excecao__c = 'Feriado prolongado'),
          false,
          AccessLevel.USER_MODE
        ),
        'T04 com justificativa'
      );
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Data_Decisao__c = Date.today().addDays(30)), false, AccessLevel.USER_MODE),
        MSG_ANTES_INICIO,
        'T04 decisão no início'
      );
    }
    Test.stopTest();
    ESG_Turma__c t = ler(turma);
    Assert.areEqual(Date.today().addDays(18), t.ESG_Data_Decisao__c, 'T04: data de exceção gravada.');
    Assert.isTrue(t.ESG_Decisao_Em_Excecao__c, 'T04: Decisão em exceção marcada.');
  }

  // ============================================================ T05 recálculo pelo início

  /** T05. Só o início muda (+7): decisão volta ao D-10 e justificativa é limpa; início e decisão juntos, com justificativa, preservam a exceção. */
  @IsTest
  static void t05RecalculoQuandoInicioMuda() {
    Id turma = turmaDaDiretoria(produto('A'), 30);
    ESG_Turma__c recalculada;
    ESG_Turma__c preservada;
    Date hoje;
    Test.startTest();
    System.runAs(usuario('dir')) {
      hoje = Date.today();
      assertAceita(
        Database.update(
          new ESG_Turma__c(Id = turma, ESG_Data_Decisao__c = hoje.addDays(18), ESG_Justificativa_Excecao__c = 'Exceção inicial'),
          false,
          AccessLevel.USER_MODE
        ),
        'T05 exceção'
      );
      assertAceita(Database.update(new ESG_Turma__c(Id = turma, ESG_Data_Inicio__c = hoje.addDays(37)), false, AccessLevel.USER_MODE), 'T05 só início');
      recalculada = ler(turma);
      assertAceita(
        Database.update(
          new ESG_Turma__c(
            Id = turma,
            ESG_Data_Inicio__c = hoje.addDays(44),
            ESG_Data_Decisao__c = hoje.addDays(30),
            ESG_Justificativa_Excecao__c = 'Exceção mantida'
          ),
          false,
          AccessLevel.USER_MODE
        ),
        'T05 início e decisão'
      );
      preservada = ler(turma);
    }
    Test.stopTest();
    Assert.areEqual(hoje.addDays(27), recalculada.ESG_Data_Decisao__c, 'T05: decisão volta para o novo início − 10.');
    Assert.isNull(recalculada.ESG_Justificativa_Excecao__c, 'T05: justificativa limpa.');
    Assert.isFalse(recalculada.ESG_Decisao_Em_Excecao__c, 'T05: sem exceção depois do recálculo.');
    Assert.areEqual(hoje.addDays(30), preservada.ESG_Data_Decisao__c, 'T05: decisão informada junto com o início é preservada.');
    Assert.areEqual('Exceção mantida', preservada.ESG_Justificativa_Excecao__c, 'T05: justificativa preservada.');
    Assert.isTrue(preservada.ESG_Decisao_Em_Excecao__c, 'T05: exceção preservada.');
  }

  // ============================================================ T06 decisão a partir da data

  /** T06. Decisão futura: Confirmada e Não confirmada recusadas (N17). Decisão hoje: confirma e carimba quem e quando. */
  @IsTest
  static void t06DecisaoAPartirDaData() {
    Id futura = turmaDaDiretoria(produto('A'), 30);
    Id hojeDecide = turmaDaDiretoria(produto('A'), 10);
    semQuorum(new List<Id>{ hojeDecide });
    Test.startTest();
    System.runAs(usuario('dir')) {
      assertRecusa(situacao(futura, 'Confirmada'), MSG_A_PARTIR_DA_DATA, 'T06 confirmar antes');
      assertRecusa(situacao(futura, 'Não confirmada'), MSG_A_PARTIR_DA_DATA, 'T06 não confirmar antes');
      assertAceita(situacao(hojeDecide, 'Confirmada'), 'T06 confirmar na data');
    }
    Test.stopTest();
    ESG_Turma__c t = ler(hojeDecide);
    Assert.areEqual('Confirmada', t.ESG_Status__c, 'T06: turma confirmada.');
    Assert.areEqual(usuario('dir').Id, t.ESG_Decisao_Registrada_Por__c, 'T06: carimbo de quem decidiu.');
    Assert.isNotNull(t.ESG_Decisao_Registrada_Em__c, 'T06: carimbo de quando decidiu.');
    ESG_Turma__c f = ler(futura);
    Assert.areEqual('Aberta', f.ESG_Status__c, 'T06: a turma futura continua Aberta.');
    Assert.isNull(f.ESG_Decisao_Registrada_Em__c, 'T06: sem carimbo na turma recusada.');
  }

  // ============================================================ T07 confirmada é definitiva

  /** T07. Confirmada → Não confirmada e → Aberta recusadas; mudar o início recusado (US-40 CA02); salvar sem mudança mantém Confirmada (US-40 CA01). */
  @IsTest
  static void t07ConfirmadaDefinitiva() {
    Id turma = turmaDaDiretoria(produto('A'), 10);
    semQuorum(new List<Id>{ turma });
    Test.startTest();
    System.runAs(usuario('dir')) {
      assertAceita(situacao(turma, 'Confirmada'), 'T07 confirmar');
      assertRecusa(situacao(turma, 'Não confirmada'), MSG_CONFIRMADA, 'T07 Não confirmada');
      assertRecusa(situacao(turma, 'Aberta'), MSG_CONFIRMADA, 'T07 Aberta');
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Data_Inicio__c = Date.today().addDays(20)), false, AccessLevel.USER_MODE),
        MSG_TRAVA,
        'T07 mudar início'
      );
      assertAceita(Database.update(new ESG_Turma__c(Id = turma), false, AccessLevel.USER_MODE), 'T07 salvar sem mudança');
    }
    Test.stopTest();
    ESG_Turma__c t = ler(turma);
    Assert.areEqual('Confirmada', t.ESG_Status__c, 'T07: permanece Confirmada.');
    Assert.areEqual(Date.today().addDays(10), t.ESG_Data_Inicio__c, 'T07: início inalterado.');
  }

  // ============================================================ T08 não confirmada é final

  /** T08. Não confirmada → Aberta e → Confirmada recusadas. */
  @IsTest
  static void t08NaoConfirmadaFinal() {
    Id turma = turmaDaDiretoria(produto('A'), 10);
    Test.startTest();
    System.runAs(usuario('dir')) {
      assertAceita(situacao(turma, 'Não confirmada'), 'T08 não confirmar');
      assertRecusa(situacao(turma, 'Aberta'), MSG_FINAL, 'T08 Aberta');
      assertRecusa(situacao(turma, 'Confirmada'), MSG_FINAL, 'T08 Confirmada');
    }
    Test.stopTest();
    ESG_Turma__c t = ler(turma);
    Assert.areEqual('Não confirmada', t.ESG_Status__c, 'T08: permanece Não confirmada.');
    Assert.areEqual(usuario('dir').Id, t.ESG_Decisao_Registrada_Por__c, 'T08: Não confirmada também carimba.');
  }

  // ============================================================ T09 nasce Aberta e Realizada

  /** T09. Criar já Confirmada recusado; Aberta → Realizada recusado; início hoje confirmada → Realizada aceito; início futuro → Realizada recusado. */
  @IsTest
  static void t09NasceAbertaERealizada() {
    Id aberta = turmaDaDiretoria(produto('A'), 30);
    Id comecaHoje = turmaDaDiretoria(produto('A'), 0);
    Id comecaDepois = turmaDaDiretoria(produto('A'), 10);
    semQuorum(new List<Id>{ comecaHoje, comecaDepois });
    Test.startTest();
    System.runAs(usuario('dir')) {
      ESG_Turma__c jaConfirmada = novaTurma(produto('A'), Date.today().addDays(10));
      jaConfirmada.ESG_Status__c = 'Confirmada';
      assertRecusa(Database.insert(jaConfirmada, false, AccessLevel.USER_MODE), MSG_NASCE_ABERTA, 'T09 criar Confirmada');
      assertRecusa(situacao(aberta, 'Realizada'), MSG_REALIZADA, 'T09 Aberta → Realizada');
      assertAceita(situacao(comecaHoje, 'Confirmada'), 'T09 confirmar (início hoje)');
      assertAceita(situacao(comecaHoje, 'Realizada'), 'T09 Realizada (início hoje)');
      assertAceita(situacao(comecaDepois, 'Confirmada'), 'T09 confirmar (início futuro)');
      assertRecusa(situacao(comecaDepois, 'Realizada'), MSG_REALIZADA, 'T09 Realizada antes do início');
    }
    Test.stopTest();
    Assert.areEqual('Realizada', ler(comecaHoje).ESG_Status__c, 'T09: realizada.');
    Assert.areEqual('Confirmada', ler(comecaDepois).ESG_Status__c, 'T09: continua confirmada.');
  }

  // ============================================================ T10 curso imutável

  /** T10. Curso alterado depois da criação: recusado. */
  @IsTest
  static void t10CursoImutavel() {
    Id turma = turmaDaDiretoria(produto('A'), 30);
    Test.startTest();
    System.runAs(usuario('dir')) {
      assertRecusa(
        Database.update(new ESG_Turma__c(Id = turma, ESG_Curso__c = produto('B')), false, AccessLevel.USER_MODE),
        MSG_CURSO_IMUTAVEL,
        'T10'
      );
    }
    Test.stopTest();
    Assert.areEqual(produto('A'), ler(turma).ESG_Curso__c, 'T10: curso inalterado.');
  }

  // ============================================================ T11 vínculo na Oportunidade

  /** T11. Vendedor vincula turma Aberta/Confirmada do mesmo curso; outro curso e Não confirmada recusados; vínculo antigo continua salvando. */
  @IsTest
  static void t11VinculoNaOportunidade() {
    Id aberta = turmaDaDiretoria(produto('A'), 10);
    Id outroCurso = turmaDaDiretoria(produto('B'), 10);
    Id naoConfirmada = turmaDaDiretoria(produto('A'), 10);
    Id confirmada = turmaDaDiretoria(produto('A'), 10);
    semQuorum(new List<Id>{ confirmada });
    System.runAs(usuario('dir')) {
      assertAceita(situacao(naoConfirmada, 'Não confirmada'), 'T11 massa Não confirmada');
      assertAceita(situacao(confirmada, 'Confirmada'), 'T11 massa Confirmada');
    }
    Opportunity opp;
    System.runAs(new User(Id = UserInfo.getUserId())) {
      opp = new Opportunity(
        RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
        Name = PREFIXO + ' Opp ESG',
        AccountId = [SELECT Id FROM Account WHERE Name = :PREFIXO + ' Conta' WITH SYSTEM_MODE LIMIT 1].Id,
        CloseDate = Date.today().addDays(30),
        StageName = 'Negociação',
        OwnerId = usuario('vend').Id
      );
      insert as system opp;
      Id catalogo = [SELECT Pricebook2Id FROM Opportunity WHERE Id = :opp.Id WITH SYSTEM_MODE].Pricebook2Id;
      PricebookEntry pbe = [
        SELECT Id, UnitPrice
        FROM PricebookEntry
        WHERE Pricebook2Id = :catalogo AND Product2Id = :produto('A')
        WITH SYSTEM_MODE
        LIMIT 1
      ];
      insert as system new OpportunityLineItem(OpportunityId = opp.Id, PricebookEntryId = pbe.Id, Quantity = 1, UnitPrice = pbe.UnitPrice);
    }
    Assert.areEqual(
      produto('A'),
      [SELECT ESG_Curso__c FROM Opportunity WHERE Id = :opp.Id WITH SYSTEM_MODE].ESG_Curso__c,
      'T11: premissa — o Flow da O1 preenche o curso da Opp.'
    );

    String situacaoAberta;
    Test.startTest();
    System.runAs(usuario('vend')) {
      assertAceita(Database.update(new Opportunity(Id = opp.Id, ESG_Turma__c = aberta), false, AccessLevel.USER_MODE), 'T11 turma Aberta');
      situacaoAberta = [SELECT ESG_Situacao_Turma__c FROM Opportunity WHERE Id = :opp.Id WITH USER_MODE].ESG_Situacao_Turma__c;
      assertRecusa(Database.update(new Opportunity(Id = opp.Id, ESG_Turma__c = outroCurso), false, AccessLevel.USER_MODE), MSG_FILTRO_TURMA, 'T11 outro curso');
      assertRecusa(Database.update(new Opportunity(Id = opp.Id, ESG_Turma__c = naoConfirmada), false, AccessLevel.USER_MODE), MSG_VINCULO, 'T11 Não confirmada');
      assertAceita(Database.update(new Opportunity(Id = opp.Id, ESG_Turma__c = confirmada), false, AccessLevel.USER_MODE), 'T11 turma Confirmada');
      assertAceita(Database.update(new Opportunity(Id = opp.Id, ESG_Turma__c = aberta), false, AccessLevel.USER_MODE), 'T11 volta para a Aberta');
    }
    System.runAs(usuario('dir')) {
      assertAceita(situacao(aberta, 'Não confirmada'), 'T11 a turma vinculada vira Não confirmada');
    }
    System.runAs(usuario('vend')) {
      assertAceita(
        Database.update(new Opportunity(Id = opp.Id, ESG_Tipo_Cliente__c = 'PJ'), false, AccessLevel.USER_MODE),
        'T11 Opp vinculada continua salvando'
      );
    }
    Test.stopTest();
    Assert.areEqual('Aberta', situacaoAberta, 'T11: Situação da turma = Aberta no vínculo.');
    Opportunity depois = [SELECT ESG_Turma__c, ESG_Situacao_Turma__c, ESG_Tipo_Cliente__c FROM Opportunity WHERE Id = :opp.Id WITH SYSTEM_MODE];
    Assert.areEqual(aberta, depois.ESG_Turma__c, 'T11: vínculo preservado.');
    Assert.areEqual('Não confirmada', depois.ESG_Situacao_Turma__c, 'T11: a Opp mostra a situação atual da turma.');
    Assert.areEqual('PJ', depois.ESG_Tipo_Cliente__c, 'T11: a edição foi gravada.');
  }

  // ============================================================ T12 gestor de outra BU

  /** T12. Gestor SOL (tem ESG_Decidir_Turma pelo PS_Cargo_Gestor) não acessa o objeto e não cria turma. */
  @IsTest
  static void t12GestorOutraBuSemAcesso() {
    Id turma = turmaDaDiretoria(produto('A'), 30);
    Boolean acessivel;
    Boolean criou = false;
    Integer vistas;
    Test.startTest();
    System.runAs(usuario('gsol')) {
      acessivel = Schema.SObjectType.ESG_Turma__c.isAccessible();
      try {
        Database.SaveResult sr = Database.insert(novaTurma(produto('A'), Date.today().addDays(40)), false, AccessLevel.USER_MODE);
        criou = sr.isSuccess();
      } catch (Exception e) {
        criou = false;
      }
      try {
        vistas = [SELECT Id FROM ESG_Turma__c WHERE Id = :turma WITH USER_MODE].size();
      } catch (Exception e) {
        vistas = 0;
      }
    }
    Test.stopTest();
    Assert.isFalse(acessivel, 'T12: gestor SOL não tem acesso ao objeto Turma.');
    Assert.isFalse(criou, 'T12: gestor SOL não cria turma, mesmo com ESG_Decidir_Turma.');
    Assert.areEqual(0, vistas, 'T12: gestor SOL não lê turma.');
    Assert.areEqual(1, [SELECT COUNT() FROM ESG_Turma__c WITH SYSTEM_MODE], 'T12: nenhuma turma nova.');
  }

  // ============================================================ T13 Diretor Global

  /** T13. Diretor Global (PSG) lê as turmas e não decide. */
  @IsTest
  static void t13DiretorGlobalLeENaoDecide() {
    Id turma = turmaDaDiretoria(produto('A'), 10);
    Integer vistas;
    Database.SaveResult sr;
    Test.startTest();
    System.runAs(usuario('glob')) {
      vistas = [SELECT Id FROM ESG_Turma__c WHERE Id = :turma WITH USER_MODE].size();
      sr = Database.update(new ESG_Turma__c(Id = turma, ESG_Status__c = 'Confirmada'), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();
    Assert.areEqual(1, vistas, 'T13: o Diretor Global lê a turma.');
    assertRecusa(sr, MSG_ALCADA, 'T13 confirmar');
    Assert.areEqual('Aberta', ler(turma).ESG_Status__c, 'T13: continua Aberta.');
  }

  // ============================================================ T14 FLS do vendedor

  /** T14. FLS do vendedor: carimbo, indicadores e Situação da turma só leitura; Turma da Opp editável. */
  @IsTest
  static void t14FlsDoVendedor() {
    Map<String, Boolean> r = new Map<String, Boolean>();
    Test.startTest();
    System.runAs(usuario('vend')) {
      r.put('porUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Decisao_Registrada_Por__c.isUpdateable());
      r.put('porLe', Schema.SObjectType.ESG_Turma__c.fields.ESG_Decisao_Registrada_Por__c.isAccessible());
      r.put('diasUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Dias_Ate_Decisao__c.isUpdateable());
      r.put('diasLe', Schema.SObjectType.ESG_Turma__c.fields.ESG_Dias_Ate_Decisao__c.isAccessible());
      r.put('situacaoUpd', Schema.SObjectType.Opportunity.fields.ESG_Situacao_Turma__c.isUpdateable());
      r.put('situacaoLe', Schema.SObjectType.Opportunity.fields.ESG_Situacao_Turma__c.isAccessible());
      r.put('turmaUpd', Schema.SObjectType.Opportunity.fields.ESG_Turma__c.isUpdateable());
    }
    Test.stopTest();
    Assert.isFalse(r.get('porUpd'), 'T14: Decisão registrada por não é editável.');
    Assert.isTrue(r.get('porLe'), 'T14: Decisão registrada por é legível.');
    Assert.isFalse(r.get('diasUpd'), 'T14: Dias até a decisão não é editável.');
    Assert.isTrue(r.get('diasLe'), 'T14: Dias até a decisão é legível.');
    Assert.isFalse(r.get('situacaoUpd'), 'T14: Situação da turma não é editável.');
    Assert.isTrue(r.get('situacaoLe'), 'T14: Situação da turma é legível.');
    Assert.isTrue(r.get('turmaUpd'), 'T14: Turma da Oportunidade é editável pelo vendedor.');
  }

  // ============================================================ T15 volume

  /** T15. Volume: 200 turmas num DML e 200 inícios alterados num DML; nomes e datas corretos; poucas consultas. */
  @IsTest
  static void t15Volume200() {
    Integer consultas;
    Date hoje;
    List<ESG_Turma__c> turmas = new List<ESG_Turma__c>();
    Test.startTest();
    System.runAs(usuario('dir')) {
      hoje = Date.today();
      for (Integer i = 0; i < 200; i++) {
        turmas.add(novaTurma(produto('A'), hoje.addDays(30 + i)));
      }
      Database.insert(turmas, true, AccessLevel.USER_MODE);
      List<ESG_Turma__c> mudancas = new List<ESG_Turma__c>();
      for (Integer i = 0; i < 200; i++) {
        mudancas.add(new ESG_Turma__c(Id = turmas[i].Id, ESG_Data_Inicio__c = hoje.addDays(37 + i)));
      }
      Database.update(mudancas, true, AccessLevel.USER_MODE);
      consultas = Limits.getQueries();
    }
    Test.stopTest();
    Assert.isTrue(consultas < 10, 'T15: consultas abaixo de 10, obtidas ' + consultas);
    Map<Id, ESG_Turma__c> lidas = new Map<Id, ESG_Turma__c>(
      [SELECT Id, Name, ESG_Data_Inicio__c, ESG_Data_Decisao__c FROM ESG_Turma__c WITH SYSTEM_MODE]
    );
    Assert.areEqual(200, lidas.size(), 'T15: 200 turmas.');
    for (Integer i = 0; i < 200; i++) {
      ESG_Turma__c t = lidas.get(turmas[i].Id);
      Date inicio = hoje.addDays(37 + i);
      Assert.areEqual(inicio, t.ESG_Data_Inicio__c, 'T15: início atualizado.');
      Assert.areEqual(inicio.addDays(-10), t.ESG_Data_Decisao__c, 'T15: decisão recalculada.');
      Assert.areEqual('Curso T1 A — ' + dataBr(inicio), t.Name, 'T15: nome recalculado.');
    }
  }
}
