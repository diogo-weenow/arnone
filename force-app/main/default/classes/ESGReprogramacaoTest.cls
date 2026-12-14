/**
 * CLICKUP-12765 (US-45), CLICKUP-12766 (US-46), CLICKUP-12767 (US-47) e CLICKUP-12768 (US-48) — ESG Academy:
 * reprogramação pendente, transferência de turma, encerramento como perdida e registro de devolução.
 *
 * Cobre:
 *  - VRs ESG_Reprog_So_Turma_Nao_Confirmada, ESG_Opcao_Reprogramacao_So_Na_Etapa, ESG_Reprog_Sai_Transferencia_Ou_Perda,
 *    ESG_Troca_Turma_Exige_Transferencia, ESG_Perdido_Exige_Motivo, ESG_Perda_Quorum_Coerente,
 *    ESG_Transferencia_Nao_Fecha_Perdido, ESG_Devolucao_So_Com_Opcao_Devolucao e ESG_Devolucao_Realizada_Exige_Dados;
 *  - decisões (e) transferência e (f) perda por devolução do Flow ESG_Oportunidade_Antes_Salvar;
 *  - fórmula ESG_Situacao_Reprogramacao__c (D36);
 *  - recálculo das vagas das duas turmas pela T2 (flow 330), personas, volume de 200 e isolamento SOL/ADV.
 *
 * Massa por ESGTurmaTesteDados (sem SeeAllData). A massa de apoio roda "as system"; as ações de negócio das
 * personas rodam em System.runAs com AccessLevel.USER_MODE; as conferências usam WITH SYSTEM_MODE.
 */
@IsTest
private class ESGReprogramacaoTest {
  private static final String PREFIXO = 'T12765';
  private static final String NEGOCIACAO = ESGTurmaTesteDados.NEGOCIACAO;
  private static final String PAGA = ESGTurmaTesteDados.PAGA;
  private static final String MATRICULA = ESGTurmaTesteDados.MATRICULA;
  private static final String GANHO = ESGTurmaTesteDados.GANHO;
  private static final String PERDIDO = ESGTurmaTesteDados.PERDIDO;
  private static final String REPROGRAMACAO = 'Reprogramação Pendente';
  private static final String TRANSFERENCIA = 'Transferencia';
  private static final String DEVOLUCAO = 'Devolucao';
  private static final String NAO_CONFIRMADA = 'Não confirmada';
  private static final String QUORUM = 'Turma cancelada por quórum';

  private static final String MSG_REPROG = 'Só matrícula (paga ou formalizada) de turma não confirmada vai para Reprogramação pendente.';
  private static final String MSG_OPCAO = 'A escolha do cliente é registrada na etapa Reprogramação pendente.';
  private static final String MSG_SAIDA = 'Para sair da reprogramação, transfira para outra turma (opção Transferência) ou encerre como perdida.';
  private static final String MSG_TROCA = 'A turma só muda por transferência: com a turma não confirmada, mova para Reprogramação pendente e escolha Transferência.';
  private static final String MSG_MOTIVO = 'Informe o motivo da perda.';
  private static final String MSG_QUORUM = 'O motivo Turma cancelada por quórum vale só quando a turma não foi confirmada.';
  private static final String MSG_TRANSF_PERDIDO = 'Transferência não é perda: troque a turma em vez de encerrar como perdida.';
  private static final String MSG_DEV_OPCAO = 'Registre devolução só quando o cliente escolheu Devolução.';
  private static final String MSG_DEV_DADOS = 'Devolução realizada exige data (não futura), valor (até o valor da venda) e o comprovante externo.';
  private static final String MSG_VINCULO = 'Vincule a negociação a uma turma aberta ou confirmada.';
  private static final String MSG_FILTRO = 'Escolha uma turma do mesmo curso desta negociação.';
  private static final List<String> MSGS_T4 = new List<String>{
    MSG_REPROG,
    MSG_OPCAO,
    MSG_SAIDA,
    MSG_TROCA,
    MSG_MOTIVO,
    MSG_QUORUM,
    MSG_TRANSF_PERDIDO,
    MSG_DEV_OPCAO,
    MSG_DEV_DADOS
  };

  private static Map<String, User> cacheUsuarios;
  private static Map<String, Id> cacheCursos;
  private static Id cacheContaPf;
  private static Id cacheContaPj;
  private static Id cacheParticipante;

  @TestSetup
  static void semear() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Map<String, User> us = new Map<String, User>{
        'vend' => novoUsuario('vend', 'Comercial_ESG'),
        'dir' => novoUsuario('dir', 'Diretoria_ESG'),
        'sol' => novoUsuario('sol', 'Comercial_SOL')
      };
      insert as system us.values();
      Map<String, List<String>> psPorUsuario = new Map<String, List<String>>{
        'vend' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Vendedor' },
        'dir' => new List<String>{ 'PS_ESG_Comercial', 'PS_Cargo_Gestor' },
        'sol' => new List<String>{ 'PS_SOL_Comercial', 'PS_Cargo_Vendedor' }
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
      for (String apelido : psPorUsuario.keySet()) {
        for (String nome : psPorUsuario.get(apelido)) {
          psas.add(new PermissionSetAssignment(AssigneeId = us.get(apelido).Id, PermissionSetId = ps.get(nome)));
        }
      }
      insert as system psas;
    }
    ESGTurmaTesteDados.curso(PREFIXO + '-A');
    ESGTurmaTesteDados.curso(PREFIXO + '-B');
    Account pf = new Account(Name = PREFIXO + ' Conta PF');
    insert as system pf;
    ESGTurmaTesteDados.contaPj(PREFIXO + ' Conta PJ');
    ESGTurmaTesteDados.participante(pf.Id, PREFIXO + ' Participante');
  }

  // ============================================================ apoio

  private static User novoUsuario(String apelido, String papel) {
    Profile padrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
    UserRole role = [SELECT Id FROM UserRole WHERE DeveloperName = :papel LIMIT 1];
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = PREFIXO,
      LastName = 'ESG ' + apelido,
      CommunityNickname = ('t12765' + apelido + unico).left(40),
      Alias = ('t65' + apelido).left(8),
      Email = 't12765.' + apelido + '@arnone.invalid',
      Username = 't12765.' + apelido + unico + '@arnone.esgt4.test.invalid',
      ProfileId = padrao.Id,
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
        cacheUsuarios.put(u.LastName.removeStart('ESG '), u);
      }
    }
    return cacheUsuarios.get(apelido);
  }

  private static User dir() {
    return usuario('dir');
  }

  private static User vend() {
    return usuario('vend');
  }

  private static Id curso(String letra) {
    if (cacheCursos == null) {
      cacheCursos = new Map<String, Id>();
      for (Product2 p : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE 'T12765-%' WITH SYSTEM_MODE]) {
        cacheCursos.put(p.ProductCode.removeStart('T12765-'), p.Id);
      }
    }
    return cacheCursos.get(letra);
  }

  private static Id contaPf() {
    if (cacheContaPf == null) {
      cacheContaPf = [SELECT Id FROM Account WHERE Name = 'T12765 Conta PF' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheContaPf;
  }

  private static Id contaPj() {
    if (cacheContaPj == null) {
      cacheContaPj = [SELECT Id FROM Account WHERE Name = 'T12765 Conta PJ' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheContaPj;
  }

  private static Id participante() {
    if (cacheParticipante == null) {
      cacheParticipante = [SELECT Id FROM Contact WHERE LastName = 'T12765 Participante' WITH SYSTEM_MODE LIMIT 1].Id;
    }
    return cacheParticipante;
  }

  /** Turma Aberta do curso A (início +5, decisão possível hoje). */
  private static Id turmaAberta() {
    return ESGTurmaTesteDados.turma(dir(), curso('A'), ESGTurmaTesteDados.DIAS_ATE_INICIO);
  }

  private static List<Opportunity> pfPagas(Integer n, Id turmaId, String sufixo) {
    return ESGTurmaTesteDados.oppsPfPagas(n, contaPf(), participante(), turmaId, vend().Id, PREFIXO + ' ' + sufixo, null);
  }

  /** Move como sistema para Reprogramação pendente, com a opção (pode ser null), e exige sucesso. */
  private static void reprogramar(List<Opportunity> os, String opcao) {
    List<Opportunity> us = new List<Opportunity>();
    for (Opportunity o : os) {
      us.add(new Opportunity(Id = o.Id, StageName = REPROGRAMACAO, ESG_Opcao_Reprogramacao__c = opcao));
    }
    for (Database.SaveResult r : Database.update(us, false, AccessLevel.SYSTEM_MODE)) {
      Assert.isTrue(r.isSuccess(), 'Massa: Reprogramação pendente. Erros: ' + erros(r.getErrors()));
    }
  }

  private static Opportunity ler(Id oppId) {
    return [
      SELECT
        Id,
        StageName,
        CloseDate,
        Amount,
        ESG_Turma__c,
        ESG_Turma_Original__c,
        ESG_Qtd_Transferencias__c,
        ESG_Data_Ultima_Transferencia__c,
        ESG_Opcao_Reprogramacao__c,
        ESG_Situacao_Reprogramacao__c,
        ESG_Data_Matricula__c,
        ESG_Situacao_Pagamento__c,
        ESG_Compromisso_Formalizado__c,
        ESG_Motivo_Perda__c,
        ESG_Desconto__c
      FROM Opportunity
      WHERE Id = :oppId
      WITH SYSTEM_MODE
    ];
  }

  private static Decimal vagas(Id turmaId) {
    return [SELECT ESG_Vagas_Validas__c FROM ESG_Turma__c WHERE Id = :turmaId WITH SYSTEM_MODE].ESG_Vagas_Validas__c;
  }

  private static Database.SaveResult salvar(Opportunity o) {
    return o.Id == null ? Database.insert(o, false, AccessLevel.SYSTEM_MODE) : Database.update(o, false, AccessLevel.SYSTEM_MODE);
  }

  /** Gravação em user mode como a persona; exceção de acesso vira "recusado" (mensagem no retorno). */
  private static String salvarComo(User u, Opportunity o) {
    String resultado;
    System.runAs(u) {
      try {
        Database.SaveResult r = Database.update(o, false, AccessLevel.USER_MODE);
        resultado = r.isSuccess() ? 'OK' : 'RECUSADO: ' + erros(r.getErrors());
      } catch (Exception e) {
        resultado = 'RECUSADO: ' + e.getTypeName() + ' ' + e.getMessage();
      }
    }
    return resultado;
  }

  private static String erros(List<Database.Error> es) {
    return ESGTurmaTesteDados.erros(es);
  }

  private static void assertRecusa(Database.SaveResult sr, String mensagem, String cenario) {
    Assert.isFalse(sr.isSuccess(), cenario + ': a operação deveria ser recusada.');
    Assert.isTrue(erros(sr.getErrors()).contains(mensagem), cenario + ': mensagem esperada "' + mensagem + '", obtida: ' + erros(sr.getErrors()));
  }

  private static void assertPassa(Database.SaveResult sr, String cenario) {
    Assert.isTrue(sr.isSuccess(), cenario + ': deveria passar. Erros: ' + erros(sr.getErrors()));
  }

  // ============================================================ T4-01 (US-45 CA01)

  /** T4-01. PF paga, turma Não confirmada: entra em Reprogramação e registra Devolução; D36 Devolução solicitada / Pendente. */
  @IsTest
  static void t01EntradaNaReprogramacao() {
    Id turmaA = turmaAberta();
    List<Opportunity> os = pfPagas(2, turmaA, 'T01');
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);

    String rDev;
    String rSem;
    Test.startTest();
    rDev = salvarComo(vend(), new Opportunity(Id = os[0].Id, StageName = REPROGRAMACAO, ESG_Opcao_Reprogramacao__c = DEVOLUCAO));
    rSem = salvarComo(vend(), new Opportunity(Id = os[1].Id, StageName = REPROGRAMACAO));
    Test.stopTest();

    Assert.areEqual('OK', rDev, 'T4-01: a vendedora move para Reprogramação e escolhe Devolução.');
    Assert.areEqual('OK', rSem, 'T4-01: a vendedora move para Reprogramação sem opção.');
    Opportunity dev = ler(os[0].Id);
    Assert.areEqual(REPROGRAMACAO, dev.StageName, 'T4-01: em Reprogramação pendente.');
    Assert.areEqual('Devolução solicitada', dev.ESG_Situacao_Reprogramacao__c, 'T4-01: D36 com a opção Devolução.');
    Assert.areEqual('Pendente', ler(os[1].Id).ESG_Situacao_Reprogramacao__c, 'T4-01: D36 sem opção.');
  }

  // ============================================================ T4-02 (US-45 CA02)

  /** T4-02. Turma Confirmada, turma Aberta, Negociação com turma Não confirmada e criação direta: recusados; opção em Paga recusada. */
  @IsTest
  static void t02EntradaRecusada() {
    Id confirmada = ESGTurmaTesteDados.turmaConfirmada(dir(), curso('A'));
    Id aberta = turmaAberta();
    Id naoConfirmada = turmaAberta();
    Opportunity emConfirmada = pfPagas(1, confirmada, 'T02 confirmada')[0];
    Opportunity emAberta = pfPagas(1, aberta, 'T02 aberta')[0];
    Opportunity emNegociacao = ESGTurmaTesteDados.oppsPfNegociacao(1, contaPf(), participante(), naoConfirmada, vend().Id, PREFIXO + ' T02 negociacao', null)[0];
    ESGTurmaTesteDados.decidir(dir(), naoConfirmada, NAO_CONFIRMADA);
    Opportunity direta = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
      Name = PREFIXO + ' T02 direta',
      AccountId = contaPf(),
      OwnerId = vend().Id,
      CloseDate = Date.today().addDays(30),
      StageName = REPROGRAMACAO,
      ESG_Tipo_Cliente__c = 'PF'
    );

    Test.startTest();
    Database.SaveResult rConfirmada = salvar(new Opportunity(Id = emConfirmada.Id, StageName = REPROGRAMACAO));
    Database.SaveResult rAberta = salvar(new Opportunity(Id = emAberta.Id, StageName = REPROGRAMACAO));
    Database.SaveResult rNegociacao = salvar(new Opportunity(Id = emNegociacao.Id, StageName = REPROGRAMACAO));
    Database.SaveResult rDireta = salvar(direta);
    Database.SaveResult rOpcaoPaga = salvar(new Opportunity(Id = emAberta.Id, ESG_Opcao_Reprogramacao__c = DEVOLUCAO));
    Test.stopTest();

    assertRecusa(rConfirmada, MSG_REPROG, 'T4-02 turma Confirmada');
    assertRecusa(rAberta, MSG_REPROG, 'T4-02 turma Aberta');
    assertRecusa(rNegociacao, MSG_REPROG, 'T4-02 Negociação com turma Não confirmada');
    assertRecusa(rDireta, MSG_REPROG, 'T4-02 criação direta');
    assertRecusa(rOpcaoPaga, MSG_OPCAO, 'T4-02 opção em Paga');
  }

  // ============================================================ T4-03 (US-46 CA01)

  /** T4-03. Transferência PF numa gravação e PJ em duas: mesma Opp volta à espera, original/qtd/data gravados, vagas movidas. */
  @IsTest
  static void t03Transferencia() {
    Id turmaA = turmaAberta();
    Id turmaB = turmaAberta();
    Opportunity pf = pfPagas(1, turmaA, 'T03 PF')[0];
    Opportunity pj = ESGTurmaTesteDados.oppsPjFormalizadas(1, contaPj(), turmaA, vend().Id, PREFIXO + ' T03')[0];
    // Vagas de A medidas com as duas matrículas ainda em espera (antes da decisão).
    Decimal vagasA0 = vagas(turmaA);
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ pf, pj }, null);
    Opportunity antesPf = ler(pf.Id);
    Opportunity antesPj = ler(pj.Id);
    Id linhaPf = [SELECT Id FROM OpportunityLineItem WHERE OpportunityId = :pf.Id WITH SYSTEM_MODE].Id;
    Decimal vagasB0 = vagas(turmaB);
    Integer oppsAntes = [SELECT COUNT() FROM Opportunity WHERE Name LIKE 'T12765 T03%' WITH SYSTEM_MODE];

    Test.startTest();
    String rPf = salvarComo(vend(), new Opportunity(Id = pf.Id, ESG_Opcao_Reprogramacao__c = TRANSFERENCIA, ESG_Turma__c = turmaB));
    String rPj1 = salvarComo(vend(), new Opportunity(Id = pj.Id, ESG_Opcao_Reprogramacao__c = TRANSFERENCIA));
    String rPj2 = salvarComo(vend(), new Opportunity(Id = pj.Id, ESG_Turma__c = turmaB));
    Test.stopTest();

    // Contrato O4: o retorno à espera passa pela VR ESG_Espera_Exige_Turma_Aberta_Confirmada (turma B Aberta).
    Assert.areEqual('OK', rPf, 'T4-03: transferência PF numa gravação (se recusada, divergência de contrato O4).');
    Assert.areEqual('OK', rPj1, 'T4-03: PJ registra a opção Transferência.');
    Assert.areEqual('OK', rPj2, 'T4-03: PJ troca a turma (se recusada, divergência de contrato O4).');

    Opportunity d = ler(pf.Id);
    Assert.areEqual(PAGA, d.StageName, 'T4-03: PF volta para Paga — Aguardando Turma.');
    Assert.areEqual(turmaB, d.ESG_Turma__c, 'T4-03: turma B.');
    Assert.areEqual(turmaA, d.ESG_Turma_Original__c, 'T4-03: turma original A.');
    Assert.areEqual(1, d.ESG_Qtd_Transferencias__c, 'T4-03: 1 transferência.');
    Assert.areEqual(Date.today(), d.ESG_Data_Ultima_Transferencia__c, 'T4-03: data de hoje.');
    Assert.isNull(d.ESG_Opcao_Reprogramacao__c, 'T4-03: opção limpa.');
    Assert.areEqual('Transferida', d.ESG_Situacao_Reprogramacao__c, 'T4-03: D36 Transferida.');
    Assert.areEqual(antesPf.ESG_Data_Matricula__c, d.ESG_Data_Matricula__c, 'T4-03: data da matrícula inalterada.');
    Assert.areEqual(antesPf.Amount, d.Amount, 'T4-03: valor inalterado.');
    Assert.areEqual(antesPf.ESG_Situacao_Pagamento__c, d.ESG_Situacao_Pagamento__c, 'T4-03: pagamento inalterado.');
    List<OpportunityLineItem> linhas = [SELECT Id FROM OpportunityLineItem WHERE OpportunityId = :pf.Id WITH SYSTEM_MODE];
    Assert.areEqual(1, linhas.size(), 'T4-03: uma só linha.');
    Assert.areEqual(linhaPf, linhas[0].Id, 'T4-03: a mesma linha.');

    Opportunity j = ler(pj.Id);
    Assert.areEqual(MATRICULA, j.StageName, 'T4-03: PJ volta para Matrícula Realizada — Aguardando Turma.');
    Assert.areEqual(turmaA, j.ESG_Turma_Original__c, 'T4-03: PJ turma original A.');
    Assert.areEqual(1, j.ESG_Qtd_Transferencias__c, 'T4-03: PJ 1 transferência.');
    Assert.isNull(j.ESG_Opcao_Reprogramacao__c, 'T4-03: PJ opção limpa.');
    Assert.isTrue(j.ESG_Compromisso_Formalizado__c, 'T4-03: compromisso inalterado.');
    Assert.areEqual(antesPj.ESG_Data_Matricula__c, j.ESG_Data_Matricula__c, 'T4-03: PJ data da matrícula inalterada.');

    Assert.areEqual(oppsAntes, [SELECT COUNT() FROM Opportunity WHERE Name LIKE 'T12765 T03%' WITH SYSTEM_MODE], 'T4-03: nenhuma Opp nova.');
    Assert.areEqual(2, vagasA0, 'T4-03: a turma A tinha as 2 vagas das matrículas.');
    Assert.areEqual(0, ouZero(vagas(turmaA)), 'T4-03: depois da transferência a turma A fica sem as vagas.');
    Assert.areEqual(ouZero(vagasB0) + 2, vagas(turmaB), 'T4-03: a turma B ganha as 2 vagas.');
  }

  private static Decimal ouZero(Decimal d) {
    return d == null ? 0 : d;
  }

  // ============================================================ T4-04 (US-46 CA02)

  /** T4-04. Regravar a mesma turma não muda nada; segunda transferência mantém a original e soma 2. */
  @IsTest
  static void t04RepeticaoESegundaTransferencia() {
    Id turmaA = turmaAberta();
    Id turmaB = turmaAberta();
    Id turmaC = turmaAberta();
    Opportunity o = pfPagas(1, turmaA, 'T04')[0];
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ o }, TRANSFERENCIA);
    assertPassa(salvar(new Opportunity(Id = o.Id, ESG_Turma__c = turmaB)), 'T4-04 primeira transferência');

    Test.startTest();
    Database.SaveResult rMesma = salvar(new Opportunity(Id = o.Id, ESG_Turma__c = turmaB));
    Opportunity depoisMesma = ler(o.Id);
    ESGTurmaTesteDados.decidir(dir(), turmaB, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ o }, TRANSFERENCIA);
    Database.SaveResult rSegunda = salvar(new Opportunity(Id = o.Id, ESG_Turma__c = turmaC));
    Test.stopTest();

    assertPassa(rMesma, 'T4-04 mesma turma');
    Assert.areEqual(1, depoisMesma.ESG_Qtd_Transferencias__c, 'T4-04: regravar a mesma turma não soma.');
    Assert.areEqual(PAGA, depoisMesma.StageName, 'T4-04: continua em Paga.');
    assertPassa(rSegunda, 'T4-04 segunda transferência');
    Opportunity d = ler(o.Id);
    Assert.areEqual(turmaC, d.ESG_Turma__c, 'T4-04: turma C.');
    Assert.areEqual(turmaA, d.ESG_Turma_Original__c, 'T4-04: a original continua A.');
    Assert.areEqual(2, d.ESG_Qtd_Transferencias__c, 'T4-04: 2 transferências.');
  }

  // ============================================================ T4-05 bloqueios de troca

  /** T4-05. Troca fora da transferência recusada; destino Não confirmada ou de outro curso recusado; Negociação livre. */
  @IsTest
  static void t05BloqueiosDeTroca() {
    Id turmaA = turmaAberta();
    Id turmaB = turmaAberta();
    Id turmaNc = turmaAberta();
    Id confirmada = ESGTurmaTesteDados.turmaConfirmada(dir(), curso('A'));
    Id outroCurso = ESGTurmaTesteDados.turma(dir(), curso('B'), ESGTurmaTesteDados.DIAS_ATE_INICIO);
    List<Opportunity> emA = pfPagas(5, turmaA, 'T05');
    Opportunity emPaga = pfPagas(1, turmaB, 'T05 paga')[0];
    Opportunity ganha = pfPagas(1, confirmada, 'T05 ganha')[0];
    ESGTurmaTesteDados.mover(new List<Opportunity>{ ganha }, GANHO);
    Opportunity negociacao = ESGTurmaTesteDados.oppsPfNegociacao(1, contaPf(), participante(), turmaA, vend().Id, PREFIXO + ' T05 neg', null)[0];
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    ESGTurmaTesteDados.decidir(dir(), turmaNc, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ emA[0] }, DEVOLUCAO);
    reprogramar(new List<Opportunity>{ emA[1], emA[2] }, null);
    reprogramar(new List<Opportunity>{ emA[3], emA[4] }, TRANSFERENCIA);

    Test.startTest();
    Database.SaveResult rPaga = salvar(new Opportunity(Id = emPaga.Id, ESG_Turma__c = turmaA));
    Database.SaveResult rGanho = salvar(new Opportunity(Id = ganha.Id, ESG_Turma__c = turmaB));
    Database.SaveResult rDevolucao = salvar(new Opportunity(Id = emA[0].Id, ESG_Turma__c = turmaB));
    Database.SaveResult rVoltaPaga = salvar(new Opportunity(Id = emA[1].Id, StageName = PAGA));
    Database.SaveResult rParaGanho = salvar(new Opportunity(Id = emA[2].Id, StageName = GANHO));
    Database.SaveResult rDestinoNc = salvar(new Opportunity(Id = emA[3].Id, ESG_Turma__c = turmaNc));
    Database.SaveResult rOutroCurso = salvar(new Opportunity(Id = emA[4].Id, ESG_Turma__c = outroCurso));
    Database.SaveResult rNegociacao = salvar(new Opportunity(Id = negociacao.Id, ESG_Turma__c = turmaB));
    Test.stopTest();

    assertRecusa(rPaga, MSG_TROCA, 'T4-05 Paga troca de turma');
    assertRecusa(rGanho, MSG_TROCA, 'T4-05 Ganho troca de turma');
    assertRecusa(rDevolucao, MSG_TROCA, 'T4-05 Reprogramação com Devolução troca de turma');
    assertRecusa(rVoltaPaga, MSG_SAIDA, 'T4-05 Reprogramação -> Paga sem transferir');
    assertRecusa(rParaGanho, MSG_SAIDA, 'T4-05 Reprogramação -> Ganho');
    assertRecusa(rDestinoNc, MSG_VINCULO, 'T4-05 destino Não confirmada');
    assertRecusa(rOutroCurso, MSG_FILTRO, 'T4-05 destino de outro curso');
    assertPassa(rNegociacao, 'T4-05 Negociação troca livre');
    Assert.areEqual(turmaB, ler(negociacao.Id).ESG_Turma__c, 'T4-05: em Negociação a turma muda.');
    Assert.isNull(ler(negociacao.Id).ESG_Qtd_Transferencias__c, 'T4-05: troca em Negociação não é transferência.');
  }

  // ============================================================ T4-06 (US-47)

  /** T4-06. Devolução sem motivo vira quórum; Perdido sem motivo recusado; quórum só com turma Não confirmada; Transferência não perde. */
  @IsTest
  static void t06Perda() {
    Id turmaA = turmaAberta();
    Id aberta = turmaAberta();
    List<Opportunity> emA = pfPagas(2, turmaA, 'T06');
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ emA[0] }, DEVOLUCAO);
    reprogramar(new List<Opportunity>{ emA[1] }, TRANSFERENCIA);
    List<Opportunity> negs = ESGTurmaTesteDados.oppsPfNegociacao(3, contaPf(), participante(), aberta, vend().Id, PREFIXO + ' T06 neg', null);

    Test.startTest();
    Database.SaveResult rDevolucao = salvar(new Opportunity(Id = emA[0].Id, StageName = PERDIDO));
    Database.SaveResult rSemMotivo = salvar(new Opportunity(Id = negs[0].Id, StageName = PERDIDO));
    Database.SaveResult rQuorumAberta = salvar(new Opportunity(Id = negs[1].Id, StageName = PERDIDO, ESG_Motivo_Perda__c = QUORUM));
    Database.SaveResult rTransferencia = salvar(new Opportunity(Id = emA[1].Id, StageName = PERDIDO, ESG_Motivo_Perda__c = 'Desistência'));
    Database.SaveResult rDesistencia = salvar(new Opportunity(Id = negs[2].Id, StageName = PERDIDO, ESG_Motivo_Perda__c = 'Desistência'));
    Test.stopTest();

    assertPassa(rDevolucao, 'T4-06 Devolução -> Perdido sem motivo');
    Opportunity d = ler(emA[0].Id);
    Assert.areEqual(QUORUM, d.ESG_Motivo_Perda__c, 'T4-06: motivo preenchido com Turma cancelada por quórum.');
    Assert.areEqual(Date.today(), d.CloseDate, 'T4-06: data de fechamento = hoje (T3).');
    Assert.areEqual('Devolução solicitada', d.ESG_Situacao_Reprogramacao__c, 'T4-06: D36 Devolução solicitada.');
    assertRecusa(rSemMotivo, MSG_MOTIVO, 'T4-06 Perdido sem motivo (CA02)');
    assertRecusa(rQuorumAberta, MSG_QUORUM, 'T4-06 quórum com turma Aberta');
    assertRecusa(rTransferencia, MSG_TRANSF_PERDIDO, 'T4-06 Transferência -> Perdido');
    assertPassa(rDesistencia, 'T4-06 Desistência em Negociação');
  }

  // ============================================================ T4-07 (US-48)

  /** T4-07. Devolução Realizada incompleta recusada; completa vira Devolvida; com Transferência recusada; pagamento intacto. */
  @IsTest
  static void t07Devolucao() {
    Id turmaA = turmaAberta();
    List<Opportunity> emA = pfPagas(2, turmaA, 'T07');
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ emA[0] }, DEVOLUCAO);
    reprogramar(new List<Opportunity>{ emA[1] }, TRANSFERENCIA);
    Id o = emA[0].Id;
    Decimal valor = ler(o).Amount;
    String pagamento = ler(o).ESG_Situacao_Pagamento__c;

    Test.startTest();
    Database.SaveResult rSemComprovante = salvar(
      new Opportunity(Id = o, ESG_Situacao_Devolucao__c = 'Realizada', ESG_Data_Devolucao__c = Date.today(), ESG_Valor_Devolvido__c = valor)
    );
    Database.SaveResult rFutura = salvar(
      new Opportunity(
        Id = o,
        ESG_Situacao_Devolucao__c = 'Realizada',
        ESG_Data_Devolucao__c = Date.today().addDays(1),
        ESG_Valor_Devolvido__c = valor,
        ESG_Comprovante_Devolucao__c = 'PIX-123'
      )
    );
    Database.SaveResult rZero = salvar(
      new Opportunity(
        Id = o,
        ESG_Situacao_Devolucao__c = 'Realizada',
        ESG_Data_Devolucao__c = Date.today(),
        ESG_Valor_Devolvido__c = 0,
        ESG_Comprovante_Devolucao__c = 'PIX-123'
      )
    );
    Database.SaveResult rAcima = salvar(
      new Opportunity(
        Id = o,
        ESG_Situacao_Devolucao__c = 'Realizada',
        ESG_Data_Devolucao__c = Date.today(),
        ESG_Valor_Devolvido__c = valor + 1,
        ESG_Comprovante_Devolucao__c = 'PIX-123'
      )
    );
    Database.SaveResult rCompleta = salvar(
      new Opportunity(
        Id = o,
        ESG_Situacao_Devolucao__c = 'Realizada',
        ESG_Data_Devolucao__c = Date.today(),
        ESG_Valor_Devolvido__c = valor,
        ESG_Comprovante_Devolucao__c = 'PIX-123'
      )
    );
    Database.SaveResult rTransferencia = salvar(new Opportunity(Id = emA[1].Id, ESG_Situacao_Devolucao__c = 'Solicitada'));
    Test.stopTest();

    assertRecusa(rSemComprovante, MSG_DEV_DADOS, 'T4-07 sem comprovante');
    assertRecusa(rFutura, MSG_DEV_DADOS, 'T4-07 data futura');
    assertRecusa(rZero, MSG_DEV_DADOS, 'T4-07 valor 0');
    assertRecusa(rAcima, MSG_DEV_DADOS, 'T4-07 valor acima da venda');
    assertPassa(rCompleta, 'T4-07 devolução completa');
    Opportunity d = ler(o);
    Assert.areEqual('Devolvida', d.ESG_Situacao_Reprogramacao__c, 'T4-07: D36 Devolvida.');
    Assert.areEqual(pagamento, d.ESG_Situacao_Pagamento__c, 'T4-07: o CRM não muda a situação do pagamento.');
    assertRecusa(rTransferencia, MSG_DEV_OPCAO, 'T4-07 devolução com a opção Transferência (CA02)');
  }

  // ============================================================ T4-08 personas (CA03)

  /** T4-08. Vendedor SOL não altera; a vendedora não edita os campos de controle; a Diretoria transfere a Opp da vendedora. */
  @IsTest
  static void t08Personas() {
    Id turmaA = turmaAberta();
    Id turmaB = turmaAberta();
    Opportunity o = pfPagas(1, turmaA, 'T08')[0];
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    reprogramar(new List<Opportunity>{ o }, TRANSFERENCIA);

    String rSol;
    String rOriginal;
    String rQtd;
    String rData;
    Map<String, Boolean> editavel = new Map<String, Boolean>();
    String rDir;
    Test.startTest();
    rSol = salvarComo(usuario('sol'), new Opportunity(Id = o.Id, StageName = PERDIDO, ESG_Motivo_Perda__c = 'Desistência'));
    rOriginal = salvarComo(vend(), new Opportunity(Id = o.Id, ESG_Turma_Original__c = turmaB));
    rQtd = salvarComo(vend(), new Opportunity(Id = o.Id, ESG_Qtd_Transferencias__c = 5));
    rData = salvarComo(vend(), new Opportunity(Id = o.Id, ESG_Data_Ultima_Transferencia__c = Date.today()));
    System.runAs(vend()) {
      Map<String, Schema.SObjectField> campos = Schema.SObjectType.Opportunity.fields.getMap();
      for (String c : new List<String>{ 'ESG_Turma_Original__c', 'ESG_Qtd_Transferencias__c', 'ESG_Data_Ultima_Transferencia__c' }) {
        editavel.put(c, campos.get(c).getDescribe().isUpdateable());
      }
    }
    rDir = salvarComo(dir(), new Opportunity(Id = o.Id, ESG_Turma__c = turmaB));
    Test.stopTest();

    Assert.isTrue(rSol.startsWith('RECUSADO'), 'T4-08: o vendedor SOL não altera a Opp ESG. Resultado: ' + rSol);
    for (String c : editavel.keySet()) {
      Assert.isFalse(editavel.get(c), 'T4-08: ' + c + ' não é editável pela vendedora.');
    }
    Assert.isTrue(rOriginal.startsWith('RECUSADO'), 'T4-08: a vendedora não grava a turma original. ' + rOriginal);
    Assert.isTrue(rQtd.startsWith('RECUSADO'), 'T4-08: a vendedora não grava a contagem. ' + rQtd);
    Assert.isTrue(rData.startsWith('RECUSADO'), 'T4-08: a vendedora não grava a data da transferência. ' + rData);
    Assert.areEqual('OK', rDir, 'T4-08: a Diretoria transfere a Opp da vendedora.');
    Opportunity d = ler(o.Id);
    Assert.areEqual(PAGA, d.StageName, 'T4-08: transferida pela Diretoria, volta para Paga.');
    Assert.areEqual(1, d.ESG_Qtd_Transferencias__c, 'T4-08: 1 transferência.');
    Assert.areEqual(turmaA, d.ESG_Turma_Original__c, 'T4-08: original A.');
  }

  // ============================================================ T4-09 volume

  /** T4-09. 200 PF em Reprogramação com Transferência vão de A para B num DML: todas em Paga, qtd 1, vagas movidas. */
  @IsTest
  static void t09Volume200() {
    Id turmaA = turmaAberta();
    Id turmaB = turmaAberta();
    List<Opportunity> os = pfPagas(200, turmaA, 'Vol');
    ESGTurmaTesteDados.decidir(dir(), turmaA, NAO_CONFIRMADA);
    List<Opportunity> transferir = new List<Opportunity>();
    for (Opportunity o : os) {
      transferir.add(new Opportunity(Id = o.Id, ESG_Turma__c = turmaB));
    }

    Test.startTest();
    reprogramar(os, TRANSFERENCIA);
    Integer q0 = Limits.getQueries();
    List<Database.SaveResult> rs = Database.update(transferir, false, AccessLevel.SYSTEM_MODE);
    Integer consultas = Limits.getQueries() - q0;
    Test.stopTest();

    Integer aceitas = 0;
    String primeiroErro = '';
    for (Database.SaveResult r : rs) {
      if (r.isSuccess()) {
        aceitas++;
      } else if (primeiroErro == '') {
        primeiroErro = erros(r.getErrors());
      }
    }
    System.debug(LoggingLevel.ERROR, 'T4-09 consultas=' + consultas);
    Assert.areEqual(200, aceitas, 'T4-09: as 200 transferem. Primeiro erro: ' + primeiroErro);
    Assert.areEqual(
      200,
      [SELECT COUNT() FROM Opportunity WHERE Id IN :os AND StageName = :PAGA AND ESG_Qtd_Transferencias__c = 1 AND ESG_Turma_Original__c = :turmaA WITH SYSTEM_MODE],
      'T4-09: 200 em Paga, qtd 1, original A.'
    );
    Assert.areEqual(0, ouZero(vagas(turmaA)), 'T4-09: a turma A fica com 0 vagas válidas.');
    Assert.areEqual(200, vagas(turmaB), 'T4-09: a turma B fica com 200 vagas válidas.');
    Assert.isTrue(consultas < 40, 'T4-09: menos de 40 consultas no lote. Consultas: ' + consultas);
  }

  // ============================================================ T4-10 isolamento

  /** T4-10. Opp SOL e ADV em Perdido sem o motivo ESG: nenhuma regra da T4 dispara. */
  @IsTest
  static void t10Isolamento() {
    Date futura = Date.today().addDays(30);
    Opportunity sol = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('SOL').getRecordTypeId(),
      Name = PREFIXO + ' T10 SOL',
      AccountId = contaPj(),
      CloseDate = futura,
      StageName = 'Diagnóstico'
    );
    Opportunity adv = new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ADV').getRecordTypeId(),
      Name = PREFIXO + ' T10 ADV',
      AccountId = contaPj(),
      CloseDate = futura,
      StageName = 'Aguardando Assinatura',
      ADV_Area_Juridica__c = 'Trabalhista',
      ADV_Advogado_Responsavel__c = 'Ana Luiza'
    );
    insert as system new List<Opportunity>{ sol, adv };

    Test.startTest();
    Database.SaveResult rSol = salvar(new Opportunity(Id = sol.Id, StageName = PERDIDO, SOL_Motivo_Perda__c = 'Sem retorno'));
    Database.SaveResult rAdv = salvar(new Opportunity(Id = adv.Id, StageName = PERDIDO, ADV_Motivo_Perda__c = 'Desistência'));
    Test.stopTest();

    for (Database.SaveResult r : new List<Database.SaveResult>{ rSol, rAdv }) {
      for (String m : MSGS_T4) {
        Assert.isFalse(erros(r.getErrors()).contains(m), 'T4-10: regra ESG não deveria disparar fora da ESG. Erros: ' + erros(r.getErrors()));
      }
    }
    if (rSol.isSuccess()) {
      Assert.isNull(ler(sol.Id).ESG_Motivo_Perda__c, 'T4-10: Opp SOL sem motivo ESG preenchido.');
    }
    if (rAdv.isSuccess()) {
      Assert.isNull(ler(adv.Id).ESG_Motivo_Perda__c, 'T4-10: Opp ADV sem motivo ESG preenchido.');
    }
    System.debug(LoggingLevel.ERROR, 'T4-10 SOL ok=' + rSol.isSuccess() + ' ' + erros(rSol.getErrors()) + ' | ADV ok=' + rAdv.isSuccess() + ' ' + erros(rAdv.getErrors()));
  }
}
