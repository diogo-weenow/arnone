/**
 * CLICKUP-12011 - Funil de Oportunidade da BU Arnone Advogados (Funil_ADV).
 *
 * Regressao do comportamento ativo na org para o record type Opportunity.ADV.
 * Nenhuma logica de producao: so o que ja esta implantado.
 *
 * Mecanismos sob teste:
 *   - Sales Process Funil_ADV com 6 etapas: Oportunidade Recebida, Em
 *     Precificacao, Proposta Enviada, Aguardando Assinatura, Ganho e Perdido;
 *   - 5 Validation Rules ativas (todas com $RecordType.DeveloperName = 'ADV'):
 *     ADV_Classificacao_Exige_Preenchimento, ADV_Perdido_Exige_Motivo,
 *     ADV_Perda_Outros_Exige_Detalhe, ADV_Ganho_Exige_Data_Assinatura e
 *     ADV_Ganho_Sem_Motivo_De_Perda;
 *   - 2 Flows before-save: ADV_Carimbo_Envio_Proposta (carimba a data de envio
 *     da proposta sem sobrescrever) e ADV_Validar_Ganho_Com_Contrato (Ganho
 *     exige arquivo vinculado que nao seja nota);
 *   - picklist restrito ADV_Advogado_Responsavel__c (lista do CLICKUP-12607).
 *
 * Etapa inicial: o Salesforce nao aceita etapa default em Sales Process de
 * Oportunidade. "Oportunidade Recebida" e a 1a etapa do funil e a etapa tem de
 * ser informada no insert (REQUIRED_FIELD_MISSING sem ela).
 *
 * Persona: vendedor ADV (Standard User, papel Comercial_ADV, PS_ADV_Comercial +
 * PS_Cargo_Vendedor). Toda DML e consulta que e o comportamento sob teste roda
 * em System.runAs(vendedor) e em user mode, o que prova a FLS do
 * PS_ADV_Comercial. As leituras de assercao e infraestrutura usam SYSTEM_MODE.
 *
 * MIXED_DML_OPERATION: User e PermissionSetAssignment (setup) sao inseridos num
 * runAs do usuario corrente e a Account (nao setup) num runAs separado do
 * vendedor, no padrao do AcessoPorBUTest.
 *
 * A ordem entre o Flow de contrato e as VRs nao e premissa: os bloqueios sao
 * verificados por trecho contido no conjunto de mensagens de erro.
 *
 * Comportamento ativo na org que difere do esperado (asserções ajustadas):
 *   - a API aceita etapa de outra BU no RT ADV (StageName nao e restrito);
 *   - Ganho com motivo de perda e barrado pelo picklist restrito dependente
 *     de StageName antes da VR ADV_Ganho_Sem_Motivo_De_Perda.
 */
@IsTest
private class ADVFunilOportunidadeTest {
  private static final String PREFIXO = 'ADVFUNIL';
  private static final List<String> ETAPAS_ADV = new List<String>{
    'Oportunidade Recebida',
    'Em Precificação',
    'Proposta Enviada',
    'Aguardando Assinatura',
    'Ganho',
    'Perdido'
  };
  private static final List<String> ADVOGADOS_ATIVOS = new List<String>{
    'Ana Luiza',
    'Bruno Junqueira',
    'Caroline Dagostino',
    'Fernando Pauli',
    'Filipe Gonzaga',
    'Glaucia Uliana',
    'Larissa Billa',
    'Lucas Hygino',
    'Marcelo Lervonino'
  };
  private static final List<String> ADVOGADOS_INATIVOS = new List<String>{
    'Renato Chiappim',
    'Gabriela Medeiros',
    'Jose Evangelista'
  };

  // ============================================================ semeadura

  @TestSetup
  static void semear() {
    User vendedor;
    // Setup objects (User, PSA) no contexto do usuario corrente: isola do DML
    // de Account abaixo e evita MIXED_DML_OPERATION.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
      // O nome do perfil vem traduzido no idioma de quem roda o teste.
      Profile padrao = [
        SELECT Id
        FROM Profile
        WHERE Name IN ('Standard User', 'Usuário Padrão')
        WITH SYSTEM_MODE
        LIMIT 1
      ];
      // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
      UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_ADV' WITH SYSTEM_MODE LIMIT 1];
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      vendedor = new User(
        FirstName = 'ADV',
        LastName = PREFIXO + ' Vendedor',
        CommunityNickname = ('advfunil' + unico).left(40),
        Alias = 'advfunil',
        Email = 'advfunil.vendedor@arnone.invalid',
        Username = 'advfunil.vendedor' + unico + '@arnone.advfunil.test.invalid',
        ProfileId = padrao.Id,
        UserRoleId = papel.Id,
        Department = 'ADV',
        TimeZoneSidKey = 'America/Sao_Paulo',
        LocaleSidKey = 'pt_BR',
        EmailEncodingKey = 'UTF-8',
        LanguageLocaleKey = 'pt_BR'
      );
      insert as system vendedor;

      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
      for (PermissionSet ps : [
        SELECT Id
        FROM PermissionSet
        WHERE Name IN ('PS_ADV_Comercial', 'PS_Cargo_Vendedor')
        WITH SYSTEM_MODE
      ]) {
        psas.add(new PermissionSetAssignment(AssigneeId = vendedor.Id, PermissionSetId = ps.Id));
      }
      Assert.areEqual(2, psas.size(), 'PS_ADV_Comercial e PS_Cargo_Vendedor devem existir na org.');
      insert as system psas;
    }

    // Conta (nao setup) em runAs separado, com o vendedor como owner.
    System.runAs(vendedor) {
      insert as system new Account(Name = PREFIXO + ' Cliente', OwnerId = vendedor.Id);
    }
  }

  // ============================================================ metadado

  @IsTest
  static void funilTemAs6EtapasNaOrdemComAtributosCorretos() {
    // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
    List<OpportunityStage> etapas = [
      SELECT ApiName, IsClosed, IsWon, DefaultProbability, ForecastCategoryName
      FROM OpportunityStage
      WHERE ApiName IN :ETAPAS_ADV AND IsActive = TRUE
      WITH SYSTEM_MODE
      ORDER BY SortOrder
    ];
    List<String> nomes = new List<String>();
    Map<String, OpportunityStage> porNome = new Map<String, OpportunityStage>();
    for (OpportunityStage e : etapas) {
      nomes.add(e.ApiName);
      porNome.put(e.ApiName, e);
    }
    Assert.areEqual(ETAPAS_ADV, nomes, 'As 6 etapas ADV ativas, na ordem do funil.');

    assertEtapa(porNome.get('Oportunidade Recebida'), false, false, 30, 'Pipeline');
    assertEtapa(porNome.get('Em Precificação'), false, false, 40, 'Pipeline');
    assertEtapa(porNome.get('Proposta Enviada'), false, false, 60, 'Pipeline');
    assertEtapa(porNome.get('Aguardando Assinatura'), false, false, 80, 'Commit');
    assertEtapa(porNome.get('Ganho'), true, true, 100, 'Closed');
    assertEtapa(porNome.get('Perdido'), true, false, 0, 'Omitted');
  }

  @IsTest
  static void advogadoResponsavelListaAtivosEmOrdemAlfabetica() {
    List<String> ativos = new List<String>();
    Map<String, Boolean> ativoPorValor = new Map<String, Boolean>();
    for (Schema.PicklistEntry pe : Opportunity.ADV_Advogado_Responsavel__c.getDescribe().getPicklistValues()) {
      ativoPorValor.put(pe.getValue(), pe.isActive());
      if (pe.isActive()) {
        ativos.add(pe.getValue());
      }
    }
    Assert.areEqual(ADVOGADOS_ATIVOS, ativos, 'Os 9 advogados ativos, exatamente nesta ordem A-Z.');
    // getPicklistValues() devolve so as entradas ativas (Apex Reference,
    // DescribeFieldResult): o inativo nao e oferecido. A recusa na gravacao
    // esta em advogadoInativoNaoEAceito.
    for (String inativo : ADVOGADOS_INATIVOS) {
      Assert.isFalse(ativoPorValor.containsKey(inativo), inativo + ' esta inativo e nao pode ser oferecido.');
    }
  }

  @IsTest
  static void advogadoInativoNaoEAceito() {
    Database.SaveResult r;
    System.runAs(vendedor()) {
      Opportunity o = classificar(novaOpp('Em Precificação'));
      o.ADV_Advogado_Responsavel__c = 'Renato Chiappim';
      r = Database.insert(o, false, AccessLevel.USER_MODE);
    }
    Assert.isFalse(r.isSuccess(), 'Advogado inativo nao pode ser gravado no picklist restrito.');
  }

  // ============================================================ criacao

  @IsTest
  static void novaOppADVEAceitaEmOportunidadeRecebidaSemClassificacao() {
    Opportunity o;
    System.runAs(vendedor()) {
      o = novaOpp('Oportunidade Recebida');
      insert as user o;
    }
    Opportunity salva = recarregar(o.Id);
    Assert.areEqual('Oportunidade Recebida', salva.StageName, 'Etapa de criacao.');
    Assert.isFalse(salva.IsClosed, 'Oportunidade Recebida e aberta.');
    Assert.areEqual(30, salva.Probability, 'Probabilidade padrao da etapa.');
  }

  @IsTest
  static void plataformaExigeEtapaNaCriacao() {
    // Classificada para a VR de classificacao nao mascarar o erro de campo
    // obrigatorio: sem default no Sales Process, a etapa vem no insert.
    Database.SaveResult r;
    System.runAs(vendedor()) {
      r = Database.insert(classificar(novaOpp(null)), false, AccessLevel.USER_MODE);
    }
    Assert.isFalse(r.isSuccess(), 'Opp sem etapa nao pode ser salva.');
    Assert.areEqual(
      StatusCode.REQUIRED_FIELD_MISSING,
      r.getErrors()[0].getStatusCode(),
      'Erro esperado de campo obrigatorio: ' + r.getErrors()[0].getMessage()
    );
  }

  // ============================================================ isolamento

  @IsTest
  static void etapaDeOutraBUNaoEBarradaPelaApiNoRecordTypeADV() {
    // COMPORTAMENTO ATIVO NA ORG (divergente do esperado no handoff): StageName
    // nao e picklist restrito e a API nao impoe a lista do Sales Process em
    // DML; o Funil_ADV so filtra as etapas na tela. Diagnostico e Negociacao
    // (etapas so da SOL) sao gravadas no RT ADV por Apex, Data Loader ou
    // integracao. O teste documenta essa lacuna para que uma futura barreira
    // (VR) apareca como mudanca consciente.
    List<Opportunity> opps;
    List<Database.SaveResult> rs;
    System.runAs(vendedor()) {
      opps = new List<Opportunity>{ classificar(novaOpp('Diagnóstico')), classificar(novaOpp('Negociação')) };
      rs = Database.insert(opps, false, AccessLevel.USER_MODE);
    }
    for (Integer i = 0; i < rs.size(); i++) {
      Assert.isTrue(
        rs[i].isSuccess(),
        'Hoje a API aceita a etapa ' + opps[i].StageName + ' no RT ADV: ' + rs[i].getErrors()
      );
    }
  }

  // ============================================================ VRs e Flows

  @IsTest
  static void sairDeOportunidadeRecebidaExigeAreaEAdvogado() {
    Opportunity o;
    System.runAs(vendedor()) {
      o = novaOpp('Oportunidade Recebida');
      insert as user o;
      o.StageName = 'Em Precificação';
      assertBloqueado(o, 'preencha a Área jurídica e o Advogado responsável');

      classificar(o);
      update as user o;
    }
    Assert.areEqual('Em Precificação', recarregar(o.Id).StageName, 'Classificada, sai de Oportunidade Recebida.');
  }

  @IsTest
  static void propostaEnviadaCarimbaDataDeEnvio() {
    Opportunity o;
    System.runAs(vendedor()) {
      o = classificar(novaOpp('Em Precificação'));
      insert as user o;
      o.StageName = 'Proposta Enviada';
      update as user o;
    }
    Assert.areEqual(Date.today(), recarregar(o.Id).ADV_Data_Envio_Proposta__c, 'Flow carimba a data de envio.');
  }

  @IsTest
  static void propostaEnviadaNaoSobrescreveDataJaPreenchida() {
    Date informada = Date.today().addDays(-5);
    Opportunity o;
    System.runAs(vendedor()) {
      o = classificar(novaOpp('Proposta Enviada'));
      o.ADV_Data_Envio_Proposta__c = informada;
      insert as user o;
    }
    Assert.areEqual(informada, recarregar(o.Id).ADV_Data_Envio_Proposta__c, 'Data ja preenchida e mantida.');
  }

  @IsTest
  static void perdidoSemMotivoEBarrado() {
    Opportunity o;
    System.runAs(vendedor()) {
      o = novaOpp('Oportunidade Recebida');
      insert as user o;
      o.StageName = 'Perdido';
      assertBloqueado(o, 'Informe o motivo da perda');
    }
    Opportunity salva = recarregar(o.Id);
    Assert.areEqual('Oportunidade Recebida', salva.StageName, 'Bloqueada, continua na etapa de origem.');
    Assert.isFalse(salva.IsClosed, 'Bloqueada, continua aberta.');
  }

  @IsTest
  static void perdidoComMotivoOutrosExigeDetalhe() {
    Opportunity o;
    System.runAs(vendedor()) {
      o = novaOpp('Oportunidade Recebida');
      insert as user o;
      o.StageName = 'Perdido';
      o.ADV_Motivo_Perda__c = 'Outros';
      assertBloqueado(o, 'preencha o Detalhe da perda');

      o.ADV_Detalhe_Perda__c = 'Cliente fechou com outro escritorio.';
      update as user o;
    }
    Opportunity salva = recarregar(o.Id);
    Assert.areEqual('Perdido', salva.StageName, 'Fechada como Perdido.');
    Assert.isTrue(salva.IsClosed, 'Perdido e fechada.');
    Assert.isFalse(salva.IsWon, 'Perdido nao e ganha.');
  }

  @IsTest
  static void perdidoComMotivoSemClassificacaoFecha() {
    // Perdido sai direto de Oportunidade Recebida, sem area e sem advogado
    // (o que a janela do Path do CLICKUP-12645 grava).
    Opportunity o;
    System.runAs(vendedor()) {
      o = novaOpp('Oportunidade Recebida');
      insert as user o;
      o.StageName = 'Perdido';
      o.ADV_Motivo_Perda__c = 'Sem Interesse';
      update as user o;
    }
    Opportunity salva = recarregar(o.Id);
    Assert.areEqual('Perdido', salva.StageName, 'Fechada como Perdido sem classificacao.');
    Assert.isTrue(salva.IsClosed, 'Perdido e fechada.');
    Assert.isFalse(salva.IsWon, 'Perdido nao e ganha.');
  }

  @IsTest
  static void ganhoExigeContratoDataAssinaturaESemMotivoDePerda() {
    Opportunity o;
    System.runAs(vendedor()) {
      o = classificar(novaOpp('Aguardando Assinatura'));
      insert as user o;

      // 1) Sem arquivo: so o contrato falta.
      o.StageName = 'Ganho';
      o.ADV_Data_Assinatura__c = Date.today();
      assertBloqueado(o, 'Anexe o contrato assinado');

      // 2) Com contrato, sem data de assinatura.
      insert as user new ContentVersion(
        Title = PREFIXO + ' Contrato assinado',
        PathOnClient = 'contrato.pdf',
        VersionData = Blob.valueOf('contrato'),
        FirstPublishLocationId = o.Id
      );
      o.ADV_Data_Assinatura__c = null;
      assertBloqueado(o, 'Informe a Data de assinatura');

      // 3) Com data, mas com motivo de perda. COMPORTAMENTO ATIVO NA ORG:
      // ADV_Motivo_Perda__c e picklist restrito dependente de StageName, com os
      // valores liberados so para Perdido. Com etapa Ganho a plataforma recusa
      // o motivo (INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST) antes da VR
      // ADV_Ganho_Sem_Motivo_De_Perda ("limpe o motivo da perda").
      o.ADV_Data_Assinatura__c = Date.today();
      o.ADV_Motivo_Perda__c = 'Sem Interesse';
      Database.SaveResult r = Database.update(o, false, AccessLevel.USER_MODE);
      Assert.isFalse(r.isSuccess(), 'Ganho com motivo de perda nao pode ser salvo.');
      Assert.areEqual(
        StatusCode.INVALID_OR_NULL_FOR_RESTRICTED_PICKLIST,
        r.getErrors()[0].getStatusCode(),
        'Motivo de perda indisponivel para Ganho: ' + r.getErrors()[0].getMessage()
      );

      // 4) Corrigido.
      o.ADV_Motivo_Perda__c = null;
      update as user o;
    }
    Opportunity salva = recarregar(o.Id);
    Assert.areEqual('Ganho', salva.StageName, 'Fechada como Ganho.');
    Assert.isTrue(salva.IsClosed, 'Ganho e fechada.');
    Assert.isTrue(salva.IsWon, 'Ganho e ganha.');
  }

  // ============================================================ volume

  @IsTest
  static void volume200OppsPropostaEnviada() {
    List<Opportunity> opps = new List<Opportunity>();
    System.runAs(vendedor()) {
      Id contaId = contaId();
      for (Integer i = 0; i < 200; i++) {
        Opportunity o = classificar(novaOpp('Em Precificação', contaId));
        o.Name = PREFIXO + ' Volume ' + i;
        opps.add(o);
      }
      insert as user opps;

      for (Opportunity o : opps) {
        o.StageName = 'Proposta Enviada';
      }
      Test.startTest();
      update as user opps;
      Test.stopTest();
    }

    Set<Id> ids = new Map<Id, Opportunity>(opps).keySet();
    // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
    List<Opportunity> salvas = [
      SELECT StageName, ADV_Data_Envio_Proposta__c
      FROM Opportunity
      WHERE Id IN :ids
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(200, salvas.size(), 'As 200 Opps devem existir.');
    for (Opportunity s : salvas) {
      Assert.areEqual('Proposta Enviada', s.StageName, 'Etapa atualizada em lote.');
      Assert.areEqual(Date.today(), s.ADV_Data_Envio_Proposta__c, 'Data carimbada em lote.');
    }
  }

  // ============================================================ apoio

  private static User vendedor() {
    // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
    return [SELECT Id FROM User WHERE LastName = :(PREFIXO + ' Vendedor') WITH SYSTEM_MODE LIMIT 1];
  }

  private static Id contaId() {
    // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
    return [SELECT Id FROM Account WHERE Name = :(PREFIXO + ' Cliente') WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static Opportunity novaOpp(String etapa) {
    return novaOpp(etapa, contaId());
  }

  private static Opportunity novaOpp(String etapa, Id contaId) {
    return new Opportunity(
      Name = PREFIXO + ' Opp ' + etapa,
      AccountId = contaId,
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ADV').getRecordTypeId(),
      StageName = etapa,
      CloseDate = Date.today().addDays(30)
    );
  }

  private static Opportunity classificar(Opportunity o) {
    o.ADV_Area_Juridica__c = 'Trabalhista';
    o.ADV_Advogado_Responsavel__c = 'Ana Luiza';
    return o;
  }

  /** Tenta o update em user mode e exige bloqueio com o trecho no conjunto de mensagens. */
  private static void assertBloqueado(Opportunity o, String trechoMensagem) {
    Database.SaveResult r = Database.update(o, false, AccessLevel.USER_MODE);
    Assert.isFalse(r.isSuccess(), 'Deveria bloquear: ' + trechoMensagem);
    String msgs = '';
    for (Database.Error e : r.getErrors()) {
      msgs += e.getMessage() + ' | ';
    }
    Assert.isTrue(msgs.contains(trechoMensagem), 'Mensagem esperada "' + trechoMensagem + '", veio: ' + msgs);
  }

  private static Opportunity recarregar(Id oppId) {
    // SYSTEM_MODE: leitura de asserção/infraestrutura, não é o comportamento sob teste
    return [
      SELECT StageName, IsClosed, IsWon, Probability, ADV_Data_Envio_Proposta__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static void assertEtapa(OpportunityStage e, Boolean fechada, Boolean ganha, Integer prob, String categoria) {
    Assert.isNotNull(e, 'Etapa ausente.');
    Assert.areEqual(fechada, e.IsClosed, e.ApiName + ' IsClosed');
    Assert.areEqual(ganha, e.IsWon, e.ApiName + ' IsWon');
    Assert.areEqual(prob, e.DefaultProbability, e.ApiName + ' probabilidade');
    Assert.areEqual(categoria, e.ForecastCategoryName, e.ApiName + ' categoria de previsao');
  }
}
