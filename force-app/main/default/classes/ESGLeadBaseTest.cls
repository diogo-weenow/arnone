/**
 * CLICKUP-12709 (US-03), 12714 (US-04), 12719 (US-09), 12720 (US-10),
 * 12722 (US-12) e a VR de SQL antecipada da 12721 (US-11) — Lead base da
 * ESG Academy (RT ESG). Classe só de teste: a fatia L1 não tem Apex de produção.
 *
 * Mecanismos sob teste (todos declarativos):
 *   - processo Captacao_ESG (Novo, Em nutrição, Qualificado_SQL, Desqualificado, Convertido);
 *   - VRs ESG_* de Lead (e-mail, desqualificação, sinal de intenção, curso ativo, SQL);
 *   - filtro de lookup obrigatório de ESG_Curso_Interesse__c (Product2.Unidade__c = ESG);
 *   - Flow before-save ESG_Lead_BeforeSave_Marcos (data da desqualificação);
 *   - FLS dos campos ESG_* no PS_ESG_Comercial.
 *
 * Personas (criadas aqui, papéis/PS/PSG por DeveloperName, como no AcessoPorBUTest):
 *   VEND_ESG  Standard User + Comercial_ESG + PS_ESG_Comercial + PS_Cargo_Vendedor
 *   VEND_ESG2 igual ao VEND_ESG (dono "outro" para o isolamento entre vendedores)
 *   DIR_ESG   Standard User + Diretoria_ESG + PS_ESG_Comercial + PS_Cargo_Gestor
 *   MKT       Marketing User + Diretoria_Grupo + PSG_Diretor_Global
 *   VEND_SOL  Standard User + Comercial_SOL + PS_SOL_Comercial + PS_Cargo_Vendedor
 *
 * LIMITE MEDIDO (AcessoPorBUTest): regra de compartilhamento por critério não é
 * calculada em teste Apex. Aqui ficam hierarquia de papéis, View All do PSG e
 * negativos; o positivo da regra Lead_ESG_BU é provado no E2E da org.
 */
@IsTest
private class ESGLeadBaseTest {
  private static final String PREFIXO = 'ESGL1';
  private static final String MSG_EMAIL = 'Informe o e-mail do interessado. Lead da ESG Academy sem e-mail não é salvo.';
  private static final String MSG_MOTIVO = 'Informe o motivo da desqualificação.';
  private static final String MSG_OBS = 'Com o motivo "Outro", descreva a desqualificação na observação.';
  private static final String MSG_REABRIR = 'Para tirar o Lead de Desqualificado, limpe o motivo e a observação.';
  private static final String MSG_DETALHE = 'Com o sinal "Outro", descreva o sinal de intenção no detalhe.';
  private static final String MSG_INATIVO = 'Este curso está inativo no catálogo.';
  private static final String MSG_SQL = 'Para qualificar (SQL), informe o curso do catálogo e o sinal de intenção de compra.';
  private static final String MSG_FILTRO = 'Escolha um curso do catálogo da ESG Academy.';

  private static final List<String> CAMPOS_EDITAVEIS = new List<String>{
    'ESG_Curso_Interesse__c',
    'ESG_Sinal_Intencao__c',
    'ESG_Sinal_Intencao_Detalhe__c',
    'ESG_Motivo_Desqualificacao__c',
    'ESG_Observacao_Desqualificacao__c'
  };

  // ============================================================ semeadura

  @TestSetup
  static void semear() {
    List<User> usuarios = new List<User>{
      novoUsuario('vesg', 'Comercial_ESG', 'Standard User'),
      novoUsuario('vesg2', 'Comercial_ESG', 'Standard User'),
      novoUsuario('desg', 'Diretoria_ESG', 'Standard User'),
      novoUsuario('mkt', 'Diretoria_Grupo', 'Marketing User'),
      novoUsuario('vsol', 'Comercial_SOL', 'Standard User')
    };
    insert usuarios;
    Map<String, Id> ids = new Map<String, Id>();
    for (User u : usuarios) {
      ids.put(u.LastName.removeStart('L1 '), u.Id);
    }

    Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
      'vesg' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
      'vesg2' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
      'desg' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
      'vsol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' }
    };
    Set<String> nomesPs = new Set<String>();
    for (List<String> l : psPorUsuario.values()) {
      nomesPs.addAll(l);
    }
    Map<String, Id> psIds = new Map<String, Id>();
    for (PermissionSet p : [SELECT Id, Name FROM PermissionSet WHERE Name IN :nomesPs]) {
      psIds.put(p.Name, p.Id);
    }
    Assert.areEqual(nomesPs.size(), psIds.size(), 'Todos os PS das personas precisam existir: ' + nomesPs);
    List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
    for (String apelido : psPorUsuario.keySet()) {
      for (String nome : psPorUsuario.get(apelido)) {
        psas.add(new PermissionSetAssignment(AssigneeId = ids.get(apelido), PermissionSetId = psIds.get(nome)));
      }
    }
    Id psgGlobalId = [SELECT Id FROM PermissionSetGroup WHERE DeveloperName = 'PSG_Diretor_Global'].Id;
    // Deploy que altera PS do grupo deixa o PSG fora de "Updated" no teste.
    Test.calculatePermissionSetGroup(psgGlobalId);
    psas.add(new PermissionSetAssignment(AssigneeId = ids.get('mkt'), PermissionSetGroupId = psgGlobalId));
    insert psas;

    // Catálogo: produto ESG ativo, ESG inativo e SOL ativo (Product2 é metadado
    // de outra fatia; aqui só registros de teste).
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert as system new List<Product2>{
        new Product2(Name = PREFIXO + ' Curso ESG Ativo', IsActive = true, Unidade__c = 'ESG'),
        new Product2(Name = PREFIXO + ' Curso ESG Inativo', IsActive = false, Unidade__c = 'ESG'),
        new Product2(Name = PREFIXO + ' Produto SOL', IsActive = true, Unidade__c = 'SOL')
      };
    }
  }

  // ============================================================ helpers

  private static User novoUsuario(String apelido, String papel, String perfil) {
    Profile p = [SELECT Id FROM Profile WHERE Name = :perfil LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'ESG',
      LastName = 'L1 ' + apelido,
      CommunityNickname = ('esgl1' + apelido + unico).left(40),
      Alias = ('el1' + apelido).left(8),
      Email = 'esgl1.' + apelido + '@arnone.invalid',
      Username = 'esgl1.' + apelido + unico + '@arnone.esgl1.test.invalid',
      ProfileId = p.Id,
      UserRoleId = role.Id,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  private static User usuario(String apelido) {
    return [SELECT Id FROM User WHERE LastName = :('L1 ' + apelido) AND FirstName = 'ESG' LIMIT 1];
  }

  private static Id rtLead(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static Id produto(String sufixo) {
    return [SELECT Id FROM Product2 WHERE Name = :(PREFIXO + ' ' + sufixo) LIMIT 1].Id;
  }

  private static Lead novoLeadEsg(String nome, Id dono) {
    return new Lead(
      RecordTypeId = rtLead('ESG'),
      LastName = PREFIXO + ' ' + nome,
      Company = PREFIXO + ' ' + nome,
      Email = ('esgl1.' + nome.replaceAll('[^A-Za-z0-9]', '') + '@exemplo.invalid').toLowerCase(),
      OwnerId = dono
    );
  }

  /** Cria um Lead ESG como o dono (System.runAs), sem telefone e sem CPF. */
  private static Lead criarComo(User u, String nome) {
    Lead l = novoLeadEsg(nome, u.Id);
    System.runAs(u) {
      insert l;
    }
    return l;
  }

  private static Lead ler(Id leadId) {
    return [
      SELECT Id, Status, OwnerId, Rating, Email, LeadSource, RecordType.DeveloperName,
        ESG_Curso_Interesse__c, ESG_Sinal_Intencao__c, ESG_Sinal_Intencao_Detalhe__c,
        ESG_Motivo_Desqualificacao__c, ESG_Observacao_Desqualificacao__c, ESG_Data_Desqualificacao__c,
        ESG_Distribuicao__c
      FROM Lead
      WHERE Id = :leadId
      WITH SYSTEM_MODE
    ];
  }

  /** Tenta atualizar como o usuário; devolve a mensagem de erro ou null. */
  private static String erroAoAtualizar(User u, Lead l) {
    String erro;
    System.runAs(u) {
      try {
        update l;
      } catch (DmlException e) {
        erro = e.getMessage();
      }
    }
    return erro;
  }

  private static String erroAoInserir(User u, Lead l) {
    String erro;
    System.runAs(u) {
      try {
        insert l;
      } catch (DmlException e) {
        erro = e.getMessage();
      }
    }
    return erro;
  }

  private static void assertErro(String erro, String esperado, String cenario) {
    Assert.isNotNull(erro, cenario + ': o save deveria ser barrado.');
    // A plataforma devolve a mensagem da VR com entidades HTML (&quot;).
    erro = erro.unescapeHtml4();
    Assert.isTrue(erro.contains(esperado), cenario + ': mensagem esperada "' + esperado + '". Recebida: ' + erro);
  }

  // ============================================================ T1/T2 entrada

  @IsTest
  static void t1VendedorEMarketingCriamLeadComEmailSemTelefoneNemCpf() {
    User vend = usuario('vesg');
    User mkt = usuario('mkt');
    Lead doVendedor = novoLeadEsg('T1 Vendedor', vend.Id);
    Lead doMarketing = novoLeadEsg('T1 Marketing', mkt.Id);

    Test.startTest();
    System.runAs(vend) {
      Database.insert(doVendedor, AccessLevel.USER_MODE);
    }
    System.runAs(mkt) {
      Database.insert(doMarketing, AccessLevel.USER_MODE);
    }
    Test.stopTest();

    for (Id leadId : new List<Id>{ doVendedor.Id, doMarketing.Id }) {
      Lead l = [SELECT Status, RecordType.DeveloperName, Phone, CPF__c FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE];
      Assert.areEqual('Novo', l.Status, 'T1: Lead ESG nasce em Novo (default do Captacao_ESG).');
      Assert.areEqual('ESG', l.RecordType.DeveloperName, 'T1: RT ESG.');
      Assert.isNull(l.Phone, 'T1: telefone é opcional.');
      Assert.isNull(l.CPF__c, 'T1: CPF é opcional.');
    }
  }

  @IsTest
  static void t2LeadSemEmailEBarradoUnitarioEEmLote() {
    User vend = usuario('vesg');
    User mkt = usuario('mkt');
    Lead semEmailVend = novoLeadEsg('T2 Vendedor', vend.Id);
    semEmailVend.Email = null;
    Lead semEmailMkt = novoLeadEsg('T2 Marketing', mkt.Id);
    semEmailMkt.Email = null;

    List<Lead> loteSemEmail = new List<Lead>();
    List<Lead> loteComEmail = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      Lead sem = novoLeadEsg('T2 Lote Sem ' + i, vend.Id);
      sem.Email = null;
      loteSemEmail.add(sem);
      loteComEmail.add(novoLeadEsg('T2 Lote Com ' + i, vend.Id));
    }

    Test.startTest();
    String erroVend = erroAoInserir(vend, semEmailVend);
    String erroMkt = erroAoInserir(mkt, semEmailMkt);
    String erroLote;
    System.runAs(vend) {
      try {
        insert loteSemEmail;
      } catch (DmlException e) {
        erroLote = e.getMessage();
      }
      insert loteComEmail;
    }
    Test.stopTest();

    assertErro(erroVend, MSG_EMAIL, 'T2 vendedor');
    assertErro(erroMkt, MSG_EMAIL, 'T2 marketing');
    assertErro(erroLote, MSG_EMAIL, 'T2 lote de 200 sem e-mail');
    Assert.areEqual(
      0,
      [SELECT COUNT() FROM Lead WHERE LastName LIKE :(PREFIXO + ' T2 Lote Sem%') OR LastName IN ('ESGL1 T2 Vendedor', 'ESGL1 T2 Marketing') WITH SYSTEM_MODE],
      'T2: nenhum Lead ESG sem e-mail pode ser criado.'
    );
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Lead WHERE LastName LIKE :(PREFIXO + ' T2 Lote Com%') AND Status = 'Novo' WITH SYSTEM_MODE],
      'T2: o lote de 200 com e-mail é salvo em Novo.'
    );
  }

  // ============================================================ T3/T7 nutrição e temperatura

  @IsTest
  static void t3MarketingLevaParaEmNutricaoSemMotivoEDonoNaoMuda() {
    User vend = usuario('vesg');
    User mkt = usuario('mkt');
    Lead l = criarComo(vend, 'T3');

    Test.startTest();
    String erroNutricao = erroAoAtualizar(mkt, new Lead(Id = l.Id, Status = 'Em nutrição'));
    String erroFria = erroAoAtualizar(mkt, new Lead(Id = l.Id, Rating = 'Cold'));
    Test.stopTest();

    Assert.isNull(erroNutricao, 'T3: Em nutrição não exige motivo. Erro: ' + erroNutricao);
    Assert.isNull(erroFria, 'T3: temperatura Fria salva. Erro: ' + erroFria);
    Lead depois = ler(l.Id);
    Assert.areEqual('Em nutrição', depois.Status, 'T3: Rating Cold não muda o Status (US-10 CA02).');
    Assert.areEqual('Cold', depois.Rating, 'T3: temperatura Fria gravada.');
    Assert.areEqual(vend.Id, depois.OwnerId, 'T3: nutrição não muda o dono nem encaminha ao vendedor.');
  }

  @IsTest
  static void t7VendedorGravaTemperaturaMornaSemEfeitoColateral() {
    User vend = usuario('vesg');
    Lead l = criarComo(vend, 'T7');
    Lead antes = ler(l.Id);

    Test.startTest();
    String erro = erroAoAtualizar(vend, new Lead(Id = l.Id, Rating = 'Warm'));
    Test.stopTest();

    Assert.isNull(erro, 'T7: Rating Warm salva. Erro: ' + erro);
    Lead depois = ler(l.Id);
    Assert.areEqual('Warm', depois.Rating, 'T7: Morna gravada.');
    Assert.areEqual(antes.Status, depois.Status, 'T7: Status inalterado.');
    Assert.areEqual(antes.OwnerId, depois.OwnerId, 'T7: dono inalterado.');
    Assert.areEqual(antes.Email, depois.Email, 'T7: e-mail inalterado.');
    Assert.areEqual(antes.LeadSource, depois.LeadSource, 'T7: origem inalterada (nenhuma automação de temperatura).');
    Assert.isNull(depois.ESG_Data_Desqualificacao__c, 'T7: nenhum marco gravado.');
  }

  // ============================================================ T4/T5/T6 desqualificação

  @IsTest
  static void t4DesqualificacaoExigeMotivoEOutroExigeObservacao() {
    User vend = usuario('vesg');
    Lead l = criarComo(vend, 'T4');

    Test.startTest();
    String semMotivo = erroAoAtualizar(vend, new Lead(Id = l.Id, Status = 'Desqualificado'));
    String comMotivo = erroAoAtualizar(
      vend,
      new Lead(Id = l.Id, Status = 'Desqualificado', ESG_Motivo_Desqualificacao__c = 'Sem_Interesse')
    );
    Datetime dataPrimeiraEntrada = ler(l.Id).ESG_Data_Desqualificacao__c;
    String outroSemObs = erroAoAtualizar(vend, new Lead(Id = l.Id, ESG_Motivo_Desqualificacao__c = 'Outro'));
    String outroComObs = erroAoAtualizar(
      vend,
      new Lead(Id = l.Id, ESG_Motivo_Desqualificacao__c = 'Outro', ESG_Observacao_Desqualificacao__c = 'Mudou de área.')
    );
    Test.stopTest();

    assertErro(semMotivo, MSG_MOTIVO, 'T4 sem motivo');
    Assert.isNull(comMotivo, 'T4: com motivo Sem interesse salva. Erro: ' + comMotivo);
    Assert.isNotNull(dataPrimeiraEntrada, 'T4: a entrada em Desqualificado grava a data.');
    assertErro(outroSemObs, MSG_OBS, 'T4 Outro sem observação');
    Assert.isNull(outroComObs, 'T4: Outro com observação salva. Erro: ' + outroComObs);
    Lead depois = ler(l.Id);
    Assert.areEqual('Desqualificado', depois.Status, 'T4: Lead desqualificado.');
    Assert.areEqual('Outro', depois.ESG_Motivo_Desqualificacao__c, 'T4: motivo Outro gravado.');
    Assert.areEqual(
      dataPrimeiraEntrada,
      depois.ESG_Data_Desqualificacao__c,
      'T4: trocar o motivo sem sair de Desqualificado não regrava a data.'
    );
    Assert.areEqual(vend.Id, depois.OwnerId, 'T4: dono inalterado.');
  }

  @IsTest
  static void t5MotivoSoEmDesqualificadoReaberturaENascerDesqualificado() {
    User vend = usuario('vesg');
    Lead l = criarComo(vend, 'T5');

    Test.startTest();
    String motivoEmNovo = erroAoAtualizar(vend, new Lead(Id = l.Id, ESG_Motivo_Desqualificacao__c = 'Sem_Orcamento'));
    String obsEmNovo = erroAoAtualizar(vend, new Lead(Id = l.Id, ESG_Observacao_Desqualificacao__c = 'Só observação.'));
    String desqualifica = erroAoAtualizar(
      vend,
      new Lead(
        Id = l.Id,
        Status = 'Desqualificado',
        ESG_Motivo_Desqualificacao__c = 'Outro',
        ESG_Observacao_Desqualificacao__c = 'Sem turma na cidade.'
      )
    );
    String reabreComMotivo = erroAoAtualizar(vend, new Lead(Id = l.Id, Status = 'Em nutrição'));
    String reabreLimpo = erroAoAtualizar(
      vend,
      new Lead(Id = l.Id, Status = 'Em nutrição', ESG_Motivo_Desqualificacao__c = null, ESG_Observacao_Desqualificacao__c = null)
    );

    Lead nasceDesq = novoLeadEsg('T5 Nasce Desqualificado', vend.Id);
    nasceDesq.Status = 'Desqualificado';
    nasceDesq.ESG_Motivo_Desqualificacao__c = 'Duplicado';
    String erroNasce = erroAoInserir(vend, nasceDesq);
    Test.stopTest();

    assertErro(motivoEmNovo, MSG_REABRIR, 'T5 motivo em Novo');
    assertErro(obsEmNovo, MSG_REABRIR, 'T5 observação em Novo');
    Assert.isNull(desqualifica, 'T5: desqualificação completa salva. Erro: ' + desqualifica);
    assertErro(reabreComMotivo, MSG_REABRIR, 'T5 reabrir sem limpar o motivo');
    Assert.isNull(reabreLimpo, 'T5: reabrir limpando motivo e observação salva. Erro: ' + reabreLimpo);
    Lead reaberto = ler(l.Id);
    Assert.areEqual('Em nutrição', reaberto.Status, 'T5: Lead reaberto em Em nutrição.');
    Assert.isNull(reaberto.ESG_Data_Desqualificacao__c, 'T5: sair de Desqualificado limpa a data.');

    Assert.isNull(erroNasce, 'T5: nascer Desqualificado com motivo salva. Erro: ' + erroNasce);
    Assert.isNotNull(ler(nasceDesq.Id).ESG_Data_Desqualificacao__c, 'T5: nascer Desqualificado grava a data.');
  }

  @IsTest
  static void t6DuzentosLeadsDesqualificadosGravamDuzentasDatas() {
    User vend = usuario('vesg');
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      leads.add(novoLeadEsg('T6 Lote ' + i, vend.Id));
    }
    System.runAs(vend) {
      insert leads;
    }
    for (Lead l : leads) {
      l.Status = 'Desqualificado';
      l.ESG_Motivo_Desqualificacao__c = 'Sem_Interesse';
    }

    Test.startTest();
    System.runAs(vend) {
      update leads;
    }
    Test.stopTest();

    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Lead WHERE Id IN :leads AND Status = 'Desqualificado' AND ESG_Data_Desqualificacao__c != NULL WITH SYSTEM_MODE],
      'T6: o Flow before-save grava a data nos 200 Leads do lote.'
    );
  }

  // ============================================================ T8/T9 SQL e curso

  @IsTest
  static void t8QualificadoSqlExigeCursoESinal() {
    User vend = usuario('vesg');
    Lead l = criarComo(vend, 'T8');
    Id curso = produto('Curso ESG Ativo');

    Test.startTest();
    String semNada = erroAoAtualizar(vend, new Lead(Id = l.Id, Status = 'Qualificado_SQL'));
    String semSinal = erroAoAtualizar(vend, new Lead(Id = l.Id, Status = 'Qualificado_SQL', ESG_Curso_Interesse__c = curso));
    String semCurso = erroAoAtualizar(
      vend,
      new Lead(Id = l.Id, Status = 'Qualificado_SQL', ESG_Sinal_Intencao__c = 'Pediu_Link_Pagamento')
    );
    String outroSemDetalhe = erroAoAtualizar(
      vend,
      new Lead(Id = l.Id, Status = 'Qualificado_SQL', ESG_Curso_Interesse__c = curso, ESG_Sinal_Intencao__c = 'Outro')
    );
    String completo = erroAoAtualizar(
      vend,
      new Lead(
        Id = l.Id,
        Status = 'Qualificado_SQL',
        ESG_Curso_Interesse__c = curso,
        ESG_Sinal_Intencao__c = 'Pediu_Link_Pagamento'
      )
    );
    Test.stopTest();

    assertErro(semNada, MSG_SQL, 'T8 sem curso e sem sinal');
    assertErro(semSinal, MSG_SQL, 'T8 sem sinal');
    assertErro(semCurso, MSG_SQL, 'T8 sem curso');
    assertErro(outroSemDetalhe, MSG_DETALHE, 'T8 sinal Outro sem detalhe');
    Assert.isNull(completo, 'T8: SQL com curso e sinal salva. Erro: ' + completo);
    Lead depois = ler(l.Id);
    Assert.areEqual('Qualificado_SQL', depois.Status, 'T8: Lead em Qualificado (SQL).');
    // CLICKUP-12721 (L3, decisão 3): todo SQL novo passa pela distribuição; o dono pode mudar.
    Assert.isNotNull(depois.ESG_Distribuicao__c, 'T8: o SQL passa pela distribuição da L3 (preservação, rodízio ou contingência).');
  }

  @IsTest
  static void t9CursoSoDoCatalogoEsgEAtivoNaEscolha() {
    User vend = usuario('vesg');
    Lead l = criarComo(vend, 'T9');
    Id cursoAtivo = produto('Curso ESG Ativo');

    Test.startTest();
    String produtoSol = erroAoAtualizar(vend, new Lead(Id = l.Id, ESG_Curso_Interesse__c = produto('Produto SOL')));
    String esgInativo = erroAoAtualizar(vend, new Lead(Id = l.Id, ESG_Curso_Interesse__c = produto('Curso ESG Inativo')));
    String esgAtivo = erroAoAtualizar(vend, new Lead(Id = l.Id, ESG_Curso_Interesse__c = cursoAtivo));
    // O catálogo desativa o curso depois; editar outro campo do Lead não trava.
    update as system new Product2(Id = cursoAtivo, IsActive = false);
    String outroCampo = erroAoAtualizar(vend, new Lead(Id = l.Id, Rating = 'Hot'));
    Test.stopTest();

    assertErro(produtoSol, MSG_FILTRO, 'T9 produto SOL (filtro de lookup)');
    assertErro(esgInativo, MSG_INATIVO, 'T9 curso ESG inativo');
    Assert.isNull(esgAtivo, 'T9: curso ESG ativo salva. Erro: ' + esgAtivo);
    Assert.isNull(outroCampo, 'T9: curso desativado depois não trava a edição de outro campo. Erro: ' + outroCampo);
    Lead depois = ler(l.Id);
    Assert.areEqual(cursoAtivo, depois.ESG_Curso_Interesse__c, 'T9: o curso escolhido continua no Lead.');
    Assert.areEqual('Hot', depois.Rating, 'T9: a edição do outro campo foi gravada.');
  }

  // ============================================================ T10 FLS

  @IsTest
  static void t10FlsDosCamposEsgPorPersona() {
    Map<String, Lead> leadPorPersona = new Map<String, Lead>();
    for (String apelido : new List<String>{ 'vesg', 'desg', 'mkt' }) {
      leadPorPersona.put(apelido, criarComo(usuario(apelido), 'T10 ' + apelido));
    }
    Id curso = produto('Curso ESG Ativo');

    Test.startTest();
    for (String apelido : leadPorPersona.keySet()) {
      User u = usuario(apelido);
      Id leadId = leadPorPersona.get(apelido).Id;
      System.runAs(u) {
        Map<String, Schema.SObjectField> campos = Schema.SObjectType.Lead.fields.getMap();
        for (String c : CAMPOS_EDITAVEIS) {
          Schema.DescribeFieldResult d = campos.get(c).getDescribe();
          Assert.isTrue(d.isAccessible() && d.isUpdateable(), 'T10 ' + apelido + ': ' + c + ' deve ser legível e editável.');
        }
        Schema.DescribeFieldResult data = campos.get('ESG_Data_Desqualificacao__c').getDescribe();
        Assert.isTrue(data.isAccessible(), 'T10 ' + apelido + ': a data da desqualificação é legível.');
        Assert.isFalse(data.isUpdateable(), 'T10 ' + apelido + ': a data da desqualificação NÃO é editável.');
        Schema.DescribeFieldResult cru = campos.get('Curso_de_Interesse__c').getDescribe();
        Assert.isTrue(cru.isAccessible(), 'T10 ' + apelido + ': Curso_de_Interesse__c é legível.');
        Assert.isFalse(cru.isUpdateable(), 'T10 ' + apelido + ': Curso_de_Interesse__c é somente leitura.');

        // Acesso efetivo: edição em USER_MODE dos 5 campos editáveis.
        Database.update(
          new Lead(
            Id = leadId,
            ESG_Curso_Interesse__c = curso,
            ESG_Sinal_Intencao__c = 'Outro',
            ESG_Sinal_Intencao_Detalhe__c = 'Pediu proposta para a equipe.'
          ),
          AccessLevel.USER_MODE
        );
        Database.update(
          new Lead(
            Id = leadId,
            Status = 'Desqualificado',
            ESG_Motivo_Desqualificacao__c = 'Outro',
            ESG_Observacao_Desqualificacao__c = 'Teste de FLS.'
          ),
          AccessLevel.USER_MODE
        );
        Boolean barrouData = false;
        try {
          Database.update(new Lead(Id = leadId, ESG_Data_Desqualificacao__c = Datetime.now()), AccessLevel.USER_MODE);
        } catch (Exception e) {
          barrouData = true;
        }
        Assert.isTrue(barrouData, 'T10 ' + apelido + ': gravar a data em USER_MODE tem de ser barrado.');
      }
      Lead depois = ler(leadId);
      Assert.areEqual('Outro', depois.ESG_Motivo_Desqualificacao__c, 'T10 ' + apelido + ': motivo gravado em USER_MODE.');
      Assert.areEqual(curso, depois.ESG_Curso_Interesse__c, 'T10 ' + apelido + ': curso gravado em USER_MODE.');
    }

    System.runAs(usuario('vsol')) {
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Lead.fields.getMap();
      List<String> todos = new List<String>(CAMPOS_EDITAVEIS);
      todos.add('ESG_Data_Desqualificacao__c');
      for (String c : todos) {
        Assert.isFalse(campos.get(c).getDescribe().isAccessible(), 'T10 vendedor SOL: ' + c + ' não pode ser acessível.');
      }
    }
    Test.stopTest();
  }

  // ============================================================ T11 acesso

  @IsTest
  static void t11VisibilidadeDoLeadEsgPorPersona() {
    User vend = usuario('vesg');
    Lead doVendedor = criarComo(vend, 'T11 Vendedor');
    Lead doOutro = criarComo(usuario('vesg2'), 'T11 Outro Vendedor');

    Test.startTest();
    Integer solVe;
    System.runAs(usuario('vsol')) {
      solVe = Database.query(
          'SELECT Id FROM Lead WHERE Id IN (\'' + doVendedor.Id + '\', \'' + doOutro.Id + '\')',
          AccessLevel.USER_MODE
        )
        .size();
    }
    Integer vendVeOutro;
    System.runAs(vend) {
      vendVeOutro = Database.query('SELECT Id FROM Lead WHERE Id = \'' + doOutro.Id + '\'', AccessLevel.USER_MODE).size();
    }
    Map<String, Integer> gestaoVe = new Map<String, Integer>();
    for (String apelido : new List<String>{ 'desg', 'mkt' }) {
      System.runAs(usuario(apelido)) {
        gestaoVe.put(
          apelido,
          Database.query('SELECT Id FROM Lead WHERE Id = \'' + doVendedor.Id + '\'', AccessLevel.USER_MODE).size()
        );
        Database.update(new Lead(Id = doVendedor.Id, Rating = apelido == 'desg' ? 'Hot' : 'Warm'), AccessLevel.USER_MODE);
      }
    }
    Test.stopTest();

    Assert.areEqual(0, solVe, 'T11: o vendedor SOL não enxerga Lead ESG.');
    Assert.areEqual(0, vendVeOutro, 'T11: o vendedor ESG não enxerga Lead ESG de outro dono.');
    Assert.areEqual(1, gestaoVe.get('desg'), 'T11: a Diretoria ESG vê o Lead do vendedor ESG (hierarquia).');
    Assert.areEqual(1, gestaoVe.get('mkt'), 'T11: o Marketing (Diretor Global) vê o Lead do vendedor ESG.');
    Assert.areEqual('Warm', ler(doVendedor.Id).Rating, 'T11: Diretoria ESG e Marketing editam o Lead do vendedor ESG.');
  }

  // ============================================================ T12 isolamento

  @IsTest
  static void t12OutrasUnidadesNaoSaoAfetadasPelasRegrasEsg() {
    List<Lead> outros = new List<Lead>{
      new Lead(RecordTypeId = rtLead('ADV'), LastName = PREFIXO + ' T12 ADV', Company = 'ADV', Status = 'Novo'),
      new Lead(
        RecordTypeId = rtLead('SOL'),
        LastName = PREFIXO + ' T12 SOL',
        Company = 'SOL',
        Status = 'Recebido - MQL',
        CNPJ__c = '11222333000181'
      ),
      new Lead(
        RecordTypeId = rtLead('SCO'),
        LastName = PREFIXO + ' T12 SCO',
        Company = 'SCO',
        Status = 'Novo',
        LeadSource = 'Indicacao'
      ),
      new Lead(RecordTypeId = rtLead('STE'), LastName = PREFIXO + ' T12 STE', Company = 'STE', Status = 'Novo')
    };
    // DML e consultas do usuário do teste em SYSTEM_MODE: ele não tem FLS nos
    // campos ESG (só o PS_ESG_Comercial tem).
    // Sem e-mail e com observação/detalhe ESG fora de Desqualificado: dispararia
    // ESG_Lead_Exige_Email e ESG_Motivo_Desqualif_So_Desqualificado no RT ESG.
    for (Lead l : outros) {
      l.ESG_Observacao_Desqualificacao__c = 'Fora do RT ESG.';
    }

    Test.startTest();
    insert as system outros;
    Map<String, String> proximoStatus = new Map<String, String>{
      'ADV' => 'Desqualificado',
      'SOL' => 'Captação - Contato',
      'SCO' => 'Em contato',
      'STE' => 'Em Qualificação'
    };
    List<Lead> atualizar = new List<Lead>();
    for (Lead l : [SELECT Id, RecordType.DeveloperName FROM Lead WHERE Id IN :outros WITH SYSTEM_MODE]) {
      atualizar.add(new Lead(Id = l.Id, Status = proximoStatus.get(l.RecordType.DeveloperName)));
    }
    update as system atualizar;
    Test.stopTest();

    for (Lead l : [SELECT Status, Email, RecordType.DeveloperName, ESG_Data_Desqualificacao__c FROM Lead WHERE Id IN :outros WITH SYSTEM_MODE]) {
      Assert.isNull(l.Email, 'T12 ' + l.RecordType.DeveloperName + ': salvo sem e-mail.');
      Assert.isNull(
        l.ESG_Data_Desqualificacao__c,
        'T12 ' + l.RecordType.DeveloperName + ': o Flow ESG não grava data fora do RT ESG.'
      );
    }
    Assert.areEqual(
      'Desqualificado',
      [SELECT Status FROM Lead WHERE Id = :outros[0].Id WITH SYSTEM_MODE].Status,
      'T12: ADV desqualifica sem as regras ESG.'
    );
  }
}
