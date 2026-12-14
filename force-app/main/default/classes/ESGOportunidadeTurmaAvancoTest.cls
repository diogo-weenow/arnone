/**
 * CLICKUP-12739 (US-29 matrícula × turma), CLICKUP-12741 (US-31 avanço PF para Paga) e
 * CLICKUP-12742 (US-32 avanço PJ para Matrícula Realizada) — ESG Academy, fatia O4.
 *
 * Cobre:
 *  - VRs de Opportunity ESG_Espera_Exige_Turma, ESG_Espera_Exige_Turma_Aberta_Confirmada,
 *    ESG_Paga_So_Pessoa_Fisica, ESG_Matricula_So_Empresa e ESG_Paga_Exige_Pagamento_Confirmado;
 *  - VR de OpportunityLineItem ESG_Linha_Curso_Da_Turma;
 *  - flow ESG_Linha_Produto_Remover_Curso nos dois caminhos (com turma: recusa; sem turma: limpa o curso);
 *  - fórmula ESG_Dias_Ate_Matricula__c;
 *  - regressão da alçada de desconto (O2), isolamento de SOL e ADV, volume de 200 e acesso por persona.
 *
 * Massa própria (sem SeeAllData). Turmas criadas pela Diretoria ESG de teste (PS_Cargo_Gestor), como em
 * ESGTurmaDecisaoTest. O executor não tem FLS nos campos de BU: massa "as system", conferências
 * WITH SYSTEM_MODE, ações do vendedor com System.runAs + USER_MODE (API 67).
 */
@IsTest
private class ESGOportunidadeTurmaAvancoTest {
  private static final String PREFIXO = 'T12739';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String ETAPA_PAGA = 'Paga — Aguardando Turma';
  private static final String ETAPA_MATRICULA = 'Matrícula Realizada — Aguardando Turma';
  private static final String ETAPA_NEGOCIACAO = 'Negociação';
  private static final String CNPJ_CONTA = '73912846000125';
  private static final Decimal PRECO = 1500;

  private static final String MSG_FILTRO_TURMA = 'Escolha uma turma do mesmo curso desta negociação.';
  private static final String MSG_LINHA_TURMA = 'Esta negociação está vinculada a uma turma de outro curso. Retire a turma da negociação antes de trocar o curso.';
  private static final String MSG_EXCLUIR_LINHA = 'Esta negociação está vinculada a uma turma. Retire a turma da negociação antes de remover ou trocar o curso.';
  private static final String MSG_TURMA = 'Vincule a turma antes de registrar a venda como paga ou a matrícula da empresa. Nessas etapas a turma não pode ser retirada.';
  private static final String MSG_TURMA_SITUACAO = 'A turma vinculada não está aberta nem confirmada. Escolha outra turma do curso antes de avançar.';
  private static final String MSG_SO_PF = 'Só venda para pessoa física entra em Paga — Aguardando Turma. Para empresa, use Matrícula Realizada — Aguardando Turma.';
  private static final String MSG_SO_PJ = 'Só venda para empresa entra em Matrícula Realizada — Aguardando Turma. Para pessoa física, use Paga — Aguardando Turma.';
  private static final String MSG_PAGO = 'Para registrar a venda como paga, a situação do pagamento precisa estar Pago.';
  private static final String MSG_ALCADA = 'O desconto está fora da alçada e não foi aprovado pela Diretoria Comercial. Envie para aprovação ou ajuste o desconto antes de avançar.';
  private static final List<String> MSGS_ESG = new List<String>{
    MSG_LINHA_TURMA,
    MSG_EXCLUIR_LINHA,
    MSG_TURMA,
    MSG_TURMA_SITUACAO,
    MSG_SO_PF,
    MSG_SO_PJ,
    MSG_PAGO
  };

  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheProdutos;
  private static Map<Id, Id> cachePbeCatalogo;
  private static Id cacheConta;
  private static Id cacheParticipante;

  @TestSetup
  static void semear() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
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

    // Catálogo: dois cursos ESG e um produto SOL; preço padrão para todos e catálogo ESG para os cursos.
    List<Product2> produtos = new List<Product2>{
      new Product2(Name = PREFIXO + ' Curso A', ProductCode = PREFIXO + '-A', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true),
      new Product2(Name = PREFIXO + ' Curso B', ProductCode = PREFIXO + '-B', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true),
      new Product2(Name = PREFIXO + ' Produto SOL', ProductCode = PREFIXO + '-SOL', Unidade__c = 'SOL', IsActive = true)
    };
    insert as system produtos;
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    List<PricebookEntry> padrao = new List<PricebookEntry>();
    List<PricebookEntry> doCatalogo = new List<PricebookEntry>();
    for (Product2 p : produtos) {
      padrao.add(new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = PRECO, IsActive = true));
      if (p.Unidade__c == 'ESG') {
        doCatalogo.add(new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = p.Id, UnitPrice = PRECO, IsActive = true));
      }
    }
    insert as system padrao;
    insert as system doCatalogo;

    Account conta = new Account(Name = PREFIXO + ' Conta', CNPJ__c = CNPJ_CONTA);
    insert as system conta;
    insert as system new Contact(
      FirstName = 'Ana',
      LastName = PREFIXO + ' Participante',
      CPF__c = '52998224725',
      Email = 't12739.ana@arnone.invalid',
      MobilePhone = '11987654321',
      AccountId = conta.Id
    );
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12739' + apelido + unico).left(40),
      Alias = ('t39' + apelido).left(8),
      Email = 't12739.' + apelido + '@arnone.invalid',
      Username = 't12739.' + apelido + unico + '@arnone.esgo4.test.invalid',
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
      for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE 'T12739-%' WITH SYSTEM_MODE]) {
        cacheProdutos.put(p.ProductCode.removeStart(PREFIXO + '-'), p.Id);
      }
    }
    return cacheProdutos.get(sufixo);
  }

  private static Id pbeCatalogo(Id produtoId) {
    if (cachePbeCatalogo == null) {
      cachePbeCatalogo = new Map<Id, Id>();
      for (PricebookEntry e : [
        SELECT Id, Product2Id
        FROM PricebookEntry
        WHERE Pricebook2.Name = :CATALOGO_ESG AND Product2.ProductCode LIKE 'T12739-%'
        WITH SYSTEM_MODE
      ]) {
        cachePbeCatalogo.put(e.Product2Id, e.Id);
      }
    }
    return cachePbeCatalogo.get(produtoId);
  }

  private static Id pbePadrao(Id produtoId) {
    return [
      SELECT Id
      FROM PricebookEntry
      WHERE Pricebook2Id = :Test.getStandardPricebookId() AND Product2Id = :produtoId
      WITH SYSTEM_MODE
      LIMIT 1
    ]
    .Id;
  }

  private static Id conta() {
    if (cacheConta == null) {
      cacheConta = [SELECT Id FROM Account WHERE Name = :(PREFIXO + ' Conta') WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheConta;
  }

  private static Id participante() {
    if (cacheParticipante == null) {
      cacheParticipante = [SELECT Id FROM Contact WHERE LastName = :(PREFIXO + ' Participante') WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheParticipante;
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /** Turmas do curso criadas pela Diretoria ESG (user mode). Chamar fora de outro runAs. */
  private static List<Id> turmas(Id curso, Integer diasAteInicio, Integer quantas) {
    List<Id> ids = new List<Id>();
    System.runAs(usuario('dir')) {
      List<ESG_Turma__c> ts = new List<ESG_Turma__c>();
      for (Integer i = 0; i < quantas; i++) {
        // O Name digitado é substituído pelo flow da T1 ("Curso — data").
        ts.add(new ESG_Turma__c(Name = 'Nome provisório', ESG_Curso__c = curso, ESG_Data_Inicio__c = Date.today().addDays(diasAteInicio)));
      }
      List<Database.SaveResult> rs = Database.insert(ts, false, AccessLevel.USER_MODE);
      for (Database.SaveResult r : rs) {
        Assert.isTrue(r.isSuccess(), 'Massa: a Diretoria cria a turma. Erros: ' + erros(r.getErrors()));
        ids.add(r.getId());
      }
    }
    return ids;
  }

  private static Id turma(Id curso) {
    return turmas(curso, 60, 1)[0];
  }

  /** Decisão da turma pela Diretoria ESG (user mode). Chamar fora de outro runAs. */
  private static void decidirTurma(Id turmaId, String valor) {
    System.runAs(usuario('dir')) {
      Database.SaveResult r = Database.update(new ESG_Turma__c(Id = turmaId, ESG_Status__c = valor), false, AccessLevel.USER_MODE);
      Assert.isTrue(r.isSuccess(), 'Massa: a Diretoria registra ' + valor + '. Erros: ' + erros(r.getErrors()));
    }
  }

  private static Opportunity novaOpp(String sufixo, String tipo) {
    return new Opportunity(
      RecordTypeId = rtOpp('ESG'),
      Name = PREFIXO + ' Opp ' + sufixo,
      AccountId = conta(),
      CloseDate = Date.today().addDays(30),
      StageName = ETAPA_NEGOCIACAO,
      OwnerId = usuario('vend').Id,
      ESG_Tipo_Cliente__c = tipo,
      ESG_Participante__c = tipo == 'PF' ? participante() : null
    );
  }

  /** O vendedor cria as Opps ESG e inclui a linha do curso em cada uma (o flow da O1 preenche o curso). */
  private static List<Opportunity> criarComCurso(List<Opportunity> os, Id curso, Decimal desconto) {
    return criarComCurso(os, curso, desconto, 1);
  }

  private static List<Opportunity> criarComCurso(List<Opportunity> os, Id curso, Decimal desconto, Integer vagas) {
    System.runAs(usuario('vend')) {
      insert as user os;
      List<OpportunityLineItem> ls = new List<OpportunityLineItem>();
      for (Opportunity o : os) {
        ls.add(new OpportunityLineItem(OpportunityId = o.Id, PricebookEntryId = pbeCatalogo(curso), Quantity = vagas, UnitPrice = PRECO, Discount = desconto));
      }
      insert as user ls;
    }
    return os;
  }

  private static Opportunity criarComCurso(String sufixo, String tipo, Id curso) {
    return criarComCurso(new List<Opportunity>{ novaOpp(sufixo, tipo) }, curso, null)[0];
  }

  /** PF pronta para Paga: turma e pagamento Pago com data e Pix (o participante já vem completo). */
  private static void prepararPf(Id oppId, Id turmaId, String situacaoPagamento) {
    Opportunity o = new Opportunity(Id = oppId, ESG_Turma__c = turmaId, ESG_Forma_Pagamento__c = 'Pix');
    if (situacaoPagamento == 'Pago') {
      o.ESG_Situacao_Pagamento__c = 'Pago';
      o.ESG_Data_Pagamento__c = Date.today();
    }
    System.runAs(usuario('vend')) {
      Database.SaveResult r = Database.update(o, false, AccessLevel.USER_MODE);
      Assert.isTrue(r.isSuccess(), 'Massa PF: ' + erros(r.getErrors()));
    }
  }

  /** PJ pronta para Matrícula: arquivo de aceite, compromisso formalizado e turma (conta com CNPJ). */
  private static void prepararPj(Id oppId, Id turmaId) {
    System.runAs(usuario('vend')) {
      insert as user new ContentVersion(
        Title = PREFIXO + ' Aceite',
        PathOnClient = 'aceite.pdf',
        VersionData = Blob.valueOf('aceite da empresa'),
        FirstPublishLocationId = oppId
      );
      Database.SaveResult r = Database.update(
        new Opportunity(Id = oppId, ESG_Turma__c = turmaId, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today()),
        false,
        AccessLevel.USER_MODE
      );
      Assert.isTrue(r.isSuccess(), 'Massa PJ: ' + erros(r.getErrors()));
    }
  }

  /** O vendedor salva a Opp (user mode) e devolve o resultado. */
  private static Database.SaveResult salvarComo(String apelido, Opportunity o) {
    Database.SaveResult r;
    System.runAs(usuario(apelido)) {
      r = Database.update(o, false, AccessLevel.USER_MODE);
    }
    return r;
  }

  private static Database.SaveResult mover(Id oppId, String etapa) {
    return salvarComo('vend', new Opportunity(Id = oppId, StageName = etapa));
  }

  private static Id linhaDe(Id oppId) {
    return [SELECT Id FROM OpportunityLineItem WHERE OpportunityId = :oppId WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        CreatedDate,
        ESG_Tipo_Cliente__c,
        ESG_Curso__c,
        ESG_Turma__c,
        ESG_Situacao_Pagamento__c,
        ESG_Data_Matricula__c,
        ESG_Dias_Ate_Matricula__c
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

  private static void assertPassa(Database.SaveResult sr, String cenario) {
    Assert.isTrue(sr.isSuccess(), cenario + ': deveria passar. Erros: ' + erros(sr.getErrors()));
  }

  private static void assertSemRegraEsg(List<Database.Error> es, String cenario) {
    String obtidos = erros(es);
    for (String m : MSGS_ESG) {
      Assert.isFalse(obtidos.contains(m), cenario + ': regra ESG disparou fora da ESG: ' + obtidos);
    }
  }

  // ============================================================ 1-5 turma × curso (US-29, S2)

  /** C01. Vincular turma de outro curso é recusado pelo filtro da lookup. */
  @IsTest
  static void c01TurmaDeOutroCurso() {
    Opportunity o = criarComCurso('C01', 'PF', produto('A'));
    Id turmaB = turma(produto('B'));

    Test.startTest();
    Database.SaveResult r = salvarComo('vend', new Opportunity(Id = o.Id, ESG_Turma__c = turmaB));
    Test.stopTest();

    assertRecusa(r, MSG_FILTRO_TURMA, 'C01');
    Assert.isNull(ler(o.Id).ESG_Turma__c, 'C01: a turma não foi vinculada.');
  }

  /** C02-C03-C05. Com turma do curso A: incluir linha do curso B e excluir a linha A são recusados; alterar a quantidade passa. */
  @IsTest
  static void c02c03c05LinhaComTurma() {
    Opportunity o = criarComCurso('C02', 'PF', produto('A'));
    Id turmaA = turma(produto('A'));
    assertPassa(salvarComo('vend', new Opportunity(Id = o.Id, ESG_Turma__c = turmaA)), 'C02 massa: vincular turma A');
    Id linhaA = linhaDe(o.Id);

    Database.SaveResult rInclui;
    Database.DeleteResult rExclui;
    Database.SaveResult rQuantidade;
    Test.startTest();
    System.runAs(usuario('vend')) {
      rInclui = Database.insert(
        new OpportunityLineItem(OpportunityId = o.Id, PricebookEntryId = pbeCatalogo(produto('B')), Quantity = 1, UnitPrice = PRECO),
        false,
        AccessLevel.USER_MODE
      );
      rExclui = Database.delete(linhaA, false, AccessLevel.USER_MODE);
      rQuantidade = Database.update(new OpportunityLineItem(Id = linhaA, Quantity = 2), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    assertRecusa(rInclui, MSG_LINHA_TURMA, 'C02 incluir curso B');
    Assert.isFalse(rExclui.isSuccess(), 'C03: excluir a linha com turma é recusado.');
    Assert.isTrue(erros(rExclui.getErrors()).contains(MSG_EXCLUIR_LINHA), 'C03: mensagem do Custom Error. Obtida: ' + erros(rExclui.getErrors()));
    assertPassa(rQuantidade, 'C05 alterar quantidade da linha do mesmo curso');
    Assert.areEqual(1, [SELECT COUNT() FROM OpportunityLineItem WHERE OpportunityId = :o.Id WITH SYSTEM_MODE], 'C02/C03: continua uma linha.');
    Opportunity depois = ler(o.Id);
    Assert.areEqual(produto('A'), depois.ESG_Curso__c, 'C03: o curso permanece A.');
    Assert.areEqual(turmaA, depois.ESG_Turma__c, 'C03: o sistema não retira a turma.');
  }

  /** C04. Caminho de troca em Negociação: retirar a turma, excluir A, incluir B e vincular turma B (flow no caminho sem turma). */
  @IsTest
  static void c04CaminhoDeTroca() {
    Opportunity o = criarComCurso('C04', 'PF', produto('A'));
    Id turmaA = turma(produto('A'));
    Id turmaB = turma(produto('B'));
    assertPassa(salvarComo('vend', new Opportunity(Id = o.Id, ESG_Turma__c = turmaA)), 'C04 massa: vincular turma A');
    Id linhaA = linhaDe(o.Id);

    Database.SaveResult rRetira;
    Database.DeleteResult rExclui;
    Database.SaveResult rInclui;
    Database.SaveResult rVincula;
    Opportunity semLinha;
    Test.startTest();
    System.runAs(usuario('vend')) {
      rRetira = Database.update(new Opportunity(Id = o.Id, ESG_Turma__c = null), false, AccessLevel.USER_MODE);
      rExclui = Database.delete(linhaA, false, AccessLevel.USER_MODE);
      semLinha = ler(o.Id);
      rInclui = Database.insert(
        new OpportunityLineItem(OpportunityId = o.Id, PricebookEntryId = pbeCatalogo(produto('B')), Quantity = 1, UnitPrice = PRECO),
        false,
        AccessLevel.USER_MODE
      );
      rVincula = Database.update(new Opportunity(Id = o.Id, ESG_Turma__c = turmaB), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    assertPassa(rRetira, 'C04 retirar a turma em Negociação');
    Assert.isTrue(rExclui.isSuccess(), 'C04: excluir a linha sem turma passa: ' + erros(rExclui.getErrors()));
    Assert.isNull(semLinha.ESG_Curso__c, 'C04: sem turma, o flow limpa o curso.');
    assertPassa(rInclui, 'C04 incluir a linha do curso B');
    assertPassa(rVincula, 'C04 vincular a turma B');
    Opportunity depois = ler(o.Id);
    Assert.areEqual(produto('B'), depois.ESG_Curso__c, 'C04: curso = B.');
    Assert.areEqual(turmaB, depois.ESG_Turma__c, 'C04: turma = B.');
  }

  // ============================================================ 6-11, 14 PF (US-31)

  /** C06. PF pronta (turma Aberta, Pago com data e Pix, participante completo, alçada ok) entra em Paga; matrícula hoje, 0 dias. */
  @IsTest
  static void c06PfCaminhoFeliz() {
    Opportunity o = criarComCurso('C06', 'PF', produto('A'));
    prepararPf(o.Id, turma(produto('A')), 'Pago');

    Test.startTest();
    Database.SaveResult r = mover(o.Id, ETAPA_PAGA);
    Test.stopTest();

    assertPassa(r, 'C06 PF -> Paga');
    Opportunity depois = ler(o.Id);
    Assert.areEqual(ETAPA_PAGA, depois.StageName, 'C06: etapa Paga gravada.');
    Assert.areEqual(Date.today(), depois.ESG_Data_Matricula__c, 'C06: data da matrícula = hoje.');
    Assert.areEqual(0, depois.ESG_Dias_Ate_Matricula__c, 'C06: dias até a matrícula = 0.');
  }

  /** C06b. Fórmula Dias até a matrícula: vazia sem matrícula, dias corridos com matrícula e nunca negativa. */
  @IsTest
  static void c06bFormulaDiasAteMatricula() {
    Opportunity o = novaOpp('C06b', 'PF');
    insert as system o;
    Datetime criadaEm = ler(o.Id).CreatedDate;

    Test.startTest();
    Opportunity vazia = ler(o.Id);
    // Ajuste do admin no teste (campo somente leitura para os usuários).
    // A base da fórmula é DATEVALUE(CreatedDate), que segue o fuso do usuário em contexto: entre 21h e 24h
    // de Brasília ela difere de CreatedDate.dateGmt(). Por isso a base é lida da própria fórmula, com uma
    // matrícula distante (sempre positiva), e o teste passa em qualquer horário.
    Date referencia = criadaEm.dateGmt().addDays(30);
    update as system new Opportunity(Id = o.Id, ESG_Data_Matricula__c = referencia);
    Date criacao = referencia.addDays(-Integer.valueOf(ler(o.Id).ESG_Dias_Ate_Matricula__c));
    Assert.isTrue(
      criacao == criadaEm.date() || criacao == criadaEm.dateGmt(),
      'C06b: a base da fórmula é o dia da criação (' + criacao + ', criada em ' + criadaEm + ').'
    );
    update as system new Opportunity(Id = o.Id, ESG_Data_Matricula__c = criacao.addDays(7));
    Opportunity sete = ler(o.Id);
    update as system new Opportunity(Id = o.Id, ESG_Data_Matricula__c = criacao.addDays(-3));
    Opportunity antes = ler(o.Id);
    Test.stopTest();

    Assert.isNull(vazia.ESG_Dias_Ate_Matricula__c, 'C06b: sem matrícula, vazio.');
    Assert.areEqual(7, sete.ESG_Dias_Ate_Matricula__c, 'C06b: 7 dias corridos.');
    Assert.areEqual(0, antes.ESG_Dias_Ate_Matricula__c, 'C06b: nunca negativo.');
  }

  /** C07-C08-C11. PF sem turma, PF Aguardando pagamento e PF tentando Matrícula são recusadas com a mensagem certa. */
  @IsTest
  static void c07c08c11PfRecusas() {
    List<Opportunity> os = criarComCurso(new List<Opportunity>{ novaOpp('C07', 'PF'), novaOpp('C08', 'PF'), novaOpp('C11', 'PF') }, produto('A'), null);
    List<Id> ts = turmas(produto('A'), 60, 2);
    prepararPf(os[0].Id, null, 'Pago');
    prepararPf(os[1].Id, ts[0], 'Aguardando_Pagamento');
    prepararPf(os[2].Id, ts[1], 'Pago');

    Test.startTest();
    Database.SaveResult r07 = mover(os[0].Id, ETAPA_PAGA);
    Database.SaveResult r08 = mover(os[1].Id, ETAPA_PAGA);
    Database.SaveResult r11 = mover(os[2].Id, ETAPA_MATRICULA);
    Test.stopTest();

    assertRecusa(r07, MSG_TURMA, 'C07 PF sem turma -> Paga');
    assertRecusa(r08, MSG_PAGO, 'C08 PF Aguardando pagamento -> Paga');
    assertRecusa(r11, MSG_SO_PJ, 'C11 PF -> Matrícula Realizada');
    for (Opportunity o : os) {
      Assert.areEqual(ETAPA_NEGOCIACAO, ler(o.Id).StageName, 'C07/C08/C11: continua em Negociação.');
    }
  }

  /** C09-C10-C14. Em Paga: Estornado passa; retirar a turma e trocar o tipo para PJ são recusados. */
  @IsTest
  static void c09c10c14PfDentroDePaga() {
    Opportunity o = criarComCurso('C09', 'PF', produto('A'));
    prepararPf(o.Id, turma(produto('A')), 'Pago');
    assertPassa(mover(o.Id, ETAPA_PAGA), 'C09 massa: PF em Paga');

    Test.startTest();
    Database.SaveResult r09 = salvarComo('vend', new Opportunity(Id = o.Id, ESG_Situacao_Pagamento__c = 'Estornado'));
    Database.SaveResult r10 = salvarComo('vend', new Opportunity(Id = o.Id, ESG_Turma__c = null));
    // Boleto: forma compatível com PJ, para isolar a regra da etapa da regra de forma × tipo.
    Database.SaveResult r14 = salvarComo('vend', new Opportunity(Id = o.Id, ESG_Tipo_Cliente__c = 'PJ', ESG_Forma_Pagamento__c = 'Boleto'));
    Test.stopTest();

    assertPassa(r09, 'C09 Estornado em Paga');
    assertRecusa(r10, MSG_TURMA, 'C10 retirar a turma em Paga');
    assertRecusa(r14, MSG_SO_PF, 'C14 trocar o tipo para PJ em Paga');
    Opportunity depois = ler(o.Id);
    Assert.areEqual('Estornado', depois.ESG_Situacao_Pagamento__c, 'C09: Estornado gravado.');
    Assert.isNotNull(depois.ESG_Turma__c, 'C10: a turma continua.');
    Assert.areEqual('PF', depois.ESG_Tipo_Cliente__c, 'C14: o tipo continua PF.');
  }

  // ============================================================ 12-13 PJ (US-32)

  /** C12-C13. PJ pronta entra em Matrícula sem pagamento; PJ sem turma recusada; PJ tentando Paga recusada. */
  @IsTest
  static void c12c13Pj() {
    List<Opportunity> os = criarComCurso(new List<Opportunity>{ novaOpp('C12', 'PJ'), novaOpp('C13 sem turma', 'PJ'), novaOpp('C13 paga', 'PJ') }, produto('A'), null);
    List<Id> ts = turmas(produto('A'), 60, 2);
    prepararPj(os[0].Id, ts[0]);
    prepararPj(os[1].Id, null);
    prepararPj(os[2].Id, ts[1]);

    Test.startTest();
    Database.SaveResult r12 = mover(os[0].Id, ETAPA_MATRICULA);
    Database.SaveResult r13a = mover(os[1].Id, ETAPA_MATRICULA);
    Database.SaveResult r13b = mover(os[2].Id, ETAPA_PAGA);
    Test.stopTest();

    assertPassa(r12, 'C12 PJ -> Matrícula Realizada');
    Opportunity depois = ler(os[0].Id);
    Assert.areEqual(ETAPA_MATRICULA, depois.StageName, 'C12: etapa gravada.');
    Assert.areEqual('Aguardando_Pagamento', depois.ESG_Situacao_Pagamento__c, 'C12: pagamento não exigido.');
    Assert.areEqual(0, depois.ESG_Dias_Ate_Matricula__c, 'C12: dias até a matrícula = 0.');
    assertRecusa(r13a, MSG_TURMA, 'C13 PJ sem turma -> Matrícula');
    assertRecusa(r13b, MSG_SO_PF, 'C13 PJ -> Paga');
  }

  // ============================================================ 15 situação da turma

  /** C15. Turma vinculada que a Diretoria decide Não confirmada barra a entrada em espera; Confirmada passa. */
  @IsTest
  static void c15SituacaoDaTurma() {
    List<Opportunity> os = criarComCurso(new List<Opportunity>{ novaOpp('C15 nc', 'PF'), novaOpp('C15 conf', 'PJ') }, produto('A'), null);
    // Venda de 4 vagas válidas já em Paga: o quórum mínimo da T2 (CLICKUP-12759, 4 vagas) permite confirmar a turma.
    Opportunity quorum = criarComCurso(new List<Opportunity>{ novaOpp('C15 quórum', 'PF') }, produto('A'), null, 4)[0];
    // Início em 10 dias: a data de decisão padrão (D-10) é hoje, então a Diretoria já pode decidir.
    List<Id> ts = turmas(produto('A'), 10, 2);
    prepararPf(os[0].Id, ts[0], 'Pago');
    prepararPj(os[1].Id, ts[1]);
    prepararPf(quorum.Id, ts[1], 'Pago');
    assertPassa(mover(quorum.Id, ETAPA_PAGA), 'C15 massa: venda de 4 vagas em Paga na turma a confirmar');
    decidirTurma(ts[0], 'Não confirmada');
    decidirTurma(ts[1], 'Confirmada');

    Test.startTest();
    Database.SaveResult rNc = mover(os[0].Id, ETAPA_PAGA);
    Database.SaveResult rConf = mover(os[1].Id, ETAPA_MATRICULA);
    Test.stopTest();

    assertRecusa(rNc, MSG_TURMA_SITUACAO, 'C15 turma Não confirmada -> Paga');
    assertPassa(rConf, 'C15 turma Confirmada -> Matrícula');
  }

  // ============================================================ 16 alçada (regressão O2)

  /** C16. Desconto acima da alçada sem aprovação: a entrada em Paga é recusada pela VR da O2. */
  @IsTest
  static void c16AlcadaDesconto() {
    Opportunity o = criarComCurso(new List<Opportunity>{ novaOpp('C16', 'PF') }, produto('A'), 15)[0];
    prepararPf(o.Id, turma(produto('A')), 'Pago');

    Test.startTest();
    Database.SaveResult r = mover(o.Id, ETAPA_PAGA);
    Test.stopTest();

    assertRecusa(r, MSG_ALCADA, 'C16 desconto 15% sem aprovação -> Paga');
  }

  // ============================================================ 17-18 isolamento e exclusão

  /** C17. Opp SOL e ADV com curso e turma ESG: mudar de etapa, incluir e excluir linha não disparam regra ESG. */
  @IsTest
  static void c17IsolamentoOutrasBus() {
    Id turmaA = turma(produto('A'));
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = PREFIXO + ' Opp SOL',
      AccountId = conta(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Diagnóstico',
      Pricebook2Id = Test.getStandardPricebookId()
    );
    Opportunity adv = new Opportunity(
      RecordTypeId = rtOpp('ADV'),
      Name = PREFIXO + ' Opp ADV',
      AccountId = conta(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Aguardando Assinatura',
      Pricebook2Id = Test.getStandardPricebookId(),
      ADV_Area_Juridica__c = 'Trabalhista',
      ADV_Advogado_Responsavel__c = 'Ana Luiza'
    );
    List<Opportunity> os = new List<Opportunity>{ sol, adv };
    for (Opportunity o : os) {
      // Curso e turma ESG em Opp de outra BU: as regras ESG recusariam a troca de curso e a exclusão.
      o.ESG_Curso__c = produto('A');
      o.ESG_Turma__c = turmaA;
    }
    insert as system os;
    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>{
      new OpportunityLineItem(OpportunityId = sol.Id, PricebookEntryId = pbePadrao(produto('SOL')), Quantity = 1, UnitPrice = PRECO),
      new OpportunityLineItem(OpportunityId = adv.Id, PricebookEntryId = pbePadrao(produto('SOL')), Quantity = 1, UnitPrice = PRECO)
    };
    insert as system linhas;

    Test.startTest();
    List<Database.SaveResult> rInclui = Database.insert(
      new List<OpportunityLineItem>{
        new OpportunityLineItem(OpportunityId = sol.Id, PricebookEntryId = pbePadrao(produto('B')), Quantity = 1, UnitPrice = PRECO),
        new OpportunityLineItem(OpportunityId = adv.Id, PricebookEntryId = pbePadrao(produto('B')), Quantity = 1, UnitPrice = PRECO)
      },
      false,
      AccessLevel.SYSTEM_MODE
    );
    List<Database.DeleteResult> rExclui = Database.delete(linhas, false, AccessLevel.SYSTEM_MODE);
    List<Database.SaveResult> rEtapa = Database.update(
      new List<Opportunity>{ new Opportunity(Id = sol.Id, StageName = 'Negociação'), new Opportunity(Id = adv.Id, StageName = 'Proposta Enviada') },
      false,
      AccessLevel.SYSTEM_MODE
    );
    Test.stopTest();

    for (Integer i = 0; i < 2; i++) {
      String bu = i == 0 ? 'SOL' : 'ADV';
      assertPassa(rInclui[i], 'C17 ' + bu + ' incluir linha de outro curso');
      Assert.isTrue(rExclui[i].isSuccess(), 'C17 ' + bu + ': excluir a linha passa: ' + erros(rExclui[i].getErrors()));
      // A troca de etapa pode esbarrar em regra da própria BU; nenhuma regra ESG pode aparecer.
      assertSemRegraEsg(rEtapa[i].getErrors(), 'C17 ' + bu + ' mudar de etapa');
      System.debug(LoggingLevel.INFO, 'C17 ' + bu + ' mudar de etapa: sucesso=' + rEtapa[i].isSuccess() + ' ' + erros(rEtapa[i].getErrors()));
    }
    Assert.areEqual(turmaA, ler(sol.Id).ESG_Turma__c, 'C17: nada mexe na turma da Opp SOL.');
  }

  /** C18. Exclusão da Opp ESG com turma, pelo administrador: a regra da linha não dispara na cascata. */
  @IsTest
  static void c18ExclusaoDaOppComTurma() {
    Opportunity o = criarComCurso('C18', 'PF', produto('A'));
    assertPassa(salvarComo('vend', new Opportunity(Id = o.Id, ESG_Turma__c = turma(produto('A')))), 'C18 massa: vincular turma');

    Database.DeleteResult r;
    Test.startTest();
    System.runAs(new User(Id = UserInfo.getUserId())) {
      r = Database.delete(o.Id, false, AccessLevel.SYSTEM_MODE);
    }
    Test.stopTest();

    System.debug(LoggingLevel.INFO, 'C18 exclusão da Opp ESG com turma: sucesso=' + r.isSuccess() + ' ' + erros(r.getErrors()));
    Assert.isTrue(r.isSuccess(), 'C18: a exclusão da Opp com turma passa (a regra da linha não dispara): ' + erros(r.getErrors()));
    Assert.areEqual(0, [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH SYSTEM_MODE], 'C18: Opp excluída.');
  }

  // ============================================================ 19 volume

  private static List<Opportunity> volumePf(String sufixo, Boolean pago, Id turmaId) {
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      Opportunity o = novaOpp(sufixo + ' ' + i, 'PF');
      // Massa de volume: curso gravado direto (o caminho da linha é provado nos outros cenários).
      o.ESG_Curso__c = produto('A');
      o.ESG_Turma__c = turmaId;
      o.ESG_Forma_Pagamento__c = 'Pix';
      if (pago) {
        o.ESG_Situacao_Pagamento__c = 'Pago';
        o.ESG_Data_Pagamento__c = Date.today();
      }
      os.add(o);
    }
    insert as system os;
    return os;
  }

  /** C19a. 200 PF prontas entram em Paga num único DML. */
  @IsTest
  static void c19aVolumeProntas() {
    List<Opportunity> os = volumePf('Vol ok', true, turma(produto('A')));
    List<Opportunity> paraPaga = new List<Opportunity>();
    for (Opportunity o : os) {
      paraPaga.add(new Opportunity(Id = o.Id, StageName = ETAPA_PAGA));
    }

    Test.startTest();
    List<Database.SaveResult> rs = Database.update(paraPaga, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Integer aceitas = 0;
    for (Database.SaveResult r : rs) {
      aceitas += r.isSuccess() ? 1 : 0;
    }
    Assert.areEqual(200, aceitas, 'C19a: as 200 aceitas. Primeiro erro: ' + (rs[0].isSuccess() ? '' : erros(rs[0].getErrors())));
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND StageName = :ETAPA_PAGA AND ESG_Data_Matricula__c = TODAY WITH SYSTEM_MODE],
      'C19a: as 200 em Paga com a data da matrícula.'
    );
  }

  /** C19b. 200 PF sem Pago: todas recusadas, uma por uma, com a mensagem do pagamento. */
  @IsTest
  static void c19bVolumeSemPago() {
    List<Opportunity> os = volumePf('Vol sem pago', false, turma(produto('A')));
    List<Opportunity> paraPaga = new List<Opportunity>();
    for (Opportunity o : os) {
      paraPaga.add(new Opportunity(Id = o.Id, StageName = ETAPA_PAGA));
    }

    Test.startTest();
    List<Database.SaveResult> rs = Database.update(paraPaga, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Integer recusadas = 0;
    for (Database.SaveResult r : rs) {
      if (!r.isSuccess() && erros(r.getErrors()).contains(MSG_PAGO)) {
        recusadas++;
      }
    }
    Assert.areEqual(200, recusadas, 'C19b: as 200 recusadas com a mensagem do pagamento.');
    Assert.areEqual(0, [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND StageName = :ETAPA_PAGA WITH SYSTEM_MODE], 'C19b: nenhuma em Paga.');
  }

  // ============================================================ 20 personas

  /** C20. A Diretoria ESG avança a Opp do vendedor nas mesmas regras; o vendedor SOL não lê Dias até a matrícula. */
  @IsTest
  static void c20Personas() {
    List<Opportunity> os = criarComCurso(new List<Opportunity>{ novaOpp('C20 pronta', 'PF'), novaOpp('C20 sem pago', 'PF') }, produto('A'), null);
    List<Id> ts = turmas(produto('A'), 60, 2);
    prepararPf(os[0].Id, ts[0], 'Pago');
    prepararPf(os[1].Id, ts[1], 'Aguardando_Pagamento');

    Database.SaveResult rPronta;
    Database.SaveResult rSemPago;
    Boolean diasDiretoria;
    Boolean diasEditavelDiretoria;
    Boolean diasVendedor;
    Boolean diasSol;
    Test.startTest();
    rPronta = salvarComo('dir', new Opportunity(Id = os[0].Id, StageName = ETAPA_PAGA));
    rSemPago = salvarComo('dir', new Opportunity(Id = os[1].Id, StageName = ETAPA_PAGA));
    System.runAs(usuario('dir')) {
      diasDiretoria = Schema.SObjectType.Opportunity.fields.ESG_Dias_Ate_Matricula__c.isAccessible();
      diasEditavelDiretoria = Schema.SObjectType.Opportunity.fields.ESG_Dias_Ate_Matricula__c.isUpdateable();
    }
    System.runAs(usuario('vend')) {
      diasVendedor = Schema.SObjectType.Opportunity.fields.ESG_Dias_Ate_Matricula__c.isAccessible();
    }
    System.runAs(usuario('sol')) {
      diasSol = Schema.SObjectType.Opportunity.fields.ESG_Dias_Ate_Matricula__c.isAccessible();
    }
    Test.stopTest();

    assertPassa(rPronta, 'C20 Diretoria avança a Opp pronta do vendedor');
    assertRecusa(rSemPago, MSG_PAGO, 'C20 Diretoria sem Pago');
    Assert.isTrue(diasDiretoria, 'C20: a Diretoria ESG lê Dias até a matrícula.');
    Assert.isFalse(diasEditavelDiretoria, 'C20: Dias até a matrícula é somente leitura.');
    Assert.isTrue(diasVendedor, 'C20: o vendedor ESG lê Dias até a matrícula.');
    Assert.isFalse(diasSol, 'C20: o vendedor SOL não lê Dias até a matrícula.');
  }
}
