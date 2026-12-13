/**
 * CLICKUP-12730 (US-20), CLICKUP-12731 (US-21) e CLICKUP-12732 (US-22) — ESG Academy:
 * Oportunidade, funil e catálogo de cursos.
 *
 * Cobre:
 *  - Flow ESG_Oportunidade_Lista_Preco_Padrao (before-save): Opp ESG nasce com o
 *    "Catálogo Instituto Global ESG"; outras BUs não recebem esse catálogo.
 *  - Flows ESG_Linha_Produto_Curso (after-save) e ESG_Linha_Produto_Remover_Curso
 *    (before-delete): ESG_Curso__c acompanha a linha; o resumo ESG_Quantidade_Vagas__c soma as vagas.
 *  - VRs de OpportunityLineItem ESG_Linha_Exige_Curso_ESG, ESG_Linha_Preco_Igual_Tabela,
 *    ESG_Linha_Quantidade_Inteira e de Opportunity ESG_Um_Curso_Por_Oportunidade,
 *    ESG_Perda_Outros_Exige_Detalhe; isolamento das outras BUs.
 *  - Volume de 200 registros, acesso por persona (vendedor ESG, Diretoria ESG, vendedor SOL)
 *    e conversão de Lead ESG.
 *
 * A massa é própria (sem SeeAllData): produtos, entradas no Standard Price Book e o catálogo
 * ESG são criados aqui. O executor do teste não tem FLS nos campos de BU: a massa usa
 * "as system" e as conferências usam WITH SYSTEM_MODE; o acesso por persona é provado com
 * System.runAs + AccessLevel.USER_MODE.
 *
 * Observação de plataforma: o produto (PricebookEntryId/Product2Id) de uma linha não é
 * editável depois de criada; "trocar o curso" é remover a linha e incluir outra, e é assim
 * que o cenário é provado (t03).
 */
@IsTest
private class ESGOportunidadeCatalogoTest {
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String MSG_UM_CURSO = 'Uma negociação da ESG Academy tem um único curso. Para outro curso ou turma, crie outra oportunidade.';
  private static final String MSG_CURSO_ESG = 'Escolha um curso do catálogo da ESG Academy.';
  private static final String MSG_PRECO = 'O preço de venda do curso é o preço do catálogo. Desconto é registrado no campo de desconto.';
  private static final String MSG_QTD = 'Informe a quantidade de vagas como número inteiro, a partir de 1.';
  private static final String MSG_OUTROS = 'Descreva o motivo da perda quando escolher Outros.';
  private static final Decimal PRECO_CURSO_A = 1500;
  private static final Decimal PRECO_CURSO_B = 2200;
  private static final Decimal PRECO_OUTRA_BU = 900;
  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheProdutos;
  private static Id cacheConta;

  @TestSetup
  static void semear() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Map<String, User> us = new Map<String, User>{
        'vend' => novoUsuario('vend', 'Comercial_ESG'),
        'vend2' => novoUsuario('vend2', 'Comercial_ESG'),
        'dir' => novoUsuario('dir', 'Diretoria_ESG'),
        'sol' => novoUsuario('sol', 'Comercial_SOL')
      };
      insert as system us.values();
      Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
        'vend' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'vend2' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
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

    // Catálogo: dois cursos ESG e um produto de outra BU.
    List<Product2> produtos = new List<Product2>{
      new Product2(Name = 'T12730 Curso A', ProductCode = 'ESGA-T12730A', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true),
      new Product2(Name = 'T12730 Curso B', ProductCode = 'ESGA-T12730B', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true),
      new Product2(Name = 'T12730 Produto SOL', ProductCode = 'SOL-T12730', Unidade__c = 'SOL', IsActive = true)
    };
    insert as system produtos;
    List<Decimal> precos = new List<Decimal>{ PRECO_CURSO_A, PRECO_CURSO_B, PRECO_OUTRA_BU };
    Id padrao = Test.getStandardPricebookId();
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    List<PricebookEntry> entradasPadrao = new List<PricebookEntry>();
    List<PricebookEntry> entradasCatalogo = new List<PricebookEntry>();
    for (Integer i = 0; i < produtos.size(); i++) {
      entradasPadrao.add(new PricebookEntry(Pricebook2Id = padrao, Product2Id = produtos[i].Id, UnitPrice = precos[i], IsActive = true));
      // O produto de outra BU também entra no catálogo ESG: prova que a VR, e não a lista de preço, barra.
      entradasCatalogo.add(new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = produtos[i].Id, UnitPrice = precos[i], IsActive = true));
    }
    insert as system entradasPadrao;
    insert as system entradasCatalogo;
    insert as system new Account(Name = 'T12730 Conta');
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'T12730',
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12730' + apelido + unico).left(40),
      Alias = ('t30' + apelido).left(8),
      Email = 't12730.' + apelido + '@arnone.invalid',
      Username = 't12730.' + apelido + unico + '@arnone.esgo1.test.invalid',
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
      for (User u : [SELECT Id, LastName FROM User WHERE FirstName = 'T12730' WITH SYSTEM_MODE]) {
        cacheUsuarios.put(u.LastName.removeStart('ESG '), u);
      }
    }
    return cacheUsuarios.get(apelido);
  }

  private static Id produto(String codigo) {
    if (cacheProdutos == null) {
      cacheProdutos = new Map<String, Id>();
      for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE '%T12730%' WITH SYSTEM_MODE]) {
        cacheProdutos.put(p.ProductCode, p.Id);
      }
    }
    return cacheProdutos.get(codigo);
  }

  private static Id cursoA() {
    return produto('ESGA-T12730A');
  }

  private static Id cursoB() {
    return produto('ESGA-T12730B');
  }

  private static Id produtoSol() {
    return produto('SOL-T12730');
  }

  private static Id catalogoEsg() {
    return [SELECT Id FROM Pricebook2 WHERE Name = :CATALOGO_ESG WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Id entrada(Id pricebookId, Id produtoId) {
    return [
      SELECT Id
      FROM PricebookEntry
      WHERE Pricebook2Id = :pricebookId AND Product2Id = :produtoId
      WITH SYSTEM_MODE
      LIMIT 1
    ]
    .Id;
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id contaId() {
    if (cacheConta == null) {
      cacheConta = [SELECT Id FROM Account WHERE Name = 'T12730 Conta' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheConta;
  }

  private static Opportunity novaOpp(String rt, String etapa, String sufixo) {
    return new Opportunity(
      RecordTypeId = rtOpp(rt),
      Name = 'T12730 Opp ' + rt + ' ' + sufixo,
      AccountId = contaId(),
      CloseDate = Date.today().addDays(30),
      StageName = etapa
    );
  }

  private static Opportunity oppEsg(String sufixo) {
    return novaOpp('ESG', 'Negociação', sufixo);
  }

  /** Linha com o preço de tabela do catálogo ESG. */
  private static OpportunityLineItem linha(Id oppId, Id produtoId, Decimal quantidade) {
    Id pbe = entrada(catalogoEsg(), produtoId);
    Decimal preco = [SELECT UnitPrice FROM PricebookEntry WHERE Id = :pbe WITH SYSTEM_MODE].UnitPrice;
    return new OpportunityLineItem(OpportunityId = oppId, PricebookEntryId = pbe, Quantity = quantidade, UnitPrice = preco);
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT Id, Pricebook2Id, ESG_Curso__c, ESG_Quantidade_Vagas__c, ESG_Tipo_Cliente__c, StageName, OwnerId, RecordTypeId
      FROM Opportunity
      WHERE Id = :oppId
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
    Assert.isTrue(erros(sr.getErrors()).contains(mensagem), cenario + ': mensagem esperada "' + mensagem + '", obtida: ' + erros(sr.getErrors()));
  }

  private static Decimal vagas(Opportunity o) {
    return o.ESG_Quantidade_Vagas__c;
  }

  // ============================================================ T01 lista de preço

  /** T01. Opp ESG sem price book nasce com o catálogo ESG; Opps SCO e SOL não recebem esse catálogo. */
  @IsTest
  static void t01ListaPrecoPadrao() {
    Opportunity esg = oppEsg('T01');
    Opportunity sco = novaOpp('SCO', 'Oportunidade', 'T01');
    Opportunity sol = novaOpp('SOL', 'Diagnóstico', 'T01');

    Test.startTest();
    insert as system new List<Opportunity>{ esg, sco, sol };
    Test.stopTest();

    Id catalogo = catalogoEsg();
    Assert.areEqual(catalogo, ler(esg.Id).Pricebook2Id, 'T01: a Opp ESG nasce com o Catálogo Instituto Global ESG.');
    Assert.areNotEqual(catalogo, ler(sco.Id).Pricebook2Id, 'T01: a Opp SCO não recebe o catálogo ESG.');
    Assert.areNotEqual(catalogo, ler(sol.Id).Pricebook2Id, 'T01: a Opp SOL não recebe o catálogo ESG.');
  }

  /** T01b. Opp ESG criada já com outro price book mantém o informado. */
  @IsTest
  static void t01bListaPrecoInformadaPreservada() {
    Opportunity esg = oppEsg('T01b');
    esg.Pricebook2Id = Test.getStandardPricebookId();

    Test.startTest();
    insert as system esg;
    Test.stopTest();

    Assert.areEqual(Test.getStandardPricebookId(), ler(esg.Id).Pricebook2Id, 'T01b: price book informado não é trocado.');
  }

  // ============================================================ T02/T03 curso e vagas

  /** T02. Linha de curso ESG com quantidade 4: vagas 4 e curso = produto (CA01 US-22). */
  @IsTest
  static void t02CursoEVagas() {
    Opportunity o = oppEsg('T02');
    insert as system o;

    Test.startTest();
    insert as system linha(o.Id, cursoA(), 4);
    Test.stopTest();

    Opportunity depois = ler(o.Id);
    Assert.areEqual(4, vagas(depois), 'T02: Quantidade de vagas = 4.');
    Assert.areEqual(cursoA(), depois.ESG_Curso__c, 'T02: Curso = produto da linha.');
  }

  /** T03. Trocar o curso (remover a linha e incluir outra) atualiza o curso; alterar a linha recompõe o curso; apagar a linha limpa curso e vagas. */
  @IsTest
  static void t03TrocaEExclusaoDaLinha() {
    Assert.isFalse(
      Schema.SObjectType.OpportunityLineItem.fields.PricebookEntryId.isUpdateable(),
      'T03: premissa de plataforma — o produto da linha não é editável depois de criada.'
    );
    Opportunity o = oppEsg('T03');
    insert as system o;
    OpportunityLineItem l1 = linha(o.Id, cursoA(), 2);
    insert as system l1;

    Test.startTest();
    delete as system l1;
    Opportunity semLinha = ler(o.Id);
    OpportunityLineItem l2 = linha(o.Id, cursoB(), 3);
    insert as system l2;
    Opportunity trocada = ler(o.Id);
    // Curso divergente (ex.: dado antigo) é recomposto na próxima alteração da linha.
    update as system new Opportunity(Id = o.Id, ESG_Curso__c = cursoA());
    update as system new OpportunityLineItem(Id = l2.Id, Quantity = 5);
    Opportunity recomposta = ler(o.Id);
    delete as system l2;
    Test.stopTest();

    Assert.isNull(semLinha.ESG_Curso__c, 'T03: apagar a linha limpa o curso.');
    Assert.areEqual(cursoB(), trocada.ESG_Curso__c, 'T03: o novo curso vai para a Opp.');
    Assert.areEqual(3, vagas(trocada), 'T03: vagas do novo curso.');
    Assert.areEqual(cursoB(), recomposta.ESG_Curso__c, 'T03: a alteração da linha recompõe o curso.');
    Assert.areEqual(5, vagas(recomposta), 'T03: vagas acompanham a quantidade.');
    Opportunity fim = ler(o.Id);
    Assert.isNull(fim.ESG_Curso__c, 'T03: apagar a linha limpa o curso.');
    Assert.areEqual(0, vagas(fim), 'T03: apagar a linha zera as vagas.');
  }

  // ============================================================ T04/T05 regras da linha

  /** T04. Segunda linha na mesma Opp ESG é recusada (CA02 US-22). */
  @IsTest
  static void t04UmCursoPorOportunidade() {
    Opportunity o = oppEsg('T04');
    insert as system o;
    insert as system linha(o.Id, cursoA(), 1);

    Test.startTest();
    Database.SaveResult sr = Database.insert(linha(o.Id, cursoB(), 1), false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    assertRecusa(sr, MSG_UM_CURSO, 'T04');
    Assert.areEqual(1, [SELECT COUNT() FROM OpportunityLineItem WHERE OpportunityId = :o.Id WITH SYSTEM_MODE], 'T04: continua uma linha.');
  }

  /** T05. Produto de outra BU, preço diferente da tabela, quantidade 0 e 2,5 recusados; quantidade 1 passa. */
  @IsTest
  static void t05RegrasDaLinha() {
    Opportunity o = oppEsg('T05');
    insert as system o;
    OpportunityLineItem outraBu = linha(o.Id, produtoSol(), 1);
    OpportunityLineItem precoDiferente = linha(o.Id, cursoA(), 1);
    precoDiferente.UnitPrice = PRECO_CURSO_A - 100;
    OpportunityLineItem zero = linha(o.Id, cursoA(), 0);
    OpportunityLineItem fracao = linha(o.Id, cursoA(), 2.5);
    OpportunityLineItem uma = linha(o.Id, cursoA(), 1);

    Test.startTest();
    Database.SaveResult rOutra = Database.insert(outraBu, false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult rPreco = Database.insert(precoDiferente, false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult rZero = Database.insert(zero, false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult rFracao = Database.insert(fracao, false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult rUma = Database.insert(uma, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    assertRecusa(rOutra, MSG_CURSO_ESG, 'T05 outra BU (CA02 US-21)');
    assertRecusa(rPreco, MSG_PRECO, 'T05 preço diferente');
    // Quantidade 0 pode ser barrada pela própria plataforma antes da VR; o que importa é a recusa.
    Assert.isFalse(rZero.isSuccess(), 'T05: quantidade 0 é recusada.');
    assertRecusa(rFracao, MSG_QTD, 'T05 quantidade 2,5');
    Assert.isTrue(rUma.isSuccess(), 'T05: quantidade 1 passa (limiar): ' + erros(rUma.getErrors()));
    Assert.areEqual(1, vagas(ler(o.Id)), 'T05: uma vaga.');
  }

  // ============================================================ T06 isolamento

  /** T06. Opp SOL com 2 linhas e preço diferente da tabela e Opp SCO com produto de outra BU: nenhuma VR ESG dispara. */
  @IsTest
  static void t06IsolamentoOutrasBus() {
    Id padrao = Test.getStandardPricebookId();
    Opportunity sol = novaOpp('SOL', 'Diagnóstico', 'T06');
    sol.Pricebook2Id = padrao;
    Opportunity sco = novaOpp('SCO', 'Oportunidade', 'T06');
    sco.Pricebook2Id = padrao;
    insert as system new List<Opportunity>{ sol, sco };

    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>{
      new OpportunityLineItem(OpportunityId = sol.Id, PricebookEntryId = entrada(padrao, cursoA()), Quantity = 2.5, UnitPrice = 10),
      new OpportunityLineItem(OpportunityId = sol.Id, PricebookEntryId = entrada(padrao, cursoB()), Quantity = 1, UnitPrice = 20),
      new OpportunityLineItem(OpportunityId = sco.Id, PricebookEntryId = entrada(padrao, produtoSol()), Quantity = 1, UnitPrice = 50)
    };

    Test.startTest();
    List<Database.SaveResult> rs = Database.insert(linhas, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    for (Integer i = 0; i < rs.size(); i++) {
      Assert.isTrue(rs[i].isSuccess(), 'T06: linha ' + i + ' de outra BU não pode ser barrada por regra ESG: ' + erros(rs[i].getErrors()));
    }
    Assert.isNull(ler(sol.Id).ESG_Curso__c, 'T06: o curso ESG não é preenchido em outra BU.');
    Assert.isNull(ler(sco.Id).ESG_Curso__c, 'T06: o curso ESG não é preenchido em outra BU.');
  }

  // ============================================================ T07 perda

  /** T07. Perdido + Outros sem detalhe recusado; Perdido + Preço passa; Perdido + Outros com detalhe passa. */
  @IsTest
  static void t07Perda() {
    List<Opportunity> os = new List<Opportunity>{ oppEsg('T07a'), oppEsg('T07b'), oppEsg('T07c') };
    insert as system os;

    Test.startTest();
    Database.SaveResult semDetalhe = Database.update(
      new Opportunity(Id = os[0].Id, StageName = 'Perdido', ESG_Motivo_Perda__c = 'Outros'),
      false,
      AccessLevel.SYSTEM_MODE
    );
    Database.SaveResult preco = Database.update(
      new Opportunity(Id = os[1].Id, StageName = 'Perdido', ESG_Motivo_Perda__c = 'Preço'),
      false,
      AccessLevel.SYSTEM_MODE
    );
    Database.SaveResult comDetalhe = Database.update(
      new Opportunity(Id = os[2].Id, StageName = 'Perdido', ESG_Motivo_Perda__c = 'Outros', ESG_Detalhe_Perda__c = 'Mudou de cidade.'),
      false,
      AccessLevel.SYSTEM_MODE
    );
    Test.stopTest();

    assertRecusa(semDetalhe, MSG_OUTROS, 'T07 Outros sem detalhe');
    Assert.isTrue(preco.isSuccess(), 'T07: Perdido + Preço passa: ' + erros(preco.getErrors()));
    Assert.isTrue(comDetalhe.isSuccess(), 'T07: Perdido + Outros com detalhe passa: ' + erros(comDetalhe.getErrors()));
  }

  // ============================================================ T08 exclusão da Opp

  /** T08. Excluir uma Opp ESG com linha funciona: o before-delete da linha não quebra a cascata. */
  @IsTest
  static void t08ExclusaoDaOportunidade() {
    Opportunity o = oppEsg('T08');
    insert as system o;
    insert as system linha(o.Id, cursoA(), 2);

    Test.startTest();
    Database.DeleteResult dr = Database.delete(o.Id, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Assert.isTrue(dr.isSuccess(), 'T08: a Opp ESG com linha é excluída: ' + erros(dr.getErrors()));
    Assert.areEqual(0, [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH SYSTEM_MODE], 'T08: Opp excluída.');
  }

  // ============================================================ T09 volume

  /** T09a. 200 Opps ESG num único insert: todas recebem o catálogo. */
  @IsTest
  static void t09aVolumeOportunidades() {
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      os.add(oppEsg('Vol ' + i));
    }

    Test.startTest();
    insert as system os;
    Integer consultas = Limits.getQueries();
    Test.stopTest();

    Id catalogo = catalogoEsg();
    Assert.areEqual(200, [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND Pricebook2Id = :catalogo WITH SYSTEM_MODE], 'T09a: as 200 recebem o catálogo.');
    Assert.isTrue(consultas <= 50, 'T09a: consultas no insert de 200 Opps = ' + consultas + ' (limite 100).');
  }

  /** T09b/T09c. 200 linhas num insert (curso e vagas corretos) e 200 linhas apagadas (curso vazio). */
  @IsTest
  static void t09bVolumeLinhas() {
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      os.add(oppEsg('VolL ' + i));
    }
    insert as system os;
    Id pbe = entrada(catalogoEsg(), cursoA());
    List<OpportunityLineItem> ls = new List<OpportunityLineItem>();
    for (Opportunity o : os) {
      ls.add(new OpportunityLineItem(OpportunityId = o.Id, PricebookEntryId = pbe, Quantity = 3, UnitPrice = PRECO_CURSO_A));
    }

    Test.startTest();
    insert as system ls;
    Integer consultasInsert = Limits.getQueries();
    Integer comCurso = [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND ESG_Curso__c = :cursoA() AND ESG_Quantidade_Vagas__c = 3 WITH SYSTEM_MODE];
    Integer antesDelete = Limits.getQueries();
    delete as system ls;
    Integer consultasDelete = Limits.getQueries() - antesDelete;
    Test.stopTest();

    Assert.areEqual(200, comCurso, 'T09b: as 200 Opps com curso e 3 vagas.');
    Assert.areEqual(200, [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND ESG_Curso__c = NULL WITH SYSTEM_MODE], 'T09c: as 200 com curso vazio.');
    Assert.isTrue(consultasInsert <= 50, 'T09b: consultas no insert de 200 linhas = ' + consultasInsert + ' (limite 100).');
    Assert.isTrue(consultasDelete <= 50, 'T09c: consultas no delete de 200 linhas = ' + consultasDelete + ' (limite 100).');
  }

  // ============================================================ T10-T12 personas

  /** T10. Vendedor ESG: cria Opp e linha, edita Tipo de cliente, não edita Curso, não vê a Opp de outro vendedor. */
  @IsTest
  static void t10PersonaVendedorEsg() {
    User vend = usuario('vend');
    User vend2 = usuario('vend2');
    Opportunity alheia = oppEsg('T10 alheia');
    alheia.OwnerId = vend2.Id;
    insert as system alheia;
    Id pbe = entrada(catalogoEsg(), cursoA());

    Boolean cursoEditavel;
    Boolean vagasEditavel;
    Integer vistas;
    Exception erroCurso;
    Opportunity propria = oppEsg('T10 própria');
    Test.startTest();
    System.runAs(vend) {
      insert as user propria;
      insert as user new OpportunityLineItem(OpportunityId = propria.Id, PricebookEntryId = pbe, Quantity = 2, UnitPrice = PRECO_CURSO_A);
      update as user new Opportunity(Id = propria.Id, ESG_Tipo_Cliente__c = 'PF');
      try {
        update as user new Opportunity(Id = propria.Id, ESG_Curso__c = cursoB());
      } catch (Exception e) {
        erroCurso = e;
      }
      cursoEditavel = Schema.SObjectType.Opportunity.fields.ESG_Curso__c.isUpdateable();
      vagasEditavel = Schema.SObjectType.Opportunity.fields.ESG_Quantidade_Vagas__c.isUpdateable();
      vistas = [SELECT COUNT() FROM Opportunity WHERE Id = :alheia.Id WITH USER_MODE];
    }
    Test.stopTest();

    Opportunity depois = ler(propria.Id);
    Assert.areEqual('PF', depois.ESG_Tipo_Cliente__c, 'T10: o vendedor edita o Tipo de cliente.');
    Assert.areEqual(cursoA(), depois.ESG_Curso__c, 'T10: o curso vem da linha e não é alterado pelo vendedor.');
    Assert.areEqual(2, vagas(depois), 'T10: vagas da linha criada pelo vendedor.');
    Assert.isNotNull(erroCurso, 'T10: update as user em ESG_Curso__c falha.');
    Assert.isFalse(cursoEditavel, 'T10: ESG_Curso__c não é editável para o vendedor.');
    Assert.isFalse(vagasEditavel, 'T10: ESG_Quantidade_Vagas__c não é editável.');
    Assert.areEqual(0, vistas, 'T10: o vendedor não vê a Opp ESG de outro vendedor.');
  }

  /** T11. Diretoria ESG vê e edita a Opp ESG do vendedor. */
  @IsTest
  static void t11PersonaDiretoriaEsg() {
    Opportunity o = oppEsg('T11');
    o.OwnerId = usuario('vend').Id;
    insert as system o;

    Integer vistas;
    Test.startTest();
    System.runAs(usuario('dir')) {
      vistas = [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      update as user new Opportunity(Id = o.Id, ESG_Tipo_Cliente__c = 'PJ');
    }
    Test.stopTest();

    Assert.areEqual(1, vistas, 'T11: a Diretoria ESG vê a Opp do vendedor.');
    Assert.areEqual('PJ', ler(o.Id).ESG_Tipo_Cliente__c, 'T11: a Diretoria ESG edita o Tipo de cliente.');
  }

  /** T12. Vendedor de outra BU (SOL) não vê a Opp ESG nem o campo ESG (CA03 das três US). */
  @IsTest
  static void t12PersonaOutraBu() {
    Opportunity o = oppEsg('T12');
    o.OwnerId = usuario('vend').Id;
    insert as system o;

    Integer vistas;
    Boolean campoVisivel;
    Test.startTest();
    System.runAs(usuario('sol')) {
      vistas = [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      campoVisivel = Schema.SObjectType.Opportunity.fields.ESG_Tipo_Cliente__c.isAccessible();
    }
    Test.stopTest();

    Assert.areEqual(0, vistas, 'T12: o vendedor SOL não vê a Opp ESG.');
    Assert.isFalse(campoVisivel, 'T12: ESG_Tipo_Cliente__c não é acessível ao vendedor SOL.');
  }

  // ============================================================ T13 conversão

  /** T13. Conversão de Lead ESG pelo vendedor ESG: Opp RT ESG, etapa Negociação, dono preservado e catálogo ESG. */
  @IsTest
  static void t13ConversaoLeadEsg() {
    User vend = usuario('vend');
    Lead l = new Lead(
      RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
      FirstName = 'T12730',
      LastName = 'Lead ESG',
      Company = 'T12730 Empresa ESG',
      Email = 't12730.lead@arnone.invalid',
      Status = 'Novo',
      OwnerId = vend.Id,
      CNPJ__c = '84345678000195',
      NumberOfEmployees = 40
    );
    insert as system l;
    // Massa L4 (CLICKUP-12728): converter Lead ESG exige SQL com curso (com preço no Catálogo),
    // sinal e tipo. A distribuição da L3 troca o dono ao entrar em SQL; o dono original volta
    // antes da conversão. Tipo PJ: a Conta da conversão fica como antes.
    update as system new Lead(
      Id = l.Id,
      Status = 'Qualificado_SQL',
      ESG_Curso_Interesse__c = cursoA(),
      ESG_Sinal_Intencao__c = 'Pediu_Especialista',
      ESG_Tipo_Cliente__c = 'PJ'
    );
    update as system new Lead(Id = l.Id, OwnerId = vend.Id);
    // Status convertido do processo do Lead ESG: "Convertido" no Captacao_ESG (fatia L1) ou
    // "Qualificado" no Captacao_Padrao (antes da L1). Tenta na ordem; status inválido não converte.
    Database.LeadConvertResult r;
    Test.startTest();
    System.runAs(vend) {
      for (String status : new List<String>{ 'Convertido', 'Qualificado' }) {
        Database.LeadConvert lc = new Database.LeadConvert();
        lc.setLeadId(l.Id);
        lc.setConvertedStatus(status);
        lc.setOwnerId(vend.Id);
        r = Database.convertLead(new List<Database.LeadConvert>{ lc }, false)[0];
        if (r.isSuccess() || !erros(r.getErrors()).containsIgnoreCase('convertedStatus')) {
          break;
        }
      }
    }
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T13: a conversão ESG funciona: ' + erros(r.getErrors()));
    Opportunity o = ler(r.getOpportunityId());
    Assert.areEqual(rtOpp('ESG'), o.RecordTypeId, 'T13: Oportunidade ESG.');
    // Opportunity não aceita etapa padrão no business process e a conversão usa o primeiro valor
    // do picklist global; o flow ESG_Oportunidade_Lista_Preco_Padrao leva a Opp ESG para Negociação.
    Assert.areEqual('Negociação', o.StageName, 'T13: a Opp ESG convertida nasce em Negociação.');
    Assert.areEqual(vend.Id, o.OwnerId, 'T13: dono preservado.');
    Assert.areEqual(catalogoEsg(), o.Pricebook2Id, 'T13: a Opp convertida nasce com o catálogo ESG.');
  }

  // ============================================================ T14 etapa inicial

  /** T14. Criação manual: etapa fora do Funil_ESG vira Negociação; etapa válida do funil é preservada; outra BU não é afetada. */
  @IsTest
  static void t14EtapaInicialNaCriacao() {
    Opportunity fora = novaOpp('ESG', 'Qualificação', 'T14 fora');
    Opportunity valida = novaOpp('ESG', 'Reprogramação Pendente', 'T14 válida');
    Opportunity perdida = novaOpp('ESG', 'Perdido', 'T14 perdida');
    // T4 (CLICKUP-12767): toda entrada em Perdido exige o motivo.
    perdida.ESG_Motivo_Perda__c = 'Desistência';
    Opportunity sol = novaOpp('SOL', 'Diagnóstico', 'T14');

    Test.startTest();
    insert as system new List<Opportunity>{ fora, perdida, sol };
    // T4 (CLICKUP-12765): criar já em Reprogramação pendente é recusado (ESG_Reprog_So_Turma_Nao_Confirmada).
    Database.SaveResult rValida = Database.insert(valida, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Assert.areEqual('Negociação', ler(fora.Id).StageName, 'T14: etapa fora do Funil_ESG vira Negociação.');
    Assert.isFalse(rValida.isSuccess(), 'T14: criar em Reprogramação pendente é recusado (T4).');
    Assert.isTrue(
      String.valueOf(rValida.getErrors()).contains('Só matrícula (paga ou formalizada) de turma não confirmada vai para Reprogramação pendente.'),
      'T14: recusa pela VR de reprogramação. Erros: ' + rValida.getErrors()
    );
    Assert.areEqual('Perdido', ler(perdida.Id).StageName, 'T14: etapa válida (fechada) do Funil_ESG é preservada.');
    Assert.areEqual('Diagnóstico', ler(sol.Id).StageName, 'T14: Opp SOL não é afetada.');
  }
}