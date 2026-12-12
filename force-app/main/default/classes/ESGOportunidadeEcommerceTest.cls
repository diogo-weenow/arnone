/**
 * CLICKUP-12743 (US-33) — ESG Academy: registro manual das vendas concluídas no e-commerce.
 *
 * Cobre:
 *  - campos ESG_Canal_Venda__c, ESG_Venda_Assistida__c e ESG_Data_Compra__c;
 *  - VRs ESG_Ecommerce_Exige_Data_Compra, ESG_Ecommerce_Campos_So_No_Canal e ESG_Canal_Venda_So_Em_Negociacao;
 *  - flow ESG_Oportunidade_Validar_Comprovante_Ecommerce (comprovante = arquivo que não seja nota na própria Opp);
 *  - ramo E-commerce da fórmula ESG_Alcada_Desconto__c (N19/RC-15) e seus efeitos na VR de avanço e no processo
 *    de aprovação da O2, sem alterá-los;
 *  - isolamento das outras BUs, volume de 200 e acesso por persona.
 *
 * Massa própria, sem SeeAllData. A massa que precisa ENTRAR em Paga ou Matrícula já atende às regras de espera
 * (turma Aberta do mesmo curso, criada pela Diretoria com PS_Cargo_Gestor, e PF com pagamento Pago, data e forma),
 * para que, nos cenários de recusa, só o comprovante falte. A turma (fatia T1) é tratada de forma dinâmica: a classe
 * compila e roda também onde o objeto ainda não existe. O executor do teste não tem FLS nos campos de BU: a massa usa
 * "as system", as conferências usam WITH SYSTEM_MODE e o acesso por persona é provado com System.runAs + USER_MODE.
 */
@IsTest
private class ESGOportunidadeEcommerceTest {
  private static final String PREFIXO = 'T12743';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String NEGOCIACAO = 'Negociação';
  private static final String PAGA = 'Paga — Aguardando Turma';
  private static final String MATRICULA = 'Matrícula Realizada — Aguardando Turma';
  private static final String GANHO = 'Ganho';
  private static final String ECOM = 'E_commerce';
  private static final String VENDEDOR = 'Vendedor';
  private static final String CNPJ_CONTA = '73912846000125';
  private static final Decimal PRECO_CURSO = 2000;

  private static final String ALCADA_ECOM = 'E-commerce (política do site)';
  private static final String ALCADA_EXIGE = 'Exige aprovação da Diretoria';
  private static final String ALCADA_VENDEDOR = 'Vendedor';
  private static final String MSG_DATA = 'Venda do site exige a data e hora da compra, conforme o comprovante. A data não pode ser futura.';
  private static final String MSG_CAMPOS = 'Venda assistida e data da compra no site valem só para o canal E-commerce.';
  private static final String MSG_CANAL = 'O canal da venda só pode ser alterado enquanto a oportunidade está em Negociação.';
  private static final String MSG_COMPROVANTE = 'Anexe em Arquivos, na própria oportunidade, o comprovante da compra no site antes de avançar a venda do e-commerce.';
  private static final String MSG_AVANCO = 'O desconto está fora da alçada e não foi aprovado pela Diretoria Comercial.';
  private static final String MSG_ADV_CONTRATO = 'Anexe o contrato assinado';

  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheContas;
  private static Id cachePbe;
  private static Id cacheParticipante;
  private static Id cacheTurma;
  private static Id cacheCurso;
  private static Boolean cacheTurmaCarregada = false;

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      User dir = novoUsuario('dir', 'Diretoria_ESG');
      insert as system dir;
      User vend = novoUsuario('vend', 'Comercial_ESG');
      vend.ManagerId = dir.Id;
      User sol = novoUsuario('sol', 'Comercial_SOL');
      insert as system new List<User>{ vend, sol };
      Map<Id, List<String>> psPorUsuario = new Map<Id, List<String>>{
        dir.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        vend.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        sol.Id => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' }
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
      for (Id u : psPorUsuario.keySet()) {
        for (String nome : psPorUsuario.get(u)) {
          psas.add(new PermissionSetAssignment(AssigneeId = u, PermissionSetId = ps.get(nome)));
        }
      }
      insert as system psas;
    }

    // Catálogo ESG com um curso (como na O1/O2).
    Product2 curso = new Product2(
      Name = PREFIXO + ' Curso A',
      ProductCode = 'ESGA-T12743A',
      Unidade__c = 'ESG',
      Family = 'Educação & Treinamento',
      IsActive = true
    );
    insert as system curso;
    insert as system new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = curso.Id, UnitPrice = PRECO_CURSO, IsActive = true);
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    insert as system new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = curso.Id, UnitPrice = PRECO_CURSO, IsActive = true);

    Account pf = new Account(Name = PREFIXO + ' Conta PF');
    Account pj = new Account(Name = PREFIXO + ' Conta PJ', CNPJ__c = CNPJ_CONTA);
    Account assistida = new Account(Name = PREFIXO + ' Conta Assistida');
    insert as system new List<Account>{ pf, pj, assistida };
    insert as system new Contact(
      FirstName = 'Ana',
      LastName = PREFIXO + ' Participante',
      CPF__c = '52998224725',
      Email = 't12743.participante@arnone.invalid',
      MobilePhone = '11987650001',
      AccountId = pf.Id
    );

    // Turma Aberta do curso, criada pela Diretoria (PS_Cargo_Gestor), quando o objeto da T1 existe na org.
    Schema.SObjectType tipoTurma = Schema.getGlobalDescribe().get('ESG_Turma__c');
    if (tipoTurma != null) {
      SObject t = tipoTurma.newSObject();
      t.put('Name', PREFIXO + ' Turma');
      t.put('ESG_Curso__c', curso.Id);
      t.put('ESG_Data_Inicio__c', Date.today().addDays(40));
      System.runAs(usuarioPorApelido('dir')) {
        Database.SaveResult sr = Database.insert(t, false, AccessLevel.SYSTEM_MODE);
        Assert.isTrue(sr.isSuccess(), 'Massa: a Diretoria cria a turma. Erros: ' + erros(sr.getErrors()));
      }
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
      CommunityNickname = ('t12743' + apelido + unico).left(40),
      Alias = ('t43' + apelido).left(8),
      Email = 't12743.' + apelido + '@arnone.invalid',
      Username = 't12743.' + apelido + unico + '@arnone.esgo5.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuarioPorApelido(String apelido) {
    return [SELECT Id FROM User WHERE FirstName = :PREFIXO AND LastName = :('ESG ' + apelido) WITH SYSTEM_MODE LIMIT 1];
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

  private static Id conta(String apelido) {
    if (cacheContas == null) {
      cacheContas = new Map<String, Id>();
      for (Account a : [SELECT Id, Name FROM Account WHERE Name LIKE 'T12743 Conta%' WITH SYSTEM_MODE]) {
        cacheContas.put(a.Name.removeStart(PREFIXO + ' Conta ').trim(), a.Id);
      }
    }
    return cacheContas.get(apelido);
  }

  private static Id pbe() {
    if (cachePbe == null) {
      cachePbe = [
        SELECT Id
        FROM PricebookEntry
        WHERE Pricebook2.Name = :CATALOGO_ESG AND Product2.ProductCode = 'ESGA-T12743A'
        WITH SYSTEM_MODE
        LIMIT 1
      ]
      .Id;
    }
    return cachePbe;
  }

  private static Id participante() {
    if (cacheParticipante == null) {
      cacheParticipante = [SELECT Id FROM Contact WHERE LastName = 'T12743 Participante' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheParticipante;
  }

  /** Turma Aberta do curso, quando o objeto da T1 existe; senão null. */
  private static Id turma() {
    if (!cacheTurmaCarregada) {
      cacheTurmaCarregada = true;
      if (Schema.getGlobalDescribe().containsKey('ESG_Turma__c')) {
        // Busca pelo curso: a automação da T1 renomeia a turma.
        List<SObject> ts = Database.query('SELECT Id FROM ESG_Turma__c WHERE ESG_Curso__r.ProductCode = \'ESGA-T12743A\' WITH SYSTEM_MODE LIMIT 1');
        cacheTurma = ts.isEmpty() ? null : ts[0].Id;
      }
    }
    return cacheTurma;
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static DateTime agora() {
    return DateTime.now().addMinutes(-5);
  }

  /**
   * Opp ESG PF em Negociação, dona = vendedora, pronta para entrar em Paga: participante completo, pagamento Pago
   * com data e forma e turma Aberta do curso (quando existe). Canal null = não informado.
   */
  private static Opportunity oppPf(String sufixo, String canal) {
    Opportunity o = new Opportunity(
      RecordTypeId = rtOpp('ESG'),
      Name = PREFIXO + ' Opp ' + sufixo,
      AccountId = conta('PF'),
      CloseDate = Date.today().addDays(30),
      StageName = NEGOCIACAO,
      OwnerId = usuario('vend').Id,
      ESG_Tipo_Cliente__c = 'PF',
      ESG_Participante__c = participante(),
      ESG_Situacao_Pagamento__c = 'Pago',
      ESG_Data_Pagamento__c = Date.today(),
      ESG_Forma_Pagamento__c = 'Pix'
    );
    if (canal != null) {
      o.ESG_Canal_Venda__c = canal;
    }
    if (canal == ECOM) {
      o.ESG_Data_Compra__c = agora();
    }
    vincularTurma(o);
    return o;
  }

  /** Curso da negociação já informado (como a linha faria) e a turma Aberta do mesmo curso (filtro do lookup da T1). */
  private static void vincularTurma(Opportunity o) {
    if (turma() != null && Schema.SObjectType.Opportunity.fields.getMap().containsKey('esg_turma__c')) {
      o.ESG_Curso__c = curso();
      o.put('ESG_Turma__c', turma());
    }
  }

  /** A mesma Opp sem curso e turma: a vendedora (user mode) não edita o curso, que vem da linha. Para quem fica em Negociação. */
  private static Opportunity semCursoETurma(Opportunity o) {
    Opportunity c = new Opportunity();
    for (String campo : o.getPopulatedFieldsAsMap().keySet()) {
      if (campo != 'ESG_Curso__c' && campo != 'ESG_Turma__c') {
        c.put(campo, o.get(campo));
      }
    }
    return c;
  }

  private static Id curso() {
    if (cacheCurso == null) {
      cacheCurso = [SELECT Id FROM Product2 WHERE ProductCode = 'ESGA-T12743A' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheCurso;
  }

  private static OpportunityLineItem linha(Id oppId, Decimal desconto) {
    return new OpportunityLineItem(OpportunityId = oppId, PricebookEntryId = pbe(), Quantity = 1, UnitPrice = PRECO_CURSO, Discount = desconto);
  }

  /** Insere a Opp e a linha do curso com o desconto (percentual, ex.: 15 = 15%). */
  private static Opportunity criar(Opportunity o, Decimal desconto) {
    insert as system o;
    insert as system linha(o.Id, desconto);
    return o;
  }

  /** Arquivo comum (PDF) enviado na própria Oportunidade. */
  private static ContentVersion arquivo(Id oppId) {
    return new ContentVersion(
      Title = PREFIXO + ' Comprovante',
      PathOnClient = 'comprovante.pdf',
      VersionData = Blob.valueOf('comprovante da compra no site'),
      FirstPublishLocationId = oppId
    );
  }

  private static void anexarNota(Id oppId) {
    ContentNote n = new ContentNote(Title = PREFIXO + ' Nota', Content = Blob.valueOf('nota sem comprovante'));
    insert as system n;
    insert as system new ContentDocumentLink(LinkedEntityId = oppId, ContentDocumentId = n.Id, ShareType = 'V');
  }

  /** Arquivo publicado na Opp de origem e vinculado ao destino só por ContentDocumentLink. */
  private static void vincularArquivoDeOutraOpp(Id origemId, Id destinoId) {
    ContentVersion cv = arquivo(origemId);
    insert as system cv;
    Id doc = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH SYSTEM_MODE].ContentDocumentId;
    insert as system new ContentDocumentLink(LinkedEntityId = destinoId, ContentDocumentId = doc, ShareType = 'V');
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        Amount,
        AccountId,
        ESG_Canal_Venda__c,
        ESG_Venda_Assistida__c,
        ESG_Data_Compra__c,
        ESG_Desconto__c,
        ESG_Alcada_Desconto__c,
        ESG_Status_Aprovacao_Desconto__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static Database.SaveResult salvar(Opportunity o) {
    return o.Id == null ? Database.insert(o, false, AccessLevel.SYSTEM_MODE) : Database.update(o, false, AccessLevel.SYSTEM_MODE);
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

  private static void assertSemComprovante(Database.SaveResult sr, String cenario) {
    Assert.isFalse(erros(sr.getErrors()).contains(MSG_COMPROVANTE), cenario + ': o comprovante não pode ser exigido. Erros: ' + erros(sr.getErrors()));
  }

  private static Integer aceitas(List<Database.SaveResult> rs) {
    Integer n = 0;
    for (Database.SaveResult r : rs) {
      n += r.isSuccess() ? 1 : 0;
    }
    return n;
  }

  private static String primeiroErro(List<Database.SaveResult> rs) {
    for (Database.SaveResult r : rs) {
      if (!r.isSuccess()) {
        return erros(r.getErrors());
      }
    }
    return '';
  }

  // ============================================================ T01 registro (CA01)

  /** T01. A vendedora registra a venda do site em Negociação com a data da compra: salva; sem data ou com data futura: recusada. */
  @IsTest
  static void t01RegistroDaVendaDoSite() {
    Opportunity ok = semCursoETurma(oppPf('T01 ok', ECOM));
    Opportunity semData = semCursoETurma(oppPf('T01 sem data', ECOM));
    semData.ESG_Data_Compra__c = null;
    Opportunity futura = semCursoETurma(oppPf('T01 futura', ECOM));
    futura.ESG_Data_Compra__c = DateTime.now().addDays(1);

    Database.SaveResult rOk;
    Database.SaveResult rSemData;
    Database.SaveResult rFutura;
    Test.startTest();
    System.runAs(usuario('vend')) {
      rOk = Database.insert(ok, false, AccessLevel.USER_MODE);
      rSemData = Database.insert(semData, false, AccessLevel.USER_MODE);
      rFutura = Database.insert(futura, false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    assertPassa(rOk, 'T01 com data de agora');
    assertRecusa(rSemData, MSG_DATA, 'T01 sem data');
    assertRecusa(rFutura, MSG_DATA, 'T01 data de amanhã');
    Opportunity d = ler(ok.Id);
    Assert.areEqual(ECOM, d.ESG_Canal_Venda__c, 'T01: canal E-commerce gravado.');
    Assert.areEqual(NEGOCIACAO, d.StageName, 'T01: a venda nasce em Negociação.');
  }

  // ============================================================ T02 padrão do canal

  /** T02. Opp ESG sem canal informado (omitido e nulo explícito): o valor gravado é registrado; a alçada com 15% sem campanha é Exige. */
  @IsTest
  static void t02CanalPadrao() {
    Opportunity omitido = oppPf('T02 omitido', null);
    Opportunity nulo = oppPf('T02 nulo', null);
    nulo.put('ESG_Canal_Venda__c', null);

    Test.startTest();
    criar(omitido, 15);
    criar(nulo, 15);
    Test.stopTest();

    Opportunity a = ler(omitido.Id);
    Opportunity b = ler(nulo.Id);
    System.debug(LoggingLevel.ERROR, 'T02 canal gravado: omitido=' + a.ESG_Canal_Venda__c + ' | nulo explícito=' + b.ESG_Canal_Venda__c);
    Assert.areEqual(ALCADA_EXIGE, a.ESG_Alcada_Desconto__c, 'T02: canal omitido (' + a.ESG_Canal_Venda__c + ') com 15% exige aprovação.');
    Assert.areEqual(ALCADA_EXIGE, b.ESG_Alcada_Desconto__c, 'T02: canal nulo (' + b.ESG_Canal_Venda__c + ') com 15% exige aprovação.');
  }

  // ============================================================ T03 campos fora do canal

  /** T03. Venda assistida ou data da compra com canal Vendedor: recusadas. */
  @IsTest
  static void t03CamposSoNoCanal() {
    Opportunity assistida = oppPf('T03 assistida', VENDEDOR);
    assistida.ESG_Venda_Assistida__c = true;
    Opportunity comData = oppPf('T03 data', VENDEDOR);
    comData.ESG_Data_Compra__c = agora();

    Test.startTest();
    Database.SaveResult r1 = salvar(assistida);
    Database.SaveResult r2 = salvar(comData);
    Test.stopTest();

    assertRecusa(r1, MSG_CAMPOS, 'T03 assistida com canal Vendedor');
    assertRecusa(r2, MSG_CAMPOS, 'T03 data da compra com canal Vendedor');
  }

  // ============================================================ T04 venda assistida (CA02)

  /** T04. Negociação existente da vendedora vira venda assistida do site e entra em Paga: sem segunda Opp e sem mudar o valor. */
  @IsTest
  static void t04VendaAssistida() {
    Opportunity o = oppPf('T04', VENDEDOR);
    o.AccountId = conta('Assistida');
    criar(o, 0);
    insert as system arquivo(o.Id);
    Integer antes = [SELECT COUNT() FROM Opportunity WHERE AccountId = :conta('Assistida') WITH SYSTEM_MODE];
    Decimal valorAntes = ler(o.Id).Amount;

    Test.startTest();
    Database.SaveResult r = salvar(
      new Opportunity(Id = o.Id, ESG_Canal_Venda__c = ECOM, ESG_Venda_Assistida__c = true, ESG_Data_Compra__c = agora(), StageName = PAGA)
    );
    Test.stopTest();

    assertPassa(r, 'T04 assistida em Paga');
    Opportunity d = ler(o.Id);
    Assert.areEqual(PAGA, d.StageName, 'T04: em Paga.');
    Assert.isTrue(d.ESG_Venda_Assistida__c, 'T04: venda assistida marcada.');
    Assert.areEqual(1, antes, 'T04: a conta tinha uma negociação.');
    Assert.areEqual(1, [SELECT COUNT() FROM Opportunity WHERE AccountId = :conta('Assistida') WITH SYSTEM_MODE], 'T04: nenhuma segunda Oportunidade.');
    Assert.areEqual(valorAntes, d.Amount, 'T04: o valor não muda.');
  }

  // ============================================================ T05 comprovante

  /**
   * T05. (i) sem arquivo: recusada; (ii) só nota: recusada; (iii) arquivo enviado na Opp: passa; (iv) arquivo de outra
   * Opp só vinculado: passa; (v) criar já em Paga: recusada; (vii) canal Vendedor sem arquivo: sem exigência.
   */
  @IsTest
  static void t05Comprovante() {
    Opportunity semArquivo = oppPf('T05 sem arquivo', ECOM);
    Opportunity soNota = oppPf('T05 nota', ECOM);
    Opportunity comArquivo = oppPf('T05 arquivo', ECOM);
    Opportunity vinculado = oppPf('T05 vinculado', ECOM);
    Opportunity origem = oppPf('T05 origem', VENDEDOR);
    Opportunity vendedor = oppPf('T05 vendedor', VENDEDOR);
    insert as system new List<Opportunity>{ semArquivo, soNota, comArquivo, vinculado, origem, vendedor };
    anexarNota(soNota.Id);
    insert as system arquivo(comArquivo.Id);
    vincularArquivoDeOutraOpp(origem.Id, vinculado.Id);
    Opportunity criadaPaga = oppPf('T05 criada em Paga', ECOM);
    criadaPaga.StageName = PAGA;

    Test.startTest();
    Database.SaveResult r1 = salvar(new Opportunity(Id = semArquivo.Id, StageName = PAGA));
    Database.SaveResult r2 = salvar(new Opportunity(Id = soNota.Id, StageName = PAGA));
    Database.SaveResult r3 = salvar(new Opportunity(Id = comArquivo.Id, StageName = PAGA));
    Database.SaveResult r4 = salvar(new Opportunity(Id = vinculado.Id, StageName = PAGA));
    Database.SaveResult r5 = salvar(criadaPaga);
    Database.SaveResult r7 = salvar(new Opportunity(Id = vendedor.Id, StageName = PAGA));
    Test.stopTest();

    assertRecusa(r1, MSG_COMPROVANTE, 'T05 (i) sem arquivo');
    assertRecusa(r2, MSG_COMPROVANTE, 'T05 (ii) só nota');
    assertPassa(r3, 'T05 (iii) arquivo enviado na Opp');
    assertPassa(r4, 'T05 (iv) arquivo de outra Opp só vinculado');
    assertRecusa(r5, MSG_COMPROVANTE, 'T05 (v) criada já em Paga');
    assertSemComprovante(r7, 'T05 (vii) canal Vendedor');
    assertPassa(r7, 'T05 (vii) canal Vendedor sem arquivo');
  }

  /** T05 (vi). Paga -> Ganho com o comprovante apagado depois: o flow não entra e não exige comprovante (risco aceito). */
  @IsTest
  static void t05viArquivoApagadoDepois() {
    Opportunity o = oppPf('T05vi', ECOM);
    insert as system o;
    ContentVersion cv = arquivo(o.Id);
    insert as system cv;
    update as system new Opportunity(Id = o.Id, StageName = PAGA);
    delete as system [SELECT Id FROM ContentDocument WHERE Id IN (SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id) WITH SYSTEM_MODE];

    Test.startTest();
    Database.SaveResult r = salvar(new Opportunity(Id = o.Id, StageName = GANHO));
    Test.stopTest();

    assertSemComprovante(r, 'T05 (vi) Paga -> Ganho sem arquivo');
  }

  // ============================================================ T06 canal fixo

  /** T06. O canal só muda em Negociação (inclusive na gravação que a tira de lá); fora dela, recusado também para o admin. */
  @IsTest
  static void t06CanalFixo() {
    Opportunity ecomPaga = oppPf('T06 site paga', ECOM);
    Opportunity vendPaga = oppPf('T06 vend paga', VENDEDOR);
    Opportunity negociacao = oppPf('T06 negociação', VENDEDOR);
    Opportunity mesmaGravacao = oppPf('T06 mesma gravação', VENDEDOR);
    insert as system new List<Opportunity>{ ecomPaga, vendPaga, negociacao, mesmaGravacao };
    // vendPaga também tem arquivo: sem ele, o flow do comprovante (before-save) recusa a troca antes da VR do canal.
    insert as system new List<ContentVersion>{ arquivo(ecomPaga.Id), arquivo(vendPaga.Id), arquivo(mesmaGravacao.Id) };
    update as system new List<Opportunity>{ new Opportunity(Id = ecomPaga.Id, StageName = PAGA), new Opportunity(Id = vendPaga.Id, StageName = PAGA) };

    Database.SaveResult rVendedora;
    Test.startTest();
    System.runAs(usuario('vend')) {
      rVendedora = Database.update(
        new Opportunity(Id = ecomPaga.Id, ESG_Canal_Venda__c = VENDEDOR, ESG_Data_Compra__c = null),
        false,
        AccessLevel.USER_MODE
      );
    }
    Database.SaveResult rAdmin = salvar(new Opportunity(Id = ecomPaga.Id, ESG_Canal_Venda__c = VENDEDOR, ESG_Data_Compra__c = null));
    Database.SaveResult rVendParaEcom = salvar(new Opportunity(Id = vendPaga.Id, ESG_Canal_Venda__c = ECOM, ESG_Data_Compra__c = agora()));
    Database.SaveResult rIda = salvar(new Opportunity(Id = negociacao.Id, ESG_Canal_Venda__c = ECOM, ESG_Data_Compra__c = agora()));
    Database.SaveResult rVolta = salvar(new Opportunity(Id = negociacao.Id, ESG_Canal_Venda__c = VENDEDOR, ESG_Data_Compra__c = null));
    Database.SaveResult rMesma = salvar(
      new Opportunity(Id = mesmaGravacao.Id, ESG_Canal_Venda__c = ECOM, ESG_Data_Compra__c = agora(), StageName = PAGA)
    );
    Test.stopTest();

    assertRecusa(rVendedora, MSG_CANAL, 'T06 vendedora: E-commerce -> Vendedor em Paga');
    assertRecusa(rAdmin, MSG_CANAL, 'T06 admin: E-commerce -> Vendedor em Paga');
    assertRecusa(rVendParaEcom, MSG_CANAL, 'T06 Vendedor -> E-commerce em Paga');
    assertPassa(rIda, 'T06 Negociação: Vendedor -> E-commerce');
    assertPassa(rVolta, 'T06 Negociação: E-commerce -> Vendedor');
    assertPassa(rMesma, 'T06 mesma gravação: Negociação -> Paga com troca para E-commerce e arquivo');
    Assert.areEqual(ECOM, ler(ecomPaga.Id).ESG_Canal_Venda__c, 'T06: o canal em Paga não mudou.');
  }

  // ============================================================ T07 alçada (N19)

  /** T07. E-commerce fica fora da alçada: avança sem aprovação e o processo não aceita o envio; voltar a Vendedor restaura a alçada. */
  @IsTest
  static void t07AlcadaEcommerce() {
    Opportunity envio = criar(oppPf('T07 envio', ECOM), 30);
    Opportunity avanco = criar(oppPf('T07 avanço', ECOM), 30);
    Opportunity dez = criar(oppPf('T07 dez', VENDEDOR), 10);
    insert as system arquivo(avanco.Id);
    String alcadaEcom = ler(envio.Id).ESG_Alcada_Desconto__c;

    Test.startTest();
    Exception erroEnvio;
    try {
      Approval.ProcessSubmitRequest req = new Approval.ProcessSubmitRequest();
      req.setObjectId(envio.Id);
      req.setSubmitterId(usuario('vend').Id);
      System.runAs(usuario('vend')) {
        Approval.process(req);
      }
    } catch (Exception e) {
      erroEnvio = e;
    }
    Database.SaveResult rAvanco = salvar(new Opportunity(Id = avanco.Id, StageName = PAGA));
    Database.SaveResult rVolta = salvar(new Opportunity(Id = envio.Id, ESG_Canal_Venda__c = VENDEDOR, ESG_Data_Compra__c = null));
    Test.stopTest();

    Assert.areEqual(ALCADA_ECOM, alcadaEcom, 'T07: E-commerce com 30% sem campanha fica na política do site.');
    Assert.isNotNull(erroEnvio, 'T07: o processo de aprovação não aceita o envio da venda do site.');
    Assert.areEqual(0, [SELECT COUNT() FROM ProcessInstance WHERE TargetObjectId = :envio.Id WITH SYSTEM_MODE], 'T07: nenhum processo aberto.');
    assertPassa(rAvanco, 'T07 E-commerce 30% avança para Paga sem aprovação');
    Assert.isFalse(erros(rAvanco.getErrors()).contains(MSG_AVANCO), 'T07: a VR de avanço não bloqueia.');
    assertPassa(rVolta, 'T07 volta para Vendedor em Negociação');
    Assert.areEqual(ALCADA_EXIGE, ler(envio.Id).ESG_Alcada_Desconto__c, 'T07: de volta a Vendedor, 30% exige aprovação.');
    Assert.areEqual(ALCADA_VENDEDOR, ler(dez.Id).ESG_Alcada_Desconto__c, 'T07: 10% com canal Vendedor fica com a vendedora.');
  }

  // ============================================================ T08 quórum

  /** T08. A venda do site continua com o desconto preenchido (base do corte de 20% da T2). */
  @IsTest
  static void t08DescontoParaQuorum() {
    Test.startTest();
    Opportunity o = criar(oppPf('T08', ECOM), 25);
    Test.stopTest();

    // Em Apex/SOQL o percentual chega como 25 (o 0,25 do handoff é a fração mostrada como 25%).
    Assert.areEqual(25, ler(o.Id).ESG_Desconto__c, 'T08: ESG_Desconto__c = 25% na venda E-commerce.');
    Assert.areEqual(ALCADA_ECOM, ler(o.Id).ESG_Alcada_Desconto__c, 'T08: alçada da política do site.');
  }

  // ============================================================ T09 PJ do site

  /** T09. PJ do site: um único arquivo atende ao compromisso (O3) e ao comprovante (O5) e a Opp entra em Matrícula. */
  @IsTest
  static void t09PjDoSite() {
    Opportunity o = oppPf('T09 PJ', ECOM);
    o.AccountId = conta('PJ');
    o.ESG_Tipo_Cliente__c = 'PJ';
    o.ESG_Participante__c = null;
    o.ESG_Situacao_Pagamento__c = null;
    o.ESG_Data_Pagamento__c = null;
    o.ESG_Forma_Pagamento__c = null;
    insert as system o;
    insert as system arquivo(o.Id);

    Test.startTest();
    Database.SaveResult r = salvar(
      new Opportunity(Id = o.Id, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today(), StageName = MATRICULA)
    );
    Test.stopTest();

    assertPassa(r, 'T09 PJ do site em Matrícula Realizada');
    Assert.areEqual(MATRICULA, ler(o.Id).StageName, 'T09: em Matrícula Realizada.');
    Assert.areEqual(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :o.Id WITH SYSTEM_MODE], 'T09: um único arquivo.');
  }

  // ============================================================ T10 isolamento

  /** T10. SOL, SCO e ADV com assistida e data da compra (sem canal) e mudança de etapa sem arquivo: nenhuma VR ou flow ESG dispara; o contrato ADV segue exigido. */
  @IsTest
  static void t10IsolamentoOutrasBus() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = PREFIXO + ' Opp SOL',
      AccountId = conta('PJ'),
      CloseDate = Date.today().addDays(30),
      StageName = 'Diagnóstico'
    );
    Opportunity sco = new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = PREFIXO + ' Opp SCO',
      AccountId = conta('PJ'),
      CloseDate = Date.today().addDays(30),
      StageName = 'Oportunidade'
    );
    Opportunity adv = new Opportunity(
      RecordTypeId = rtOpp('ADV'),
      Name = PREFIXO + ' Opp ADV',
      AccountId = conta('PJ'),
      CloseDate = Date.today().addDays(30),
      StageName = 'Aguardando Assinatura',
      ADV_Area_Juridica__c = 'Trabalhista',
      ADV_Advogado_Responsavel__c = 'Ana Luiza'
    );
    List<Opportunity> os = new List<Opportunity>{ sol, sco, adv };
    for (Opportunity o : os) {
      // Dados que as regras ESG recusariam: venda assistida e data da compra futura sem canal E-commerce.
      o.ESG_Venda_Assistida__c = true;
      o.ESG_Data_Compra__c = DateTime.now().addDays(3);
    }
    List<Database.SaveResult> rIns = Database.insert(os, false, AccessLevel.SYSTEM_MODE);
    for (Opportunity o : os) {
      if (o.Id != null) {
        anexarNota(o.Id);
      }
    }

    Test.startTest();
    // Mudança de etapa sem arquivo e nova data da compra fora do canal: nada disso é regra fora da ESG.
    List<Database.SaveResult> rUpd = Database.update(
      new List<Opportunity>{
        new Opportunity(Id = sol.Id, StageName = 'Negociação', ESG_Data_Compra__c = DateTime.now().addDays(4)),
        new Opportunity(Id = sco.Id, StageName = 'Proposta em Emissão', ESG_Data_Compra__c = DateTime.now().addDays(4))
      },
      false,
      AccessLevel.SYSTEM_MODE
    );
    Database.SaveResult rGanho = salvar(new Opportunity(Id = adv.Id, StageName = 'Ganho', ADV_Data_Assinatura__c = Date.today()));
    Test.stopTest();

    assertPassa(rIns[0], 'T10 SOL insert');
    assertPassa(rIns[1], 'T10 SCO insert');
    assertPassa(rIns[2], 'T10 ADV insert');
    List<String> msgsEsg = new List<String>{ MSG_DATA, MSG_CAMPOS, MSG_CANAL, MSG_COMPROVANTE };
    List<Database.SaveResult> todos = new List<Database.SaveResult>{ rUpd[0], rUpd[1], rGanho };
    for (Database.SaveResult r : todos) {
      for (String m : msgsEsg) {
        Assert.isFalse(erros(r.getErrors()).contains(m), 'T10: regra ESG disparou fora da ESG: ' + erros(r.getErrors()));
      }
    }
    assertRecusa(rGanho, MSG_ADV_CONTRATO, 'T10 ADV Ganho sem contrato (só nota)');
  }

  // ============================================================ T11 volume

  /** T11a. 200 vendas do site com arquivo entram em Paga num único update; o flow consulta no máximo 3 vezes pelo lote. */
  @IsTest
  static void t11aVolumeEntradaEmPaga() {
    List<Opportunity> vendasSite = new List<Opportunity>();
    List<Opportunity> controle = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      vendasSite.add(oppPf('VolE ' + i, ECOM));
      controle.add(oppPf('VolV ' + i, VENDEDOR));
    }
    insert as system vendasSite;
    insert as system controle;
    List<ContentVersion> cvs = new List<ContentVersion>();
    for (Opportunity o : vendasSite) {
      cvs.add(arquivo(o.Id));
    }
    insert as system cvs;
    List<Opportunity> moverE = new List<Opportunity>();
    List<Opportunity> moverV = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      moverE.add(new Opportunity(Id = vendasSite[i].Id, StageName = PAGA));
      moverV.add(new Opportunity(Id = controle[i].Id, StageName = PAGA));
    }

    Test.startTest();
    // Linha de base: o mesmo movimento com canal Vendedor (o flow do comprovante não entra).
    Integer q0 = Limits.getQueries();
    List<Database.SaveResult> rV = Database.update(moverV, false, AccessLevel.SYSTEM_MODE);
    Integer consultasBase = Limits.getQueries() - q0;
    Integer q1 = Limits.getQueries();
    List<Database.SaveResult> rE = Database.update(moverE, false, AccessLevel.SYSTEM_MODE);
    Integer consultasEcom = Limits.getQueries() - q1;
    Test.stopTest();

    Assert.areEqual(200, aceitas(rV), 'T11a: linha de base aceita. Primeiro erro: ' + primeiroErro(rV));
    Assert.areEqual(200, aceitas(rE), 'T11a: as 200 vendas do site aceitas. Primeiro erro: ' + primeiroErro(rE));
    Integer doFlow = consultasEcom - consultasBase;
    System.debug(LoggingLevel.ERROR, 'T11a consultas: base=' + consultasBase + ', e-commerce=' + consultasEcom + ', do flow=' + doFlow);
    Assert.isTrue(doFlow <= 3, 'T11a: o flow consulta no máximo 3 vezes pelo lote. Base=' + consultasBase + ', e-commerce=' + consultasEcom);
  }

  /** T11b. 200 vendas do site em Paga vão para Ganho: o flow não entra (0 consultas a mais que a linha de base). */
  @IsTest
  static void t11bVolumePagaParaGanho() {
    List<Opportunity> vendasSite = new List<Opportunity>();
    List<Opportunity> controle = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      vendasSite.add(oppPf('VolE ' + i, ECOM));
      controle.add(oppPf('VolV ' + i, VENDEDOR));
    }
    insert as system vendasSite;
    insert as system controle;
    List<ContentVersion> cvs = new List<ContentVersion>();
    List<Opportunity> paraPagaE = new List<Opportunity>();
    List<Opportunity> paraPagaV = new List<Opportunity>();
    List<Opportunity> ganhoE = new List<Opportunity>();
    List<Opportunity> ganhoV = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      cvs.add(arquivo(vendasSite[i].Id));
      paraPagaE.add(new Opportunity(Id = vendasSite[i].Id, StageName = PAGA));
      paraPagaV.add(new Opportunity(Id = controle[i].Id, StageName = PAGA));
      ganhoE.add(new Opportunity(Id = vendasSite[i].Id, StageName = GANHO));
      ganhoV.add(new Opportunity(Id = controle[i].Id, StageName = GANHO));
    }
    insert as system cvs;

    Test.startTest();
    // As duas massas entram em Paga no contexto novo (a massa inteira num só contexto estoura os limites dos flows).
    update as system paraPagaE;
    update as system paraPagaV;
    Integer q0 = Limits.getQueries();
    List<Database.SaveResult> rV = Database.update(ganhoV, false, AccessLevel.SYSTEM_MODE);
    Integer consultasBase = Limits.getQueries() - q0;
    Integer q1 = Limits.getQueries();
    List<Database.SaveResult> rE = Database.update(ganhoE, false, AccessLevel.SYSTEM_MODE);
    Integer consultasEcom = Limits.getQueries() - q1;
    Test.stopTest();

    System.debug(LoggingLevel.ERROR, 'T11b consultas: base=' + consultasBase + ', e-commerce=' + consultasEcom + '; aceitas E=' + aceitas(rE) + ' V=' + aceitas(rV));
    for (Database.SaveResult r : rE) {
      assertSemComprovante(r, 'T11b Paga -> Ganho');
    }
    Assert.areEqual(aceitas(rV), aceitas(rE), 'T11b: o canal não muda o resultado de Paga -> Ganho. Primeiro erro: ' + primeiroErro(rE));
    Assert.areEqual(consultasBase, consultasEcom, 'T11b: o flow do comprovante não consulta em Paga -> Ganho.');
  }

  // ============================================================ T12 personas (CA03)

  /** T12. Vendedora e Diretoria ESG editam canal, assistida e data; o vendedor SOL não acessa os campos nem vê a Opp ESG. */
  @IsTest
  static void t12Personas() {
    Opportunity o = oppPf('T12', VENDEDOR);
    insert as system o;

    Database.SaveResult rVend;
    Database.SaveResult rDir;
    Integer vistasSol;
    Boolean canalVisivelSol;
    Test.startTest();
    System.runAs(usuario('vend')) {
      rVend = Database.update(
        new Opportunity(Id = o.Id, ESG_Canal_Venda__c = ECOM, ESG_Venda_Assistida__c = true, ESG_Data_Compra__c = agora()),
        false,
        AccessLevel.USER_MODE
      );
    }
    System.runAs(usuario('dir')) {
      rDir = Database.update(
        new Opportunity(Id = o.Id, ESG_Canal_Venda__c = VENDEDOR, ESG_Venda_Assistida__c = false, ESG_Data_Compra__c = null),
        false,
        AccessLevel.USER_MODE
      );
    }
    System.runAs(usuario('sol')) {
      vistasSol = [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      canalVisivelSol = Schema.SObjectType.Opportunity.fields.ESG_Canal_Venda__c.isAccessible();
    }
    Test.stopTest();

    assertPassa(rVend, 'T12 vendedora edita canal, assistida e data');
    assertPassa(rDir, 'T12 Diretoria edita os mesmos campos na Opp da vendedora');
    Assert.areEqual(VENDEDOR, ler(o.Id).ESG_Canal_Venda__c, 'T12: a edição da Diretoria gravou.');
    Assert.isFalse(canalVisivelSol, 'T12: ESG_Canal_Venda__c não é acessível ao vendedor SOL.');
    Assert.areEqual(0, vistasSol, 'T12: o vendedor SOL não vê a Opp ESG.');
  }
}
