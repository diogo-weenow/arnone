/**
 * CLICKUP-12773 (R4, US-53) — ESG Academy: durações em dias do calendário de São Paulo.
 *
 * Cobre:
 *  - ESG_Dias_Ate_SQL__c e ESG_Dias_Ate_Matricula__c (fórmulas inalteradas) com instantes fixos perto da
 *    meia-noite de Brasília e entre 00:00 e 03:00 BRT (trava contra deslocamento duplo);
 *  - ESG_Dias_SQL_Ate_Conversao__c (nova base: marco ESG_Data_Conversao__c);
 *  - flow ESG_Lead_BeforeSave_Marcos gravando ESG_Data_Conversao__c uma única vez na conversão real.
 *
 * Comportamento medido na ArnoneDev (prova de 13/12/2026): DATEVALUE de Date/Time usa o fuso do usuário em
 * contexto. Todas as leituras rodam como usuário em America/Sao_Paulo. Instantes fixos com
 * Test.setCreatedDate e marcos pré-preenchidos: os resultados não dependem da hora em que o teste roda.
 */
@IsTest
private class ESGDuracaoFusoTest {
  private static final String PREFIXO = 'ZR4T';
  private static final String GRUPO_A = 'ESG_R4_Rodizio_A';
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String SP = 'America/Sao_Paulo';
  private static Map<String, User> cacheUsuarios;

  @TestSetup
  static void semear() {
    Map<String, User> us = new Map<String, User>{
      'venda' => novoUsuario('venda', 'Comercial_ESG', 'Standard User'),
      'admin' => novoUsuario('admin', 'Diretoria_Grupo', 'System Administrator')
    };
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert as system us.values();
      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_ESG_Comercial', 'PS_Cargo_Vendedor')
        WITH SYSTEM_MODE
      ]) {
        ps.put(p.Name, p.Id);
      }
      Assert.areEqual(2, ps.size(), 'Os PS da persona precisam existir.');
      insert as system new List<PermissionSetAssignment>{
        new PermissionSetAssignment(AssigneeId = us.get('venda').Id, PermissionSetId = ps.get('PS_ESG_Comercial')),
        new PermissionSetAssignment(AssigneeId = us.get('venda').Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')),
        new PermissionSetAssignment(AssigneeId = us.get('admin').Id, PermissionSetId = ps.get('PS_ESG_Comercial'))
      };
      Group a = new Group(Name = 'ESG R4 Rodizio A', DeveloperName = GRUPO_A, Type = 'Regular');
      insert as system a;
      insert as system new GroupMember(GroupId = a.Id, UserOrGroupId = us.get('venda').Id);
    }

    Product2 curso = new Product2(Name = PREFIXO + ' Curso', ProductCode = 'ESGA-ZR4T', Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true);
    insert as system curso;
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    insert as system new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = curso.Id, UnitPrice = 1500, IsActive = true);
    insert as system new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = curso.Id, UnitPrice = 1500, IsActive = true);
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel, String perfil) {
    Profile p = [SELECT Id FROM Profile WHERE Name = :perfil WITH SYSTEM_MODE LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel WITH SYSTEM_MODE LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'R4 ' + apelido,
      CommunityNickname = ('zr4t' + apelido + unico).left(40),
      Alias = ('zr4' + apelido).left(8),
      Email = 'zr4t.' + apelido + '@arnone.invalid',
      Username = 'zr4t.' + apelido + unico + '@arnone.esgr4.test.invalid',
      ProfileId = p.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = SP,
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuario(String apelido) {
    if (cacheUsuarios == null) {
      cacheUsuarios = new Map<String, User>();
      for (User u : [SELECT Id, LastName FROM User WHERE FirstName = :PREFIXO WITH SYSTEM_MODE]) {
        cacheUsuarios.put(u.LastName.removeStart('R4 '), u);
      }
    }
    return cacheUsuarios.get(apelido);
  }

  private static Id rtLead(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Datetime z(String iso) {
    return (Datetime) JSON.deserialize('"' + iso + '"', Datetime.class);
  }

  /** Lead ESG fora de SQL (sem distribuição), com os marcos informados pelo admin. */
  private static Lead leadEsg(String nome, Datetime sql, Datetime conversao) {
    return new Lead(
      RecordTypeId = rtLead('ESG'),
      FirstName = 'Pessoa',
      LastName = PREFIXO + ' ' + nome,
      Company = PREFIXO + ' ' + nome,
      Email = 'zr4t.' + nome.toLowerCase().replace(' ', '') + '@exemplo.invalid',
      ESG_Data_SQL__c = sql,
      ESG_Data_Conversao__c = conversao
    );
  }

  /** Lê os Leads como usuário em America/Sao_Paulo (as fórmulas usam o fuso de quem lê). */
  private static Map<Id, Lead> lerLeads(Set<Id> ids) {
    Map<Id, Lead> m;
    System.runAs(usuario('admin')) {
      m = new Map<Id, Lead>(
        [
          SELECT Id, IsConverted, ESG_Data_SQL__c, ESG_Data_Conversao__c, ESG_Dias_Ate_SQL__c, ESG_Dias_SQL_Ate_Conversao__c
          FROM Lead
          WHERE Id IN :ids
          WITH SYSTEM_MODE
        ]
      );
    }
    return m;
  }

  /** Dia do calendário de São Paulo de um instante (base esperada das fórmulas). */
  private static Date diaSp(Datetime instante) {
    return Date.valueOf(instante.format('yyyy-MM-dd', SP));
  }

  // ============================================================ 1-3, 1b: dias até SQL

  /**
   * C01 mesmo dia local (20:30 e 22:00 BRT) = 0; C02 virada local = 1; C03 21:30 e 23:30 BRT = 0;
   * C01b entre 00:00 e 03:00 BRT (01:00 e 10:00 BRT do mesmo dia) = 0, trava contra deslocamento duplo.
   */
  @IsTest
  static void c01a03DiasAteSql() {
    Lead c1 = leadEsg('C01', z('2026-03-11T01:00:00Z'), null);
    Lead c2 = leadEsg('C02', z('2026-03-11T13:00:00Z'), null);
    Lead c3 = leadEsg('C03', z('2026-03-11T02:30:00Z'), null);
    Lead c1b = leadEsg('C01b', z('2026-03-11T13:00:00Z'), null);
    System.runAs(usuario('admin')) {
      insert as system new List<Lead>{ c1, c2, c3, c1b };
    }
    Test.setCreatedDate(c1.Id, z('2026-03-10T23:30:00Z'));
    Test.setCreatedDate(c2.Id, z('2026-03-10T23:30:00Z'));
    Test.setCreatedDate(c3.Id, z('2026-03-11T00:30:00Z'));
    Test.setCreatedDate(c1b.Id, z('2026-03-11T04:00:00Z'));

    Test.startTest();
    Map<Id, Lead> d = lerLeads(new Set<Id>{ c1.Id, c2.Id, c3.Id, c1b.Id });
    Test.stopTest();

    Assert.areEqual(z('2026-03-11T01:00:00Z'), d.get(c1.Id).ESG_Data_SQL__c, 'C01: o flow não regrava o marco informado.');
    Assert.areEqual(0, d.get(c1.Id).ESG_Dias_Ate_SQL__c, 'C01: 20:30 e 22:00 BRT do mesmo dia = 0.');
    Assert.areEqual(1, d.get(c2.Id).ESG_Dias_Ate_SQL__c, 'C02: 20:30 BRT do dia 10 e 10:00 BRT do dia 11 = 1.');
    Assert.areEqual(0, d.get(c3.Id).ESG_Dias_Ate_SQL__c, 'C03: 21:30 e 23:30 BRT do dia 10 = 0.');
    Assert.areEqual(0, d.get(c1b.Id).ESG_Dias_Ate_SQL__c, 'C01b: 01:00 e 10:00 BRT do dia 11 = 0 (sem deslocamento duplo).');
  }

  // ============================================================ 4, 4b: SQL até a conversão

  /** C04 SQL 20:00 BRT e conversão 23:00 BRT = 0; conversão 2 dias depois = 2; sem conversão = vazio. C04b 10:00 e 22:00 BRT = 0 (bug da L4). */
  @IsTest
  static void c04SqlAteConversao() {
    Datetime sql = z('2026-03-10T23:00:00Z');
    Lead mesmoDia = leadEsg('C04 mesmo dia', sql, z('2026-03-11T02:00:00Z'));
    Lead doisDias = leadEsg('C04 dois dias', sql, z('2026-03-12T12:00:00Z'));
    Lead semConversao = leadEsg('C04 sem conversao', sql, null);
    Lead noite = leadEsg('C04b noite', z('2026-03-10T13:00:00Z'), z('2026-03-11T01:00:00Z'));
    System.runAs(usuario('admin')) {
      insert as system new List<Lead>{ mesmoDia, doisDias, semConversao, noite };
    }

    Test.startTest();
    Map<Id, Lead> d = lerLeads(new Set<Id>{ mesmoDia.Id, doisDias.Id, semConversao.Id, noite.Id });
    Test.stopTest();

    Assert.areEqual(0, d.get(mesmoDia.Id).ESG_Dias_SQL_Ate_Conversao__c, 'C04: 20:00 e 23:00 BRT do mesmo dia = 0.');
    Assert.areEqual(2, d.get(doisDias.Id).ESG_Dias_SQL_Ate_Conversao__c, 'C04: conversão dois dias depois = 2.');
    Assert.isNull(d.get(semConversao.Id).ESG_Dias_SQL_Ate_Conversao__c, 'C04: sem conversão, vazio.');
    Assert.areEqual(0, d.get(noite.Id).ESG_Dias_SQL_Ate_Conversao__c, 'C04b: 10:00 e 22:00 BRT do mesmo dia = 0.');
  }

  // ============================================================ 5: dias até a matrícula

  /** C05 Opp criada 22:00 BRT do dia 10: matrícula 10/03 = 0; 11/03 = 1. C05b criada 01:00 BRT do dia 11, matrícula 11/03 = 0. */
  @IsTest
  static void c05DiasAteMatricula() {
    Id rtEsg = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId();
    Account conta = new Account(Name = PREFIXO + ' Conta');
    insert as system conta;
    List<Opportunity> os = new List<Opportunity>();
    for (String sufixo : new List<String>{ 'C05 dia 10', 'C05 dia 11', 'C05b madrugada' }) {
      os.add(new Opportunity(RecordTypeId = rtEsg, Name = PREFIXO + ' ' + sufixo, AccountId = conta.Id, CloseDate = Date.newInstance(2026, 4, 30), StageName = 'Negociação'));
    }
    System.runAs(usuario('admin')) {
      insert as system os;
    }
    Test.setCreatedDate(os[0].Id, z('2026-03-11T01:00:00Z'));
    Test.setCreatedDate(os[1].Id, z('2026-03-11T01:00:00Z'));
    Test.setCreatedDate(os[2].Id, z('2026-03-11T04:00:00Z'));
    System.runAs(usuario('admin')) {
      // Ajuste do admin no teste (campo somente leitura para os usuários).
      update as system new List<Opportunity>{
        new Opportunity(Id = os[0].Id, ESG_Data_Matricula__c = Date.newInstance(2026, 3, 10)),
        new Opportunity(Id = os[1].Id, ESG_Data_Matricula__c = Date.newInstance(2026, 3, 11)),
        new Opportunity(Id = os[2].Id, ESG_Data_Matricula__c = Date.newInstance(2026, 3, 11))
      };
    }

    Map<Id, Opportunity> d;
    Test.startTest();
    System.runAs(usuario('admin')) {
      d = new Map<Id, Opportunity>([SELECT Id, ESG_Dias_Ate_Matricula__c FROM Opportunity WHERE Id IN :os WITH SYSTEM_MODE]);
    }
    Test.stopTest();

    Assert.areEqual(0, d.get(os[0].Id).ESG_Dias_Ate_Matricula__c, 'C05: criada 22:00 BRT do dia 10, matrícula 10/03 = 0.');
    Assert.areEqual(1, d.get(os[1].Id).ESG_Dias_Ate_Matricula__c, 'C05: criada 22:00 BRT do dia 10, matrícula 11/03 = 1.');
    Assert.areEqual(0, d.get(os[2].Id).ESG_Dias_Ate_Matricula__c, 'C05b: criada 01:00 BRT do dia 11, matrícula 11/03 = 0.');
  }

  // ============================================================ 6-7: marco gravado na conversão real

  /** C06 conversão real grava o marco (agora ± 1 min) e a duração confere com as datas de São Paulo. C07 marco não regravado; outra BU fica vazia. */
  @IsTest
  static void c06c07MarcoNaConversao() {
    Lead l = new Lead(
      RecordTypeId = rtLead('ESG'),
      FirstName = 'Pessoa',
      LastName = PREFIXO + ' C06',
      Company = PREFIXO + ' C06',
      Email = 'zr4t.c06@exemplo.invalid',
      Status = 'Qualificado_SQL',
      ESG_Curso_Interesse__c = [SELECT Id FROM Product2 WHERE ProductCode = 'ESGA-ZR4T' WITH SYSTEM_MODE LIMIT 1].Id,
      ESG_Sinal_Intencao__c = 'Pediu_Especialista',
      ESG_Tipo_Cliente__c = 'PF',
      CPF__c = '12345678909'
    );
    SCORodizioService.grupoOverride = GRUPO_A;
    insert as system l;
    Lead adv = new Lead(
      RecordTypeId = rtLead('ADV'),
      FirstName = PREFIXO,
      LastName = 'Lead ADV',
      Company = PREFIXO + ' Empresa ADV',
      Status = 'Novo',
      CNPJ__c = '82345678000195',
      NumberOfEmployees = 40
    );
    System.runAs(usuario('admin')) {
      insert as system adv;
    }

    Datetime antes = Datetime.now().addMinutes(-1);
    Test.startTest();
    System.runAs(usuario('venda')) {
      Database.LeadConvert lc = new Database.LeadConvert();
      lc.setLeadId(l.Id);
      lc.setConvertedStatus('Convertido');
      Database.convertLead(lc, true);
    }
    System.runAs(usuario('admin')) {
      Database.LeadConvert lcAdv = new Database.LeadConvert();
      lcAdv.setLeadId(adv.Id);
      lcAdv.setConvertedStatus('Qualificado');
      lcAdv.setDoNotCreateOpportunity(true);
      Database.convertLead(lcAdv, true);
    }
    Test.stopTest();
    Datetime depois = Datetime.now().addMinutes(1);

    Map<Id, Lead> d = lerLeads(new Set<Id>{ l.Id, adv.Id });
    Lead c = d.get(l.Id);
    Assert.isTrue(c.IsConverted, 'C06: Lead convertido.');
    Assert.isNotNull(c.ESG_Data_Conversao__c, 'C06: marco da conversão gravado.');
    Assert.isTrue(c.ESG_Data_Conversao__c >= antes && c.ESG_Data_Conversao__c <= depois, 'C06: marco = agora (' + c.ESG_Data_Conversao__c + ').');
    Assert.isNotNull(c.ESG_Data_SQL__c, 'C06: marco do SQL gravado pelo flow.');
    Integer esperado = diaSp(c.ESG_Data_SQL__c).daysBetween(diaSp(c.ESG_Data_Conversao__c));
    Assert.areEqual(esperado, c.ESG_Dias_SQL_Ate_Conversao__c, 'C06: dias do SQL até a conversão pelas datas de São Paulo.');
    Assert.isTrue(d.get(adv.Id).IsConverted, 'C07: Lead ADV convertido.');
    Assert.isNull(d.get(adv.Id).ESG_Data_Conversao__c, 'C07: Lead de outra BU não recebe o marco.');

    // C07: uma atualização depois da conversão não regrava o marco. Lead convertido pode recusar edição
    // (sem "Editar Leads convertidos"); nos dois casos o marco tem de continuar o mesmo.
    Database.SaveResult r;
    System.runAs(usuario('admin')) {
      r = Database.update(new Lead(Id = l.Id, Description = 'C07 edição após a conversão'), false, AccessLevel.SYSTEM_MODE);
    }
    System.debug(LoggingLevel.INFO, 'C07 edição do Lead convertido: sucesso=' + r.isSuccess() + ' ' + r.getErrors());
    Assert.areEqual(c.ESG_Data_Conversao__c, lerLeads(new Set<Id>{ l.Id }).get(l.Id).ESG_Data_Conversao__c, 'C07: o marco não muda.');
  }
}
