/**
 * CLICKUP-12161 — Executivo responsável automático do Lead S Company.
 * Cobre o Flow SCO_Definir_Executivo_Responsavel, o
 * SCOExecutivoResponsavelInvocable, o SCOExecutivoResponsavelService, a FLS do
 * campo por persona e a VR SCO_Executivo_Troca_So_Diretoria (liberações novas).
 *
 * Usa um grupo de teste via override (SCORodizioService.grupoOverride) com os
 * executivos X < Y por Id; não depende dos membros reais do
 * SCO_Rodizio_Executivo. Os Leads usam origem Lista_Outbound (fora do rodízio
 * de BDR do CLICKUP-12157), exceto nos cenários de ordem dos after-save.
 * O Status é mudado por DML direto (não depende de evento do CLICKUP-12162).
 */
@IsTest
private class SCOExecutivoResponsavelTest {
  private static final String GRUPO_TESTE = 'SCO_Rodizio_Teste_Exec';
  private static final String CHAVE = 'SCO_EXECUTIVO';
  private static final String PREFIXO = 'sco.exec12161.';
  private static final String DOMINIO = '@arnone.exec12161.test.invalid';
  private static final String CNPJ_FORMATADO = '12.345.678/0001-90';
  private static final String CNPJ_LEAD = '12345678000190';
  private static final String MSG_EXECUTIVO = 'Só a Diretora Comercial pode trocar o Executivo responsável.';

  // ---------------------------------------------------------------- setup

  @TestSetup
  static void setup() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      Id perfilPadrao = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id;
      Id perfilAdmin = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id;
      Map<String, Id> papeis = new Map<String, Id>();
      for (UserRole r : [
        SELECT Id, DeveloperName
        FROM UserRole
        WHERE DeveloperName IN ('Comercial_SCO', 'Diretoria_SCO')
      ]) {
        papeis.put(r.DeveloperName, r.Id);
      }
      List<User> us = new List<User>{
        usuario('bdr', perfilPadrao, papeis.get('Comercial_SCO')),
        usuario('execa', perfilPadrao, papeis.get('Comercial_SCO')),
        usuario('execb', perfilPadrao, papeis.get('Comercial_SCO')),
        usuario('execz', perfilPadrao, papeis.get('Comercial_SCO')),
        usuario('diretora', perfilPadrao, papeis.get('Diretoria_SCO')),
        usuario('admin', perfilAdmin, null)
      };
      insert us;

      Map<String, Id> ps = new Map<String, Id>();
      for (PermissionSet p : [
        SELECT Id, Name
        FROM PermissionSet
        WHERE Name IN ('PS_SCO_Comercial', 'PS_Cargo_Vendedor', 'PS_Cargo_Gestor')
      ]) {
        ps.put(p.Name, p.Id);
      }
      List<PermissionSetAssignment> psa = new List<PermissionSetAssignment>();
      for (User u : us) {
        if (u.Username.startsWith(PREFIXO + 'admin')) {
          continue;
        }
        psa.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.get('PS_SCO_Comercial')));
        psa.add(
          new PermissionSetAssignment(
            AssigneeId = u.Id,
            PermissionSetId = u.Username.startsWith(PREFIXO + 'diretora')
              ? ps.get('PS_Cargo_Gestor')
              : ps.get('PS_Cargo_Vendedor')
          )
        );
      }
      insert psa;

      Group g = new Group(Name = 'Rodizio Teste Exec', DeveloperName = GRUPO_TESTE, Type = 'Regular');
      insert g;
      List<GroupMember> gms = new List<GroupMember>();
      for (User u : executivos()) {
        gms.add(new GroupMember(GroupId = g.Id, UserOrGroupId = u.Id));
      }
      insert gms;
    }
  }

  private static User usuario(String apelido, Id perfil, Id papel) {
    String unico = String.valueOf(Math.abs(Crypto.getRandomInteger()));
    return new User(
      FirstName = 'Exec',
      LastName = apelido,
      Alias = ('x' + apelido).left(8),
      Email = apelido + '@arnone.invalid',
      Username = PREFIXO + apelido + '.' + unico + DOMINIO,
      ProfileId = perfil,
      UserRoleId = papel,
      TimeZoneSidKey = 'America/Sao_Paulo',
      LocaleSidKey = 'pt_BR',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'pt_BR'
    );
  }

  /** Executivos X e Y do grupo de teste, em ordem crescente de Id. */
  private static List<User> executivos() {
    return [
      SELECT Id
      FROM User
      WHERE Username LIKE :(PREFIXO + 'exec_.%') AND (NOT Username LIKE :(PREFIXO + 'execz%'))
      ORDER BY Id ASC
    ];
  }

  private static User persona(String apelido) {
    return [SELECT Id FROM User WHERE Username LIKE :(PREFIXO + apelido + '.%') LIMIT 1];
  }

  private static Id rt(String devName) {
    return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
  }

  private static void usarGrupoTeste() {
    SCORodizioService.grupoOverride = GRUPO_TESTE;
  }

  private static void ponteiro(Id usuarioId) {
    insert new SOL_Distribuicao_Estado__c(
      Name = CHAVE,
      Chave__c = CHAVE,
      Ativo__c = true,
      Ultimo_Usuario__c = usuarioId,
      Total_Distribuido__c = 0,
      Inicio_Vigencia__c = System.now().addDays(-1)
    );
  }

  private static SOL_Distribuicao_Estado__c estado() {
    List<SOL_Distribuicao_Estado__c> es = [
      SELECT Id, Ultimo_Usuario__c, Total_Distribuido__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :CHAVE
    ];
    return es.isEmpty() ? null : es[0];
  }

  private static Lead novoLead(Integer i, String cnpj) {
    return new Lead(
      RecordTypeId = rt('SCO'),
      FirstName = 'Exec',
      LastName = 'Lead 12161 ' + i,
      Company = 'Empresa Exec 12161 ' + i,
      Email = 'lead12161.' + i + '.' + Math.abs(Crypto.getRandomInteger()) + '@exec12161.invalid',
      LeadSource = 'Lista_Outbound',
      Status = 'Novo',
      CNPJ__c = cnpj
    );
  }

  /** Lead SCO criado pelo BDR (dono), ainda em "Novo". */
  private static Lead leadDoBdr(Integer i, String cnpj) {
    Lead l = novoLead(i, cnpj);
    System.runAs(persona('bdr')) {
      insert l;
    }
    return l;
  }

  private static Lead paraReuniao(Id leadId) {
    return new Lead(
      Id = leadId,
      Status = 'Reunião agendada',
      SCO_Data_Reuniao_Agendada__c = System.now().addDays(2)
    );
  }

  private static Id executivoAtual(Id leadId) {
    return [SELECT SCO_Executivo_Responsavel__c FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE]
    .SCO_Executivo_Responsavel__c;
  }

  private static Account contaCliente(String nome, String cnpj, Date clienteDesde, Id executivo) {
    Account a = new Account(
      Name = nome,
      CNPJ__c = cnpj,
      SCO_Cliente_Desde__c = clienteDesde,
      SCO_Executivo__c = executivo
    );
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert a;
    }
    return a;
  }

  private static String erroAoAtualizar(Lead l) {
    try {
      update l;
      return null;
    } catch (DmlException e) {
      return e.getMessage();
    }
  }

  // ---------------------------------------------------------------- cenários

  // T1. Conta cliente com o mesmo CNPJ e Executivo X -> X; ponteiro inalterado.
  @IsTest
  static void t01ContaClienteDefineExecutivo() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[1].Id);
    contaCliente('Conta Cliente 12161 T1', CNPJ_FORMATADO, Date.today().addDays(-1), x[0].Id);
    Lead l = leadDoBdr(1, CNPJ_LEAD);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(x[0].Id, executivoAtual(l.Id), 'Prioridade 1: executivo da Conta cliente.');
    Assert.areEqual(x[1].Id, estado().Ultimo_Usuario__c, 'Prioridade 1 não move o ponteiro.');
    Assert.areEqual(0, estado().Total_Distribuido__c, 'Nada distribuído pelo rodízio.');
  }

  // T2. Mesma Conta sem "Cliente desde" -> rodízio.
  @IsTest
  static void t02ContaNaoClienteVaiParaRodizio() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    contaCliente('Conta Cliente 12161 T2', CNPJ_FORMATADO, null, persona('execz').Id);
    Lead l = leadDoBdr(2, CNPJ_LEAD);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(x[1].Id, executivoAtual(l.Id), 'Conta sem Cliente desde: rodízio (ponteiro em X -> Y).');
  }

  // T3. Executivo da Conta inativo -> rodízio.
  @IsTest
  static void t03ExecutivoDaContaInativoVaiParaRodizio() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    User z = persona('execz');
    contaCliente('Conta Cliente 12161 T3', CNPJ_FORMATADO, Date.today().addDays(-10), z.Id);
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new User(Id = z.Id, IsActive = false);
    }
    Lead l = leadDoBdr(3, CNPJ_LEAD);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(x[1].Id, executivoAtual(l.Id), 'Executivo da Conta inativo: rodízio.');
  }

  // T4. Rodízio com X e Y e ponteiro em X -> Y.
  @IsTest
  static void t04RodizioPonteiroEmXVaiParaY() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = leadDoBdr(4, null);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(x[1].Id, executivoAtual(l.Id), 'Ponteiro em X: o próximo é Y.');
    Assert.areEqual(x[1].Id, estado().Ultimo_Usuario__c, 'Ponteiro avança para Y.');
    Assert.areEqual(1, estado().Total_Distribuido__c, 'Total soma 1.');
  }

  // T5. Y removido do grupo e ponteiro em X -> X.
  @IsTest
  static void t05ExecutivoRemovidoDoGrupo() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    System.runAs(new User(Id = UserInfo.getUserId())) {
      delete [SELECT Id FROM GroupMember WHERE Group.DeveloperName = :GRUPO_TESTE AND UserOrGroupId = :x[1].Id];
    }
    Lead l = leadDoBdr(5, null);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(x[0].Id, executivoAtual(l.Id), 'Só X no grupo: volta a X.');
  }

  // T6. Lead sem CNPJ -> rodízio (com Conta cliente existente de outro CNPJ).
  @IsTest
  static void t06LeadSemCnpjVaiParaRodizio() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[1].Id);
    contaCliente('Conta Cliente 12161 T6', CNPJ_FORMATADO, Date.today().addDays(-1), persona('execz').Id);
    Lead l = leadDoBdr(6, null);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(x[0].Id, executivoAtual(l.Id), 'Sem CNPJ: rodízio (ponteiro em Y volta a X).');
  }

  // T7. Executivo preenchido pela Diretora antes da reunião -> inalterado.
  @IsTest
  static void t07ExecutivoJaPreenchidoNaoMuda() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    User z = persona('execz');
    Lead l = leadDoBdr(7, null);
    System.runAs(persona('diretora')) {
      update new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = z.Id);
    }

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Test.stopTest();

    Assert.areEqual(z.Id, executivoAtual(l.Id), 'Executivo já preenchido não é trocado.');
    Assert.areEqual(x[0].Id, estado().Ultimo_Usuario__c, 'Ponteiro não anda.');
  }

  // T8. Grupo vazio -> Executivo vazio, um e-mail, Lead salvo.
  @IsTest
  static void t08GrupoVazioSemExecutivoComEmail() {
    usarGrupoTeste();
    System.runAs(new User(Id = UserInfo.getUserId())) {
      delete [SELECT Id FROM GroupMember WHERE Group.DeveloperName = :GRUPO_TESTE];
    }
    Lead l = leadDoBdr(8, null);
    Integer emails;

    Test.startTest();
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    emails = Limits.getEmailInvocations();
    Test.stopTest();

    Assert.isNull(executivoAtual(l.Id), 'Sem executivo disponível: campo vazio.');
    Assert.areEqual(1, emails, 'Um e-mail por transação para a Diretoria_SCO.');
    Assert.areEqual(
      'Reunião agendada',
      [SELECT Status FROM Lead WHERE Id = :l.Id].Status,
      'O Lead é salvo normalmente.'
    );
  }

  // T8b. Erro inesperado -> nada preenchido, ponteiro intacto, e-mail tentado, Lead salvo.
  @IsTest
  static void t08bErroNaoImpedeSalvamento() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = leadDoBdr(81, null);
    Integer emails;

    Test.startTest();
    SCOExecutivoResponsavelService.forcarErro = true;
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    emails = Limits.getEmailInvocations();
    Test.stopTest();

    Assert.isNull(executivoAtual(l.Id), 'Em erro nada é preenchido.');
    Assert.areEqual(x[0].Id, estado().Ultimo_Usuario__c, 'Rollback: ponteiro não anda.');
    Assert.areEqual(1, emails, 'O aviso é tentado no erro.');
    Assert.areEqual('Reunião agendada', [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'Lead salvo.');
  }

  // T9. FLS: BDR somente leitura; Diretora edita.
  @IsTest
  static void t09FlsPorPersona() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = leadDoBdr(9, null);
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Assert.areEqual(x[1].Id, executivoAtual(l.Id), 'Pré-condição: executivo Y pelo rodízio.');

    Boolean bdrAtualiza;
    String erroBdr;
    Boolean diretoraAtualiza;
    String erroDiretora;
    Test.startTest();
    System.runAs(persona('bdr')) {
      bdrAtualiza = Schema.SObjectType.Lead.fields.SCO_Executivo_Responsavel__c.isUpdateable();
      try {
        Database.update(new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = x[0].Id), AccessLevel.USER_MODE);
      } catch (Exception e) {
        erroBdr = e.getMessage();
      }
    }
    System.runAs(persona('diretora')) {
      diretoraAtualiza = Schema.SObjectType.Lead.fields.SCO_Executivo_Responsavel__c.isUpdateable();
      try {
        Database.update(new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = x[0].Id), AccessLevel.USER_MODE);
      } catch (Exception e) {
        erroDiretora = e.getMessage();
      }
    }
    Test.stopTest();

    Assert.isFalse(bdrAtualiza, 'BDR vê o Executivo somente leitura.');
    Assert.isNotNull(erroBdr, 'Update em USER_MODE do BDR deve falhar.');
    Assert.isTrue(diretoraAtualiza, 'Diretora edita o Executivo (PS_Cargo_Gestor).');
    Assert.isNull(erroDiretora, 'Troca pela Diretora salva. Obtido: ' + erroDiretora);
    Assert.areEqual(x[0].Id, executivoAtual(l.Id), 'Executivo trocado pela Diretora.');
  }

  // T10. Diretora apaga o Executivo com o Lead em "Reunião agendada" -> continua vazio.
  @IsTest
  static void t10DiretoraApagaContinuaVazio() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = leadDoBdr(10, null);
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Assert.isNotNull(executivoAtual(l.Id), 'Pré-condição: executivo preenchido.');

    Test.startTest();
    System.runAs(persona('diretora')) {
      update new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = null);
    }
    System.runAs(persona('bdr')) {
      update new Lead(Id = l.Id, Description = 'Edição posterior 12161');
    }
    Test.stopTest();

    Assert.isNull(executivoAtual(l.Id), 'Apagado pela Diretora não é preenchido de novo.');
    Assert.areEqual(1, estado().Total_Distribuido__c, 'Rodízio não anda de novo.');
  }

  // T11. VR: admin sem papel e sem PS_Admin é recusado; com PS_Admin salva.
  @IsTest
  static void t11VrLiberaCustomPermission() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = leadDoBdr(11, null);
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    User adm = persona('admin');

    String erroSemPs;
    String erroComPs;
    Test.startTest();
    System.runAs(adm) {
      erroSemPs = erroAoAtualizar(new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = x[0].Id));
    }
    System.runAs(new User(Id = UserInfo.getUserId())) {
      insert new PermissionSetAssignment(
        AssigneeId = adm.Id,
        PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'PS_Admin'].Id
      );
    }
    System.runAs(adm) {
      erroComPs = erroAoAtualizar(new Lead(Id = l.Id, SCO_Executivo_Responsavel__c = x[0].Id));
    }
    Test.stopTest();

    Assert.isTrue(erroSemPs != null && erroSemPs.contains(MSG_EXECUTIVO), 'Sem PS_Admin recusa. Obtido: ' + erroSemPs);
    Assert.isNull(erroComPs, 'Com PS_Admin (SCO_Trocar_Executivo) salva. Obtido: ' + erroComPs);
    Assert.areEqual(x[0].Id, executivoAtual(l.Id), 'Troca gravada.');
  }

  // T12. Lead criado já em "Reunião agendada" -> preenchido.
  @IsTest
  static void t12CriadoJaEmReuniao() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = novoLead(12, null);
    l.Status = 'Reunião agendada';
    l.SCO_Data_Reuniao_Agendada__c = System.now().addDays(1);

    Test.startTest();
    System.runAs(persona('bdr')) {
      insert l;
    }
    Test.stopTest();

    Assert.areEqual(x[1].Id, executivoAtual(l.Id), 'Criado em Reunião agendada: Y.');
  }

  // T13. Sai e volta para "Reunião agendada" com Executivo preenchido -> inalterado.
  @IsTest
  static void t13SaiEVoltaMantemExecutivo() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = leadDoBdr(13, null);
    System.runAs(persona('bdr')) {
      update paraReuniao(l.Id);
    }
    Id antes = executivoAtual(l.Id);

    Test.startTest();
    System.runAs(persona('bdr')) {
      update new Lead(Id = l.Id, Status = 'Em contato');
      update new Lead(Id = l.Id, Status = 'Reunião agendada');
    }
    Test.stopTest();

    Assert.areEqual(x[1].Id, antes, 'Pré-condição: Y.');
    Assert.areEqual(antes, executivoAtual(l.Id), 'Volta com Executivo preenchido: inalterado.');
    Assert.areEqual(1, estado().Total_Distribuido__c, 'Rodízio não anda de novo.');
  }

  // T14. Lote misto: 2 com Conta cliente e 3 sem -> Z, Z e Y, X, Y; ponteiro anda 3.
  @IsTest
  static void t14LoteMisto() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    User z = persona('execz');
    contaCliente('Conta Cliente 12161 T14a', '11.111.111/0001-11', Date.today().addDays(-5), z.Id);
    contaCliente('Conta Cliente 12161 T14b', '22.222.222/0001-22', Date.today().addDays(-5), z.Id);
    List<Lead> leads = new List<Lead>{
      novoLead(141, '11111111000111'),
      novoLead(142, '22222222000122'),
      novoLead(143, null),
      novoLead(144, null),
      novoLead(145, '99999999000199')
    };
    System.runAs(persona('bdr')) {
      insert leads;
    }

    List<Lead> mover = new List<Lead>();
    for (Lead l : leads) {
      mover.add(paraReuniao(l.Id));
    }
    Test.startTest();
    System.runAs(persona('bdr')) {
      update mover;
    }
    Test.stopTest();

    Assert.areEqual(z.Id, executivoAtual(leads[0].Id), 'Conta cliente A: executivo da Conta.');
    Assert.areEqual(z.Id, executivoAtual(leads[1].Id), 'Conta cliente B: executivo da Conta.');
    List<Lead> rodizio = [
      SELECT Id, SCO_Executivo_Responsavel__c
      FROM Lead
      WHERE Id IN :new List<Id>{ leads[2].Id, leads[3].Id, leads[4].Id }
      WITH SYSTEM_MODE
      ORDER BY LastModifiedDate ASC, Id ASC
    ];
    Assert.areEqual(x[1].Id, rodizio[0].SCO_Executivo_Responsavel__c, '1º do rodízio: Y.');
    Assert.areEqual(x[0].Id, rodizio[1].SCO_Executivo_Responsavel__c, '2º do rodízio: X.');
    Assert.areEqual(x[1].Id, rodizio[2].SCO_Executivo_Responsavel__c, '3º do rodízio: Y.');
    Assert.areEqual(3, estado().Total_Distribuido__c, 'O ponteiro anda 3.');
    Assert.areEqual(x[1].Id, estado().Ultimo_Usuario__c, 'Ponteiro termina em Y.');
  }

  // T15. Volume: 200 Leads para "Reunião agendada" -> 100/100, sem erro de limite.
  @IsTest
  static void t15Volume200() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[1].Id);
    List<Lead> leads = new List<Lead>();
    for (Integer i = 0; i < 200; i++) {
      leads.add(novoLead(1500 + i, null));
    }
    insert leads;
    List<Lead> mover = new List<Lead>();
    for (Lead l : leads) {
      mover.add(paraReuniao(l.Id));
    }

    Test.startTest();
    update mover;
    Test.stopTest();

    Integer deX = 0;
    Integer deY = 0;
    for (Lead l : [SELECT SCO_Executivo_Responsavel__c FROM Lead WHERE Id IN :leads WITH SYSTEM_MODE]) {
      if (l.SCO_Executivo_Responsavel__c == x[0].Id) {
        deX++;
      } else if (l.SCO_Executivo_Responsavel__c == x[1].Id) {
        deY++;
      }
    }
    Assert.areEqual(100, deX, '100 para X.');
    Assert.areEqual(100, deY, '100 para Y.');
    Assert.areEqual(200, estado().Total_Distribuido__c, 'Ponteiro anda 200.');
  }

  // T16. Lead RT SOL em "Reunião agendada" -> nada acontece.
  @IsTest
  static void t16OutraUnidadeNaoAfetada() {
    usarGrupoTeste();
    Lead l = new Lead(
      RecordTypeId = rt('SOL'),
      LastName = 'Lead SOL 12161',
      Company = 'Empresa SOL 12161',
      Status = 'Recebido - MQL',
      CNPJ__c = '11.222.333/0001-81'
    );
    insert l;

    Test.startTest();
    update new Lead(
      Id = l.Id,
      Status = 'Reunião agendada',
      SCO_Data_Reuniao_Agendada__c = System.now().addDays(1)
    );
    Test.stopTest();

    Assert.isNull(executivoAtual(l.Id), 'Lead SOL não recebe Executivo S Company.');
    Assert.isNull(estado(), 'Rodízio de executivos não é tocado.');
  }

  // O1. Ordem dos after-save: inbound criado já em "Reunião agendada" (rodízio
  // do BDR + executivo na mesma transação), sem regra de atribuição.
  @IsTest
  static void o1InboundCriadoEmReuniaoRodizioBdrEExecutivo() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = novoLead(901, null);
    l.LeadSource = 'Pago';
    l.Status = 'Reunião agendada';
    l.SCO_Data_Reuniao_Agendada__c = System.now().addDays(1);

    Test.startTest();
    insert l;
    Test.stopTest();

    Lead d = [SELECT OwnerId, SCO_Distribuicao__c, SCO_Executivo_Responsavel__c FROM Lead WHERE Id = :l.Id WITH SYSTEM_MODE];
    Set<Id> grupo = new Set<Id>{ x[0].Id, x[1].Id };
    Assert.areEqual('Rodízio', d.SCO_Distribuicao__c, 'Rodízio de BDR rodou na mesma transação.');
    Assert.isTrue(grupo.contains(d.OwnerId), 'Dono vem do rodízio de BDR.');
    Assert.areEqual(x[1].Id, d.SCO_Executivo_Responsavel__c, 'Executivo vem do rodízio de executivos (X -> Y).');
  }

  // O2. Inbound criado já em "Reunião agendada" COM regra de atribuição (canal
  // real de formulário/integração: a regra regrava o Lead e zera o RT, e o
  // Lead_AfterCreate_DefinirUnidade devolve o RT SCO).
  @IsTest
  static void o2InboundComRegraDeAtribuicao() {
    usarGrupoTeste();
    List<User> x = executivos();
    ponteiro(x[0].Id);
    Lead l = novoLead(902, null);
    l.LeadSource = 'Pago';
    l.Status = 'Reunião agendada';
    l.SCO_Data_Reuniao_Agendada__c = System.now().addDays(1);
    l.Unidade_Origem__c = 'SCO';
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.assignmentRuleHeader.useDefaultRule = true;
    l.setOptions(dmo);

    Test.startTest();
    System.runAs(persona('admin')) {
      insert l;
    }
    Test.stopTest();

    Lead d = [
      SELECT OwnerId, RecordType.DeveloperName, SCO_Distribuicao__c, SCO_Executivo_Responsavel__c
      FROM Lead
      WHERE Id = :l.Id
      WITH SYSTEM_MODE
    ];
    Assert.areEqual('SCO', d.RecordType.DeveloperName, 'RT SCO restaurado.');
    Assert.areEqual(x[1].Id, d.SCO_Executivo_Responsavel__c, 'Executivo preenchido mesmo com a regra de atribuição.');
  }
}
