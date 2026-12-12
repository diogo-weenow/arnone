/**
 * Importação de leads — testes do processamento (batch).
 *
 * SOL: OVERWRITE, FILL_BLANK e célula vazia (9), criação com distribuição e
 * Task "1ª Ligação" (12), reprocessamento idempotente (15), OwnerId mapeado (16),
 * FLS efetiva sem Website (17) e 200 criações (18). STE: campos protegidos e
 * dono/RT intactos (22) e perfil que não cria (20). REGRA_ATRIBUICAO com perfil
 * ESG injetado (24).
 */
@IsTest
private class ImportacaoLeadsBatchTest {
  @TestSetup
  static void semear() {
    ImportacaoLeadsTestFactory.atribuirPs(
      UserInfo.getUserId(),
      new List<String>{
        ImportacaoLeadsTestFactory.PS_BASE,
        ImportacaoLeadsTestFactory.PS_SOL,
        ImportacaoLeadsTestFactory.PS_STE
      }
    );
    ImportacaoLeadsTestFactory.semearSingleton();
  }

  private static void rodar(Id loteId, Integer escopo) {
    Test.startTest();
    Database.executeBatch(new ImportacaoLeadsBatch(loteId), escopo);
    Test.stopTest();
  }

  private static Importacao_Linha__c linha(Id loteId) {
    return [
      SELECT Resultado_Processamento__c, Erro__c, Lead_Resultante__c, Acao__c
      FROM Importacao_Linha__c
      WHERE Lote__c = :loteId
      LIMIT 1
    ];
  }

  // ---------------------------------------------------------------- (9)

  @IsTest
  static void overwriteFillBlankECelulaVazia() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead a = ImportacaoLeadsTestFactory.novoLeadSOL('A', 'Emp A', ImportacaoLeadsTestFactory.CNPJ_A);
    Lead b = ImportacaoLeadsTestFactory.novoLeadSOL('B', 'Emp B', ImportacaoLeadsTestFactory.CNPJ_B);
    update new List<Lead>{
      new Lead(Id = a.Id, NumberOfEmployees = 100, Phone = '1111'),
      new Lead(Id = b.Id, NumberOfEmployees = 500, Phone = null, Website = 'antigo.com.br')
    };

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert new List<Importacao_Linha__c>{
      // OVERWRITE grava; FILL_BLANK não sobrescreve Phone preenchido.
      ImportacaoLeadsTestFactory.linhaAtualizar(
        lote.Id, 1, ImportacaoLeadsTestFactory.CNPJ_A,
        new Map<String, String>{ 'NumberOfEmployees' => '250', 'Phone' => '9999' },
        new List<Id>{ a.Id }
      ),
      // Célula vazia não apaga; FILL_BLANK preenche Phone vazio.
      ImportacaoLeadsTestFactory.linhaAtualizar(
        lote.Id, 2, ImportacaoLeadsTestFactory.CNPJ_B,
        new Map<String, String>{ 'NumberOfEmployees' => '', 'Website' => '', 'Phone' => '7777' },
        new List<Id>{ b.Id }
      )
    };

    rodar(lote.Id, 50);

    Lead ra = [SELECT NumberOfEmployees, Phone FROM Lead WHERE Id = :a.Id];
    Lead rb = [SELECT NumberOfEmployees, Phone, Website FROM Lead WHERE Id = :b.Id];
    Assert.areEqual(250, ra.NumberOfEmployees, 'OVERWRITE sobrescreve.');
    Assert.areEqual('1111', ra.Phone, 'FILL_BLANK não sobrescreve.');
    Assert.areEqual(500, rb.NumberOfEmployees, 'Célula vazia não apaga (OVERWRITE).');
    Assert.areEqual('antigo.com.br', rb.Website, 'Célula vazia não apaga (FILL_BLANK).');
    Assert.areEqual('7777', rb.Phone, 'FILL_BLANK preenche vazio.');
  }

  // ---------------------------------------------------------------- (12)

  @IsTest
  static void criarLeadSolDistribuidoComTarefa() {
    List<Id> vendedores = ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    String cnpj = ImportacaoLeadsTestFactory.CNPJ_ALFA;

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert ImportacaoLeadsTestFactory.linhaCriar(
      lote.Id, 1, cnpj, ImportacaoLeadsTestFactory.payloadCriar('1000')
    );

    rodar(lote.Id, 50);

    Lead criado = [
      SELECT
        Id,
        OwnerId,
        RecordType.DeveloperName,
        Unidade_Origem__c,
        CNPJ__c,
        CNPJ_Normalizado__c,
        NumberOfEmployees
      FROM Lead
      WHERE Id = :linha(lote.Id).Lead_Resultante__c
    ];
    Assert.areEqual('SOL', criado.RecordType.DeveloperName, 'RT SOL.');
    Assert.areEqual('SOL', criado.Unidade_Origem__c, 'Unidade SOL.');
    Assert.areEqual('12.ABC.345/01DE-35', criado.CNPJ__c, 'CNPJ formatado.');
    Assert.areEqual(cnpj, criado.CNPJ_Normalizado__c, 'CNPJ normalizado preenchido.');
    Assert.areEqual(1000, criado.NumberOfEmployees, 'Campo de criação aplicado.');
    Assert.isTrue(
      new Set<Id>(vendedores).contains(criado.OwnerId),
      'Dono é membro da fila de distribuição SOL.'
    );
    Assert.areEqual(
      1,
      [SELECT COUNT() FROM Task WHERE WhoId = :criado.Id AND Subject = '1ª Ligação'],
      'Task "1ª Ligação" criada.'
    );
    Importacao_Lote__c r = [SELECT Qtd_Criados__c, Status__c FROM Importacao_Lote__c WHERE Id = :lote.Id];
    Assert.areEqual(1, r.Qtd_Criados__c, 'Um criado.');
    Assert.areEqual('Concluído', r.Status__c, 'Lote concluído.');
  }

  // ---------------------------------------------------------------- (15)

  @IsTest
  static void reprocessarNaoDuplicaCriacao() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    String cnpj = ImportacaoLeadsTestFactory.CNPJ_A;
    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert ImportacaoLeadsTestFactory.linhaCriar(
      lote.Id, 1, cnpj, ImportacaoLeadsTestFactory.payloadCriar('500')
    );

    rodar(lote.Id, 50);
    Assert.areEqual(1, [SELECT COUNT() FROM Lead WHERE CNPJ_Normalizado__c = :cnpj], 'Um lead criado.');

    // Reprocessa todas as linhas do lote, inclusive as já processadas.
    ImportacaoLeadsBatch.processarEscopo(
      [
        SELECT Id, Chave_Normalizada__c, Payload_JSON__c, Acao__c, Leads_Alvo__c, Lead_Resultante__c
        FROM Importacao_Linha__c
        WHERE Lote__c = :lote.Id
      ],
      new ImportacaoLeadsBatch.Acumulador(),
      'SOL_Generico'
    );
    Assert.areEqual(1, [SELECT COUNT() FROM Lead WHERE CNPJ_Normalizado__c = :cnpj], 'Reprocessar não cria outro.');
  }

  // ---------------------------------------------------------------- (16)

  @IsTest
  static void ownerIdMapeadoEhIgnoradoERegistrado() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead a = ImportacaoLeadsTestFactory.novoLeadSOL('A', 'Emp A', ImportacaoLeadsTestFactory.CNPJ_A);
    Id donoAntes = [SELECT OwnerId FROM Lead WHERE Id = :a.Id].OwnerId;

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert ImportacaoLeadsTestFactory.linhaAtualizar(
      lote.Id, 1, ImportacaoLeadsTestFactory.CNPJ_A,
      new Map<String, String>{
        'OwnerId' => UserInfo.getUserId(),
        'NumberOfEmployees' => '42',
        'Company' => 'Coluna de criação',
        'LastName' => 'Coluna de criação'
      },
      new List<Id>{ a.Id }
    );
    rodar(lote.Id, 50);

    Lead r = [SELECT OwnerId, NumberOfEmployees FROM Lead WHERE Id = :a.Id];
    Assert.areEqual(donoAntes, r.OwnerId, 'OwnerId mapeado é ignorado.');
    Assert.areEqual(42, r.NumberOfEmployees, 'Os demais campos gravam.');
    Assert.isTrue(
      linha(lote.Id).Erro__c.contains('Campo protegido ignorado: OwnerId'),
      'O campo protegido é registrado na linha.'
    );
    Assert.isFalse(
      linha(lote.Id).Erro__c.contains('Company'),
      'Company/LastName (colunas de criação) não geram aviso na atualização.'
    );
  }

  // ---------------------------------------------------------------- (17)

  @IsTest
  static void semFlsEmWebsiteOsDemaisGravam() {
    User restrito = ImportacaoLeadsTestFactory.persona('fls', new List<String>());
    System.runAs(new User(Id = UserInfo.getUserId())) {
      PermissionSet ps = new PermissionSet(Name = 'Imp_FLS_Teste', Label = 'Imp FLS Teste');
      insert ps;
      insert new ObjectPermissions(
        ParentId = ps.Id,
        SobjectType = 'Lead',
        PermissionsRead = true,
        PermissionsEdit = true,
        PermissionsCreate = true
      );
      insert new List<FieldPermissions>{
        new FieldPermissions(ParentId = ps.Id, SobjectType = 'Lead', Field = 'Lead.Website', PermissionsRead = true, PermissionsEdit = false),
        new FieldPermissions(ParentId = ps.Id, SobjectType = 'Lead', Field = 'Lead.Phone', PermissionsRead = true, PermissionsEdit = true),
        new FieldPermissions(ParentId = ps.Id, SobjectType = 'Lead', Field = 'Lead.NumberOfEmployees', PermissionsRead = true, PermissionsEdit = true)
      };
      insert new PermissionSetAssignment(AssigneeId = restrito.Id, PermissionSetId = ps.Id);
    }

    Id leadId;
    System.runAs(restrito) {
      ImportacaoLeadsTestFactory.aplicarOverridesSol();
      // Lead sem RT SOL para isolar a FLS da distribuição.
      Lead l = new Lead(LastName = 'Alvo FLS', Company = 'Emp FLS');
      insert l;
      leadId = l.Id;
      Importacao_Lote__c lote = new Importacao_Lote__c(Status__c = 'Em preview', Perfil_Importacao__c = 'SOL_Generico');
      insert lote;
      Importacao_Linha__c li = ImportacaoLeadsTestFactory.linhaAtualizar(
        lote.Id, 1, ImportacaoLeadsTestFactory.CNPJ_A,
        new Map<String, String>{ 'Website' => 'novo.com.br', 'Phone' => '7777', 'NumberOfEmployees' => '9' },
        new List<Id>{ l.Id }
      );
      insert li;
      Test.startTest();
      ImportacaoLeadsBatch.processarEscopo(
        new List<Importacao_Linha__c>{ li },
        new ImportacaoLeadsBatch.Acumulador(),
        'SOL_Generico'
      );
      Test.stopTest();
    }

    Lead r = [SELECT Website, Phone, NumberOfEmployees FROM Lead WHERE Id = :leadId];
    Assert.isNull(r.Website, 'Sem FLS de edição, Website é barrado.');
    Assert.areEqual('7777', r.Phone, 'Phone grava.');
    Assert.areEqual(9, r.NumberOfEmployees, 'NumberOfEmployees grava.');
  }

  // ---------------------------------------------------------------- (18)

  @IsTest
  static void duzentasCriacoesSemEstourarLimite() {
    List<Id> vendedores = ImportacaoLeadsTestFactory.montarFila(3);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    List<Importacao_Linha__c> linhas = new List<Importacao_Linha__c>();
    Set<String> cnpjs = new Set<String>();
    for (Integer i = 0; i < 200; i++) {
      String cnpj = ImportacaoLeadsTestFactory.cnpjValido(203040500000L + i);
      cnpjs.add(cnpj);
      linhas.add(
        ImportacaoLeadsTestFactory.linhaCriar(lote.Id, i + 1, cnpj, ImportacaoLeadsTestFactory.payloadCriar('400'))
      );
    }
    insert linhas;

    // Em teste o batch roda um único execute(); scope 200 = bulk real.
    rodar(lote.Id, 200);

    Importacao_Lote__c r = [SELECT Qtd_Criados__c, Qtd_Erros__c FROM Importacao_Lote__c WHERE Id = :lote.Id];
    Assert.areEqual(200, r.Qtd_Criados__c, '200 leads criados.');
    Assert.areEqual(0, r.Qtd_Erros__c, 'Sem erros no bulk.');
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Lead WHERE CNPJ_Normalizado__c IN :cnpjs AND OwnerId IN :vendedores],
      'Os 200 distribuídos.'
    );
  }

  // ======================================================= CLICKUP-12673
  // Lead do Driva (B.U Soluções) nasce Aguardando_Enriquecimento na
  // Fila_Leads_SOL; o importador SOL_Generico libera (Pendente) quando casa o
  // CNPJ e o SOL_Distribuir_Lead distribui pelo SOLDistribuicaoService.

  private static final String AGUARDANDO = SOLDistribuicaoService.STATUS_AGUARDANDO_ENRIQUECIMENTO;

  /** Payload só com as colunas de criação: nenhum campo mapeado muda. */
  private static Map<String, String> payloadSemCampoNovo() {
    return new Map<String, String>{
      'Company' => 'Empresa Enriquecida',
      'LastName' => 'Contato Enriquecido'
    };
  }

  private static List<Lead> leadsDriva(Integer qtd, Long baseCnpj) {
    List<Lead> ls = new List<Lead>();
    String status = ImportacaoLeadsTestFactory.statusPadrao();
    for (Integer i = 0; i < qtd; i++) {
      ls.add(
        new Lead(
          LastName = 'Driva ' + i,
          Company = 'Empresa Driva ' + i,
          CNPJ__c = ImportacaoLeadsTestFactory.cnpjValido(baseCnpj + i),
          BUEscolhida__c = 'Soluções',
          NomeLista_Driva__c = 'Lista Teste CLICKUP-12673',
          Status = status
        )
      );
    }
    insert ls;
    return [
      SELECT Id, OwnerId, CNPJ_Normalizado__c, SOL_Status_Distribuicao__c
      FROM Lead
      WHERE Id IN :ls
      ORDER BY CreatedDate ASC, Id ASC
    ];
  }

  private static Importacao_Linha__c linhaDe(Id loteId, Integer num, Lead l, Map<String, String> valores) {
    return ImportacaoLeadsTestFactory.linhaAtualizar(
      loteId,
      num,
      l.CNPJ_Normalizado__c,
      valores,
      new List<Id>{ l.Id }
    );
  }

  private static List<Importacao_Linha__c> linhasPendentes(Id loteId) {
    return [
      SELECT
        Id,
        Numero_Linha__c,
        Chave_Original__c,
        Chave_Normalizada__c,
        Payload_JSON__c,
        Resultado_Match__c,
        Acao__c,
        Leads_Alvo__c,
        Lead_Resultante__c
      FROM Importacao_Linha__c
      WHERE Lote__c = :loteId AND Resultado_Processamento__c = NULL
    ];
  }

  private static Lead lerDistribuicao(Id leadId) {
    return [
      SELECT Id, OwnerId, SOL_Status_Distribuicao__c, NumberOfEmployees
      FROM Lead
      WHERE Id = :leadId
    ];
  }

  private static Integer tarefas(Set<Id> ids) {
    return [SELECT COUNT() FROM Task WHERE WhoId IN :ids AND Subject = '1ª Ligação'];
  }

  private static Id filaSol() {
    return [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'Fila_Leads_SOL'].Id;
  }

  // T14. Casou o CNPJ de um aguardando sem campo novo -> Pendente -> distribuído.
  @IsTest
  static void t14LiberaAguardandoSemCampoNovoEDistribui() {
    List<Id> vendedores = ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead l = leadsDriva(1, 126730000000L)[0];
    Assert.areEqual(AGUARDANDO, l.SOL_Status_Distribuicao__c, 'Pré-condição: aguardando.');
    Assert.areEqual(filaSol(), l.OwnerId, 'Pré-condição: na Fila_Leads_SOL.');

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert linhaDe(lote.Id, 1, l, payloadSemCampoNovo());

    rodar(lote.Id, 50);

    Lead d = lerDistribuicao(l.Id);
    Assert.areEqual('Distribuido', d.SOL_Status_Distribuicao__c, 'T14: distribuído após o casamento.');
    Assert.isTrue(new Set<Id>(vendedores).contains(d.OwnerId), 'T14: dono é vendedor do rodízio.');
    Assert.areEqual(1, tarefas(new Set<Id>{ l.Id }), 'T14: uma Task "1ª Ligação".');
    SOL_Distribuicao_Estado__c e = [SELECT Total_Distribuido__c, Ultimo_Usuario__c FROM SOL_Distribuicao_Estado__c WHERE Chave__c = 'SOL'];
    Assert.areEqual(1, e.Total_Distribuido__c, 'T14: ponteiro +1.');
    Assert.areEqual(d.OwnerId, e.Ultimo_Usuario__c, 'T14: ponteiro no vendedor que recebeu.');
    Assert.areEqual('Atualizado: 1 Lead(s)', linha(lote.Id).Resultado_Processamento__c, 'T14: linha atualizada.');
  }

  // T14b. Operador SEM edição do status (só a automação grava) também libera.
  @IsTest
  static void t14bOperadorSemFlsDoStatusTambemLibera() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead l = leadsDriva(1, 126731000000L)[0];
    User op = ImportacaoLeadsTestFactory.persona(
      'drv12673',
      new List<String>{ ImportacaoLeadsTestFactory.PS_BASE, ImportacaoLeadsTestFactory.PS_SOL }
    );
    insert new LeadShare(LeadId = l.Id, UserOrGroupId = op.Id, LeadAccessLevel = 'Edit');

    Boolean podeEditarStatus;
    System.runAs(op) {
      podeEditarStatus = Schema.SObjectType.Lead.fields.SOL_Status_Distribuicao__c.isUpdateable();
      Importacao_Lote__c lote = new Importacao_Lote__c(Status__c = 'Em preview', Perfil_Importacao__c = 'SOL_Generico');
      insert lote;
      Importacao_Linha__c li = linhaDe(lote.Id, 1, l, payloadSemCampoNovo());
      insert li;
      Test.startTest();
      ImportacaoLeadsBatch.processarEscopo(
        new List<Importacao_Linha__c>{ li },
        new ImportacaoLeadsBatch.Acumulador(),
        'SOL_Generico'
      );
      Test.stopTest();
    }

    Assert.isFalse(podeEditarStatus, 'Pré-condição: operador sem edição do status.');
    Assert.areEqual(
      'Distribuido',
      lerDistribuicao(l.Id).SOL_Status_Distribuicao__c,
      'T14b: a liberação é regra do sistema, não depende da FLS do operador.'
    );
  }

  // T15. Reimportação do mesmo CNPJ: sem Task nova, dono inalterado.
  @IsTest
  static void t15ReimportacaoNaoRedistribui() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead l = leadsDriva(1, 126732000000L)[0];

    Importacao_Lote__c lote1 = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert linhaDe(lote1.Id, 1, l, payloadSemCampoNovo());
    Importacao_Lote__c lote2 = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert linhaDe(lote2.Id, 1, l, new Map<String, String>{ 'NumberOfEmployees' => '321' });

    Test.startTest();
    ImportacaoLeadsBatch.processarEscopo(linhasPendentes(lote1.Id), new ImportacaoLeadsBatch.Acumulador(), 'SOL_Generico');
    Lead aposPrimeira = lerDistribuicao(l.Id);
    ImportacaoLeadsBatch.processarEscopo(linhasPendentes(lote2.Id), new ImportacaoLeadsBatch.Acumulador(), 'SOL_Generico');
    Test.stopTest();

    Lead d = lerDistribuicao(l.Id);
    Assert.areEqual('Distribuido', aposPrimeira.SOL_Status_Distribuicao__c, 'T15: 1ª importação distribui.');
    Assert.areEqual(aposPrimeira.OwnerId, d.OwnerId, 'T15: reimportação não troca o dono.');
    Assert.areEqual(321, d.NumberOfEmployees, 'T15: reimportação ainda enriquece.');
    Assert.areEqual(1, tarefas(new Set<Id>{ l.Id }), 'T15: sem Task nova.');
  }

  // T16. Casou um SOL já Distribuido: nada de distribuição muda.
  @IsTest
  static void t16SolJaDistribuidoInalterado() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    Lead l = ImportacaoLeadsTestFactory.novoLeadSOL('Ja Dist', 'Emp Ja Dist', ImportacaoLeadsTestFactory.CNPJ_A);
    Lead antes = lerDistribuicao(l.Id);
    Assert.areEqual('Distribuido', antes.SOL_Status_Distribuicao__c, 'Pré-condição: já distribuído.');
    Lead comCnpj = [SELECT Id, CNPJ_Normalizado__c FROM Lead WHERE Id = :l.Id];

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert linhaDe(lote.Id, 1, comCnpj, payloadSemCampoNovo());

    rodar(lote.Id, 50);

    Lead d = lerDistribuicao(l.Id);
    Assert.areEqual('Distribuido', d.SOL_Status_Distribuicao__c, 'T16: status inalterado.');
    Assert.areEqual(antes.OwnerId, d.OwnerId, 'T16: dono inalterado.');
    Assert.areEqual(1, tarefas(new Set<Id>{ l.Id }), 'T16: sem Task nova.');
    Assert.areEqual('Sem alteração', linha(lote.Id).Resultado_Processamento__c, 'T16: linha sem alteração.');
  }

  // T17. 200 leads do Driva aguardando -> importação -> 200 distribuídos, balanceado.
  @IsTest
  static void t17DuzentosAguardandoDistribuidosBalanceados() {
    List<Id> vendedores = ImportacaoLeadsTestFactory.montarFila(3);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    List<Lead> ls = leadsDriva(200, 126733000000L);
    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    List<Importacao_Linha__c> linhas = new List<Importacao_Linha__c>();
    for (Integer i = 0; i < ls.size(); i++) {
      Assert.areEqual(AGUARDANDO, ls[i].SOL_Status_Distribuicao__c, 'Pré-condição: aguardando.');
      linhas.add(linhaDe(lote.Id, i + 1, ls[i], payloadSemCampoNovo()));
    }
    insert linhas;

    // Em teste o batch roda um único execute(); scope 200 = bulk real.
    rodar(lote.Id, 200);

    Set<Id> ids = new Map<Id, Lead>(ls).keySet();
    Map<Id, Integer> porVendedor = new Map<Id, Integer>();
    for (AggregateResult ar : [
      SELECT OwnerId dono, COUNT(Id) qtd
      FROM Lead
      WHERE Id IN :ids AND SOL_Status_Distribuicao__c = 'Distribuido'
      GROUP BY OwnerId
    ]) {
      porVendedor.put((Id) ar.get('dono'), (Integer) ar.get('qtd'));
    }
    Integer total = 0;
    for (Id v : vendedores) {
      Integer q = porVendedor.containsKey(v) ? porVendedor.get(v) : 0;
      Assert.isTrue(q == 66 || q == 67, 'T17: rodízio balanceado (66/67), vendedor com ' + q);
      total += q;
    }
    Assert.areEqual(200, total, 'T17: os 200 distribuídos entre os vendedores.');
    Assert.areEqual(200, tarefas(ids), 'T17: uma Task por lead.');
    Importacao_Lote__c r = [SELECT Qtd_Atualizados__c, Qtd_Erros__c FROM Importacao_Lote__c WHERE Id = :lote.Id];
    Assert.areEqual(200, r.Qtd_Atualizados__c, 'T17: 200 linhas atualizadas.');
    Assert.areEqual(0, r.Qtd_Erros__c, 'T17: sem erros.');
  }

  // T18. Opt-out e negócio perdido aguardando: liberados, mas não distribuídos.
  @IsTest
  static void t18OptOutEPerdidoNaoSaoDistribuidos() {
    ImportacaoLeadsTestFactory.montarFila(2);
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    List<Lead> ls = leadsDriva(2, 126734000000L);
    update new List<Lead>{
      new Lead(
        Id = ls[0].Id,
        Status = 'Desqualificado',
        SOL_Motivo_Desqualificacao__c = 'Opt-out',
        SOL_Opt_Out__c = true
      ),
      new Lead(
        Id = ls[1].Id,
        Status = 'Desqualificado',
        SOL_Motivo_Desqualificacao__c = SOLNegocioPerdidoService.MOTIVO_DESQUALIFICACAO_PERDA,
        SOL_Opt_Out__c = false
      )
    };
    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert new List<Importacao_Linha__c>{
      linhaDe(lote.Id, 1, ls[0], payloadSemCampoNovo()),
      linhaDe(lote.Id, 2, ls[1], payloadSemCampoNovo())
    };

    rodar(lote.Id, 50);

    Id fila = filaSol();
    for (Lead l : ls) {
      Lead d = lerDistribuicao(l.Id);
      Assert.areNotEqual('Distribuido', d.SOL_Status_Distribuicao__c, 'T18: não distribuído.');
      Assert.areEqual(fila, d.OwnerId, 'T18: continua na Fila_Leads_SOL.');
    }
    Assert.areEqual(0, tarefas(new Map<Id, Lead>(ls).keySet()), 'T18: sem Task "1ª Ligação".');
  }

  // T19. Kill-switch desligado na liberação -> Fallback na Fila_Leads_SOL.
  @IsTest
  static void t19KillSwitchDesligadoVaiParaFallback() {
    ImportacaoLeadsTestFactory.aplicarOverridesSol();
    // Fila real: o fallback da distribuição é a Fila_Leads_SOL.
    SOLDistribuicaoService.queueDeveloperNameOverride = null;
    update new SOL_Distribuicao_Estado__c(
      Id = [SELECT Id FROM SOL_Distribuicao_Estado__c WHERE Chave__c = 'SOL'].Id,
      Ativo__c = false
    );
    Lead l = leadsDriva(1, 126735000000L)[0];
    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('SOL_Generico');
    insert linhaDe(lote.Id, 1, l, payloadSemCampoNovo());

    rodar(lote.Id, 50);

    Lead d = lerDistribuicao(l.Id);
    Assert.areEqual('Fallback', d.SOL_Status_Distribuicao__c, 'T19: kill-switch desligado -> Fallback.');
    Assert.areEqual(filaSol(), d.OwnerId, 'T19: fica na Fila_Leads_SOL.');
    Assert.areEqual(0, tarefas(new Set<Id>{ l.Id }), 'T19: sem Task.');
  }

  // ---------------------------------------------------------------- (22, 20)

  @IsTest
  static void steCamposProtegidosIgnoradosEDonoIntacto() {
    Lead ste = ImportacaoLeadsTestFactory.novoLeadCpf('STE', 'Ste Prot', ImportacaoLeadsTestFactory.CPF_A);
    Lead antes = [SELECT OwnerId, RecordTypeId, CPF__c, STE_MessagingSession_Id__c FROM Lead WHERE Id = :ste.Id];

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('STE_Atualizacao_CPF');
    insert new List<Importacao_Linha__c>{
      ImportacaoLeadsTestFactory.linhaAtualizar(
        lote.Id, 1, ImportacaoLeadsTestFactory.CPF_A,
        new Map<String, String>{
          'STE_Etapa_Bot__c' => 'Concluído',
          'STE_MessagingSession_Id__c' => '0Mwxx0000000001',
          'CPF__c' => '00000000000',
          'OwnerId' => UserInfo.getUserId(),
          'Email' => 'ste@arnone.invalid'
        },
        new List<Id>{ ste.Id }
      ),
      // Linha CRIAR forjada num perfil que não cria: nunca cria.
      ImportacaoLeadsTestFactory.linhaCriar(
        lote.Id, 2, ImportacaoLeadsTestFactory.CNPJ_B, ImportacaoLeadsTestFactory.payloadCriar('1')
      )
    };
    Integer leadsAntes = [SELECT COUNT() FROM Lead];

    rodar(lote.Id, 50);

    Lead r = [SELECT OwnerId, RecordTypeId, CPF__c, STE_MessagingSession_Id__c, Email FROM Lead WHERE Id = :ste.Id];
    Assert.areEqual(antes.OwnerId, r.OwnerId, 'Dono STE intacto.');
    Assert.areEqual(antes.RecordTypeId, r.RecordTypeId, 'RT STE intacto.');
    Assert.areEqual(antes.CPF__c, r.CPF__c, 'CPF__c protegido.');
    Assert.areEqual(antes.STE_MessagingSession_Id__c, r.STE_MessagingSession_Id__c, 'Sessão do bot protegida.');
    Assert.areEqual('ste@arnone.invalid', r.Email, 'Email (FILL_BLANK, vazio) gravado.');
    Assert.areEqual(leadsAntes, [SELECT COUNT() FROM Lead], 'Perfil STE nunca cria.');
    Importacao_Linha__c l1 = [SELECT Erro__c FROM Importacao_Linha__c WHERE Lote__c = :lote.Id AND Numero_Linha__c = 1];
    Assert.isTrue(l1.Erro__c.contains('STE_Etapa_Bot__c'), 'Etapa do bot registrada como protegida.');
    Assert.isTrue(l1.Erro__c.contains('STE_MessagingSession_Id__c'), 'Sessão registrada como protegida.');
    Assert.isTrue(l1.Erro__c.contains('CPF__c'), 'CPF registrado como protegido.');
    Importacao_Linha__c l2 = [SELECT Acao__c, Lead_Resultante__c FROM Importacao_Linha__c WHERE Lote__c = :lote.Id AND Numero_Linha__c = 2];
    Assert.areEqual('IGNORAR', l2.Acao__c, 'Linha CRIAR do STE vira IGNORAR.');
    Assert.isNull(l2.Lead_Resultante__c, 'Sem lead resultante.');
  }

  // ---------------------------------------------------------------- (24)

  @IsTest
  static void regraAtribuicaoComPerfilEsgInjetado() {
    ImportacaoLeadsTestFactory.injetarEsgAtivo();
    Id filaEsg = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'Fila_Leads_ESG' LIMIT 1].Id;

    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('ESG_Generico');
    insert ImportacaoLeadsTestFactory.linhaCriar(
      lote.Id, 1, ImportacaoLeadsTestFactory.CNPJ_A,
      new Map<String, String>{
        'Company' => 'Emp ESG Nova',
        'LastName' => 'Contato ESG',
        'Email' => 'esg@arnone.invalid'
      }
    );

    rodar(lote.Id, 50);

    Lead criado = [
      SELECT OwnerId, RecordType.DeveloperName, Unidade_Origem__c, Email
      FROM Lead
      WHERE Id = :linha(lote.Id).Lead_Resultante__c
    ];
    Assert.areEqual(filaEsg, criado.OwnerId, 'Dono pela regra de atribuição: Fila_Leads_ESG.');
    Assert.areEqual('ESG', criado.RecordType.DeveloperName, 'RT ESG.');
    Assert.areEqual('ESG', criado.Unidade_Origem__c, 'Unidade ESG.');
    Assert.areEqual('esg@arnone.invalid', criado.Email, 'Campo de criação da matriz ESG aplicado.');
  }

  @IsTest
  static void regraAtribuicaoInexistenteFalhaComMensagemClara() {
    ImportacaoLeadsTestFactory.injetarEsgAtivo();
    ImportacaoLeadsBatch.regraAtribuicaoNome = 'Regra_Que_Nao_Existe';
    Importacao_Lote__c lote = ImportacaoLeadsTestFactory.novoLote('ESG_Generico');
    insert ImportacaoLeadsTestFactory.linhaCriar(
      lote.Id, 1, ImportacaoLeadsTestFactory.CNPJ_B,
      new Map<String, String>{ 'Company' => 'Emp ESG', 'LastName' => 'Contato ESG' }
    );
    Integer leadsAntes = [SELECT COUNT() FROM Lead];

    rodar(lote.Id, 50);

    Importacao_Linha__c l = linha(lote.Id);
    Assert.areEqual('ERRO', l.Resultado_Processamento__c, 'Linha marcada com erro.');
    Assert.isTrue(l.Erro__c.contains('Regra_Que_Nao_Existe'), 'Mensagem cita a regra: ' + l.Erro__c);
    Assert.areEqual(leadsAntes, [SELECT COUNT() FROM Lead], 'Nenhum lead criado sem a regra.');
    Assert.areEqual(
      'Concluído com erros',
      [SELECT Status__c FROM Importacao_Lote__c WHERE Id = :lote.Id].Status__c,
      'Lote conclui com erros.'
    );
  }
}
