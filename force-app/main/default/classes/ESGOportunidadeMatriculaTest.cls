/**
 * CLICKUP-12736 (US-26 forma de pagamento por tipo), CLICKUP-12737 (US-27 matrícula PF),
 * CLICKUP-12738 (US-28 matrícula PJ) e CLICKUP-12740 (US-30 situação de pagamento) — ESG Academy.
 *
 * Cobre:
 *  - VRs ESG_Forma_Pagamento_Por_Tipo, ESG_Pago_Exige_Data_E_Forma, ESG_Data_Pagamento_Coerente,
 *    ESG_Boleto_Emitido_So_Empresa, ESG_Compromisso_So_Empresa, ESG_Compromisso_Exige_Data,
 *    ESG_Paga_Exige_Dados_Participante e ESG_Matricula_PJ_Exige_Compromisso;
 *  - flow ESG_Oportunidade_Antes_Salvar (situação padrão, participante = contato principal,
 *    data da matrícula gravada uma única vez);
 *  - flow ESG_Oportunidade_Validar_Compromisso (compromisso exige arquivo que não seja nota);
 *  - isolamento das outras BUs (SOL, SCO, ADV), volume de 200 registros e acesso por persona.
 *
 * Massa própria (sem SeeAllData). O executor do teste não tem FLS nos campos de BU: a massa usa
 * "as system" e as conferências usam WITH SYSTEM_MODE; o acesso por persona é provado com
 * System.runAs + "as user" / USER_MODE (API 67).
 */
@IsTest
private class ESGOportunidadeMatriculaTest {
  private static final String PREFIXO = 'T12736';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String PAGA = 'Paga — Aguardando Turma';
  private static final String MATRICULA = 'Matrícula Realizada — Aguardando Turma';
  private static final String NEGOCIACAO = 'Negociação';
  private static final String CNPJ_CONTA = '73912846000125';

  private static final String MSG_FORMA = 'Pessoa física paga por Pix ou cartão; empresa paga por boleto. Informe o tipo de cliente antes da forma de pagamento.';
  private static final String MSG_PAGO = 'Para registrar o pagamento como Pago ou Estornado, informe a data do pagamento e a forma de pagamento.';
  private static final String MSG_DATA_PAGTO = 'A data do pagamento só é informada com a situação Pago ou Estornado e não pode ser futura.';
  private static final String MSG_BOLETO = 'Boleto emitido vale só para empresa.';
  private static final String MSG_COMPR_PJ = 'Compromisso de compra formalizado vale só para empresa.';
  private static final String MSG_COMPR_DATA = 'Informe a data do aceite junto com o compromisso formalizado; a data não pode ser futura.';
  private static final String MSG_PAGA = 'Para registrar a venda como paga, informe o participante e complete no cadastro dele nome, sobrenome, CPF, e-mail e celular.';
  private static final String MSG_MATRICULA = 'Para registrar a matrícula da empresa, a conta precisa ter CNPJ e o compromisso de compra precisa estar formalizado (aceite, data e documento anexado).';
  private static final String MSG_ARQUIVO = 'Anexe em Arquivos, na própria oportunidade, o documento de aceite da empresa (pedido de compra ou e-mail) antes de marcar o compromisso como formalizado.';
  private static final String MSG_ADV_CONTRATO = 'Anexe o contrato assinado';

  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheContas;
  private static Map<String, Id> cacheContatos;
  private static Id cacheCurso;
  private static Id cacheTurma;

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

    // Catálogo ESG, como na O1: a Opp ESG nasce com ele (flow ESG_Oportunidade_Lista_Preco_Padrao).
    insert as system new Pricebook2(Name = CATALOGO_ESG, IsActive = true);

    // Massa O4 (CLICKUP-12739): curso ESG ativo para a turma das etapas de espera.
    insert as system new Product2(Name = PREFIXO + ' Curso', ProductCode = PREFIXO + '-CURSO', Unidade__c = 'ESG', IsActive = true);

    Account comCnpj = new Account(Name = PREFIXO + ' Conta PJ', CNPJ__c = CNPJ_CONTA);
    Account semCnpj = new Account(Name = PREFIXO + ' Conta sem CNPJ');
    insert as system new List<Account>{ comCnpj, semCnpj };

    // Participantes: um completo e um sem cada dado exigido para entrar em Paga.
    insert as system new List<Contact>{
      contato('Completo', 'Ana', '52998224725', true, true, comCnpj.Id),
      contato('Completo2', 'Bia', '11144477735', true, true, comCnpj.Id),
      contato('SemCpf', 'Caio', null, true, true, comCnpj.Id),
      contato('SemEmail', 'Davi', '39053344705', false, true, comCnpj.Id),
      contato('SemCelular', 'Eva', '71428793860', true, false, comCnpj.Id),
      contato('SemNome', null, '87748248800', true, true, comCnpj.Id)
    };
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12736' + apelido + unico).left(40),
      Alias = ('t36' + apelido).left(8),
      Email = 't12736.' + apelido + '@arnone.invalid',
      Username = 't12736.' + apelido + unico + '@arnone.esgo3.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static Contact contato(String apelido, String nome, String cpf, Boolean comEmail, Boolean comCelular, Id contaId) {
    return new Contact(
      FirstName = nome,
      LastName = PREFIXO + ' ' + apelido,
      CPF__c = cpf,
      Email = comEmail ? 't12736.' + apelido.toLowerCase() + '@arnone.invalid' : null,
      MobilePhone = comCelular ? '1198765' + String.valueOf(Math.abs(apelido.hashCode())).left(4).leftPad(4, '0') : null,
      AccountId = contaId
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

  private static Id conta(String apelido) {
    if (cacheContas == null) {
      cacheContas = new Map<String, Id>();
      for (Account a : [SELECT Id, Name FROM Account WHERE Name LIKE 'T12736 Conta%' WITH SYSTEM_MODE]) {
        cacheContas.put(a.Name.removeStart(PREFIXO + ' Conta').trim(), a.Id);
      }
    }
    return cacheContas.get(apelido);
  }

  private static Id contaPj() {
    return conta('PJ');
  }

  private static Id contaSemCnpj() {
    return conta('sem CNPJ');
  }

  private static Id participante(String apelido) {
    if (cacheContatos == null) {
      cacheContatos = new Map<String, Id>();
      for (Contact c : [SELECT Id, LastName FROM Contact WHERE LastName LIKE 'T12736 %' WITH SYSTEM_MODE]) {
        cacheContatos.put(c.LastName.removeStart(PREFIXO + ' '), c.Id);
      }
    }
    return cacheContatos.get(apelido);
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Opportunity novaOpp(String rt, String etapa, String sufixo, Id contaId) {
    return new Opportunity(
      RecordTypeId = rtOpp(rt),
      Name = PREFIXO + ' Opp ' + rt + ' ' + sufixo,
      AccountId = contaId,
      CloseDate = Date.today().addDays(30),
      StageName = etapa
    );
  }

  private static Opportunity oppPf(String sufixo) {
    Opportunity o = novaOpp('ESG', NEGOCIACAO, sufixo, contaPj());
    o.ESG_Tipo_Cliente__c = 'PF';
    return o;
  }

  private static Opportunity oppPj(String sufixo) {
    Opportunity o = novaOpp('ESG', NEGOCIACAO, sufixo, contaPj());
    o.ESG_Tipo_Cliente__c = 'PJ';
    return o;
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        ContactId,
        ESG_Tipo_Cliente__c,
        ESG_Forma_Pagamento__c,
        ESG_Situacao_Pagamento__c,
        ESG_Data_Pagamento__c,
        ESG_Participante__c,
        ESG_Compromisso_Formalizado__c,
        ESG_Data_Compromisso__c,
        ESG_Data_Matricula__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  /** Arquivo comum (PDF) vinculado à Oportunidade pela primeira publicação. */
  private static ContentVersion arquivo(Id oppId) {
    return new ContentVersion(
      Title = PREFIXO + ' Aceite',
      PathOnClient = 'aceite.pdf',
      VersionData = Blob.valueOf('aceite da empresa'),
      FirstPublishLocationId = oppId
    );
  }

  private static Id anexarNota(Id oppId) {
    ContentNote n = new ContentNote(Title = PREFIXO + ' Nota', Content = Blob.valueOf('nota sem documento'));
    insert as system n;
    insert as system new ContentDocumentLink(LinkedEntityId = oppId, ContentDocumentId = n.Id, ShareType = 'V');
    return n.Id;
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

  private static Id cursoId() {
    if (cacheCurso == null) {
      cacheCurso = [SELECT Id FROM Product2 WHERE ProductCode = :(PREFIXO + '-CURSO') WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheCurso;
  }

  /**
   * Massa O4 (CLICKUP-12739): turma Aberta do curso da massa, criada pela Diretoria ESG (PS_Cargo_Gestor),
   * como em ESGTurmaDecisaoTest. Chamar fora de runAs e antes de Test.startTest().
   */
  private static Id turmaAberta() {
    if (cacheTurma == null) {
      Id curso = cursoId();
      System.runAs(usuario('dir')) {
        ESG_Turma__c t = new ESG_Turma__c(Name = 'Nome provisório', ESG_Curso__c = curso, ESG_Data_Inicio__c = Date.today().addDays(60));
        insert as user t;
        cacheTurma = t.Id;
      }
    }
    return cacheTurma;
  }

  /** Massa O4: curso e turma Aberta do mesmo curso, exigidos para entrar numa etapa de espera. */
  private static Opportunity comTurma(Opportunity o) {
    o.ESG_Curso__c = cursoId();
    o.ESG_Turma__c = turmaAberta();
    return o;
  }

  /** Massa O4: pagamento Pago com data e Pix, exigido para a PF entrar em Paga. */
  private static Opportunity comPago(Opportunity o) {
    o.ESG_Situacao_Pagamento__c = 'Pago';
    o.ESG_Data_Pagamento__c = Date.today();
    o.ESG_Forma_Pagamento__c = 'Pix';
    return o;
  }

  /** Opp PJ com arquivo e compromisso formalizado (data de hoje). */
  private static Opportunity oppPjComCompromisso(String sufixo, Id contaId) {
    Opportunity o = oppPj(sufixo);
    o.AccountId = contaId;
    insert as system o;
    insert as system arquivo(o.Id);
    update as system new Opportunity(Id = o.Id, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today());
    return o;
  }

  // ============================================================ T01 forma × tipo (US-26)

  /** T01. PF+Pix, PF+Cartão e PJ+Boleto passam; PF+Boleto, PJ+Pix e forma sem tipo são recusados; forma vazia passa. */
  @IsTest
  static void t01FormaPorTipo() {
    Opportunity pfPix = oppPf('T01 pix');
    pfPix.ESG_Forma_Pagamento__c = 'Pix';
    Opportunity pfCartao = oppPf('T01 cartao');
    pfCartao.ESG_Forma_Pagamento__c = 'Cartao';
    Opportunity pjBoleto = oppPj('T01 boleto');
    pjBoleto.ESG_Forma_Pagamento__c = 'Boleto';
    Opportunity pfBoleto = oppPf('T01 pf boleto');
    pfBoleto.ESG_Forma_Pagamento__c = 'Boleto';
    Opportunity pjPix = oppPj('T01 pj pix');
    pjPix.ESG_Forma_Pagamento__c = 'Pix';
    Opportunity semTipo = novaOpp('ESG', NEGOCIACAO, 'T01 sem tipo', contaPj());
    semTipo.ESG_Forma_Pagamento__c = 'Pix';
    Opportunity vazia = oppPf('T01 vazia');

    Test.startTest();
    List<Database.SaveResult> rs = Database.insert(
      new List<Opportunity>{ pfPix, pfCartao, pjBoleto, pfBoleto, pjPix, semTipo, vazia },
      false,
      AccessLevel.SYSTEM_MODE
    );
    Test.stopTest();

    assertPassa(rs[0], 'T01 PF+Pix');
    assertPassa(rs[1], 'T01 PF+Cartão');
    assertPassa(rs[2], 'T01 PJ+Boleto');
    // Observado na ArnoneDev: a dependência de picklist restrita também é aplicada pela API
    // ("bad value for restricted picklist field") antes da VR; a VR fica como segunda camada.
    assertRecusaForma(rs[3], 'T01 PF+Boleto');
    assertRecusaForma(rs[4], 'T01 PJ+Pix');
    assertRecusaForma(rs[5], 'T01 forma sem tipo');
    assertPassa(rs[6], 'T01 forma vazia');
  }

  /** Recusa da forma incompatível: pela dependência restrita da plataforma ou pela VR ESG_Forma_Pagamento_Por_Tipo. */
  private static void assertRecusaForma(Database.SaveResult sr, String cenario) {
    Assert.isFalse(sr.isSuccess(), cenario + ': a operação deveria ser recusada.');
    String obtido = erros(sr.getErrors());
    Assert.isTrue(
      obtido.contains(MSG_FORMA) || obtido.containsIgnoreCase('restricted picklist'),
      cenario + ': esperada a VR ou a dependência restrita, obtida: ' + obtido
    );
    System.debug(LoggingLevel.INFO, cenario + ' recusado por: ' + obtido);
  }

  /** T01b. A VR, sozinha: forma Pix gravada em PF e depois o tipo trocado para PJ no mesmo registro. */
  @IsTest
  static void t01bVrFormaAoTrocarTipo() {
    Opportunity o = oppPf('T01b');
    o.ESG_Forma_Pagamento__c = 'Pix';
    insert as system o;

    Test.startTest();
    Database.SaveResult r = salvar(new Opportunity(Id = o.Id, ESG_Tipo_Cliente__c = 'PJ'));
    Database.SaveResult rVazio = salvar(new Opportunity(Id = o.Id, ESG_Tipo_Cliente__c = null));
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T01b: trocar o tipo para PJ com forma Pix é recusado.');
    Assert.isTrue(
      erros(r.getErrors()).contains(MSG_FORMA) || erros(r.getErrors()).containsIgnoreCase('restricted picklist'),
      'T01b: recusa pela VR ou pela dependência: ' + erros(r.getErrors())
    );
    Assert.isFalse(rVazio.isSuccess(), 'T01b: apagar o tipo com forma preenchida é recusado.');
    System.debug(LoggingLevel.INFO, 'T01b PJ: ' + erros(r.getErrors()) + ' | sem tipo: ' + erros(rVazio.getErrors()));
  }

  // ============================================================ T02 situação (US-30)

  /** T02a. Opp ESG criada sem situação nasce Aguardando pagamento. */
  @IsTest
  static void t02aSituacaoPadrao() {
    Opportunity o = oppPf('T02a');
    Opportunity semTipo = novaOpp('ESG', NEGOCIACAO, 'T02a sem tipo', contaPj());

    Test.startTest();
    insert as system new List<Opportunity>{ o, semTipo };
    Test.stopTest();

    Assert.areEqual('Aguardando_Pagamento', ler(o.Id).ESG_Situacao_Pagamento__c, 'T02a: Opp PF nasce Aguardando pagamento.');
    Assert.areEqual('Aguardando_Pagamento', ler(semTipo.Id).ESG_Situacao_Pagamento__c, 'T02a: Opp ESG sem tipo também nasce Aguardando pagamento.');
  }

  /** T02b. Pago sem data, Pago sem forma, data futura, data com Aguardando e Estornado sem data são recusados; Pago com data de hoje passa. */
  @IsTest
  static void t02bPagoExigeDataEForma() {
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 6; i++) {
      Opportunity o = oppPf('T02b ' + i);
      o.ESG_Forma_Pagamento__c = 'Pix';
      os.add(o);
    }
    insert as system os;

    Test.startTest();
    Database.SaveResult semData = salvar(new Opportunity(Id = os[0].Id, ESG_Situacao_Pagamento__c = 'Pago'));
    Database.SaveResult semForma = salvar(
      new Opportunity(Id = os[1].Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Data_Pagamento__c = Date.today(), ESG_Forma_Pagamento__c = null)
    );
    Database.SaveResult limiar = salvar(new Opportunity(Id = os[2].Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Data_Pagamento__c = Date.today()));
    Database.SaveResult amanha = salvar(
      new Opportunity(Id = os[3].Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Data_Pagamento__c = Date.today().addDays(1))
    );
    Database.SaveResult comAguardando = salvar(new Opportunity(Id = os[4].Id, ESG_Data_Pagamento__c = Date.today()));
    Database.SaveResult estornadoSemData = salvar(new Opportunity(Id = os[5].Id, ESG_Situacao_Pagamento__c = 'Estornado'));
    Test.stopTest();

    assertRecusa(semData, MSG_PAGO, 'T02b Pago sem data');
    assertRecusa(semForma, MSG_PAGO, 'T02b Pago sem forma');
    assertPassa(limiar, 'T02b Pago com data de hoje e forma (limiar)');
    assertRecusa(amanha, MSG_DATA_PAGTO, 'T02b data de amanhã');
    assertRecusa(comAguardando, MSG_DATA_PAGTO, 'T02b data com Aguardando');
    assertRecusa(estornadoSemData, MSG_PAGO, 'T02b Estornado sem data');
    Opportunity pago = ler(os[2].Id);
    Assert.areEqual('Pago', pago.ESG_Situacao_Pagamento__c, 'T02b: situação Pago gravada.');
    Assert.areEqual(NEGOCIACAO, pago.StageName, 'T02b: mudar para Pago NÃO muda a etapa.');
    Assert.isNull(pago.ESG_Data_Matricula__c, 'T02b: Pago em Negociação não grava a data da matrícula.');
  }

  /** T02c. Boleto emitido em PF é recusado e em PJ passa. */
  @IsTest
  static void t02cBoletoEmitidoSoEmpresa() {
    Opportunity pf = oppPf('T02c pf');
    Opportunity pj = oppPj('T02c pj');
    insert as system new List<Opportunity>{ pf, pj };

    Test.startTest();
    Database.SaveResult rPf = salvar(new Opportunity(Id = pf.Id, ESG_Situacao_Pagamento__c = 'Boleto_Emitido'));
    Database.SaveResult rPj = salvar(new Opportunity(Id = pj.Id, ESG_Situacao_Pagamento__c = 'Boleto_Emitido', ESG_Forma_Pagamento__c = 'Boleto'));
    Test.stopTest();

    assertRecusa(rPf, MSG_BOLETO, 'T02c Boleto emitido em PF');
    assertPassa(rPj, 'T02c Boleto emitido em PJ');
  }

  // ============================================================ T03 participante (US-27)

  private static Lead novoLeadEsg(String sufixo, String cnpj) {
    return new Lead(
      RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
      FirstName = 'Lia',
      LastName = PREFIXO + ' Lead ' + sufixo,
      Company = PREFIXO + ' Empresa ' + sufixo,
      Email = 't12736.lead' + sufixo.toLowerCase() + '@arnone.invalid',
      Status = 'Novo',
      OwnerId = usuario('vend').Id,
      CNPJ__c = cnpj,
      NumberOfEmployees = 40
    );
  }

  /**
   * Massa L4 (CLICKUP-12728): converter Lead ESG exige SQL com curso, sinal e tipo e
   * o curso com preço no Catálogo. Dá preço ao curso da massa, põe os Leads em SQL
   * (a distribuição da L3 troca o dono) e devolve o dono original. Tipo PJ: a Opp
   * nasce como antes (sem participante); o teste define PF/PJ depois.
   */
  private static void prepararConversaoL4(List<Lead> leads) {
    Product2 cursoMassa = [SELECT Id FROM Product2 WHERE ProductCode = :(PREFIXO + '-CURSO') WITH SYSTEM_MODE LIMIT 1];
    Id catalogoId = [SELECT Id FROM Pricebook2 WHERE Name = :CATALOGO_ESG WITH SYSTEM_MODE LIMIT 1].Id;
    insert as system new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = cursoMassa.Id, UnitPrice = 1000, IsActive = true);
    insert as system new PricebookEntry(Pricebook2Id = catalogoId, Product2Id = cursoMassa.Id, UnitPrice = 1000, IsActive = true);
    List<Lead> sql = new List<Lead>();
    List<Lead> dono = new List<Lead>();
    for (Lead l : leads) {
      sql.add(
        new Lead(
          Id = l.Id,
          Status = 'Qualificado_SQL',
          ESG_Curso_Interesse__c = cursoMassa.Id,
          ESG_Sinal_Intencao__c = 'Pediu_Especialista',
          ESG_Tipo_Cliente__c = 'PJ'
        )
      );
      dono.add(new Lead(Id = l.Id, OwnerId = l.OwnerId));
    }
    update as system sql;
    update as system dono;
  }

  /** Converte pelo vendedor ESG (desenho do T8b de SCOConversaoLeadTest). */
  private static Database.LeadConvertResult converterLeadEsg(Id leadId) {
    User vend = usuario('vend');
    // Status convertido do processo do Lead ESG: "Convertido" (fatia L1) ou "Qualificado" (antes da L1).
    Database.LeadConvertResult r;
    System.runAs(vend) {
      for (String status : new List<String>{ 'Convertido', 'Qualificado' }) {
        Database.LeadConvert lc = new Database.LeadConvert();
        lc.setLeadId(leadId);
        lc.setConvertedStatus(status);
        lc.setOwnerId(vend.Id);
        r = Database.convertLead(new List<Database.LeadConvert>{ lc }, false)[0];
        if (r.isSuccess() || !erros(r.getErrors()).containsIgnoreCase('convertedStatus')) {
          break;
        }
      }
    }
    Assert.isTrue(r.isSuccess(), 'Conversão do Lead ESG ' + leadId + ': ' + erros(r.getErrors()));
    return r;
  }

  /** T03. Opp ESG convertida e depois PF recebe o contato convertido como participante; PJ fica vazio; preenchido não é sobrescrito. */
  @IsTest
  static void t03ParticipanteDaConversao() {
    List<Lead> ls = new List<Lead>{
      novoLeadEsg('PF', '61845372000190'),
      novoLeadEsg('PJ', '62845372000134'),
      novoLeadEsg('Outro', '63845372000189')
    };
    // O Lead ESG exige e-mail e, com e-mail, entra no caminho assíncrono de ESG_Lead_Deduplicar_Entrada
    // (fatia L2); o stopTest executa esse caminho e libera o Lead para a conversão.
    Test.startTest();
    insert as system ls;
    Test.stopTest();
    prepararConversaoL4(ls);

    Database.LeadConvertResult rPf = converterLeadEsg(ls[0].Id);
    Database.LeadConvertResult rPj = converterLeadEsg(ls[1].Id);
    Database.LeadConvertResult rOutro = converterLeadEsg(ls[2].Id);

    Assert.areEqual(rPf.getContactId(), ler(rPf.getOpportunityId()).ContactId, 'T03: a conversão grava o contato principal na Opp.');
    update as system new List<Opportunity>{
      new Opportunity(Id = rPf.getOpportunityId(), ESG_Tipo_Cliente__c = 'PF'),
      new Opportunity(Id = rPj.getOpportunityId(), ESG_Tipo_Cliente__c = 'PJ'),
      new Opportunity(Id = rOutro.getOpportunityId(), ESG_Tipo_Cliente__c = 'PF', ESG_Participante__c = participante('Completo'))
    };

    Assert.areEqual(rPf.getContactId(), ler(rPf.getOpportunityId()).ESG_Participante__c, 'T03: PF recebe o contato convertido como participante.');
    Assert.isNull(ler(rPj.getOpportunityId()).ESG_Participante__c, 'T03: PJ continua sem participante.');
    Assert.areEqual(participante('Completo'), ler(rOutro.getOpportunityId()).ESG_Participante__c, 'T03: participante já preenchido não é sobrescrito.');
  }

  /**
   * T03b. Mesma regra sem depender da conversão: Opp ESG criada com o contato principal (ContactId)
   * e depois marcada PF recebe o participante; PJ fica vazio; preenchido não é sobrescrito.
   */
  @IsTest
  static void t03bParticipanteDoContatoPrincipal() {
    Id principal = participante('Completo');
    Opportunity pf = oppEsgComContato('T03b pf', principal);
    Opportunity pj = oppEsgComContato('T03b pj', principal);
    Opportunity outro = oppEsgComContato('T03b outro', principal);
    insert as system new List<Opportunity>{ pf, pj, outro };
    Assert.areEqual(principal, ler(pf.Id).ContactId, 'T03b: contato principal gravado na criação.');
    Assert.isNull(ler(pf.Id).ESG_Participante__c, 'T03b: sem tipo, o participante não é preenchido.');

    Test.startTest();
    update as system new List<Opportunity>{
      new Opportunity(Id = pf.Id, ESG_Tipo_Cliente__c = 'PF'),
      new Opportunity(Id = pj.Id, ESG_Tipo_Cliente__c = 'PJ'),
      new Opportunity(Id = outro.Id, ESG_Tipo_Cliente__c = 'PF', ESG_Participante__c = participante('Completo2'))
    };
    Test.stopTest();

    Assert.areEqual(principal, ler(pf.Id).ESG_Participante__c, 'T03b: PF recebe o contato principal como participante.');
    Assert.isNull(ler(pj.Id).ESG_Participante__c, 'T03b: PJ continua sem participante.');
    Assert.areEqual(participante('Completo2'), ler(outro.Id).ESG_Participante__c, 'T03b: participante já preenchido não é sobrescrito.');
  }

  private static Opportunity oppEsgComContato(String sufixo, Id contatoId) {
    Opportunity o = novaOpp('ESG', NEGOCIACAO, sufixo, contaPj());
    o.ContactId = contatoId;
    return o;
  }

  // ============================================================ T04 entrada em Paga (B7)

  /** T04a. Participante sem CPF, sem e-mail, sem celular ou sem primeiro nome: cada entrada em Paga é recusada; com os dados, passa. */
  @IsTest
  static void t04aPagaExigeDadosDoParticipante() {
    List<String> casos = new List<String>{ 'SemCpf', 'SemEmail', 'SemCelular', 'SemNome', 'Completo' };
    List<Opportunity> os = new List<Opportunity>();
    for (String c : casos) {
      Opportunity o = comPago(comTurma(oppPf('T04a ' + c)));
      o.ESG_Participante__c = participante(c);
      os.add(o);
    }
    Opportunity semParticipante = comPago(comTurma(oppPf('T04a sem participante')));
    os.add(semParticipante);
    insert as system os;

    List<Opportunity> mover = new List<Opportunity>();
    for (Opportunity o : os) {
      mover.add(new Opportunity(Id = o.Id, StageName = PAGA));
    }
    Test.startTest();
    List<Database.SaveResult> rs = Database.update(mover, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    for (Integer i = 0; i < 4; i++) {
      assertRecusa(rs[i], MSG_PAGA, 'T04a participante ' + casos[i]);
    }
    assertPassa(rs[4], 'T04a participante completo');
    assertRecusa(rs[5], MSG_PAGA, 'T04a sem participante');
    Opportunity emPaga = ler(os[4].Id);
    Assert.areEqual(PAGA, emPaga.StageName, 'T04a: etapa Paga gravada.');
    Assert.areEqual(Date.today(), emPaga.ESG_Data_Matricula__c, 'T04a: entrar em Paga grava a data da matrícula.');
  }

  /** T04b. Em Paga: trocar para participante incompleto é recusado; editar outro campo com o contato depois incompleto passa. */
  @IsTest
  static void t04bTrocaDeParticipanteEmPaga() {
    Opportunity troca = comPago(comTurma(oppPf('T04b troca')));
    troca.ESG_Participante__c = participante('Completo');
    Opportunity outro = comPago(comTurma(oppPf('T04b outro')));
    outro.ESG_Participante__c = participante('Completo2');
    insert as system new List<Opportunity>{ troca, outro };
    update as system new List<Opportunity>{ new Opportunity(Id = troca.Id, StageName = PAGA), new Opportunity(Id = outro.Id, StageName = PAGA) };
    // O contato do segundo fica incompleto depois da entrada em Paga.
    update as system new Contact(Id = participante('Completo2'), MobilePhone = null);

    Test.startTest();
    Database.SaveResult rTroca = salvar(new Opportunity(Id = troca.Id, ESG_Participante__c = participante('SemCpf')));
    Database.SaveResult rOutro = salvar(new Opportunity(Id = outro.Id, Description = 'Edição de outro campo'));
    Test.stopTest();

    assertRecusa(rTroca, MSG_PAGA, 'T04b troca para participante incompleto');
    assertPassa(rOutro, 'T04b editar outro campo em Paga');
  }

  // ============================================================ T05 compromisso PJ (B8)

  /** T05a. Sem data, data sem marcar, data futura e marcar em PF são recusados pelas VRs. */
  @IsTest
  static void t05aCompromissoRegrasDeData() {
    Opportunity semData = oppPj('T05a sem data');
    Opportunity dataSemMarcar = oppPj('T05a data sem marcar');
    Opportunity futura = oppPj('T05a futura');
    Opportunity pf = oppPf('T05a pf');
    insert as system new List<Opportunity>{ semData, dataSemMarcar, futura, pf };
    insert as system new List<ContentVersion>{ arquivo(semData.Id), arquivo(futura.Id), arquivo(pf.Id) };

    Test.startTest();
    Database.SaveResult r1 = salvar(new Opportunity(Id = semData.Id, ESG_Compromisso_Formalizado__c = true));
    Database.SaveResult r2 = salvar(new Opportunity(Id = dataSemMarcar.Id, ESG_Data_Compromisso__c = Date.today()));
    Database.SaveResult r3 = salvar(
      new Opportunity(Id = futura.Id, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today().addDays(1))
    );
    Database.SaveResult r4 = salvar(new Opportunity(Id = pf.Id, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today()));
    Test.stopTest();

    assertRecusa(r1, MSG_COMPR_DATA, 'T05a marcar sem data');
    assertRecusa(r2, MSG_COMPR_DATA, 'T05a data sem marcar');
    assertRecusa(r3, MSG_COMPR_DATA, 'T05a data futura');
    assertRecusa(r4, MSG_COMPR_PJ, 'T05a marcar em PF');
  }

  /**
   * T05b. (i) só nota vinculada: recusado; (ii) arquivo enviado na Opp: passa; (iii) arquivo publicado em
   * outra Opp e só vinculado a esta (reserva por ContentDocumentLink): passa; (iv) nota publicada na própria
   * Opp (FileType SNOTE), nada mais vinculado: recusado; (v) criar já marcado: recusado; nada vinculado: recusado.
   */
  @IsTest
  static void t05bCompromissoExigeArquivo() {
    Opportunity soNota = oppPj('T05b nota');
    Opportunity comArquivo = oppPj('T05b arquivo');
    Opportunity semNada = oppPj('T05b nada');
    Opportunity vinculado = oppPj('T05b vinculado');
    Opportunity notaPublicada = oppPj('T05b nota publicada');
    Opportunity origem = oppPj('T05b origem');
    insert as system new List<Opportunity>{ soNota, comArquivo, semNada, vinculado, notaPublicada, origem };
    anexarNota(soNota.Id);
    insert as system arquivo(comArquivo.Id);
    vincularArquivoDeOutraOpp(origem.Id, new List<Id>{ vinculado.Id });
    ContentVersion nota = new ContentVersion(
      Title = PREFIXO + ' Nota publicada',
      PathOnClient = 'nota.snote',
      VersionData = Blob.valueOf('nota'),
      FirstPublishLocationId = notaPublicada.Id
    );
    insert as system nota;
    String tipoNota = [SELECT FileType FROM ContentVersion WHERE Id = :nota.Id WITH SYSTEM_MODE].FileType;
    Opportunity criadaMarcada = oppPj('T05b criada marcada');
    criadaMarcada.ESG_Compromisso_Formalizado__c = true;
    criadaMarcada.ESG_Data_Compromisso__c = Date.today();

    Test.startTest();
    Database.SaveResult rNota = salvar(marcar(soNota.Id));
    Database.SaveResult rArquivo = salvar(marcar(comArquivo.Id));
    Database.SaveResult rVinculado = salvar(marcar(vinculado.Id));
    Database.SaveResult rNotaPublicada = salvar(marcar(notaPublicada.Id));
    Database.SaveResult rNada = salvar(marcar(semNada.Id));
    Database.SaveResult rCriada = salvar(criadaMarcada);
    Test.stopTest();

    assertRecusa(rNota, MSG_ARQUIVO, 'T05b (i) só nota');
    assertPassa(rArquivo, 'T05b (ii) arquivo enviado na Opp');
    assertPassa(rVinculado, 'T05b (iii) arquivo de outra Opp só vinculado');
    Assert.areEqual('SNOTE', tipoNota, 'T05b (iv): a massa é de fato uma nota (FileType SNOTE).');
    assertRecusa(rNotaPublicada, MSG_ARQUIVO, 'T05b (iv) nota publicada na própria Opp');
    assertRecusa(rNada, MSG_ARQUIVO, 'T05b nada vinculado');
    assertRecusa(rCriada, MSG_ARQUIVO, 'T05b (v) criar já marcado');
    Assert.isTrue(ler(comArquivo.Id).ESG_Compromisso_Formalizado__c, 'T05b: compromisso gravado.');
  }

  private static Opportunity marcar(Id oppId) {
    return new Opportunity(Id = oppId, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today());
  }

  /** Um arquivo por destino, publicado na Opp de origem e vinculado ao destino só por ContentDocumentLink. */
  private static void vincularArquivoDeOutraOpp(Id origemId, List<Id> destinos) {
    List<ContentVersion> cvs = new List<ContentVersion>();
    for (Id d : destinos) {
      cvs.add(arquivo(origemId));
    }
    insert as system cvs;
    Set<Id> ids = new Map<Id, ContentVersion>(cvs).keySet();
    List<ContentVersion> lidos = [SELECT ContentDocumentId FROM ContentVersion WHERE Id IN :ids WITH SYSTEM_MODE];
    List<ContentDocumentLink> links = new List<ContentDocumentLink>();
    for (Integer i = 0; i < destinos.size(); i++) {
      links.add(new ContentDocumentLink(LinkedEntityId = destinos[i], ContentDocumentId = lidos[i].ContentDocumentId, ShareType = 'V'));
    }
    insert as system links;
  }

  /** T05c. Com o compromisso já marcado, editar outro campo não consulta arquivos: passa mesmo com o arquivo apagado. */
  @IsTest
  static void t05cEditarOutroCampoNaoConsultaArquivos() {
    Opportunity o = oppPjComCompromisso('T05c', contaPj());
    Set<Id> docs = new Set<Id>();
    for (ContentDocumentLink l : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :o.Id WITH SYSTEM_MODE]) {
      docs.add(l.ContentDocumentId);
    }
    delete as system [SELECT Id FROM ContentDocument WHERE Id IN :docs WITH SYSTEM_MODE];

    Test.startTest();
    Integer antes = Limits.getQueries();
    Database.SaveResult r = salvar(new Opportunity(Id = o.Id, Description = 'Edição sem mexer no compromisso'));
    Integer consultas = Limits.getQueries() - antes;
    Test.stopTest();

    assertPassa(r, 'T05c editar outro campo com arquivo apagado');
    Assert.isTrue(ler(o.Id).ESG_Compromisso_Formalizado__c, 'T05c: apagar o arquivo não desmarca o compromisso (risco aceito).');
    Assert.areEqual(0, consultas, 'T05c: editar outro campo não consulta arquivos (0 consultas).');
  }

  // ============================================================ T06 entrada em Matrícula Realizada

  /** T06. Conta sem CNPJ e Opp sem compromisso são recusadas; com CNPJ e compromisso passa, sem exigir pagamento. */
  @IsTest
  static void t06MatriculaPjExigeCnpjECompromisso() {
    Opportunity semCnpj = oppPjComCompromisso('T06 sem CNPJ', contaSemCnpj());
    Opportunity semCompromisso = oppPj('T06 sem compromisso');
    insert as system semCompromisso;
    Opportunity ok = oppPjComCompromisso('T06 ok', contaPj());
    update as system comTurma(new Opportunity(Id = ok.Id));

    Test.startTest();
    Database.SaveResult r1 = salvar(new Opportunity(Id = semCnpj.Id, StageName = MATRICULA));
    Database.SaveResult r2 = salvar(new Opportunity(Id = semCompromisso.Id, StageName = MATRICULA));
    Database.SaveResult r3 = salvar(new Opportunity(Id = ok.Id, StageName = MATRICULA));
    Test.stopTest();

    assertRecusa(r1, MSG_MATRICULA, 'T06 conta sem CNPJ');
    assertRecusa(r2, MSG_MATRICULA, 'T06 sem compromisso');
    assertPassa(r3, 'T06 CNPJ e compromisso');
    Opportunity depois = ler(ok.Id);
    Assert.areEqual(MATRICULA, depois.StageName, 'T06: etapa Matrícula Realizada gravada.');
    Assert.areEqual('Aguardando_Pagamento', depois.ESG_Situacao_Pagamento__c, 'T06: PJ matricula sem exigir pagamento.');
    Assert.areEqual(Date.today(), depois.ESG_Data_Matricula__c, 'T06: entrar em Matrícula Realizada grava a data da matrícula.');
  }

  // ============================================================ T07 data da matrícula (B10)

  /** T07a. Sair de Paga e voltar não sobrescreve a data da matrícula. */
  @IsTest
  static void t07aDataMatriculaNuncaSobrescreve() {
    Opportunity o = comPago(comTurma(oppPf('T07a')));
    o.ESG_Participante__c = participante('Completo');
    insert as system o;
    update as system new Opportunity(Id = o.Id, StageName = PAGA);
    Assert.areEqual(Date.today(), ler(o.Id).ESG_Data_Matricula__c, 'T07a: entrar em Paga grava hoje.');
    Date ontem = Date.today().addDays(-1);
    // Ajuste do admin no teste (campo somente leitura para os usuários).
    update as system new Opportunity(Id = o.Id, StageName = NEGOCIACAO, ESG_Data_Matricula__c = ontem);

    Test.startTest();
    Database.SaveResult r = salvar(new Opportunity(Id = o.Id, StageName = PAGA));
    Test.stopTest();

    assertPassa(r, 'T07a reentrada em Paga');
    Assert.areEqual(ontem, ler(o.Id).ESG_Data_Matricula__c, 'T07a: a data da matrícula NÃO muda na reentrada.');
  }

  /** T07b. Criada direto em Paga com dados completos grava na criação; Negociação e Perdido ficam vazias. */
  @IsTest
  static void t07bDataMatriculaNaCriacao() {
    Opportunity direto = comPago(comTurma(novaOpp('ESG', PAGA, 'T07b direto', contaPj())));
    direto.ESG_Tipo_Cliente__c = 'PF';
    direto.ESG_Participante__c = participante('Completo');
    Opportunity emNegociacao = oppPf('T07b negociação');
    Opportunity perdido = novaOpp('ESG', 'Perdido', 'T07b perdido', contaPj());
    perdido.ESG_Tipo_Cliente__c = 'PF';
    // T4 (CLICKUP-12767): toda entrada em Perdido exige o motivo.
    perdido.ESG_Motivo_Perda__c = 'Desistência';

    Test.startTest();
    List<Database.SaveResult> rs = Database.insert(new List<Opportunity>{ direto, emNegociacao, perdido }, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    for (Database.SaveResult r : rs) {
      assertPassa(r, 'T07b criação');
    }
    Assert.areEqual(PAGA, ler(direto.Id).StageName, 'T07b: etapa Paga preservada na criação.');
    Assert.areEqual(Date.today(), ler(direto.Id).ESG_Data_Matricula__c, 'T07b: criada direto em Paga grava na criação.');
    Assert.isNull(ler(emNegociacao.Id).ESG_Data_Matricula__c, 'T07b: Negociação fica sem data da matrícula.');
    Assert.isNull(ler(perdido.Id).ESG_Data_Matricula__c, 'T07b: Perdido fica sem data da matrícula.');
  }

  // ============================================================ T08 isolamento

  /** T08. SOL, SCO e ADV com os mesmos dados: nenhuma VR ou flow ESG dispara; ADV_Validar_Ganho_Com_Contrato segue bloqueando. */
  @IsTest
  static void t08IsolamentoOutrasBus() {
    Opportunity sol = novaOpp('SOL', 'Diagnóstico', 'T08', contaPj());
    Opportunity sco = novaOpp('SCO', 'Oportunidade', 'T08', contaPj());
    Opportunity adv = novaOpp('ADV', 'Aguardando Assinatura', 'T08', contaPj());
    adv.ADV_Area_Juridica__c = 'Trabalhista';
    adv.ADV_Advogado_Responsavel__c = 'Ana Luiza';
    List<Opportunity> os = new List<Opportunity>{ sol, sco, adv };
    for (Opportunity o : os) {
      // Dados que as VRs e o flow ESG recusariam: compromisso sem data e sem arquivo, data de pagamento futura.
      o.ESG_Compromisso_Formalizado__c = true;
      o.ESG_Data_Pagamento__c = Date.today().addDays(5);
    }

    Test.startTest();
    List<Database.SaveResult> rs = Database.insert(os, false, AccessLevel.SYSTEM_MODE);
    for (Opportunity o : os) {
      if (o.Id != null) {
        anexarNota(o.Id);
      }
    }
    Database.SaveResult rGanho = salvar(new Opportunity(Id = adv.Id, StageName = 'Ganho', ADV_Data_Assinatura__c = Date.today()));
    Test.stopTest();

    assertPassa(rs[0], 'T08 SOL');
    assertPassa(rs[1], 'T08 SCO');
    assertPassa(rs[2], 'T08 ADV');
    for (Opportunity o : os) {
      Opportunity d = ler(o.Id);
      Assert.isNull(d.ESG_Situacao_Pagamento__c, 'T08: situação ESG continua vazia fora da ESG.');
      Assert.isNull(d.ESG_Participante__c, 'T08: participante ESG não é preenchido fora da ESG.');
      Assert.isNull(d.ESG_Data_Matricula__c, 'T08: data da matrícula não é gravada fora da ESG.');
    }
    assertRecusa(rGanho, MSG_ADV_CONTRATO, 'T08 ADV Ganho sem arquivo (só nota)');
  }

  // ============================================================ T09 volume

  /** T09a. 200 Opps PF: todas nascem Aguardando pagamento e, num único update, entram em Paga com a data da matrícula. */
  @IsTest
  static void t09aVolumePf() {
    Id completo = participante('Completo');
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      Opportunity o = comTurma(oppPf('Vol ' + i));
      o.ESG_Participante__c = completo;
      os.add(o);
    }
    insert as system os;
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND ESG_Situacao_Pagamento__c = 'Aguardando_Pagamento' WITH SYSTEM_MODE],
      'T09a: as 200 nascem Aguardando pagamento.'
    );
    List<Opportunity> mover = new List<Opportunity>();
    for (Opportunity o : os) {
      mover.add(comPago(new Opportunity(Id = o.Id, StageName = PAGA)));
    }

    Test.startTest();
    update as system mover;
    Test.stopTest();

    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND StageName = :PAGA AND ESG_Data_Matricula__c = TODAY WITH SYSTEM_MODE],
      'T09a: as 200 em Paga com a data da matrícula.'
    );
  }

  /** T09b. 200 Opps PJ com arquivo: compromisso marcado num único update, todas aceitas; o flow não consulta por registro. */
  @IsTest
  static void t09bVolumeCompromisso() {
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      os.add(oppPj('VolPJ ' + i));
    }
    insert as system os;
    List<ContentVersion> cvs = new List<ContentVersion>();
    for (Opportunity o : os) {
      cvs.add(arquivo(o.Id));
    }
    insert as system cvs;
    List<Opportunity> base = new List<Opportunity>();
    List<Opportunity> marcar = new List<Opportunity>();
    for (Opportunity o : os) {
      base.add(new Opportunity(Id = o.Id, Description = 'Linha de base'));
      marcar.add(new Opportunity(Id = o.Id, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today()));
    }

    Test.startTest();
    // Linha de base: o mesmo lote sem mexer no compromisso (o flow de compromisso não entra).
    Integer q0 = Limits.getQueries();
    update as system base;
    Integer consultasBase = Limits.getQueries() - q0;
    Integer q1 = Limits.getQueries();
    List<Database.SaveResult> rs = Database.update(marcar, false, AccessLevel.SYSTEM_MODE);
    Integer consultasCompromisso = Limits.getQueries() - q1;
    Test.stopTest();

    Integer aceitas = 0;
    for (Database.SaveResult r : rs) {
      aceitas += r.isSuccess() ? 1 : 0;
    }
    Assert.areEqual(200, aceitas, 'T09b: as 200 aceitas num único update. Primeiro erro: ' + (rs[0].isSuccess() ? '' : erros(rs[0].getErrors())));
    Assert.areEqual(200, [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND ESG_Compromisso_Formalizado__c = TRUE WITH SYSTEM_MODE], 'T09b: 200 marcadas.');
    Integer doFlow = consultasCompromisso - consultasBase;
    System.debug(LoggingLevel.ERROR, 'T09b consultas: base=' + consultasBase + ', com compromisso=' + consultasCompromisso + ', do flow=' + doFlow);
    Assert.isTrue(
      doFlow <= 3,
      'T09b: o flow de compromisso consulta no máximo 3 vezes pelo lote. Base=' + consultasBase + ', com compromisso=' + consultasCompromisso
    );
  }

  /** T09c. 20 Opps PJ com arquivo só vinculado (publicado em outra Opp): todas aceitas pela reserva; custo registrado (risco aceito). */
  @IsTest
  static void t09cVolumeCompromissoPorVinculo() {
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < 20; i++) {
      os.add(oppPj('VolVinc ' + i));
    }
    Opportunity origem = oppPj('VolVinc origem');
    insert as system os;
    insert as system origem;
    List<Id> destinos = new List<Id>();
    List<Opportunity> marcados = new List<Opportunity>();
    for (Opportunity o : os) {
      destinos.add(o.Id);
      marcados.add(marcar(o.Id));
    }
    vincularArquivoDeOutraOpp(origem.Id, destinos);

    Test.startTest();
    Integer q0 = Limits.getQueries();
    List<Database.SaveResult> rs = Database.update(marcados, false, AccessLevel.SYSTEM_MODE);
    Integer consultas = Limits.getQueries() - q0;
    Test.stopTest();

    Integer aceitas = 0;
    for (Database.SaveResult r : rs) {
      aceitas += r.isSuccess() ? 1 : 0;
    }
    System.debug(LoggingLevel.ERROR, 'T09c consultas da marcação de 20 pela reserva: ' + consultas);
    Assert.areEqual(20, aceitas, 'T09c: as 20 aceitas pelo caminho de reserva. Primeiro erro: ' + (rs[0].isSuccess() ? '' : erros(rs[0].getErrors())));
  }

  // ============================================================ T10-T12 personas

  /** T10. Vendedor ESG edita pagamento, participante e compromisso (com arquivo); não edita a data da matrícula. */
  @IsTest
  static void t10PersonaVendedorEsg() {
    User vend = usuario('vend');
    Opportunity pf = oppPf('T10 pf');
    Opportunity pj = oppPj('T10 pj');
    Exception erroMatricula;
    Boolean matriculaEditavel;
    Boolean formaEditavel;

    Test.startTest();
    System.runAs(vend) {
      insert as user new List<Opportunity>{ pf, pj };
      update as user new Opportunity(
        Id = pf.Id,
        ESG_Forma_Pagamento__c = 'Pix',
        ESG_Situacao_Pagamento__c = 'Pago',
        ESG_Data_Pagamento__c = Date.today(),
        ESG_Participante__c = participante('Completo')
      );
      insert as user arquivo(pj.Id);
      update as user new Opportunity(Id = pj.Id, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today());
      try {
        update as user new Opportunity(Id = pf.Id, ESG_Data_Matricula__c = Date.today());
      } catch (Exception e) {
        erroMatricula = e;
      }
      matriculaEditavel = Schema.SObjectType.Opportunity.fields.ESG_Data_Matricula__c.isUpdateable();
      formaEditavel = Schema.SObjectType.Opportunity.fields.ESG_Forma_Pagamento__c.isUpdateable();
    }
    Test.stopTest();

    Opportunity dPf = ler(pf.Id);
    Assert.areEqual('Pix', dPf.ESG_Forma_Pagamento__c, 'T10: o vendedor edita a forma.');
    Assert.areEqual('Pago', dPf.ESG_Situacao_Pagamento__c, 'T10: o vendedor edita a situação.');
    Assert.areEqual(Date.today(), dPf.ESG_Data_Pagamento__c, 'T10: o vendedor edita a data do pagamento.');
    Assert.areEqual(participante('Completo'), dPf.ESG_Participante__c, 'T10: o vendedor edita o participante.');
    Assert.isNull(dPf.ESG_Data_Matricula__c, 'T10: a data da matrícula não foi gravada pelo vendedor.');
    Opportunity dPj = ler(pj.Id);
    Assert.isTrue(dPj.ESG_Compromisso_Formalizado__c, 'T10: o vendedor anexa o arquivo e marca o compromisso.');
    Assert.areEqual(Date.today(), dPj.ESG_Data_Compromisso__c, 'T10: o vendedor edita a data do compromisso.');
    Assert.isNotNull(erroMatricula, 'T10: update as user em ESG_Data_Matricula__c falha.');
    Assert.isFalse(matriculaEditavel, 'T10: ESG_Data_Matricula__c não é editável para o vendedor.');
    Assert.isTrue(formaEditavel, 'T10: ESG_Forma_Pagamento__c é editável para o vendedor.');
  }

  /** T11. Diretoria ESG edita a situação do pagamento da Opp do vendedor. */
  @IsTest
  static void t11PersonaDiretoriaEsg() {
    Opportunity o = oppPf('T11');
    o.OwnerId = usuario('vend').Id;
    o.ESG_Forma_Pagamento__c = 'Cartao';
    insert as system o;
    update as system new Opportunity(Id = o.Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Data_Pagamento__c = Date.today());

    Test.startTest();
    System.runAs(usuario('dir')) {
      update as user new Opportunity(Id = o.Id, ESG_Situacao_Pagamento__c = 'Estornado');
    }
    Test.stopTest();

    Assert.areEqual('Estornado', ler(o.Id).ESG_Situacao_Pagamento__c, 'T11: a Diretoria ESG edita a situação do pagamento.');
  }

  /** T12. Vendedor SOL não acessa os campos ESG nem vê a Opp ESG. */
  @IsTest
  static void t12PersonaOutraBu() {
    Opportunity o = oppPf('T12');
    o.OwnerId = usuario('vend').Id;
    insert as system o;

    Integer vistas;
    Boolean formaVisivel;
    Test.startTest();
    System.runAs(usuario('sol')) {
      vistas = [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      formaVisivel = Schema.SObjectType.Opportunity.fields.ESG_Forma_Pagamento__c.isAccessible();
    }
    Test.stopTest();

    Assert.areEqual(0, vistas, 'T12: o vendedor SOL não vê a Opp ESG.');
    Assert.isFalse(formaVisivel, 'T12: ESG_Forma_Pagamento__c não é acessível ao vendedor SOL.');
  }
}
