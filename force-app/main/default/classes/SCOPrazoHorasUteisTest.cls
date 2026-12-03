/**
 * CLICKUP-12144 — Cálculo puro de SCOPrazoHorasUteisInvocable sobre o Business
 * Hours real "S Company - Horário Comercial" (seg a sex, 8h-17h, São Paulo,
 * feriados do CLICKUP-12115). Business Hours e feriados são visíveis em teste
 * sem SeeAllData. Datas fixas de 2027; São Paulo é UTC-3 o ano inteiro (sem
 * horário de verão desde 2019), então o instante esperado é montado em GMT +3h.
 */
@IsTest
private class SCOPrazoHorasUteisTest {
  /** Instante de parede em São Paulo (UTC-3). */
  private static Datetime sp(Integer ano, Integer mes, Integer dia, Integer hora, Integer minuto) {
    return Datetime.newInstanceGmt(ano, mes, dia, hora, minuto, 0).addHours(3);
  }

  private static SCOPrazoHorasUteisInvocable.Saida calcular(Datetime origem, Date dataOrigem, Integer horas, String nome) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = origem;
    e.dataOrigem = dataOrigem;
    e.horas = horas;
    e.nomeHorarioComercial = nome;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0];
  }

  private static void assertPrazo(SCOPrazoHorasUteisInvocable.Saida s, Datetime esperado, Date dataEsperada, String cenario) {
    Assert.areEqual(esperado, s.prazo, cenario + ': prazo. Veio ' + s.prazo.format('yyyy-MM-dd HH:mm', 'America/Sao_Paulo'));
    Assert.areEqual(dataEsperada, s.dataVencimento, cenario + ': data de vencimento em São Paulo.');
  }

  @IsTest
  static void businessHoursEFeriadoConfigurados() {
    List<BusinessHours> bhs = [
      SELECT Id, IsActive, TimeZoneSidKey
      FROM BusinessHours
      WHERE Name = :SCOPrazoHorasUteisInvocable.HORARIO_PADRAO
    ];
    Assert.areEqual(1, bhs.size(), 'Business Hours S Company precisa existir (CLICKUP-12115).');
    Assert.isTrue(bhs[0].IsActive, 'Business Hours S Company precisa estar ativo.');
    Assert.areEqual('America/Sao_Paulo', bhs[0].TimeZoneSidKey, 'Fuso do Business Hours.');
    // Sexta-feira Santa 2027 associada ao Business Hours: 26/03 10h fora do expediente.
    Assert.isFalse(BusinessHours.isWithin(bhs[0].Id, sp(2027, 3, 26, 10, 0)), 'Feriado 26/03/2027 associado.');
    Assert.isTrue(BusinessHours.isWithin(bhs[0].Id, sp(2027, 3, 25, 10, 0)), '25/03/2027 é dia útil.');
  }

  // P1. Segunda 01/03/2027 10h + 9h -> terça 02/03 10h.
  @IsTest
  static void p1SegundaMaisUmDiaUtil() {
    assertPrazo(calcular(sp(2027, 3, 1, 10, 0), null, 9, null), sp(2027, 3, 2, 10, 0), Date.newInstance(2027, 3, 2), 'P1');
  }

  // P2. Sexta 05/03/2027 16h + 9h -> segunda 08/03 16h.
  @IsTest
  static void p2SextaAtravessaFimDeSemana() {
    assertPrazo(calcular(sp(2027, 3, 5, 16, 0), null, 9, null), sp(2027, 3, 8, 16, 0), Date.newInstance(2027, 3, 8), 'P2');
  }

  // P3. Terça 02/03/2027 20h + 9h -> quarta 03/03 17h (fechamento, não 8h de quinta).
  @IsTest
  static void p3ForaDoExpedienteFechaAs17() {
    assertPrazo(calcular(sp(2027, 3, 2, 20, 0), null, 9, null), sp(2027, 3, 3, 17, 0), Date.newInstance(2027, 3, 3), 'P3');
  }

  // P4. Quinta 04/03/2027 9h + 18h -> segunda 08/03 9h.
  @IsTest
  static void p4DoisDiasUteis() {
    assertPrazo(calcular(sp(2027, 3, 4, 9, 0), null, 18, null), sp(2027, 3, 8, 9, 0), Date.newInstance(2027, 3, 8), 'P4');
  }

  // P5. Quinta 25/03/2027 10h + 9h -> segunda 29/03 10h (26/03 Sexta-feira Santa).
  @IsTest
  static void p5PulaFeriado() {
    assertPrazo(calcular(sp(2027, 3, 25, 10, 0), null, 9, null), sp(2027, 3, 29, 10, 0), Date.newInstance(2027, 3, 29), 'P5');
  }

  // P6. Sábado 06/03/2027 11h + 9h -> segunda 08/03 17h.
  @IsTest
  static void p6SabadoComecaNaSegunda() {
    assertPrazo(calcular(sp(2027, 3, 6, 11, 0), null, 9, null), sp(2027, 3, 8, 17, 0), Date.newInstance(2027, 3, 8), 'P6');
  }

  // P7. dataOrigem terça 02/03/2027 + 9h -> quarta 03/03 17h (dataOrigem prevalece sobre origem).
  @IsTest
  static void p7DataOrigem() {
    assertPrazo(
      calcular(sp(2027, 3, 10, 10, 0), Date.newInstance(2027, 3, 2), 9, SCOPrazoHorasUteisInvocable.HORARIO_PADRAO),
      sp(2027, 3, 3, 17, 0),
      Date.newInstance(2027, 3, 3),
      'P7'
    );
  }

  // P8. Business Hours inexistente -> exceção com mensagem clara.
  @IsTest
  static void p8HorarioInexistente() {
    try {
      calcular(sp(2027, 3, 1, 10, 0), null, 9, 'Horario Inexistente 12144');
      Assert.fail('Esperava PrazoHorasUteisException.');
    } catch (SCOPrazoHorasUteisInvocable.PrazoHorasUteisException e) {
      Assert.isTrue(
        e.getMessage().contains('Horário comercial "Horario Inexistente 12144" não encontrado ou inativo'),
        'Mensagem: ' + e.getMessage()
      );
    }
  }

  // Segundos da origem são zerados: 10h00m45s conta como 10h00.
  @IsTest
  static void segundosZerados() {
    Datetime comSegundos = sp(2027, 3, 1, 10, 0).addSeconds(45);
    assertPrazo(calcular(comSegundos, null, 9, null), sp(2027, 3, 2, 10, 0), Date.newInstance(2027, 3, 2), 'Segundos');
  }

  // Entrada inválida: sem origem e sem data, ou horas < 1.
  @IsTest
  static void entradaInvalida() {
    String semOrigem;
    String horasZero;
    try {
      calcular(null, null, 9, null);
    } catch (SCOPrazoHorasUteisInvocable.PrazoHorasUteisException e) {
      semOrigem = e.getMessage();
    }
    try {
      calcular(sp(2027, 3, 1, 10, 0), null, 0, null);
    } catch (SCOPrazoHorasUteisInvocable.PrazoHorasUteisException e) {
      horasZero = e.getMessage();
    }
    Assert.areEqual('Informe a origem ou a data de origem do prazo.', semOrigem, 'Sem origem.');
    Assert.areEqual('Informe as horas úteis a somar (1 ou mais).', horasZero, 'Horas zero.');
  }

  // Bulk: 200 entradas, uma consulta de Business Hours.
  @IsTest
  static void bulkUmaConsulta() {
    List<SCOPrazoHorasUteisInvocable.Entrada> es = new List<SCOPrazoHorasUteisInvocable.Entrada>();
    for (Integer i = 0; i < 200; i++) {
      SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
      e.origem = sp(2027, 3, 1, 10, 0);
      e.horas = 9;
      es.add(e);
    }
    Test.startTest();
    Integer antes = Limits.getQueries();
    List<SCOPrazoHorasUteisInvocable.Saida> ss = SCOPrazoHorasUteisInvocable.calcular(es);
    SCOPrazoHorasUteisInvocable.calcular(es);
    Integer consultas = Limits.getQueries() - antes;
    Test.stopTest();
    Assert.areEqual(200, ss.size(), 'Uma saída por entrada.');
    Assert.areEqual(sp(2027, 3, 2, 10, 0), ss[199].prazo, 'Prazo do último item.');
    Assert.areEqual(1, consultas, 'Uma consulta de Business Hours por transação.');
  }

  // ============================================================ CLICKUP-12159

  private static SCOPrazoHorasUteisInvocable.Saida calcularDoFimDoDia(Datetime origem, Integer horas) {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = origem;
    e.horas = horas;
    e.contarDoFimDoDia = true;
    return SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0];
  }

  // P9. contarDoFimDoDia: terça 02/03/2027 10h + 9h -> quarta 03/03 17h.
  @IsTest
  static void p9ContarDoFimDoDiaTerca() {
    SCOPrazoHorasUteisInvocable.Saida s = calcularDoFimDoDia(sp(2027, 3, 2, 10, 0), 9);
    assertPrazo(s, sp(2027, 3, 3, 17, 0), Date.newInstance(2027, 3, 3), 'P9');
    Assert.areEqual(Date.newInstance(2027, 3, 2), s.dataOrigemLocal, 'P9: dia da origem em São Paulo.');
  }

  // P10. contarDoFimDoDia: sexta 05/03/2027 16h + 9h -> segunda 08/03 17h.
  @IsTest
  static void p10ContarDoFimDoDiaSexta() {
    assertPrazo(calcularDoFimDoDia(sp(2027, 3, 5, 16, 0), 9), sp(2027, 3, 8, 17, 0), Date.newInstance(2027, 3, 8), 'P10');
  }

  // P11. dataOrigemLocal de terça 02/03/2027 22h em São Paulo (quarta 01h GMT) = 02/03.
  @IsTest
  static void p11DataOrigemLocalEmSaoPaulo() {
    Datetime origem = sp(2027, 3, 2, 22, 0);
    Assert.areEqual(Date.newInstance(2027, 3, 3), origem.dateGmt(), 'P11: pré-condição, em GMT já é 03/03.');
    SCOPrazoHorasUteisInvocable.Saida semAjuste = calcular(origem, null, 9, null);
    Assert.areEqual(Date.newInstance(2027, 3, 2), semAjuste.dataOrigemLocal, 'P11: dia da origem em São Paulo.');
    Assert.areEqual(
      Date.newInstance(2027, 3, 2),
      calcularDoFimDoDia(origem, 9).dataOrigemLocal,
      'P11: contarDoFimDoDia não altera o dia da origem.'
    );
    Assert.areEqual(
      Date.newInstance(2027, 3, 2),
      calcular(sp(2027, 3, 10, 10, 0), Date.newInstance(2027, 3, 2), 9, null).dataOrigemLocal,
      'P11: com Data de origem, o dia é a própria Data de origem.'
    );
  }

  // P12. contarDoFimDoDia é ignorado quando a Data de origem é informada (precedência mantida).
  @IsTest
  static void p12DataOrigemPrevaleceSobreFimDoDia() {
    SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
    e.origem = sp(2027, 3, 10, 10, 0);
    e.dataOrigem = Date.newInstance(2027, 3, 2);
    e.contarDoFimDoDia = true;
    e.horas = 9;
    SCOPrazoHorasUteisInvocable.Saida s = SCOPrazoHorasUteisInvocable.calcular(new List<SCOPrazoHorasUteisInvocable.Entrada>{ e })[0];
    assertPrazo(s, sp(2027, 3, 3, 17, 0), Date.newInstance(2027, 3, 3), 'P12');
  }
}
