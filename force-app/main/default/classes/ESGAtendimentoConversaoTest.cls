/**
 * CLICKUP-12725 (US-15), CLICKUP-12727 (US-17), CLICKUP-12728 (US-18) e
 * CLICKUP-12729 (US-19) — ESG Academy L4: atendimento, redistribuição,
 * conversão e reúso de Conta e Contato.
 *
 * Sem SeeAllData. Personas da L3. Os ciclos de atendimento são criados pelo
 * ESGDistribuicaoSQLService.distribuir real (flow da L3 por DML); o rodízio
 * usa grupos de teste via SCORodizioService.grupoOverride.
 *
 * O screen flow ESG_Registrar_Primeiro_Contato não é executável por Apex
 * (Flow.Interview.start só roda flows autolaunched): T1/T2 cobrem aqui a FLS
 * e o efeito sobre a redistribuição; a execução da tela fica no roteiro
 * humano (H1/H2) e no E2E.
 *
 * Tipo de Oportunidade na conversão: o Database.convertLead usa o tipo
 * padrão do usuário; as personas ESG recebem só o PS_ESG_Comercial como PS
 * de BU, que dá um único tipo de Oportunidade, o ESG (mesmo mecanismo do
 * SCOConversaoLeadTest).
 */
@IsTest
private class ESGAtendimentoConversaoTest {
  private static final String PREFIXO = 'ESGL4';
  private static final String GRUPO_AB = 'ESG_L4_Rodizio_AB';
  private static final String GRUPO_A = 'ESG_L4_Rodizio_A';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String SINAL = 'Pediu_Especialista';
  private static final String CONVERTIDO = 'Convertido';
  private static final Decimal PRECO_T01 = 1500;
  private static final String CNPJ_EXISTENTE = '11.222.333/0001-81';

  private static final String MSG_PERMISSAO = 'Somente vendedores e a Diretoria da ESG Academy convertem interessados.';
  private static final String MSG_SQL = 'Só é possível converter um interessado Qualificado (SQL), com curso e sinal de intenção.';
  private static final String MSG_TIPO = 'Informe o tipo de cliente (PF ou PJ) antes de converter.';
  private static final String MSG_SEM_OPP = 'A conversão de um interessado da ESG Academy precisa criar a Oportunidade.';
  private static final String MSG_OUTRO_TIPO = 'Converta o interessado em uma Oportunidade do tipo ESG Academy.';
  private static final String MSG_SEM_PRECO = 'O curso do interessado não tem preço ativo no Catálogo Instituto Global ESG. Peça à Diretoria para revisar o catálogo.';

  private static Map<String, User> cacheUsuarios;

  // ============================================================ semeadura

  @TestSetup
  static void semear() {
    Map<String, User> us = new Map<String, User>{
      'venda' => novoUsuario('venda', 'Comercial_ESG', 'Standard User'),
      'vendb' => novoUsuario('vendb', 'Comercial_ESG', 'Standard User'),
      'gestor' => novoUsuario('gestor', 'Diretoria_ESG', 'Standard User'),
      'mkt' => novoUsuario('mkt', 'Diretoria_Grupo', 'Marketing User'),
      'vsol' => novoUsuario('vsol', 'Comercial_SOL', 'Standard User'),
      'admin' => novoUsuario('admin', 'Diretoria_Grupo', 'System Administrator')
    };
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert as system us.values();
      Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
        'venda' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'vendb' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'gestor' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        'vsol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' },
        'admin' => new List<String>{ 'PS_ESG_Comercial' }
      };
      Set<String> nomesPs = new Set<String>();
      for (List<String> l : psPorUsuario.values()) {
        nomesPs.addAll(l);
      }
      Map<String, Id> psIds = new Map<String, Id>();
      for (PermissionSet p : [SELECT Id, Name FROM PermissionSet WHERE Name IN :nomesPs WITH SYSTEM_MODE]) {
        psIds.put(p.Name, p.Id);
      }
      Assert.areEqual(nomesPs.size(), psIds.size(), 'Todos os PS das personas precisam existir: ' + nomesPs);
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (String apelido : psPorUsuario.keySet()) {
        for (String nome : psPorUsuario.get(apelido)) {
          psas.add(new PermissionSetAssignment(AssigneeId = us.get(apelido).Id, PermissionSetId = psIds.get(nome)));
        }
      }
      Id psgGlobalId = [SELECT Id FROM PermissionSetGroup WHERE DeveloperName = 'PSG_Diretor_Global' WITH SYSTEM_MODE].Id;
      Test.calculatePermissionSetGroup(psgGlobalId);
      psas.add(new PermissionSetAssignment(AssigneeId = us.get('mkt').Id, PermissionSetGroupId = psgGlobalId));
      insert as system psas;

      Group ab = new Group(Name = 'ESG L4 Rodizio AB', DeveloperName = GRUPO_AB, Type = 'Regular');
      Group a = new Group(Name = 'ESG L4 Rodizio A', DeveloperName = GRUPO_A, Type = 'Regular');
      insert as system new List<Group>{ ab, a };
      insert as system new List<GroupMember>{
        new GroupMember(GroupId = ab.Id, UserOrGroupId = us.get('venda').Id),
        new GroupMember(GroupId = ab.Id, UserOrGroupId = us.get('vendb').Id),
        new GroupMember(GroupId = a.Id, UserOrGroupId = us.get('venda').Id)
      };
    }

    // Catálogo: T01 com preço no Catálogo ESG; T02 só na lista padrão (sem preço no catálogo).
    List<Product2> cursos = new List<Product2>{
      new Product2(Name = PREFIXO + ' Curso T01', ProductCode = 'ESGA-T01', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true),
      new Product2(Name = PREFIXO + ' Curso T02', ProductCode = 'ESGA-T02', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true)
    };
    insert as system cursos;
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    insert as system new List<PricebookEntry>{
      new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = cursos[0].Id, UnitPrice = PRECO_T01, IsActive = true),
      new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = cursos[1].Id, UnitPrice = 900, IsActive = true)
    };
    insert as system new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = cursos[0].Id, UnitPrice = PRECO_T01, IsActive = true);
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel, String perfil) {
    Profile p = [SELECT Id FROM Profile WHERE Name = :perfil WITH SYSTEM_MODE LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel WITH SYSTEM_MODE LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'L4 ' + apelido,
      CommunityNickname = ('esgl4' + apelido + unico).left(40),
      Alias = ('el4' + apelido).left(8),
      Email = 'esgl4.' + apelido + '@arnone.invalid',
      Username = 'esgl4.' + apelido + unico + '@arnone.esgl4.test.invalid',
      ProfileId = p.Id,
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
        cacheUsuarios.put(u.LastName.removeStart('L4 '), u);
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

  private static Id rtConta(String devName) {
    return Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Map<String, Id> cacheCursos = new Map<String, Id>();

  private static Id curso(String codigo) {
    if (!cacheCursos.containsKey(codigo)) {
      cacheCursos.put(codigo, [SELECT Id FROM Product2 WHERE ProductCode = :codigo WITH SYSTEM_MODE LIMIT 1].Id);
    }
    return cacheCursos.get(codigo);
  }

  private static Id filaEsg() {
    return [SELECT Id FROM Group WHERE DeveloperName = 'Fila_Leads_ESG' AND Type = 'Queue' WITH SYSTEM_MODE LIMIT 1].Id;
  }

  /** Lead ESG em SQL, com curso T01, sinal e tipo informados. */
  private static Lead novoSql(String nome, String email, String tipo) {
    return new Lead(
      RecordTypeId = rtLead('ESG'),
      FirstName = 'Pessoa',
      LastName = PREFIXO + ' ' + nome,
      Company = PREFIXO + ' ' + nome,
      Email = email,
      Status = 'Qualificado_SQL',
      ESG_Curso_Interesse__c = curso('ESGA-T01'),
      ESG_Sinal_Intencao__c = SINAL,
      ESG_Tipo_Cliente__c = tipo
    );
  }

  /** Cria SQLs distribuídos pelo flow da L3 com o grupo informado. */
  private static List<Lead> sqlsDistribuidos(String grupo, List<Lead> leads) {
    SCORodizioService.grupoOverride = grupo;
    insert as system leads;
    return leads;
  }

  private static Lead ler(Id leadId) {
    return [
      SELECT
        Id,
        OwnerId,
        Status,
        IsConverted,
        ConvertedAccountId,
        ConvertedContactId,
        ConvertedOpportunityId,
        ESG_Distribuicao__c,
        ESG_Data_Atribuicao_SQL__c,
        ESG_Prazo_Primeiro_Contato__c,
        ESG_Data_Primeiro_Contato__c,
        ESG_Redistribuicoes__c,
        ESG_Dias_SQL_Ate_Conversao__c,
        ESG_Horas_Ate_Primeiro_Contato__c
      FROM Lead
      WHERE Id = :leadId
      WITH SYSTEM_MODE
    ];
  }

  private static List<ESG_Evento_Jornada__c> ciclos(Id leadId) {
    return [
      SELECT Id, OwnerId, ESG_Tipo_Evento__c, ESG_Situacao__c, ESG_Prazo__c, ESG_Data_Encerramento__c, ESG_Vendedor_Anterior__c, CreatedDate
      FROM ESG_Evento_Jornada__c
      WHERE ESG_Lead__c = :leadId
      WITH SYSTEM_MODE
      ORDER BY CreatedDate ASC, Id ASC
    ];
  }

  private static ESG_Evento_Jornada__c cicloAberto(Id leadId) {
    for (ESG_Evento_Jornada__c c : ciclos(leadId)) {
      if (c.ESG_Situacao__c == 'Em_Atendimento') {
        return c;
      }
    }
    return null;
  }

  /** Vence o prazo dos ciclos abertos dos Leads (admin edita o prazo). */
  private static List<Id> vencer(List<Lead> leads) {
    Set<Id> ids = new Map<Id, Lead>(leads).keySet();
    List<ESG_Evento_Jornada__c> abertos = [
      SELECT Id
      FROM ESG_Evento_Jornada__c
      WHERE ESG_Lead__c IN :ids AND ESG_Situacao__c = 'Em_Atendimento'
      WITH SYSTEM_MODE
    ];
    for (ESG_Evento_Jornada__c c : abertos) {
      c.ESG_Prazo__c = System.now().addMinutes(-5);
    }
    update as system abertos;
    return new List<Id>(new Map<Id, ESG_Evento_Jornada__c>(abertos).keySet());
  }

  private static Database.LeadConvert conversao(Id leadId) {
    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(leadId);
    lc.setConvertedStatus(CONVERTIDO);
    return lc;
  }

  /** Converte como o usuário; devolve a mensagem de erro ou null. */
  private static String converterComo(User u, Database.LeadConvert lc) {
    String erro;
    System.runAs(u) {
      try {
        Database.LeadConvertResult r = Database.convertLead(lc, true);
      } catch (DmlException e) {
        erro = e.getMessage();
      }
    }
    return erro;
  }

  private static void assertErro(String erro, String esperado, String cenario) {
    Assert.isNotNull(erro, cenario + ': a conversão deveria ser recusada.');
    Assert.isTrue(erro.unescapeHtml4().contains(esperado), cenario + ': mensagem esperada "' + esperado + '". Recebida: ' + erro);
  }

  // ============================================================ T1/T2 1º contato

  /**
   * T1/T2 (US-15). A data do 1º contato não se edita pelo Lead: o vendedor não
   * tem edição no campo (FLS) e a gravação por API em user mode é recusada.
   * Editar outro campo não grava a data. Com a data preenchida (o que a ação
   * grava), a redistribuição encerra o ciclo como Atendido e não troca o dono.
   */
  @IsTest
  static void t1t2PrimeiroContatoSoPelaAcao() {
    User venda = usuario('venda');
    Lead l = sqlsDistribuidos(GRUPO_A, new List<Lead>{ novoSql('T1', 't1@exemplo.invalid', 'PF') })[0];
    Assert.areEqual(venda.Id, ler(l.Id).OwnerId, 'T1: massa — SQL com VEND_A.');

    Test.startTest();
    Database.SaveResult porApi;
    System.runAs(venda) {
      update new Lead(Id = l.Id, Phone = '11999990000');
      Assert.isFalse(
        Schema.SObjectType.Lead.fields.ESG_Data_Primeiro_Contato__c.isUpdateable(),
        'T2: VEND_A não edita a data do 1º contato.'
      );
      Assert.isFalse(
        Schema.SObjectType.Lead.fields.ESG_Vendedor_Primeiro_Contato__c.isUpdateable(),
        'T2: VEND_A não edita o vendedor do 1º contato.'
      );
      porApi = Database.update(new Lead(Id = l.Id, ESG_Data_Primeiro_Contato__c = System.now()), false, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    Assert.isFalse(porApi.isSuccess(), 'T2: gravar a data por API como VEND_A é recusado.');
    Assert.isNull(ler(l.Id).ESG_Data_Primeiro_Contato__c, 'T2: editar o Lead não grava a data.');

    // Efeito do registro (o que a ação grava) sobre o ciclo: Atendido no prazo.
    update as system new Lead(Id = l.Id, ESG_Data_Primeiro_Contato__c = System.now(), ESG_Vendedor_Primeiro_Contato__c = venda.Id);
    SCORodizioService.grupoOverride = GRUPO_AB;
    ESGDistribuicaoSQLService.redistribuir(vencer(new List<Lead>{ l }));
    Lead depois = ler(l.Id);
    Assert.areEqual(venda.Id, depois.OwnerId, 'T1: com contato registrado o dono é mantido.');
    Assert.isNotNull(depois.ESG_Horas_Ate_Primeiro_Contato__c, 'T1: horas até o 1º contato calculadas.');
    Assert.areEqual('Atendido', ciclos(l.Id)[0].ESG_Situacao__c, 'T1: ciclo Atendido.');
  }

  // ============================================================ T3/T4 redistribuição

  /** T3 e T4 (US-17 CA01, B15a). Vence com A → vai a B; vence com B → volta a A. */
  @IsTest
  static void t3t4RedistribuiEVolta() {
    User venda = usuario('venda');
    User vendb = usuario('vendb');
    Lead l = sqlsDistribuidos(GRUPO_A, new List<Lead>{ novoSql('T3', 't3@exemplo.invalid', 'PF') })[0];
    Lead antes = ler(l.Id);
    Assert.areEqual(venda.Id, antes.OwnerId, 'T3: massa — SQL com VEND_A.');

    Test.startTest();
    SCORodizioService.grupoOverride = GRUPO_AB;
    ESGDistribuicaoSQLService.redistribuir(vencer(new List<Lead>{ l }));
    Lead d1 = ler(l.Id);
    List<ESG_Evento_Jornada__c> c1 = ciclos(l.Id);
    ESGRedistribuicaoSQLInvocable.redistribuir(vencer(new List<Lead>{ l }));
    Test.stopTest();

    Assert.areEqual(vendb.Id, d1.OwnerId, 'T3: o SQL vai para VEND_B.');
    Assert.areEqual('Redistribuido', d1.ESG_Distribuicao__c, 'T3: Redistribuído.');
    Assert.areEqual(1, d1.ESG_Redistribuicoes__c, 'T3: contador 1.');
    Assert.isTrue(d1.ESG_Prazo_Primeiro_Contato__c > System.now(), 'T3: novo prazo no futuro.');
    Assert.areEqual(2, c1.size(), 'T3: dois ciclos.');
    Assert.areEqual('Prazo_Vencido', c1[0].ESG_Situacao__c, 'T3: ciclo antigo Prazo_Vencido.');
    Assert.areEqual(venda.Id, c1[0].OwnerId, 'T3: ciclo antigo continua de VEND_A.');
    Assert.isNotNull(c1[0].ESG_Data_Encerramento__c, 'T3: ciclo antigo encerrado.');
    Assert.areEqual('Redistribuicao_Prazo', c1[1].ESG_Tipo_Evento__c, 'T3: ciclo novo de redistribuição.');
    Assert.areEqual('Em_Atendimento', c1[1].ESG_Situacao__c, 'T3: ciclo novo em atendimento.');
    Assert.areEqual(vendb.Id, c1[1].OwnerId, 'T3: ciclo novo de VEND_B.');
    Assert.areEqual(venda.Id, c1[1].ESG_Vendedor_Anterior__c, 'T3: vendedor anterior = VEND_A.');
    Assert.areEqual(d1.ESG_Prazo_Primeiro_Contato__c, c1[1].ESG_Prazo__c, 'T3: prazo do ciclo = do Lead.');

    Lead d2 = ler(l.Id);
    Assert.areEqual(venda.Id, d2.OwnerId, 'T4: volta para VEND_A (B15a).');
    Assert.areEqual(2, d2.ESG_Redistribuicoes__c, 'T4: contador 2.');
    Assert.areEqual(3, ciclos(l.Id).size(), 'T4: três ciclos.');
  }

  /** T5 (US-17 CA02). Contato, prazo futuro, convertido, fora de SQL, dono trocado: nada redistribuído. */
  @IsTest
  static void t5NadaRedistribuido() {
    User venda = usuario('venda');
    User vendb = usuario('vendb');
    List<Lead> ls = sqlsDistribuidos(
      GRUPO_A,
      new List<Lead>{
        novoSql('T5 Contato', 't5a@exemplo.invalid', 'PF'),
        novoSql('T5 Futuro', 't5b@exemplo.invalid', 'PF'),
        novoSql('T5 Fora', 't5c@exemplo.invalid', 'PF'),
        novoSql('T5 Dono', 't5d@exemplo.invalid', 'PF'),
        novoSql('T5 Convertido', 't5e@exemplo.invalid', 'PF')
      }
    );
    Id cicloFuturo = cicloAberto(ls[1].Id).Id;
    update as system new List<Lead>{
      new Lead(Id = ls[0].Id, ESG_Data_Primeiro_Contato__c = System.now()),
      new Lead(Id = ls[2].Id, Status = 'Em nutrição'),
      new Lead(Id = ls[3].Id, OwnerId = vendb.Id)
    };
    List<Id> vencidos = vencer(new List<Lead>{ ls[0], ls[2], ls[3], ls[4] });
    // Convertido: o ajuste da conversão já encerra o ciclo; reabre-o para provar a revalidação.
    ESG_Evento_Jornada__c cicloConv = cicloAberto(ls[4].Id);
    String erroConv = converterComo(usuario('gestor'), conversao(ls[4].Id));
    Assert.isNull(erroConv, 'T5: massa — conversão: ' + erroConv);
    update as system new ESG_Evento_Jornada__c(Id = cicloConv.Id, ESG_Situacao__c = 'Em_Atendimento', ESG_Data_Encerramento__c = null);

    Test.startTest();
    SCORodizioService.grupoOverride = GRUPO_AB;
    List<Id> todos = new List<Id>(vencidos);
    todos.add(cicloFuturo);
    ESGDistribuicaoSQLService.redistribuir(todos);
    Test.stopTest();

    Assert.areEqual(venda.Id, ler(ls[0].Id).OwnerId, 'T5: com contato o dono é mantido.');
    Assert.areEqual('Atendido', ciclos(ls[0].Id)[0].ESG_Situacao__c, 'T5: com contato → Atendido.');
    Assert.areEqual(venda.Id, ler(ls[1].Id).OwnerId, 'T5: prazo futuro → dono mantido.');
    Assert.areEqual('Em_Atendimento', ciclos(ls[1].Id)[0].ESG_Situacao__c, 'T5: prazo futuro → ciclo aberto.');
    Assert.areEqual(venda.Id, ler(ls[2].Id).OwnerId, 'T5: fora de SQL → dono mantido.');
    Assert.areEqual('Encerrado', ciclos(ls[2].Id)[0].ESG_Situacao__c, 'T5: fora de SQL → Encerrado.');
    Assert.areEqual(vendb.Id, ler(ls[3].Id).OwnerId, 'T5: dono trocado à mão é mantido.');
    Assert.areEqual('Encerrado', ciclos(ls[3].Id)[0].ESG_Situacao__c, 'T5: dono trocado → Encerrado.');
    Assert.areEqual('Encerrado', ciclos(ls[4].Id)[0].ESG_Situacao__c, 'T5: convertido → Encerrado.');
    for (Lead l : ls) {
      Assert.areEqual(1, ciclos(l.Id).size(), 'T5: nenhum ciclo novo.');
    }
  }

  /** T6. Duas chamadas para o mesmo ciclo: uma redistribuição só. */
  @IsTest
  static void t6Idempotencia() {
    Lead l = sqlsDistribuidos(GRUPO_A, new List<Lead>{ novoSql('T6', 't6@exemplo.invalid', 'PF') })[0];
    List<Id> vencido = vencer(new List<Lead>{ l });
    Test.startTest();
    SCORodizioService.grupoOverride = GRUPO_AB;
    ESGDistribuicaoSQLService.redistribuir(vencido);
    ESGDistribuicaoSQLService.redistribuir(vencido);
    Test.stopTest();
    Assert.areEqual(1, ler(l.Id).ESG_Redistribuicoes__c, 'T6: uma redistribuição só.');
    Assert.areEqual(2, ciclos(l.Id).size(), 'T6: dois ciclos.');
  }

  /** T7. Só o dono no rodízio: fila, Contingência, aviso e nenhum ciclo novo. */
  @IsTest
  static void t7SemOutroVendedor() {
    Lead l = sqlsDistribuidos(GRUPO_A, new List<Lead>{ novoSql('T7', 't7@exemplo.invalid', 'PF') })[0];
    List<Id> vencido = vencer(new List<Lead>{ l });
    Integer emails;
    Test.startTest();
    SCORodizioService.grupoOverride = GRUPO_A;
    ESGDistribuicaoSQLService.redistribuir(vencido);
    emails = Limits.getEmailInvocations();
    Test.stopTest();
    Lead d = ler(l.Id);
    Assert.areEqual(filaEsg(), d.OwnerId, 'T7: Lead na fila.');
    Assert.areEqual('Contingencia', d.ESG_Distribuicao__c, 'T7: Contingência.');
    List<ESG_Evento_Jornada__c> cs = ciclos(l.Id);
    Assert.areEqual(1, cs.size(), 'T7: nenhum ciclo novo.');
    Assert.areEqual('Prazo_Vencido', cs[0].ESG_Situacao__c, 'T7: ciclo Prazo_Vencido.');
    Assert.areEqual(1, emails, 'T7: aviso à Diretoria (GESTOR_ESG).');
  }

  /** T8. 200 ciclos vencidos num lote: 200 redistribuições dentro dos limites. */
  @IsTest
  static void t8Volume200() {
    List<Lead> ls = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      ls.add(novoSql('T8 ' + i, 't8.' + i + '@exemplo.invalid', 'PF'));
    }
    sqlsDistribuidos(GRUPO_AB, ls);
    List<Id> vencidos = vencer(ls);
    Assert.areEqual(200, vencidos.size(), 'T8: massa — 200 ciclos.');
    Integer consultas;
    Integer cpu;
    Test.startTest();
    ESGDistribuicaoSQLService.redistribuir(vencidos);
    consultas = Limits.getQueries();
    cpu = Limits.getCpuTime();
    Test.stopTest();
    Assert.isTrue(consultas < Limits.getLimitQueries(), 'T8: SOQL dentro do limite: ' + consultas);
    Assert.isTrue(cpu < Limits.getLimitCpuTime(), 'T8: CPU dentro do limite: ' + cpu);
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Lead WHERE Id IN :ls AND ESG_Distribuicao__c = 'Redistribuido' AND ESG_Redistribuicoes__c = 1 WITH SYSTEM_MODE],
      'T8: 200 redistribuídos.'
    );
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM ESG_Evento_Jornada__c WHERE ESG_Lead__c IN :ls AND ESG_Tipo_Evento__c = 'Redistribuicao_Prazo' WITH SYSTEM_MODE],
      'T8: 200 ciclos novos.'
    );
    for (ESG_Evento_Jornada__c c : [
      SELECT OwnerId, ESG_Vendedor_Anterior__c
      FROM ESG_Evento_Jornada__c
      WHERE ESG_Lead__c IN :ls AND ESG_Tipo_Evento__c = 'Redistribuicao_Prazo'
      WITH SYSTEM_MODE
    ]) {
      Assert.areNotEqual(c.ESG_Vendedor_Anterior__c, c.OwnerId, 'T8: nunca volta para quem perdeu.');
    }
  }

  // ============================================================ T9/T10 conversão

  /** T9 (US-18 CA01). VEND_A converte um SQL PF com o curso T01. */
  @IsTest
  static void t9ConversaoPF() {
    User venda = usuario('venda');
    Lead l = novoSql('T9', 't9@exemplo.invalid', 'PF');
    l.CPF__c = '12345678909';
    sqlsDistribuidos(GRUPO_A, new List<Lead>{ l });
    Test.startTest();
    String erro = converterComo(venda, conversao(l.Id));
    Test.stopTest();
    Assert.isNull(erro, 'T9: conversão aceita. Erro: ' + erro);

    Lead d = ler(l.Id);
    Assert.isTrue(d.IsConverted, 'T9: Lead convertido.');
    Assert.areEqual(CONVERTIDO, d.Status, 'T9: status Convertido.');
    Assert.isNotNull(d.ESG_Dias_SQL_Ate_Conversao__c, 'T9: dias do SQL até a conversão.');
    Opportunity o = [
      SELECT
        RecordTypeId,
        StageName,
        Pricebook2.Name,
        ESG_Curso__c,
        ESG_Tipo_Cliente__c,
        ESG_Participante__c,
        ESG_Originada_Lead__c,
        (SELECT Product2Id, Quantity, UnitPrice FROM OpportunityLineItems)
      FROM Opportunity
      WHERE Id = :d.ConvertedOpportunityId
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(rtOpp('ESG'), o.RecordTypeId, 'T9: Opp RT ESG.');
    Assert.areEqual('Negociação', o.StageName, 'T9: Opp em Negociação.');
    Assert.areEqual(CATALOGO_ESG, o.Pricebook2.Name, 'T9: Catálogo ESG.');
    Assert.areEqual(1, o.OpportunityLineItems.size(), 'T9: uma linha.');
    Assert.areEqual(curso('ESGA-T01'), o.OpportunityLineItems[0].Product2Id, 'T9: linha do curso T01.');
    Assert.areEqual(1, o.OpportunityLineItems[0].Quantity, 'T9: quantidade 1.');
    Assert.areEqual(PRECO_T01, o.OpportunityLineItems[0].UnitPrice, 'T9: preço de tabela.');
    Assert.areEqual(curso('ESGA-T01'), o.ESG_Curso__c, 'T9: curso da Opp.');
    Assert.areEqual('PF', o.ESG_Tipo_Cliente__c, 'T9: tipo PF vindo do Lead.');
    Assert.areEqual(d.ConvertedContactId, o.ESG_Participante__c, 'T9: participante = contato.');
    Assert.isTrue(o.ESG_Originada_Lead__c, 'T9: originada de Lead.');
    Account a = [SELECT RecordTypeId, Name FROM Account WHERE Id = :d.ConvertedAccountId WITH SYSTEM_MODE];
    Assert.areEqual(rtConta('Pessoa_Fisica'), a.RecordTypeId, 'T9: Conta Pessoa Física.');
    Assert.areEqual('Pessoa ' + PREFIXO + ' T9', a.Name, 'T9: nome da pessoa.');
    Assert.areEqual('12345678909', [SELECT CPF__c FROM Contact WHERE Id = :d.ConvertedContactId WITH SYSTEM_MODE].CPF__c, 'T9: CPF no Contato.');
    Assert.areEqual('Encerrado', ciclos(l.Id)[0].ESG_Situacao__c, 'T9: ciclo Encerrado.');
  }

  /** T10 (US-18 CA02 e permissão). */
  @IsTest
  static void t10BloqueiosDaConversao() {
    User venda = usuario('venda');
    List<Lead> ls = sqlsDistribuidos(
      GRUPO_A,
      new List<Lead>{
        novoSql('T10 Nutricao', 't10a@exemplo.invalid', 'PF'),
        novoSql('T10 SemTipo', 't10b@exemplo.invalid', null),
        novoSql('T10 SemOpp', 't10c@exemplo.invalid', 'PF'),
        novoSql('T10 Mkt', 't10d@exemplo.invalid', 'PF'),
        novoSql('T10 Admin', 't10e@exemplo.invalid', 'PF'),
        novoSql('T10 Gestor', 't10f@exemplo.invalid', 'PF')
      }
    );
    update as system new Lead(Id = ls[0].Id, Status = 'Em nutrição');
    Database.LeadConvert semOpp = conversao(ls[2].Id);
    semOpp.setDoNotCreateOpportunity(true);

    Test.startTest();
    String nutricao = converterComo(venda, conversao(ls[0].Id));
    String semTipo = converterComo(venda, conversao(ls[1].Id));
    String semOportunidade = converterComo(venda, semOpp);
    String mkt = converterComo(usuario('mkt'), conversao(ls[3].Id));
    String admin = converterComo(usuario('admin'), conversao(ls[4].Id));
    String gestor = converterComo(usuario('gestor'), conversao(ls[5].Id));
    Test.stopTest();

    assertErro(nutricao, MSG_SQL, 'T10 Em nutrição');
    assertErro(semTipo, MSG_TIPO, 'T10 sem tipo');
    assertErro(semOportunidade, MSG_SEM_OPP, 'T10 sem Oportunidade');
    assertErro(mkt, MSG_PERMISSAO, 'T10 Marketing');
    assertErro(admin, MSG_PERMISSAO, 'T10 admin sem PS de cargo');
    Assert.isNull(gestor, 'T10: GESTOR_ESG converte. Erro: ' + gestor);
    Assert.isTrue(ler(ls[5].Id).IsConverted, 'T10: GESTOR_ESG converteu.');
  }

  // ============================================================ T11/T12 Conta e Contato

  /** T11 (US-19 CA01). Reúso de Contato e Conta; CNPJ único; duplicidade por CPF. */
  @IsTest
  static void t11ReusoDeContaEContato() {
    User venda = usuario('venda');
    Account contaPj = new Account(Name = PREFIXO + ' Empresa', CNPJ__c = CNPJ_EXISTENTE);
    insert as system contaPj;
    Contact existente = new Contact(AccountId = contaPj.Id, FirstName = 'Pessoa', LastName = 'Existente', Email = 't11@exemplo.invalid', CPF__c = '98765432100');
    insert as system existente;
    Account contaAntes = [SELECT RecordTypeId, Name FROM Account WHERE Id = :contaPj.Id WITH SYSTEM_MODE];

    Lead mesmoEmail = novoSql('T11 Email', 't11@exemplo.invalid', 'PF');
    Lead pjNova = novoSql('T11 PJ', 't11pj@exemplo.invalid', 'PJ');
    pjNova.CNPJ__c = CNPJ_EXISTENTE;
    Lead pjExistente = novoSql('T11 PJ2', 't11pj2@exemplo.invalid', 'PJ');
    pjExistente.CNPJ__c = CNPJ_EXISTENTE;
    sqlsDistribuidos(GRUPO_A, new List<Lead>{ mesmoEmail, pjNova, pjExistente });

    Database.LeadConvert reuso = conversao(mesmoEmail.Id);
    reuso.setContactId(existente.Id);
    reuso.setAccountId(contaPj.Id);
    Database.LeadConvert comConta = conversao(pjExistente.Id);
    comConta.setAccountId(contaPj.Id);

    Test.startTest();
    String erroReuso = converterComo(venda, reuso);
    String erroPjNova = converterComo(venda, conversao(pjNova.Id));
    String erroComConta = converterComo(venda, comConta);
    List<Datacloud.FindDuplicatesResult> dup = Datacloud.FindDuplicates.findDuplicates(
      new List<Contact>{ new Contact(LastName = 'Outro', Email = 'outro.t11@exemplo.invalid', CPF__c = '98765432100') }
    );
    Test.stopTest();

    Assert.isNull(erroReuso, 'T11: reúso aceito. Erro: ' + erroReuso);
    Lead d = ler(mesmoEmail.Id);
    Assert.areEqual(existente.Id, d.ConvertedContactId, 'T11: Contato reaproveitado.');
    Assert.areEqual(contaPj.Id, d.ConvertedAccountId, 'T11: Conta reaproveitada.');
    Account contaDepois = [SELECT RecordTypeId, Name FROM Account WHERE Id = :contaPj.Id WITH SYSTEM_MODE];
    Assert.areEqual(contaAntes.RecordTypeId, contaDepois.RecordTypeId, 'T11: Conta reaproveitada mantém o RT.');
    Assert.areEqual(contaAntes.Name, contaDepois.Name, 'T11: Conta reaproveitada mantém o nome.');
    Assert.isNotNull(erroPjNova, 'T11: PJ com CNPJ existente criando Conta nova é recusada.');
    Assert.isNull(erroComConta, 'T11: PJ com a Conta existente converte. Erro: ' + erroComConta);
    Assert.isTrue(encontrouPelaRegra(dup, existente.Id), 'T11: findDuplicates encontra o Contato pelo CPF (Contato_Email_ou_CPF).');
  }

  /** T12 (US-19 CA02). Homônimo com e-mail e CPF diferentes: não casa; conversão cria Conta e Contato novos. */
  @IsTest
  static void t12HomonimoNaoCasa() {
    Account conta = new Account(Name = PREFIXO + ' Conta Homonimo');
    insert as system conta;
    Contact existente = new Contact(AccountId = conta.Id, FirstName = 'Pessoa', LastName = PREFIXO + ' T12', Email = 't12.outro@exemplo.invalid', CPF__c = '11122233344');
    insert as system existente;
    Lead l = novoSql('T12', 't12@exemplo.invalid', 'PF');
    l.CPF__c = '55566677788';
    sqlsDistribuidos(GRUPO_A, new List<Lead>{ l });

    Test.startTest();
    List<Datacloud.FindDuplicatesResult> dup = Datacloud.FindDuplicates.findDuplicates(
      new List<Contact>{ new Contact(FirstName = 'Pessoa', LastName = PREFIXO + ' T12', Email = 't12@exemplo.invalid', CPF__c = '55566677788') }
    );
    String erro = converterComo(usuario('venda'), conversao(l.Id));
    Test.stopTest();

    Assert.isFalse(encontrouPelaRegra(dup, existente.Id), 'T12: homônimo não casa pela Contato_Email_ou_CPF.');
    Assert.isNull(erro, 'T12: conversão aceita. Erro: ' + erro);
    Lead d = ler(l.Id);
    Assert.areNotEqual(existente.Id, d.ConvertedContactId, 'T12: Contato novo.');
    Assert.areNotEqual(conta.Id, d.ConvertedAccountId, 'T12: Conta nova.');
  }

  private static Boolean encontrouPelaRegra(List<Datacloud.FindDuplicatesResult> resultados, Id contatoId) {
    for (Datacloud.FindDuplicatesResult r : resultados) {
      for (Datacloud.DuplicateResult dr : r.getDuplicateResults()) {
        if (dr.getDuplicateRule() != 'Contato_Email_ou_CPF') {
          continue;
        }
        for (Datacloud.MatchResult mr : dr.getMatchResults()) {
          for (Datacloud.MatchRecord rec : mr.getMatchRecords()) {
            if (rec.getRecord().Id == contatoId) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  // ============================================================ T13/T14/T15

  /** T13. Curso sem preço no catálogo e Opp de outro tipo: recusadas. */
  @IsTest
  static void t13BloqueiosDoAjuste() {
    User venda = usuario('venda');
    Lead semPreco = novoSql('T13 SemPreco', 't13a@exemplo.invalid', 'PF');
    semPreco.ESG_Curso_Interesse__c = curso('ESGA-T02');
    Lead outroTipo = novoSql('T13 OutroTipo', 't13b@exemplo.invalid', 'PJ');
    sqlsDistribuidos(GRUPO_A, new List<Lead>{ semPreco, outroTipo });
    Account conta = new Account(Name = PREFIXO + ' Conta T13');
    insert as system conta;
    Opportunity oppSol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = PREFIXO + ' Opp SOL',
      AccountId = conta.Id,
      OwnerId = venda.Id,
      CloseDate = Date.today().addDays(30),
      StageName = 'Diagnóstico'
    );
    Database.SaveResult srOpp = Database.insert(oppSol, false, AccessLevel.SYSTEM_MODE);
    Database.LeadConvert lcOutro = conversao(outroTipo.Id);
    lcOutro.setAccountId(conta.Id);
    lcOutro.setOpportunityId(oppSol.Id);

    Test.startTest();
    String erroPreco = converterComo(venda, conversao(semPreco.Id));
    String erroTipo = srOpp.isSuccess() ? converterComo(venda, lcOutro) : null;
    Test.stopTest();

    assertErro(erroPreco, MSG_SEM_PRECO, 'T13 curso sem preço');
    Assert.isFalse(ler(semPreco.Id).IsConverted, 'T13: sem preço não converte.');
    Assert.isTrue(srOpp.isSuccess(), 'T13: massa — Opp SOL: ' + srOpp.getErrors());
    assertErro(erroTipo, MSG_OUTRO_TIPO, 'T13 Opp de outro tipo');
  }

  /** T14 (B11a). Lead em 2 campanhas: a Oportunidade fica com a mais recente. */
  @IsTest
  static void t14CampanhaMaisRecente() {
    Campaign antiga = new Campaign(Name = PREFIXO + ' Antiga', IsActive = true, Type = 'Masterclass', Unidade__c = 'ESG', ID_Externo_Campanha__c = 'ESGL4-T14-A');
    Campaign recente = new Campaign(Name = PREFIXO + ' Recente', IsActive = true, Type = 'Masterclass', Unidade__c = 'ESG', ID_Externo_Campanha__c = 'ESGL4-T14-B');
    System.runAs(usuario('mkt')) {
      insert as system new List<Campaign>{ antiga, recente };
    }
    Lead l = sqlsDistribuidos(GRUPO_A, new List<Lead>{ novoSql('T14', 't14@exemplo.invalid', 'PF') })[0];
    CampaignMember m1 = new CampaignMember(CampaignId = antiga.Id, LeadId = l.Id);
    insert as system m1;
    Test.setCreatedDate(m1.Id, System.now().addDays(-2));
    insert as system new CampaignMember(CampaignId = recente.Id, LeadId = l.Id);

    Test.startTest();
    String erro = converterComo(usuario('venda'), conversao(l.Id));
    Test.stopTest();

    Assert.isNull(erro, 'T14: conversão aceita. Erro: ' + erro);
    Assert.areEqual(
      recente.Id,
      [SELECT CampaignId FROM Opportunity WHERE Id = :ler(l.Id).ConvertedOpportunityId WITH SYSTEM_MODE].CampaignId,
      'T14: campanha principal = a mais recente.'
    );
  }

  /** T15. Conversão de SOL, SCO e STE: nenhuma VR ESG, nenhuma linha, nenhuma Conta Pessoa Física. */
  @IsTest
  static void t15IsolamentoOutrasBUs() {
    Map<String, String> cnpjPorBu = new Map<String, String>{
      'SOL' => '22.333.444/0001-81',
      'SCO' => '33.444.555/0001-81',
      'STE' => '44.555.666/0001-81'
    };
    List<Lead> outros = new List<Lead>();
    for (String rt : cnpjPorBu.keySet()) {
      outros.add(
        new Lead(
          RecordTypeId = rtLead(rt),
          FirstName = 'Pessoa',
          LastName = PREFIXO + ' T15 ' + rt,
          Company = PREFIXO + ' T15 ' + rt,
          Email = 't15.' + rt.toLowerCase() + '@exemplo.invalid',
          CNPJ__c = cnpjPorBu.get(rt),
          LeadSource = 'Lista_Outbound'
        )
      );
    }
    insert as system outros;
    List<Database.LeadConvert> lcs = new List<Database.LeadConvert>();
    for (Lead l : outros) {
      lcs.add(conversao(l.Id));
    }
    Test.startTest();
    List<Database.LeadConvertResult> rs = Database.convertLead(lcs, false);
    Test.stopTest();

    Set<String> mensagensEsg = new Set<String>{ MSG_PERMISSAO, MSG_SQL, MSG_TIPO, MSG_SEM_OPP, MSG_OUTRO_TIPO, MSG_SEM_PRECO };
    Set<Id> contas = new Set<Id>();
    Set<Id> opps = new Set<Id>();
    for (Database.LeadConvertResult r : rs) {
      if (r.isSuccess()) {
        contas.add(r.getAccountId());
        if (r.getOpportunityId() != null) {
          opps.add(r.getOpportunityId());
        }
        continue;
      }
      for (Database.Error e : r.getErrors()) {
        Assert.isFalse(mensagensEsg.contains(e.getMessage().unescapeHtml4()), 'T15: nenhuma regra ESG dispara: ' + e.getMessage());
      }
    }
    Assert.areEqual(0, [SELECT COUNT() FROM OpportunityLineItem WHERE OpportunityId IN :opps WITH SYSTEM_MODE], 'T15: nenhuma linha criada.');
    Assert.areEqual(
      0,
      [SELECT COUNT() FROM Account WHERE Id IN :contas AND RecordType.DeveloperName = 'Pessoa_Fisica' WITH SYSTEM_MODE],
      'T15: nenhuma Conta Pessoa Física.'
    );
  }
}
