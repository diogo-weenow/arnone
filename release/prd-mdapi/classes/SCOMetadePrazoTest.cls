/**
 * CLICKUP-12145 (US-07) — SCOMetadePrazoInvocable: momento da metade do prazo
 * em horas úteis no Business Hours "S Company - Horário Comercial"
 * (seg–sex, 8h–17h, America/Sao_Paulo).
 */
@IsTest
private class SCOMetadePrazoTest {
  private static Datetime sp(Integer ano, Integer mes, Integer dia, Integer hora, Integer minuto) {
    return SCOPrazoHorasUteisInvocable.instanteEmSaoPaulo(Date.newInstance(ano, mes, dia), Time.newInstance(hora, minuto, 0, 0));
  }

  private static Datetime momento(Datetime inicio, Datetime prazo) {
    SCOMetadePrazoInvocable.Entrada e = new SCOMetadePrazoInvocable.Entrada();
    e.inicio = inicio;
    e.prazo = prazo;
    return SCOMetadePrazoInvocable.calcular(new List<SCOMetadePrazoInvocable.Entrada>{ e })[0].momento;
  }

  // M1. Segunda 01/03/2027 8h -> terça 02/03 8h = segunda 12h30.
  @IsTest
  static void m1MesmoDia() {
    Assert.areEqual(sp(2027, 3, 1, 12, 30), momento(sp(2027, 3, 1, 8, 0), sp(2027, 3, 2, 8, 0)), 'M1: 9h úteis / 2 = 4h30 a partir das 8h.');
  }

  // M2. Sexta 05/03/2027 16h -> terça 09/03 16h = 18h úteis -> segunda 08/03 16h.
  @IsTest
  static void m2AtravessaFimDeSemana() {
    Assert.areEqual(sp(2027, 3, 8, 16, 0), momento(sp(2027, 3, 5, 16, 0), sp(2027, 3, 9, 16, 0)), 'M2: 1h + 8h a partir de sexta 16h.');
  }

  // M3. Prazo menor ou igual ao início -> o próprio início.
  @IsTest
  static void m3PrazoNaoPosterior() {
    Datetime inicio = sp(2027, 3, 1, 10, 0);
    Assert.areEqual(inicio, momento(inicio, inicio), 'M3: prazo igual ao início.');
    Assert.areEqual(inicio, momento(inicio, inicio.addHours(-5)), 'M3: prazo anterior ao início.');
  }

  // Lote: uma única consulta de Business Hours para 200 entradas.
  @IsTest
  static void loteUmaConsulta() {
    List<SCOMetadePrazoInvocable.Entrada> es = new List<SCOMetadePrazoInvocable.Entrada>();
    for (Integer i = 0; i < 200; i++) {
      SCOMetadePrazoInvocable.Entrada e = new SCOMetadePrazoInvocable.Entrada();
      e.inicio = sp(2027, 3, 1, 8, 0);
      e.prazo = sp(2027, 3, 2, 8, 0);
      es.add(e);
    }
    Integer antes = Limits.getQueries();
    List<SCOMetadePrazoInvocable.Saida> ss = SCOMetadePrazoInvocable.calcular(es);
    Assert.areEqual(1, Limits.getQueries() - antes, 'Uma consulta de Business Hours por transação.');
    Assert.areEqual(200, ss.size(), 'Uma saída por entrada.');
  }

  // Configuração quebrada: Business Hours inexistente e entrada incompleta lançam exceção.
  @IsTest
  static void erros() {
    SCOMetadePrazoInvocable.Entrada e = new SCOMetadePrazoInvocable.Entrada();
    e.inicio = Datetime.now();
    e.prazo = Datetime.now().addDays(1);
    e.nomeHorarioComercial = 'Horario Inexistente 12145';
    String erro;
    try {
      SCOMetadePrazoInvocable.calcular(new List<SCOMetadePrazoInvocable.Entrada>{ e });
    } catch (SCOMetadePrazoInvocable.MetadePrazoException ex) {
      erro = ex.getMessage();
    }
    Assert.isTrue(erro != null && erro.contains('não encontrado'), 'Business Hours inexistente: ' + erro);

    SCOMetadePrazoInvocable.Entrada semPrazo = new SCOMetadePrazoInvocable.Entrada();
    semPrazo.inicio = Datetime.now();
    erro = null;
    try {
      SCOMetadePrazoInvocable.calcular(new List<SCOMetadePrazoInvocable.Entrada>{ semPrazo });
    } catch (SCOMetadePrazoInvocable.MetadePrazoException ex) {
      erro = ex.getMessage();
    }
    Assert.isNotNull(erro, 'Sem prazo: exceção.');
  }
}
