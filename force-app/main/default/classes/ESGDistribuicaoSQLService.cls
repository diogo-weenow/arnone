/**
 * CLICKUP-12723 (US-13), CLICKUP-12724 (US-14) e CLICKUP-12726 (US-16) — ESG
 * Academy: distribuição do Lead que entra em SQL (Qualificado_SQL).
 *
 * Chamada pelo ESGDistribuicaoSQLInvocable, a partir do caminho imediato do
 * Flow ESG_Lead_Distribuir_SQL (after-save de Lead), com uma coleção de Ids.
 *
 * `without sharing` de propósito: é processo de sistema. Precisa ler as
 * Oportunidades ESG, Contatos e Contas de qualquer dono para a preservação,
 * trocar o dono do Lead para um vendedor ou para a fila e gravar o ciclo de
 * atendimento, qualquer que seja o usuário que qualificou o Lead (vendedor,
 * Marketing, integração). Consultas `WITH SYSTEM_MODE` e DML com
 * `AccessLevel.SYSTEM_MODE` (na API 67.0 o Apex roda em user mode por padrão).
 *
 * Regras (decisões 3 a 10 do handoff da L3):
 * - Elegível: Lead RT ESG, não convertido, em Qualificado_SQL e com
 *   `ESG_Distribuicao__c` vazio. O Lead é relido com FOR UPDATE e só é
 *   distribuído se o campo continuar vazio: nunca dois donos nem dois eventos
 *   para a mesma atribuição. Reentrada em SQL não distribui de novo.
 * - Preservação: o SQL fica com o dono da Oportunidade ESG aberta mais recente
 *   do mesmo curso, de dono ativo e do mesmo cliente (Contato com o mesmo
 *   e-mail ou CPF, ou Conta com o mesmo CNPJ). A Oportunidade não é alterada e
 *   o ponteiro do rodízio não avança.
 * - Rodízio: SCORodizioService.proximos('ESG_SQL', 'ESG_Rodizio_SQL', n); o
 *   ponteiro avança uma vez por SQL distribuído.
 * - Atribuição a vendedor: data de atribuição = agora; prazo do 1º contato =
 *   agora + 10 horas úteis do horário "ESG Academy - Horário Comercial"; um
 *   ESG_Evento_Jornada__c "Em atendimento" por atribuição (upsert pela chave
 *   de idempotência).
 * - Contingência (rodízio vazio ou erro): fila Fila_Leads_ESG, sem data de
 *   atribuição, sem prazo e sem evento; um e-mail por transação a cada
 *   usuário ativo com papel Diretoria_ESG. Erro desfaz tudo (savepoint) antes.
 * - Nunca relança: o salvamento do Lead não falha por causa da distribuição.
 */
public without sharing class ESGDistribuicaoSQLService {
  public static final String RT_ESG = 'ESG';
  public static final String STATUS_SQL = 'Qualificado_SQL';
  public static final String CHAVE_ESTADO = 'ESG_SQL';
  public static final String GRUPO_RODIZIO = 'ESG_Rodizio_SQL';
  public static final String FILA_CONTINGENCIA = 'Fila_Leads_ESG';
  public static final String PAPEL_DIRETORIA = 'Diretoria_ESG';
  public static final String HORARIO = 'ESG Academy - Horário Comercial';
  public static final Integer HORAS_PRAZO = 10;

  public static final String DIST_PRESERVADO = 'Preservado';
  public static final String DIST_RODIZIO = 'Rodizio';
  public static final String DIST_CONTINGENCIA = 'Contingencia';
  public static final String EVENTO_PRESERVADA = 'Atribuicao_Preservada';
  public static final String EVENTO_RODIZIO = 'Atribuicao_Rodizio';
  public static final String SITUACAO_EM_ATENDIMENTO = 'Em_Atendimento';
  // CLICKUP-12727 (US-17): redistribuição por prazo do 1º contato vencido.
  public static final String DIST_REDISTRIBUIDO = 'Redistribuido';
  public static final String EVENTO_REDISTRIBUICAO = 'Redistribuicao_Prazo';
  public static final String SITUACAO_ATENDIDO = 'Atendido';
  public static final String SITUACAO_PRAZO_VENCIDO = 'Prazo_Vencido';
  public static final String SITUACAO_ENCERRADO = 'Encerrado';

  @TestVisible
  private static final String ASSUNTO_CONTINGENCIA = 'ESG Academy — SQL sem vendedor disponível no rodízio';
  @TestVisible
  private static final String CORPO_CONTINGENCIA = 'Os SQLs abaixo foram para a fila Instituto Global ESG porque nenhum vendedor estava disponível no rodízio. Atribua-os manualmente:';

  /** Troca o horário comercial nos testes (horário inexistente = erro forçado). */
  @TestVisible
  private static String horarioOverride;

  /**
   * Distribui os Leads informados. Bulk-safe: número fixo de consultas, um
   * update de Leads e um upsert de eventos, qualquer que seja a quantidade.
   *
   * @param leadIds Ids de Lead de qualquer RT; só os ESG elegíveis são tocados.
   */
  public static void distribuir(List<Id> leadIds) {
    if (leadIds == null || leadIds.isEmpty()) {
      return;
    }
    Set<Id> ids = new Set<Id>(leadIds);
    ids.remove(null);
    if (ids.isEmpty()) {
      return;
    }

    List<Lead> elegiveis = new List<Lead>();
    Savepoint sp = null;
    try {
      sp = Database.setSavepoint();
      elegiveis = consultarElegiveisComLock(ids);
      if (elegiveis.isEmpty()) {
        return;
      }

      Map<Id, Id> donoPreservado = preservacao(elegiveis);
      List<Lead> rodizio = new List<Lead>();
      for (Lead l : elegiveis) {
        if (!donoPreservado.containsKey(l.Id)) {
          rodizio.add(l);
        }
      }

      List<Lead> atribuidos = new List<Lead>();
      List<Lead> contingencia = new List<Lead>();
      for (Lead l : elegiveis) {
        if (donoPreservado.containsKey(l.Id)) {
          l.OwnerId = donoPreservado.get(l.Id);
          l.ESG_Distribuicao__c = DIST_PRESERVADO;
          atribuidos.add(l);
        }
      }
      if (!rodizio.isEmpty()) {
        List<Id> donos = SCORodizioService.proximos(CHAVE_ESTADO, GRUPO_RODIZIO, rodizio.size());
        if (donos.size() == rodizio.size()) {
          for (Integer i = 0; i < rodizio.size(); i++) {
            rodizio[i].OwnerId = donos[i];
            rodizio[i].ESG_Distribuicao__c = DIST_RODIZIO;
            atribuidos.add(rodizio[i]);
          }
        } else {
          contingencia.addAll(rodizio);
        }
      }

      List<ESG_Evento_Jornada__c> eventos = prepararAtribuicoes(atribuidos);

      if (!contingencia.isEmpty()) {
        Id filaId = filaContingencia();
        for (Lead l : contingencia) {
          l.OwnerId = filaId;
          l.ESG_Distribuicao__c = DIST_CONTINGENCIA;
        }
      }

      Database.update(elegiveis, opcoesDml(true), AccessLevel.SYSTEM_MODE);
      if (!eventos.isEmpty()) {
        Database.upsert(eventos, ESG_Evento_Jornada__c.ESG_Chave_Idempotencia__c, true, AccessLevel.SYSTEM_MODE);
      }
      if (!contingencia.isEmpty()) {
        avisarDiretoria(contingencia);
      }
    } catch (Exception e) {
      System.debug(
        LoggingLevel.ERROR,
        'ESGDistribuicaoSQLService.distribuir: ' + e.getTypeName() + ': ' + e.getMessage() + '\n' + e.getStackTraceString()
      );
      contingenciaPorErro(sp, elegiveis);
    }
  }

  // ==================================================================
  //  Leitura com lock
  // ==================================================================

  /**
   * Relê os Leads com FOR UPDATE (a plataforma não aceita ORDER BY com lock) e
   * devolve só os elegíveis, na ordem do rodízio: CreatedDate e depois Id.
   */
  private static List<Lead> consultarElegiveisComLock(Set<Id> ids) {
    List<LeadOrdenado> ordem = new List<LeadOrdenado>();
    for (Lead l : [
      SELECT
        Id,
        FirstName,
        LastName,
        Email,
        CPF__c,
        CNPJ__c,
        Status,
        IsConverted,
        CreatedDate,
        OwnerId,
        ESG_Distribuicao__c,
        ESG_Curso_Interesse__c,
        ESG_Curso_Interesse__r.Name
      FROM Lead
      WHERE Id IN :ids AND RecordType.DeveloperName = :RT_ESG
      WITH SYSTEM_MODE
      FOR UPDATE
    ]) {
      if (!l.IsConverted && l.Status == STATUS_SQL && String.isBlank(l.ESG_Distribuicao__c)) {
        ordem.add(new LeadOrdenado(l));
      }
    }
    ordem.sort();
    List<Lead> saida = new List<Lead>();
    for (LeadOrdenado o : ordem) {
      saida.add(o.lead);
    }
    return saida;
  }

  /** Ordena por CreatedDate e Id de 15 caracteres (compareTo: ordem base62). */
  private class LeadOrdenado implements Comparable {
    final Lead lead;
    LeadOrdenado(Lead l) {
      this.lead = l;
    }
    public Integer compareTo(Object outro) {
      Lead b = ((LeadOrdenado) outro).lead;
      if (lead.CreatedDate != b.CreatedDate) {
        return lead.CreatedDate < b.CreatedDate ? -1 : 1;
      }
      return String.valueOf(lead.Id).left(15).compareTo(String.valueOf(b.Id).left(15));
    }
  }

  // ==================================================================
  //  Preservação (US-13)
  // ==================================================================

  /**
   * Para cada Lead, o dono da Oportunidade ESG aberta mais recente do mesmo
   * curso, de dono ativo e do mesmo cliente. Uma consulta com filtros
   * seletivos (RT, curso, e-mail, CPF, CNPJ).
   */
  private static Map<Id, Id> preservacao(List<Lead> leads) {
    Map<Id, Id> resultado = new Map<Id, Id>();
    Set<Id> cursos = new Set<Id>();
    Set<String> emails = new Set<String>();
    Set<String> cpfs = new Set<String>();
    Set<String> cnpjs = new Set<String>();
    for (Lead l : leads) {
      if (l.ESG_Curso_Interesse__c == null) {
        continue;
      }
      cursos.add(l.ESG_Curso_Interesse__c);
      if (String.isNotBlank(chaveEmail(l.Email))) {
        emails.add(chaveEmail(l.Email));
      }
      if (String.isNotBlank(l.CPF__c)) {
        cpfs.add(l.CPF__c.trim());
      }
      if (String.isNotBlank(digitos(l.CNPJ__c))) {
        cnpjs.add(digitos(l.CNPJ__c));
      }
    }
    if (cursos.isEmpty() || (emails.isEmpty() && cpfs.isEmpty() && cnpjs.isEmpty())) {
      return resultado;
    }

    // Opportunity.ContactId não tem relacionamento navegável em SOQL: os
    // Contatos candidatos (mesmo e-mail ou CPF) são lidos antes.
    Map<Id, Contact> contatos = new Map<Id, Contact>();
    if (!emails.isEmpty() || !cpfs.isEmpty()) {
      contatos = new Map<Id, Contact>(
        [SELECT Id, Email, CPF__c FROM Contact WHERE Email IN :emails OR CPF__c IN :cpfs WITH SYSTEM_MODE]
      );
    }
    Set<Id> contatoIds = contatos.keySet();
    if (contatoIds.isEmpty() && cnpjs.isEmpty()) {
      return resultado;
    }

    List<Opportunity> opps = [
      SELECT Id, OwnerId, ESG_Curso__c, CreatedDate, ContactId, Account.CNPJ_Normalizado__c
      FROM Opportunity
      WHERE
        RecordType.DeveloperName = :RT_ESG
        AND IsClosed = FALSE
        AND ESG_Curso__c IN :cursos
        AND Owner.IsActive = TRUE
        AND (ContactId IN :contatoIds
        OR Account.CNPJ_Normalizado__c IN :cnpjs)
      WITH SYSTEM_MODE
      ORDER BY CreatedDate DESC, Id DESC
    ];

    for (Lead l : leads) {
      if (l.ESG_Curso_Interesse__c == null) {
        continue;
      }
      for (Opportunity o : opps) {
        if (o.ESG_Curso__c == l.ESG_Curso_Interesse__c && mesmoCliente(l, o, contatos.get(o.ContactId))) {
          resultado.put(l.Id, o.OwnerId);
          break;
        }
      }
    }
    return resultado;
  }

  private static Boolean mesmoCliente(Lead l, Opportunity o, Contact contato) {
    String emailLead = chaveEmail(l.Email);
    if (String.isNotBlank(emailLead) && emailLead == chaveEmail(contato?.Email)) {
      return true;
    }
    String cpfOpp = contato?.CPF__c;
    if (String.isNotBlank(l.CPF__c) && String.isNotBlank(cpfOpp) && l.CPF__c.trim() == cpfOpp.trim()) {
      return true;
    }
    String cnpjLead = digitos(l.CNPJ__c);
    String cnpjConta = o.Account?.CNPJ_Normalizado__c;
    return String.isNotBlank(cnpjLead) && String.isNotBlank(cnpjConta) && cnpjLead == cnpjConta.trim();
  }

  private static String chaveEmail(String email) {
    return email == null ? null : email.deleteWhitespace().toLowerCase();
  }

  private static String digitos(String valor) {
    return valor == null ? null : valor.replaceAll('[^0-9]', '');
  }

  // ==================================================================
  //  Atribuição a vendedor (US-16)
  // ==================================================================

  /**
   * Grava data de atribuição e prazo nos Leads atribuídos e monta um evento
   * por atribuição. O prazo vem do SCOPrazoHorasUteisInvocable (uma chamada).
   */
  private static List<ESG_Evento_Jornada__c> prepararAtribuicoes(List<Lead> atribuidos) {
    List<ESG_Evento_Jornada__c> eventos = new List<ESG_Evento_Jornada__c>();
    if (atribuidos.isEmpty()) {
      return eventos;
    }
    Datetime agora = System.now();
    List<Datetime> prazos = calcularPrazos(agora, atribuidos.size());
    for (Integer i = 0; i < atribuidos.size(); i++) {
      Lead l = atribuidos[i];
      l.ESG_Data_Atribuicao_SQL__c = agora;
      l.ESG_Prazo_Primeiro_Contato__c = prazos[i];
      eventos.add(
        new ESG_Evento_Jornada__c(
          OwnerId = l.OwnerId,
          ESG_Lead__c = l.Id,
          ESG_Tipo_Evento__c = l.ESG_Distribuicao__c == DIST_PRESERVADO ? EVENTO_PRESERVADA : EVENTO_RODIZIO,
          ESG_Situacao__c = SITUACAO_EM_ATENDIMENTO,
          ESG_Data_Atribuicao__c = agora,
          ESG_Prazo__c = prazos[i],
          ESG_Chave_Idempotencia__c = chaveIdempotencia(l.Id, agora)
        )
      );
    }
    return eventos;
  }

  /**
   * Prazo do 1º contato para `quantidade` atribuições feitas em `agora`:
   * agora + 10 horas úteis do horário ESG, por uma chamada ao
   * SCOPrazoHorasUteisInvocable. Comum à distribuição e à redistribuição.
   */
  private static List<Datetime> calcularPrazos(Datetime agora, Integer quantidade) {
    String horario = String.isNotBlank(horarioOverride) ? horarioOverride : HORARIO;
    List<SCOPrazoHorasUteisInvocable.Entrada> entradas = new List<SCOPrazoHorasUteisInvocable.Entrada>();
    for (Integer i = 0; i < quantidade; i++) {
      SCOPrazoHorasUteisInvocable.Entrada e = new SCOPrazoHorasUteisInvocable.Entrada();
      e.origem = agora;
      e.horas = HORAS_PRAZO;
      e.nomeHorarioComercial = horario;
      entradas.add(e);
    }
    List<Datetime> prazos = new List<Datetime>();
    for (SCOPrazoHorasUteisInvocable.Saida saida : SCOPrazoHorasUteisInvocable.calcular(entradas)) {
      prazos.add(saida.prazo);
    }
    return prazos;
  }

  /** Id de 18 do Lead + "|" + instante da atribuição em milissegundos. */
  @TestVisible
  private static String chaveIdempotencia(Id leadId, Datetime atribuicao) {
    return String.valueOf(leadId) + '|' + atribuicao.getTime();
  }

  // ==================================================================
  //  Redistribuição por prazo vencido (CLICKUP-12727, US-17, B15a)
  // ==================================================================

  /**
   * Revalida, sob lock, os ciclos cujo prazo chegou e redistribui o SQL ao
   * próximo vendedor ativo do rodízio, excluindo o dono atual. Chamada pelo
   * caminho agendado do Flow ESG_Evento_Jornada_Prazo.
   *
   * Regras (decisão 2 do handoff da L4):
   * - ciclo fora de Em_Atendimento: nada (idempotente; no máximo uma
   *   redistribuição por ciclo);
   * - Lead apagado, fora do RT ESG, fora de SQL, convertido ou com dono
   *   diferente do dono do ciclo: ciclo Encerrado, dono não muda;
   * - 1º contato registrado: ciclo Atendido, dono não muda;
   * - prazo ainda não chegou: nada;
   * - senão: ciclo Prazo_Vencido; Lead ao próximo vendedor (o dono atual é
   *   pulado uma vez; se vier de novo, é tratado como sem vendedor), novo
   *   prazo, contador + 1 e novo ciclo Redistribuicao_Prazo;
   * - sem vendedor: Lead na fila, Contingência, ciclo Prazo_Vencido, sem ciclo
   *   novo e aviso à Diretoria.
   *
   * O rodízio é consumido na mesma sequência de chamadas proximos(1)
   * sucessivas, mas em lotes: cada lote pede no máximo o número de SQLs
   * ainda sem vendedor, que é o mínimo que eles vão consumir. O ponteiro
   * avança exatamente o que foi usado. Bulk-safe.
   *
   * Erro: savepoint desfaz tudo (Leads, ciclos e ponteiro); o ciclo continua
   * Em_Atendimento e o erro vai para o debug log. Nunca relança.
   *
   * @param eventoIds Ids de ESG_Evento_Jornada__c.
   */
  public static void redistribuir(List<Id> eventoIds) {
    if (eventoIds == null || eventoIds.isEmpty()) {
      return;
    }
    Set<Id> ids = new Set<Id>(eventoIds);
    ids.remove(null);
    if (ids.isEmpty()) {
      return;
    }
    Savepoint sp = Database.setSavepoint();
    try {
      List<ESG_Evento_Jornada__c> ciclos = [
        SELECT Id, OwnerId, ESG_Lead__c, ESG_Situacao__c, ESG_Prazo__c
        FROM ESG_Evento_Jornada__c
        WHERE Id IN :ids
        WITH SYSTEM_MODE
        FOR UPDATE
      ];
      Set<Id> leadIds = new Set<Id>();
      for (ESG_Evento_Jornada__c c : ciclos) {
        if (c.ESG_Situacao__c == SITUACAO_EM_ATENDIMENTO && c.ESG_Lead__c != null) {
          leadIds.add(c.ESG_Lead__c);
        }
      }
      Map<Id, Lead> leads = new Map<Id, Lead>(
        [
          SELECT
            Id,
            FirstName,
            LastName,
            OwnerId,
            Status,
            IsConverted,
            RecordTypeId,
            CreatedDate,
            ESG_Data_Primeiro_Contato__c,
            ESG_Redistribuicoes__c,
            ESG_Curso_Interesse__r.Name
          FROM Lead
          WHERE Id IN :leadIds
          WITH SYSTEM_MODE
          FOR UPDATE
        ]
      );
      Id rtEsg = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(RT_ESG).getRecordTypeId();
      Datetime agora = System.now();

      List<ESG_Evento_Jornada__c> encerrar = new List<ESG_Evento_Jornada__c>();
      List<ESG_Evento_Jornada__c> vencidos = new List<ESG_Evento_Jornada__c>();
      Set<Id> leadsNoLote = new Set<Id>();
      for (ESG_Evento_Jornada__c c : ordenarCiclos(ciclos)) {
        if (c.ESG_Situacao__c != SITUACAO_EM_ATENDIMENTO) {
          continue;
        }
        Lead l = leads.get(c.ESG_Lead__c);
        if (l == null || l.RecordTypeId != rtEsg || l.IsConverted || l.Status != STATUS_SQL || l.OwnerId != c.OwnerId) {
          encerrar.add(new ESG_Evento_Jornada__c(Id = c.Id, ESG_Situacao__c = SITUACAO_ENCERRADO, ESG_Data_Encerramento__c = agora));
        } else if (l.ESG_Data_Primeiro_Contato__c != null) {
          encerrar.add(new ESG_Evento_Jornada__c(Id = c.Id, ESG_Situacao__c = SITUACAO_ATENDIDO, ESG_Data_Encerramento__c = agora));
        } else if (c.ESG_Prazo__c == null || agora < c.ESG_Prazo__c || leadsNoLote.contains(l.Id)) {
          continue;
        } else {
          vencidos.add(c);
          leadsNoLote.add(l.Id);
        }
      }

      List<Lead> atualizarLeads = new List<Lead>();
      List<ESG_Evento_Jornada__c> novos = new List<ESG_Evento_Jornada__c>();
      List<Lead> semVendedor = new List<Lead>();
      if (!vencidos.isEmpty()) {
        List<Id> novosDonos = proximosExcluindoDono(vencidos);
        List<Integer> comVendedor = new List<Integer>();
        for (Integer i = 0; i < vencidos.size(); i++) {
          if (novosDonos[i] != null) {
            comVendedor.add(i);
          }
        }
        List<Datetime> prazos = comVendedor.isEmpty() ? new List<Datetime>() : calcularPrazos(agora, comVendedor.size());
        Id filaId = null;
        Integer k = 0;
        for (Integer i = 0; i < vencidos.size(); i++) {
          ESG_Evento_Jornada__c c = vencidos[i];
          Lead l = leads.get(c.ESG_Lead__c);
          encerrar.add(new ESG_Evento_Jornada__c(Id = c.Id, ESG_Situacao__c = SITUACAO_PRAZO_VENCIDO, ESG_Data_Encerramento__c = agora));
          if (novosDonos[i] == null) {
            if (filaId == null) {
              filaId = filaContingencia();
            }
            atualizarLeads.add(new Lead(Id = l.Id, OwnerId = filaId, ESG_Distribuicao__c = DIST_CONTINGENCIA));
            semVendedor.add(l);
            continue;
          }
          Datetime prazo = prazos[k++];
          Decimal contador = (l.ESG_Redistribuicoes__c == null ? 0 : l.ESG_Redistribuicoes__c) + 1;
          atualizarLeads.add(
            new Lead(
              Id = l.Id,
              OwnerId = novosDonos[i],
              ESG_Distribuicao__c = DIST_REDISTRIBUIDO,
              ESG_Data_Atribuicao_SQL__c = agora,
              ESG_Prazo_Primeiro_Contato__c = prazo,
              ESG_Redistribuicoes__c = contador
            )
          );
          novos.add(
            new ESG_Evento_Jornada__c(
              OwnerId = novosDonos[i],
              ESG_Lead__c = l.Id,
              ESG_Tipo_Evento__c = EVENTO_REDISTRIBUICAO,
              ESG_Situacao__c = SITUACAO_EM_ATENDIMENTO,
              ESG_Data_Atribuicao__c = agora,
              ESG_Prazo__c = prazo,
              ESG_Vendedor_Anterior__c = l.OwnerId,
              ESG_Chave_Idempotencia__c = chaveIdempotencia(l.Id, agora)
            )
          );
        }
      }

      if (!encerrar.isEmpty()) {
        Database.update(encerrar, true, AccessLevel.SYSTEM_MODE);
      }
      if (!atualizarLeads.isEmpty()) {
        Database.update(atualizarLeads, opcoesDml(true), AccessLevel.SYSTEM_MODE);
      }
      if (!novos.isEmpty()) {
        Database.upsert(novos, ESG_Evento_Jornada__c.ESG_Chave_Idempotencia__c, true, AccessLevel.SYSTEM_MODE);
      }
      if (!semVendedor.isEmpty()) {
        avisarDiretoria(semVendedor);
      }
    } catch (Exception e) {
      Database.rollback(sp);
      System.debug(
        LoggingLevel.ERROR,
        'ESGDistribuicaoSQLService.redistribuir: ' + e.getTypeName() + ': ' + e.getMessage() + '\n' + e.getStackTraceString()
      );
    }
  }

  /**
   * Para cada ciclo vencido, na ordem, o próximo vendedor do rodízio que não
   * seja o dono atual do Lead (o dono atual é pulado uma vez). Null = sem
   * vendedor. Mesma sequência de proximos(1) sucessivos, pedida em lotes.
   */
  private static List<Id> proximosExcluindoDono(List<ESG_Evento_Jornada__c> vencidos) {
    List<Id> sequencia = new List<Id>();
    Integer pos = 0;
    Boolean rodizioVazio = false;
    List<Id> resultado = new List<Id>();
    for (Integer i = 0; i < vencidos.size(); i++) {
      Id dono = vencidos[i].OwnerId;
      Id escolhido = null;
      for (Integer tentativa = 0; tentativa < 2 && !rodizioVazio; tentativa++) {
        if (pos >= sequencia.size()) {
          // Cada SQL restante consome ao menos uma vez da sequência: pedir
          // esse número nunca avança o ponteiro além do usado.
          List<Id> mais = SCORodizioService.proximos(CHAVE_ESTADO, GRUPO_RODIZIO, vencidos.size() - i);
          if (mais.isEmpty()) {
            rodizioVazio = true;
            break;
          }
          sequencia.addAll(mais);
        }
        Id candidato = sequencia[pos++];
        if (candidato != dono) {
          escolhido = candidato;
          break;
        }
      }
      resultado.add(escolhido);
    }
    return resultado;
  }

  /** Ciclos em ordem de prazo e Id (ordem estável do rodízio). */
  private static List<ESG_Evento_Jornada__c> ordenarCiclos(List<ESG_Evento_Jornada__c> ciclos) {
    List<CicloOrdenado> ordem = new List<CicloOrdenado>();
    for (ESG_Evento_Jornada__c c : ciclos) {
      ordem.add(new CicloOrdenado(c));
    }
    ordem.sort();
    List<ESG_Evento_Jornada__c> saida = new List<ESG_Evento_Jornada__c>();
    for (CicloOrdenado o : ordem) {
      saida.add(o.ciclo);
    }
    return saida;
  }

  private class CicloOrdenado implements Comparable {
    final ESG_Evento_Jornada__c ciclo;
    CicloOrdenado(ESG_Evento_Jornada__c c) {
      this.ciclo = c;
    }
    public Integer compareTo(Object outro) {
      ESG_Evento_Jornada__c b = ((CicloOrdenado) outro).ciclo;
      if (ciclo.ESG_Prazo__c != b.ESG_Prazo__c) {
        if (ciclo.ESG_Prazo__c == null) {
          return 1;
        }
        if (b.ESG_Prazo__c == null) {
          return -1;
        }
        return ciclo.ESG_Prazo__c < b.ESG_Prazo__c ? -1 : 1;
      }
      return String.valueOf(ciclo.Id).left(15).compareTo(String.valueOf(b.Id).left(15));
    }
  }

  // ==================================================================
  //  Contingência (N10)
  // ==================================================================

  /**
   * Caminho de erro: desfaz tudo (o ponteiro não avança e nenhum evento fica),
   * manda os elegíveis para a fila com "Contingência" em modo best-effort e
   * tenta o aviso. Nunca relança.
   */
  private static void contingenciaPorErro(Savepoint sp, List<Lead> elegiveis) {
    try {
      if (sp != null) {
        Database.rollback(sp);
      }
      if (elegiveis == null || elegiveis.isEmpty()) {
        return;
      }
      Id filaId = filaContingencia();
      List<Lead> atualizar = new List<Lead>();
      for (Lead l : elegiveis) {
        atualizar.add(new Lead(Id = l.Id, OwnerId = filaId, ESG_Distribuicao__c = DIST_CONTINGENCIA));
      }
      List<Database.SaveResult> resultados = Database.update(atualizar, opcoesDml(false), AccessLevel.SYSTEM_MODE);
      List<Lead> naFila = new List<Lead>();
      for (Integer i = 0; i < resultados.size(); i++) {
        if (resultados[i].isSuccess()) {
          naFila.add(elegiveis[i]);
        } else {
          System.debug(
            LoggingLevel.ERROR,
            'ESGDistribuicaoSQLService: contingência não gravada no Lead ' +
              atualizar[i].Id +
              ': ' +
              resultados[i].getErrors()[0].getMessage()
          );
        }
      }
      if (!naFila.isEmpty()) {
        avisarDiretoria(naFila);
      }
    } catch (Exception e2) {
      System.debug(
        LoggingLevel.ERROR,
        'ESGDistribuicaoSQLService.contingenciaPorErro: ' + e2.getTypeName() + ': ' + e2.getMessage()
      );
    }
  }

  /** Sem assignment rule (não reatribui o Lead distribuído); allOrNone conforme o caso. */
  private static Database.DMLOptions opcoesDml(Boolean allOrNone) {
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.assignmentRuleHeader.useDefaultRule = false;
    dmo.optAllOrNone = allOrNone;
    return dmo;
  }

  private static Id filaContingencia() {
    List<Group> filas = [
      SELECT Id
      FROM Group
      WHERE DeveloperName = :FILA_CONTINGENCIA AND Type = 'Queue'
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    if (filas.isEmpty()) {
      throw new DistribuicaoSQLException('Fila "' + FILA_CONTINGENCIA + '" não encontrada.');
    }
    return filas[0].Id;
  }

  /**
   * Um e-mail por transação para cada usuário ativo com papel Diretoria_ESG,
   * com Nome, curso e link de cada SQL. Sem destinatário, não envia. Falha de
   * envio não interrompe a distribuição.
   */
  @TestVisible
  private static void avisarDiretoria(List<Lead> leads) {
    try {
      List<User> diretoria = [
        SELECT Id
        FROM User
        WHERE IsActive = TRUE AND UserRole.DeveloperName = :PAPEL_DIRETORIA
        WITH SYSTEM_MODE
      ];
      if (diretoria.isEmpty() || leads == null || leads.isEmpty()) {
        return;
      }
      String base = URL.getOrgDomainUrl().toExternalForm();
      List<String> linhas = new List<String>{ CORPO_CONTINGENCIA, '' };
      for (Lead l : leads) {
        String nome = ((l.FirstName == null ? '' : l.FirstName) + ' ' + (l.LastName == null ? '' : l.LastName)).trim();
        String curso = l.ESG_Curso_Interesse__r?.Name;
        linhas.add(nome + ' — ' + (curso == null ? 'sem curso' : curso) + ' — ' + base + '/' + l.Id);
      }
      String corpo = String.join(linhas, '\n');
      List<Messaging.SingleEmailMessage> mensagens = new List<Messaging.SingleEmailMessage>();
      for (User u : diretoria) {
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setTargetObjectId(u.Id);
        m.setSaveAsActivity(false);
        m.setSubject(ASSUNTO_CONTINGENCIA);
        m.setPlainTextBody(corpo);
        mensagens.add(m);
      }
      for (Messaging.SendEmailResult envio : Messaging.sendEmail(mensagens, false)) {
        if (!envio.isSuccess()) {
          System.debug(
            LoggingLevel.ERROR,
            'ESGDistribuicaoSQLService: aviso de contingência não enviado: ' + envio.getErrors()[0].getMessage()
          );
        }
      }
    } catch (Exception e) {
      System.debug(LoggingLevel.ERROR, 'ESGDistribuicaoSQLService.avisarDiretoria: ' + e.getTypeName() + ': ' + e.getMessage());
    }
  }

  /** Falha controlada da distribuição de SQL ESG. */
  public class DistribuicaoSQLException extends Exception {
  }
}
