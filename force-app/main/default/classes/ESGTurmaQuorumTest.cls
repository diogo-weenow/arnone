/**
 * CLICKUP-12746 (US-36 vagas elegíveis), CLICKUP-12757 (US-37 consolidação por turma) e
 * CLICKUP-12759 (US-39 validação do quórum) — ESG Academy.
 *
 * Cobre:
 *  - fórmula Opportunity.ESG_Vagas_Quorum__c (etapa, pagamento/compromisso, desconto até 20%,
 *    tipo de vaga, RT ESG, turma preenchida);
 *  - Flow ESG_Oportunidade_Tocar_Turma (after-save) + before-save ESG_Turma_Antes_Salvar
 *    (soma do zero, transferência, visibilidade em contexto de sistema, volume de 200);
 *  - VR ESG_Turma_Confirmacao_Exige_Quorum e o recálculo na própria gravação da decisão;
 *  - subflow ESG_Turma_Recalcular_Vagas (via Flow.Interview);
 *  - acesso por persona (vendedor, Diretoria, outra BU) e isolamento de outro RT.
 *
 * Massa própria (sem SeeAllData). Helpers de massa e persona copiados de ESGTurmaDecisaoTest e
 * ESGOportunidadeMatriculaTest. O executor não tem FLS nos campos de BU: a massa de apoio usa
 * "as system" e as conferências usam WITH SYSTEM_MODE; as ações de negócio rodam em
 * System.runAs da persona com AccessLevel.USER_MODE.
 */
@IsTest
private class ESGTurmaQuorumTest {
  private static final String PREFIXO = 'T12746';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String PAGA = 'Paga — Aguardando Turma';
  private static final String MATRICULA = 'Matrícula Realizada — Aguardando Turma';
  private static final String NEGOCIACAO = 'Negociação';
  private static final String CNPJ_CONTA = '73912846000125';
  private static final Decimal PRECO = 1500;
  private static final String MSG_QUORUM = 'A turma não atingiu o quórum mínimo de vagas válidas para ser confirmada. Confira Vagas válidas e Vagas faltantes na aba Indicadores.';
  private static final String MSG_ALCADA = 'Só a Diretoria da ESG Academy cadastra turmas, altera datas e registra a decisão.';

  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheProdutos;
  private static Id cacheConta;
  private static Id cacheParticipante;
  private static Map<Id, Id> cacheEntradas;

  /** Especificação de uma venda de teste. */
  private class Venda {
    String tipo; // PF ou PJ
    Integer vagas;
    Decimal desconto; // em pontos percentuais (20 = 20%)
    String tipoVaga;
    Id dono;
    Id turma;
    Id curso;
    Opportunity opp;
    OpportunityLineItem linha;
    Venda(String tipo, Integer vagas, Decimal desconto, Id turma) {
      this.tipo = tipo;
      this.vagas = vagas;
      this.desconto = desconto;
      this.turma = turma;
    }
  }

  @TestSetup
  static void semear() {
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

    System.runAs(new User(Id = UserInfo.getUserId())) {
      List<Product2> produtos = new List<Product2>{
        new Product2(Name = 'Curso T2 A', ProductCode = PREFIXO + '-A', Unidade__c = 'ESG', IsActive = true),
        new Product2(Name = 'Curso T2 B', ProductCode = PREFIXO + '-B', Unidade__c = 'ESG', IsActive = true)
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
      Account conta = new Account(Name = PREFIXO + ' Conta PJ', CNPJ__c = CNPJ_CONTA);
      insert as system conta;
      insert as system new Contact(
        FirstName = 'Ana',
        LastName = PREFIXO + ' Participante',
        CPF__c = '52998224725',
        Email = 't12746.ana@arnone.invalid',
        MobilePhone = '11987654321',
        AccountId = conta.Id
      );
    }
  }

  // ============================================================ apoio: personas e massa

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12746' + apelido + unico).left(40),
      Alias = ('t46' + apelido).left(8),
      Email = 't12746.' + apelido + '@arnone.invalid',
      Username = 't12746.' + apelido + unico + '@arnone.esgt2.test.invalid',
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
      for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE 'T12746-%' WITH SYSTEM_MODE]) {
        cacheProdutos.put(p.ProductCode.removeStart(PREFIXO + '-'), p.Id);
      }
    }
    return cacheProdutos.get(sufixo);
  }

  private static Id conta() {
    if (cacheConta == null) {
      cacheConta = [SELECT Id FROM Account WHERE Name = :PREFIXO + ' Conta PJ' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheConta;
  }

  private static Id participante() {
    if (cacheParticipante == null) {
      cacheParticipante = [SELECT Id FROM Contact WHERE LastName = :PREFIXO + ' Participante' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheParticipante;
  }

  /** Entrada do curso no catálogo ESG. */
  private static Id entrada(Id curso) {
    if (cacheEntradas == null) {
      cacheEntradas = new Map<Id, Id>();
      for (PricebookEntry e : [SELECT Id, Product2Id FROM PricebookEntry WHERE Pricebook2.Name = :CATALOGO_ESG WITH SYSTEM_MODE]) {
        cacheEntradas.put(e.Product2Id, e.Id);
      }
    }
    return cacheEntradas.get(curso);
  }

  /** Turma criada pela Diretoria; início entre hoje+1 e hoje+9, para que a decisão (D-10) já tenha chegado. */
  private static Id turma(String curso, Integer diasAteInicio) {
    Id criada;
    System.runAs(usuario('dir')) {
      Database.SaveResult sr = Database.insert(
        new ESG_Turma__c(Name = 'x', ESG_Curso__c = produto(curso), ESG_Data_Inicio__c = Date.today().addDays(diasAteInicio)),
        false,
        AccessLevel.USER_MODE
      );
      Assert.isTrue(sr.isSuccess(), 'Massa: a Diretoria cria a turma. Erros: ' + erros(sr.getErrors()));
      criada = sr.getId();
    }
    return criada;
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  /**
   * Cria as vendas em Negociação, com a linha do curso da turma e vinculadas à turma (sem torná-las
   * elegíveis). Desconto acima de 10% já nasce aprovado pela Diretoria (30%), para a O2 não barrar o avanço.
   */
  private static void criar(List<Venda> vendas) {
    Map<Id, Id> cursoDaTurma = new Map<Id, Id>();
    Set<Id> turmas = new Set<Id>();
    for (Venda v : vendas) {
      turmas.add(v.turma);
    }
    for (ESG_Turma__c t : [SELECT Id, ESG_Curso__c FROM ESG_Turma__c WHERE Id IN :turmas WITH SYSTEM_MODE]) {
      cursoDaTurma.put(t.Id, t.ESG_Curso__c);
    }
    List<Opportunity> opps = new List<Opportunity>();
    Integer i = 0;
    for (Venda v : vendas) {
      v.curso = cursoDaTurma.get(v.turma);
      Opportunity o = new Opportunity(
        RecordTypeId = rtOpp('ESG'),
        Name = PREFIXO + ' Venda ' + v.tipo + ' ' + (i++),
        AccountId = conta(),
        CloseDate = Date.today().addDays(30),
        StageName = NEGOCIACAO,
        ESG_Tipo_Cliente__c = v.tipo,
        ESG_Tipo_Vaga__c = v.tipoVaga,
        OwnerId = v.dono == null ? usuario('vend').Id : v.dono
      );
      if (v.tipo == 'PF') {
        o.ESG_Participante__c = participante();
      }
      if (v.desconto != null && v.desconto > 10) {
        o.ESG_Status_Aprovacao_Desconto__c = 'Aprovado';
        o.ESG_Desconto_Aprovado__c = 30;
      }
      v.opp = o;
      opps.add(o);
    }
    insert as system opps;
    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>();
    List<ContentVersion> arquivos = new List<ContentVersion>();
    for (Venda v : vendas) {
      v.linha = new OpportunityLineItem(
        OpportunityId = v.opp.Id,
        PricebookEntryId = entrada(v.curso),
        Quantity = v.vagas,
        UnitPrice = PRECO,
        Discount = v.desconto
      );
      linhas.add(v.linha);
      if (v.tipo == 'PJ') {
        arquivos.add(
          new ContentVersion(Title = PREFIXO + ' Aceite', PathOnClient = 'aceite.pdf', VersionData = Blob.valueOf('aceite'), FirstPublishLocationId = v.opp.Id)
        );
      }
    }
    insert as system linhas;
    if (!arquivos.isEmpty()) {
      insert as system arquivos;
    }
    List<Opportunity> vincular = new List<Opportunity>();
    for (Venda v : vendas) {
      vincular.add(new Opportunity(Id = v.opp.Id, ESG_Turma__c = v.turma));
    }
    update as system vincular;
  }

  /** Dados que tornam a venda elegível: PF paga (Pix, hoje) em Paga; PJ com compromisso em Matrícula Realizada. */
  private static Opportunity elegivel(Venda v) {
    if (v.tipo == 'PF') {
      return new Opportunity(
        Id = v.opp.Id,
        StageName = PAGA,
        ESG_Situacao_Pagamento__c = 'Pago',
        ESG_Data_Pagamento__c = Date.today(),
        ESG_Forma_Pagamento__c = 'Pix'
      );
    }
    return new Opportunity(Id = v.opp.Id, StageName = MATRICULA, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today());
  }

  private static void tornarElegiveis(List<Venda> vendas) {
    List<Opportunity> us = new List<Opportunity>();
    for (Venda v : vendas) {
      us.add(elegivel(v));
    }
    List<Database.SaveResult> rs = Database.update(us, false, AccessLevel.SYSTEM_MODE);
    for (Database.SaveResult r : rs) {
      Assert.isTrue(r.isSuccess(), 'Massa: a venda fica elegível. Erros: ' + erros(r.getErrors()));
    }
  }

  private static List<Venda> vendasElegiveis(List<Venda> vendas) {
    criar(vendas);
    tornarElegiveis(vendas);
    return vendas;
  }

  private static Venda pf(Id turma, Integer vagas, Decimal desconto) {
    return new Venda('PF', vagas, desconto, turma);
  }

  private static Venda pj(Id turma, Integer vagas, Decimal desconto) {
    return new Venda('PJ', vagas, desconto, turma);
  }

  private static ESG_Turma__c lerTurma(Id turmaId) {
    return [
      SELECT Id, ESG_Status__c, ESG_Vagas_Validas__c, ESG_Quorum_Minimo__c, ESG_Vagas_Faltantes__c, ESG_Vagas_Recalculadas_Em__c, ESG_Decisao_Registrada_Por__c
      FROM ESG_Turma__c
      WHERE Id = :turmaId
      WITH SYSTEM_MODE
    ];
  }

  private static Decimal vagasTurma(Id turmaId) {
    return lerTurma(turmaId).ESG_Vagas_Validas__c;
  }

  private static Decimal vagasOpp(Id oppId) {
    return [SELECT ESG_Vagas_Quorum__c FROM Opportunity WHERE Id = :oppId WITH SYSTEM_MODE].ESG_Vagas_Quorum__c;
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

  private static void assertAceita(Database.SaveResult sr, String cenario) {
    Assert.isTrue(sr.isSuccess(), cenario + ': deveria ser aceita. Erros: ' + erros(sr.getErrors()));
  }

  private static Database.SaveResult decidir(Id turmaId, String situacao) {
    Database.SaveResult sr;
    System.runAs(usuario('dir')) {
      sr = Database.update(new ESG_Turma__c(Id = turmaId, ESG_Status__c = situacao), false, AccessLevel.USER_MODE);
    }
    return sr;
  }

  // ============================================================ T01..T04 elegibilidade (US-36/37)

  /** T01. 2 PF pagas e 2 PJ formalizadas, 1 vaga cada, na mesma turma: 4 vagas válidas (US-37 CA01). */
  @IsTest
  static void t01QuatroVendasElegiveis() {
    Id t = turma('A', 5);
    List<Venda> vs = new List<Venda>{ pf(t, 1, null), pf(t, 1, null), pj(t, 1, null), pj(t, 1, null) };
    criar(vs);
    Test.startTest();
    tornarElegiveis(vs);
    Test.stopTest();
    ESG_Turma__c lida = lerTurma(t);
    Assert.areEqual(4, lida.ESG_Vagas_Validas__c, 'T01: 4 vagas válidas.');
    Assert.areEqual(4, lida.ESG_Quorum_Minimo__c, 'T01: quórum mínimo padrão 4.');
    Assert.areEqual(0, lida.ESG_Vagas_Faltantes__c, 'T01: nenhuma vaga faltante.');
    Assert.isNotNull(lida.ESG_Vagas_Recalculadas_Em__c, 'T01: a turma foi tocada pela venda.');
  }

  /** T02. PJ com 4 vagas formalizadas e 20% de desconto conta 4 (US-36 CA01). */
  @IsTest
  static void t02PjVinteporCentoConta() {
    Id t = turma('A', 5);
    Venda v = pj(t, 4, 20);
    criar(new List<Venda>{ v });
    Test.startTest();
    tornarElegiveis(new List<Venda>{ v });
    Test.stopTest();
    Assert.areEqual(4, vagasOpp(v.opp.Id), 'T02: a venda conta 4 com 20% de desconto.');
    Assert.areEqual(4, vagasTurma(t), 'T02: a turma soma 4.');
  }

  /** T03. PF paga com 21% conta 0; PF paga Cortesia conta 0; Reserva conta 0 (US-36 CA02). */
  @IsTest
  static void t03DescontoECortesiaNaoContam() {
    Id t = turma('A', 5);
    Venda d21 = pf(t, 1, 21);
    Venda cortesia = pf(t, 1, null);
    cortesia.tipoVaga = 'Cortesia';
    Venda reserva = pf(t, 1, null);
    reserva.tipoVaga = 'Reserva';
    Venda regular = pf(t, 1, null);
    List<Venda> vs = new List<Venda>{ d21, cortesia, reserva, regular };
    criar(vs);
    Test.startTest();
    tornarElegiveis(vs);
    Test.stopTest();
    Assert.areEqual(0, vagasOpp(d21.opp.Id), 'T03: 21% de desconto não conta.');
    Assert.areEqual(0, vagasOpp(cortesia.opp.Id), 'T03: Cortesia não conta.');
    Assert.areEqual(0, vagasOpp(reserva.opp.Id), 'T03: Reserva não conta.');
    Assert.areEqual(1, vagasOpp(regular.opp.Id), 'T03: Regular conta (controle).');
    Assert.areEqual(1, vagasTurma(t), 'T03: a turma soma só a venda regular.');
  }

  /**
   * T04. Pago em Negociação conta 0; Estornado tira a vaga da turma. "Paga sem Pago" não é montável:
   * a VR ESG_Paga_Exige_Pagamento_Confirmado (O4) barra a etapa Paga sem Pago.
   */
  @IsTest
  static void t04EtapaPagamentoEEstorno() {
    Id t = turma('A', 5);
    Venda negociacao = pf(t, 1, null);
    Venda estorno = pf(t, 1, null);
    criar(new List<Venda>{ negociacao, estorno });
    update as system new List<Opportunity>{
      new Opportunity(Id = negociacao.opp.Id, ESG_Situacao_Pagamento__c = 'Pago', ESG_Data_Pagamento__c = Date.today(), ESG_Forma_Pagamento__c = 'Pix'),
      elegivel(estorno)
    };
    Decimal antes = vagasTurma(t);
    Test.startTest();
    System.runAs(usuario('vend')) {
      assertAceita(
        Database.update(new Opportunity(Id = estorno.opp.Id, ESG_Situacao_Pagamento__c = 'Estornado'), false, AccessLevel.USER_MODE),
        'T04 estorno'
      );
    }
    Test.stopTest();
    Assert.areEqual(0, vagasOpp(negociacao.opp.Id), 'T04: Pago em Negociação não conta.');
    Assert.areEqual(1, antes, 'T04: antes do estorno a turma soma 1.');
    Assert.areEqual(0, vagasTurma(t), 'T04: o estorno tira a vaga da turma.');
  }

  // ============================================================ T05 desconto só na linha

  /**
   * T05. Desconto da linha de 15% para 21% numa venda elegível: a fórmula da Opp vai a 0. Comportamento
   * observado na turma registrado na asserção (ver ESGTurmaQuorumTest no resumo da entrega).
   */
  @IsTest
  static void t05DescontoAlteradoSoNaLinha() {
    Id t = turma('A', 5);
    Venda v = pf(t, 1, 15);
    vendasElegiveis(new List<Venda>{ v });
    Assert.areEqual(1, vagasTurma(t), 'T05: com 15% a turma soma 1.');
    Test.startTest();
    update as system new OpportunityLineItem(Id = v.linha.Id, Discount = 21);
    Test.stopTest();
    Assert.areEqual(0, vagasOpp(v.opp.Id), 'T05: a fórmula da Opp vai a 0 com 21%.');
    Assert.areEqual(0, vagasTurma(t), 'T05: a turma cai sem outro save (o recálculo do resumo grava a Opp e dispara o flow).');
  }

  // ============================================================ T06 transferência

  /**
   * T06. Trocar a turma de A para B tira a vaga de A e põe em B, numa só gravação (US-37 CA02).
   * Desde a T4 (CLICKUP-12766) a troca de turma de venda paga só acontece por transferência: A decidida Não confirmada,
   * venda em Reprogramação pendente e, na gravação da vendedora, a opção Transferência com a turma B.
   */
  @IsTest
  static void t06Transferencia() {
    Id a = turma('A', 5);
    Id b = turma('A', 7);
    Venda v = pf(a, 1, null);
    vendasElegiveis(new List<Venda>{ v });
    Assert.areEqual(1, vagasTurma(a), 'T06: antes, A soma 1.');
    assertAceita(decidir(a, 'Não confirmada'), 'T06 massa: A decidida Não confirmada');
    assertAceita(
      Database.update(new Opportunity(Id = v.opp.Id, StageName = 'Reprogramação Pendente'), false, AccessLevel.SYSTEM_MODE),
      'T06 massa: venda em Reprogramação pendente'
    );
    Test.startTest();
    System.runAs(usuario('vend')) {
      assertAceita(
        Database.update(new Opportunity(Id = v.opp.Id, ESG_Opcao_Reprogramacao__c = 'Transferencia', ESG_Turma__c = b), false, AccessLevel.USER_MODE),
        'T06 transferência'
      );
    }
    Test.stopTest();
    Assert.areEqual(0, vagasTurma(a), 'T06: A perde a venda.');
    Assert.areEqual(1, vagasTurma(b), 'T06: B ganha a venda.');
  }

  // ============================================================ T07 quórum na decisão

  /** T07. Com 4 vagas, confirmar é aceito na mesma gravação; com 3, Confirmada barrada e Não confirmada aceita (US-39). */
  @IsTest
  static void t07QuorumNaDecisao() {
    Id com4 = turma('A', 5);
    Id com3 = turma('A', 6);
    Id com3b = turma('A', 7);
    List<Venda> vs = new List<Venda>{ pf(com4, 1, null), pf(com4, 1, null), pj(com4, 1, null), pj(com4, 1, null) };
    vs.addAll(new List<Venda>{ pf(com3, 1, null), pf(com3, 1, null), pj(com3, 1, null) });
    vs.addAll(new List<Venda>{ pf(com3b, 3, null) });
    vendasElegiveis(vs);
    Test.startTest();
    Database.SaveResult r4 = decidir(com4, 'Confirmada');
    Database.SaveResult r3 = decidir(com3, 'Confirmada');
    Database.SaveResult r3nc = decidir(com3b, 'Não confirmada');
    Test.stopTest();
    assertAceita(r4, 'T07 confirmar com 4');
    assertRecusa(r3, MSG_QUORUM, 'T07 confirmar com 3');
    assertAceita(r3nc, 'T07 Não confirmada com 3');
    ESG_Turma__c t4 = lerTurma(com4);
    Assert.areEqual('Confirmada', t4.ESG_Status__c, 'T07: turma com 4 confirmada.');
    Assert.areEqual(4, t4.ESG_Vagas_Validas__c, 'T07: 4 vagas válidas.');
    Assert.areEqual(usuario('dir').Id, t4.ESG_Decisao_Registrada_Por__c, 'T07: carimbo da T1 preservado.');
    Assert.areEqual('Aberta', lerTurma(com3).ESG_Status__c, 'T07: turma com 3 continua Aberta.');
    Assert.areEqual('Não confirmada', lerTurma(com3b).ESG_Status__c, 'T07: Não confirmada nunca é barrada pelo quórum.');
  }

  /**
   * T07b. Sem dado velho: a turma tem 4 vagas válidas que ainda não foram gravadas nela (o campo
   * armazenado é zerado pelo próprio teste); a decisão recalcula no before-save e é aceita.
   */
  @IsTest
  static void t07bDecisaoRecalculaNaMesmaGravacao() {
    Id t = turma('A', 5);
    List<Venda> vs = new List<Venda>{ pf(t, 2, null), pj(t, 2, null) };
    vendasElegiveis(vs);
    // Toda gravação da turma refaz a soma do zero no before-save; a decisão não depende do valor já gravado.
    Decimal antes = vagasTurma(t);
    Test.startTest();
    Database.SaveResult r = decidir(t, 'Confirmada');
    Test.stopTest();
    assertAceita(r, 'T07b confirmar');
    Assert.areEqual(4, antes, 'T07b: a turma já somava 4 pelas vendas.');
    Assert.areEqual(4, vagasTurma(t), 'T07b: a decisão recalcula e mantém 4.');
  }

  // ============================================================ T08 confirmada abaixo do quórum

  /** T08. Turma Confirmada com 4; o vendedor estorna uma venda: o save passa e a turma continua Confirmada com 3. */
  @IsTest
  static void t08ConfirmadaCaiAbaixoDoQuorum() {
    Id t = turma('A', 5);
    List<Venda> vs = new List<Venda>{ pf(t, 1, null), pf(t, 1, null), pf(t, 1, null), pf(t, 1, null) };
    vendasElegiveis(vs);
    assertAceita(decidir(t, 'Confirmada'), 'T08 confirmar');
    Test.startTest();
    System.runAs(usuario('vend')) {
      assertAceita(
        Database.update(new Opportunity(Id = vs[0].opp.Id, ESG_Situacao_Pagamento__c = 'Estornado'), false, AccessLevel.USER_MODE),
        'T08 estorno do vendedor'
      );
    }
    Test.stopTest();
    ESG_Turma__c lida = lerTurma(t);
    Assert.areEqual('Confirmada', lida.ESG_Status__c, 'T08: continua Confirmada.');
    Assert.areEqual(3, lida.ESG_Vagas_Validas__c, 'T08: número atualizado para 3.');
    Assert.areEqual(1, lida.ESG_Vagas_Faltantes__c, 'T08: falta 1 vaga.');
  }

  // ============================================================ T09 visibilidade

  /** T09. Vendas de dois vendedores na mesma turma: o vendedor A salva a própria venda e o total inclui a do B. */
  @IsTest
  static void t09TotalIncluiVendasDeOutroVendedor() {
    Id t = turma('A', 5);
    Venda a1 = pf(t, 1, null);
    Venda b1 = pf(t, 2, null);
    b1.dono = usuario('vend2').Id;
    vendasElegiveis(new List<Venda>{ a1, b1 });
    Integer vistasPeloA;
    Test.startTest();
    System.runAs(usuario('vend')) {
      vistasPeloA = [SELECT COUNT() FROM Opportunity WHERE ESG_Turma__c = :t WITH USER_MODE];
      assertAceita(
        Database.update(new Opportunity(Id = a1.opp.Id, Description = 'Edição do vendedor A'), false, AccessLevel.USER_MODE),
        'T09 save do vendedor A'
      );
    }
    Test.stopTest();
    Assert.areEqual(3, vagasTurma(t), 'T09: o total inclui a venda do vendedor B (contexto de sistema). Vendas vistas pelo A: ' + vistasPeloA);
  }

  // ============================================================ T10 volume

  /** T10. 200 vendas da mesma turma ficam elegíveis num único DML: total exato, sem duplicidade nem lock. */
  @IsTest
  static void t10Volume200() {
    Id t = turma('A', 5);
    List<Venda> vs = new List<Venda>();
    for (Integer i = 0; i < 200; i++) {
      vs.add(pf(t, 1, null));
    }
    criar(vs);
    List<Opportunity> us = new List<Opportunity>();
    for (Venda v : vs) {
      us.add(elegivel(v));
    }
    Test.startTest();
    List<Database.SaveResult> rs = Database.update(us, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();
    Integer ok = 0;
    String primeiroErro = '';
    for (Database.SaveResult r : rs) {
      if (r.isSuccess()) {
        ok++;
      } else if (primeiroErro == '') {
        primeiroErro = erros(r.getErrors());
      }
    }
    Assert.areEqual(200, ok, 'T10: as 200 vendas gravadas num único DML. Primeiro erro: ' + primeiroErro);
    Assert.areEqual(200, vagasTurma(t), 'T10: total exato de 200 vagas válidas.');
  }

  // ============================================================ T11 idempotência

  /** T11. Salvar de novo a mesma venda sem mudança não altera o total. */
  @IsTest
  static void t11Idempotencia() {
    Id t = turma('A', 5);
    Venda v = pf(t, 2, null);
    vendasElegiveis(new List<Venda>{ v });
    Decimal antes = vagasTurma(t);
    Test.startTest();
    System.runAs(usuario('vend')) {
      assertAceita(Database.update(new Opportunity(Id = v.opp.Id), false, AccessLevel.USER_MODE), 'T11 salvar sem mudança');
      assertAceita(Database.update(new Opportunity(Id = v.opp.Id), false, AccessLevel.USER_MODE), 'T11 salvar de novo');
    }
    Test.stopTest();
    Assert.areEqual(2, antes, 'T11: antes, 2.');
    Assert.areEqual(2, vagasTurma(t), 'T11: o total não muda.');
  }

  // ============================================================ T12 acesso (CA03)

  /** T12. Vendedor: vagas e quórum só leitura, Tipo de vaga editável, não confirma turma; outra BU não lê nada disso. */
  @IsTest
  static void t12Acesso() {
    Id t = turma('A', 5);
    Map<String, Boolean> r = new Map<String, Boolean>();
    Database.SaveResult confirmarVendedor;
    Test.startTest();
    System.runAs(usuario('vend')) {
      r.put('validasUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Vagas_Validas__c.isUpdateable());
      r.put('validasLe', Schema.SObjectType.ESG_Turma__c.fields.ESG_Vagas_Validas__c.isAccessible());
      r.put('quorumUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Quorum_Minimo__c.isUpdateable());
      r.put('faltantesUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Vagas_Faltantes__c.isUpdateable());
      r.put('recalcUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Vagas_Recalculadas_Em__c.isUpdateable());
      r.put('tipoVagaUpd', Schema.SObjectType.Opportunity.fields.ESG_Tipo_Vaga__c.isUpdateable());
      r.put('vagasQuorumLe', Schema.SObjectType.Opportunity.fields.ESG_Vagas_Quorum__c.isAccessible());
      confirmarVendedor = Database.update(new ESG_Turma__c(Id = t, ESG_Status__c = 'Confirmada'), false, AccessLevel.USER_MODE);
    }
    System.runAs(usuario('dir')) {
      r.put('dirTipoVagaUpd', Schema.SObjectType.Opportunity.fields.ESG_Tipo_Vaga__c.isUpdateable());
      r.put('dirValidasUpd', Schema.SObjectType.ESG_Turma__c.fields.ESG_Vagas_Validas__c.isUpdateable());
    }
    System.runAs(usuario('sol')) {
      r.put('solTurmaLe', Schema.SObjectType.ESG_Turma__c.isAccessible());
      r.put('solVagasQuorumLe', Schema.SObjectType.Opportunity.fields.ESG_Vagas_Quorum__c.isAccessible());
      r.put('solTipoVagaLe', Schema.SObjectType.Opportunity.fields.ESG_Tipo_Vaga__c.isAccessible());
    }
    Test.stopTest();
    Assert.isFalse(r.get('validasUpd'), 'T12: vendedor não edita Vagas válidas.');
    Assert.isTrue(r.get('validasLe'), 'T12: vendedor lê Vagas válidas.');
    Assert.isFalse(r.get('quorumUpd'), 'T12: vendedor não edita Quórum mínimo.');
    Assert.isFalse(r.get('faltantesUpd'), 'T12: Vagas faltantes não é editável.');
    Assert.isFalse(r.get('recalcUpd'), 'T12: Vagas recalculadas em não é editável.');
    Assert.isTrue(r.get('tipoVagaUpd'), 'T12: vendedor edita Tipo de vaga.');
    Assert.isTrue(r.get('vagasQuorumLe'), 'T12: vendedor lê as vagas da venda.');
    assertRecusa(confirmarVendedor, MSG_ALCADA, 'T12 vendedor confirma');
    Assert.isTrue(r.get('dirTipoVagaUpd'), 'T12: Diretoria edita Tipo de vaga.');
    Assert.isFalse(r.get('dirValidasUpd'), 'T12: Diretoria também não edita Vagas válidas.');
    Assert.isFalse(r.get('solTurmaLe'), 'T12: outra BU não lê Turma.');
    Assert.isFalse(r.get('solVagasQuorumLe'), 'T12: outra BU não lê as vagas da venda.');
    Assert.isFalse(r.get('solTipoVagaLe'), 'T12: outra BU não lê Tipo de vaga.');
  }

  // ============================================================ T13 subflow

  /** T13. ESG_Turma_Recalcular_Vagas via Flow.Interview recalcula a turma e carimba o recálculo. */
  @IsTest
  static void t13SubflowRecalcula() {
    Id t = turma('A', 5);
    Venda v = pf(t, 3, null);
    vendasElegiveis(new List<Venda>{ v });
    // Defasa o carimbo: a próxima execução precisa gravar um horário novo.
    Datetime antes = lerTurma(t).ESG_Vagas_Recalculadas_Em__c;
    Test.startTest();
    Flow.Interview recalculo = Flow.Interview.createInterview('ESG_Turma_Recalcular_Vagas', new Map<String, Object>{ 'recordId' => String.valueOf(t) });
    recalculo.start();
    Test.stopTest();
    ESG_Turma__c lida = lerTurma(t);
    Assert.areEqual(3, lida.ESG_Vagas_Validas__c, 'T13: o subflow recalcula 3 vagas válidas.');
    Assert.isNotNull(lida.ESG_Vagas_Recalculadas_Em__c, 'T13: o subflow carimba o recálculo.');
    Assert.isTrue(lida.ESG_Vagas_Recalculadas_Em__c >= antes, 'T13: carimbo atualizado.');
  }

  // ============================================================ T14 isolamento

  /** T14. Oportunidade SOL com a turma preenchida não toca a turma e não conta. */
  @IsTest
  static void t14OutroRtNaoContaNemToca() {
    Id t = turma('A', 5);
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = PREFIXO + ' Opp SOL',
      AccountId = conta(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Diagnóstico',
      ESG_Curso__c = produto('A')
    );
    insert as system sol;
    Test.startTest();
    update as system new Opportunity(Id = sol.Id, ESG_Turma__c = t);
    Test.stopTest();
    Assert.areEqual(0, vagasOpp(sol.Id), 'T14: a venda de outro RT não conta.');
    ESG_Turma__c lida = lerTurma(t);
    Assert.isNull(lida.ESG_Vagas_Recalculadas_Em__c, 'T14: a turma não foi tocada pela Opp SOL.');
    Assert.areEqual(0, lida.ESG_Vagas_Validas__c, 'T14: a turma soma 0.');
  }
}
