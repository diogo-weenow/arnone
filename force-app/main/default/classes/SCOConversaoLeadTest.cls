/**
 * CLICKUP-12122 (US-05) — Conversão do Lead em Oportunidade da S Company.
 *
 * Cobre a VR Lead.SCO_Conversao_Exige_Reuniao_Realizada, a VR
 * Opportunity.SCO_Conversao_Exige_Tipo_SCO, a mapping de conversão (LeadConvertSettings),
 * o Flow before-save SCO_Oportunidade_Conversao_Ajustes (etapa e dono), o Flow after-save
 * SCO_Lead_Conversao_Copiar_Dados (data de criação do Lead e nº de colaboradores), a
 * regra de duplicidade Conta_CNPJ_Unico na conversão, a tarefa "Emitir proposta" do
 * CLICKUP-12144, o isolamento de outra BU, o volume e a FLS somente leitura do PS_SCO_Comercial.
 *
 * Tipo de registro da Oportunidade: o Database.convertLead não escolhe tipo e usa o padrão
 * do usuário. Nenhum perfil da org tem tipo de Oportunidade visível; o tipo vem só do PS da
 * BU. As personas S Company recebem só o PS_SCO_Comercial (+ PS_Cargo_Vendedor), que dá um
 * único tipo de Oportunidade, o S.Company, e a conversão cria a Oportunidade nesse tipo (mesmo
 * mecanismo provado em AcessoPorBUTest para a SOL). Nenhum perfil é alterado.
 *
 * API 67: o teste roda no contexto do usuário; o admin não tem FLS nos campos de BU. A massa
 * usa "as system" e toda leitura de conferência usa WITH SYSTEM_MODE; o acesso por persona é
 * provado com System.runAs + AccessLevel.USER_MODE. Leads SCO usam origem Lista_Outbound
 * (fora do rodízio do CLICKUP-12157) e dono = Executivo, que converte.
 */
@IsTest
private class SCOConversaoLeadTest {
  private static final String MSG_REUNIAO = 'Registre a data da reunião realizada antes de converter.';
  private static final String MSG_TIPO = 'Na conversão de um Lead S Company, escolha o tipo de oportunidade S.Company.';
  private static final String MSG_CNPJ_DUPLICADO = 'Já existe uma Conta com este CNPJ. Use a Conta existente.';
  private static final String CNPJ_EXISTENTE = '11222333000181';
  private static final String CONTA_EXISTENTE = 'T12122 Conta SOL existente';
  private static final String TIPO_PROPOSTA = 'Emissão de proposta';
  private static final List<String> CAMPOS_ORIGEM = new List<String>{
    'SCO_BDR_Responsavel__c',
    'SCO_Executivo_Responsavel__c',
    'SCO_Data_Criacao_Lead__c',
    'SCO_Data_Reuniao_Realizada__c',
    'SCO_CNPJ__c',
    'SCO_Colaboradores__c'
  };
  private static final Id RT_LEAD_SCO = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName()
    .get('SCO')
    .getRecordTypeId();
  private static Map<String, User> cacheUsuarios;

  @TestSetup
  static void semear() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      List<User> sco = new List<User>{
        novoUsuario('exec', 'Comercial_SCO'),
        novoUsuario('bdr', 'Comercial_SCO'),
        novoUsuario('inativo', 'Comercial_SCO')
      };
      User adv = novoUsuario('adv', 'Comercial_ADV');
      User esg = novoUsuario('esg', 'Comercial_ESG');
      List<User> todos = new List<User>(sco);
      todos.add(adv);
      todos.add(esg);
      insert as system todos;

      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_ADV_Comercial', 'PS_ESG_Comercial', 'PS_Cargo_Vendedor')
      ]) {
        ps.put(p.Name, p.Id);
      }
      System.assertEquals(4, ps.size(), 'PS_SCO/ADV/ESG_Comercial e PS_Cargo_Vendedor precisam existir.');
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (User u : sco) {
        psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_SCO_Comercial')));
        psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')));
      }
      psas.add(new PermissionSetAssignment(AssigneeId = adv.Id, PermissionSetId = ps.get('PS_ADV_Comercial')));
      psas.add(new PermissionSetAssignment(AssigneeId = adv.Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')));
      psas.add(new PermissionSetAssignment(AssigneeId = esg.Id, PermissionSetId = ps.get('PS_ESG_Comercial')));
      psas.add(new PermissionSetAssignment(AssigneeId = esg.Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')));
      insert as system psas;

      // Executivo inativo (T5): desativado depois de criado.
      update as system new User(Id = sco[2].Id, IsActive = false);
    }
    // Conta de outra BU com o CNPJ que os Leads de T3/T4 repetem.
    insert as system new Account(Name = CONTA_EXISTENTE, CNPJ__c = CNPJ_EXISTENTE);
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'T12122',
      LastName = 'Conv ' + apelido,
      CommunityNickname = ('t12122' + apelido + unico).left(40),
      Alias = ('t2' + apelido).left(8),
      Email = 't12122.' + apelido + '@arnone.invalid',
      Username = 't12122.' + apelido + unico + '@arnone.conversao.test.invalid',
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
      for (User u : [SELECT Id, IsActive, LastName FROM User WHERE FirstName = 'T12122' WITH SYSTEM_MODE]) {
        cacheUsuarios.put(u.LastName.removeStart('Conv '), u);
      }
    }
    return cacheUsuarios.get(apelido);
  }

  private static Id rtLead(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id contaExistente() {
    return [SELECT Id FROM Account WHERE Name = :CONTA_EXISTENTE WITH SYSTEM_MODE LIMIT 1].Id;
  }

  /** CNPJ de 14 dígitos distinto por índice (a normalização não valida dígito verificador). */
  private static String cnpj(Integer i) {
    return '9' + String.valueOf(i).leftPad(9, '0') + '0001';
  }

  /** Lead SCO pronto para converter: dono = Executivo, BDR, CNPJ, 120 colaboradores. */
  private static Lead novoLeadSco(String sufixo, String cnpjLead, Date reuniao, Id executivoId) {
    return new Lead(
      RecordTypeId = RT_LEAD_SCO,
      FirstName = 'T12122',
      LastName = 'Lead ' + sufixo,
      Company = 'T12122 Empresa ' + sufixo,
      LeadSource = 'Lista_Outbound',
      Status = 'Em contato',
      OwnerId = usuario('exec').Id,
      SCO_BDR_Responsavel__c = usuario('bdr').Id,
      SCO_Executivo_Responsavel__c = executivoId,
      SCO_Data_Reuniao_Realizada__c = reuniao,
      CNPJ__c = cnpjLead,
      NumberOfEmployees = 120
    );
  }

  private static Lead inserir(Lead l) {
    insert as system l;
    return l;
  }

  private static Database.LeadConvert conversao(Id leadId, Id donoId, Id contaId) {
    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(leadId);
    lc.setConvertedStatus('Convertido');
    lc.setOwnerId(donoId);
    if (contaId != null) {
      lc.setAccountId(contaId);
    }
    return lc;
  }

  /** Converte como o Executivo (persona S Company), sem allOrNone. */
  private static List<Database.LeadConvertResult> converterComo(User u, List<Database.LeadConvert> lcs) {
    List<Database.LeadConvertResult> rs;
    System.runAs(u) {
      rs = Database.convertLead(lcs, false);
    }
    return rs;
  }

  private static Database.LeadConvertResult converterComo(User u, Database.LeadConvert lc) {
    return converterComo(u, new List<Database.LeadConvert>{ lc })[0];
  }

  private static String erros(Database.LeadConvertResult r) {
    List<String> ms = new List<String>();
    for (Database.Error e : r.getErrors()) {
      ms.add(e.getMessage());
    }
    return String.join(ms, ' | ');
  }

  private static Opportunity oportunidade(Id oppId) {
    return [
      SELECT
        Id,
        OwnerId,
        StageName,
        RecordTypeId,
        AccountId,
        LeadSource,
        SCO_BDR_Responsavel__c,
        SCO_Executivo_Responsavel__c,
        SCO_Data_Criacao_Lead__c,
        SCO_Data_Reuniao_Realizada__c,
        SCO_CNPJ__c,
        SCO_Colaboradores__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  // ============================================================ T1

  /** T1. Conversão com reunião realizada: Conta, Contato e Oportunidade S.Company completa. */
  @IsTest
  static void t1ConversaoCompleta() {
    User exec = usuario('exec');
    User bdr = usuario('bdr');
    Date reuniao = Date.today().addDays(-2);
    Lead l = inserir(novoLeadSco('T1', '12345678000195', reuniao, exec.Id));
    Datetime criadoEm = [SELECT CreatedDate FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE].CreatedDate;

    Test.startTest();
    // Dono escolhido na conversão = BDR: o flow troca para o Executivo ativo.
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, bdr.Id, null));
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T1: a conversão deve passar: ' + erros(r));
    Assert.isNotNull(r.getAccountId(), 'T1: Conta criada.');
    Assert.isNotNull(r.getContactId(), 'T1: Contato criado.');
    Opportunity o = oportunidade(r.getOpportunityId());
    Assert.areEqual(rtOpp('SCO'), o.RecordTypeId, 'T1: Oportunidade S.Company.');
    Assert.areEqual('Oportunidade', o.StageName, 'T1: etapa "Oportunidade".');
    Assert.areEqual(exec.Id, o.OwnerId, 'T1: dono = Executivo responsável (ativo).');
    Assert.areEqual('Lista_Outbound', o.LeadSource, 'T1: Origem do Lead copiada (mapping padrão).');
    Assert.areEqual(bdr.Id, o.SCO_BDR_Responsavel__c, 'T1: BDR responsável copiado.');
    Assert.areEqual(exec.Id, o.SCO_Executivo_Responsavel__c, 'T1: Executivo responsável copiado.');
    Assert.areEqual(reuniao, o.SCO_Data_Reuniao_Realizada__c, 'T1: data da reunião copiada.');
    Assert.areEqual('12345678000195', o.SCO_CNPJ__c, 'T1: CNPJ copiado.');
    Assert.areEqual(criadoEm, o.SCO_Data_Criacao_Lead__c, 'T1: data de criação do Lead = Lead.CreatedDate.');
    Assert.areEqual(120, o.SCO_Colaboradores__c, 'T1: nº de colaboradores = Lead.NumberOfEmployees.');
    Opportunity datas = [
      SELECT SCO_Data_Emissao_Proposta__c, SCO_Data_Decisao__c, IsClosed
      FROM Opportunity
      WHERE Id = :o.Id
      WITH SYSTEM_MODE
    ];
    Assert.isFalse(datas.IsClosed, 'T1: Oportunidade aberta.');
    Assert.isNull(datas.SCO_Data_Emissao_Proposta__c, 'T1: a etapa de origem da conversão não carimba emissão (12146).');
    Assert.isNull(datas.SCO_Data_Decisao__c, 'T1: a etapa de origem da conversão não carimba decisão (12146).');
    Account a = [SELECT CNPJ__c, CNPJ_Normalizado__c FROM Account WHERE Id = :r.getAccountId() WITH SYSTEM_MODE];
    Assert.areEqual('12345678000195', a.CNPJ__c, 'T1: CNPJ do Lead na Conta, sem máscara (decisão 2a).');
    Assert.areEqual('12345678000195', a.CNPJ_Normalizado__c, 'T1: chave normalizada igual.');
    Lead depois = [SELECT IsConverted, Status FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE];
    Assert.isTrue(depois.IsConverted, 'T1: Lead convertido.');
    Assert.areEqual('Convertido', depois.Status, 'T1: status "Convertido".');
  }

  // ============================================================ T1b (fix 02/12)

  /**
   * T1b (CLICKUP-12122 fix 02/12). A conversão não grava a data da decisão nem a de emissão.
   * Persona: Executivo só com PS_SCO_Comercial (+ PS_Cargo_Vendedor), tipo S.Company padrão.
   * O SCO_Oportunidade_Conversao_Ajustes (triggerOrder 1400) força "Oportunidade" antes do
   * SCO_Oportunidade_Datas_Etapa (1500), que então não vê etapa fechada na criação.
   */
  @IsTest
  static void conversaoNaoGravaDataDecisao() {
    User exec = usuario('exec');
    Lead l = inserir(novoLeadSco('T1b', '23456789000105', Date.today().addDays(-1), exec.Id));

    Test.startTest();
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, exec.Id, null));
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T1b: a conversão deve passar: ' + erros(r));
    Opportunity o = [
      SELECT StageName, RecordTypeId, SCO_Data_Decisao__c, SCO_Data_Emissao_Proposta__c
      FROM Opportunity
      WHERE Id = :r.getOpportunityId()
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(rtOpp('SCO'), o.RecordTypeId, 'T1b: Oportunidade S.Company.');
    Assert.areEqual('Oportunidade', o.StageName, 'T1b: a Oportunidade nasce em "Oportunidade".');
    Assert.isNull(o.SCO_Data_Decisao__c, 'T1b: a conversão não grava a data da decisão.');
    Assert.isNull(o.SCO_Data_Emissao_Proposta__c, 'T1b: a conversão não grava a data de emissão.');

    // Parte 2: estado de chegada da conversão pela tela. O debug log da conversão real na
    // ArnoneDev (02/12) mostra a Oportunidade entrando nos before-save com StageName = "Ganho"
    // (IsClosed = true), RT S.Company e a data da reunião realizada copiada pela mapping. O
    // Database.convertLead da persona chega em "Oportunidade" e não reproduz esse estado, então
    // o insert abaixo o reproduz: mesmo marcador de conversão, mesma etapa fechada.
    Opportunity viaTela = new Opportunity(
      Name = 'T12122 Conversao pela tela',
      RecordTypeId = rtOpp('SCO'),
      StageName = 'Ganho',
      CloseDate = Date.today().addDays(30),
      AccountId = r.getAccountId(),
      OwnerId = exec.Id,
      SCO_Executivo_Responsavel__c = exec.Id,
      SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-1)
    );
    System.runAs(exec) {
      insert as system viaTela;
    }
    Opportunity t = [
      SELECT StageName, SCO_Data_Decisao__c, SCO_Data_Emissao_Proposta__c
      FROM Opportunity
      WHERE Id = :viaTela.Id
      WITH SYSTEM_MODE
    ];
    Assert.areEqual('Oportunidade', t.StageName, 'T1b tela: a etapa forçada vale na criação.');
    Assert.isNull(t.SCO_Data_Decisao__c, 'T1b tela: etapa fechada de chegada não grava a data da decisão.');
    Assert.isNull(t.SCO_Data_Emissao_Proposta__c, 'T1b tela: nem a data de emissão.');
  }

  // ============================================================ T2

  /** T2. Lead SCO sem a data da reunião realizada não converte. */
  @IsTest
  static void t2SemReuniaoRealizadaBloqueia() {
    User exec = usuario('exec');
    Lead l = inserir(novoLeadSco('T2', '22345678000195', null, exec.Id));

    Test.startTest();
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, exec.Id, null));
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T2: a conversão deve ser recusada.');
    Assert.isTrue(erros(r).contains(MSG_REUNIAO), 'T2: mensagem da VR. Veio: ' + erros(r));
    Assert.isFalse([SELECT IsConverted FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE].IsConverted, 'T2: Lead não convertido.');
    Assert.areEqual(
      0,
      [SELECT COUNT() FROM Opportunity WHERE Name LIKE 'T12122 Empresa T2%' WITH SYSTEM_MODE],
      'T2: nenhuma Oportunidade.'
    );
  }

  // ============================================================ T3 / T4

  /** T3. Conversão na Conta existente de outra BU (mesmo CNPJ): nenhuma Conta nova. */
  @IsTest
  static void t3ContaExistenteDeOutraBu() {
    User exec = usuario('exec');
    Id conta = contaExistente();
    Lead l = inserir(novoLeadSco('T3', CNPJ_EXISTENTE, Date.today().addDays(-1), exec.Id));
    Integer contasAntes = [SELECT COUNT() FROM Account WITH SYSTEM_MODE];

    Test.startTest();
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, exec.Id, conta));
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T3: a conversão na Conta existente deve passar: ' + erros(r));
    Assert.areEqual(conta, r.getAccountId(), 'T3: usa a Conta existente.');
    Assert.areEqual(contasAntes, [SELECT COUNT() FROM Account WITH SYSTEM_MODE], 'T3: nenhuma Conta nova.');
    Assert.areEqual(conta, oportunidade(r.getOpportunityId()).AccountId, 'T3: Oportunidade ligada à Conta existente.');
    Assert.areEqual(
      CNPJ_EXISTENTE,
      [SELECT CNPJ__c FROM Account WHERE Id = :conta WITH SYSTEM_MODE].CNPJ__c,
      'T3: o CNPJ da Conta existente não muda.'
    );
  }

  /** T4. Criar Conta nova com CNPJ que já existe noutra Conta: recusa pela Conta_CNPJ_Unico. */
  @IsTest
  static void t4ContaNovaComCnpjExistenteBloqueia() {
    User exec = usuario('exec');
    Lead l = inserir(novoLeadSco('T4', CNPJ_EXISTENTE, Date.today().addDays(-1), exec.Id));
    Integer contasAntes = [SELECT COUNT() FROM Account WITH SYSTEM_MODE];

    Test.startTest();
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, exec.Id, null));
    Test.stopTest();

    Assert.isFalse(r.isSuccess(), 'T4: a conversão criando Conta duplicada deve ser recusada.');
    Assert.isTrue(erros(r).contains(MSG_CNPJ_DUPLICADO), 'T4: mensagem da regra Conta_CNPJ_Unico. Veio: ' + erros(r));
    Assert.areEqual(contasAntes, [SELECT COUNT() FROM Account WITH SYSTEM_MODE], 'T4: nenhuma Conta nova.');
    Assert.isFalse([SELECT IsConverted FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE].IsConverted, 'T4: Lead não convertido.');
  }

  // ============================================================ T5 / T6

  /** T5. Executivo inativo: o dono é o escolhido na conversão. */
  @IsTest
  static void t5ExecutivoInativoMantemDonoEscolhido() {
    User exec = usuario('exec');
    User bdr = usuario('bdr');
    User inativo = usuario('inativo');
    Assert.isFalse(inativo.IsActive, 'Pré-condição: Executivo inativo.');
    Lead l = inserir(novoLeadSco('T5', '52345678000195', Date.today().addDays(-1), inativo.Id));

    Test.startTest();
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, bdr.Id, null));
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T5: a conversão deve passar: ' + erros(r));
    Opportunity o = oportunidade(r.getOpportunityId());
    Assert.areEqual(bdr.Id, o.OwnerId, 'T5: dono = escolhido na conversão (Executivo inativo).');
    Assert.areEqual(inativo.Id, o.SCO_Executivo_Responsavel__c, 'T5: o Executivo é copiado mesmo inativo.');
    Assert.areEqual('Oportunidade', o.StageName, 'T5: etapa forçada mesmo assim.');
  }

  /** T6. A tarefa "Emitir proposta" (CLICKUP-12144) nasce para o Executivo, dono da Oportunidade. */
  @IsTest
  static void t6TarefaEmitirPropostaDoExecutivo() {
    User exec = usuario('exec');
    User bdr = usuario('bdr');
    Lead l = inserir(novoLeadSco('T6', '62345678000195', Date.today().addDays(-1), exec.Id));

    Test.startTest();
    Database.LeadConvertResult r = converterComo(exec, conversao(l.Id, bdr.Id, null));
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T6: a conversão deve passar: ' + erros(r));
    List<Task> ts = [
      SELECT OwnerId, WhatId, Subject
      FROM Task
      WHERE WhatId = :r.getOpportunityId() AND SCO_Tipo_Tarefa__c = :TIPO_PROPOSTA
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(1, ts.size(), 'T6: uma tarefa "Emitir proposta".');
    Assert.areEqual(exec.Id, ts[0].OwnerId, 'T6: tarefa do Executivo (dono ajustado na criação da Oportunidade).');
    Assert.areEqual(oportunidade(r.getOpportunityId()).OwnerId, ts[0].OwnerId, 'T6: tarefa do dono da Oportunidade.');
  }

  // ============================================================ T7

  /** T7. Oportunidade de outro tipo marcada como vinda de Lead S Company: recusada; S.Company passa. */
  @IsTest
  static void t7OutroTipoBloqueia() {
    Id conta = contaExistente();
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'T12122 Opp SOL',
      AccountId = conta,
      CloseDate = Date.today().addDays(30),
      StageName = 'Diagnóstico',
      SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-1)
    );
    Opportunity sco = new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'T12122 Opp SCO',
      AccountId = conta,
      CloseDate = Date.today().addDays(30),
      StageName = 'Oportunidade',
      SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-1)
    );

    Test.startTest();
    Database.SaveResult rSol = Database.insert(sol, false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult rSco = Database.insert(sco, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    Assert.isFalse(rSol.isSuccess(), 'T7: Oportunidade SOL com a marca de Lead S Company é recusada.');
    Assert.isTrue(
      rSol.getErrors()[0].getMessage().contains(MSG_TIPO),
      'T7: mensagem da VR. Veio: ' + rSol.getErrors()[0].getMessage()
    );
    Assert.isTrue(rSco.isSuccess(), 'T7: a mesma Oportunidade em S.Company passa: ' + rSco.getErrors());
  }

  // ============================================================ T8

  /**
   * T8. Lead ADV (conversão nativa) sem Oportunidade: nenhuma regra SCO dispara e o CNPJ
   * vai para a Conta (efeito global esperado da mapping).
   *
   * Achado pré-existente, fora do escopo: a conversão ADV COM Oportunidade pela API é barrada
   * pela VR ADV_Classificacao_Exige_Preenchimento, porque o Funil_ADV não tem etapa padrão e a
   * Oportunidade não nasce em "Oportunidade Recebida". O isolamento da Oportunidade de outra BU
   * na conversão é provado em T8b, com a BU ESG.
   */
  @IsTest
  static void t8OutraBuNaoEAfetada() {
    User adv = usuario('adv');
    Lead l = inserir(
      new Lead(
        RecordTypeId = rtLead('ADV'),
        FirstName = 'T12122',
        LastName = 'Lead ADV',
        Company = 'T12122 Empresa ADV',
        Status = 'Novo',
        OwnerId = adv.Id,
        CNPJ__c = '82345678000195',
        NumberOfEmployees = 40
      )
    );

    Test.startTest();
    Database.LeadConvert lc = conversao(l.Id, adv.Id, null);
    lc.setConvertedStatus('Qualificado');
    lc.setDoNotCreateOpportunity(true);
    Database.LeadConvertResult r = converterComo(adv, lc);
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T8: a conversão ADV não pode ser barrada por regra SCO: ' + erros(r));
    Assert.isNull(r.getOpportunityId(), 'T8: sem Oportunidade.');
    Assert.areEqual(
      '82345678000195',
      [SELECT CNPJ__c FROM Account WHERE Id = :r.getAccountId() WITH SYSTEM_MODE].CNPJ__c,
      'T8: o CNPJ vai para a Conta (efeito global esperado da mapping).'
    );
  }

  /** T8b. Lead ESG (conversão nativa) com Oportunidade: nada SCO dispara nem é copiado. */
  @IsTest
  static void t8bOportunidadeDeOutraBuNaoEAfetada() {
    User esg = usuario('esg');
    Lead l = inserir(
      new Lead(
        RecordTypeId = rtLead('ESG'),
        FirstName = 'T12122',
        LastName = 'Lead ESG',
        Company = 'T12122 Empresa ESG',
        // ESG_Lead_Exige_Email (CLICKUP-12709): Lead da ESG Academy exige e-mail.
        Email = 't12122.lead.esg@exemplo.invalid',
        Status = 'Novo',
        OwnerId = esg.Id,
        CNPJ__c = '83345678000195',
        NumberOfEmployees = 40
      )
    );
    // Massa L4 (CLICKUP-12728, ESG): converter Lead ESG exige SQL com curso (com preço no
    // Catálogo Instituto Global ESG), sinal e tipo. A distribuição da L3 troca o dono ao
    // entrar em SQL; o dono original volta antes da conversão.
    Product2 cursoEsg = new Product2(Name = 'T12122 Curso ESG', ProductCode = 'T12122-ESG', Unidade__c = 'ESG', IsActive = true);
    insert as system cursoEsg;
    Pricebook2 catalogoEsg = new Pricebook2(Name = 'Catálogo Instituto Global ESG', IsActive = true);
    insert as system catalogoEsg;
    insert as system new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = cursoEsg.Id, UnitPrice = 1000, IsActive = true);
    insert as system new PricebookEntry(Pricebook2Id = catalogoEsg.Id, Product2Id = cursoEsg.Id, UnitPrice = 1000, IsActive = true);
    update as system new Lead(
      Id = l.Id,
      Status = 'Qualificado_SQL',
      ESG_Curso_Interesse__c = cursoEsg.Id,
      ESG_Sinal_Intencao__c = 'Pediu_Especialista',
      ESG_Tipo_Cliente__c = 'PJ'
    );
    update as system new Lead(Id = l.Id, OwnerId = esg.Id);

    Test.startTest();
    Database.LeadConvert lc = conversao(l.Id, esg.Id, null);
    // CLICKUP-12709: a ESG usa o processo Captacao_ESG, cujo status convertido é Convertido.
    lc.setConvertedStatus('Convertido');
    Database.LeadConvertResult r = converterComo(esg, lc);
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T8b: a conversão ESG não pode ser barrada por regra SCO: ' + erros(r));
    Opportunity o = oportunidade(r.getOpportunityId());
    Assert.areEqual(rtOpp('ESG'), o.RecordTypeId, 'T8b: Oportunidade ESG.');
    Assert.areEqual(esg.Id, o.OwnerId, 'T8b: dono não é alterado.');
    Assert.areNotEqual('Oportunidade', o.StageName, 'T8b: etapa SCO não é forçada.');
    for (String campo : CAMPOS_ORIGEM) {
      if (campo == 'SCO_CNPJ__c') {
        continue; // a mapping copia o CNPJ do Lead em qualquer BU (campo sem efeito fora da SCO)
      }
      Assert.isNull(o.get(campo), 'T8b: ' + campo + ' fica vazio em outra BU.');
    }
    Assert.areEqual(
      '83345678000195',
      [SELECT CNPJ__c FROM Account WHERE Id = :r.getAccountId() WITH SYSTEM_MODE].CNPJ__c,
      'T8b: o CNPJ vai para a Conta.'
    );
  }

  // ============================================================ T9

  /** T9. Oportunidade SCO criada à mão, sem conversão: etapa e dono não são forçados. */
  @IsTest
  static void t9CriacaoManualNaoEAfetada() {
    User exec = usuario('exec');
    User bdr = usuario('bdr');
    Opportunity o = new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'T12122 Opp manual',
      AccountId = contaExistente(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Proposta em Emissão',
      OwnerId = bdr.Id,
      SCO_Executivo_Responsavel__c = exec.Id
    );

    Test.startTest();
    insert as system o;
    Test.stopTest();

    Opportunity depois = oportunidade(o.Id);
    Assert.areEqual('Proposta em Emissão', depois.StageName, 'T9: etapa não é forçada sem a marca de conversão.');
    Assert.areEqual(bdr.Id, depois.OwnerId, 'T9: dono não é trocado sem a marca de conversão.');
    Assert.isNull(depois.SCO_Data_Criacao_Lead__c, 'T9: nada é copiado sem conversão.');
  }

  // ============================================================ T10

  /** T10. Volume: 50 conversões num único Database.convertLead. */
  @IsTest
  static void t10Volume50() {
    User exec = usuario('exec');
    User bdr = usuario('bdr');
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 50; i++) {
      leads.add(novoLeadSco('Vol ' + i, cnpj(i), Date.today().addDays(-1), exec.Id));
    }
    insert as system leads;
    List<Database.LeadConvert> lcs = new List<Database.LeadConvert>();
    for (Lead l : leads) {
      lcs.add(conversao(l.Id, bdr.Id, null));
    }

    Test.startTest();
    List<Database.LeadConvertResult> rs = converterComo(exec, lcs);
    Test.stopTest();

    Set<Id> opps = new Set<Id>();
    for (Database.LeadConvertResult r : rs) {
      Assert.isTrue(r.isSuccess(), 'T10: todas convertem: ' + erros(r));
      opps.add(r.getOpportunityId());
    }
    Assert.areEqual(
      50,
      [
        SELECT COUNT()
        FROM Opportunity
        WHERE
          Id IN :opps
          AND OwnerId = :exec.Id
          AND StageName = 'Oportunidade'
          AND SCO_Colaboradores__c = 120
          AND SCO_Data_Criacao_Lead__c != NULL
        WITH SYSTEM_MODE
      ],
      'T10: as 50 Oportunidades com dono, etapa e dados copiados.'
    );
    Assert.areEqual(
      50,
      [SELECT COUNT() FROM Task WHERE WhatId IN :opps AND SCO_Tipo_Tarefa__c = :TIPO_PROPOSTA WITH SYSTEM_MODE],
      'T10: uma tarefa "Emitir proposta" por Oportunidade.'
    );
  }

  // ============================================================ T11

  /** T11. Persona: o Executivo lê os 6 campos e não os edita (estrutural e efetivo). */
  @IsTest
  static void t11AcessoSomenteLeituraDoExecutivo() {
    User exec = usuario('exec');
    Opportunity o = new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'T12122 Opp acesso',
      AccountId = contaExistente(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Oportunidade',
      OwnerId = exec.Id,
      SCO_CNPJ__c = '12345678000195'
    );
    insert as system o;

    Map<String, Boolean> legivel = new Map<String, Boolean>();
    Map<String, Boolean> editavel = new Map<String, Boolean>();
    String cnpjLido;
    String erroEdicao;
    Test.startTest();
    System.runAs(exec) {
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Opportunity.fields.getMap();
      for (String c : CAMPOS_ORIGEM) {
        Schema.DescribeFieldResult d = campos.get(c).getDescribe();
        legivel.put(c, d.isAccessible());
        editavel.put(c, d.isUpdateable());
      }
      cnpjLido = ((Opportunity) Database.query(
          'SELECT SCO_CNPJ__c FROM Opportunity WHERE Id = \'' + o.Id + '\'',
          AccessLevel.USER_MODE
        )[0])
        .SCO_CNPJ__c;
      try {
        Database.update(new Opportunity(Id = o.Id, SCO_CNPJ__c = '99999999000199'), AccessLevel.USER_MODE);
      } catch (Exception e) {
        erroEdicao = e.getMessage();
      }
    }
    Test.stopTest();

    for (String c : CAMPOS_ORIGEM) {
      Assert.isTrue(legivel.get(c), 'T11: ' + c + ' legível pelo Executivo.');
      Assert.isFalse(editavel.get(c), 'T11: ' + c + ' somente leitura para o Executivo.');
    }
    Assert.areEqual('12345678000195', cnpjLido, 'T11: leitura efetiva em USER_MODE.');
    Assert.isNotNull(erroEdicao, 'T11: o Executivo não edita o CNPJ da Oportunidade em USER_MODE.');
    Assert.areEqual('12345678000195', oportunidade(o.Id).SCO_CNPJ__c, 'T11: o valor não muda.');
  }
}
