/**
 * CLICKUP-12721 (US-11), CLICKUP-12723 (US-13), CLICKUP-12724 (US-14) e
 * CLICKUP-12726 (US-16) — ESG Academy L3: SQL e distribuição.
 *
 * Exercita os flows ESG_Lead_BeforeSave_Marcos (marco de SQL) e
 * ESG_Lead_Distribuir_SQL (after-save) por DML, e o ESGDistribuicaoSQLService
 * (preservação, rodízio, contingência, prazo e ciclo de atendimento).
 *
 * Sem SeeAllData. O rodízio usa um grupo de teste via
 * SCORodizioService.grupoOverride; o horário "ESG Academy - Horário
 * Comercial" e os feriados são configuração da org (visíveis no teste).
 * Personas como no AcessoPorBUTest; acesso efetivo por System.runAs +
 * USER_MODE.
 */
@IsTest
private class ESGDistribuicaoSQLTest {
  private static final String PREFIXO = 'ESGL3';
  private static final String GRUPO_TESTE = 'ESG_L3_Rodizio_Teste';
  private static final String GRUPO_VAZIO = 'ESG_L3_Rodizio_Vazio';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String MSG_SQL = 'Para qualificar (SQL), informe o curso do catálogo e o sinal de intenção de compra.';
  private static final String SINAL = 'Pediu_Especialista';
  private static final String CNPJ_CONTA = '12.345.678/0001-90';
  private static final String CPF_CONTATO = '12345678909';
  private static final Long MS_HORA = 3600000L;
  private static final Long MS_MINUTO = 60000L;

  private static Map<String, User> cacheUsuarios;

  // ============================================================ semeadura

  @TestSetup
  static void semear() {
    Map<String, User> us = new Map<String, User>{
      'venda' => novoUsuario('venda', 'Comercial_ESG', 'Standard User'),
      'vendb' => novoUsuario('vendb', 'Comercial_ESG', 'Standard User'),
      'vinat' => novoUsuario('vinat', 'Comercial_ESG', 'Standard User'),
      'gestor' => novoUsuario('gestor', 'Diretoria_ESG', 'Standard User'),
      'mkt' => novoUsuario('mkt', 'Diretoria_Grupo', 'Marketing User'),
      'vsol' => novoUsuario('vsol', 'Comercial_SOL', 'Standard User')
    };
    // Setup objects (User, PSA, Group) isolados do DML de dados (MIXED_DML).
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert as system us.values();
      Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
        'venda' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'vendb' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'vinat' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'gestor' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        'vsol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' }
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

      Group g = new Group(Name = 'ESG L3 Rodizio Teste', DeveloperName = GRUPO_TESTE, Type = 'Regular');
      insert as system g;
      insert as system new List<GroupMember>{
        new GroupMember(GroupId = g.Id, UserOrGroupId = us.get('venda').Id),
        new GroupMember(GroupId = g.Id, UserOrGroupId = us.get('vendb').Id),
        new GroupMember(GroupId = g.Id, UserOrGroupId = us.get('vinat').Id)
      };
    }

    // Catálogo: dois cursos ESG ativos com preço no catálogo de teste.
    List<Product2> cursos = new List<Product2>{
      new Product2(Name = PREFIXO + ' Curso T01', ProductCode = 'ESGA-T01', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true),
      new Product2(Name = PREFIXO + ' Curso T02', ProductCode = 'ESGA-T02', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true)
    };
    insert as system cursos;
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    List<PricebookEntry> padrao = new List<PricebookEntry>();
    List<PricebookEntry> doCatalogo = new List<PricebookEntry>();
    for (Product2 p : cursos) {
      padrao.add(new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = 1500, IsActive = true));
      doCatalogo.add(new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = p.Id, UnitPrice = 1500, IsActive = true));
    }
    insert as system padrao;
    insert as system doCatalogo;

    // Clientes: Conta com CNPJ e Contatos com e-mail e CPF.
    Account conta = new Account(Name = PREFIXO + ' Conta CNPJ', CNPJ__c = CNPJ_CONTA);
    Account contaSemCnpj = new Account(Name = PREFIXO + ' Conta Sem CNPJ');
    insert as system new List<Account>{ conta, contaSemCnpj };
    insert as system new List<Contact>{
      new Contact(AccountId = contaSemCnpj.Id, LastName = PREFIXO + ' Email', Email = 'cliente.email@exemplo.invalid'),
      new Contact(AccountId = contaSemCnpj.Id, LastName = PREFIXO + ' CPF', CPF__c = CPF_CONTATO),
      new Contact(AccountId = contaSemCnpj.Id, LastName = PREFIXO + ' Inativo', Email = 'cliente.inativo@exemplo.invalid')
    };

    // T5: Opp do mesmo curso cujo dono será desativado.
    insert as system new Opportunity(
      RecordTypeId = rtOpp('ESG'),
      Name = PREFIXO + ' Opp Dono Inativo',
      AccountId = contaSemCnpj.Id,
      ContactId = contato('Inativo'),
      ESG_Curso__c = cursos[0].Id,
      OwnerId = us.get('vinat').Id,
      CloseDate = Date.today().addDays(30),
      StageName = 'Negociação'
    );

    System.runAs(new User(Id = UserInfo.getUserId())) {
      update as system new User(Id = us.get('vinat').Id, IsActive = false);
    }
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel, String perfil) {
    Profile p = [SELECT Id FROM Profile WHERE Name = :perfil WITH SYSTEM_MODE LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel WITH SYSTEM_MODE LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'L3 ' + apelido,
      CommunityNickname = ('esgl3' + apelido + unico).left(40),
      Alias = ('el3' + apelido).left(8),
      Email = 'esgl3.' + apelido + '@arnone.invalid',
      Username = 'esgl3.' + apelido + unico + '@arnone.esgl3.test.invalid',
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
      for (User u : [SELECT Id, LastName, IsActive FROM User WHERE FirstName = :PREFIXO WITH SYSTEM_MODE]) {
        cacheUsuarios.put(u.LastName.removeStart('L3 '), u);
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

  private static Id curso(String codigo) {
    return [SELECT Id FROM Product2 WHERE ProductCode = :codigo WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Id contato(String sufixo) {
    return [SELECT Id FROM Contact WHERE LastName = :(PREFIXO + ' ' + sufixo) WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Id conta(String sufixo) {
    return [SELECT Id FROM Account WHERE Name = :(PREFIXO + ' ' + sufixo) WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Id filaEsg() {
    return [SELECT Id FROM Group WHERE DeveloperName = 'Fila_Leads_ESG' AND Type = 'Queue' WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Id horarioEsg() {
    return [SELECT Id FROM BusinessHours WHERE Name = :ESGDistribuicaoSQLService.HORARIO AND IsActive = TRUE WITH SYSTEM_MODE LIMIT 1].Id;
  }

  /** Lead ESG em Novo, com e-mail. */
  private static Lead novoLead(String nome, String email, Id cursoId) {
    return new Lead(
      RecordTypeId = rtLead('ESG'),
      LastName = PREFIXO + ' ' + nome,
      Company = PREFIXO + ' ' + nome,
      Email = email,
      ESG_Curso_Interesse__c = cursoId
    );
  }

  /** Lead ESG já em Qualificado_SQL, com curso e sinal. */
  private static Lead novoSql(String nome, String email, Id cursoId) {
    Lead l = novoLead(nome, email, cursoId);
    l.Status = ESGDistribuicaoSQLService.STATUS_SQL;
    l.ESG_Sinal_Intencao__c = SINAL;
    return l;
  }

  private static Lead ler(Id leadId) {
    return [
      SELECT
        Id,
        Status,
        OwnerId,
        IsConverted,
        ESG_Data_SQL__c,
        ESG_Passou_SQL__c,
        ESG_Distribuicao__c,
        ESG_Data_Atribuicao_SQL__c,
        ESG_Prazo_Primeiro_Contato__c,
        ESG_Data_Primeiro_Contato__c,
        ESG_SLA_Vencido__c
      FROM Lead
      WHERE Id = :leadId
      WITH SYSTEM_MODE
    ];
  }

  private static List<ESG_Evento_Jornada__c> eventos(Id leadId) {
    return [
      SELECT Id, OwnerId, ESG_Tipo_Evento__c, ESG_Situacao__c, ESG_Data_Atribuicao__c, ESG_Prazo__c, ESG_Chave_Idempotencia__c
      FROM ESG_Evento_Jornada__c
      WHERE ESG_Lead__c = :leadId
      WITH SYSTEM_MODE
    ];
  }

  private static SOL_Distribuicao_Estado__c estado() {
    List<SOL_Distribuicao_Estado__c> es = [
      SELECT Id, Ativo__c, Ultimo_Usuario__c, Total_Distribuido__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :ESGDistribuicaoSQLService.CHAVE_ESTADO
      WITH SYSTEM_MODE
    ];
    return es.isEmpty() ? null : es[0];
  }

  private static Decimal totalDistribuido() {
    SOL_Distribuicao_Estado__c e = estado();
    return e == null || e.Total_Distribuido__c == null ? 0 : e.Total_Distribuido__c;
  }

  /** Membros ativos do grupo de teste na ordem do rodízio (Id crescente). */
  private static List<Id> rosterAtivo() {
    List<Id> ids = new List<Id>();
    for (User u : [
      SELECT Id
      FROM User
      WHERE Id IN (SELECT UserOrGroupId FROM GroupMember WHERE Group.DeveloperName = :GRUPO_TESTE) AND IsActive = TRUE
      WITH SYSTEM_MODE
      ORDER BY Id ASC
    ]) {
      ids.add(u.Id);
    }
    return ids;
  }

  /** Prazo esperado: mesma regra do SCOPrazoHorasUteisInvocable (horas - 1 min, + 1 min). */
  private static Datetime prazoEsperado(Datetime origem) {
    return BusinessHours.add(horarioEsg(), origem, ESGDistribuicaoSQLService.HORAS_PRAZO * MS_HORA - MS_MINUTO).addMinutes(1);
  }

  private static Datetime prazoCalculado(Datetime origem) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = origem;
    e.horas = ESGDistribuicaoSQLService.HORAS_PRAZO;
    e.nomeHorarioComercial = ESGDistribuicaoSQLService.HORARIO;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0].prazo;
  }

  /** Hora local de São Paulo (UTC-3, sem horário de verão) como Datetime GMT. */
  private static Datetime sp(Integer ano, Integer mes, Integer dia, Integer hora) {
    return Datetime.newInstanceGmt(ano, mes, dia, hora + 3, 0, 0);
  }

  private static void assertAtribuido(Lead l, Id donoEsperado, String distribuicao, String cenario) {
    Assert.areEqual(donoEsperado, l.OwnerId, cenario + ': dono.');
    Assert.areEqual(distribuicao, l.ESG_Distribuicao__c, cenario + ': forma de distribuição.');
    Assert.isNotNull(l.ESG_Data_Atribuicao_SQL__c, cenario + ': data de atribuição preenchida.');
    Assert.areEqual(
      prazoEsperado(l.ESG_Data_Atribuicao_SQL__c),
      l.ESG_Prazo_Primeiro_Contato__c,
      cenario + ': prazo = atribuição + 10 horas úteis do horário ESG.'
    );
    List<ESG_Evento_Jornada__c> evs = eventos(l.Id);
    Assert.areEqual(1, evs.size(), cenario + ': um evento por atribuição.');
    Assert.areEqual(donoEsperado, evs[0].OwnerId, cenario + ': dono do evento = vendedor.');
    Assert.areEqual('Em_Atendimento', evs[0].ESG_Situacao__c, cenario + ': evento em atendimento.');
    Assert.areEqual(
      distribuicao == 'Preservado' ? 'Atribuicao_Preservada' : 'Atribuicao_Rodizio',
      evs[0].ESG_Tipo_Evento__c,
      cenario + ': tipo do evento.'
    );
    Assert.areEqual(l.ESG_Data_Atribuicao_SQL__c, evs[0].ESG_Data_Atribuicao__c, cenario + ': atribuição do evento = do Lead.');
    Assert.areEqual(l.ESG_Prazo_Primeiro_Contato__c, evs[0].ESG_Prazo__c, cenario + ': prazo do evento = do Lead.');
  }

  private static void assertContingencia(Lead l, String cenario) {
    Assert.areEqual(filaEsg(), l.OwnerId, cenario + ': dono = fila Fila_Leads_ESG.');
    Assert.areEqual('Contingencia', l.ESG_Distribuicao__c, cenario + ': Contingência.');
    Assert.isNull(l.ESG_Data_Atribuicao_SQL__c, cenario + ': sem data de atribuição.');
    Assert.isNull(l.ESG_Prazo_Primeiro_Contato__c, cenario + ': sem prazo.');
    Assert.areEqual(0, eventos(l.Id).size(), cenario + ': sem evento.');
  }

  // ============================================================ T1 marco SQL

  /** T1 (US-11). Sem curso ou sem sinal: VR barra. Com os dois: salvo, marco gravado. Marketing qualifica. */
  @IsTest
  static void t1SqlExigeCursoESinalEGravaMarco() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    User mkt = usuario('mkt');
    Lead l = novoLead('T1', 't1@exemplo.invalid', null);
    System.runAs(mkt) {
      insert l;
    }
    String semCurso;
    String semSinal;
    Test.startTest();
    System.runAs(mkt) {
      try {
        update new Lead(Id = l.Id, Status = 'Qualificado_SQL', ESG_Sinal_Intencao__c = SINAL);
      } catch (DmlException e) {
        semCurso = e.getMessage();
      }
      try {
        update new Lead(Id = l.Id, Status = 'Qualificado_SQL', ESG_Curso_Interesse__c = curso('ESGA-T01'));
      } catch (DmlException e) {
        semSinal = e.getMessage();
      }
      update new Lead(Id = l.Id, Status = 'Qualificado_SQL', ESG_Curso_Interesse__c = curso('ESGA-T01'), ESG_Sinal_Intencao__c = SINAL);
    }
    Test.stopTest();

    Assert.isNotNull(semCurso, 'T1: sem curso é barrado.');
    Assert.isTrue(semCurso.unescapeHtml4().contains(MSG_SQL), 'T1: mensagem da VR (sem curso): ' + semCurso);
    Assert.isNotNull(semSinal, 'T1: sem sinal é barrado.');
    Assert.isTrue(semSinal.unescapeHtml4().contains(MSG_SQL), 'T1: mensagem da VR (sem sinal): ' + semSinal);
    Lead depois = ler(l.Id);
    Assert.areEqual('Qualificado_SQL', depois.Status, 'T1: salvo em SQL.');
    Assert.isNotNull(depois.ESG_Data_SQL__c, 'T1: marco de SQL gravado.');
    Assert.isTrue(depois.ESG_Passou_SQL__c, 'T1: indicador "passou por SQL".');
    Assert.areEqual('Rodizio', depois.ESG_Distribuicao__c, 'T1: qualificado pelo Marketing também é distribuído.');
  }

  // ============================================================ T2/T3 rodízio

  /** T2 (US-14 CA01). Dois SQLs em transações sucessivas: um para cada vendedor, na ordem. */
  @IsTest
  static void t2RodizioAlternaEntreVendedores() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    List<Id> roster = rosterAtivo();
    Assert.areEqual(2, roster.size(), 'T2: massa — dois vendedores ativos no grupo (o inativo fica fora).');
    User venda = usuario('venda');
    Lead l1 = novoLead('T2 Um', 't2um@exemplo.invalid', curso('ESGA-T01'));
    Lead l2 = novoLead('T2 Dois', 't2dois@exemplo.invalid', curso('ESGA-T01'));
    l1.OwnerId = venda.Id;
    l2.OwnerId = venda.Id;
    insert as system new List<Lead>{ l1, l2 };

    Test.startTest();
    System.runAs(venda) {
      update new Lead(Id = l1.Id, Status = 'Qualificado_SQL', ESG_Sinal_Intencao__c = SINAL);
    }
    System.runAs(venda) {
      update new Lead(Id = l2.Id, Status = 'Qualificado_SQL', ESG_Sinal_Intencao__c = SINAL);
    }
    Test.stopTest();

    assertAtribuido(ler(l1.Id), roster[0], 'Rodizio', 'T2 primeiro SQL');
    assertAtribuido(ler(l2.Id), roster[1], 'Rodizio', 'T2 segundo SQL');
    Assert.areEqual(2, totalDistribuido(), 'T2: o ponteiro avança uma vez por SQL.');
    Assert.areEqual(roster[1], estado().Ultimo_Usuario__c, 'T2: ponteiro no último atendido.');
  }

  /** T3 (US-14 CA02). Vendedor inativo na vez é pulado. */
  @IsTest
  static void t3InativoNaVezEPulado() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    Id inativo = usuario('vinat').Id;
    List<Id> todos = new List<Id>();
    for (User u : [
      SELECT Id
      FROM User
      WHERE Id IN (SELECT UserOrGroupId FROM GroupMember WHERE Group.DeveloperName = :GRUPO_TESTE)
      WITH SYSTEM_MODE
      ORDER BY Id ASC
    ]) {
      todos.add(u.Id);
    }
    Integer pos = todos.indexOf(inativo);
    Integer n = todos.size();
    Id antes = todos[Math.mod(pos - 1 + n, n)];
    Id depois = todos[Math.mod(pos + 1, n)];
    // Ponteiro no anterior: a vez é do inativo.
    insert as system new SOL_Distribuicao_Estado__c(Name = 'ESG_SQL', Chave__c = 'ESG_SQL', Ativo__c = true, Ultimo_Usuario__c = antes);

    Lead l = novoSql('T3', 't3@exemplo.invalid', curso('ESGA-T01'));
    Test.startTest();
    insert as system l;
    Test.stopTest();

    Lead lido = ler(l.Id);
    Assert.areNotEqual(inativo, lido.OwnerId, 'T3: o inativo nunca recebe.');
    assertAtribuido(lido, depois, 'Rodizio', 'T3 próximo ativo');
  }

  // ============================================================ T4/T5 preservação

  /** T4 (US-13 CA01). Opp ESG aberta do mesmo curso e cliente (e-mail, CPF, CNPJ): fica com o dono da Opp. */
  @IsTest
  static void t4PreservaDonoDaOportunidade() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    Id vendb = usuario('vendb').Id;
    Id cursoA = curso('ESGA-T01');
    Id contaSem = conta('Conta Sem CNPJ');
    List<Opportunity> opps = new List<Opportunity>{
      new Opportunity(RecordTypeId = rtOpp('ESG'), Name = PREFIXO + ' T4 Email', AccountId = contaSem, ContactId = contato('Email'),
        ESG_Curso__c = cursoA, OwnerId = vendb, CloseDate = Date.today().addDays(30), StageName = 'Negociação'),
      new Opportunity(RecordTypeId = rtOpp('ESG'), Name = PREFIXO + ' T4 CPF', AccountId = contaSem, ContactId = contato('CPF'),
        ESG_Curso__c = cursoA, OwnerId = vendb, CloseDate = Date.today().addDays(30), StageName = 'Negociação'),
      new Opportunity(RecordTypeId = rtOpp('ESG'), Name = PREFIXO + ' T4 CNPJ', AccountId = conta('Conta CNPJ'),
        ESG_Curso__c = cursoA, OwnerId = vendb, CloseDate = Date.today().addDays(30), StageName = 'Negociação')
    };
    insert as system opps;
    Map<Id, Opportunity> oppsAntes = new Map<Id, Opportunity>(
      [SELECT Id, OwnerId, StageName, LastModifiedDate, SystemModstamp FROM Opportunity WHERE Id IN :opps WITH SYSTEM_MODE]
    );

    Lead porEmail = novoSql('T4 Email', '  Cliente.EMAIL@Exemplo.invalid ', cursoA);
    Lead porCpf = novoSql('T4 CPF', 't4cpf@exemplo.invalid', cursoA);
    porCpf.CPF__c = CPF_CONTATO;
    Lead porCnpj = novoSql('T4 CNPJ', 't4cnpj@exemplo.invalid', cursoA);
    porCnpj.CNPJ__c = CNPJ_CONTA;

    Test.startTest();
    insert as system new List<Lead>{ porEmail, porCpf, porCnpj };
    Test.stopTest();

    assertAtribuido(ler(porEmail.Id), vendb, 'Preservado', 'T4 por e-mail');
    assertAtribuido(ler(porCpf.Id), vendb, 'Preservado', 'T4 por CPF');
    assertAtribuido(ler(porCnpj.Id), vendb, 'Preservado', 'T4 por CNPJ');
    Assert.areEqual(0, totalDistribuido(), 'T4: preservação não avança o ponteiro do rodízio.');
    for (Opportunity o : [SELECT Id, OwnerId, StageName, SystemModstamp FROM Opportunity WHERE Id IN :opps WITH SYSTEM_MODE]) {
      Opportunity a = oppsAntes.get(o.Id);
      Assert.areEqual(a.OwnerId, o.OwnerId, 'T4: dono da Opp inalterado.');
      Assert.areEqual(a.StageName, o.StageName, 'T4: etapa da Opp inalterada.');
      Assert.areEqual(a.SystemModstamp, o.SystemModstamp, 'T4: a Opp não é gravada.');
    }
  }

  /** T5 (US-13 CA02). Outro curso, Opp fechada, dono inativo e homônimo: vão para o rodízio. */
  @IsTest
  static void t5SemPreservacaoVaiParaRodizio() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    Id vendb = usuario('vendb').Id;
    Id cursoA = curso('ESGA-T01');
    Id cursoB = curso('ESGA-T02');
    Id contaSem = conta('Conta Sem CNPJ');
    insert as system new List<Opportunity>{
      // Aberta, mesmo cliente (e-mail), OUTRO curso.
      new Opportunity(RecordTypeId = rtOpp('ESG'), Name = PREFIXO + ' T5 Outro Curso', AccountId = contaSem, ContactId = contato('Email'),
        ESG_Curso__c = cursoB, OwnerId = vendb, CloseDate = Date.today().addDays(30), StageName = 'Negociação'),
      // Mesmo curso e cliente (CPF), FECHADA.
      new Opportunity(RecordTypeId = rtOpp('ESG'), Name = PREFIXO + ' T5 Fechada', AccountId = contaSem, ContactId = contato('CPF'),
        ESG_Curso__c = cursoA, OwnerId = vendb, CloseDate = Date.today(), StageName = 'Perdido', ESG_Motivo_Perda__c = 'Preço')
    };

    Lead outroCurso = novoSql('T5 Outro Curso', 'cliente.email@exemplo.invalid', cursoA);
    Lead fechada = novoSql('T5 Fechada', 't5f@exemplo.invalid', cursoA);
    fechada.CPF__c = CPF_CONTATO;
    Lead donoInativo = novoSql('T5 Dono Inativo', 'cliente.inativo@exemplo.invalid', cursoA);
    // Homônimo do Contato do e-mail, sem e-mail, CPF ou CNPJ iguais.
    Lead homonimo = novoSql('Email', 't5homonimo@exemplo.invalid', cursoA);
    homonimo.LastName = PREFIXO + ' Email';

    Test.startTest();
    insert as system new List<Lead>{ outroCurso, fechada, donoInativo, homonimo };
    Test.stopTest();

    for (Lead l : [SELECT Id, LastName, ESG_Distribuicao__c, OwnerId FROM Lead WHERE Id IN :new List<Id>{ outroCurso.Id, fechada.Id, donoInativo.Id, homonimo.Id } WITH SYSTEM_MODE]) {
      Assert.areEqual('Rodizio', l.ESG_Distribuicao__c, 'T5: ' + l.LastName + ' vai para o rodízio.');
      Assert.areNotEqual(usuario('vinat').Id, l.OwnerId, 'T5: ' + l.LastName + ' nunca fica com o inativo.');
    }
    Assert.areEqual(4, totalDistribuido(), 'T5: o ponteiro avança uma vez por SQL.');
  }

  // ============================================================ T6 contingência

  /** T6 (N10). Grupo vazio: fila, Contingência, sem prazo e sem evento; um e-mail por transação. */
  @IsTest
  static void t6GrupoVazioVaiParaFila() {
    SCORodizioService.grupoOverride = GRUPO_VAZIO;
    Lead a = novoSql('T6 A', 't6a@exemplo.invalid', curso('ESGA-T01'));
    Lead b = novoSql('T6 B', 't6b@exemplo.invalid', curso('ESGA-T02'));
    Integer emails;
    Test.startTest();
    insert as system new List<Lead>{ a, b };
    emails = Limits.getEmailInvocations();
    Test.stopTest();

    assertContingencia(ler(a.Id), 'T6 grupo vazio A');
    assertContingencia(ler(b.Id), 'T6 grupo vazio B');
    Assert.areEqual(1, emails, 'T6: um envio de e-mail por transação (a Diretoria ESG recebe a lista).');
    Assert.areEqual(1, [SELECT COUNT() FROM User WHERE IsActive = TRUE AND UserRole.DeveloperName = 'Diretoria_ESG' AND Id = :usuario('gestor').Id WITH SYSTEM_MODE],
      'T6: o GESTOR_ESG é destinatário (ativo com papel Diretoria_ESG).');
  }

  /** T6b (N10). Erro forçado (horário inexistente): contingência, nada de evento, ponteiro desfeito. */
  @IsTest
  static void t6bErroForcadoVaiParaFila() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    ESGDistribuicaoSQLService.horarioOverride = 'Horário Inexistente ESG L3';
    Lead l = novoSql('T6b', 't6b@exemplo.invalid', curso('ESGA-T01'));
    Integer emails;
    Test.startTest();
    insert as system l;
    emails = Limits.getEmailInvocations();
    Test.stopTest();

    assertContingencia(ler(l.Id), 'T6b erro forçado');
    Assert.areEqual(0, totalDistribuido(), 'T6b: o savepoint desfaz o avanço do ponteiro.');
    Assert.areEqual(1, emails, 'T6b: a Diretoria é avisada também no erro.');
  }

  // ============================================================ T7 prazo

  /** T7 (US-16). Segunda 14h → terça 14h; sexta 16h → segunda 17h; véspera de feriado pula o feriado. */
  @IsTest
  static void t7PrazoEmHorasUteis() {
    Id bh = horarioEsg();
    // 01/03/2027 é segunda-feira; 05/03/2027 é sexta; 21/04/2027 (Tiradentes) é quarta.
    Datetime segunda = sp(2027, 3, 1, 14);
    Datetime sexta = sp(2027, 3, 5, 16);
    Datetime vespera = sp(2027, 4, 20, 14);

    Assert.areEqual(prazoEsperado(segunda), prazoCalculado(segunda), 'T7: segunda = BusinessHours.add recalculado.');
    Assert.areEqual(sp(2027, 3, 2, 14), prazoCalculado(segunda), 'T7: segunda 14h → terça 14h.');
    Assert.areEqual(prazoEsperado(sexta), prazoCalculado(sexta), 'T7: sexta = BusinessHours.add recalculado.');
    Assert.areEqual(sp(2027, 3, 8, 17), prazoCalculado(sexta), 'T7: sexta 16h → segunda 17h.');
    Assert.isFalse(BusinessHours.isWithin(bh, sp(2027, 4, 21, 12)), 'T7: Tiradentes fora do horário ESG (feriado associado).');
    Assert.areEqual(prazoEsperado(vespera), prazoCalculado(vespera), 'T7: véspera = BusinessHours.add recalculado.');
    Assert.areEqual(sp(2027, 4, 22, 14), prazoCalculado(vespera), 'T7: véspera de feriado 14h → dia seguinte ao feriado 14h.');

    // Pelo fluxo real: o prazo do Lead é o recalculado a partir da atribuição.
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    Lead l = novoSql('T7', 't7@exemplo.invalid', curso('ESGA-T01'));
    Test.startTest();
    insert as system l;
    Test.stopTest();
    Lead lido = ler(l.Id);
    Assert.areEqual(prazoEsperado(lido.ESG_Data_Atribuicao_SQL__c), lido.ESG_Prazo_Primeiro_Contato__c, 'T7: prazo do Lead.');
  }

  // ============================================================ T8 SLA

  /** T8 (US-16 CA01/CA02). Prazo vencido sem contato: vencido; com contato ou convertido: não. */
  @IsTest
  static void t8SlaVencido() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    Lead l = novoSql('T8', 't8@exemplo.invalid', curso('ESGA-T01'));
    // Massa L4 (CLICKUP-12728): converter Lead ESG exige o tipo de cliente.
    l.ESG_Tipo_Cliente__c = 'PF';
    insert as system l;
    Assert.isFalse(ler(l.Id).ESG_SLA_Vencido__c, 'T8: prazo no futuro não está vencido.');

    update as system new Lead(Id = l.Id, ESG_Prazo_Primeiro_Contato__c = System.now().addHours(-1));
    Assert.isTrue(ler(l.Id).ESG_SLA_Vencido__c, 'T8: prazo no passado sem contato → vencido.');

    update as system new Lead(Id = l.Id, ESG_Data_Primeiro_Contato__c = System.now());
    Assert.isFalse(ler(l.Id).ESG_SLA_Vencido__c, 'T8: com primeiro contato → não vencido.');

    update as system new Lead(Id = l.Id, ESG_Data_Primeiro_Contato__c = null);
    Test.startTest();
    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(l.Id);
    lc.setConvertedStatus('Convertido');
    // Massa L4 (CLICKUP-12728): a conversão ESG cria a Oportunidade e exige a
    // permissão ESG_Converter_Lead (PS de cargo): converte a Diretoria ESG.
    Database.LeadConvertResult r;
    System.runAs(usuario('gestor')) {
      r = Database.convertLead(lc, false, AccessLevel.SYSTEM_MODE);
    }
    Test.stopTest();
    Assert.isTrue(r.isSuccess(), 'T8: massa — conversão: ' + r.getErrors());
    Lead convertido = ler(l.Id);
    Assert.isTrue(convertido.IsConverted, 'T8: convertido.');
    Assert.isFalse(convertido.ESG_SLA_Vencido__c, 'T8: convertido → não vencido.');
  }

  // ============================================================ T9 idempotência

  /** T9. Edição, saída e volta para SQL e chamada dupla: nada é distribuído de novo. */
  @IsTest
  static void t9Idempotencia() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    Lead l = novoSql('T9', 't9@exemplo.invalid', curso('ESGA-T01'));
    insert as system l;
    Lead original = ler(l.Id);
    Assert.areEqual('Rodizio', original.ESG_Distribuicao__c, 'T9: massa — distribuído.');

    Test.startTest();
    update as system new Lead(Id = l.Id, Company = PREFIXO + ' T9 Editada');
    update as system new Lead(Id = l.Id, Status = 'Em nutrição');
    update as system new Lead(Id = l.Id, Status = 'Qualificado_SQL');
    ESGDistribuicaoSQLService.distribuir(new List<Id>{ l.Id });
    ESGDistribuicaoSQLService.distribuir(new List<Id>{ l.Id });
    Test.stopTest();

    Lead depois = ler(l.Id);
    Assert.areEqual(original.OwnerId, depois.OwnerId, 'T9: dono inalterado.');
    Assert.areEqual(original.ESG_Data_SQL__c, depois.ESG_Data_SQL__c, 'T9: marco de SQL inalterado.');
    Assert.areEqual(original.ESG_Data_Atribuicao_SQL__c, depois.ESG_Data_Atribuicao_SQL__c, 'T9: atribuição inalterada.');
    Assert.areEqual(original.ESG_Prazo_Primeiro_Contato__c, depois.ESG_Prazo_Primeiro_Contato__c, 'T9: prazo inalterado.');
    Assert.areEqual(1, eventos(l.Id).size(), 'T9: um evento só.');
    Assert.areEqual(1, totalDistribuido(), 'T9: o ponteiro avançou uma vez.');
  }

  /** T9b. A chave de idempotência impede dois eventos para a mesma atribuição. */
  @IsTest
  static void t9bChaveDeIdempotencia() {
    Lead l = novoLead('T9b', 't9b@exemplo.invalid', curso('ESGA-T01'));
    insert as system l;
    Id leadId = l.Id;
    Datetime t = System.now();
    String chave = ESGDistribuicaoSQLService.chaveIdempotencia(leadId, t);
    Assert.areEqual(String.valueOf(leadId) + '|' + t.getTime(), chave, 'T9b: formato da chave.');
    Test.startTest();
    for (Integer i = 0; i < 2; i++) {
      Database.upsert(
        new ESG_Evento_Jornada__c(ESG_Lead__c = leadId, ESG_Situacao__c = 'Em_Atendimento', ESG_Tipo_Evento__c = 'Atribuicao_Rodizio',
          ESG_Data_Atribuicao__c = t, ESG_Chave_Idempotencia__c = chave),
        ESG_Evento_Jornada__c.ESG_Chave_Idempotencia__c,
        true,
        AccessLevel.SYSTEM_MODE
      );
    }
    Test.stopTest();
    Assert.areEqual(1, eventos(leadId).size(), 'T9b: upsert pela chave mantém um evento.');
  }

  // ============================================================ T10 volume

  /** T10. 200 SQLs num insert: alternância, 200 eventos, dentro dos limites; ponteiro avança 200. */
  @IsTest
  static void t10Volume200() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    List<Id> roster = rosterAtivo();
    Id cursoA = curso('ESGA-T01');
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      leads.add(novoSql('T10 ' + i, 't10.' + i + '@exemplo.invalid', cursoA));
    }
    Integer consultas;
    Integer dmls;
    Integer cpu;
    Test.startTest();
    insert as system leads;
    consultas = Limits.getQueries();
    dmls = Limits.getDmlStatements();
    cpu = Limits.getCpuTime();
    Test.stopTest();

    Assert.isTrue(consultas < Limits.getLimitQueries(), 'T10: SOQL dentro do limite: ' + consultas);
    Assert.isTrue(dmls < Limits.getLimitDmlStatements(), 'T10: DML dentro do limite: ' + dmls);
    Assert.isTrue(cpu < Limits.getLimitCpuTime(), 'T10: CPU dentro do limite: ' + cpu);
    List<Lead> lidos = [
      SELECT Id, OwnerId, ESG_Distribuicao__c, ESG_Prazo_Primeiro_Contato__c
      FROM Lead
      WHERE Id IN :leads
      WITH SYSTEM_MODE
      ORDER BY Id ASC
    ];
    Assert.areEqual(200, lidos.size(), 'T10: 200 Leads.');
    for (Integer i = 0; i < lidos.size(); i++) {
      Assert.areEqual('Rodizio', lidos[i].ESG_Distribuicao__c, 'T10: Lead ' + i + ' no rodízio.');
      Assert.areEqual(roster[Math.mod(i, 2)], lidos[i].OwnerId, 'T10: alternância no Lead ' + i + '.');
      Assert.isNotNull(lidos[i].ESG_Prazo_Primeiro_Contato__c, 'T10: prazo no Lead ' + i + '.');
    }
    Assert.areEqual(200, [SELECT COUNT() FROM ESG_Evento_Jornada__c WHERE ESG_Lead__c IN :leads WITH SYSTEM_MODE], 'T10: 200 eventos.');
    Assert.areEqual(200, totalDistribuido(), 'T10: o ponteiro avança 200.');
  }

  // ============================================================ T11 isolamento

  /** T11. Leads SOL, SCO, STE e ADV: nem o flow nem o serviço tocam neles. */
  @IsTest
  static void t11OutrasBUsIntactas() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    List<Lead> outros = new List<Lead>();
    // CNPJ válido e distinto por BU: SOL (e outras) exigem CNPJ no Lead.
    Map<String, String> cnpjPorBu = new Map<String, String>{
      'SOL' => '11.222.333/0001-81',
      'SCO' => '22.333.444/0001-81',
      'STE' => '33.444.555/0001-81',
      'ADV' => '44.555.666/0001-81'
    };
    for (String rt : new List<String>{ 'SOL', 'SCO', 'STE', 'ADV' }) {
      outros.add(
        new Lead(
          RecordTypeId = rtLead(rt),
          LastName = PREFIXO + ' T11 ' + rt,
          Company = PREFIXO + ' T11 ' + rt,
          Email = 't11.' + rt.toLowerCase() + '@exemplo.invalid',
          CNPJ__c = cnpjPorBu.get(rt),
          LeadSource = 'Lista_Outbound'
        )
      );
    }
    insert as system outros;
    Map<Id, Lead> antes = new Map<Id, Lead>([SELECT Id, OwnerId, Status FROM Lead WHERE Id IN :outros WITH SYSTEM_MODE]);

    Test.startTest();
    ESGDistribuicaoSQLService.distribuir(new List<Id>(antes.keySet()));
    Test.stopTest();

    for (Lead l : [SELECT Id, OwnerId, Status, ESG_Distribuicao__c, ESG_Data_SQL__c, ESG_Data_Atribuicao_SQL__c FROM Lead WHERE Id IN :outros WITH SYSTEM_MODE]) {
      Assert.areEqual(antes.get(l.Id).OwnerId, l.OwnerId, 'T11: dono inalterado.');
      Assert.isNull(l.ESG_Distribuicao__c, 'T11: sem distribuição ESG.');
      Assert.isNull(l.ESG_Data_SQL__c, 'T11: sem marco ESG.');
      Assert.isNull(l.ESG_Data_Atribuicao_SQL__c, 'T11: sem atribuição ESG.');
    }
    Assert.areEqual(0, [SELECT COUNT() FROM ESG_Evento_Jornada__c WHERE ESG_Lead__c IN :outros WITH SYSTEM_MODE], 'T11: sem eventos.');
    Assert.isNull(estado(), 'T11: o rodízio ESG nem é consultado.');
  }

  // ============================================================ T12 acesso

  /** T12 (CA03). FLS somente leitura; eventos: vendedor vê os seus, gestor vê todos; ninguém cria, edita ou apaga. */
  @IsTest
  static void t12AcessoPorPersona() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
    List<Id> roster = rosterAtivo();
    Lead l1 = novoSql('T12 Um', 't12um@exemplo.invalid', curso('ESGA-T01'));
    Lead l2 = novoSql('T12 Dois', 't12dois@exemplo.invalid', curso('ESGA-T01'));
    insert as system new List<Lead>{ l1, l2 };
    Assert.areEqual(roster[0], ler(l1.Id).OwnerId, 'T12: massa — primeiro SQL no primeiro vendedor.');
    Assert.areEqual(roster[1], ler(l2.Id).OwnerId, 'T12: massa — segundo SQL no segundo vendedor.');
    User venda = usuario('venda');
    User vendb = usuario('vendb');
    User gestor = usuario('gestor');
    User vsol = usuario('vsol');
    List<String> camposLead = new List<String>{
      'ESG_Distribuicao__c',
      'ESG_Data_SQL__c',
      'ESG_Data_Atribuicao_SQL__c',
      'ESG_Prazo_Primeiro_Contato__c',
      'ESG_Data_Primeiro_Contato__c'
    };

    Test.startTest();
    for (User u : new List<User>{ venda, vsol }) {
      System.runAs(u) {
        Map<String, Schema.SObjectField> campos = Schema.SObjectType.Lead.fields.getMap();
        for (String c : camposLead) {
          Assert.isFalse(campos.get(c).getDescribe().isUpdateable(), 'T12: ' + u.Id + ' não edita ' + c + '.');
        }
      }
    }
    System.runAs(venda) {
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Lead.fields.getMap();
      for (String c : camposLead) {
        Assert.isTrue(campos.get(c).getDescribe().isAccessible(), 'T12: VEND_A lê ' + c + '.');
      }
    }

    Map<Id, Integer> visiveis = new Map<Id, Integer>();
    Map<Id, Set<Id>> donosVisiveis = new Map<Id, Set<Id>>();
    for (User u : new List<User>{ venda, vendb, gestor }) {
      System.runAs(u) {
        Schema.DescribeSObjectResult d = Schema.SObjectType.ESG_Evento_Jornada__c;
        Assert.isTrue(d.isAccessible(), 'T12: ' + u.Id + ' lê o objeto de evento.');
        Assert.isFalse(d.isCreateable(), 'T12: ' + u.Id + ' não cria evento.');
        Assert.isFalse(d.isUpdateable(), 'T12: ' + u.Id + ' não edita evento.');
        Assert.isFalse(d.isDeletable(), 'T12: ' + u.Id + ' não apaga evento.');
        Set<Id> donos = new Set<Id>();
        List<ESG_Evento_Jornada__c> evs = [
          SELECT Id, OwnerId
          FROM ESG_Evento_Jornada__c
          WHERE ESG_Lead__c IN (:l1.Id, :l2.Id)
          WITH USER_MODE
        ];
        for (ESG_Evento_Jornada__c e : evs) {
          donos.add(e.OwnerId);
        }
        visiveis.put(u.Id, evs.size());
        donosVisiveis.put(u.Id, donos);
        Database.SaveResult sr = Database.insert(
          new ESG_Evento_Jornada__c(ESG_Lead__c = l1.Id, ESG_Situacao__c = 'Em_Atendimento'),
          false,
          AccessLevel.USER_MODE
        );
        Assert.isFalse(sr.isSuccess(), 'T12: ' + u.Id + ' não grava evento em user mode.');
      }
    }
    System.runAs(vsol) {
      Assert.isFalse(Schema.SObjectType.ESG_Evento_Jornada__c.isCreateable(), 'T12: VEND_SOL não cria evento.');
      Assert.isFalse(Schema.SObjectType.ESG_Evento_Jornada__c.isAccessible(), 'T12: VEND_SOL não lê eventos ESG.');
    }
    Test.stopTest();

    Assert.areEqual(1, visiveis.get(venda.Id), 'T12: VEND_A vê só o próprio evento.');
    Assert.areEqual(new Set<Id>{ venda.Id }, donosVisiveis.get(venda.Id), 'T12: o evento visível ao VEND_A é dele.');
    Assert.areEqual(1, visiveis.get(vendb.Id), 'T12: VEND_B vê só o próprio evento.');
    Assert.areEqual(2, visiveis.get(gestor.Id), 'T12: GESTOR_ESG vê os eventos dos dois vendedores.');
  }
}
