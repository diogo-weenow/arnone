/**
 * CLICKUP-12157 — Testes do SCORodizioService (rodízio genérico por grupo
 * público com ponteiro por chave). Usa um grupo de teste via override: não
 * depende dos membros reais do SCO_Rodizio_BDR.
 */
@IsTest
private class SCORodizioServiceTest {
  private static final String CHAVE = 'SCO_TESTE_RODIZIO';
  private static final String GRUPO = 'SCO_Rodizio_Teste_Svc';

  @TestSetup
  static void setup() {
    System.runAs(new User(Id = UserInfo.getUserId())) {
      List<User> us = new List<User>();
      for (Integer i = 0; i < 3; i++) {
        String unico = String.valueOf(Math.abs(Crypto.getRandomInteger())) + i;
        us.add(
          new User(
            FirstName = 'Rodizio',
            LastName = 'Svc ' + i,
            Alias = ('rsvc' + i).left(8),
            Email = 'rodizio.svc' + i + '@arnone.invalid',
            Username = 'rodizio.svc.' + unico + '@arnone.rodizio.test.invalid',
            ProfileId = UserInfo.getProfileId(),
            TimeZoneSidKey = 'America/Sao_Paulo',
            LocaleSidKey = 'pt_BR',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'pt_BR'
          )
        );
      }
      insert us;
      Group g = new Group(Name = 'Rodizio Teste Svc', DeveloperName = GRUPO, Type = 'Regular');
      insert g;
      // Só os dois primeiros (por Id) entram no grupo; o terceiro fica fora.
      List<User> ordenados = usuariosOrdenados();
      insert new List<GroupMember>{
        new GroupMember(GroupId = g.Id, UserOrGroupId = ordenados[0].Id),
        new GroupMember(GroupId = g.Id, UserOrGroupId = ordenados[1].Id)
      };
    }
  }

  private static List<User> usuariosOrdenados() {
    return [
      SELECT Id
      FROM User
      WHERE Username LIKE 'rodizio.svc.%@arnone.rodizio.test.invalid'
      ORDER BY Id ASC
    ];
  }

  private static SOL_Distribuicao_Estado__c estado() {
    List<SOL_Distribuicao_Estado__c> es = [
      SELECT Id, Name, Chave__c, Ativo__c, Ultimo_Usuario__c, Total_Distribuido__c, Data_Ultima_Distribuicao__c, Inicio_Vigencia__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :CHAVE
    ];
    return es.isEmpty() ? null : es[0];
  }

  @IsTest
  static void criaEstadoQuandoAusente() {
    List<User> us = usuariosOrdenados();
    Assert.isNull(estado(), 'Pré-condição: sem estado para a chave.');

    Test.startTest();
    List<Id> r = SCORodizioService.proximos(CHAVE, GRUPO, 1);
    Test.stopTest();

    SOL_Distribuicao_Estado__c e = estado();
    Assert.isNotNull(e, 'O estado deve ser criado na primeira chamada.');
    Assert.areEqual(CHAVE, e.Name, 'Name igual à chave.');
    Assert.isTrue(e.Ativo__c, 'Estado criado ativo.');
    Assert.areEqual(new List<Id>{ us[0].Id }, r, 'Sem ponteiro, começa no menor Id.');
    Assert.areEqual(us[0].Id, e.Ultimo_Usuario__c, 'Ponteiro no último entregue.');
    Assert.areEqual(1, e.Total_Distribuido__c, 'Total soma a quantidade.');
    Assert.isNotNull(e.Data_Ultima_Distribuicao__c, 'Data da última distribuição gravada.');
    Assert.isNotNull(e.Inicio_Vigencia__c, 'Vigência gravada na criação.');
    Assert.isTrue(e.Inicio_Vigencia__c < System.now(), 'Vigência com folga no passado.');
    Assert.areEqual(e.Inicio_Vigencia__c, SCORodizioService.inicioVigencia(CHAVE), 'inicioVigencia lê o valor gravado.');
  }

  @IsTest
  static void vigenciaGravadaQuandoEstadoExisteSemEla() {
    insert new SOL_Distribuicao_Estado__c(Name = CHAVE, Chave__c = CHAVE, Ativo__c = true);
    Assert.isNull(SCORodizioService.inicioVigencia(CHAVE), 'Pré-condição: estado sem vigência.');
    Assert.isNull(SCORodizioService.inicioVigencia('Chave_Inexistente_12157'), 'Chave inexistente: null.');
    Assert.isNull(SCORodizioService.inicioVigencia(null), 'Chave nula: null.');

    Test.startTest();
    Datetime v = SCORodizioService.vigenciaComLock(CHAVE);
    Datetime v2 = SCORodizioService.vigenciaComLock(CHAVE);
    Test.stopTest();

    Assert.isNotNull(v, 'Vigência gravada sob lock na primeira chamada.');
    Assert.areEqual(v, v2, 'Segunda chamada não regrava a vigência.');
    Assert.areEqual(v, estado().Inicio_Vigencia__c, 'Persistida no registro.');
  }

  @IsTest
  static void quantidadeMaiorQueRosterDaVolta() {
    List<User> us = usuariosOrdenados();
    Test.startTest();
    List<Id> r = SCORodizioService.proximos(CHAVE, GRUPO, 3);
    Test.stopTest();

    Assert.areEqual(new List<Id>{ us[0].Id, us[1].Id, us[0].Id }, r, 'Com 2 membros e 3 registros: A, B, A.');
    Assert.areEqual(us[0].Id, estado().Ultimo_Usuario__c, 'Ponteiro no último entregue (A).');
    Assert.areEqual(3, estado().Total_Distribuido__c, 'Total = 3.');
  }

  @IsTest
  static void continuaDepoisDoPonteiro() {
    List<User> us = usuariosOrdenados();
    insert new SOL_Distribuicao_Estado__c(Name = CHAVE, Chave__c = CHAVE, Ativo__c = true, Ultimo_Usuario__c = us[0].Id, Total_Distribuido__c = 10);

    Test.startTest();
    List<Id> r = SCORodizioService.proximos(CHAVE, GRUPO, 2);
    Test.stopTest();

    Assert.areEqual(new List<Id>{ us[1].Id, us[0].Id }, r, 'Ponteiro em A: B, depois A.');
    Assert.areEqual(12, estado().Total_Distribuido__c, 'Total soma 2 ao valor anterior.');
  }

  @IsTest
  static void ponteiroForaDoGrupoUsaPrimeiroIdMaior() {
    List<User> us = usuariosOrdenados();
    // O terceiro usuário (maior Id) não está no grupo: não há Id maior no
    // roster, então volta ao início.
    insert new SOL_Distribuicao_Estado__c(Name = CHAVE, Chave__c = CHAVE, Ativo__c = true, Ultimo_Usuario__c = us[2].Id);
    List<Id> r1 = SCORodizioService.proximos(CHAVE, GRUPO, 1);
    Assert.areEqual(us[0].Id, r1[0], 'Sem Id maior que o ponteiro: volta ao início.');

    // Ponteiro fora do grupo, entre A e o fim: tira A do grupo e aponta para A.
    System.runAs(new User(Id = UserInfo.getUserId())) {
      delete [SELECT Id FROM GroupMember WHERE Group.DeveloperName = :GRUPO AND UserOrGroupId = :us[0].Id];
    }
    SOL_Distribuicao_Estado__c e = estado();
    e.Ultimo_Usuario__c = us[0].Id;
    update e;

    Test.startTest();
    List<Id> r2 = SCORodizioService.proximos(CHAVE, GRUPO, 2);
    Test.stopTest();
    Assert.areEqual(new List<Id>{ us[1].Id, us[1].Id }, r2, 'Ponteiro fora do grupo: primeiro Id maior (B), roster só com B.');
  }

  @IsTest
  static void vazioQuandoInativo() {
    List<User> us = usuariosOrdenados();
    insert new SOL_Distribuicao_Estado__c(Name = CHAVE, Chave__c = CHAVE, Ativo__c = false, Ultimo_Usuario__c = us[0].Id, Total_Distribuido__c = 5);

    Test.startTest();
    List<Id> r = SCORodizioService.proximos(CHAVE, GRUPO, 2);
    Test.stopTest();

    Assert.isTrue(r.isEmpty(), 'Estado inativo: lista vazia (contingência).');
    Assert.areEqual(us[0].Id, estado().Ultimo_Usuario__c, 'Ponteiro intocado.');
    Assert.areEqual(5, estado().Total_Distribuido__c, 'Total intocado.');
  }

  @IsTest
  static void vazioComGrupoInexistenteOuSemAtivos() {
    List<Id> inexistente = SCORodizioService.proximos(CHAVE, 'Grupo_Que_Nao_Existe_12157', 1);
    Assert.isTrue(inexistente.isEmpty(), 'Grupo inexistente: lista vazia.');

    List<User> us = usuariosOrdenados();
    System.runAs(new User(Id = UserInfo.getUserId())) {
      update new List<User>{ new User(Id = us[0].Id, IsActive = false), new User(Id = us[1].Id, IsActive = false) };
    }
    Test.startTest();
    List<Id> semAtivos = SCORodizioService.proximos(CHAVE, GRUPO, 1);
    Test.stopTest();
    Assert.isTrue(semAtivos.isEmpty(), 'Grupo sem usuário ativo: lista vazia.');
    Assert.isNull(estado().Ultimo_Usuario__c, 'Contingência não move o ponteiro.');
  }

  @IsTest
  static void overrideTrocaOGrupo() {
    List<User> us = usuariosOrdenados();
    SCORodizioService.grupoOverride = GRUPO;
    Test.startTest();
    List<Id> r = SCORodizioService.proximos(CHAVE, 'Grupo_Que_Nao_Existe_12157', 1);
    Test.stopTest();
    Assert.areEqual(new List<Id>{ us[0].Id }, r, 'Override substitui o grupo informado.');
  }

  @IsTest
  static void entradasInvalidasDevolvemVazio() {
    Assert.isTrue(SCORodizioService.proximos(null, GRUPO, 1).isEmpty(), 'Chave nula.');
    Assert.isTrue(SCORodizioService.proximos(CHAVE, GRUPO, 0).isEmpty(), 'Quantidade zero.');
    Assert.isNull(estado(), 'Entradas inválidas não criam estado.');
  }
}
