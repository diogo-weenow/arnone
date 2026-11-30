/**
 * CLICKUP-12144 — Soma de HORAS ÚTEIS sobre o Business Hours da S Company,
 * exposta como ação invocável para os Flows SCO_Tarefa_* (e, depois, US-07,
 * US-14 e US-16). Customização aprovada (A-03): fórmula de Flow não soma horas
 * de expediente nem considera feriados; `BusinessHours.add` só existe em Apex.
 *
 * Regra do prazo:
 *   - origem fora do expediente começa a contar na próxima abertura;
 *   - vencimento que cai exatamente na virada do expediente fica no FECHAMENTO
 *     do dia (17h), não na abertura do dia útil seguinte (8h). Por isso soma
 *     `horas` menos 1 minuto e acrescenta o minuto depois: o último minuto
 *     sempre termina dentro de um período de expediente;
 *   - os segundos da origem são zerados antes da soma;
 *   - `dataOrigem` (Date), quando informada, vira 23h59 dessa data em
 *     America/Sao_Paulo e tem precedência sobre `origem`;
 *   - CLICKUP-12159: `contarDoFimDoDia` = true, sem `dataOrigem`, troca a
 *     `origem` pelas 23h59 do dia dela em America/Sao_Paulo (prazo contado a
 *     partir do fim do dia; ex.: reunião terça 10h + 9h = quarta 17h);
 *   - CLICKUP-12159: a saída `dataOrigemLocal` devolve o dia da origem
 *     informada (`dataOrigem` ou `origem`) em America/Sao_Paulo, antes de
 *     qualquer ajuste. Fórmula de Flow não converte data/hora para esse fuso.
 *
 * Sem DML. Uma consulta de Business Hours por transação (cache estático por
 * nome). Business Hours inexistente ou inativo é configuração quebrada, não
 * dado: lança exceção e o salvamento que disparou o Flow falha com a mensagem.
 */
public with sharing class SCOPrazoHorasUteisInvocable {
  /** Business Hours padrão da S Company (CLICKUP-12115). */
  public static final String HORARIO_PADRAO = 'S Company - Horário Comercial';

  private static final Long MS_POR_HORA = 3600000L;
  private static final Long MS_POR_MINUTO = 60000L;

  /** Id do Business Hours ativo por nome; nome ausente do mapa = ainda não consultado. */
  private static Map<String, Id> cacheHorario = new Map<String, Id>();

  /** Configuração do horário comercial ausente/inativa ou entrada sem origem/horas. */
  public class PrazoHorasUteisException extends Exception {
  }

  /** Entrada da ação. */
  public class Entrada {
    @InvocableVariable(
      label='Origem (data e hora)'
      description='Instante a partir do qual o prazo é contado. Ignorado quando a Data de origem é informada.'
      required=false
    )
    public Datetime origem;

    @InvocableVariable(
      label='Data de origem'
      description='Quando informada, a origem passa a ser 23h59 desta data em America/Sao_Paulo.'
      required=false
    )
    public Date dataOrigem;

    @InvocableVariable(label='Horas úteis' description='Horas de expediente a somar (1 dia útil = 9 horas).' required=true)
    public Integer horas;

    @InvocableVariable(
      label='Contar do fim do dia'
      description='CLICKUP-12159. Quando verdadeiro e a Data de origem estiver vazia, a origem passa a ser 23h59 do dia da Origem em America/Sao_Paulo.'
      required=false
    )
    public Boolean contarDoFimDoDia;

    @InvocableVariable(
      label='Nome do horário comercial'
      description='Nome do Business Hours. Padrão: S Company - Horário Comercial.'
      required=false
    )
    public String nomeHorarioComercial;
  }

  /** Saída da ação. */
  public class Saida {
    @InvocableVariable(label='Prazo (data e hora)' description='Vencimento exato em horas úteis.')
    public Datetime prazo;

    @InvocableVariable(label='Data de vencimento' description='Dia do prazo em America/Sao_Paulo.')
    public Date dataVencimento;

    @InvocableVariable(
      label='Dia da origem (São Paulo)'
      description='CLICKUP-12159. Dia da origem informada (Data de origem ou Origem) em America/Sao_Paulo, antes de qualquer ajuste.'
    )
    public Date dataOrigemLocal;
  }

  /**
   * Calcula o prazo de cada entrada, na mesma ordem.
   *
   * @param entradas uma por interview do Flow
   * @return prazo e data de vencimento de cada entrada
   * @throws PrazoHorasUteisException se o Business Hours não existir/estiver
   *   inativo, ou se a entrada não tiver origem ou horas válidas
   */
  @InvocableMethod(
    label='S Company — Somar horas úteis'
    description='CLICKUP-12144. Soma horas úteis (Business Hours S Company, feriados inclusos) a uma origem e devolve o prazo e a data de vencimento.'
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
      throw new PrazoHorasUteisException(
        'Horário comercial "' +
          nome +
          '" não encontrado ou inativo. A tarefa automática S Company não pode ser criada; ' +
          'peça ao administrador para revisar o Business Hours.'
      );
    }
    if (e.horas == null || e.horas < 1) {
      throw new PrazoHorasUteisException('Informe as horas úteis a somar (1 ou mais).');
    }
    Datetime origem = origemEfetiva(e);
    if (origem == null) {
      throw new PrazoHorasUteisException('Informe a origem ou a data de origem do prazo.');
    }
    // Soma horas - 1 min e devolve o minuto depois: o vencimento na virada do
    // expediente fica às 17h do dia, não às 8h do dia útil seguinte.
    Long intervalo = e.horas * MS_POR_HORA - MS_POR_MINUTO;
    Datetime prazo = BusinessHours.add(bhId, origem, intervalo).addMinutes(1);

    Saida s = new Saida();
    s.prazo = prazo;
    s.dataVencimento = SOLBusinessHoursHelper.dataEm(prazo, SOLBusinessHoursHelper.TZ_SAO_PAULO);
    s.dataOrigemLocal = e.dataOrigem != null
      ? e.dataOrigem
      : SOLBusinessHoursHelper.dataEm(e.origem, SOLBusinessHoursHelper.TZ_SAO_PAULO);
    return s;
  }

  private static String nomeEfetivo(Entrada e) {
    return String.isBlank(e.nomeHorarioComercial) ? HORARIO_PADRAO : e.nomeHorarioComercial;
  }

  /**
   * dataOrigem (23h59 em São Paulo) tem precedência; depois contarDoFimDoDia
   * (23h59 do dia da origem em São Paulo); segundos sempre zerados.
   */
  private static Datetime origemEfetiva(Entrada e) {
    if (e.dataOrigem != null) {
      return instanteEmSaoPaulo(e.dataOrigem, Time.newInstance(23, 59, 0, 0));
    }
    if (e.origem == null) {
      return null;
    }
    if (e.contarDoFimDoDia == true) {
      return instanteEmSaoPaulo(
        SOLBusinessHoursHelper.dataEm(e.origem, SOLBusinessHoursHelper.TZ_SAO_PAULO),
        Time.newInstance(23, 59, 0, 0)
      );
    }
    Long ms = e.origem.getTime();
    return Datetime.newInstance(ms - Math.mod(ms, MS_POR_MINUTO));
  }

  /** Instante correspondente a `data` + `hora` de parede em America/Sao_Paulo. */
  @TestVisible
  private static Datetime instanteEmSaoPaulo(Date data, Time hora) {
    TimeZone tz = TimeZone.getTimeZone(SOLBusinessHoursHelper.TZ_SAO_PAULO);
    Datetime comoGmt = Datetime.newInstanceGmt(data, hora);
    return comoGmt.addSeconds(-tz.getOffset(comoGmt) / 1000);
  }

  /**
   * Uma consulta por transação para os nomes ainda não resolvidos. SYSTEM_MODE
   * de propósito: Business Hours é configuração da org, não dado de negócio, e o
   * cálculo não pode depender do perfil de quem salvou o Lead.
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
