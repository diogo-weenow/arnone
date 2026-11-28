/**
 * CLICKUP-12157 — Rodízio genérico (round-robin) de usuários de um grupo
 * público, com ponteiro persistido por chave.
 *
 * Serviço reutilizável: devolve, em ordem, os usuários que recebem os próximos
 * N registros de uma distribuição. Não conhece o objeto distribuído; quem chama
 * decide o que fazer com os Ids (o CLICKUP-12161 reutiliza esta assinatura).
 *
 * Infraestrutura interna executada em CONTEXTO DE SISTEMA. A classe não faz
 * `WITH USER_MODE` / `stripInaccessible` de propósito: precisa ler o grupo, os
 * membros e o registro de estado independentemente de quem dispara a
 * distribuição (integração, Automated Process, usuário sem permissão no objeto
 * de estado). `without sharing` controla apenas o compartilhamento em nível de
 * registro; não tem efeito sobre CRUD ou FLS.
 *
 * Premissas:
 * - Estado: um registro de `SOL_Distribuicao_Estado__c` por `Chave__c`
 *   (Unique). O objeto é compartilhado e não é alterado; se o registro da
 *   chave não existir, é criado ativo, com `Name` e `Chave__c` iguais à chave.
 * - Concorrência: o estado é lido com FOR UPDATE antes de escolher o usuário. O
 *   lock vale até o commit, então duas transações simultâneas nunca leem o
 *   mesmo ponteiro.
 * - Roster: membros DIRETOS, do tipo usuário e ATIVOS do grupo público
 *   informado (Type = 'Regular'). Grupos, papéis e filas aninhados ficam de
 *   fora. Ordem determinística por User.Id crescente (ordem do banco).
 * - Próximo usuário: o primeiro Id maior que o ponteiro (`Ultimo_Usuario__c`);
 *   se não houver, volta ao início. Vale também quando o ponteiro saiu do grupo
 *   ou foi desativado.
 * - Lista vazia = contingência: estado inativo (`Ativo__c = false`), grupo
 *   inexistente ou sem usuário ativo. Nesse caso o ponteiro não é tocado.
 * - Vigência (`Inicio_Vigencia__c`): gravada quando o estado da chave é criado,
 *   ou na primeira chamada com lock se o registro existir sem ela, com
 *   `System.now().addMinutes(-1)` (a folga cobre o registro criado na mesma
 *   transação). Quem chama usa a vigência para não reinterpretar dado antigo.
 */
public without sharing class SCORodizioService {
  /** Prefixo de chave do objeto User (membro direto do tipo usuário). */
  private static final Schema.SObjectType TIPO_USUARIO = User.SObjectType;

  /**
   * Troca o grupo nos testes, para que eles não dependam dos membros reais do
   * grupo de produção.
   */
  @TestVisible
  private static String grupoOverride;

  /**
   * Devolve, em ordem, os usuários que recebem os próximos `quantidade`
   * registros e avança o ponteiro da chave na mesma transação.
   *
   * Bulk-safe: número fixo de consultas e no máximo um DML de estado, qualquer
   * que seja a quantidade.
   *
   * @param chave valor de `Chave__c` do registro de estado (ex.: 'SCO_BDR').
   * @param grupoDeveloperName DeveloperName do grupo público do rodízio.
   * @param quantidade número de registros a distribuir.
   * @return lista com `quantidade` Ids de usuário, ou lista vazia
   *   (contingência: estado inativo ou grupo sem usuário ativo).
   */
  public static List<Id> proximos(
    String chave,
    String grupoDeveloperName,
    Integer quantidade
  ) {
    List<Id> resultado = new List<Id>();
    if (String.isBlank(chave) || quantidade == null || quantidade <= 0) {
      return resultado;
    }

    SOL_Distribuicao_Estado__c estado = bloquearOuCriarEstado(chave);
    if (estado.Ativo__c != true) {
      return resultado;
    }

    String grupo = String.isNotBlank(grupoOverride)
      ? grupoOverride
      : grupoDeveloperName;
    Set<Id> membros = membrosDiretosUsuario(grupo);
    if (membros.isEmpty()) {
      return resultado;
    }

    // Uma única consulta ordenada traz o roster ativo e, se for o caso, o
    // próprio ponteiro (mesmo inativo ou fora do grupo). A posição do ponteiro
    // nessa ordem define o início, sem comparar Ids como texto em Apex.
    Set<Id> consultar = new Set<Id>(membros);
    Id ponteiro = estado.Ultimo_Usuario__c;
    if (ponteiro != null) {
      consultar.add(ponteiro);
    }
    List<Id> roster = new List<Id>();
    Integer inicio = 0;
    for (User u : [
      SELECT Id, IsActive
      FROM User
      WHERE Id IN :consultar
      ORDER BY Id ASC
    ]) {
      Boolean noRoster = u.IsActive && membros.contains(u.Id);
      if (noRoster) {
        roster.add(u.Id);
      }
      if (u.Id == ponteiro) {
        // Início = quantidade de usuários do roster com Id <= ponteiro, ou
        // seja, o índice do primeiro Id maior que o ponteiro.
        inicio = roster.size();
      }
    }
    if (roster.isEmpty()) {
      return resultado;
    }

    Integer n = roster.size();
    for (Integer i = 0; i < quantidade; i++) {
      resultado.add(roster[Math.mod(inicio + i, n)]);
    }

    estado.Ultimo_Usuario__c = resultado[resultado.size() - 1];
    estado.Total_Distribuido__c =
      (estado.Total_Distribuido__c == null ? 0 : estado.Total_Distribuido__c) +
      quantidade;
    estado.Data_Ultima_Distribuicao__c = System.now();
    update estado;

    return resultado;
  }

  /**
   * Início de vigência da chave, SEM lock. Serve de pré-filtro barato para
   * quem chama. Devolve null quando o estado não existe ou ainda não tem
   * vigência gravada (a primeira chamada com lock a grava).
   *
   * @param chave valor de `Chave__c` do registro de estado.
   */
  public static Datetime inicioVigencia(String chave) {
    if (String.isBlank(chave)) {
      return null;
    }
    List<SOL_Distribuicao_Estado__c> estados = [
      SELECT Inicio_Vigencia__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :chave
      LIMIT 1
    ];
    return estados.isEmpty() ? null : estados[0].Inicio_Vigencia__c;
  }

  /**
   * Trava o estado da chave com FOR UPDATE (criando-o, se preciso), garante a
   * vigência gravada e a devolve. Depois desta chamada, quem chama pode
   * revalidar seus registros com a vigência confirmada sob lock; o lock vale
   * até o commit, inclusive para o `proximos` da mesma transação.
   *
   * @param chave valor de `Chave__c` do registro de estado.
   * @return início de vigência confirmado.
   */
  public static Datetime vigenciaComLock(String chave) {
    return bloquearOuCriarEstado(chave).Inicio_Vigencia__c;
  }

  /**
   * Lê o estado da chave com FOR UPDATE. Se não existir, cria (ativo, com
   * vigência). Se existir sem vigência, grava a vigência sob o lock. Se a
   * criação colidir no índice único de `Chave__c` (outra transação criou ao
   * mesmo tempo), consulta de novo com FOR UPDATE.
   */
  @TestVisible
  private static SOL_Distribuicao_Estado__c bloquearOuCriarEstado(
    String chave
  ) {
    List<SOL_Distribuicao_Estado__c> estados = consultarEstado(chave);
    if (!estados.isEmpty()) {
      return garantirVigencia(estados[0]);
    }

    SOL_Distribuicao_Estado__c novo = new SOL_Distribuicao_Estado__c(
      Name = chave,
      Chave__c = chave,
      Ativo__c = true,
      Total_Distribuido__c = 0,
      Inicio_Vigencia__c = novaVigencia()
    );
    Database.SaveResult sr = Database.insert(novo, false);
    if (sr.isSuccess()) {
      return novo;
    }
    for (Database.Error erro : sr.getErrors()) {
      if (erro.getStatusCode() == StatusCode.DUPLICATE_VALUE) {
        estados = consultarEstado(chave);
        if (!estados.isEmpty()) {
          return garantirVigencia(estados[0]);
        }
      }
    }
    throw new RodizioException(
      'Não foi possível obter o estado do rodízio "' +
        chave +
        '": ' +
        sr.getErrors()[0].getMessage()
    );
  }

  /** Vigência nova: agora menos 1 minuto (cobre o registro da transação). */
  private static Datetime novaVigencia() {
    return System.now().addMinutes(-1);
  }

  /** Estado já travado sem vigência: grava a vigência no mesmo lock. */
  private static SOL_Distribuicao_Estado__c garantirVigencia(
    SOL_Distribuicao_Estado__c estado
  ) {
    if (estado.Inicio_Vigencia__c == null) {
      estado.Inicio_Vigencia__c = novaVigencia();
      update new SOL_Distribuicao_Estado__c(
        Id = estado.Id,
        Inicio_Vigencia__c = estado.Inicio_Vigencia__c
      );
    }
    return estado;
  }

  private static List<SOL_Distribuicao_Estado__c> consultarEstado(
    String chave
  ) {
    return [
      SELECT
        Id,
        Chave__c,
        Ativo__c,
        Inicio_Vigencia__c,
        Ultimo_Usuario__c,
        Total_Distribuido__c,
        Data_Ultima_Distribuicao__c
      FROM SOL_Distribuicao_Estado__c
      WHERE Chave__c = :chave
      FOR UPDATE
    ];
  }

  /** Membros diretos do tipo usuário do grupo público (sem filtrar ativos). */
  private static Set<Id> membrosDiretosUsuario(String grupoDeveloperName) {
    Set<Id> ids = new Set<Id>();
    if (String.isBlank(grupoDeveloperName)) {
      return ids;
    }
    for (GroupMember gm : [
      SELECT UserOrGroupId
      FROM GroupMember
      WHERE
        Group.DeveloperName = :grupoDeveloperName
        AND Group.Type = 'Regular'
    ]) {
      if (gm.UserOrGroupId.getSObjectType() == TIPO_USUARIO) {
        ids.add(gm.UserOrGroupId);
      }
    }
    return ids;
  }

  /** Falha de infraestrutura do estado do rodízio. */
  public class RodizioException extends Exception {
  }
}
