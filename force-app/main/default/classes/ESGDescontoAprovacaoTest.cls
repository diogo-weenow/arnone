/**
 * CLICKUP-12733 (US-23), CLICKUP-12734 (US-24), CLICKUP-12783 (US-24.1), CLICKUP-12784 (US-24.2),
 * CLICKUP-12785 (US-24.3), CLICKUP-12786 (US-24.4) e CLICKUP-12735 (US-25) — ESG Academy:
 * desconto por alçada e campanha e aprovação pela Diretoria Comercial.
 *
 * Cobre:
 *  - Fórmula ESG_Alcada_Desconto__c (Vendedor, Campanha, Aprovado pela Diretoria, Exige) e limiares.
 *  - Campanha "Desconto ESG Academy": VR ESG_Campanha_Desconto_Teto_Valido, VR ESG_Campanha_Desconto_Vigente
 *    e lookup filter do campo ESG_Campanha_Desconto__c.
 *  - Flow ESG_Oportunidade_Teto_Campanha (before-save): retrato do teto na data em que o desconto ou a
 *    campanha foram informados, inclusive quando o desconto muda pelo roll-up da linha.
 *  - Processo ESG_Aprovacao_Desconto: envio, trava, aprovação, rejeição, recall, delegada, dono sem gestor,
 *    troca de dono. O flow ESG_Oportunidade_Resultado_Desconto (sino ao dono atual com o percentual e o nome
 *    de quem decidiu) é disparado pelo field update de status do processo: t09 e t11 (aprovado, inclusive pela
 *    delegada), t10 (rejeitado), t12 (dono trocado); t10b prova que o recall não dispara o sino. A prova de
 *    execução é a cobertura por elemento (FlowElementTestCoverage) em execução assíncrona.
 *  - VR ESG_Avanco_Exige_Desconto_Autorizado (US-25) e VR de linha ESG_Linha_Desconto_Valido.
 *  - Templates de e-mail (renderização), volume de 200 e acesso por persona.
 *
 * Massa própria, sem SeeAllData. Em produção o executor do teste não tem FLS em
 * OpportunityLineItem.Discount nem nos campos de BU: a massa usa "as system", as conferências usam
 * WITH SYSTEM_MODE e o acesso por persona é provado com System.runAs + USER_MODE.
 *
 * Observação: as etapas Paga e Matrícula Realizada têm VRs de outras fatias (dados do participante e
 * compromisso). Os cenários de bloqueio nessas etapas conferem a mensagem da alçada entre os erros
 * devolvidos; o cenário "já na etapa" usa Ganho.
 */
@IsTest
private class ESGDescontoAprovacaoTest {
  private static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  private static final String TIPO_CAMPANHA = 'Desconto ESG Academy';
  private static final String VENDEDOR = 'Vendedor';
  private static final String CAMPANHA = 'Campanha';
  private static final String APROVADO_DIRETORIA = 'Aprovado pela Diretoria';
  private static final String EXIGE = 'Exige aprovação da Diretoria';
  private static final String PAGA = 'Paga — Aguardando Turma';
  private static final String MATRICULA = 'Matrícula Realizada — Aguardando Turma';
  private static final String GANHO = 'Ganho';
  private static final String MSG_TETO = 'Campanha de desconto ESG Academy exige teto acima de 10% e até 25%, com data de início e de fim. Outras campanhas não têm teto.';
  private static final String MSG_VIGENTE = 'A campanha de desconto escolhida não está vigente hoje.';
  private static final String MSG_AVANCO = 'O desconto está fora da alçada e não foi aprovado pela Diretoria Comercial. Envie para aprovação ou ajuste o desconto antes de avançar.';
  private static final String MSG_LINHA = 'Informe o desconto entre 0% e 100%.';
  private static final Decimal PRECO_CURSO = 2000;
  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheCampanhas;
  private static Id cachePbe;
  private static Id cacheConta;

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      // Substituta e Diretora primeiro: a Diretora aponta a substituta como aprovadora delegada,
      // e as vendedoras apontam a Diretora como gestora.
      User subst = novoUsuario('subst', 'Diretoria_ESG');
      insert as system subst;
      User dir = novoUsuario('dir', 'Diretoria_ESG');
      dir.DelegatedApproverId = subst.Id;
      dir.UserPermissionsMarketingUser = true;
      insert as system dir;
      User vend = novoUsuario('vend', 'Comercial_ESG');
      vend.ManagerId = dir.Id;
      User vend2 = novoUsuario('vend2', 'Comercial_ESG');
      vend2.ManagerId = dir.Id;
      User semGestor = novoUsuario('semgestor', 'Comercial_ESG');
      User sol = novoUsuario('sol', 'Comercial_SOL');
      insert as system new List<User>{ vend, vend2, semGestor, sol };

      Map<Id, List<String>> psPorUsuario = new Map<Id, List<String>>{
        subst.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        dir.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        vend.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        vend2.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        semGestor.Id => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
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

    // Catálogo ESG com um curso.
    Product2 curso = new Product2(
      Name = 'T12733 Curso A',
      ProductCode = 'ESGA-T12733A',
      Unidade__c = 'ESG',
      Family = 'Educação & Treinamento',
      IsActive = true
    );
    insert as system curso;
    insert as system new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = curso.Id, UnitPrice = PRECO_CURSO, IsActive = true);
    Pricebook2 catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
    insert as system catalogo;
    insert as system new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = curso.Id, UnitPrice = PRECO_CURSO, IsActive = true);
    insert as system new Account(Name = 'T12733 Conta');

    // Campanhas criadas pela Diretora (Marketing User).
    System.runAs(usuarioPorApelido('dir')) {
      insert as system new List<Campaign>{
        campanha('vig20', 20, true, Date.today().addDays(-5), Date.today().addDays(30)),
        campanha('vig25', 25, true, Date.today().addDays(-5), Date.today().addDays(30)),
        campanha('inativa', 20, false, Date.today().addDays(-5), Date.today().addDays(30)),
        campanha('futura', 20, true, Date.today().addDays(5), Date.today().addDays(30)),
        campanha('vencida', 20, true, Date.today().addDays(-30), Date.today().addDays(-1)),
        new Campaign(Name = 'T12733 Camp evento', Type = 'Event', IsActive = true)
      };
    }
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'T12733',
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12733' + apelido + unico).left(40),
      Alias = ('t33' + apelido).left(8),
      Email = 't12733.' + apelido + '@arnone.invalid',
      Username = 't12733.' + apelido + unico + '@arnone.esgo2.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuarioPorApelido(String apelido) {
    return [SELECT Id FROM User WHERE FirstName = 'T12733' AND LastName = :('ESG ' + apelido) WITH SYSTEM_MODE LIMIT 1];
  }

  private static User usuario(String apelido) {
    if (cacheUsuarios == null) {
      cacheUsuarios = new Map<String, User>();
      for (User u : [SELECT Id, LastName FROM User WHERE FirstName = 'T12733' WITH SYSTEM_MODE]) {
        cacheUsuarios.put(u.LastName.removeStart('ESG '), u);
      }
    }
    return cacheUsuarios.get(apelido);
  }

  private static Campaign campanha(String apelido, Decimal teto, Boolean ativa, Date inicio, Date fim) {
    return new Campaign(
      Name = 'T12733 Camp ' + apelido,
      Type = TIPO_CAMPANHA,
      ESG_Teto_Desconto__c = teto,
      IsActive = ativa,
      StartDate = inicio,
      EndDate = fim
    );
  }

  private static Id campanhaId(String apelido) {
    if (cacheCampanhas == null) {
      cacheCampanhas = new Map<String, Id>();
      for (Campaign c : [SELECT Id, Name FROM Campaign WHERE Name LIKE 'T12733 Camp %' WITH SYSTEM_MODE]) {
        cacheCampanhas.put(c.Name.removeStart('T12733 Camp '), c.Id);
      }
    }
    return cacheCampanhas.get(apelido);
  }

  private static Id pbe() {
    if (cachePbe == null) {
      cachePbe = [
        SELECT Id
        FROM PricebookEntry
        WHERE Pricebook2.Name = :CATALOGO_ESG AND Product2.ProductCode = 'ESGA-T12733A'
        WITH SYSTEM_MODE
        LIMIT 1
      ]
      .Id;
    }
    return cachePbe;
  }

  private static Id contaId() {
    if (cacheConta == null) {
      cacheConta = [SELECT Id FROM Account WHERE Name = 'T12733 Conta' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheConta;
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Opportunity novaOpp(String sufixo, Id donoId, Id campanha) {
    return new Opportunity(
      RecordTypeId = rtOpp('ESG'),
      Name = 'T12733 Opp ' + sufixo,
      AccountId = contaId(),
      CloseDate = Date.today().addDays(30),
      StageName = 'Negociação',
      OwnerId = donoId,
      ESG_Campanha_Desconto__c = campanha
    );
  }

  private static OpportunityLineItem novaLinha(Id oppId, Decimal desconto) {
    return new OpportunityLineItem(OpportunityId = oppId, PricebookEntryId = pbe(), Quantity = 1, UnitPrice = PRECO_CURSO, Discount = desconto);
  }

  /** Opp ESG do dono, com a campanha (opcional) e a linha com o desconto (percentual, ex.: 15 = 15%). */
  private static Opportunity oppComLinha(String sufixo, User dono, Decimal desconto, Id campanha) {
    Opportunity o = novaOpp(sufixo, dono.Id, campanha);
    insert as system o;
    insert as system novaLinha(o.Id, desconto);
    return o;
  }

  private static Id linhaDe(Id oppId) {
    return [SELECT Id FROM OpportunityLineItem WHERE OpportunityId = :oppId WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static void mudarDesconto(Id oppId, Decimal desconto) {
    update as system new OpportunityLineItem(Id = linhaDe(oppId), Discount = desconto);
  }

  private static Database.SaveResult tentarDesconto(Id oppId, Decimal desconto) {
    return Database.update(new OpportunityLineItem(Id = linhaDe(oppId), Discount = desconto), false, AccessLevel.SYSTEM_MODE);
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        OwnerId,
        StageName,
        Amount,
        ESG_Desconto__c,
        ESG_Valor_Tabela__c,
        ESG_Campanha_Desconto__c,
        ESG_Teto_Campanha_Aplicado__c,
        ESG_Status_Aprovacao_Desconto__c,
        ESG_Desconto_Submetido__c,
        ESG_Desconto_Aprovado__c,
        ESG_Alcada_Desconto__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static String alcada(Id oppId) {
    return ler(oppId).ESG_Alcada_Desconto__c;
  }

  /** Envio para aprovação como o botão faz: sem fixar o processo, a plataforma escolhe pela entrada. */
  private static Approval.ProcessResult enviar(Id oppId, User quem) {
    Approval.ProcessSubmitRequest req = new Approval.ProcessSubmitRequest();
    req.setObjectId(oppId);
    req.setSubmitterId(quem.Id);
    req.setComments('Envio de teste T12733');
    Approval.ProcessResult r;
    System.runAs(quem) {
      r = Approval.process(req);
    }
    return r;
  }

  private static Id workitem(Id oppId) {
    List<ProcessInstanceWorkitem> ws = [
      SELECT Id
      FROM ProcessInstanceWorkitem
      WHERE ProcessInstance.TargetObjectId = :oppId AND ProcessInstance.Status = 'Pending'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    return ws.isEmpty() ? null : ws[0].Id;
  }

  private static Approval.ProcessResult decidir(Id oppId, User quem, String acao, String comentario) {
    Approval.ProcessWorkitemRequest req = new Approval.ProcessWorkitemRequest();
    req.setWorkitemId(workitem(oppId));
    req.setAction(acao);
    req.setComments(comentario);
    Approval.ProcessResult r;
    System.runAs(quem) {
      r = Approval.process(req);
    }
    return r;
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

  /** A alçada não bloqueia (outras VRs de etapa, de outras fatias, podem existir). */
  private static void assertSemBloqueioDeAlcada(Database.SaveResult sr, String cenario) {
    Assert.isFalse(erros(sr.getErrors()).contains(MSG_AVANCO), cenario + ': a alçada não pode bloquear: ' + erros(sr.getErrors()));
  }

  private static Database.SaveResult mudarEtapa(Id oppId, String etapa) {
    return Database.update(new Opportunity(Id = oppId, StageName = etapa), false, AccessLevel.SYSTEM_MODE);
  }

  // ============================================================ 1-2 alçada

  /** T01. Limiares sem campanha: vazio e 10% -> Vendedor; 10,01% e 15% -> Exige (CA01 US-24). */
  @IsTest
  static void t01AlcadaSemCampanha() {
    User vend = usuario('vend');
    Opportunity vazio = novaOpp('T01 vazio', vend.Id, null);
    insert as system vazio;

    Test.startTest();
    Opportunity dez = oppComLinha('T01 10', vend, 10, null);
    Opportunity dezUm = oppComLinha('T01 10,01', vend, 10.01, null);
    Opportunity quinze = oppComLinha('T01 15', vend, 15, null);
    Test.stopTest();

    Assert.areEqual(VENDEDOR, alcada(vazio.Id), 'T01: sem desconto -> Vendedor.');
    Assert.areEqual(VENDEDOR, alcada(dez.Id), 'T01: 10% -> Vendedor (limiar).');
    Assert.areEqual(EXIGE, alcada(dezUm.Id), 'T01: 10,01% sem campanha -> Exige.');
    Assert.areEqual(EXIGE, alcada(quinze.Id), 'T01: 15% sem campanha -> Exige.');
    Opportunity l = ler(quinze.Id);
    Assert.areEqual(15, l.ESG_Desconto__c, 'T01: o roll-up traz o desconto da linha.');
    Assert.areEqual(PRECO_CURSO, l.ESG_Valor_Tabela__c, 'T01: valor de tabela = preço x quantidade.');
    Assert.areEqual(PRECO_CURSO * 0.85, l.Amount, 'T01: valor após desconto.');
  }

  /** T02. Campanha vigente teto 20%: 20% -> Campanha; 20,01% -> Exige; teto 25% e 26% -> Exige (CA01/CA02 US-23). */
  @IsTest
  static void t02AlcadaComCampanha() {
    User vend = usuario('vend');

    Test.startTest();
    Opportunity vinte = oppComLinha('T02 20', vend, 20, campanhaId('vig20'));
    Opportunity vinteUm = oppComLinha('T02 20,01', vend, 20.01, campanhaId('vig20'));
    Opportunity vinteSeis = oppComLinha('T02 26', vend, 26, campanhaId('vig25'));
    Test.stopTest();

    Opportunity a = ler(vinte.Id);
    Assert.areEqual(20, a.ESG_Teto_Campanha_Aplicado__c, 'T02: teto da campanha aplicado na venda.');
    Assert.areEqual(CAMPANHA, a.ESG_Alcada_Desconto__c, 'T02: 20% com teto 20% -> Campanha.');
    Assert.areEqual(EXIGE, alcada(vinteUm.Id), 'T02: 20,01% com teto 20% -> Exige.');
    Assert.areEqual(EXIGE, alcada(vinteSeis.Id), 'T02: 26% com teto 25% -> Exige.');
  }

  // ============================================================ 3 campanha

  /** T03. VR da campanha: teto 10%, 25,01%, vazio, sem início ou sem fim recusados; teto 25% aceito; outro Type com teto recusado. */
  @IsTest
  static void t03CampanhaTetoValido() {
    Date ini = Date.today();
    Date fim = Date.today().addDays(10);
    List<Campaign> cs = new List<Campaign>{
      campanha('t03 10', 10, true, ini, fim),
      campanha('t03 25,01', 25.01, true, ini, fim),
      campanha('t03 vazio', null, true, ini, fim),
      campanha('t03 sem inicio', 20, true, null, fim),
      campanha('t03 sem fim', 20, true, ini, null),
      campanha('t03 25', 25, true, ini, fim),
      new Campaign(Name = 'T12733 Camp t03 evento', Type = 'Event', ESG_Teto_Desconto__c = 15, IsActive = true)
    };
    List<Database.SaveResult> rs;
    Test.startTest();
    System.runAs(usuario('dir')) {
      rs = Database.insert(cs, false, AccessLevel.SYSTEM_MODE);
    }
    Test.stopTest();

    assertRecusa(rs[0], MSG_TETO, 'T03 teto 10%');
    assertRecusa(rs[1], MSG_TETO, 'T03 teto 25,01%');
    assertRecusa(rs[2], MSG_TETO, 'T03 teto vazio');
    assertRecusa(rs[3], MSG_TETO, 'T03 sem início');
    assertRecusa(rs[4], MSG_TETO, 'T03 sem fim');
    Assert.isTrue(rs[5].isSuccess(), 'T03: teto 25% aceito: ' + erros(rs[5].getErrors()));
    assertRecusa(rs[6], MSG_TETO, 'T03 outro Type com teto');
  }

  // ============================================================ 4 retrato do teto

  /** T04. Retrato do teto: mudança pela linha mantém o teto; campanha vencida + desconto alterado limpa o teto; sem mudar o desconto, continua Campanha. */
  @IsTest
  static void t04RetratoDoTeto() {
    User vend = usuario('vend');
    Opportunity mudaLinha = oppComLinha('T04 muda', vend, 20, campanhaId('vig20'));
    Opportunity venceEMuda = oppComLinha('T04 vence muda', vend, 15, campanhaId('vig25'));
    Opportunity venceSemMudar = oppComLinha('T04 vence fica', vend, 15, campanhaId('vig25'));

    Test.startTest();
    // (a) com a campanha vigente, 20% -> 22% pela linha: o roll-up dispara e o teto continua aplicado.
    mudarDesconto(mudaLinha.Id, 22);
    // (b)/(c) a campanha de 25% vence (fim ontem).
    update as system new Campaign(Id = campanhaId('vig25'), StartDate = Date.today().addDays(-30), EndDate = Date.today().addDays(-1));
    mudarDesconto(venceEMuda.Id, 16);
    Test.stopTest();

    Opportunity a = ler(mudaLinha.Id);
    Assert.areEqual(22, a.ESG_Desconto__c, 'T04: o roll-up acompanha a linha.');
    Assert.areEqual(20, a.ESG_Teto_Campanha_Aplicado__c, 'T04: com a campanha vigente o teto continua preenchido após a mudança pela linha.');
    Assert.areEqual(EXIGE, a.ESG_Alcada_Desconto__c, 'T04: 22% com teto 20% -> Exige.');

    Opportunity b = ler(venceEMuda.Id);
    Assert.isNull(b.ESG_Teto_Campanha_Aplicado__c, 'T04: campanha vencida e desconto alterado -> teto vazio (o before-save enxerga a mudança do roll-up).');
    Assert.areEqual(EXIGE, b.ESG_Alcada_Desconto__c, 'T04: campanha vencida e desconto alterado -> Exige.');

    Opportunity c = ler(venceSemMudar.Id);
    Assert.areEqual(25, c.ESG_Teto_Campanha_Aplicado__c, 'T04: campanha vencida sem mudar o desconto mantém o teto.');
    Assert.areEqual(CAMPANHA, c.ESG_Alcada_Desconto__c, 'T04: campanha vencida sem mudar o desconto -> continua Campanha.');
  }

  // ============================================================ 5-6 escolha da campanha e linha

  /** T05. Campanha inativa, futura ou vencida recusada pela VR de vigência; campanha de outro Type recusada pelo lookup filter. */
  @IsTest
  static void t05EscolhaDaCampanha() {
    User vend = usuario('vend');
    Opportunity o = novaOpp('T05', vend.Id, null);
    insert as system o;

    Test.startTest();
    Database.SaveResult inativa = Database.update(new Opportunity(Id = o.Id, ESG_Campanha_Desconto__c = campanhaId('inativa')), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult futura = Database.update(new Opportunity(Id = o.Id, ESG_Campanha_Desconto__c = campanhaId('futura')), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult vencida = Database.update(new Opportunity(Id = o.Id, ESG_Campanha_Desconto__c = campanhaId('vencida')), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult evento = Database.update(new Opportunity(Id = o.Id, ESG_Campanha_Desconto__c = campanhaId('evento')), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult novaInativa = Database.insert(novaOpp('T05 nova', vend.Id, campanhaId('inativa')), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult vigente = Database.update(new Opportunity(Id = o.Id, ESG_Campanha_Desconto__c = campanhaId('vig20')), false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    assertRecusa(inativa, MSG_VIGENTE, 'T05 inativa');
    assertRecusa(futura, MSG_VIGENTE, 'T05 futura');
    assertRecusa(vencida, MSG_VIGENTE, 'T05 vencida');
    assertRecusa(novaInativa, MSG_VIGENTE, 'T05 criação com campanha inativa');
    Assert.isFalse(evento.isSuccess(), 'T05: campanha de outro Type é recusada pelo lookup filter.');
    Assert.isFalse(erros(evento.getErrors()).contains(MSG_VIGENTE), 'T05: a recusa do outro Type vem do lookup filter: ' + erros(evento.getErrors()));
    Assert.isTrue(vigente.isSuccess(), 'T05: campanha vigente é aceita: ' + erros(vigente.getErrors()));
    Assert.areEqual(20, ler(o.Id).ESG_Teto_Campanha_Aplicado__c, 'T05: escolher a campanha vigente aplica o teto.');
  }

  /** T06. Desconto -1% ou 101% na linha recusado; 0% e 100% passam. Outra BU não é afetada pela VR. */
  @IsTest
  static void t06DescontoDaLinha() {
    User vend = usuario('vend');
    Opportunity o = novaOpp('T06', vend.Id, null);
    insert as system o;

    Test.startTest();
    Database.SaveResult negativo = Database.insert(novaLinha(o.Id, -1), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult acima = Database.insert(novaLinha(o.Id, 101), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult zero = Database.insert(novaLinha(o.Id, 0), false, AccessLevel.SYSTEM_MODE);
    Database.SaveResult cem = tentarDesconto(o.Id, 100);
    Test.stopTest();

    Assert.isFalse(negativo.isSuccess(), 'T06: -1% é recusado.');
    Assert.isFalse(acima.isSuccess(), 'T06: 101% é recusado.');
    // A plataforma recusa fora de 0-100 antes da VR ESG_Linha_Desconto_Valido; a VR fica como defesa.
    Assert.isTrue(
      erros(negativo.getErrors()).contains(MSG_LINHA) || erros(negativo.getErrors()).contains('Discount'),
      'T06: a recusa de -1% vem da regra de desconto: ' + erros(negativo.getErrors())
    );
    Assert.isTrue(zero.isSuccess(), 'T06: 0% passa: ' + erros(zero.getErrors()));
    Assert.isTrue(cem.isSuccess(), 'T06: 100% passa (limite): ' + erros(cem.getErrors()));
  }

  // ============================================================ 7-8 envio

  /** T07. Envio de 15%: Pendente, submetido 15%, workitem da Diretora; segundo envio recusado; vendedora não edita a linha durante o pendente. */
  @IsTest
  static void t07EnvioPendenteETrava() {
    User vend = usuario('vend');
    Opportunity o = oppComLinha('T07', vend, 15, null);
    Id linhaId = linhaDe(o.Id);

    Test.startTest();
    Approval.ProcessResult r = enviar(o.Id, vend);
    Exception segundo;
    try {
      enviar(o.Id, vend);
    } catch (Exception e) {
      segundo = e;
    }
    Exception trava;
    System.runAs(vend) {
      try {
        update as user new OpportunityLineItem(Id = linhaId, Discount = 5);
      } catch (Exception e) {
        trava = e;
      }
    }
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T07: envio aceito.');
    Opportunity l = ler(o.Id);
    Assert.areEqual('Pendente', l.ESG_Status_Aprovacao_Desconto__c, 'T07: status Pendente.');
    Assert.areEqual(15, l.ESG_Desconto_Submetido__c, 'T07: desconto submetido gravado no envio.');
    List<ProcessInstanceWorkitem> ws = [
      SELECT ActorId, ProcessInstance.ProcessDefinition.DeveloperName
      FROM ProcessInstanceWorkitem
      WHERE ProcessInstance.TargetObjectId = :o.Id AND ProcessInstance.Status = 'Pending'
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(1, ws.size(), 'T07: um único pedido pendente.');
    Assert.areEqual(usuario('dir').Id, ws[0].ActorId, 'T07: aprovadora = gestora da dona (Diretora).');
    Assert.areEqual('ESG_Aprovacao_Desconto', ws[0].ProcessInstance.ProcessDefinition.DeveloperName, 'T07: processo ESG.');
    Assert.isNotNull(segundo, 'T07: o segundo envio com um pendente é recusado pela plataforma.');
    Assert.isNotNull(trava, 'T07: a vendedora não edita o desconto da linha durante a aprovação.');
    Assert.areEqual(15, ler(o.Id).ESG_Desconto__c, 'T07: o desconto não mudou durante o pendente.');
  }

  /** T08. Envio com 10% (alçada Vendedor) é recusado: nenhum processo se aplica (CA02 US-24). */
  @IsTest
  static void t08EnvioDentroDaAlcada() {
    User vend = usuario('vend');
    Opportunity o = oppComLinha('T08', vend, 10, null);

    Test.startTest();
    Exception erro;
    try {
      enviar(o.Id, vend);
    } catch (Exception e) {
      erro = e;
    }
    Test.stopTest();

    Assert.isNotNull(erro, 'T08: envio com 10% é recusado (entrada do processo não atendida).');
    Assert.areEqual(0, [SELECT COUNT() FROM ProcessInstance WHERE TargetObjectId = :o.Id WITH SYSTEM_MODE], 'T08: nenhum processo aberto.');
    Assert.areEqual('Não solicitada', ler(o.Id).ESG_Status_Aprovacao_Desconto__c, 'T08: status continua Não solicitada.');
  }

  // ============================================================ 9-10 decisão

  /** T09. Diretora aprova com comentário: Aprovado, aprovado 15%, alçada Aprovado pela Diretoria; 18% -> Exige; 12% -> Aprovado pela Diretoria. */
  @IsTest
  static void t09Aprovacao() {
    User vend = usuario('vend');
    Opportunity o = oppComLinha('T09', vend, 15, null);
    enviar(o.Id, vend);

    Test.startTest();
    Approval.ProcessResult r = decidir(o.Id, usuario('dir'), 'Approve', 'Aprovado para fechar este mês.');
    Opportunity aprovada = ler(o.Id);
    mudarDesconto(o.Id, 18);
    String alcada18 = alcada(o.Id);
    mudarDesconto(o.Id, 12);
    String alcada12 = alcada(o.Id);
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), 'T09: aprovação aceita.');
    Assert.areEqual('Aprovado', aprovada.ESG_Status_Aprovacao_Desconto__c, 'T09: status Aprovado.');
    Assert.areEqual(15, aprovada.ESG_Desconto_Aprovado__c, 'T09: desconto aprovado gravado.');
    Assert.areEqual(APROVADO_DIRETORIA, aprovada.ESG_Alcada_Desconto__c, 'T09: alçada Aprovado pela Diretoria.');
    Assert.areEqual(EXIGE, alcada18, 'T09: 18% acima do aprovado -> Exige.');
    Assert.areEqual(APROVADO_DIRETORIA, alcada12, 'T09: 12% abaixo do aprovado -> Aprovado pela Diretoria.');
    ProcessInstanceStep passo = [
      SELECT Comments, StepStatus
      FROM ProcessInstanceStep
      WHERE ProcessInstance.TargetObjectId = :o.Id AND StepStatus = 'Approved'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    Assert.areEqual('Aprovado para fechar este mês.', passo.Comments, 'T09: o comentário da Diretora fica no histórico.');
  }

  /** T10. Diretora rejeita: Rejeitado e Exige. Recall pela dona: Não solicitada. */
  @IsTest
  static void t10RejeicaoERecall() {
    User vend = usuario('vend');
    Opportunity rejeitada = oppComLinha('T10 rej', vend, 30, null);
    Opportunity recolhida = oppComLinha('T10 recall', vend, 30, null);
    enviar(rejeitada.Id, vend);
    enviar(recolhida.Id, vend);

    Test.startTest();
    decidir(rejeitada.Id, usuario('dir'), 'Reject', 'Desconto acima da política.');
    decidir(recolhida.Id, vend, 'Removed', 'Vou ajustar o desconto.');
    Test.stopTest();

    Opportunity a = ler(rejeitada.Id);
    Assert.areEqual('Rejeitado', a.ESG_Status_Aprovacao_Desconto__c, 'T10: status Rejeitado.');
    Assert.areEqual(EXIGE, a.ESG_Alcada_Desconto__c, 'T10: rejeitado -> Exige.');
    Assert.isNull(a.ESG_Desconto_Aprovado__c, 'T10: rejeição não grava desconto aprovado.');
    Assert.areEqual(30, a.ESG_Desconto_Submetido__c, 'T10: desconto submetido preservado.');
    Assert.areEqual('Não solicitada', ler(recolhida.Id).ESG_Status_Aprovacao_Desconto__c, 'T10: recall volta para Não solicitada.');
  }

  /** T10b. Envio seguido de recall pela dona: Não solicitada, sem decisão da Diretora e sem sino (o flow do resultado não inicia). */
  @IsTest
  static void t10bRecallSemSino() {
    User vend = usuario('vend');
    Opportunity o = oppComLinha('T10b', vend, 20, null);
    enviar(o.Id, vend);

    Test.startTest();
    decidir(o.Id, vend, 'Removed', 'Recolhido pela dona.');
    Test.stopTest();

    Assert.areEqual('Não solicitada', ler(o.Id).ESG_Status_Aprovacao_Desconto__c, 'T10b: recall volta para Não solicitada.');
    Assert.areEqual(
      0,
      [SELECT COUNT() FROM ProcessInstanceStep WHERE ProcessInstance.TargetObjectId = :o.Id AND StepStatus IN ('Approved', 'Rejected') WITH SYSTEM_MODE],
      'T10b: nenhuma decisão da Diretora no histórico.'
    );
    Assert.isNull(ler(o.Id).ESG_Desconto_Aprovado__c, 'T10b: recall não grava desconto aprovado.');
  }

  // ============================================================ 11 delegada e exceções

  /** T11. Substituta aprova como delegada; outra vendedora não aprova; vendedora sem gestor não consegue enviar. */
  @IsTest
  static void t11DelegadaEExcecoes() {
    User vend = usuario('vend');
    Opportunity delegada = oppComLinha('T11 delegada', vend, 15, null);
    Opportunity semGestor = oppComLinha('T11 sem gestor', usuario('semgestor'), 15, null);
    enviar(delegada.Id, vend);

    Test.startTest();
    Exception intrusa;
    try {
      decidir(delegada.Id, usuario('vend2'), 'Approve', 'Tentativa indevida.');
    } catch (Exception e) {
      intrusa = e;
    }
    Approval.ProcessResult r = decidir(delegada.Id, usuario('subst'), 'Approve', 'Aprovado pela substituta.');
    Exception erroSemGestor;
    try {
      enviar(semGestor.Id, usuario('semgestor'));
    } catch (Exception e) {
      erroSemGestor = e;
    }
    Test.stopTest();

    Assert.isNotNull(intrusa, 'T11: outra vendedora não aprova o pedido.');
    Assert.isTrue(r.isSuccess(), 'T11: a substituta aprova como delegada.');
    Assert.areEqual('Aprovado', ler(delegada.Id).ESG_Status_Aprovacao_Desconto__c, 'T11: aprovado pela delegada.');
    Assert.isNotNull(erroSemGestor, 'T11: sem gestor, o envio falha com a mensagem da plataforma.');
    Assert.areEqual('Não solicitada', ler(semGestor.Id).ESG_Status_Aprovacao_Desconto__c, 'T11: sem gestor, nada muda.');
  }

  // ============================================================ 12 troca de dono

  /** T12. Troca de dono durante o pendente (admin): a decisão chega ao dono atual. */
  @IsTest
  static void t12TrocaDeDono() {
    User vend = usuario('vend');
    User vend2 = usuario('vend2');
    Opportunity o = oppComLinha('T12', vend, 15, null);
    enviar(o.Id, vend);

    Test.startTest();
    // Admin (executor) troca o dono com o registro travado.
    update as system new Opportunity(Id = o.Id, OwnerId = vend2.Id);
    decidir(o.Id, usuario('dir'), 'Approve', 'Ok.');
    Test.stopTest();

    Opportunity l = ler(o.Id);
    Assert.areEqual('Aprovado', l.ESG_Status_Aprovacao_Desconto__c, 'T12: aprovado.');
    // O after-save (flow do sino) e o alerta (destinatário owner) rodam nesta transação de decisão,
    // em que o dono já é a nova vendedora; nenhuma outra alteração de dono acontece depois.
    Assert.areEqual(vend2.Id, l.OwnerId, 'T12: o dono no momento da decisão é a nova vendedora.');
  }

  // ============================================================ 13 US-25

  /** T13a. Alçada Exige (pendente, rejeitado, aumentado após aprovado): entrar em Paga, Matrícula ou Ganho é recusado (CA02 US-25). */
  @IsTest
  static void t13aAvancoBloqueado() {
    User vend = usuario('vend');
    Opportunity pendente = oppComLinha('T13a pendente', vend, 15, null);
    Opportunity rejeitada = oppComLinha('T13a rejeitada', vend, 15, null);
    Opportunity aumentada = oppComLinha('T13a aumentada', vend, 15, null);
    enviar(pendente.Id, vend);
    enviar(rejeitada.Id, vend);
    enviar(aumentada.Id, vend);
    decidir(rejeitada.Id, usuario('dir'), 'Reject', 'Não.');
    decidir(aumentada.Id, usuario('dir'), 'Approve', 'Sim.');
    mudarDesconto(aumentada.Id, 20);

    Test.startTest();
    // O pendente está travado: o admin (executor) edita, e a VR da alçada responde.
    Database.SaveResult pPaga = mudarEtapa(pendente.Id, PAGA);
    Database.SaveResult rMatricula = mudarEtapa(rejeitada.Id, MATRICULA);
    Database.SaveResult rGanho = mudarEtapa(rejeitada.Id, GANHO);
    Database.SaveResult aGanho = mudarEtapa(aumentada.Id, GANHO);
    Database.SaveResult aPaga = mudarEtapa(aumentada.Id, PAGA);
    Test.stopTest();

    assertRecusa(pPaga, MSG_AVANCO, 'T13a pendente -> Paga');
    assertRecusa(rMatricula, MSG_AVANCO, 'T13a rejeitado -> Matrícula');
    assertRecusa(rGanho, MSG_AVANCO, 'T13a rejeitado -> Ganho');
    assertRecusa(aGanho, MSG_AVANCO, 'T13a aumentado após aprovado -> Ganho');
    assertRecusa(aPaga, MSG_AVANCO, 'T13a aumentado após aprovado -> Paga');
    Assert.areEqual('Negociação', ler(pendente.Id).StageName, 'T13a: a Opp pendente continua em Negociação.');
  }

  /** T13b. Aprovado vigente, Vendedor ou Campanha: a alçada não bloqueia o avanço (CA01 US-25). */
  @IsTest
  static void t13bAvancoLiberado() {
    User vend = usuario('vend');
    Opportunity aprovada = oppComLinha('T13b aprovada', vend, 15, null);
    Opportunity vendedor = oppComLinha('T13b vendedor', vend, 5, null);
    Opportunity campanha = oppComLinha('T13b campanha', vend, 18, campanhaId('vig20'));
    enviar(aprovada.Id, vend);
    decidir(aprovada.Id, usuario('dir'), 'Approve', 'Sim.');

    Test.startTest();
    Database.SaveResult aGanho = mudarEtapa(aprovada.Id, GANHO);
    Database.SaveResult vPaga = mudarEtapa(vendedor.Id, PAGA);
    Database.SaveResult vGanho = mudarEtapa(vendedor.Id, GANHO);
    Database.SaveResult cMatricula = mudarEtapa(campanha.Id, MATRICULA);
    Database.SaveResult cGanho = mudarEtapa(campanha.Id, GANHO);
    Test.stopTest();

    // O Ganho tem VRs próprias da T3 (turma confirmada, matrícula, pagamento/formalização): aqui só a alçada importa.
    assertSemBloqueioDeAlcada(aGanho, 'T13b aprovado vigente -> Ganho');
    assertSemBloqueioDeAlcada(vPaga, 'T13b Vendedor -> Paga');
    assertSemBloqueioDeAlcada(vGanho, 'T13b Vendedor -> Ganho');
    assertSemBloqueioDeAlcada(cMatricula, 'T13b Campanha -> Matrícula');
    assertSemBloqueioDeAlcada(cGanho, 'T13b Campanha -> Ganho');
  }

  /** T13c. Já em Ganho com aprovado 30%: subir a linha para 35% é recusado; descer para 25% passa. */
  @IsTest
  static void t13cAumentoNaEtapaFinal() {
    // Pré-condição de Ganho real (T3): turma Confirmada do curso, venda PF paga com participante, em Paga.
    // A massa nasce com o desconto de 30% aprovado pela Diretoria (status Aprovado, desconto aprovado 30).
    User vend = usuario('vend');
    Id cursoId = [SELECT Id FROM Product2 WHERE ProductCode = 'ESGA-T12733A' WITH SYSTEM_MODE LIMIT 1].Id;
    Id turma = ESGTurmaTesteDados.turmaConfirmada(usuario('dir'), cursoId);
    Id participante = ESGTurmaTesteDados.participante(contaId(), 'T12733 Participante');
    Opportunity o = ESGTurmaTesteDados.oppsPfPagas(1, contaId(), participante, turma, vend.Id, 'T12733 Opp T13c', 30)[0];
    Assert.areEqual(APROVADO_DIRETORIA, alcada(o.Id), 'T13c: pré-condição, desconto de 30% aprovado.');
    Database.SaveResult ganho = mudarEtapa(o.Id, GANHO);
    Assert.isTrue(ganho.isSuccess(), 'T13c: pré-condição, Ganho com aprovado 30%: ' + erros(ganho.getErrors()));

    Test.startTest();
    Database.SaveResult sobe = tentarDesconto(o.Id, 35);
    Database.SaveResult desce = tentarDesconto(o.Id, 25);
    Test.stopTest();

    assertRecusa(sobe, MSG_AVANCO, 'T13c 30% -> 35% em Ganho');
    Assert.isTrue(desce.isSuccess(), 'T13c: 30% -> 25% em Ganho passa: ' + erros(desce.getErrors()));
    Assert.areEqual(25, ler(o.Id).ESG_Desconto__c, 'T13c: desconto 25%.');
  }

  // ============================================================ 14 templates

  /** T14. Os 3 templates renderizam com a Opp: nome da Opp, nome do curso e nenhum merge de Opportunity sem resolver. */
  @IsTest
  static void t14Templates() {
    User vend = usuario('vend');
    Opportunity o = oppComLinha('T14', vend, 15, null);
    Map<String, Id> templates = new Map<String, Id>();
    for (EmailTemplate t : [
      SELECT Id, DeveloperName
      FROM EmailTemplate
      WHERE DeveloperName IN ('ESG_Solicitacao_Aprovacao_Desconto', 'ESG_Desconto_Aprovado', 'ESG_Desconto_Rejeitado')
      WITH SYSTEM_MODE
    ]) {
      templates.put(t.DeveloperName, t.Id);
    }
    Assert.areEqual(3, templates.size(), 'T14: os 3 templates existem.');

    Test.startTest();
    Map<String, Messaging.SingleEmailMessage> render = new Map<String, Messaging.SingleEmailMessage>();
    for (String nome : templates.keySet()) {
      render.put(nome, Messaging.renderStoredEmailTemplate(templates.get(nome), null, o.Id));
    }
    Test.stopTest();

    for (String nome : render.keySet()) {
      Messaging.SingleEmailMessage m = render.get(nome);
      String corpo = m.getPlainTextBody();
      Assert.isTrue(m.getSubject().contains('T12733 Opp T14'), 'T14 ' + nome + ': assunto com o nome da Opp: ' + m.getSubject());
      Assert.isTrue(corpo.contains('T12733 Opp T14'), 'T14 ' + nome + ': corpo com o nome da Opp.');
      Assert.isTrue(corpo.contains('T12733 Curso A'), 'T14 ' + nome + ': corpo com o nome do curso (não o Id): ' + corpo);
      Assert.isFalse(corpo.contains('{!Opportunity.'), 'T14 ' + nome + ': nenhum merge de Opportunity sem resolver.');
    }
    Assert.isTrue(render.get('ESG_Solicitacao_Aprovacao_Desconto').getPlainTextBody().contains('T12733 Conta'), 'T14: cliente no e-mail de solicitação.');
  }

  // ============================================================ 18 volume

  /** T18. 200 Opps ESG (100 com campanha 20% a 20% e 100 a 5%) com as linhas num único insert. */
  @IsTest
  static void t18Volume() {
    User vend = usuario('vend');
    List<Opportunity> comCampanha = new List<Opportunity>();
    List<Opportunity> semCampanha = new List<Opportunity>();
    for (Integer i = 0; i < 100; i++) {
      comCampanha.add(novaOpp('Vol C ' + i, vend.Id, campanhaId('vig20')));
      semCampanha.add(novaOpp('Vol S ' + i, vend.Id, null));
    }
    List<Opportunity> todas = new List<Opportunity>();
    todas.addAll(comCampanha);
    todas.addAll(semCampanha);
    insert as system todas;
    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>();
    for (Opportunity o : comCampanha) {
      linhas.add(novaLinha(o.Id, 20));
    }
    for (Opportunity o : semCampanha) {
      linhas.add(novaLinha(o.Id, 5));
    }

    Test.startTest();
    insert as system linhas;
    Integer consultas = Limits.getQueries();
    Integer dmls = Limits.getDmlStatements();
    Integer cpu = Limits.getCpuTime();
    Test.stopTest();

    Assert.areEqual(
      100,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :comCampanha AND ESG_Alcada_Desconto__c = :CAMPANHA AND ESG_Teto_Campanha_Aplicado__c = 20 WITH SYSTEM_MODE],
      'T18: as 100 com campanha ficam em Campanha com teto 20%.'
    );
    Assert.areEqual(
      100,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :semCampanha AND ESG_Alcada_Desconto__c = :VENDEDOR AND ESG_Teto_Campanha_Aplicado__c = NULL WITH SYSTEM_MODE],
      'T18: as 100 a 5% ficam em Vendedor sem teto.'
    );
    Assert.isTrue(consultas < Limits.getLimitQueries(), 'T18: consultas = ' + consultas);
    Assert.isTrue(dmls < Limits.getLimitDmlStatements(), 'T18: DML = ' + dmls);
    Assert.isTrue(cpu < Limits.getLimitCpuTime(), 'T18: CPU = ' + cpu + ' ms');
  }

  // ============================================================ 19 personas

  /** T19a. Vendedora ESG: edita a campanha da Opp e o desconto da linha, não edita o status, não edita Campaign, só vê as próprias Opps. */
  @IsTest
  static void t19aPersonaVendedora() {
    User vend = usuario('vend');
    Opportunity alheia = oppComLinha('T19a alheia', usuario('vend2'), 5, null);
    Opportunity propria = oppComLinha('T19a própria', vend, 5, null);
    Id linhaId = linhaDe(propria.Id);

    Exception erroStatus;
    Exception erroCampanha;
    Boolean statusEditavel;
    Boolean alcadaVisivel;
    Integer vistas;
    Test.startTest();
    System.runAs(vend) {
      update as user new Opportunity(Id = propria.Id, ESG_Campanha_Desconto__c = campanhaId('vig20'));
      update as user new OpportunityLineItem(Id = linhaId, Discount = 18);
      try {
        update as user new Opportunity(Id = propria.Id, ESG_Status_Aprovacao_Desconto__c = 'Aprovado');
      } catch (Exception e) {
        erroStatus = e;
      }
      try {
        update as user new Campaign(Id = campanhaId('vig20'), Description = 'Tentativa da vendedora');
      } catch (Exception e) {
        erroCampanha = e;
      }
      statusEditavel = Schema.SObjectType.Opportunity.fields.ESG_Status_Aprovacao_Desconto__c.isUpdateable();
      alcadaVisivel = Schema.SObjectType.Opportunity.fields.ESG_Alcada_Desconto__c.isAccessible();
      vistas = [SELECT COUNT() FROM Opportunity WHERE Id = :alheia.Id WITH USER_MODE];
    }
    Test.stopTest();

    Opportunity l = ler(propria.Id);
    Assert.areEqual(18, l.ESG_Desconto__c, 'T19a: a vendedora edita o desconto da linha.');
    Assert.areEqual(CAMPANHA, l.ESG_Alcada_Desconto__c, 'T19a: 18% com a campanha de 20% -> Campanha.');
    Assert.isNotNull(erroStatus, 'T19a: update as user do status falha.');
    Assert.isFalse(statusEditavel, 'T19a: status não é editável para a vendedora.');
    Assert.areEqual('Não solicitada', l.ESG_Status_Aprovacao_Desconto__c, 'T19a: status inalterado.');
    Assert.isNotNull(erroCampanha, 'T19a: a vendedora (sem Marketing User) não edita Campaign.');
    Assert.isTrue(alcadaVisivel, 'T19a: a vendedora vê a alçada.');
    Assert.areEqual(0, vistas, 'T19a: a vendedora não vê a Opp de outra vendedora.');
  }

  /** T19b. Diretora cria a campanha de desconto (Marketing User + PS_ESG_Comercial). */
  @IsTest
  static void t19bPersonaDiretoraCriaCampanha() {
    Campaign c = campanha('T19b', 18, true, Date.today(), Date.today().addDays(15));
    Test.startTest();
    System.runAs(usuario('dir')) {
      insert as user c;
    }
    Test.stopTest();

    Assert.areEqual(
      18,
      [SELECT ESG_Teto_Desconto__c FROM Campaign WHERE Id = :c.Id WITH SYSTEM_MODE]
      .ESG_Teto_Desconto__c,
      'T19b: a Diretora cria a campanha com teto.'
    );
  }

  /** T19c. Vendedora SOL não vê a Opp ESG nem a alçada (CA03). */
  @IsTest
  static void t19cPersonaOutraBu() {
    Opportunity o = oppComLinha('T19c', usuario('vend'), 15, null);
    Integer vistas;
    Boolean alcadaVisivel;
    Test.startTest();
    System.runAs(usuario('sol')) {
      vistas = [SELECT COUNT() FROM Opportunity WHERE Id = :o.Id WITH USER_MODE];
      alcadaVisivel = Schema.SObjectType.Opportunity.fields.ESG_Alcada_Desconto__c.isAccessible();
    }
    Test.stopTest();

    Assert.areEqual(0, vistas, 'T19c: a vendedora SOL não vê a Opp ESG.');
    Assert.isFalse(alcadaVisivel, 'T19c: ESG_Alcada_Desconto__c não é acessível à vendedora SOL.');
  }
}
