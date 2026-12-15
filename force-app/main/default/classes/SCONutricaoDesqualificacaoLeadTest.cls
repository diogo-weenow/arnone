/**
 * CLICKUP-11813 — Nutrição, desqualificação e reunião sem avanço no Lead da S Company.
 * Cobre as VRs SCO_Nutricao_Exige_Motivo_E_Retomada, SCO_Nutricao_Exige_Data_Retomada_Futura,
 * SCO_Desqualificado_Exige_Motivo e SCO_Reuniao_Sem_Avanco_Exige_Motivo, o reengajamento
 * (volta para "Em contato" sem limpar o histórico) e o isolamento das outras unidades.
 *
 * CLICKUP-12121 (v4): valores novos dos motivos, observação obrigatória com "Outros"
 * (SCO_Desqualif_Outros_Exige_Observacao), motivos só preenchíveis no próprio status
 * (SCO_Motivo_Nutricao_So_Em_Nutricao, SCO_Motivo_Desqualif_So_Desqualificado), Email Opt Out ao
 * desqualificar com "Solicitou não ser contatado" (flow SCO_Lead_Optout_Ao_Desqualificar) e a tarefa
 * "Retomar contato" (subflow SCO_Lead_Criar_Tarefa_Retomada, agendado pelo SCO_Lead_Agendar_Retomada).
 * Os cenários T1..T14 rodam com a persona BDR (Standard User + PS_SCO_Comercial, papel Comercial_SCO).
 *
 * 14/12/2026 (SCO-lead-sem-nutricao): "Em nutrição" saiu do funil SCO. As VRs de nutrição foram
 * desativadas, os flows de retomada ficaram sem versão ativa e os testes de nutrição saíram. O Lead
 * de "agora não" vai a Desqualificado com um dos 6 motivos ex-nutrição e segue com o Marketing; a
 * desqualificação é reversível (cenários SN-T1, SN-T2, SN-T5, SN-T6, SN-T7 e SN-T8).
 */
@IsTest
private class SCONutricaoDesqualificacaoLeadTest {
  private static final String MSG_MOTIVO_NUTRICAO = 'Informe o motivo da nutrição.';
  private static final String MSG_DATA_RETOMADA = 'Informe a data de retomada.';
  private static final String MSG_MOTIVO_DESQ = 'Informe o motivo da desqualificação.';
  private static final String MSG_REUNIAO_SEM_AVANCO = 'Informe o motivo da reunião sem avanço.';
  private static final String MSG_OBS_OUTROS = 'Descreva o motivo na observação.';
  private static final String MSG_NUTRICAO_SO_EM_NUTRICAO = 'O motivo da nutrição só pode ser informado no status Em nutrição.';
  private static final String MSG_DESQ_SO_DESQUALIFICADO = 'O motivo da desqualificação só pode ser informado no status Desqualificado.';
  /** Os 6 motivos de "agora não" (ex-nutrição), mesmo API name do SCO_Motivo_Nutricao__c. */
  private static final List<String> MOTIVOS_AGORA_NAO = new List<String>{
    'Sem orçamento no momento',
    'Sem timing',
    'Sem retorno',
    'Decisor não identificado',
    'Já tem fornecedor com contrato vigente',
    'Não compareceu à reunião'
  };
  private static final String CNPJ_SOL = '11222333000181';

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName()
      .get(devName)
      .getRecordTypeId();
  }

  private static Lead leadSco(String status, Date reuniaoRealizada) {
    Lead l = new Lead(
      RecordTypeId = rt('SCO'),
      LastName = 'Lead Nutricao SCO',
      Company = 'Empresa Nutricao SCO',
      LeadSource = 'Lista_Outbound',
      Status = status,
      SCO_Data_Reuniao_Realizada__c = reuniaoRealizada
    );
    insert l;
    return l;
  }

  private static Lead recarregar(Id leadId) {
    return [
      SELECT
        Id,
        Status,
        SCO_Motivo_Nutricao__c,
        SCO_Data_Retomada__c,
        SCO_Motivo_Desqualificacao__c,
        SCO_Observacao_Desqualificacao__c,
        SCO_Motivo_Reuniao_Sem_Avanco__c
      FROM Lead
      WHERE Id = :leadId
    ];
  }

  private static String erroAoAtualizar(Lead l) {
    try {
      update l;
    } catch (DmlException e) {
      return e.getMessage();
    }
    return null;
  }

  private static void assertErro(String erro, String esperado) {
    System.assert(erro != null && erro.contains(esperado), 'Esperado "' + esperado + '", veio: ' + erro);
  }

  // 4. "Desqualificado" exige motivo; com "Outros" a observação passa a ser obrigatória (CLICKUP-12121).
  @IsTest
  static void desqualificadoExigeMotivoEObservacaoComOutros() {
    Lead l = leadSco('Em contato', null);

    Test.startTest();
    String semMotivo = erroAoAtualizar(new Lead(Id = l.Id, Status = 'Desqualificado'));
    String outrosSemObs = erroAoAtualizar(
      new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Outros')
    );
    String outrosComObs = erroAoAtualizar(
      new Lead(
        Id = l.Id,
        Status = 'Desqualificado',
        SCO_Motivo_Desqualificacao__c = 'Outros',
        SCO_Observacao_Desqualificacao__c = 'Empresa em recuperação judicial.'
      )
    );
    Test.stopTest();

    assertErro(semMotivo, MSG_MOTIVO_DESQ);
    assertErro(outrosSemObs, MSG_OBS_OUTROS);
    Assert.isNull(outrosComObs, 'Com observação, "Outros" deve salvar.');
    Lead depois = recarregar(l.Id);
    Assert.areEqual('Desqualificado', depois.Status, 'Status gravado');
    Assert.areEqual('Empresa em recuperação judicial.', depois.SCO_Observacao_Desqualificacao__c, 'Observação gravada');
  }

  // 5b. Reunião realizada -> "Desqualificado" exige motivo da reunião sem avanço.
  @IsTest
  static void reuniaoRealizadaParaDesqualificadoExigeMotivo() {
    Lead l = leadSco('Em contato', Date.today());
    Lead desq = new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Fora do perfil');

    Test.startTest();
    String bloqueado = erroAoAtualizar(desq);
    desq.SCO_Motivo_Reuniao_Sem_Avanco__c = 'Empresa com menos de 50 colaboradores.';
    String liberado = erroAoAtualizar(desq);
    Test.stopTest();

    assertErro(bloqueado, MSG_REUNIAO_SEM_AVANCO);
    System.assertEquals(null, liberado);
    System.assertEquals('Desqualificado', recarregar(l.Id).Status);
  }

  // 6. Sem reunião realizada, a desqualificação (agora não ou definitiva) não pede o motivo da reunião.
  @IsTest
  static void semReuniaoRealizadaNaoExigeMotivoReuniao() {
    Lead a = leadSco('Em contato', null);
    Lead b = leadSco('Em contato', null);

    Test.startTest();
    String nutricao = erroAoAtualizar(
      new Lead(Id = a.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Decisor não identificado')
    );
    String desq = erroAoAtualizar(
      new Lead(Id = b.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Empresa inexistente ou fechada')
    );
    Test.stopTest();

    System.assertEquals(null, nutricao);
    System.assertEquals(null, desq);
  }

  // 7. Reengajamento: Desqualificado com motivo de agora não -> "Em contato" sem trava, motivo preservado.
  @IsTest
  static void reengajamentoPreservaHistorico() {
    Lead l = leadSco('Em contato', null);
    update new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Sem retorno');

    Test.startTest();
    String erro = erroAoAtualizar(new Lead(Id = l.Id, Status = 'Em contato'));
    Test.stopTest();

    System.assertEquals(null, erro);
    Lead depois = recarregar(l.Id);
    System.assertEquals('Em contato', depois.Status);
    System.assertEquals('Sem retorno', depois.SCO_Motivo_Desqualificacao__c, 'O motivo anterior não pode ser limpo.');
  }

  // 8. Isolamento: SOL desqualifica com as regras dela; ADV, ESG e STE seguem sem as VRs SCO.
  @IsTest
  static void outrasUnidadesNaoSaoAfetadas() {
    Lead sol = new Lead(
      RecordTypeId = rt('SOL'),
      LastName = 'Lead SOL Isolamento',
      Company = 'Empresa SOL Isolamento',
      Status = 'Recebido - MQL',
      CNPJ__c = CNPJ_SOL
    );
    List<Lead> outros = new List<Lead>();
    // CLICKUP-12709: a ESG saiu do Captacao_Padrao; o isolamento ESG está no ESGLeadBaseTest.
    for (String bu : new List<String>{ 'ADV', 'STE' }) {
      outros.add(
        new Lead(RecordTypeId = rt(bu), LastName = 'Lead ' + bu, Company = 'Empresa ' + bu, Status = 'Novo')
      );
    }
    insert sol;
    insert outros;

    Test.startTest();
    // Lead SOL: a regra SOL continua exigindo o motivo SOL...
    String solSemMotivo = erroAoAtualizar(
      new Lead(Id = sol.Id, Status = 'Desqualificado', SCO_Data_Reuniao_Realizada__c = Date.today())
    );
    // ...e com o motivo SOL desqualifica, sem nenhum campo SCO preenchido.
    String solComMotivo = erroAoAtualizar(
      new Lead(
        Id = sol.Id,
        Status = 'Desqualificado',
        SOL_Motivo_Desqualificacao__c = 'Negócio perdido',
        SCO_Data_Reuniao_Realizada__c = Date.today()
      )
    );
    for (Lead l : outros) {
      l.Status = 'Desqualificado';
      l.SCO_Data_Reuniao_Realizada__c = Date.today();
    }
    update outros;
    Test.stopTest();

    System.assert(solSemMotivo != null && !solSemMotivo.contains(MSG_MOTIVO_DESQ), solSemMotivo);
    System.assert(!solSemMotivo.contains(MSG_REUNIAO_SEM_AVANCO), solSemMotivo);
    System.assertEquals(null, solComMotivo);
    Lead solDepois = [SELECT Status, SOL_Motivo_Desqualificacao__c, SCO_Motivo_Desqualificacao__c FROM Lead WHERE Id = :sol.Id];
    System.assertEquals('Desqualificado', solDepois.Status);
    System.assertEquals('Negócio perdido', solDepois.SOL_Motivo_Desqualificacao__c);
    System.assertEquals(null, solDepois.SCO_Motivo_Desqualificacao__c);
    for (Lead l : [SELECT Status FROM Lead WHERE Id IN :outros]) {
      System.assertEquals('Desqualificado', l.Status);
    }
  }

  // ---------------------------------------------------------------------------
  // CLICKUP-12121 — cenários v4 por persona (T1..T14).
  // ---------------------------------------------------------------------------

  /** Standard User + PS_SCO_Comercial no papel Comercial_SCO. Inserido como setup para evitar MIXED_DML. */
  private static User persona(String sufixo) {
    Id perfilId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id;
    Id papelId = [SELECT Id FROM UserRole WHERE DeveloperName = 'Comercial_SCO' LIMIT 1].Id;
    Id psId = [SELECT Id FROM PermissionSet WHERE Name = 'PS_SCO_Comercial' LIMIT 1].Id;
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    User u = new User(
      FirstName = 'SCO',
      LastName = 'BDR 12121 ' + sufixo,
      Alias = ('s21' + sufixo).left(8),
      Email = 'sco.12121.' + sufixo + '@arnone.invalid',
      Username = 'sco.12121.' + sufixo + '.' + unico + '@arnone.nutricao.test.invalid',
      ProfileId = perfilId,
      UserRoleId = papelId,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert u;
      insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = psId);
    }
    return u;
  }

  /** Lead SCO criado pelo próprio BDR (dono), com nome único para não acionar regras de duplicidade. */
  private static Lead leadDoBdr(User b, String marca, String status) {
    Lead l = new Lead(
      RecordTypeId = rt('SCO'),
      LastName = 'Lead 12121 ' + marca,
      Company = 'Empresa 12121 ' + marca,
      LeadSource = 'Lista_Outbound',
      Status = status
    );
    System.runAs(b) {
      insert l;
    }
    return l;
  }

  private static String erroComo(User u, Lead l) {
    String erro;
    System.runAs(u) {
      erro = erroAoAtualizar(l);
    }
    return erro;
  }

  private static Boolean optOut(Id leadId) {
    return [SELECT HasOptedOutOfEmail FROM Lead WHERE Id = :leadId].HasOptedOutOfEmail;
  }

  // T2. BDR: "Desqualificado" sem motivo é recusado com a mensagem mantida.
  @IsTest
  static void t2BdrDesqualificadoSemMotivoRecusa() {
    User b = persona('t2');
    Lead l = leadDoBdr(b, 'T2', 'Em contato');

    Test.startTest();
    String erro = erroComo(b, new Lead(Id = l.Id, Status = 'Desqualificado'));
    Test.stopTest();

    assertErro(erro, MSG_MOTIVO_DESQ);
    Assert.areEqual('Em contato', recarregar(l.Id).Status, 'Status não muda');
  }

  // T3. BDR: "Outros" sem observação recusa; com observação salva.
  @IsTest
  static void t3BdrOutrosExigeObservacao() {
    User b = persona('t3');
    Lead l = leadDoBdr(b, 'T3', 'Em contato');
    Lead desq = new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Outros');

    Test.startTest();
    String semObs = erroComo(b, desq);
    desq.SCO_Observacao_Desqualificacao__c = 'Cliente pediu para encerrar o processo.';
    String comObs = erroComo(b, desq);
    Test.stopTest();

    assertErro(semObs, MSG_OBS_OUTROS);
    Assert.isNull(comObs, 'Com observação deve salvar.');
    Assert.areEqual('Desqualificado', recarregar(l.Id).Status, 'Status gravado');
  }

  // T4. BDR: "Fora do perfil" sem observação salva (observação opcional fora de "Outros").
  @IsTest
  static void t4BdrForaDoPerfilSemObservacaoSalva() {
    User b = persona('t4');
    Lead l = leadDoBdr(b, 'T4', 'Em contato');

    Test.startTest();
    String erro = erroComo(
      b,
      new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Fora do perfil')
    );
    Test.stopTest();

    Assert.isNull(erro, 'Observação é opcional fora de Outros.');
    Lead depois = recarregar(l.Id);
    Assert.areEqual('Fora do perfil', depois.SCO_Motivo_Desqualificacao__c, 'Motivo gravado');
    Assert.isNull(depois.SCO_Observacao_Desqualificacao__c, 'Sem observação');
  }

  // T6. "Desqualificado" + "Solicitou não ser contatado" marca Email Opt Out (transição e criação).
  @IsTest
  static void t6SolicitouNaoSerContatadoMarcaOptOut() {
    User b = persona('t6');
    Lead l = leadDoBdr(b, 'T6', 'Em contato');
    Lead criadoDesq = new Lead(
      RecordTypeId = rt('SCO'),
      LastName = 'Lead 12121 T6 criacao',
      Company = 'Empresa 12121 T6 criacao',
      LeadSource = 'Lista_Outbound',
      Status = 'Desqualificado',
      SCO_Motivo_Desqualificacao__c = 'Solicitou não ser contatado'
    );

    Test.startTest();
    String erro = erroComo(
      b,
      new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Solicitou não ser contatado')
    );
    System.runAs(b) {
      insert criadoDesq;
    }
    Test.stopTest();

    Assert.isNull(erro, 'Desqualificação deve salvar.');
    Assert.isTrue(optOut(l.Id), 'Transição para Desqualificado deve marcar o opt-out.');
    Assert.isTrue(optOut(criadoDesq.Id), 'Criação já desqualificada deve marcar o opt-out.');
  }

  // T7. O BDR desmarca o opt-out sem mudar status nem motivo: continua desmarcado.
  @IsTest
  static void t7BdrDesmarcaOptOutNaoRemarca() {
    User b = persona('t7');
    Lead l = leadDoBdr(b, 'T7', 'Em contato');
    System.runAs(b) {
      update new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Solicitou não ser contatado');
    }
    Assert.isTrue(optOut(l.Id), 'Pré-condição: opt-out marcado.');

    Test.startTest();
    String erro = erroComo(b, new Lead(Id = l.Id, HasOptedOutOfEmail = false));
    String erro2 = erroComo(b, new Lead(Id = l.Id, SCO_Observacao_Desqualificacao__c = 'Ajuste posterior.'));
    Test.stopTest();

    Assert.isNull(erro, 'O BDR pode desmarcar o opt-out.');
    Assert.isNull(erro2, 'Edição sem mudar status nem motivo salva.');
    Assert.isFalse(optOut(l.Id), 'O sistema nunca remarca sozinho sem nova transição.');
  }

  // T8. Conversão: o Contato herda Email Opt Out pelo mapeamento nativo.
  @IsTest
  static void t8ConversaoLevaOptOutAoContato() {
    User b = persona('t8');
    Lead l = leadDoBdr(b, 'T8', 'Em contato');
    System.runAs(b) {
      // CLICKUP-12122: a conversão do Lead S Company exige a data da reunião realizada.
      update new Lead(Id = l.Id, HasOptedOutOfEmail = true, SCO_Data_Reuniao_Realizada__c = Date.today());
    }

    Test.startTest();
    Database.LeadConvert lc = new Database.LeadConvert();
    lc.setLeadId(l.Id);
    lc.setConvertedStatus('Convertido');
    lc.setDoNotCreateOpportunity(true);
    Database.LeadConvertResult r = Database.convertLead(lc);
    Test.stopTest();

    Assert.isTrue(r.isSuccess(), String.valueOf(r.getErrors()));
    Contact c = [SELECT HasOptedOutOfEmail FROM Contact WHERE Id = :r.getContactId()];
    Assert.isTrue(c.HasOptedOutOfEmail, 'O Contato deve herdar o Email Opt Out.');
  }

  // T10. Lead em "Em contato" recebendo Motivo da desqualificação é recusado.
  @IsTest
  static void t10MotivoDesqualificacaoForaDoStatusRecusa() {
    User b = persona('t10');
    Lead l = leadDoBdr(b, 'T10', 'Em contato');

    Test.startTest();
    String erro = erroComo(b, new Lead(Id = l.Id, SCO_Motivo_Desqualificacao__c = 'Fora do perfil'));
    Test.stopTest();

    assertErro(erro, MSG_DESQ_SO_DESQUALIFICADO);
    Assert.isNull(recarregar(l.Id).SCO_Motivo_Desqualificacao__c, 'Motivo não gravado');
  }

  // T13 / SN-T8. Volume: 200 Leads SCO levados a Desqualificado com "Sem orçamento no momento" num só DML.
  @IsTest
  static void t13VolumeNutricao() {
    User b = persona('t13');
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      leads.add(
        new Lead(
          RecordTypeId = rt('SCO'),
          LastName = 'Lead 12121 vol ' + i,
          Company = 'Empresa 12121 vol ' + i,
          LeadSource = 'Lista_Outbound',
          Status = 'Em contato'
        )
      );
    }
    System.runAs(b) {
      insert leads;
    }
    for (Lead l : leads) {
      l.Status = 'Desqualificado';
      l.SCO_Motivo_Desqualificacao__c = 'Sem orçamento no momento';
    }

    Test.startTest();
    System.runAs(b) {
      update leads;
    }
    Test.stopTest();

    Assert.areEqual(
      200,
      [
        SELECT COUNT()
        FROM Lead
        WHERE
          Id IN :leads
          AND Status = 'Desqualificado'
          AND SCO_Motivo_Desqualificacao__c = 'Sem orçamento no momento'
          AND SCO_Data_Retomada__c = NULL
      ],
      '200 Leads desqualificados com motivo de agora não, sem data de retomada.'
    );
  }

  // T14. Lead SOL desqualificado não recebe opt-out, mesmo com o motivo SCO preenchido.
  @IsTest
  static void t14LeadSolNaoRecebeOptOut() {
    Lead sol = new Lead(
      RecordTypeId = rt('SOL'),
      LastName = 'Lead SOL 12121',
      Company = 'Empresa SOL 12121',
      Status = 'Recebido - MQL',
      CNPJ__c = CNPJ_SOL
    );
    insert sol;

    Test.startTest();
    String erro = erroAoAtualizar(
      new Lead(
        Id = sol.Id,
        Status = 'Desqualificado',
        SOL_Motivo_Desqualificacao__c = 'Negócio perdido'
      )
    );
    Test.stopTest();

    Assert.isNull(erro, 'SOL desqualifica com as regras dela. Erro: ' + erro);
    Assert.areEqual('Desqualificado', recarregar(sol.Id).Status, 'Status SOL');
    Assert.isFalse(optOut(sol.Id), 'Opt-out é só da S Company.');
  }

  // ---------------------------------------------------------------------------
  // 14/12/2026 — Em nutrição saiu do funil SCO (SN-T1..SN-T7).
  // ---------------------------------------------------------------------------

  // SN-T1 (+T9 persona). Desqualificado com cada um dos 6 motivos de agora não salva, sem data de retomada.
  @IsTest
  static void snT1SeisMotivosAgoraNaoSalvamSemRetomada() {
    User b = persona('sn1');
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < MOTIVOS_AGORA_NAO.size(); i++) {
      leads.add(
        new Lead(
          RecordTypeId = rt('SCO'),
          LastName = 'Lead SN T1 ' + i,
          Company = 'Empresa SN T1 ' + i,
          LeadSource = 'Lista_Outbound',
          Status = 'Em contato'
        )
      );
    }
    System.runAs(b) {
      insert leads;
    }
    Map<Id, String> esperado = new Map<Id, String>();
    List<Lead> desq = new List<Lead>();
    for (Integer i = 0; i < leads.size(); i++) {
      esperado.put(leads[i].Id, MOTIVOS_AGORA_NAO[i]);
      desq.add(new Lead(Id = leads[i].Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = MOTIVOS_AGORA_NAO[i]));
    }
    List<String> erros = new List<String>();

    Test.startTest();
    System.runAs(b) {
      List<Database.SaveResult> rs = Database.update(desq, false);
      for (Integer i = 0; i < rs.size(); i++) {
        if (!rs[i].isSuccess()) {
          erros.add(MOTIVOS_AGORA_NAO[i] + ': ' + rs[i].getErrors());
        }
      }
    }
    Test.stopTest();

    Assert.isTrue(erros.isEmpty(), 'Os 6 motivos de agora não devem salvar. Erros: ' + erros);
    for (Lead d : [SELECT Id, Status, SCO_Motivo_Desqualificacao__c, SCO_Data_Retomada__c FROM Lead WHERE Id IN :leads]) {
      Assert.areEqual('Desqualificado', d.Status, 'Status');
      Assert.areEqual(esperado.get(d.Id), d.SCO_Motivo_Desqualificacao__c, 'Motivo gravado');
      Assert.isNull(d.SCO_Data_Retomada__c, 'Nenhuma data de retomada exigida nem gravada.');
    }
  }

  // SN-T2. Status "Em nutrição" sem motivo e sem data salva via DML: nenhuma VR de nutrição dispara.
  @IsTest
  static void snT2EmNutricaoSemMotivoNemDataNaoDisparaVr() {
    Lead l = leadSco('Em contato', null);
    String naCriacao;

    Test.startTest();
    String erro = erroAoAtualizar(new Lead(Id = l.Id, Status = 'Em nutrição'));
    try {
      insert new Lead(
        RecordTypeId = rt('SCO'),
        LastName = 'Lead SN T2 criacao',
        Company = 'Empresa SN T2 criacao',
        LeadSource = 'Lista_Outbound',
        Status = 'Em nutrição'
      );
    } catch (DmlException e) {
      naCriacao = e.getMessage();
    }
    Test.stopTest();

    for (String e : new List<String>{ erro, naCriacao }) {
      Assert.isTrue(
        e == null ||
        (!e.contains(MSG_MOTIVO_NUTRICAO) && !e.contains(MSG_DATA_RETOMADA) && !e.contains(MSG_NUTRICAO_SO_EM_NUTRICAO)),
        'Nenhuma VR de nutrição pode disparar. Veio: ' + e
      );
    }
    Assert.isNull(erro, 'Em nutrição sem motivo e sem data salva via DML. Erro: ' + erro);
    Assert.isNull(naCriacao, 'Criação em Em nutrição sem motivo e sem data salva. Erro: ' + naCriacao);
    Lead depois = recarregar(l.Id);
    Assert.areEqual('Em nutrição', depois.Status, 'Status gravado');
    Assert.isNull(depois.SCO_Motivo_Nutricao__c, 'Sem motivo de nutrição');
    Assert.isNull(depois.SCO_Data_Retomada__c, 'Sem data de retomada');
  }

  // SN-T5. Reunião realizada -> Desqualificado (agora não) sem o motivo da reunião sem avanço é barrado; com ele, salva.
  @IsTest
  static void snT5ReuniaoRealizadaDesqualificaAgoraNaoExigeMotivoReuniao() {
    User b = persona('sn5');
    Lead l = leadDoBdr(b, 'SN T5', 'Em contato');
    System.runAs(b) {
      update new Lead(Id = l.Id, SCO_Data_Reuniao_Realizada__c = Date.today().addDays(-1));
    }
    Lead desq = new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Sem orçamento no momento');

    Test.startTest();
    String bloqueado = erroComo(b, desq);
    desq.SCO_Motivo_Reuniao_Sem_Avanco__c = 'Cliente sem orçamento neste semestre.';
    String liberado = erroComo(b, desq);
    Test.stopTest();

    assertErro(bloqueado, MSG_REUNIAO_SEM_AVANCO);
    Assert.isNull(liberado, 'Com o motivo da reunião sem avanço deve salvar. Erro: ' + liberado);
    Lead depois = recarregar(l.Id);
    Assert.areEqual('Desqualificado', depois.Status, 'Status gravado');
    Assert.areEqual('Sem orçamento no momento', depois.SCO_Motivo_Desqualificacao__c, 'Motivo gravado');
  }

  // SN-T6. Motivo "Sem retorno" fora de Desqualificado é barrado (VR SCO_Motivo_Desqualif_So_Desqualificado).
  @IsTest
  static void snT6SemRetornoForaDeDesqualificadoBarrado() {
    User b = persona('sn6');
    Lead l = leadDoBdr(b, 'SN T6', 'Em contato');

    Test.startTest();
    String erro = erroComo(b, new Lead(Id = l.Id, SCO_Motivo_Desqualificacao__c = 'Sem retorno'));
    Test.stopTest();

    assertErro(erro, MSG_DESQ_SO_DESQUALIFICADO);
    Assert.isNull(recarregar(l.Id).SCO_Motivo_Desqualificacao__c, 'Motivo não gravado');
  }

  // SN-T7 (+T9 persona). Desqualificado com motivo de agora não volta a Novo e salva; o motivo continua gravado.
  @IsTest
  static void snT7DesqualificadoAgoraNaoVoltaANovo() {
    User b = persona('sn7');
    Lead l = leadDoBdr(b, 'SN T7', 'Em contato');
    System.runAs(b) {
      update new Lead(Id = l.Id, Status = 'Desqualificado', SCO_Motivo_Desqualificacao__c = 'Sem timing');
    }

    Test.startTest();
    String erro = erroComo(b, new Lead(Id = l.Id, Status = 'Novo'));
    Test.stopTest();

    Assert.isNull(erro, 'A desqualificação é reversível: voltar a Novo salva. Erro: ' + erro);
    Lead depois = recarregar(l.Id);
    Assert.areEqual('Novo', depois.Status, 'Status');
    Assert.areEqual('Sem timing', depois.SCO_Motivo_Desqualificacao__c, 'O motivo fica como histórico.');
  }
}
