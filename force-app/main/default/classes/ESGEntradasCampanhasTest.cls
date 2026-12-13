/**
 * CLICKUP-12715 (US-05), 12716 (US-06), 12717 (US-07) e 12718 (US-08) — ESG
 * Academy, fatia L2 (entradas e campanhas).
 *
 * Mecanismos sob teste:
 *   - Flow before-save ESG_Lead_Resolver_Curso (texto -> curso do catálogo);
 *   - Flow after-save ESG_Lead_Deduplicar_Entrada (caminho imediato, que só
 *     enfileira um Queueable) + ESGDeduplicacaoLeadInvocable + ESGDeduplicacaoLeadService;
 *   - importador (ImportacaoLeadsController/Batch/Documento) com a chave EMAIL
 *     e o perfil ESG_Generico real (CMDT);
 *   - Flow after-save ESG_Campanha_Status_Membro (Inscrito / Participou);
 *   - FLS de Campaign.Unidade__c no PS_ESG_Comercial (via PSG_Diretor_Global).
 *
 * Personas (como no AcessoPorBUTest / ESGLeadBaseTest):
 *   MKT_GLOBAL Marketing User + flag Marketing User + Diretoria_Grupo + PSG_Diretor_Global
 *   VEND_ESG   Standard User + Comercial_ESG + PS_ESG_Comercial + PS_Cargo_Vendedor
 *   VEND_ESG2  igual ao VEND_ESG (dono "outro")
 *   VEND_SOL   Standard User + Comercial_SOL + PS_SOL_Comercial + PS_Cargo_Vendedor
 *
 * Access mode: na API 67.0 o Apex roda em user mode por padrão. Lead real nasce
 * por Web-to-Lead/integração em contexto de sistema; por isso a massa de Lead é
 * inserida `as system` e as verificações usam SYSTEM_MODE.
 */
@IsTest
private class ESGEntradasCampanhasTest {
  private static final String PREFIXO = 'ESGL2';
  private static final String COD_A = 'ESGA-T01';
  private static final String NOME_A = 'Curso Teste A';
  private static final String COD_B = 'ESGA-T02';
  private static final String COD_INATIVO = 'ESGA-T03';
  private static final String COD_SOL = 'SOL-T01';
  private static final String ASSUNTO = 'Unificar interessado duplicado — ESG Academy';

  private static final Id RT_ESG = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName()
    .get('ESG')
    .getRecordTypeId();

  // ============================================================ semeadura

  @TestSetup
  static void semear() {
    List<User> usuarios = new List<User>{
      novoUsuario('vesg', 'Comercial_ESG', 'Standard User', false),
      novoUsuario('vesg2', 'Comercial_ESG', 'Standard User', false),
      novoUsuario('mkt', 'Diretoria_Grupo', 'Marketing User', true),
      novoUsuario('vsol', 'Comercial_SOL', 'Standard User', false)
    };
    insert as system usuarios;
    Map<String, Id> ids = new Map<String, Id>();
    for (User u : usuarios) {
      ids.put(u.LastName.removeStart('L2 '), u.Id);
    }
    Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
      'vesg' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
      'vesg2' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
      'vsol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' }
    };
    Set<String> nomes = new Set<String>();
    for (List<String> l : psPorUsuario.values()) {
      nomes.addAll(l);
    }
    Map<String, Id> psIds = new Map<String, Id>();
    for (PermissionSet p : [SELECT Id, Name FROM PermissionSet WHERE Name IN :nomes WITH SYSTEM_MODE]) {
      psIds.put(p.Name, p.Id);
    }
    Assert.areEqual(nomes.size(), psIds.size(), 'Todos os PS das personas precisam existir: ' + nomes);
    List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
    for (String apelido : psPorUsuario.keySet()) {
      for (String nome : psPorUsuario.get(apelido)) {
        psas.add(new PermissionSetAssignment(AssigneeId = ids.get(apelido), PermissionSetId = psIds.get(nome)));
      }
    }
    Id psg = [SELECT Id FROM PermissionSetGroup WHERE DeveloperName = 'PSG_Diretor_Global' WITH SYSTEM_MODE].Id;
    Test.calculatePermissionSetGroup(psg);
    psas.add(new PermissionSetAssignment(AssigneeId = ids.get('mkt'), PermissionSetGroupId = psg));
    insert as system psas;

    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert as system new List<Product2>{
        new Product2(Name = NOME_A, ProductCode = COD_A, IsActive = true, Unidade__c = 'ESG'),
        new Product2(Name = 'Curso Teste B', ProductCode = COD_B, IsActive = true, Unidade__c = 'ESG'),
        new Product2(Name = 'Curso Teste Inativo', ProductCode = COD_INATIVO, IsActive = false, Unidade__c = 'ESG'),
        new Product2(Name = 'Produto Teste SOL', ProductCode = COD_SOL, IsActive = true, Unidade__c = 'SOL')
      };
    }
  }

  // ============================================================ helpers

  private static User novoUsuario(String apelido, String papel, String perfil, Boolean marketing) {
    Profile p = [SELECT Id FROM Profile WHERE Name = :perfil WITH SYSTEM_MODE LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel WITH SYSTEM_MODE LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'ESG',
      LastName = 'L2 ' + apelido,
      CommunityNickname = ('esgl2' + apelido + unico).left(40),
      Alias = ('el2' + apelido).left(8),
      Email = 'esgl2.' + apelido + '@arnone.invalid',
      Username = 'esgl2.' + apelido + unico + '@arnone.esgl2.test.invalid',
      ProfileId = p.Id,
      UserRoleId = role.Id,
      UserPermissionsMarketingUser = marketing,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuario(String apelido) {
    return [
      SELECT Id
      FROM User
      WHERE LastName = :('L2 ' + apelido) AND FirstName = 'ESG'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
  }

  private static Id produto(String codigo) {
    return [SELECT Id FROM Product2 WHERE ProductCode = :codigo WITH SYSTEM_MODE LIMIT 1].Id;
  }

  /**
   * Massa L4 (CLICKUP-12728): converter Lead ESG exige SQL com curso, sinal e tipo,
   * a Oportunidade ESG com o curso no Catálogo Instituto Global ESG e a permissão
   * ESG_Converter_Lead (PS de cargo). Dá preço ao curso e põe o Lead em SQL.
   */
  private static void prepararConversaoL4(Lead l) {
    Id cursoId = l.ESG_Curso_Interesse__c;
    if ([SELECT COUNT() FROM PricebookEntry WHERE Product2Id = :cursoId WITH SYSTEM_MODE] == 0) {
      Pricebook2 catalogo = new Pricebook2(Name = 'Catálogo Instituto Global ESG', IsActive = true);
      insert as system catalogo;
      insert as system new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = cursoId, UnitPrice = 1000, IsActive = true);
      insert as system new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = cursoId, UnitPrice = 1000, IsActive = true);
    }
    l.Status = 'Qualificado_SQL';
    l.ESG_Sinal_Intencao__c = 'Pediu_Especialista';
    l.ESG_Tipo_Cliente__c = 'PF';
  }

  private static Lead novoLead(String nome, String email, Id curso) {
    return new Lead(
      RecordTypeId = RT_ESG,
      LastName = PREFIXO + ' ' + nome,
      Company = PREFIXO + ' ' + nome,
      Email = email,
      ESG_Curso_Interesse__c = curso
    );
  }

  /**
   * Insere Leads em modo sistema com allowSave: a regra padrão de duplicidade
   * (Standard_Lead_Duplicate_Rule) bloquearia o 2º Lead da mesma pessoa. Em
   * produção, o canal que não passa por ela depende do passo G.3 (pendente).
   */
  private static void inserir(List<Lead> leads) {
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.duplicateRuleHeader.allowSave = true;
    dmo.optAllOrNone = true;
    Database.insert(leads, dmo, AccessLevel.SYSTEM_MODE);
  }

  private static void inserir(Lead lead) {
    inserir(new List<Lead>{ lead });
  }

  /**
   * Insere e deixa o Flow ESG_Lead_Deduplicar_Entrada agir: o caminho imediato
   * enfileira o Queueable da unificação, que roda no Test.stopTest.
   */
  private static void inserirEProcessar(List<Lead> leads) {
    Test.startTest();
    inserir(leads);
    Test.stopTest();
  }

  private static Boolean existe(Id leadId) {
    return [SELECT COUNT() FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE] == 1;
  }

  private static Lead ler(Id leadId) {
    return [
      SELECT Id, OwnerId, Rating, LeadSource, Phone, Status, Email, FirstName, Company,
        ESG_Curso_Interesse__c, Curso_de_Interesse__c, RecordType.DeveloperName
      FROM Lead
      WHERE Id = :leadId
      WITH SYSTEM_MODE
    ];
  }

  /** Campanha criada pela persona de marketing (exige a flag Marketing User). */
  private static Campaign novaCampanha(String nome, String unidade, String idExterno) {
    Campaign c = new Campaign(
      Name = PREFIXO + ' ' + nome,
      IsActive = true,
      Type = 'Masterclass',
      Unidade__c = unidade,
      ID_Externo_Campanha__c = idExterno
    );
    System.runAs(usuario('mkt')) {
      insert as system c;
    }
    return c;
  }

  private static Map<String, CampaignMemberStatus> statusDe(Id campanhaId) {
    Map<String, CampaignMemberStatus> m = new Map<String, CampaignMemberStatus>();
    for (CampaignMemberStatus s : [
      SELECT Label, IsDefault, HasResponded, SortOrder
      FROM CampaignMemberStatus
      WHERE CampaignId = :campanhaId
      WITH SYSTEM_MODE
    ]) {
      m.put(s.Label, s);
    }
    return m;
  }

  // ============================================================ T1 resolver

  @IsTest
  static void t1ResolverCursoPorCodigoNomeEFalhasSilenciosas() {
    Id cursoA = produto(COD_A);
    Id cursoB = produto(COD_B);
    List<Lead> leads = new List<Lead>{
      novoLead('T1 codigo', 't1.codigo@exemplo.invalid', null),
      novoLead('T1 nome', 't1.nome@exemplo.invalid', null),
      novoLead('T1 inativo', 't1.inativo@exemplo.invalid', null),
      novoLead('T1 sol', 't1.sol@exemplo.invalid', null),
      novoLead('T1 inexistente', 't1.inexistente@exemplo.invalid', null),
      novoLead('T1 preenchido', 't1.preenchido@exemplo.invalid', cursoB)
    };
    leads[0].Curso_de_Interesse__c = ' esga-t01 ';
    leads[1].Curso_de_Interesse__c = 'curso teste a';
    leads[2].Curso_de_Interesse__c = COD_INATIVO;
    leads[3].Curso_de_Interesse__c = COD_SOL;
    leads[4].Curso_de_Interesse__c = 'Curso que não existe';
    leads[5].Curso_de_Interesse__c = COD_A;
    inserir(leads);

    Assert.areEqual(cursoA, ler(leads[0].Id).ESG_Curso_Interesse__c, 'T1: código com espaços e minúsculas resolve.');
    Assert.areEqual(' esga-t01 '.trim(), ler(leads[0].Id).Curso_de_Interesse__c.trim(), 'T1: texto cru inalterado.');
    Assert.areEqual(cursoA, ler(leads[1].Id).ESG_Curso_Interesse__c, 'T1: nome do produto resolve.');
    Assert.isNull(ler(leads[2].Id).ESG_Curso_Interesse__c, 'T1: curso inativo não resolve e o Lead é salvo.');
    Assert.isNull(ler(leads[3].Id).ESG_Curso_Interesse__c, 'T1: produto SOL não resolve.');
    Assert.isNull(ler(leads[4].Id).ESG_Curso_Interesse__c, 'T1: texto inexistente não resolve e o Lead é salvo.');
    Assert.areEqual(cursoB, ler(leads[5].Id).ESG_Curso_Interesse__c, 'T1: lookup já preenchido nunca é sobrescrito.');

    // Edição do texto com o lookup vazio também resolve.
    update as system new Lead(Id = leads[4].Id, Curso_de_Interesse__c = COD_B);
    Assert.areEqual(cursoB, ler(leads[4].Id).ESG_Curso_Interesse__c, 'T1: edição do texto resolve o lookup vazio.');
  }

  // ============================================================ T2 caminho feliz

  @IsTest
  static void t2UnificaMesmoEmailECursoPreservandoORegistroQueFica() {
    Id cursoA = produto(COD_A);
    User vend = usuario('vesg');
    Lead a = novoLead('T2 A', 'Ana@X.com', cursoA);
    a.OwnerId = vend.Id;
    a.Rating = 'Warm';
    a.LeadSource = 'Masterclass';
    inserir(a);

    Lead n = novoLead('T2 N', 'ana@x.com ', cursoA);
    n.Phone = '11999990000';
    n.LeadSource = 'Landing_Page_Curso';
    n.FirstName = 'Ana';
    inserirEProcessar(new List<Lead>{ n });

    Assert.isTrue(existe(a.Id), 'T2: o registro mais antigo fica.');
    Assert.isFalse(existe(n.Id), 'T2: o Lead novo é apagado (unificado).');
    Lead depois = ler(a.Id);
    Assert.areEqual('11999990000', depois.Phone, 'T2: telefone em branco recebe o do novo.');
    Assert.areEqual('Ana', depois.FirstName, 'T2: nome em branco recebe o do novo.');
    Assert.areEqual(vend.Id, depois.OwnerId, 'T2: dono inalterado.');
    Assert.areEqual('Warm', depois.Rating, 'T2: Rating inalterado.');
    Assert.areEqual('Masterclass', depois.LeadSource, 'T2: vale a primeira origem.');
    Assert.areEqual(0, [SELECT COUNT() FROM Task WHERE Subject = :ASSUNTO WITH SYSTEM_MODE], 'T2: sem Task de falha.');
  }

  // ============================================================ T3 curso diferente

  @IsTest
  static void t3CursoDiferenteNaoUnifica() {
    Lead a = novoLead('T3 A', 't3@exemplo.invalid', produto(COD_A));
    inserir(a);
    Lead n = novoLead('T3 N', 't3@exemplo.invalid', produto(COD_B));
    inserirEProcessar(new List<Lead>{ n });
    Assert.isTrue(existe(a.Id) && existe(n.Id), 'T3: cursos diferentes coexistem.');
  }

  // ============================================================ T4 um lado sem curso

  @IsTest
  static void t4UmLadoSemCursoUnifica() {
    Id cursoA = produto(COD_A);
    Lead a1 = novoLead('T4 A1', 't4a@exemplo.invalid', null);
    Lead a2 = novoLead('T4 A2', 't4b@exemplo.invalid', cursoA);
    inserir(new List<Lead>{ a1, a2 });
    Lead n1 = novoLead('T4 N1', 't4a@exemplo.invalid', cursoA);
    Lead n2 = novoLead('T4 N2', 't4b@exemplo.invalid', null);
    inserirEProcessar(new List<Lead>{ n1, n2 });

    Assert.isTrue(existe(a1.Id) && !existe(n1.Id), 'T4: A sem curso absorve N com curso.');
    Assert.areEqual(cursoA, ler(a1.Id).ESG_Curso_Interesse__c, 'T4: A passa a ter o curso de N.');
    Assert.isTrue(existe(a2.Id) && !existe(n2.Id), 'T4: A com curso absorve N sem curso.');
    Assert.areEqual(cursoA, ler(a2.Id).ESG_Curso_Interesse__c, 'T4: A mantém o curso.');
  }

  // ============================================================ T5 desqualificado / convertido

  @IsTest
  static void t5DesqualificadoOuConvertidoNaoAbsorve() {
    Id cursoA = produto(COD_A);
    Lead desq = novoLead('T5 Desq', 't5d@exemplo.invalid', cursoA);
    desq.Status = 'Desqualificado';
    desq.ESG_Motivo_Desqualificacao__c = 'Sem_Interesse';
    inserir(desq);
    Lead conv = novoLead('T5 Conv', 't5c@exemplo.invalid', cursoA);
    prepararConversaoL4(conv);
    inserir(conv);
    // Massa L4: a distribuição da L3 troca o dono ao entrar em SQL; o vendedor que converte volta a ser o dono.
    update as system new Lead(Id = conv.Id, OwnerId = usuario('vesg').Id);

    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(conv.Id);
    lc.setConvertedStatus([SELECT ApiName FROM LeadStatus WHERE IsConverted = TRUE AND ApiName = 'Convertido' WITH SYSTEM_MODE LIMIT 1].ApiName);
    // Massa L4: converte o vendedor ESG (PS de cargo), com a Oportunidade.
    Database.LeadConvertResult r;
    System.runAs(usuario('vesg')) {
      r = Database.convertLead(lc, true, AccessLevel.SYSTEM_MODE);
    }
    Assert.isTrue(r.isSuccess(), 'T5: massa — conversão do Lead ESG: ' + r.getErrors());

    Lead n1 = novoLead('T5 N1', 't5d@exemplo.invalid', cursoA);
    Lead n2 = novoLead('T5 N2', 't5c@exemplo.invalid', cursoA);
    inserirEProcessar(new List<Lead>{ n1, n2 });
    Assert.isTrue(existe(n1.Id), 'T5: a volta de quem foi desqualificado gera Lead novo.');
    Assert.isTrue(existe(n2.Id), 'T5: a volta de quem foi convertido gera Lead novo.');
    Assert.areEqual('Desqualificado', ler(desq.Id).Status, 'T5: o desqualificado fica intacto.');
  }

  /**
   * T5b. Regressão (O1/O2 e SCO): Lead ESG com e-mail criado e convertido na
   * mesma transação. O Flow só enfileira um Queueable; nenhuma entrevista fica
   * pendente no Lead, então a conversão não esbarra em "in use by workflow".
   */
  @IsTest
  static void t5bCriadoEConvertidoNaMesmaTransacao() {
    Lead l = novoLead('T5b Conv', 't5b@exemplo.invalid', produto(COD_A));
    prepararConversaoL4(l);
    inserir(l);
    // Massa L4: a distribuição da L3 troca o dono ao entrar em SQL; o vendedor que converte volta a ser o dono.
    update as system new Lead(Id = l.Id, OwnerId = usuario('vesg').Id);
    Assert.isTrue(
      [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'ESGDeduplicacaoLeadService' WITH SYSTEM_MODE] >= 1,
      'T5b: o Flow enfileira a unificação.'
    );
    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(l.Id);
    lc.setConvertedStatus('Convertido');
    // Massa L4: converte o vendedor ESG (PS de cargo), com a Oportunidade.
    Database.LeadConvertResult r;
    System.runAs(usuario('vesg')) {
      r = Database.convertLead(lc, false, AccessLevel.SYSTEM_MODE);
    }
    Assert.isTrue(r.isSuccess(), 'T5b: conversão na mesma transação da criação: ' + r.getErrors());
  }

  // ============================================================ T6 campanhas e atividades

  @IsTest
  static void t6InscricoesEAtividadesPassamParaORegistroQueFica() {
    Id cursoA = produto(COD_A);
    Campaign c1 = novaCampanha('T6 C1', 'ESG', null);
    Campaign c2 = novaCampanha('T6 C2', 'ESG', null);
    Lead a = novoLead('T6 A', 't6@exemplo.invalid', cursoA);
    inserir(a);
    insert as system new CampaignMember(CampaignId = c2.Id, LeadId = a.Id, Status = 'Inscrito');

    Lead n = novoLead('T6 N', 't6@exemplo.invalid', cursoA);
    inserir(n);
    insert as system new List<CampaignMember>{
      new CampaignMember(CampaignId = c1.Id, LeadId = n.Id, Status = 'Inscrito'),
      new CampaignMember(CampaignId = c2.Id, LeadId = n.Id, Status = 'Participou')
    };
    insert as system new Task(Subject = PREFIXO + ' T6 atividade do novo', WhoId = n.Id);
    Test.startTest();
    ESGDeduplicacaoLeadInvocable.unificar(new List<Id>{ n.Id });
    Test.stopTest();

    Assert.isFalse(existe(n.Id), 'T6: N unificado.');
    Map<Id, CampaignMember> porCampanha = new Map<Id, CampaignMember>();
    for (CampaignMember cm : [
      SELECT CampaignId, Status, HasResponded
      FROM CampaignMember
      WHERE LeadId = :a.Id
      WITH SYSTEM_MODE
    ]) {
      porCampanha.put(cm.CampaignId, cm);
    }
    Assert.isTrue(porCampanha.containsKey(c1.Id), 'T6: A passa a ser membro de C1.');
    Assert.areEqual(1, [SELECT COUNT() FROM CampaignMember WHERE CampaignId = :c2.Id WITH SYSTEM_MODE], 'T6: uma inscrição só em C2.');
    Assert.areEqual('Participou', porCampanha.get(c2.Id).Status, 'T6: a inscrição de A recebe o status respondido de N.');
    Assert.isTrue(porCampanha.get(c2.Id).HasResponded, 'T6: C2 respondido.');
    Assert.areEqual(
      1,
      [SELECT COUNT() FROM Task WHERE WhoId = :a.Id AND Subject = :(PREFIXO + ' T6 atividade do novo') WITH SYSTEM_MODE],
      'T6: a atividade de N migra para A.'
    );
  }

  // ============================================================ T7 mesma transação

  @IsTest
  static void t7DoisNovosNaMesmaTransacaoFicaOMaisAntigo() {
    Id cursoA = produto(COD_A);
    Lead n1 = novoLead('T7 N1', 't7@exemplo.invalid', cursoA);
    Lead n2 = novoLead('T7 N2', 't7@exemplo.invalid', cursoA);
    inserirEProcessar(new List<Lead>{ n1, n2 });
    Id menor = String.valueOf(n1.Id) < String.valueOf(n2.Id) ? n1.Id : n2.Id;
    Id maior = menor == n1.Id ? n2.Id : n1.Id;
    Assert.isTrue(existe(menor), 'T7: fica o de Id menor (mesmo CreatedDate).');
    Assert.isFalse(existe(maior), 'T7: o outro é unificado.');
    Assert.areEqual(0, [SELECT COUNT() FROM Task WHERE Subject = :ASSUNTO WITH SYSTEM_MODE], 'T7: nenhum erro.');
  }

  // ============================================================ T8 volume

  @IsTest
  static void t8VolumeCinquentaParesNumInsert() {
    Id cursoA = produto(COD_A);
    List<Lead> antigos = new List<Lead>();
    List<Lead> novos = new List<Lead>();
    for (Integer i = 0; i < 50; i++) {
      antigos.add(novoLead('T8 A' + i, 't8.' + i + '@exemplo.invalid', cursoA));
      novos.add(novoLead('T8 N' + i, 't8.' + i + '@exemplo.invalid', cursoA));
    }
    inserir(antigos);
    inserirEProcessar(novos);
    Assert.areEqual(50, [SELECT COUNT() FROM Lead WHERE Id IN :antigos WITH SYSTEM_MODE], 'T8: os 50 antigos ficam.');
    Assert.areEqual(0, [SELECT COUNT() FROM Lead WHERE Id IN :novos WITH SYSTEM_MODE], 'T8: os 50 novos são unificados.');
  }

  @IsTest
  static void t8LimitesDaTransacaoComCinquentaPares() {
    // Mede os limites de uma execução do serviço com 50 pares (o teto por
    // transação). Os novos nascem sem e-mail para o Flow não agir; o e-mail é
    // gravado depois, sem disparar a unificação (o Flow só age na criação).
    Id cursoA = produto(COD_A);
    List<Lead> antigos = new List<Lead>();
    List<Lead> novos = new List<Lead>();
    for (Integer i = 0; i < 50; i++) {
      antigos.add(novoLead('T8L A' + i, 't8l.' + i + '@exemplo.invalid', cursoA));
    }
    inserir(antigos);
    for (Integer i = 0; i < 50; i++) {
      novos.add(novoLead('T8L N' + i, 't8l.' + i + '@exemplo.invalid', cursoA));
    }
    inserir(novos); // o Queueable enfileirado pelo Flow só rodaria no stopTest
    List<Id> ids = new List<Id>(new Map<Id, Lead>(novos).keySet());

    Test.startTest();
    ESGDeduplicacaoLeadService.Resultado r = ESGDeduplicacaoLeadService.unificar(ids);
    Integer soql = Limits.getQueries();
    Integer dml = Limits.getDmlStatements();
    Integer cpu = Limits.getCpuTime();
    Test.stopTest();

    Assert.areEqual(50, r.unificados, 'T8: 50 unificações numa execução.');
    Assert.areEqual(0, r.falhas, 'T8: sem falhas.');
    Assert.isTrue(soql < Limits.getLimitQueries(), 'T8: SOQL dentro do limite: ' + soql);
    Assert.isTrue(dml < Limits.getLimitDmlStatements(), 'T8: DML dentro do limite: ' + dml);
    Assert.isTrue(cpu < Limits.getLimitCpuTime(), 'T8: CPU dentro do limite: ' + cpu);
    System.debug(LoggingLevel.INFO, 'T8 limites (50 pares): SOQL=' + soql + ' DML=' + dml + ' CPU=' + cpu);
  }

  @IsTest
  static void t8TetoPorExecucaoEnfileiraORestante() {
    Id cursoA = produto(COD_A);
    List<Lead> antigos = new List<Lead>();
    List<Lead> novos = new List<Lead>();
    for (Integer i = 0; i < 25; i++) {
      antigos.add(novoLead('T8T A' + i, 't8t.' + i + '@exemplo.invalid', cursoA));
    }
    inserir(antigos);
    for (Integer i = 0; i < 25; i++) {
      novos.add(novoLead('T8T N' + i, 't8t.' + i + '@exemplo.invalid', cursoA));
    }
    inserir(novos);
    // O Flow já enfileirou um Queueable por insert; conta só o da continuação.
    Integer jobsAntes = [
      SELECT COUNT() FROM AsyncApexJob
      WHERE JobType = 'Queueable' AND ApexClass.Name = 'ESGDeduplicacaoLeadService'
      WITH SYSTEM_MODE
    ];
    ESGDeduplicacaoLeadService.LIMITE_POR_EXECUCAO = 10;

    ESGDeduplicacaoLeadService.Resultado r = ESGDeduplicacaoLeadService.unificar(
      new List<Id>(new Map<Id, Lead>(novos).keySet())
    );
    List<String> erros = new List<String>();
    for (Task t : [SELECT Description FROM Task WHERE Subject = :ASSUNTO WITH SYSTEM_MODE LIMIT 3]) {
      erros.add(t.Description);
    }
    Assert.areEqual(10, r.unificados, 'T8: 10 unificados na transação. Falhas: ' + erros);
    Assert.areEqual(15, r.remanescentes.size(), 'T8: 15 seguem para o Queueable.');
    Assert.isNotNull(r.jobContinuacao, 'T8: job de continuação enfileirado.');
    Assert.areEqual(
      jobsAntes + 1,
      [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'ESGDeduplicacaoLeadService' WITH SYSTEM_MODE],
      'T8: exatamente 1 Queueable de continuação enfileirado.'
    );
  }

  // ============================================================ T9 falha

  @IsTest
  static void t9SessaoDeMensagensNuncaUnificaEFalhaGeraTask() {
    Id cursoA = produto(COD_A);
    User vend = usuario('vesg');
    Lead comSessao = novoLead('T9 Sessao', 't9s@exemplo.invalid', cursoA);
    Lead a = novoLead('T9 A', 't9@exemplo.invalid', cursoA);
    a.OwnerId = vend.Id;
    inserir(new List<Lead>{ comSessao, a });
    Lead nSessao = novoLead('T9 NS', 't9s@exemplo.invalid', cursoA);
    Lead n = novoLead('T9 N', 't9@exemplo.invalid', cursoA);
    inserir(new List<Lead>{ nSessao, n });

    ESGDeduplicacaoLeadService.leadsComSessaoTeste = new Set<Id>{ comSessao.Id };
    ESGDeduplicacaoLeadService.simularFalhaMerge = true;
    // Sem start/stopTest: o Queueable que o Flow enfileirou na criação não roda
    // e a falha simulada é registrada uma vez só, pela chamada direta.
    ESGDeduplicacaoLeadService.Resultado r = ESGDeduplicacaoLeadService.unificar(new List<Id>{ nSessao.Id, n.Id });

    Assert.isTrue(existe(comSessao.Id) && existe(nSessao.Id), 'T9: Lead com MessagingSession nunca é unificado.');
    Assert.isTrue(existe(a.Id) && existe(n.Id), 'T9: falha de merge deixa os dois.');
    Assert.areEqual(1, r.falhas, 'T9: uma falha registrada.');
    List<Task> t = [
      SELECT OwnerId, WhoId, Description, IsClosed
      FROM Task
      WHERE Subject = :ASSUNTO
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(1, t.size(), 'T9: uma Task de falha.');
    Assert.areEqual(vend.Id, t[0].OwnerId, 'T9: dono = dono (usuário) do registro que ficaria.');
    Assert.areEqual(a.Id, t[0].WhoId, 'T9: WhoId = registro que ficaria.');
    Assert.isFalse(t[0].IsClosed, 'T9: Task aberta.');
    Assert.isTrue(t[0].Description.contains(a.Id) && t[0].Description.contains(n.Id), 'T9: descrição com os dois Ids.');
    Assert.isTrue(t[0].Description.contains('Falha simulada'), 'T9: descrição com a mensagem de erro.');
  }

  @IsTest
  static void t9DonoFilaVaiParaOCriadorDoNovo() {
    Id cursoA = produto(COD_A);
    Id fila = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'Fila_Leads_ESG' WITH SYSTEM_MODE LIMIT 1].Id;
    Lead a = novoLead('T9F A', 't9f@exemplo.invalid', cursoA);
    a.OwnerId = fila;
    inserir(a);
    Lead n = novoLead('T9F N', 't9f@exemplo.invalid', cursoA);
    inserir(n);
    ESGDeduplicacaoLeadService.simularFalhaMerge = true;
    ESGDeduplicacaoLeadService.unificar(new List<Id>{ n.Id });
    Task t = [SELECT OwnerId FROM Task WHERE Subject = :ASSUNTO WITH SYSTEM_MODE LIMIT 1];
    Assert.areEqual(UserInfo.getUserId(), t.OwnerId, 'T9: registro que ficaria na fila -> Task para o criador de N.');
  }

  // ============================================================ T10 isolamento

  @IsTest
  static void t10OutrasBusNuncaSaoUnificadasNemAlteradas() {
    Id cursoA = produto(COD_A);
    String email = 't10@exemplo.invalid';
    List<Lead> outras = new List<Lead>();
    for (String rt : new List<String>{ 'SOL', 'SCO', 'STE', 'ADV' }) {
      Schema.RecordTypeInfo info = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(rt);
      if (info == null) {
        continue;
      }
      outras.add(new Lead(RecordTypeId = info.getRecordTypeId(), LastName = PREFIXO + ' T10 ' + rt, Company = PREFIXO + ' T10 ' + rt, Email = email));
    }
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.duplicateRuleHeader.allowSave = true;
    dmo.optAllOrNone = false;
    List<Database.SaveResult> srs = Database.insert(outras, dmo, AccessLevel.SYSTEM_MODE);
    List<Id> criadas = new List<Id>();
    Map<Id, Datetime> modificacao = new Map<Id, Datetime>();
    for (Database.SaveResult sr : srs) {
      if (sr.isSuccess()) {
        criadas.add(sr.getId());
      }
    }
    Assert.isFalse(criadas.isEmpty(), 'T10: massa — ao menos um Lead de outra BU criado.');
    for (Lead l : [SELECT Id, LastModifiedDate FROM Lead WHERE Id IN :criadas WITH SYSTEM_MODE]) {
      modificacao.put(l.Id, l.LastModifiedDate);
    }

    Lead n = novoLead('T10 ESG', email, cursoA);
    inserirEProcessar(new List<Lead>{ n });
    Assert.isTrue(existe(n.Id), 'T10: o Lead ESG não é unificado com outras BUs.');
    for (Lead l : [SELECT Id, LastModifiedDate FROM Lead WHERE Id IN :criadas WITH SYSTEM_MODE]) {
      Assert.areEqual(modificacao.get(l.Id), l.LastModifiedDate, 'T10: Lead de outra BU intacto: ' + l.Id);
    }
    Assert.areEqual(criadas.size(), [SELECT COUNT() FROM Lead WHERE Id IN :criadas WITH SYSTEM_MODE], 'T10: nenhum Lead de outra BU apagado.');
  }

  // ============================================================ T11 modo sistema

  @IsTest
  static void t11UnificacaoDisparadaPorPersonasSemAcessoAoQueFica() {
    Id cursoA = produto(COD_A);
    User dono = usuario('vesg2');
    Lead a1 = novoLead('T11 A1', 't11a@exemplo.invalid', cursoA);
    Lead a2 = novoLead('T11 A2', 't11b@exemplo.invalid', cursoA);
    a1.OwnerId = dono.Id;
    a2.OwnerId = dono.Id;
    inserir(new List<Lead>{ a1, a2 });

    Lead n1 = novoLead('T11 N1', 't11a@exemplo.invalid', cursoA);
    Lead n2 = novoLead('T11 N2', 't11b@exemplo.invalid', cursoA);
    Test.startTest();
    System.runAs(usuario('vesg')) {
      inserir(n1); // o Flow enfileira a unificação no contexto da persona
    }
    System.runAs(usuario('mkt')) {
      inserir(n2);
    }
    Test.stopTest();

    Assert.isTrue(existe(a1.Id) && !existe(n1.Id), 'T11: disparo do VEND_ESG unifica no Lead de outro dono.');
    Assert.isTrue(existe(a2.Id) && !existe(n2.Id), 'T11: disparo do MKT_GLOBAL unifica no Lead de outro dono.');
    Assert.areEqual(dono.Id, ler(a1.Id).OwnerId, 'T11: dono do registro que fica inalterado.');
  }

  // ============================================================ T12–T14 importador

  /** Operador do importador: perfil de quem roda o teste + PS da importação ESG. */
  private static User operadorEsg() {
    return ImportacaoLeadsTestFactory.operador(
      new List<String>{ ImportacaoLeadsTestFactory.PS_BASE, ImportacaoLeadsTestFactory.PS_ESG, 'PS_Marketing_UTM' }
    );
  }

  private static ImportacaoLeadsController.LinhaDTO linha(Integer num, String email, Map<String, String> valores) {
    ImportacaoLeadsController.LinhaDTO d = new ImportacaoLeadsController.LinhaDTO();
    d.numeroLinha = num;
    d.chave = email;
    d.valores = valores;
    return d;
  }

  private static Map<String, String> valores(String nome, String sobrenome, String empresa, String curso) {
    Map<String, String> m = new Map<String, String>{
      'FirstName' => nome,
      'LastName' => sobrenome,
      'Company' => empresa,
      'Curso_de_Interesse__c' => curso
    };
    return m;
  }

  /** Importa as linhas pelo fluxo do controller (iniciar, carregar, classificar, confirmar). */
  private static Id importar(User op, List<ImportacaoLeadsController.LinhaDTO> linhas) {
    Id loteId;
    System.runAs(op) {
      loteId = ImportacaoLeadsController.iniciarLote('ESG_Generico', 'planilha.csv', linhas.size(), null);
      ImportacaoLeadsController.adicionarLinhas(loteId, JSON.serialize(linhas));
      ImportacaoLeadsController.classificar(loteId);
      Test.startTest();
      ImportacaoLeadsController.confirmar(loteId, null);
      Test.stopTest();
    }
    return loteId;
  }

  private static Map<Integer, Importacao_Linha__c> linhasDo(Id loteId) {
    Map<Integer, Importacao_Linha__c> m = new Map<Integer, Importacao_Linha__c>();
    for (Importacao_Linha__c l : [
      SELECT Numero_Linha__c, Resultado_Match__c, Acao__c, Erro__c, Motivo_Invalido__c,
        Resultado_Processamento__c, Lead_Resultante__c, Chave_Normalizada__c
      FROM Importacao_Linha__c
      WHERE Lote__c = :loteId
      WITH SYSTEM_MODE
    ]) {
      m.put(l.Numero_Linha__c.intValue(), l);
    }
    return m;
  }

  @IsTest
  static void t12PlanilhaEsgCriaRejeitaEIgnora() {
    User op = operadorEsg();
    Id fila = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'Fila_Leads_ESG' WITH SYSTEM_MODE LIMIT 1].Id;
    List<ImportacaoLeadsController.LinhaDTO> linhas = new List<ImportacaoLeadsController.LinhaDTO>{
      linha(1, 'maria@exemplo.invalid', valores('Maria', 'Silva', 'Empresa X', COD_A)),
      linha(2, 'joao@exemplo.invalid', valores('João', 'Souza', '', COD_A)),
      linha(3, '', valores('Sem', 'Email', 'Emp', COD_A)),
      linha(4, 'malformado@', valores('Mal', 'Formado', 'Emp', COD_A)),
      linha(5, ' MARIA@exemplo.invalid ', valores('Maria', 'Silva', 'Empresa X', COD_A.toLowerCase())),
      linha(6, 'maria@exemplo.invalid', valores('Maria', 'Silva', 'Empresa X', COD_B)),
      linha(7, 'semsobrenome@exemplo.invalid', valores('Sem', '', 'Emp', COD_A))
    };
    Id loteId = importar(op, linhas);
    Map<Integer, Importacao_Linha__c> r = linhasDo(loteId);

    for (Integer i : new List<Integer>{ 1, 2, 6 }) {
      Assert.areEqual('Criado', r.get(i).Resultado_Processamento__c, 'T12: linha ' + i + ' criada: ' + r.get(i).Erro__c);
    }
    Assert.areEqual('INVALIDO', r.get(3).Resultado_Match__c, 'T12: sem e-mail rejeitada.');
    Assert.isTrue(r.get(3).Erro__c.startsWith('E-mail'), 'T12: motivo cita o e-mail: ' + r.get(3).Erro__c);
    Assert.areEqual('INVALIDO', r.get(4).Resultado_Match__c, 'T12: e-mail malformado rejeitado.');
    Assert.isTrue(r.get(4).Erro__c.startsWith('E-mail'), 'T12: motivo cita o e-mail: ' + r.get(4).Erro__c);
    Assert.areEqual('DUPLICADO_NO_ARQUIVO', r.get(5).Resultado_Match__c, 'T12: repetida no arquivo (mesmo e-mail + curso).');
    Assert.areEqual('INVALIDO', r.get(7).Resultado_Match__c, 'T12: sem Sobrenome rejeitada.');
    Assert.areEqual('Sem Sobrenome — não dá para criar.', r.get(7).Erro__c, 'T12: mensagem do Sobrenome.');

    String statusPadrao = ImportacaoLeadsTestFactory.statusPadrao();
    Map<Id, Lead> criados = new Map<Id, Lead>([
      SELECT Id, RecordType.DeveloperName, Status, LeadSource, OwnerId, Company, Email, ESG_Curso_Interesse__c
      FROM Lead
      WHERE Id IN (SELECT Lead_Resultante__c FROM Importacao_Linha__c WHERE Lote__c = :loteId)
      WITH SYSTEM_MODE
    ]);
    Assert.areEqual(3, criados.size(), 'T12: 3 Leads criados.');
    for (Lead l : criados.values()) {
      Assert.areEqual('ESG', l.RecordType.DeveloperName, 'T12: RT ESG.');
      Assert.areEqual(statusPadrao, l.Status, 'T12: Status Novo.');
      Assert.areEqual('Lista_Outbound', l.LeadSource, 'T12: origem padrão do perfil.');
      Assert.areEqual(fila, l.OwnerId, 'T12: dono Fila_Leads_ESG.');
      Assert.isNotNull(l.ESG_Curso_Interesse__c, 'T12: curso resolvido do texto da planilha.');
    }
    Lead semEmpresa = criados.get(r.get(2).Lead_Resultante__c);
    Assert.areEqual('João Souza', semEmpresa.Company, 'T12: Empresa vazia vira "Nome Sobrenome".');
    Assert.areEqual('joao@exemplo.invalid', semEmpresa.Email, 'T12: e-mail gravado.');
  }

  @IsTest
  static void t13OrigemDaPlanilhaECampanhaPorIdExterno() {
    User op = operadorEsg();
    Campaign c = novaCampanha('T13 Masterclass', 'ESG', 'ESGL2-T13-MC');
    Map<String, String> v = valores('Ana', 'Lima', 'Emp', COD_A);
    v.put('LeadSource', 'Masterclass');
    v.put('UTM_Campaign__c', 'ESGL2-T13-MC');
    Id loteId = importar(op, new List<ImportacaoLeadsController.LinhaDTO>{ linha(1, 'ana13@exemplo.invalid', v) });
    Importacao_Linha__c l = linhasDo(loteId).get(1);
    Assert.areEqual('Criado', l.Resultado_Processamento__c, 'T13: criado: ' + l.Erro__c);
    Lead criado = [SELECT LeadSource, UTM_Campaign__c FROM Lead WHERE Id = :l.Lead_Resultante__c WITH SYSTEM_MODE];
    Assert.areEqual('Masterclass', criado.LeadSource, 'T13: a coluna Origem vence a origem padrão.');
    // Comportamento OBSERVADO e reportado (conflito com a org): UTM_Campaign__c
    // não tem FLS de edição em nenhum PS/perfil; o stripInaccessible do batch
    // (mantido pelo handoff) remove a coluna "Campanha". Sem UTM, o Flow
    // Lead_Vincular_Campanha_Por_UTM não inscreve o Lead.
    Integer membros = [SELECT COUNT() FROM CampaignMember WHERE LeadId = :l.Lead_Resultante__c AND CampaignId = :c.Id WITH SYSTEM_MODE];
    if (criado.UTM_Campaign__c == null) {
      Assert.areEqual(0, membros, 'T13 (observado): coluna Campanha removida pela FLS -> sem inscrição.');
    } else {
      Assert.areEqual(1, membros, 'T13: coluna Campanha -> membro da campanha.');
      Assert.areEqual(
        'Inscrito',
        [SELECT Status FROM CampaignMember WHERE LeadId = :l.Lead_Resultante__c WITH SYSTEM_MODE LIMIT 1].Status,
        'T13: status padrão Inscrito.'
      );
    }
  }

  @IsTest
  static void t13CampanhaPorIdExternoViaFlowUtm() {
    // O caminho Campanha -> UTM -> Flow UTM -> "Inscrito", com o UTM gravado
    // pelo canal que tem acesso (Web-to-Lead/sistema).
    Campaign c = novaCampanha('T13b Masterclass', 'ESG', 'ESGL2-T13B-MC');
    Lead l = novoLead('T13b', 't13b@exemplo.invalid', null);
    l.UTM_Campaign__c = 'ESGL2-T13B-MC';
    inserir(l);
    CampaignMember cm = [SELECT Status, HasResponded FROM CampaignMember WHERE LeadId = :l.Id AND CampaignId = :c.Id WITH SYSTEM_MODE];
    Assert.areEqual('Inscrito', cm.Status, 'T13: membro com o status padrão Inscrito.');
    Assert.isFalse(cm.HasResponded, 'T13: Inscrito não é respondido.');
  }

  @IsTest
  static void t14PlanilhaComInteressadoExistenteCriaEUnifica() {
    User op = operadorEsg();
    Id cursoA = produto(COD_A);
    Lead existente = novoLead('T14 Existente', 'carla@exemplo.invalid', cursoA);
    inserir(existente);
    Id loteId = importar(
      op,
      new List<ImportacaoLeadsController.LinhaDTO>{ linha(1, 'carla@exemplo.invalid', valores('Carla', 'Dias', 'Emp', COD_A)) }
    );
    Importacao_Linha__c l = linhasDo(loteId).get(1);
    Assert.areEqual('Criado', l.Resultado_Processamento__c, 'T14: criado apesar da regra padrão (allowSave): ' + l.Erro__c);
    Assert.isNotNull(l.Lead_Resultante__c, 'T14: Lead_Resultante preenchido.');
    // O Queueable que o Flow enfileira no execute do batch roda no stopTest do
    // importar(). Comportamento observado (teste e E2E): o merge repontua
    // Lead_Resultante__c para o Lead que fica.
    Assert.isTrue(existe(existente.Id), 'T14: o existente fica.');
    Assert.areEqual(existente.Id, l.Lead_Resultante__c, 'T14: Lead_Resultante passa a apontar para o existente.');
    Assert.areEqual(
      1,
      [SELECT COUNT() FROM Lead WHERE Email = 'carla@exemplo.invalid' WITH SYSTEM_MODE],
      'T14: o Lead da planilha é unificado no existente.'
    );
    Assert.areEqual('Carla', ler(existente.Id).FirstName, 'T14: nome em branco preenchido.');
  }

  // ============================================================ T15 regressão de chave

  @IsTest
  static void t15ChavesCnpjECpfInalteradas() {
    Assert.areEqual('11222333000181', ImportacaoLeadsDocumento.normalizar('11.222.333/0001-81', 'CNPJ'), 'T15: CNPJ igual.');
    Assert.areEqual('12345678909', ImportacaoLeadsDocumento.normalizar('123.456.789-09', 'CPF'), 'T15: CPF igual.');
    Assert.isNull(ImportacaoLeadsDocumento.motivoInvalido('11.222.333/0001-81', 'CNPJ'), 'T15: CNPJ válido.');
    Assert.areEqual('DV_INVALIDO', ImportacaoLeadsDocumento.motivoInvalido('11.222.333/0001-82', 'CNPJ'), 'T15: DV CNPJ.');
    Assert.areEqual('NOTACAO_CIENTIFICA', ImportacaoLeadsDocumento.motivoInvalido('4,53413E+13', 'CNPJ'), 'T15: notação.');
    Assert.areEqual('ana@x.com', ImportacaoLeadsDocumento.normalizar('  Ana@X.com ', 'EMAIL'), 'EMAIL normalizado.');
    Assert.isNull(ImportacaoLeadsDocumento.motivoInvalido('ana@x.com', 'EMAIL'), 'EMAIL válido.');
    Assert.areEqual('CHAVE_AUSENTE', ImportacaoLeadsDocumento.motivoInvalido('  ', 'EMAIL'), 'EMAIL vazio.');
    Assert.areEqual('TAMANHO_INVALIDO', ImportacaoLeadsDocumento.motivoInvalido('ana@x', 'EMAIL'), 'EMAIL sem domínio.');
    Assert.areEqual(
      'TAMANHO_INVALIDO',
      ImportacaoLeadsDocumento.motivoInvalido('a'.repeat(75) + '@x.com', 'EMAIL'),
      'EMAIL com mais de 80 caracteres.'
    );
  }

  // ============================================================ T16–T17 campanha

  @IsTest
  static void t16CampanhaEsgGanhaStatusInscritoEParticipou() {
    Campaign esg = novaCampanha('T16 ESG', 'ESG', null);
    Campaign sol = novaCampanha('T16 SOL', 'SOL', null);

    Map<String, CampaignMemberStatus> s = statusDe(esg.Id);
    Assert.isTrue(s.containsKey('Inscrito') && s.containsKey('Participou'), 'T16: Inscrito e Participou criados: ' + s.keySet());
    Assert.isTrue(s.get('Inscrito').IsDefault, 'T16: Inscrito é o padrão.');
    Assert.isFalse(s.get('Inscrito').HasResponded, 'T16: Inscrito não respondido.');
    Assert.isTrue(s.get('Participou').HasResponded, 'T16: Participou respondido.');
    Assert.areEqual(2, s.size(), 'T16: nenhum Sent/Responded sobra: ' + s.keySet());

    // LIMITE MEDIDO: em teste Apex a campanha nasce sem os status padrão
    // (Sent/Responded). A exclusão deles é provada no E2E da org.
    Map<String, CampaignMemberStatus> padrao = statusDe(sol.Id);
    Assert.isFalse(padrao.containsKey('Inscrito') || padrao.containsKey('Participou'), 'T16: campanha SOL não ganha os status ESG.');

    System.runAs(usuario('mkt')) {
      update as system new Campaign(Id = sol.Id, Unidade__c = 'ESG');
    }
    Map<String, CampaignMemberStatus> mudou = statusDe(sol.Id);
    Assert.isTrue(mudou.containsKey('Inscrito') && mudou.containsKey('Participou'), 'T16: Unidade -> ESG cria os status.');
    Assert.areEqual(2, mudou.size(), 'T16: status padrão removidos: ' + mudou.keySet());

    // Rodar de novo (sair e voltar para ESG) não duplica.
    System.runAs(usuario('mkt')) {
      update as system new Campaign(Id = sol.Id, Unidade__c = 'SOL');
      update as system new Campaign(Id = sol.Id, Unidade__c = 'ESG');
    }
    Assert.areEqual(2, statusDe(sol.Id).size(), 'T16: idempotente, sem duplicar.');
  }

  @IsTest
  static void t16CampanhaCriadaPeloMarketingEmModoUsuario() {
    Campaign c = new Campaign(Name = PREFIXO + ' T16 user mode', IsActive = true, Type = 'Masterclass', Unidade__c = 'ESG');
    System.runAs(usuario('mkt')) {
      insert as user c;
    }
    Assert.areEqual(2, statusDe(c.Id).size(), 'T16: MKT_GLOBAL cria a campanha ESG (user mode) e os status são gerados.');
  }

  @IsTest
  static void t17PresencaMarcadaSoNaCampanhaCerta() {
    Campaign c1 = novaCampanha('T17 C1', 'ESG', null);
    Campaign c2 = novaCampanha('T17 C2', 'ESG', null);
    Lead l = novoLead('T17', 't17@exemplo.invalid', null);
    inserir(l);
    insert as system new List<CampaignMember>{
      new CampaignMember(CampaignId = c1.Id, LeadId = l.Id),
      new CampaignMember(CampaignId = c2.Id, LeadId = l.Id)
    };
    List<CampaignMember> ms = [SELECT Id, CampaignId, Status, HasResponded FROM CampaignMember WHERE LeadId = :l.Id WITH SYSTEM_MODE];
    Assert.areEqual(2, ms.size(), 'T17: duas inscrições.');
    for (CampaignMember m : ms) {
      Assert.areEqual('Inscrito', m.Status, 'T17: inscrição nasce Inscrito.');
      Assert.isFalse(m.HasResponded, 'T17: não respondido.');
    }
    CampaignMember naSegunda = ms[0].CampaignId == c2.Id ? ms[0] : ms[1];
    System.runAs(usuario('mkt')) {
      update as system new CampaignMember(Id = naSegunda.Id, Status = 'Participou');
    }
    for (CampaignMember m : [SELECT CampaignId, HasResponded FROM CampaignMember WHERE LeadId = :l.Id WITH SYSTEM_MODE]) {
      Assert.areEqual(m.CampaignId == c2.Id, m.HasResponded, 'T17: só a segunda fica respondida.');
    }
  }

  // ============================================================ T18 FLS

  @IsTest
  static void t18FlsDaUnidadeDaCampanhaPorPersona() {
    // FLS estrutural (describe): leitura para MKT_GLOBAL e VEND_ESG, nada para VEND_SOL.
    Map<String, Boolean> leitura = new Map<String, Boolean>{ 'mkt' => true, 'vesg' => true, 'vsol' => false };
    for (String apelido : leitura.keySet()) {
      System.runAs(usuario(apelido)) {
        Assert.areEqual(
          leitura.get(apelido),
          Campaign.Unidade__c.getDescribe().isAccessible(),
          'T18: leitura de Campaign.Unidade__c para ' + apelido
        );
        Assert.isTrue(Schema.SObjectType.Campaign.isAccessible(), 'T18: leitura de Campaign para ' + apelido);
      }
    }
    // Edição efetiva: só quem edita Campaign no objeto (perfil Marketing User).
    System.runAs(usuario('mkt')) {
      Assert.isTrue(Campaign.Unidade__c.getDescribe().isUpdateable(), 'T18: MKT_GLOBAL edita a Unidade.');
      Assert.isTrue(Schema.SObjectType.Campaign.isCreateable(), 'T18: Marketing cria Campaign.');
    }
    // VEND_ESG: FLS de edição concedida no PS_ESG_Comercial, mas o perfil
    // Standard User só LÊ Campaign (achado de acesso reportado no pacote).
    System.runAs(usuario('vesg')) {
      Assert.isFalse(Schema.SObjectType.Campaign.isUpdateable(), 'T18 (observado): vendedor não edita Campaign no objeto.');
    }
    FieldPermissions fp = [
      SELECT PermissionsRead, PermissionsEdit
      FROM FieldPermissions
      WHERE Parent.Name = 'PS_ESG_Comercial' AND Field = 'Campaign.Unidade__c'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    Assert.isTrue(fp.PermissionsRead && fp.PermissionsEdit, 'T18: PS_ESG_Comercial com leitura e edição da Unidade.');
  }
}
