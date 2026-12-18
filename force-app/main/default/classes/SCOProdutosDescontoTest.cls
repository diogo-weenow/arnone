/**
 * CLICKUP-12156 (US-10) — Produtos, preço, desconto e despesa da Oportunidade S Company.
 *
 * Cobre os flows SCO_Linha_Produto_Regras (before-save da linha), SCO_Oportunidade_Lista_Preco_Padrao
 * (before-save da Oportunidade) e SCO_Oportunidade_Aprovacao_Desconto (after-save da Oportunidade,
 * disparado pelo roll-up SCO_Maior_Desconto_ECOA__c), as VRs da linha e da Oportunidade, o processo
 * de aprovação SCO_Aprovacao_Desconto_ECOA (submissão, bloqueio, aprovação, rejeição com alerta), o
 * isolamento das outras BUs, o volume e a FLS do PS_SCO_Comercial.
 *
 * API 67: o teste roda no contexto do usuário; o admin não tem FLS nos campos de BU. A massa usa
 * "as system" e toda conferência usa WITH SYSTEM_MODE; o acesso por persona é provado com
 * System.runAs + AccessLevel.USER_MODE. Os produtos e o "Catálogo S.Company" são criados no teste,
 * com os mesmos ProductCode da org.
 */
@IsTest
private class SCOProdutosDescontoTest {
  private static final String MSG_QTD = 'Informe a quantidade (mínimo 1).';
  private static final String MSG_PRECO = 'Informe o preço de venda negociado.';
  private static final String MSG_COLAB = 'Informe o número real de colaboradores do ECOA.';
  private static final String MSG_DURACAO = 'Informe a duração do contrato e o valor mensal recorrente do ECOA.';
  private static final String MSG_EMISSAO = 'O maior desconto do ECOA (50% ou mais) precisa estar aprovado antes de emitir a proposta ou marcar como Ganho. Volte para "Proposta em Emissão" e ajuste o desconto da linha para reenviar à aprovação.';
  private static final String MSG_DESPESA = 'Informe o valor da despesa.';
  private static final String CATALOGO = 'Catálogo S.Company';
  private static final String CONTA = 'Conta SCO12156';
  private static final String CONSULTORIA = 'SCO-CONSULTORIA';
  private static final String PROJETOS = 'SCO-PROJETOS';
  private static final String ECOA = 'SCO-ECOA';
  private static final String NAO_NECESSARIA = 'Não necessária';
  private static final String PENDENTE = 'Pendente';
  private static final String APROVADO = 'Aprovado';
  private static final String REJEITADO = 'Rejeitado';

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA, GroupMember) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      User exec = novaPersona('Executivo', 'sco12156e', 'Comercial_SCO');
      User dir = novaPersona('Diretora', 'sco12156d', 'Diretoria_SCO');
      insert as system new List<User>{ exec, dir };

      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor', 'PS_Cargo_Gestor')
      ]) {
        ps.put(p.Name, p.Id);
      }
      System.assertEquals(3, ps.size(), 'PS_SCO_Comercial, PS_Cargo_Vendedor e PS_Cargo_Gestor precisam existir.');
      insert as system new List<PermissionSetAssignment>{
        new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = ps.get('PS_SCO_Comercial')),
        new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = ps.get('PS_Cargo_Vendedor')),
        new PermissionSetAssignment(AssigneeId = dir.Id, PermissionSetId = ps.get('PS_SCO_Comercial')),
        new PermissionSetAssignment(AssigneeId = dir.Id, PermissionSetId = ps.get('PS_Cargo_Gestor'))
      };

      Group fila = [
        SELECT Id
        FROM Group
        WHERE DeveloperName = 'SCO_Aprovacao_Desconto' AND Type = 'Queue'
        LIMIT 1
      ];
      insert as system new GroupMember(GroupId = fila.Id, UserOrGroupId = dir.Id);
    }

    insert as system new Account(Name = CONTA);

    List<Product2> produtos = new List<Product2>{
      new Product2(Name = 'Consultoria', ProductCode = CONSULTORIA, Family = 'Consultoria', IsActive = true),
      new Product2(Name = 'Projetos', ProductCode = PROJETOS, Family = 'Projetos', IsActive = true),
      new Product2(Name = 'ECOA', ProductCode = ECOA, Family = 'ECOA', IsActive = true)
    };
    insert as system produtos;

    Pricebook2 listaSco = new Pricebook2(Name = CATALOGO, IsActive = true);
    insert as system listaSco;

    List<PricebookEntry> padrao = new List<PricebookEntry>();
    List<PricebookEntry> sco = new List<PricebookEntry>();
    for (Product2 p : produtos) {
      padrao.add(
        new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = 0, IsActive = true)
      );
      sco.add(new PricebookEntry(Pricebook2Id = listaSco.Id, Product2Id = p.Id, UnitPrice = 0, IsActive = true));
    }
    insert as system padrao;
    insert as system sco;
  }

  // ============================================================ helpers

  private static User novaPersona(String sobrenome, String alias, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'SCO12156',
      LastName = sobrenome,
      CommunityNickname = (alias + unico).left(40),
      Alias = alias.left(8),
      Email = alias + '@arnone.invalid',
      Username = alias + unico + '@arnone.produtos.test.invalid',
      ProfileId = padrao.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User persona(String sobrenome) {
    return [
      SELECT Id
      FROM User
      WHERE FirstName = 'SCO12156' AND LastName = :sobrenome
      WITH SYSTEM_MODE
      LIMIT 1
    ];
  }

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id contaCache;

  private static Id contaId() {
    if (contaCache == null) {
      contaCache = [SELECT Id FROM Account WHERE Name = :CONTA WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return contaCache;
  }

  private static Id catalogoId() {
    return [SELECT Id FROM Pricebook2 WHERE Name = :CATALOGO WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Id entrada(String codigo) {
    return [
      SELECT Id
      FROM PricebookEntry
      WHERE Pricebook2.Name = :CATALOGO AND Product2.ProductCode = :codigo
      WITH SYSTEM_MODE
      LIMIT 1
    ].Id;
  }

  private static Opportunity novaOppSco(String etapa, Id dono) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'Opp SCO12156 ' + Math.abs(Crypto.getRandomInteger()),
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = etapa,
      OwnerId = dono
    );
  }

  /** Oportunidade SCO em "Oportunidade", do Executivo; a lista de preço vem do flow. */
  private static Opportunity oppSco() {
    Opportunity o = novaOppSco('Oportunidade', persona('Executivo').Id);
    insert as system o;
    return o;
  }

  private static OpportunityLineItem linha(Id oppId, String codigo, Decimal qtd, Decimal preco) {
    return new OpportunityLineItem(
      OpportunityId = oppId,
      PricebookEntryId = entrada(codigo),
      Quantity = qtd,
      UnitPrice = preco
    );
  }

  /** Linha ECOA completa: colaboradores, duração 12 meses e mensal 1.000. */
  private static OpportunityLineItem linhaEcoa(Id oppId, Decimal colaboradores, Decimal desconto) {
    OpportunityLineItem l = linha(oppId, ECOA, 1, 100);
    l.SCO_Colaboradores_Reais__c = colaboradores;
    l.SCO_Duracao_Contrato_Meses__c = 12;
    l.SCO_Valor_Mensal_Recorrente__c = 1000;
    l.Discount = desconto;
    return l;
  }

  private static Opportunity recarregar(Id oppId) {
    return [
      SELECT
        Id,
        Amount,
        Pricebook2Id,
        StageName,
        SCO_Maior_Desconto_ECOA__c,
        SCO_Status_Aprovacao_Desconto__c,
        SCO_Desconto_Aprovado__c,
        SCO_Valor_Despesa__c,
        SCO_Valor_Base_Comissao__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static OpportunityLineItem recarregarLinha(Id linhaId) {
    return [
      SELECT Id, Quantity, UnitPrice, Discount, TotalPrice, SCO_E_ECOA__c
      FROM OpportunityLineItem
      WHERE Id = :linhaId
      WITH SYSTEM_MODE
    ];
  }

  private static Integer instancias(Id oppId) {
    return [SELECT COUNT() FROM ProcessInstance WHERE TargetObjectId = :oppId WITH SYSTEM_MODE];
  }

  private static Integer pendentes(Id oppId) {
    return [
      SELECT COUNT()
      FROM ProcessInstance
      WHERE TargetObjectId = :oppId AND Status = 'Pending'
      WITH SYSTEM_MODE
    ];
  }

  private static String erroAoInserir(SObject registro) {
    try {
      insert as system registro;
    } catch (DmlException e) {
      return e.getMessage();
    }
    return null;
  }

  private static String erroAoAtualizar(SObject registro) {
    try {
      update as system registro;
    } catch (DmlException e) {
      return e.getMessage();
    }
    return null;
  }

  private static void assertErro(String erro, String esperado) {
    Assert.isNotNull(erro, 'Esperava o erro: ' + esperado);
    // A plataforma devolve a mensagem da VR com entidades HTML (&quot;): compara o texto decodificado.
    Assert.isTrue(erro.unescapeHtml4().contains(esperado), 'Mensagem esperada "' + esperado + '", veio: ' + erro);
  }

  /** O Executivo (dono) salva a linha; o flow submete em nome dele. */
  private static void inserirComoExecutivo(OpportunityLineItem l) {
    System.runAs(persona('Executivo')) {
      try {
        insert l;
      } catch (DmlException e) {
        throw new IllegalArgumentException('Campos: ' + e.getDmlFieldNames(0) + ' | ' + e.getMessage());
      }
    }
  }

  private static void atualizarComoExecutivo(OpportunityLineItem l) {
    System.runAs(persona('Executivo')) {
      try {
        update l;
      } catch (DmlException e) {
        throw new IllegalArgumentException('Campos: ' + e.getDmlFieldNames(0) + ' | ' + e.getMessage());
      }
    }
  }

  /** O Executivo (dono) consegue editar a Oportunidade em USER_MODE? (registro desbloqueado) */
  private static Boolean executivoEdita(Id oppId) {
    Database.SaveResult sr;
    System.runAs(persona('Executivo')) {
      sr = Database.update(new Opportunity(Id = oppId, Description = 'edição após decisão'), false, AccessLevel.USER_MODE);
    }
    return sr.isSuccess();
  }

  /** A Diretora, membro da fila, decide o item pendente. Devolve as invocações de e-mail no ato. */
  private static Integer decidirComoDiretora(Id oppId, String acao) {
    Id item = [
      SELECT Id
      FROM ProcessInstanceWorkitem
      WHERE ProcessInstance.TargetObjectId = :oppId
      WITH SYSTEM_MODE
      LIMIT 1
    ].Id;
    Integer emails;
    System.runAs(persona('Diretora')) {
      Approval.ProcessWorkitemRequest req = new Approval.ProcessWorkitemRequest();
      req.setWorkitemId(item);
      req.setAction(acao);
      req.setComments('CLICKUP-12156 teste');
      Integer antes = Limits.getEmailInvocations();
      Approval.ProcessResult res = Approval.process(req);
      emails = Limits.getEmailInvocations() - antes;
      Assert.isTrue(res.isSuccess(), 'A Diretora deve conseguir decidir: ' + res.getErrors());
    }
    return emails;
  }

  // ============================================================ T1–T4 linha

  /** T1. Consultoria 10 x 1.000 -> total 10.000 e Amount 10.000. */
  @IsTest
  static void t1ConsultoriaTotalEValor() {
    Opportunity o = oppSco();
    OpportunityLineItem l = linha(o.Id, CONSULTORIA, 10, 1000);

    Test.startTest();
    inserirComoExecutivo(l);
    Test.stopTest();

    OpportunityLineItem salvo = recarregarLinha(l.Id);
    Assert.areEqual(10000, salvo.TotalPrice, 'Total = quantidade x preço.');
    Assert.isFalse(salvo.SCO_E_ECOA__c, 'Consultoria não é ECOA.');
    Assert.areEqual(10000, recarregar(o.Id).Amount, 'Amount = soma das linhas.');
  }

  /** T2. Preço zero ou quantidade zero são barrados. */
  @IsTest
  static void t2PrecoEQuantidadeObrigatorios() {
    Opportunity o = oppSco();

    Test.startTest();
    String semPreco = erroAoInserir(linha(o.Id, CONSULTORIA, 1, 0));
    String semQtd = erroAoInserir(linha(o.Id, PROJETOS, 0.5, 100));
    Test.stopTest();

    assertErro(semPreco, MSG_PRECO);
    assertErro(semQtd, MSG_QTD);
  }

  /** T3. ECOA: 80 -> 100; 250 -> 250; 40 -> 100. O valor digitado em Quantidade é sobrescrito. */
  @IsTest
  static void t3QuantidadeFaturadaEcoa() {
    Opportunity o = oppSco();
    OpportunityLineItem l80 = linhaEcoa(o.Id, 80, null);
    OpportunityLineItem l250 = linhaEcoa(o.Id, 250, null);
    OpportunityLineItem l40 = linhaEcoa(o.Id, 40, null);
    l40.Quantity = 7;

    Test.startTest();
    insert as system new List<OpportunityLineItem>{ l80, l250, l40 };
    Test.stopTest();

    OpportunityLineItem r80 = recarregarLinha(l80.Id);
    Assert.areEqual(100, r80.Quantity, '80 colaboradores -> 100.');
    Assert.isTrue(r80.SCO_E_ECOA__c, 'Linha ECOA marcada pelo before-save.');
    Assert.areEqual(10000, r80.TotalPrice, 'Total do ECOA = quantidade faturada x preço.');
    Assert.areEqual(250, recarregarLinha(l250.Id).Quantity, '250 colaboradores -> 250.');
    Assert.areEqual(100, recarregarLinha(l40.Id).Quantity, '40 colaboradores -> 100 (sobrescreve o digitado).');

    // Atualização: colaboradores de 80 para 120 -> 120.
    update as system new OpportunityLineItem(Id = l80.Id, SCO_Colaboradores_Reais__c = 120);
    Assert.areEqual(120, recarregarLinha(l80.Id).Quantity, 'Atualização recalcula a quantidade.');
  }

  /**
   * T4. ECOA sem duração, sem mensal ou sem colaboradores é barrado. Prova também que o
   * SCO_E_ECOA__c gravado no before-save já vale na VR (ordem: before-save, depois VRs).
   */
  @IsTest
  static void t4EcoaExigeDados() {
    Opportunity o = oppSco();
    OpportunityLineItem semDuracao = linhaEcoa(o.Id, 80, null);
    semDuracao.SCO_Duracao_Contrato_Meses__c = null;
    OpportunityLineItem semMensal = linhaEcoa(o.Id, 80, null);
    semMensal.SCO_Valor_Mensal_Recorrente__c = 0;
    OpportunityLineItem semColab = linhaEcoa(o.Id, null, null);

    Test.startTest();
    String e1 = erroAoInserir(semDuracao);
    String e2 = erroAoInserir(semMensal);
    String e3 = erroAoInserir(semColab);
    Test.stopTest();

    assertErro(e1, MSG_DURACAO);
    assertErro(e2, MSG_DURACAO);
    assertErro(e3, MSG_COLAB);
  }

  // ============================================================ T5–T9 aprovação

  /** T5. ECOA com 30% -> Não necessária e nenhum ProcessInstance. */
  @IsTest
  static void t5DescontoBaixoNaoEnvia() {
    Opportunity o = oppSco();

    Test.startTest();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 30));
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(30, depois.SCO_Maior_Desconto_ECOA__c, 'Roll-up do maior desconto ECOA.');
    Assert.areEqual(NAO_NECESSARIA, depois.SCO_Status_Aprovacao_Desconto__c);
    Assert.areEqual(0, instancias(o.Id), 'Sem aprovação abaixo de 50%.');
  }

  /** T6. ECOA com 50% -> pendente, status Pendente, registro bloqueado; o Executivo não edita. */
  @IsTest
  static void t6DescontoAltoEnviaEBloqueia() {
    Opportunity o = oppSco();

    Test.startTest();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 50));
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(50, depois.SCO_Maior_Desconto_ECOA__c);
    Assert.areEqual(PENDENTE, depois.SCO_Status_Aprovacao_Desconto__c, 'Ação de submissão inicial.');
    Assert.areEqual(1, pendentes(o.Id), 'Um ProcessInstance pendente.');

    Database.SaveResult sr;
    System.runAs(persona('Executivo')) {
      sr = Database.update(new Opportunity(Id = o.Id, Description = 'tentativa'), false, AccessLevel.USER_MODE);
    }
    // Bloqueio provado pelo efeito: Approval.isLocked exige a preferência "Apex approval lock/unlock",
    // desligada na org (não alterada por este card).
    Assert.isFalse(sr.isSuccess(), 'O Executivo não edita a Oportunidade bloqueada.');
    Assert.isTrue(String.valueOf(sr.getErrors()).containsIgnoreCase('lock') || String.valueOf(sr.getErrors()).containsIgnoreCase('bloque'), 'O motivo é o bloqueio da aprovação: ' + sr.getErrors());
  }

  /** T7. Rejeição -> Rejeitado + e-mail; 40% -> Não necessária; 55% -> nova submissão. */
  @IsTest
  static void t7RejeicaoEReenvio() {
    Opportunity o = oppSco();
    OpportunityLineItem l = linhaEcoa(o.Id, 80, 50);
    inserirComoExecutivo(l);

    Test.startTest();
    Integer emails = decidirComoDiretora(o.Id, 'Reject');
    Opportunity rejeitada = recarregar(o.Id);
    Boolean editavelAposRejeicao = executivoEdita(o.Id);

    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 40));
    String statusCom40 = recarregar(o.Id).SCO_Status_Aprovacao_Desconto__c;

    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 55));
    Test.stopTest();

    Assert.areEqual(REJEITADO, rejeitada.SCO_Status_Aprovacao_Desconto__c, 'Ação de rejeição final.');
    // O alerta de e-mail do processo (SCO_Alerta_Desconto_Rejeitado) roda na mesma ação de rejeição
    // final que grava "Rejeitado", mas não conta em Limits.getEmailInvocations (só Messaging.*):
    // o recebimento do e-mail é conferido no roteiro humano (H6).
    Assert.areEqual(0, emails, 'Alerta de workflow não passa por Messaging.sendEmail.');
    Assert.isTrue(editavelAposRejeicao, 'A rejeição desbloqueia: o Executivo volta a editar.');
    Assert.areEqual(NAO_NECESSARIA, statusCom40, 'Abaixo de 50% após rejeição -> Não necessária.');
    Opportunity fim = recarregar(o.Id);
    Assert.areEqual(PENDENTE, fim.SCO_Status_Aprovacao_Desconto__c, '55% -> reenvio.');
    Assert.areEqual(2, instancias(o.Id), 'Duas submissões.');
    Assert.areEqual(1, pendentes(o.Id));
  }

  /** T8. Aprovação -> Aprovado e 50; 60% -> nova submissão; aprovado de novo; 30% -> Não necessária. */
  @IsTest
  static void t8AprovacaoAumentoEReducao() {
    Opportunity o = oppSco();
    OpportunityLineItem l = linhaEcoa(o.Id, 80, 50);
    inserirComoExecutivo(l);

    Test.startTest();
    decidirComoDiretora(o.Id, 'Approve');
    Opportunity aprovada = recarregar(o.Id);
    Boolean editavelAposAprovacao = executivoEdita(o.Id);

    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 60));
    Opportunity reenviada = recarregar(o.Id);
    Integer pendentesCom60 = pendentes(o.Id);

    decidirComoDiretora(o.Id, 'Approve');
    Opportunity aprovada60 = recarregar(o.Id);

    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 30));
    Test.stopTest();

    Assert.areEqual(APROVADO, aprovada.SCO_Status_Aprovacao_Desconto__c, 'Ação de aprovação final.');
    Assert.areEqual(50, aprovada.SCO_Desconto_Aprovado__c, 'Desconto aprovado = maior desconto ECOA.');
    Assert.isTrue(editavelAposAprovacao, 'A aprovação desbloqueia: o Executivo volta a editar.');
    Assert.areEqual(PENDENTE, reenviada.SCO_Status_Aprovacao_Desconto__c, '60% acima do aprovado -> reenvio.');
    Assert.areEqual(1, pendentesCom60);
    Assert.areEqual(60, aprovada60.SCO_Desconto_Aprovado__c);
    Assert.areEqual(NAO_NECESSARIA, recarregar(o.Id).SCO_Status_Aprovacao_Desconto__c, '30% -> Não necessária.');
    Assert.areEqual(2, instancias(o.Id), 'Redução não reenvia.');
  }

  /** T8b. Aprovado com 50%: baixar para 50 de novo ou mudar para um valor <= aprovado (>= 50) não reenvia. */
  @IsTest
  static void t8bAprovadoSemAumentoNaoReenvia() {
    Opportunity o = oppSco();
    OpportunityLineItem l = linhaEcoa(o.Id, 80, 60);
    inserirComoExecutivo(l);

    Test.startTest();
    decidirComoDiretora(o.Id, 'Approve');
    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 55));
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(APROVADO, depois.SCO_Status_Aprovacao_Desconto__c, 'Abaixo do aprovado e >= 50 continua Aprovado.');
    Assert.areEqual(1, instancias(o.Id), 'Sem nova submissão.');
  }

  /** T9. Consultoria com 60% -> nenhuma submissão (só o ECOA conta). */
  @IsTest
  static void t9DescontoAltoForaDoEcoaNaoEnvia() {
    Opportunity o = oppSco();
    OpportunityLineItem l = linha(o.Id, CONSULTORIA, 1, 1000);
    l.Discount = 60;

    Test.startTest();
    inserirComoExecutivo(l);
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.isNull(depois.SCO_Maior_Desconto_ECOA__c, 'Roll-up ignora linhas que não são ECOA.');
    Assert.areEqual(NAO_NECESSARIA, depois.SCO_Status_Aprovacao_Desconto__c);
    Assert.areEqual(0, instancias(o.Id));
    Assert.areEqual(400, depois.Amount, 'Desconto nativo: 1.000 - 60%.');
  }

  // ============================================================ T10–T12 Oportunidade

  /**
   * T10. Proposta Emitida com Pendente é barrada (inclusive na criação); com Aprovado ou Não necessária
   * salva. Correção de 17/12/2026: o status Rejeitado sozinho (sem ECOA >= 50%) não barra mais; quem
   * governa é a comparação maior desconto x desconto aprovado (rejeição com ECOA em d04).
   */
  @IsTest
  static void t10EmissaoExigeDescontoAprovado() {
    Id exec = persona('Executivo').Id;
    Opportunity oppPendente = novaOppSco('Proposta em Emissão', exec);
    Opportunity oppRejeitado = novaOppSco('Proposta em Emissão', exec);
    Opportunity oppAprovado = novaOppSco('Proposta em Emissão', exec);
    Opportunity semAprovacao = novaOppSco('Proposta em Emissão', exec);
    oppPendente.SCO_Status_Aprovacao_Desconto__c = PENDENTE;
    oppRejeitado.SCO_Status_Aprovacao_Desconto__c = REJEITADO;
    oppAprovado.SCO_Status_Aprovacao_Desconto__c = APROVADO;
    insert as system new List<Opportunity>{ oppPendente, oppRejeitado, oppAprovado, semAprovacao };
    Opportunity criadaEmitidaPendente = novaOppSco('Proposta Emitida', exec);
    criadaEmitidaPendente.SCO_Status_Aprovacao_Desconto__c = PENDENTE;

    Test.startTest();
    String ePend = erroAoAtualizar(new Opportunity(Id = oppPendente.Id, StageName = 'Proposta Emitida'));
    String eRej = erroAoAtualizar(new Opportunity(Id = oppRejeitado.Id, StageName = 'Proposta Emitida'));
    String eApr = erroAoAtualizar(new Opportunity(Id = oppAprovado.Id, StageName = 'Proposta Emitida'));
    String eNao = erroAoAtualizar(new Opportunity(Id = semAprovacao.Id, StageName = 'Proposta Emitida'));
    String eNova = erroAoInserir(criadaEmitidaPendente);
    Test.stopTest();

    assertErro(ePend, MSG_EMISSAO);
    Assert.isNull(eRej, 'Rejeitado sem ECOA >= 50% emite (a comparação governa): ' + eRej);
    assertErro(eNova, MSG_EMISSAO);
    Assert.isNull(eApr, 'Aprovado emite: ' + eApr);
    Assert.isNull(eNao, 'Não necessária emite: ' + eNao);
  }

  // ============================================================ d01–d10 correção de 17/12/2026
  // VR SCO_Emissao_Exige_Desconto_Aprovado: em Proposta Emitida ou Ganho, o maior desconto do ECOA
  // (>= 50%) precisa ser <= SCO_Desconto_Aprovado__c e o status não pode estar Pendente.

  /** Oportunidade SCO do Executivo em "Proposta em Emissão". */
  private static Opportunity oppEmEmissao() {
    Opportunity o = novaOppSco('Proposta em Emissão', persona('Executivo').Id);
    insert as system o;
    return o;
  }

  /** Muda a etapa; para Ganho marca as duas caixas de anexo (VR SCO_Ganho_Exige_Anexos). */
  private static String mudarEtapa(Id oppId, String etapa) {
    Opportunity o = new Opportunity(Id = oppId, StageName = etapa);
    if (etapa == 'Ganho') {
      o.SCO_Documento_Assinado_Anexado__c = true;
      o.SCO_Proposta_Comercial_Anexada__c = true;
    }
    return erroAoAtualizar(o);
  }

  /** O Executivo (quem submeteu) faz o recall do item pendente. */
  private static void recallComoExecutivo(Id oppId) {
    Id item = [
      SELECT Id
      FROM ProcessInstanceWorkitem
      WHERE ProcessInstance.TargetObjectId = :oppId
      WITH SYSTEM_MODE
      LIMIT 1
    ].Id;
    System.runAs(persona('Executivo')) {
      Approval.ProcessWorkitemRequest req = new Approval.ProcessWorkitemRequest();
      req.setWorkitemId(item);
      req.setAction('Removed');
      req.setComments('recall teste desconto');
      Approval.ProcessResult res = Approval.process(req);
      Assert.isTrue(res.isSuccess(), 'O Executivo deve conseguir fazer o recall: ' + res.getErrors());
    }
  }

  /** d01. ECOA a 49,99% -> Não necessária; Emitida e Ganho passam (limiar: abaixo de 50%). */
  @IsTest
  static void d01Ecoa4999EmiteEGanha() {
    Opportunity o = oppEmEmissao();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 49.99));

    Test.startTest();
    String eEmitida = mudarEtapa(o.Id, 'Proposta Emitida');
    String eGanho = mudarEtapa(o.Id, 'Ganho');
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(49.99, depois.SCO_Maior_Desconto_ECOA__c, 'Roll-up 49,99.');
    Assert.areEqual(NAO_NECESSARIA, depois.SCO_Status_Aprovacao_Desconto__c, '49,99% não exige aprovação.');
    Assert.isNull(eEmitida, '49,99% emite: ' + eEmitida);
    Assert.isNull(eGanho, '49,99% ganha: ' + eGanho);
    Assert.areEqual('Ganho', depois.StageName);
  }

  /** d02. ECOA a 50% (limiar), status Pendente -> Emitida barrada com a mensagem exata. */
  @IsTest
  static void d02Ecoa50PendenteBarraEmissao() {
    Opportunity o = oppEmEmissao();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 50));

    Test.startTest();
    String erro = mudarEtapa(o.Id, 'Proposta Emitida');
    Test.stopTest();

    Assert.areEqual(PENDENTE, recarregar(o.Id).SCO_Status_Aprovacao_Desconto__c, '50% exige aprovação.');
    assertErro(erro, MSG_EMISSAO);
    Assert.areEqual('Proposta em Emissão', recarregar(o.Id).StageName, 'Etapa inalterada.');
  }

  /** d03. ECOA a 50%, submetida e recall -> Não necessária; Emitida e Ganho continuam barradas. */
  @IsTest
  static void d03RecallNaoLiberaEmissaoNemGanho() {
    Opportunity o = oppEmEmissao();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 50));

    Test.startTest();
    recallComoExecutivo(o.Id);
    Opportunity aposRecall = recarregar(o.Id);
    String eEmitida = mudarEtapa(o.Id, 'Proposta Emitida');
    String eGanho = mudarEtapa(o.Id, 'Ganho');
    Test.stopTest();

    Assert.areEqual(NAO_NECESSARIA, aposRecall.SCO_Status_Aprovacao_Desconto__c, 'Recall grava Não necessária.');
    Assert.areEqual(0, pendentes(o.Id), 'Nada pendente após o recall.');
    assertErro(eEmitida, MSG_EMISSAO);
    assertErro(eGanho, MSG_EMISSAO);
  }

  /** d04. ECOA a 60% rejeitada -> Ganho direto a partir de "Proposta em Emissão" barrado. */
  @IsTest
  static void d04RejeitadaGanhoDiretoBarrado() {
    Opportunity o = oppEmEmissao();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 60));

    Test.startTest();
    decidirComoDiretora(o.Id, 'Reject');
    String eGanho = mudarEtapa(o.Id, 'Ganho');
    Test.stopTest();

    Assert.areEqual(REJEITADO, recarregar(o.Id).SCO_Status_Aprovacao_Desconto__c);
    assertErro(eGanho, MSG_EMISSAO);
    Assert.areEqual('Proposta em Emissão', recarregar(o.Id).StageName, 'Etapa inalterada.');
  }

  /** d05. ECOA a 60% aprovada -> Emitida passa -> Ganho passa. */
  @IsTest
  static void d05AprovadaEmiteEGanha() {
    Opportunity o = oppEmEmissao();
    inserirComoExecutivo(linhaEcoa(o.Id, 80, 60));

    Test.startTest();
    decidirComoDiretora(o.Id, 'Approve');
    String eEmitida = mudarEtapa(o.Id, 'Proposta Emitida');
    String eGanho = mudarEtapa(o.Id, 'Ganho');
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(60, depois.SCO_Desconto_Aprovado__c, 'Aprovado a 60%.');
    Assert.isNull(eEmitida, 'Aprovada emite: ' + eEmitida);
    Assert.isNull(eGanho, 'Aprovada ganha: ' + eGanho);
    Assert.areEqual('Ganho', depois.StageName);
  }

  /** d06. Aprovada a 60%, linha baixada a 55% -> Emitida passa. */
  @IsTest
  static void d06AprovadaReduzidaEmite() {
    Opportunity o = oppEmEmissao();
    OpportunityLineItem l = linhaEcoa(o.Id, 80, 60);
    inserirComoExecutivo(l);

    Test.startTest();
    decidirComoDiretora(o.Id, 'Approve');
    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 55));
    String eEmitida = mudarEtapa(o.Id, 'Proposta Emitida');
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(55, depois.SCO_Maior_Desconto_ECOA__c);
    Assert.areEqual(APROVADO, depois.SCO_Status_Aprovacao_Desconto__c);
    Assert.isNull(eEmitida, '55% <= 60% aprovado emite: ' + eEmitida);
  }

  /** d07. Aprovada a 60%, Opp em Emitida, linha a 70% -> o update da linha falha com a mensagem. */
  @IsTest
  static void d07EmitidaSubirLinhaFalha() {
    Opportunity o = oppEmEmissao();
    OpportunityLineItem l = linhaEcoa(o.Id, 80, 60);
    inserirComoExecutivo(l);
    decidirComoDiretora(o.Id, 'Approve');
    Assert.isNull(mudarEtapa(o.Id, 'Proposta Emitida'), 'Pré-condição: Emitida com 60% aprovado.');

    Test.startTest();
    String erro;
    System.runAs(persona('Executivo')) {
      try {
        update new OpportunityLineItem(Id = l.Id, Discount = 70);
      } catch (DmlException e) {
        erro = e.getMessage();
      }
    }
    Test.stopTest();

    assertErro(erro, MSG_EMISSAO);
    Assert.areEqual(60, recarregarLinha(l.Id).Discount, 'Linha inalterada.');
    Opportunity depois = recarregar(o.Id);
    Assert.areEqual('Proposta Emitida', depois.StageName);
    Assert.areEqual(60, depois.SCO_Maior_Desconto_ECOA__c, 'Roll-up inalterado.');
  }

  /** d08. Aprovada a 60%, linha a 70% em "Proposta em Emissão" -> Pendente -> Emitida barrada. */
  @IsTest
  static void d08EmEmissaoSubirLinhaReenviaEBarra() {
    Opportunity o = oppEmEmissao();
    OpportunityLineItem l = linhaEcoa(o.Id, 80, 60);
    inserirComoExecutivo(l);

    Test.startTest();
    decidirComoDiretora(o.Id, 'Approve');
    atualizarComoExecutivo(new OpportunityLineItem(Id = l.Id, Discount = 70));
    Opportunity reenviada = recarregar(o.Id);
    String eEmitida = mudarEtapa(o.Id, 'Proposta Emitida');
    Test.stopTest();

    Assert.areEqual(PENDENTE, reenviada.SCO_Status_Aprovacao_Desconto__c, '70% acima do aprovado reenvia.');
    assertErro(eEmitida, MSG_EMISSAO);
  }

  /** d09. Oportunidade SOL com status Pendente em Ganho: a VR da S Company não se aplica. */
  @IsTest
  static void d09SolGanhoNaoAfetada() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL desconto',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico',
      SOL_Apresentacao_Realizada__c = true,
      SOL_Data_Apresentacao__c = Date.today(),
      SOL_Resultado_Apresentacao__c = 'Sucesso',
      SCO_Status_Aprovacao_Desconto__c = PENDENTE
    );
    insert as system sol;

    Test.startTest();
    String erro = erroAoAtualizar(new Opportunity(Id = sol.Id, StageName = 'Ganho'));
    Test.stopTest();

    Assert.isNull(erro, 'SOL em Ganho não é afetada pela VR da S Company: ' + erro);
    Assert.areEqual('Ganho', recarregar(sol.Id).StageName);
  }

  /** d10. Volume: 200 Oportunidades SCO com ECOA a 40% -> Emitida num DML, sem erro. */
  @IsTest
  static void d10Volume200Emitidas() {
    Id exec = persona('Executivo').Id;
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      opps.add(novaOppSco('Proposta em Emissão', exec));
    }
    insert as system opps;
    Id pbeEcoa = entrada(ECOA);
    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>();
    for (Opportunity o : opps) {
      linhas.add(
        new OpportunityLineItem(
          OpportunityId = o.Id,
          PricebookEntryId = pbeEcoa,
          Quantity = 1,
          UnitPrice = 10,
          Discount = 40,
          SCO_Colaboradores_Reais__c = 150,
          SCO_Duracao_Contrato_Meses__c = 12,
          SCO_Valor_Mensal_Recorrente__c = 100
        )
      );
    }
    insert as system linhas;

    List<Opportunity> emitir = new List<Opportunity>();
    for (Opportunity o : opps) {
      emitir.add(new Opportunity(Id = o.Id, StageName = 'Proposta Emitida'));
    }

    Test.startTest();
    List<Database.SaveResult> rs = Database.update(emitir, false, AccessLevel.SYSTEM_MODE);
    Test.stopTest();

    for (Database.SaveResult r : rs) {
      Assert.isTrue(r.isSuccess(), '40% emite em volume: ' + r.getErrors());
    }
    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();
    Assert.areEqual(
      200,
      [
        SELECT COUNT()
        FROM Opportunity
        WHERE Id IN :ids AND StageName = 'Proposta Emitida' AND SCO_Maior_Desconto_ECOA__c = 40
        WITH SYSTEM_MODE
      ],
      '200 Oportunidades emitidas com 40%.'
    );
  }

  /** T11. Despesa inclusa exige valor; base para comissão = Amount - despesa. */
  @IsTest
  static void t11DespesaEBaseComissao() {
    Opportunity o = oppSco();
    insert as system linha(o.Id, CONSULTORIA, 100, 1000);

    Test.startTest();
    String semValor = erroAoAtualizar(new Opportunity(Id = o.Id, SCO_Despesa_Inclusa__c = true));
    String comValor = erroAoAtualizar(
      new Opportunity(Id = o.Id, SCO_Despesa_Inclusa__c = true, SCO_Valor_Despesa__c = 20000)
    );
    Test.stopTest();

    assertErro(semValor, MSG_DESPESA);
    Assert.isNull(comValor, 'Com valor salva: ' + comValor);
    Opportunity depois = recarregar(o.Id);
    Assert.areEqual(100000, depois.Amount);
    Assert.areEqual(80000, depois.SCO_Valor_Base_Comissao__c, 'Base = 100.000 - 20.000.');
  }

  /** T12. Oportunidade SCO nova sem lista de preço recebe o Catálogo S.Company; com lista, mantém. */
  @IsTest
  static void t12ListaDePrecoPadrao() {
    Opportunity semLista = novaOppSco('Oportunidade', persona('Executivo').Id);
    Opportunity comLista = novaOppSco('Oportunidade', persona('Executivo').Id);
    comLista.Pricebook2Id = Test.getStandardPricebookId();

    Test.startTest();
    insert as system new List<Opportunity>{ semLista, comLista };
    Test.stopTest();

    Assert.areEqual(catalogoId(), recarregar(semLista.Id).Pricebook2Id, 'Nasce com o Catálogo S.Company.');
    Assert.areEqual(Test.getStandardPricebookId(), recarregar(comLista.Id).Pricebook2Id, 'Lista informada é mantida.');
  }

  // ============================================================ T13–T15 isolamento, volume e acesso

  /** T13. Linha ECOA com preço 0 em Oportunidade SOL: nenhuma regra SCO. */
  @IsTest
  static void t13OutraBuSemRegras() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL12156',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico',
      Pricebook2Id = Test.getStandardPricebookId()
    );
    insert as system sol;
    Id pbePadraoEcoa = [
      SELECT Id
      FROM PricebookEntry
      WHERE Pricebook2Id = :Test.getStandardPricebookId() AND Product2.ProductCode = :ECOA
      WITH SYSTEM_MODE
      LIMIT 1
    ].Id;
    OpportunityLineItem l = new OpportunityLineItem(
      OpportunityId = sol.Id,
      PricebookEntryId = pbePadraoEcoa,
      Quantity = 3,
      UnitPrice = 0,
      Discount = 80
    );

    Test.startTest();
    String erro = erroAoInserir(l);
    Test.stopTest();

    Assert.isNull(erro, 'Regras SCO não valem para outra BU: ' + erro);
    OpportunityLineItem salvo = recarregarLinha(l.Id);
    Assert.areEqual(3, salvo.Quantity, 'Quantidade não é recalculada fora da SCO.');
    Assert.isFalse(salvo.SCO_E_ECOA__c, 'Não marca ECOA fora da SCO.');
    Assert.areEqual(Test.getStandardPricebookId(), recarregar(sol.Id).Pricebook2Id, 'Lista da SOL intocada.');
    Assert.areEqual(0, instancias(sol.Id));
  }

  /** T14. Volume: 100 Oportunidades x (Consultoria + ECOA 30%) = 200 linhas num DML. */
  @IsTest
  static void t14Volume200Linhas() {
    Id exec = persona('Executivo').Id;
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 100; i++) {
      opps.add(novaOppSco('Oportunidade', exec));
    }
    insert as system opps;
    Id pbeConsultoria = entrada(CONSULTORIA);
    Id pbeEcoa = entrada(ECOA);
    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>();
    for (Opportunity o : opps) {
      linhas.add(
        new OpportunityLineItem(OpportunityId = o.Id, PricebookEntryId = pbeConsultoria, Quantity = 2, UnitPrice = 500)
      );
      linhas.add(
        new OpportunityLineItem(
          OpportunityId = o.Id,
          PricebookEntryId = pbeEcoa,
          Quantity = 1,
          UnitPrice = 10,
          Discount = 30,
          SCO_Colaboradores_Reais__c = 150,
          SCO_Duracao_Contrato_Meses__c = 12,
          SCO_Valor_Mensal_Recorrente__c = 100
        )
      );
    }

    Test.startTest();
    insert as system linhas;
    Test.stopTest();

    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();
    Assert.areEqual(
      100,
      [
        SELECT COUNT()
        FROM Opportunity
        WHERE Id IN :ids AND SCO_Maior_Desconto_ECOA__c = 30 AND SCO_Status_Aprovacao_Desconto__c = :NAO_NECESSARIA
        WITH SYSTEM_MODE
      ],
      'Roll-up e status nas 100 Oportunidades.'
    );
    Assert.areEqual(
      100,
      [
        SELECT COUNT()
        FROM OpportunityLineItem
        WHERE OpportunityId IN :ids AND SCO_E_ECOA__c = TRUE AND Quantity = 150
        WITH SYSTEM_MODE
      ],
      'Quantidade faturada nas 100 linhas ECOA.'
    );
    Assert.areEqual(0, [SELECT COUNT() FROM ProcessInstance WHERE TargetObjectId IN :ids WITH SYSTEM_MODE]);
  }

  /** T15. FLS do PS_SCO_Comercial: edita os 3 campos da linha e a despesa; só lê os demais. */
  @IsTest
  static void t15FlsPorPersona() {
    System.runAs(persona('Executivo')) {
      Map<String, Schema.SObjectField> linhaCampos = Schema.SObjectType.OpportunityLineItem.fields.getMap();
      for (String c : new List<String>{
        'SCO_Colaboradores_Reais__c',
        'SCO_Duracao_Contrato_Meses__c',
        'SCO_Valor_Mensal_Recorrente__c'
      }) {
        Schema.DescribeFieldResult d = linhaCampos.get(c).getDescribe();
        Assert.isTrue(d.isAccessible() && d.isUpdateable(), 'Executivo lê e edita ' + c);
      }
      Schema.DescribeFieldResult eEcoa = linhaCampos.get('SCO_E_ECOA__c').getDescribe();
      Assert.isTrue(eEcoa.isAccessible() && !eEcoa.isUpdateable(), 'SCO_E_ECOA__c só leitura.');

      Map<String, Schema.SObjectField> oppCampos = Schema.SObjectType.Opportunity.fields.getMap();
      Schema.DescribeFieldResult despesa = oppCampos.get('SCO_Valor_Despesa__c').getDescribe();
      Assert.isTrue(despesa.isAccessible() && despesa.isUpdateable(), 'Executivo edita a despesa.');
      for (String c : new List<String>{
        'SCO_Status_Aprovacao_Desconto__c',
        'SCO_Desconto_Aprovado__c',
        'SCO_Maior_Desconto_ECOA__c',
        'SCO_Valor_Base_Comissao__c'
      }) {
        Schema.DescribeFieldResult d = oppCampos.get(c).getDescribe();
        Assert.isTrue(d.isAccessible() && !d.isUpdateable(), 'Executivo só lê ' + c);
      }
    }

    // Acesso efetivo: o Executivo grava a despesa em USER_MODE e não consegue gravar o status.
    Opportunity o = oppSco();
    Database.SaveResult okDespesa;
    Database.SaveResult nokStatus;
    System.runAs(persona('Executivo')) {
      okDespesa = Database.update(
        new Opportunity(Id = o.Id, SCO_Despesa_Inclusa__c = true, SCO_Valor_Despesa__c = 10),
        false,
        AccessLevel.USER_MODE
      );
      nokStatus = Database.update(
        new Opportunity(Id = o.Id, SCO_Status_Aprovacao_Desconto__c = APROVADO),
        false,
        AccessLevel.USER_MODE
      );
    }
    Assert.isTrue(okDespesa.isSuccess(), 'Despesa editável pela persona: ' + okDespesa.getErrors());
    Assert.isFalse(nokStatus.isSuccess(), 'Status da aprovação não é editável pela persona.');
  }
}
