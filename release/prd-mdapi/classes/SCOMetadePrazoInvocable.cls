/**
 * CLICKUP-12145 (US-07) — Momento da METADE do prazo em horas úteis, para o
 * alerta por e-mail das tarefas da S Company (flow
 * SCO_Tarefa_Calcular_Alerta_Metade).
 *
 * momento = BusinessHours.add(bh, inicio, BusinessHours.diff(bh, inicio, prazo) / 2)
 *
 * Customização aprovada (A-03): fórmula de Flow não conta horas de expediente
 * nem feriados; `BusinessHours.diff`/`add` só existem em Apex. Classe própria
 * para não alterar SCOPrazoHorasUteisInvocable (CLICKUP-12144/12159).
 *
 * Prazo anterior ou igual ao início devolve o próprio início. Sem DML; uma
 * consulta de Business Hours por transação (cache estático por nome).
 */
public with sharing class SCOMetadePrazoInvocable {
  /** Id do Business Hours ativo por nome; nome ausente do mapa = ainda não consultado. */
  private static Map<String, Id> cacheHorario = new Map<String, Id>();

  /** Business Hours ausente/inativo ou entrada sem início/prazo. */
  public class MetadePrazoException extends Exception {
  }

  /** Entrada da ação. */
  public class Entrada {
    @InvocableVariable(label='Início' description='Instante de criação da tarefa.' required=true)
    public Datetime inicio;

    @InvocableVariable(label='Prazo' description='Vencimento da tarefa (SCO_Prazo__c).' required=true)
    public Datetime prazo;

    @InvocableVariable(
      label='Nome do horário comercial'
      description='Nome do Business Hours. Padrão: S Company - Horário Comercial.'
      required=false
    )
    public String nomeHorarioComercial;
  }

  /** Saída da ação. */
  public class Saida {
    @InvocableVariable(label='Momento da metade do prazo' description='Início + metade das horas úteis até o prazo.')
    public Datetime momento;
  }

  /**
   * Calcula o momento da metade do prazo de cada entrada, na mesma ordem.
   *
   * @param entradas uma por interview do Flow
   * @return momento de cada entrada
   * @throws MetadePrazoException se o Business Hours não existir/estiver
   *   inativo, ou se faltar início ou prazo
   */
  @InvocableMethod(
    label='S Company — Momento da metade do prazo'
    description='CLICKUP-12145. Devolve o início somado à metade das horas úteis (Business Hours S Company, feriados inclusos) entre o início e o prazo.'
    category='S Company'
  )
  public static List<Saida> calcular(List<Entrada> entradas) {
    Set<String> nomes = new Set<String>();
    for (Entrada e : entradas) {
      nomes.add(nomeEfetivo(e));
    }
    resolverHorarios(nomes);

    List<Saida> saidas = new List<Saida>();
    for (Entrada e : entradas) {
      saidas.add(calcularUma(e));
    }
    return saidas;
  }

  private static Saida calcularUma(Entrada e) {
    String nome = nomeEfetivo(e);
    Id bhId = cacheHorario.get(nome);
    if (bhId == null) {
      throw new MetadePrazoException(
        'Horário comercial "' + nome + '" não encontrado ou inativo. Peça ao administrador para revisar o Business Hours.'
      );
    }
    if (e.inicio == null || e.prazo == null) {
      throw new MetadePrazoException('Informe o início e o prazo para calcular a metade do prazo.');
    }
    Saida s = new Saida();
    if (e.prazo <= e.inicio) {
      s.momento = e.inicio;
      return s;
    }
    Long uteis = BusinessHours.diff(bhId, e.inicio, e.prazo);
    s.momento = BusinessHours.add(bhId, e.inicio, uteis / 2);
    return s;
  }

  private static String nomeEfetivo(Entrada e) {
    return String.isBlank(e.nomeHorarioComercial) ? SCOPrazoHorasUteisInvocable.HORARIO_PADRAO : e.nomeHorarioComercial;
  }

  /**
   * Uma consulta por transação para os nomes ainda não resolvidos. SYSTEM_MODE:
   * Business Hours é configuração da org, não dado de negócio.
   */
  private static void resolverHorarios(Set<String> nomes) {
    Set<String> pendentes = new Set<String>();
    for (String n : nomes) {
      if (!cacheHorario.containsKey(n)) {
        pendentes.add(n);
      }
    }
    if (pendentes.isEmpty()) {
      return;
    }
    for (String n : pendentes) {
      cacheHorario.put(n, null);
    }
    for (BusinessHours bh : [
      SELECT Id, Name
      FROM BusinessHours
      WHERE Name IN :pendentes AND IsActive = TRUE
      WITH SYSTEM_MODE
    ]) {
      cacheHorario.put(bh.Name, bh.Id);
    }
  }
}
