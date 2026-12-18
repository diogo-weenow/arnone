/**
 * CLICKUP-12148 (US-09) — Ganho e Perdido da Oportunidade S Company.
 *
 * Cobre as VRs SCO_Ganho_Exige_Anexos, SCO_Perdido_Exige_Fato_E_Motivo,
 * SCO_Perda_Outros_Exige_Observacao e SCO_Dados_Perda_So_Em_Perdido, o serviço
 * SCOAnexosOportunidadeService e os triggers SCOContentVersionTrigger,
 * SCOContentDocumentLinkTrigger e SCOContentDocumentTrigger, o isolamento das outras BUs,
 * o volume e a FLS do PS_SCO_Comercial.
 *
 * API 67: o teste roda no contexto do usuário; o admin não tem FLS nos campos de BU. A massa
 * usa "as system" e toda conferência usa WITH SYSTEM_MODE; o acesso por persona é provado com
 * System.runAs + AccessLevel.USER_MODE.
 */
@IsTest
private class SCOEncerramentoOportunidadeTest {
  private static final String MSG_GANHO = 'Anexe o documento assinado e a proposta comercial pela ação Anexar documento para marcar como Ganho.';
  private static final String MSG_PERDIDO = 'Informe o fato gerador e o motivo da perda.';
  private static final String MSG_OUTROS = 'Descreva a perda na observação.';
  private static final String MSG_SO_EM_PERDIDO = 'Os dados da perda só podem ser preenchidos na etapa Perdido.';
  private static final String ASSINADO = 'Documento assinado';
  private static final String PROPOSTA = 'Proposta comercial';
  private static final String CONTA = 'Conta SCO12148';

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
      UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1];
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User exec = new User(
        FirstName = 'SCO12148',
        LastName = 'Executivo',
        CommunityNickname = ('sco12148exec' + unico).left(40),
        Alias = 'sco12148',
        Email = 'sco12148.exec@arnone.invalid',
        Username = 'sco12148.exec' + unico + '@arnone.encerramento.test.invalid',
        ProfileId = padrao.Id,
        UserRoleId = papel.Id,
        TimeZoneSidKey = 'America/Sao_Paulo',
        LocaleSidKey = 'pt_BR',
        EmailEncodingKey = 'UTF-8',
        LanguageLocaleKey = 'pt_BR'
      );
      insert as system exec;
      List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
      for (PermissionSet ps : [
        SELECT Id
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor')
      ]) {
        psas.add(new PermissionSetAssignment(AssigneeId = exec.Id, PermissionSetId = ps.Id));
      }
      System.assertEquals(2, psas.size(), 'PS_SCO_Comercial e PS_Cargo_Vendedor precisam existir.');
      insert as system psas;
    }
    insert as system new Account(Name = CONTA);
  }

  // ============================================================ helpers

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName()
      .get(devName)
      .getRecordTypeId();
  }

  private static Id contaId() {
    return [SELECT Id FROM Account WHERE Name = :CONTA WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static User executivo() {
    return [
      SELECT Id
      FROM User
      WHERE FirstName = 'SCO12148' AND LastName = 'Executivo'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
  }

  private static Opportunity novaOppSco(Id conta) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'Opp SCO12148 ' + Math.abs(Crypto.getRandomInteger()),
      AccountId = conta,
      CloseDate = Date.today().addDays(60),
      StageName = 'Proposta Emitida'
    );
  }

  /** Oportunidade SCO criada direto em "Proposta Emitida". */
  private static Opportunity oppEmitida() {
    Opportunity o = novaOppSco(contaId());
    insert as system o;
    return o;
  }

  private static ContentVersion novoArquivo(Id local, String tipo, String titulo) {
    return new ContentVersion(
      Title = titulo,
      PathOnClient = titulo + '.pdf',
      VersionData = Blob.valueOf('conteudo ' + titulo),
      FirstPublishLocationId = local,
      SCO_Tipo_Documento__c = tipo
    );
  }

  /** Sobe um arquivo ligado ao registro e devolve o ContentDocumentId. */
  private static Id anexar(Id local, String tipo) {
    ContentVersion cv = novoArquivo(local, tipo, 'SCO12148 ' + tipo);
    insert as system cv;
    return documentoDe(cv.Id);
  }

  private static Id documentoDe(Id versaoId) {
    return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :versaoId WITH SYSTEM_MODE]
    .ContentDocumentId;
  }

  private static ContentVersion versaoAtual(Id documentoId) {
    return [
      SELECT Id, SCO_Tipo_Documento__c
      FROM ContentVersion
      WHERE ContentDocumentId = :documentoId AND IsLatest = TRUE
      WITH SYSTEM_MODE
      LIMIT 1
    ];
  }

  private static Opportunity recarregar(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        IsClosed,
        IsWon,
        SCO_Data_Decisao__c,
        SCO_Documento_Assinado_Anexado__c,
        SCO_Proposta_Comercial_Anexada__c,
        SCO_Fato_Gerador_Perda__c,
        SCO_Motivo_Perda__c,
        SCO_Concorrente__c,
        SCO_Observacao_Perda__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static String erroAoAtualizar(Opportunity o) {
    try {
      update as system o;
    } catch (DmlException e) {
      return e.getMessage();
    }
    return null;
  }

  private static void assertErro(String erro, String esperado) {
    Assert.isTrue(
      erro != null && erro.contains(esperado),
      'Esperado o erro "' + esperado + '", veio: ' + erro
    );
  }

  private static Opportunity perda(Id oppId, String fato, String motivo) {
    return new Opportunity(
      Id = oppId,
      StageName = 'Perdido',
      SCO_Fato_Gerador_Perda__c = fato,
      SCO_Motivo_Perda__c = motivo
    );
  }

  // ============================================================ T1 / T2

  /** T1. Documento assinado + proposta comercial marcam as caixas; Ganho salva com a data da decisão. */
  @IsTest
  static void t1GanhoComOsDoisAnexos() {
    Opportunity o = oppEmitida();

    Test.startTest();
    anexar(o.Id, ASSINADO);
    anexar(o.Id, PROPOSTA);
    Opportunity comAnexos = recarregar(o.Id);
    String erro = erroAoAtualizar(new Opportunity(Id = o.Id, StageName = 'Ganho'));
    Test.stopTest();

    Assert.isTrue(comAnexos.SCO_Documento_Assinado_Anexado__c, 'Documento assinado marcado.');
    Assert.isTrue(comAnexos.SCO_Proposta_Comercial_Anexada__c, 'Proposta comercial marcada.');
    Assert.isNull(erro, 'Ganho com os dois anexos deve salvar: ' + erro);
    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.IsWon, 'Ganho é fechada e ganha.');
    Assert.areEqual(Date.today(), depois.SCO_Data_Decisao__c, 'Data da decisão = hoje (12146).');
  }

  /** T2. Só a proposta comercial: Ganho barrado. Sem anexo, inclusive na criação, também. */
  @IsTest
  static void t2GanhoSoComPropostaEBarrado() {
    Opportunity o = oppEmitida();
    anexar(o.Id, PROPOSTA);

    Test.startTest();
    String erro = erroAoAtualizar(new Opportunity(Id = o.Id, StageName = 'Ganho'));
    String naCriacao;
    try {
      Opportunity direta = novaOppSco(contaId());
      direta.StageName = 'Ganho';
      insert as system direta;
    } catch (DmlException e) {
      naCriacao = e.getMessage();
    }
    Test.stopTest();

    assertErro(erro, MSG_GANHO);
    assertErro(naCriacao, MSG_GANHO);
    Opportunity depois = recarregar(o.Id);
    Assert.areEqual('Proposta Emitida', depois.StageName, 'A etapa não muda.');
    Assert.isFalse(depois.SCO_Documento_Assinado_Anexado__c, 'Sem documento assinado, caixa desmarcada.');
    Assert.isTrue(depois.SCO_Proposta_Comercial_Anexada__c, 'Proposta comercial marcada.');
  }

  // ============================================================ T3 / T4

  /** T3. Excluir o documento assinado (delete do ContentDocument) desmarca a caixa e barra o Ganho. */
  @IsTest
  static void t3ExcluirDocumentoDesmarca() {
    Opportunity o = oppEmitida();
    Id docAssinado = anexar(o.Id, ASSINADO);
    anexar(o.Id, PROPOSTA);

    Test.startTest();
    delete as system new ContentDocument(Id = docAssinado);
    String erro = erroAoAtualizar(new Opportunity(Id = o.Id, StageName = 'Ganho'));
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.isFalse(depois.SCO_Documento_Assinado_Anexado__c, 'Caixa desmarcada após excluir o arquivo.');
    Assert.isTrue(depois.SCO_Proposta_Comercial_Anexada__c, 'A proposta continua.');
    assertErro(erro, MSG_GANHO);
  }

  /** T3b. Depois do Ganho as caixas continuam sendo recalculadas, mas a Oportunidade não reabre. */
  @IsTest
  static void t3bRecalculoAposGanhoNaoReabre() {
    Opportunity o = oppEmitida();
    Id docAssinado = anexar(o.Id, ASSINADO);
    anexar(o.Id, PROPOSTA);
    update as system new Opportunity(Id = o.Id, StageName = 'Ganho');

    Test.startTest();
    delete as system new ContentDocument(Id = docAssinado);
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.isFalse(depois.SCO_Documento_Assinado_Anexado__c, 'Caixa recalculada após o Ganho.');
    Assert.areEqual('Ganho', depois.StageName, 'O recálculo não reabre a Oportunidade.');
    Assert.isTrue(depois.IsWon, 'Continua ganha.');
  }

  /** T4. Reclassificar o documento como "Outro" desmarca a caixa. */
  @IsTest
  static void t4ReclassificarComoOutroDesmarca() {
    Opportunity o = oppEmitida();
    Id docAssinado = anexar(o.Id, ASSINADO);
    Assert.isTrue(recarregar(o.Id).SCO_Documento_Assinado_Anexado__c, 'Pré-condição: caixa marcada.');

    Test.startTest();
    ContentVersion cv = versaoAtual(docAssinado);
    cv.SCO_Tipo_Documento__c = 'Outro';
    update as system cv;
    Test.stopTest();

    Assert.isFalse(recarregar(o.Id).SCO_Documento_Assinado_Anexado__c, 'Outro não conta como assinado.');
  }

  // ============================================================ T5 / T6

  /** T5. Arquivo ligado depois a outra Oportunidade marca a caixa dela; remover o link desmarca. */
  @IsTest
  static void t5LinkEmOutraOportunidade() {
    Opportunity primeira = oppEmitida();
    Opportunity segunda = oppEmitida();
    Id docAssinado = anexar(primeira.Id, ASSINADO);
    Assert.isFalse(recarregar(segunda.Id).SCO_Documento_Assinado_Anexado__c, 'Pré-condição: segunda sem caixa.');

    Test.startTest();
    ContentDocumentLink link = new ContentDocumentLink(
      ContentDocumentId = docAssinado,
      LinkedEntityId = segunda.Id,
      ShareType = 'V'
    );
    insert as system link;
    Boolean marcadaAposLigar = recarregar(segunda.Id).SCO_Documento_Assinado_Anexado__c;
    delete as system link;
    Test.stopTest();

    Assert.isTrue(marcadaAposLigar, 'Ligar o arquivo marca a caixa da segunda Oportunidade.');
    Assert.isFalse(
      recarregar(segunda.Id).SCO_Documento_Assinado_Anexado__c,
      'Remover o link desmarca a caixa da segunda Oportunidade.'
    );
    Assert.isTrue(
      recarregar(primeira.Id).SCO_Documento_Assinado_Anexado__c,
      'A primeira Oportunidade não é afetada.'
    );
  }

  /**
   * T6. Vale a versão mais recente.
   * Achado: a plataforma copia SCO_Tipo_Documento__c da versão anterior para a nova versão
   * criada sem o campo, então "nova versão sem classificação" herda a classificação e a caixa
   * continua marcada. A regra da versão mais recente é provada com a nova versão "Outro".
   */
  @IsTest
  static void t6NovaVersaoValeAMaisRecente() {
    Opportunity o = oppEmitida();
    Id docAssinado = anexar(o.Id, ASSINADO);

    Test.startTest();
    insert as system new ContentVersion(
      ContentDocumentId = docAssinado,
      Title = 'SCO12148 versao 2',
      PathOnClient = 'versao-2.pdf',
      VersionData = Blob.valueOf('versao 2')
    );
    String tipoHerdado = versaoAtual(docAssinado).SCO_Tipo_Documento__c;
    Boolean marcadaAposV2 = recarregar(o.Id).SCO_Documento_Assinado_Anexado__c;
    insert as system new ContentVersion(
      ContentDocumentId = docAssinado,
      Title = 'SCO12148 versao 3',
      PathOnClient = 'versao-3.pdf',
      VersionData = Blob.valueOf('versao 3'),
      SCO_Tipo_Documento__c = 'Outro'
    );
    Test.stopTest();

    Assert.isTrue(
      String.valueOf(tipoHerdado) == ASSINADO,
      'Nova versão sem o campo herda a classificação; veio: ' + String.valueOf(tipoHerdado)
    );
    Assert.isTrue(marcadaAposV2, 'Com a classificação herdada, a caixa continua marcada.');
    Assert.isFalse(
      recarregar(o.Id).SCO_Documento_Assinado_Anexado__c,
      'Versão mais recente "Outro": a caixa desmarca.'
    );
  }

  // ============================================================ T7 a T11

  /** T7. Perdido sem fato gerador (ou sem motivo) é recusado. */
  @IsTest
  static void t7PerdidoSemFatoGerador() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String semFato = erroAoAtualizar(perda(o.Id, null, 'Preço'));
    String semMotivo = erroAoAtualizar(perda(o.Id, 'Cancelado', null));
    String semNada = erroAoAtualizar(new Opportunity(Id = o.Id, StageName = 'Perdido'));
    Test.stopTest();

    assertErro(semFato, MSG_PERDIDO);
    assertErro(semMotivo, MSG_PERDIDO);
    assertErro(semNada, MSG_PERDIDO);
    Assert.areEqual('Proposta Emitida', recarregar(o.Id).StageName, 'A etapa não muda.');
  }

  /** T8. Perdido para concorrência, motivo Concorrência, sem concorrente: salva. */
  @IsTest
  static void t8PerdidoSemConcorrenteSalva() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String erro = erroAoAtualizar(perda(o.Id, 'Perdido para concorrência', 'Concorrência'));
    Test.stopTest();

    Assert.isNull(erro, 'Concorrente é opcional: ' + erro);
    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.IsClosed && !depois.IsWon, 'Perdido é fechada e perdida.');
    Assert.areEqual('Perdido para concorrência', depois.SCO_Fato_Gerador_Perda__c, 'Fato gravado.');
    Assert.areEqual('Concorrência', depois.SCO_Motivo_Perda__c, 'Motivo gravado.');
    Assert.isNull(depois.SCO_Concorrente__c, 'Concorrente vazio.');
    Assert.areEqual(Date.today(), depois.SCO_Data_Decisao__c, 'Data da decisão = hoje (12146).');
  }

  /** T9. Motivo Outros exige observação. */
  @IsTest
  static void t9OutrosExigeObservacao() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String semObservacao = erroAoAtualizar(perda(o.Id, 'Abandonado', 'Outros'));
    Opportunity comObservacao = perda(o.Id, 'Abandonado', 'Outros');
    comObservacao.SCO_Observacao_Perda__c = 'Cliente encerrou as atividades.';
    String erro = erroAoAtualizar(comObservacao);
    Test.stopTest();

    assertErro(semObservacao, MSG_OUTROS);
    Assert.isNull(erro, 'Com observação deve salvar: ' + erro);
    Assert.areEqual('Cliente encerrou as atividades.', recarregar(o.Id).SCO_Observacao_Perda__c, 'Observação gravada.');
  }

  /** T10. Dados da perda fora da etapa Perdido são recusados (cada um dos 4 campos e na criação). */
  @IsTest
  static void t10DadosDaPerdaSoEmPerdido() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String motivo = erroAoAtualizar(new Opportunity(Id = o.Id, SCO_Motivo_Perda__c = 'Preço'));
    String fato = erroAoAtualizar(new Opportunity(Id = o.Id, SCO_Fato_Gerador_Perda__c = 'Cancelado'));
    String concorrente = erroAoAtualizar(new Opportunity(Id = o.Id, SCO_Concorrente__c = 'Concorrente X'));
    String observacao = erroAoAtualizar(new Opportunity(Id = o.Id, SCO_Observacao_Perda__c = 'Texto'));
    String naCriacao;
    try {
      Opportunity direta = novaOppSco(contaId());
      direta.SCO_Concorrente__c = 'Concorrente X';
      insert as system direta;
    } catch (DmlException e) {
      naCriacao = e.getMessage();
    }
    Test.stopTest();

    assertErro(motivo, MSG_SO_EM_PERDIDO);
    assertErro(fato, MSG_SO_EM_PERDIDO);
    assertErro(concorrente, MSG_SO_EM_PERDIDO);
    assertErro(observacao, MSG_SO_EM_PERDIDO);
    assertErro(naCriacao, MSG_SO_EM_PERDIDO);
    Assert.isNull(recarregar(o.Id).SCO_Motivo_Perda__c, 'Nada gravado fora de Perdido.');
  }

  /** T11. Perdida reaberta para Proposta Emitida: os campos permanecem e apagar é permitido. */
  @IsTest
  static void t11ReaberturaMantemDadosDaPerda() {
    Opportunity o = oppEmitida();
    Opportunity perdida = perda(o.Id, 'Perdido para concorrência', 'Concorrência');
    perdida.SCO_Concorrente__c = 'Concorrente X';
    update as system perdida;

    Test.startTest();
    String reabrir = erroAoAtualizar(new Opportunity(Id = o.Id, StageName = 'Proposta Emitida'));
    Opportunity reaberta = recarregar(o.Id);
    String apagar = erroAoAtualizar(new Opportunity(Id = o.Id, SCO_Concorrente__c = null));
    Test.stopTest();

    Assert.isNull(reabrir, 'Reabrir deve salvar: ' + reabrir);
    Assert.areEqual('Proposta Emitida', reaberta.StageName, 'Reaberta.');
    Assert.areEqual('Perdido para concorrência', reaberta.SCO_Fato_Gerador_Perda__c, 'Nada limpa o fato.');
    Assert.areEqual('Concorrência', reaberta.SCO_Motivo_Perda__c, 'Nada limpa o motivo.');
    Assert.areEqual('Concorrente X', reaberta.SCO_Concorrente__c, 'Nada limpa o concorrente.');
    Assert.isNull(apagar, 'Apagar dado da perda fora de Perdido é permitido: ' + apagar);
    Assert.isNull(recarregar(o.Id).SCO_Concorrente__c, 'Concorrente apagado.');
  }

  // ============================================================ T12

  /** T12. Arquivo em Oportunidade SOL e em Conta: nenhuma caixa SCO muda e nada dá erro. */
  @IsTest
  static void t12OutrasBUsEContaNaoSaoAfetadas() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL SCO12148',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico'
    );
    insert as system sol;

    Test.startTest();
    Id doc = anexar(sol.Id, ASSINADO);
    insert as system new ContentDocumentLink(ContentDocumentId = doc, LinkedEntityId = contaId(), ShareType = 'V');
    anexar(contaId(), PROPOSTA);
    Integer soql = Limits.getQueries();
    delete as system new ContentDocument(Id = doc);
    Test.stopTest();

    Opportunity depois = recarregar(sol.Id);
    Assert.isFalse(depois.SCO_Documento_Assinado_Anexado__c, 'Oportunidade SOL não recebe caixa SCO.');
    Assert.isFalse(depois.SCO_Proposta_Comercial_Anexada__c, 'Oportunidade SOL não recebe caixa SCO.');
    Assert.areEqual('Diagnóstico', depois.StageName, 'Etapa SOL intacta.');
    Assert.isTrue(soql < Limits.getLimitQueries(), 'Sem estouro de SOQL: ' + soql);
  }

  // ============================================================ T13

  /** T13. Volume: 200 arquivos classificados em 100 Oportunidades, num único insert. */
  @IsTest
  static void t13Volume200Arquivos() {
    Id conta = contaId();
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 100; i++) {
      Opportunity o = novaOppSco(conta);
      o.Name = 'Opp SCO12148 volume ' + i;
      opps.add(o);
    }
    insert as system opps;
    List<ContentVersion> arquivos = new List<ContentVersion>();
    for (Opportunity o : opps) {
      arquivos.add(novoArquivo(o.Id, ASSINADO, 'assinado ' + o.Name));
      arquivos.add(novoArquivo(o.Id, PROPOSTA, 'proposta ' + o.Name));
    }

    Test.startTest();
    insert as system arquivos;
    Integer soql = Limits.getQueries();
    Integer dml = Limits.getDmlStatements();
    Test.stopTest();

    Integer marcadas = [
      SELECT COUNT()
      FROM Opportunity
      WHERE
        Name LIKE 'Opp SCO12148 volume %'
        AND SCO_Documento_Assinado_Anexado__c = TRUE
        AND SCO_Proposta_Comercial_Anexada__c = TRUE
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(100, marcadas, 'As 100 Oportunidades ficam com as duas caixas marcadas.');
    Assert.isTrue(soql < Limits.getLimitQueries(), 'Sem estouro de SOQL: ' + soql);
    Assert.isTrue(dml < Limits.getLimitDmlStatements(), 'Sem estouro de DML: ' + dml);
  }

  // ============================================================ T14

  /** T14. O Executivo classifica o próprio arquivo e não edita as caixas. */
  @IsTest
  static void t14AcessoDoExecutivo() {
    User exec = executivo();
    Opportunity o = novaOppSco(contaId());
    o.OwnerId = exec.Id;
    insert as system o;

    Boolean tipoEditavel;
    Boolean caixaLegivel;
    Boolean caixaEditavel;
    Boolean motivoEditavel;
    String erroArquivo;
    String erroClassificar;
    String erroCaixa;
    Id versaoId;
    Test.startTest();
    System.runAs(exec) {
      tipoEditavel = Schema.SObjectType.ContentVersion.fields.getMap()
        .get('SCO_Tipo_Documento__c')
        .getDescribe()
        .isUpdateable();
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Opportunity.fields.getMap();
      caixaLegivel = campos.get('SCO_Documento_Assinado_Anexado__c').getDescribe().isAccessible();
      caixaEditavel = campos.get('SCO_Documento_Assinado_Anexado__c').getDescribe().isUpdateable();
      motivoEditavel = campos.get('SCO_Motivo_Perda__c').getDescribe().isUpdateable();
      try {
        ContentVersion cv = new ContentVersion(
          Title = 'SCO12148 do executivo',
          PathOnClient = 'executivo.pdf',
          VersionData = Blob.valueOf('executivo'),
          FirstPublishLocationId = o.Id
        );
        Database.insert(cv, AccessLevel.USER_MODE);
        versaoId = cv.Id;
      } catch (Exception e) {
        erroArquivo = e.getMessage();
      }
      try {
        Database.update(
          new ContentVersion(Id = versaoId, SCO_Tipo_Documento__c = ASSINADO),
          AccessLevel.USER_MODE
        );
      } catch (Exception e) {
        erroClassificar = e.getMessage();
      }
      try {
        Database.update(
          new Opportunity(Id = o.Id, SCO_Proposta_Comercial_Anexada__c = true),
          AccessLevel.USER_MODE
        );
      } catch (Exception e) {
        erroCaixa = e.getMessage();
      }
    }
    Test.stopTest();

    Assert.isTrue(tipoEditavel, 'Tipo do documento editável pelo Executivo (describe).');
    Assert.isTrue(motivoEditavel, 'Motivo da perda editável pelo Executivo (describe).');
    Assert.isTrue(caixaLegivel, 'Caixa legível pelo Executivo.');
    Assert.isFalse(caixaEditavel, 'Caixa somente leitura (describe).');
    Assert.isNull(erroArquivo, 'O Executivo anexa arquivo à própria Oportunidade: ' + erroArquivo);
    Assert.isNull(erroClassificar, 'O Executivo classifica o próprio arquivo em USER_MODE: ' + erroClassificar);
    Assert.isNotNull(erroCaixa, 'O Executivo não edita a caixa em USER_MODE.');
    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.SCO_Documento_Assinado_Anexado__c, 'A classificação feita pelo Executivo marca a caixa.');
    Assert.isFalse(depois.SCO_Proposta_Comercial_Anexada__c, 'A tentativa direta na caixa não grava.');
  }
}
