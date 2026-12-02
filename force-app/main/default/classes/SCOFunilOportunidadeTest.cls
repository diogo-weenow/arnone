/**
 * CLICKUP-12146 (US-08) — Funil da Oportunidade e Proposta Pausada da S Company.
 *
 * Cobre o business process Funil_SCO (etapa padrão), as VRs SCO_Pausa_So_De_Emitida,
 * SCO_Pausa_Exige_Motivo_E_Retomada, SCO_Retomada_Futura e SCO_Retomada_Ate_12_Meses,
 * o Flow before-save SCO_Oportunidade_Datas_Etapa (data de emissão e data da decisão),
 * o isolamento das outras BUs, o volume de 200 registros e a FLS do PS_SCO_Comercial.
 *
 * API 67: o teste roda no contexto do usuário; o admin não tem FLS nos campos de BU nem o
 * RT SCO de Oportunidade. O DML de massa de dados usa "as system" e toda leitura de
 * conferência usa WITH SYSTEM_MODE (VRs e flows rodam igual em modo de sistema); o acesso por persona é provado com
 * System.runAs + AccessLevel.USER_MODE.
 */
@IsTest
private class SCOFunilOportunidadeTest {
  private static final String MSG_SO_DE_EMITIDA = 'Só é possível pausar uma proposta já emitida.';
  private static final String MSG_MOTIVO_RETOMADA = 'Informe o motivo da pausa e a data prevista de retomada.';
  private static final String MSG_FUTURA = 'A data prevista de retomada deve ser futura.';
  private static final String MSG_12_MESES = 'A retomada deve ocorrer em até 12 meses.';
  private static final String MOTIVO = 'Aguardando budget do cliente';
  private static final String EXECUTIVO = 'SCO12146 Executivo';

  @TestSetup
  static void setup() {
    // Setup objects (User, PSA) isolados do DML de dados para evitar MIXED_DML.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
      UserRole papel = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1];
      String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
      User exec = new User(
        FirstName = 'SCO12146',
        LastName = 'Executivo',
        CommunityNickname = ('sco12146exec' + unico).left(40),
        Alias = 'sco12146',
        Email = 'sco12146.exec@arnone.invalid',
        Username = 'sco12146.exec' + unico + '@arnone.funilopp.test.invalid',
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
    insert as system new Account(Name = 'Conta SCO12146');
  }

  // ============================================================ helpers

  private static Id rtOpp(String devName) {
    return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName()
      .get(devName)
      .getRecordTypeId();
  }

  private static Id contaId() {
    return [SELECT Id FROM Account WHERE Name = 'Conta SCO12146' WITH SYSTEM_MODE LIMIT 1].Id;
  }

  private static User executivo() {
    return [
      SELECT Id
      FROM User
      WHERE FirstName = 'SCO12146' AND LastName = 'Executivo'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
  }

  private static Opportunity novaOppSco(String etapa) {
    return new Opportunity(
      RecordTypeId = rtOpp('SCO'),
      Name = 'Opp SCO12146 ' + Math.abs(Crypto.getRandomInteger()),
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = etapa
    );
  }

  private static Opportunity inserirSco(String etapa) {
    Opportunity o = novaOppSco(etapa);
    insert as system o;
    return o;
  }

  /** Cria a Oportunidade SCO e a leva, etapa a etapa, até "Proposta Emitida". */
  private static Opportunity oppEmitida() {
    Opportunity o = inserirSco('Oportunidade');
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta em Emissão');
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta Emitida');
    return o;
  }

  private static Opportunity recarregar(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        ForecastCategoryName,
        Probability,
        IsClosed,
        IsWon,
        SCO_Motivo_Pausa__c,
        SCO_Data_Prevista_Retomada__c,
        SCO_Data_Emissao_Proposta__c,
        SCO_Data_Decisao__c,
        SCO_Licitacao__c,
        SCO_Despesa_Inclusa__c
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

  private static Opportunity pausa(Id oppId, String motivo, Date retomada) {
    return new Opportunity(
      Id = oppId,
      StageName = 'Proposta Pausada',
      SCO_Motivo_Pausa__c = motivo,
      SCO_Data_Prevista_Retomada__c = retomada
    );
  }

  // ============================================================ T1

  // T1 (etapa padrão "Oportunidade" ao criar sem etapa) não é provado em Apex:
  // newSObject(rt, true) só documenta o default de campos custom e, no RunLocalTests
  // de deploy, voltou sem StageName. A prova é pelo mecanismo do Lightning:
  // UI API /ui-api/record-defaults/create/Opportunity?recordTypeId=<RT SCO>
  // devolve StageName = "Oportunidade" (default do RT SCO). Ver pacote de validação.

  /** T1b. A etapa "Oportunidade" grava na previsão como Pipeline, probabilidade 10. */
  @IsTest
  static void t1bCategoriaDasEtapasAbertas() {
    Opportunity o = inserirSco('Oportunidade');
    Test.startTest();
    Opportunity emitida = oppEmitida();
    Test.stopTest();

    Opportunity inicio = recarregar(o.Id);
    Assert.areEqual('Pipeline', inicio.ForecastCategoryName, 'Oportunidade = Pipeline.');
    Assert.areEqual(10, inicio.Probability, 'Oportunidade = 10%.');
    Opportunity depois = recarregar(emitida.Id);
    Assert.areEqual('Best Case', depois.ForecastCategoryName, 'Proposta Emitida = Best Case.');
    Assert.areEqual(60, depois.Probability, 'Proposta Emitida = 60%.');
  }

  // ============================================================ T2 / T3

  /** T2. Oportunidade -> Proposta em Emissão -> Proposta Emitida grava a data de emissão = hoje. */
  @IsTest
  static void t2EmissaoGravaDataDeHoje() {
    Opportunity o = inserirSco('Oportunidade');

    Test.startTest();
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta em Emissão');
    Assert.isNull(
      recarregar(o.Id).SCO_Data_Emissao_Proposta__c,
      'Em "Proposta em Emissão" a data de emissão ainda fica vazia.'
    );
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta Emitida');
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.areEqual('Proposta Emitida', depois.StageName);
    Assert.areEqual(Date.today(), depois.SCO_Data_Emissao_Proposta__c, 'Data de emissão = hoje.');
    Assert.isNull(depois.SCO_Data_Decisao__c, 'Data da decisão só em Ganho/Perdido.');
  }

  /** T2b. Criação direta em "Proposta Emitida" também grava a data. */
  @IsTest
  static void t2bCriacaoDiretaEmEmitida() {
    Test.startTest();
    Opportunity o = inserirSco('Proposta Emitida');
    Test.stopTest();

    Assert.areEqual(Date.today(), recarregar(o.Id).SCO_Data_Emissao_Proposta__c);
  }

  /** T3. Reentrada em "Proposta Emitida" com a data preenchida não sobrescreve. */
  @IsTest
  static void t3ReentradaNaoSobrescreveData() {
    Opportunity o = oppEmitida();
    Date ajustada = Date.today().addDays(-5);
    update as system new Opportunity(Id = o.Id, SCO_Data_Emissao_Proposta__c = ajustada);

    Test.startTest();
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta em Emissão');
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta Emitida');
    Test.stopTest();

    Assert.areEqual(
      ajustada,
      recarregar(o.Id).SCO_Data_Emissao_Proposta__c,
      'A data já preenchida (ajustada à mão) não muda na reentrada.'
    );
  }

  // ============================================================ T4 / T5 / T6

  /** T4. Pausar a partir de "Proposta em Emissão" é recusado, mesmo com motivo e data. */
  @IsTest
  static void t4PausaSoAPartirDeEmitida() {
    Opportunity o = inserirSco('Oportunidade');
    update as system new Opportunity(Id = o.Id, StageName = 'Proposta em Emissão');

    Test.startTest();
    String erro = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today().addMonths(3)));
    String naCriacao;
    try {
      Opportunity direta = novaOppSco('Proposta Pausada');
      direta.SCO_Motivo_Pausa__c = MOTIVO;
      direta.SCO_Data_Prevista_Retomada__c = Date.today().addMonths(3);
      insert as system direta;
    } catch (DmlException e) {
      naCriacao = e.getMessage();
    }
    Test.stopTest();

    assertErro(erro, MSG_SO_DE_EMITIDA);
    assertErro(naCriacao, MSG_SO_DE_EMITIDA);
    Assert.areEqual('Proposta em Emissão', recarregar(o.Id).StageName, 'A etapa não muda.');
  }

  /** T5. Pausar sem motivo (ou sem data) é recusado. */
  @IsTest
  static void t5PausaExigeMotivoERetomada() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String semMotivo = erroAoAtualizar(pausa(o.Id, null, Date.today().addMonths(3)));
    String semData = erroAoAtualizar(pausa(o.Id, MOTIVO, null));
    Test.stopTest();

    assertErro(semMotivo, MSG_MOTIVO_RETOMADA);
    assertErro(semData, MSG_MOTIVO_RETOMADA);
    Assert.areEqual('Proposta Emitida', recarregar(o.Id).StageName);
  }

  /** T6. Retomada em +14 meses, hoje ou no passado é recusada; em +3 meses salva. */
  @IsTest
  static void t6LimitesDaDataDeRetomada() {
    Opportunity o = oppEmitida();

    Test.startTest();
    String quatorzeMeses = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today().addMonths(14)));
    String hoje = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today()));
    String ontem = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today().addDays(-1)));
    String limite = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today().addMonths(12).addDays(1)));
    String tresMeses = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today().addMonths(3)));
    Test.stopTest();

    assertErro(quatorzeMeses, MSG_12_MESES);
    assertErro(hoje, MSG_FUTURA);
    assertErro(ontem, MSG_FUTURA);
    assertErro(limite, MSG_12_MESES);
    Assert.isNull(tresMeses, 'Retomada em +3 meses deve salvar.');
    Opportunity depois = recarregar(o.Id);
    Assert.areEqual('Proposta Pausada', depois.StageName);
    Assert.areEqual('Omitted', depois.ForecastCategoryName, 'Pausada fica fora da previsão.');
    Assert.areEqual(0, depois.Probability, 'Pausada = 0%.');
    Assert.areEqual(MOTIVO, depois.SCO_Motivo_Pausa__c);
    Assert.areEqual(Date.today().addMonths(3), depois.SCO_Data_Prevista_Retomada__c);
  }

  /** T6b. Exatamente 12 meses é o limite aceito. */
  @IsTest
  static void t6bDozeMesesExatosSalva() {
    Opportunity o = oppEmitida();
    Test.startTest();
    String erro = erroAoAtualizar(pausa(o.Id, MOTIVO, Date.today().addMonths(12)));
    Test.stopTest();
    Assert.isNull(erro, 'Retomada em exatamente 12 meses deve salvar.');
  }

  // ============================================================ T7

  /**
   * T7. Pausa vencida: as regras de data só valem quando a etapa ou a data mudam.
   *
   * Limite do teste: Date.today() não pode ser simulado, então o estado "pausada
   * com retomada no passado" não é alcançável por DML (a própria VR o impede).
   * O teste prova as duas metades da guarda OR(ISNEW(), ISCHANGED(StageName),
   * ISCHANGED(SCO_Data_Prevista_Retomada__c)):
   *  - mudar a data para o passado é recusado (a regra avalia quando a data muda);
   *  - editar outro campo e sair da pausa salvam (a regra não avalia sem mudança),
   *    e nada limpa os campos de pausa ao sair dela.
   */
  @IsTest
  static void t7PausaNaoTravaEdicaoPosterior() {
    Opportunity o = oppEmitida();
    update as system pausa(o.Id, MOTIVO, Date.today().addMonths(3));

    Test.startTest();
    String mudarDataParaPassado = erroAoAtualizar(
      new Opportunity(Id = o.Id, SCO_Data_Prevista_Retomada__c = Date.today().addDays(-1))
    );
    String editarOutroCampo = erroAoAtualizar(
      new Opportunity(Id = o.Id, SCO_Licitacao__c = true, SCO_Despesa_Inclusa__c = true, SCO_Valor_Despesa__c = 5000)
    );
    String sairDaPausa = erroAoAtualizar(new Opportunity(Id = o.Id, StageName = 'Proposta Emitida'));
    Test.stopTest();

    assertErro(mudarDataParaPassado, MSG_FUTURA);
    Assert.isNull(editarOutroCampo, 'Edição de outro campo na pausa deve salvar: ' + editarOutroCampo);
    Assert.isNull(sairDaPausa, 'Sair da pausa deve salvar: ' + sairDaPausa);
    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.SCO_Licitacao__c);
    Assert.isTrue(depois.SCO_Despesa_Inclusa__c);
    Assert.areEqual('Proposta Emitida', depois.StageName);
    Assert.areEqual(MOTIVO, depois.SCO_Motivo_Pausa__c, 'Nada limpa o motivo ao sair da pausa.');
    Assert.areEqual(
      Date.today().addMonths(3),
      depois.SCO_Data_Prevista_Retomada__c,
      'Nada limpa a data ao sair da pausa.'
    );
  }

  // ============================================================ T8

  /** T8. Ganho grava a data da decisão = hoje. */
  @IsTest
  static void t8GanhoGravaDataDaDecisao() {
    Opportunity o = oppEmitida();
    // CLICKUP-12148: o Ganho SCO exige documento assinado e proposta comercial anexados.
    insert as system new List<ContentVersion>{
      new ContentVersion(
        Title = 'SCO12146 assinado',
        PathOnClient = 'assinado.pdf',
        VersionData = Blob.valueOf('assinado'),
        FirstPublishLocationId = o.Id,
        SCO_Tipo_Documento__c = 'Documento assinado'
      ),
      new ContentVersion(
        Title = 'SCO12146 proposta',
        PathOnClient = 'proposta.pdf',
        VersionData = Blob.valueOf('proposta'),
        FirstPublishLocationId = o.Id,
        SCO_Tipo_Documento__c = 'Proposta comercial'
      )
    };

    Test.startTest();
    update as system new Opportunity(Id = o.Id, StageName = 'Ganho');
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.IsWon, 'Ganho é fechada e ganha.');
    Assert.areEqual(Date.today(), depois.SCO_Data_Decisao__c, 'Data da decisão = hoje.');
  }

  /** T8b. Perdido grava a data da decisão = hoje. */
  @IsTest
  static void t8bPerdidoGravaDataDaDecisao() {
    Opportunity o = inserirSco('Oportunidade');

    Test.startTest();
    // CLICKUP-12148: o Perdido SCO exige fato gerador e motivo da perda.
    update as system new Opportunity(
      Id = o.Id,
      StageName = 'Perdido',
      SCO_Fato_Gerador_Perda__c = 'Cancelado',
      SCO_Motivo_Perda__c = 'Budget'
    );
    Test.stopTest();

    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.IsClosed && !depois.IsWon, 'Perdido é fechada e perdida.');
    Assert.areEqual(Date.today(), depois.SCO_Data_Decisao__c, 'Data da decisão = hoje.');
    Assert.isNull(depois.SCO_Data_Emissao_Proposta__c, 'Não passou por Proposta Emitida.');
  }

  // ============================================================ T9

  /** T9. Oportunidade SOL percorrendo o próprio funil: nada SCO dispara nem grava. */
  @IsTest
  static void t9OutraBuNaoEAfetada() {
    Opportunity sol = new Opportunity(
      RecordTypeId = rtOpp('SOL'),
      Name = 'Opp SOL SCO12146',
      AccountId = contaId(),
      CloseDate = Date.today().addDays(60),
      StageName = 'Diagnóstico'
    );
    insert as system sol;

    Test.startTest();
    String erro = erroAoAtualizar(
      new Opportunity(Id = sol.Id, StageName = 'Perdido', SOL_Motivo_Perda__c = 'Sem retorno')
    );
    Test.stopTest();

    Assert.isNull(erro, 'Nenhuma VR SCO pode disparar em Oportunidade SOL: ' + erro);
    Opportunity depois = recarregar(sol.Id);
    Assert.areEqual('Perdido', depois.StageName);
    Assert.isNull(depois.SCO_Data_Decisao__c, 'Data da decisão SCO fica vazia em outra BU.');
    Assert.isNull(depois.SCO_Data_Emissao_Proposta__c, 'Data de emissão SCO fica vazia em outra BU.');
  }

  // ============================================================ T10

  /** T10. Volume: 200 Oportunidades SCO entram em "Proposta Emitida" de uma vez. */
  @IsTest
  static void t10Volume200() {
    Id conta = contaId();
    List<Opportunity> opps = new List<Opportunity>();
    for (Integer i = 0; i < 200; i++) {
      opps.add(
        new Opportunity(
          RecordTypeId = rtOpp('SCO'),
          Name = 'Opp SCO12146 volume ' + i,
          AccountId = conta,
          CloseDate = Date.today().addDays(60),
          StageName = 'Proposta em Emissão'
        )
      );
    }
    insert as system opps;

    Test.startTest();
    for (Opportunity o : opps) {
      o.StageName = 'Proposta Emitida';
    }
    update as system opps;
    Integer soql = Limits.getQueries();
    Test.stopTest();

    Integer comData = [
      SELECT COUNT()
      FROM Opportunity
      WHERE Name LIKE 'Opp SCO12146 volume %' AND SCO_Data_Emissao_Proposta__c = TODAY
      WITH SYSTEM_MODE
    ];
    Assert.areEqual(200, comData, 'As 200 recebem a data de emissão.');
    Assert.isTrue(soql < Limits.getLimitQueries(), 'Sem estouro de SOQL: ' + soql);
  }

  // ============================================================ T11

  /** T11. O Executivo (PS_SCO_Comercial) edita Licitação e não edita a Data da decisão. */
  @IsTest
  static void t11AcessoDoExecutivo() {
    User exec = executivo();
    Opportunity o = novaOppSco('Oportunidade');
    o.OwnerId = exec.Id;
    insert as system o;

    Boolean licitacaoEditavel;
    Boolean decisaoEditavel;
    Boolean decisaoLegivel;
    String erroLicitacao;
    String erroDecisao;
    Test.startTest();
    System.runAs(exec) {
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Opportunity.fields.getMap();
      licitacaoEditavel = campos.get('SCO_Licitacao__c').getDescribe().isUpdateable();
      decisaoEditavel = campos.get('SCO_Data_Decisao__c').getDescribe().isUpdateable();
      decisaoLegivel = campos.get('SCO_Data_Decisao__c').getDescribe().isAccessible();
      try {
        Database.update(new Opportunity(Id = o.Id, SCO_Licitacao__c = true), AccessLevel.USER_MODE);
      } catch (Exception e) {
        erroLicitacao = e.getMessage();
      }
      try {
        Database.update(
          new Opportunity(Id = o.Id, SCO_Data_Decisao__c = Date.today()),
          AccessLevel.USER_MODE
        );
      } catch (Exception e) {
        erroDecisao = e.getMessage();
      }
    }
    Test.stopTest();

    Assert.isTrue(licitacaoEditavel, 'Licitação editável pelo Executivo (describe).');
    Assert.isTrue(decisaoLegivel, 'Data da decisão legível pelo Executivo.');
    Assert.isFalse(decisaoEditavel, 'Data da decisão somente leitura (describe).');
    Assert.isNull(erroLicitacao, 'O Executivo edita Licitação em USER_MODE: ' + erroLicitacao);
    Assert.isNotNull(erroDecisao, 'O Executivo não edita a Data da decisão em USER_MODE.');
    Opportunity depois = recarregar(o.Id);
    Assert.isTrue(depois.SCO_Licitacao__c);
    Assert.isNull(depois.SCO_Data_Decisao__c);
  }
}
