/**
 * CLICKUP-12145 (US-07) — Notificações e alertas por e-mail da S Company.
 *
 * Único ponto de envio dos e-mails do card, chamado pelos flows através de
 * SCONotificacaoEmailInvocable com (tipo, recordId):
 *   - TAREFA_CRIADA       Task SCO aberta, automática ou atribuída por outra pessoa;
 *   - METADE_PRAZO        alerta de metade do prazo (scheduled path), envio único;
 *   - EXECUTIVO_DEFINIDO  Executivo responsável do Lead SCO definido ou trocado;
 *   - OPORTUNIDADE_PARADA Oportunidade SCO aberta sem movimentação há 7 dias;
 *   - CADENCIA_SEM_RESPOSTA CLICKUP-12164 (US-16): Oportunidade SCO em "Proposta
 *     Emitida" há 30 dias corridos da emissão sem nenhum follow-up com resposta
 *     (scheduled path de SCO_Oportunidade_Fim_Cadencia);
 *   - PAUSA_11_MESES      CLICKUP-12165 (US-17): Oportunidade SCO em "Proposta
 *     Pausada" há 11 meses (scheduled path de SCO_Oportunidade_Pausa_Agendamentos);
 *     avisa o dono e os usuários do papel Diretoria_SCO.
 *
 * Regras de envio (Decisões funcionais do card):
 * - Relê os registros em SYSTEM_MODE e revalida as regras no momento do envio
 *   (o scheduled path roda dias depois do agendamento).
 * - `SingleEmailMessage` com `setTargetObjectId(usuário)` e
 *   `setSaveAsActivity(false)`: e-mail a usuário interno por targetObjectId não
 *   consome o limite diário de e-mails avulsos.
 * - Uma única chamada `Messaging.sendEmail` por execução, qualquer que seja o
 *   lote. Destinatário inativo não recebe.
 * - Remetente: o Org-Wide Email Address "Default No-Reply", quando existir.
 *   Sem ele e no contexto do usuário Automated Process (scheduled path), não
 *   envia: registra o motivo em debug e não lança exceção.
 * - Falha de envio nunca impede o salvamento: tudo é capturado e registrado.
 *
 * `without sharing` e SYSTEM_MODE de propósito: infraestrutura interna que lê
 * Leads, Oportunidades e tarefas de qualquer dono e roda também como Automated
 * Process. Não devolve dado ao usuário; só envia ao destinatário da regra.
 */
public without sharing class SCONotificacaoEmailService {
  public static final String TAREFA_CRIADA = 'TAREFA_CRIADA';
  public static final String METADE_PRAZO = 'METADE_PRAZO';
  public static final String EXECUTIVO_DEFINIDO = 'EXECUTIVO_DEFINIDO';
  public static final String OPORTUNIDADE_PARADA = 'OPORTUNIDADE_PARADA';
  public static final String CADENCIA_SEM_RESPOSTA = 'CADENCIA_SEM_RESPOSTA';
  public static final String PAUSA_11_MESES = 'PAUSA_11_MESES';

  public static final String RECORD_TYPE_SCO = 'SCO';
  public static final String BU_SCO = 'SCO';
  /**
   * Etapa que suspende o alerta de oportunidade parada. Comparação por texto: a
   * etapa chega com US-08/09. Não final só para o teste simular a etapa.
   */
  @TestVisible
  private static String etapaPausada = 'Proposta Pausada';
  public static final Integer DIAS_PARADA = 7;
  /** CLICKUP-12164: etapa da cadência de follow-up, dias corridos após a emissão e resultado que a encerra. */
  public static final String ETAPA_PROPOSTA_EMITIDA = 'Proposta Emitida';
  public static final Integer DIAS_CADENCIA = 30;
  public static final String RESULTADO_COM_RESPOSTA = 'Com resposta';
  /** CLICKUP-12165: papel cujos usuários ativos também recebem o aviso de pausa perto do limite. */
  public static final String PAPEL_DIRETORIA_SCO = 'Diretoria_SCO';

  @TestVisible
  private static final String MOTIVO_SEM_REMETENTE = 'Sem Org-Wide Email Address "Default No-Reply" e execução como Automated Process: e-mails S Company não enviados.';
  @TestVisible
  private static final String MOTIVO_SEM_COTA = 'Sem cota de Messaging.sendEmail na transação: e-mails S Company não enviados.';

  private static final String FUSO = 'America/Sao_Paulo';
  private static final String FORMATO_DATA_HORA = 'dd/MM/yyyy HH:mm';
  private static final String PREFIXO_ASSUNTO = 'S Company — ';
  private static final Set<String> STATUS_FECHADOS = new Set<String>{ 'Completed', 'Cancelada' };

  /** Mensagens montadas nesta transação (verificação de destinatário, assunto e corpo nos testes). */
  @TestVisible
  private static List<Messaging.SingleEmailMessage> mensagensMontadas = new List<Messaging.SingleEmailMessage>();

  /** Simula a execução como Automated Process (o usuário não pode ser usado em System.runAs). */
  @TestVisible
  private static Boolean simularAutomatedProcess = false;

  /** Resultado de uma execução do serviço. */
  public class Resultado {
    /** E-mails montados depois da revalidação. */
    public Integer montados = 0;
    /** E-mails aceitos pelo Messaging.sendEmail. */
    public Integer enviados = 0;
    /** Ids dos registros cujo e-mail foi aceito. */
    public Set<Id> registrosEnviados = new Set<Id>();
    /** Motivo de não envio do lote inteiro (sem remetente, sem cota ou exceção). */
    public String motivoNaoEnvio;
  }

  /** E-mail montado e o registro que o originou. */
  private class Pendente {
    String tipo;
    Id registroId;
    Messaging.SingleEmailMessage mensagem;

    Pendente(String tipo, Id registroId, Messaging.SingleEmailMessage mensagem) {
      this.tipo = tipo;
      this.registroId = registroId;
      this.mensagem = mensagem;
    }
  }

  /**
   * Atalho para um único tipo.
   *
   * @param tipo um dos quatro tipos do card
   * @param ids registros do tipo
   * @return resultado da execução
   */
  public static Resultado enviar(String tipo, List<Id> ids) {
    return enviar(new Map<String, Set<Id>>{ tipo => new Set<Id>(ids == null ? new List<Id>() : ids) });
  }

  /**
   * Revalida, monta e envia os e-mails de todos os tipos numa única chamada de
   * Messaging.sendEmail. Nunca lança exceção.
   *
   * @param idsPorTipo Ids de registro agrupados por tipo
   * @return resultado da execução
   */
  public static Resultado enviar(Map<String, Set<Id>> idsPorTipo) {
    Resultado r = new Resultado();
    try {
      List<Pendente> pendentes = montar(idsPorTipo);
      r.montados = pendentes.size();
      if (pendentes.isEmpty()) {
        return r;
      }

      Id remetente = remetentePadrao();
      if (remetente == null && executandoComoAutomatedProcess()) {
        r.motivoNaoEnvio = MOTIVO_SEM_REMETENTE;
        System.debug(LoggingLevel.ERROR, 'SCONotificacaoEmailService: ' + MOTIVO_SEM_REMETENTE + ' Registros: ' + ids(pendentes));
        return r;
      }
      // LimitException não pode ser capturada: protege a transação do usuário.
      if (Limits.getEmailInvocations() >= Limits.getLimitEmailInvocations()) {
        r.motivoNaoEnvio = MOTIVO_SEM_COTA;
        System.debug(LoggingLevel.ERROR, 'SCONotificacaoEmailService: ' + MOTIVO_SEM_COTA + ' Registros: ' + ids(pendentes));
        return r;
      }

      List<Messaging.SingleEmailMessage> mensagens = new List<Messaging.SingleEmailMessage>();
      for (Pendente p : pendentes) {
        if (remetente != null) {
          p.mensagem.setOrgWideEmailAddressId(remetente);
        }
        mensagens.add(p.mensagem);
      }
      mensagensMontadas.addAll(mensagens);

      List<Messaging.SendEmailResult> envios = Messaging.sendEmail(mensagens, false);
      List<Task> marcar = new List<Task>();
      for (Integer i = 0; i < envios.size(); i++) {
        Pendente p = pendentes[i];
        if (envios[i].isSuccess()) {
          r.enviados++;
          r.registrosEnviados.add(p.registroId);
          if (p.tipo == METADE_PRAZO) {
            marcar.add(new Task(Id = p.registroId, SCO_Alerta_Metade_Enviado__c = true));
          }
        } else {
          System.debug(
            LoggingLevel.ERROR,
            'SCONotificacaoEmailService: e-mail ' + p.tipo + ' de ' + p.registroId + ' não enviado: ' + envios[i].getErrors()[0].getMessage()
          );
        }
      }
      marcarAlertaEnviado(marcar);
    } catch (Exception e) {
      r.motivoNaoEnvio = e.getTypeName() + ': ' + e.getMessage();
      System.debug(LoggingLevel.ERROR, 'SCONotificacaoEmailService.enviar: ' + r.motivoNaoEnvio + '\n' + e.getStackTraceString());
    }
    return r;
  }

  // ---------------------------------------------------------------- montagem

  private static List<Pendente> montar(Map<String, Set<Id>> idsPorTipo) {
    List<Pendente> pendentes = new List<Pendente>();
    if (idsPorTipo == null) {
      return pendentes;
    }
    Set<Id> tarefasCriadas = idsDoTipo(idsPorTipo, TAREFA_CRIADA);
    Set<Id> tarefasMetade = idsDoTipo(idsPorTipo, METADE_PRAZO);
    Set<Id> leads = idsDoTipo(idsPorTipo, EXECUTIVO_DEFINIDO);
    Set<Id> oportunidades = idsDoTipo(idsPorTipo, OPORTUNIDADE_PARADA);
    Set<Id> cadencias = idsDoTipo(idsPorTipo, CADENCIA_SEM_RESPOSTA);
    Set<Id> pausas = idsDoTipo(idsPorTipo, PAUSA_11_MESES);
    for (String tipo : idsPorTipo.keySet()) {
      if (
        tipo != TAREFA_CRIADA &&
        tipo != METADE_PRAZO &&
        tipo != EXECUTIVO_DEFINIDO &&
        tipo != OPORTUNIDADE_PARADA &&
        tipo != CADENCIA_SEM_RESPOSTA &&
        tipo != PAUSA_11_MESES
      ) {
        System.debug(LoggingLevel.ERROR, 'SCONotificacaoEmailService: tipo desconhecido ignorado: ' + tipo);
      }
    }

    if (!tarefasCriadas.isEmpty() || !tarefasMetade.isEmpty()) {
      pendentes.addAll(montarTarefas(tarefasCriadas, tarefasMetade));
    }
    if (!leads.isEmpty()) {
      pendentes.addAll(montarExecutivo(leads));
    }
    if (!oportunidades.isEmpty()) {
      pendentes.addAll(montarOportunidadesParadas(oportunidades));
    }
    if (!cadencias.isEmpty()) {
      pendentes.addAll(montarCadenciasSemResposta(cadencias));
    }
    if (!pausas.isEmpty()) {
      pendentes.addAll(montarPausasPertoDoLimite(pausas));
    }
    return pendentes;
  }

  private static Set<Id> idsDoTipo(Map<String, Set<Id>> idsPorTipo, String tipo) {
    Set<Id> ids = idsPorTipo.containsKey(tipo) && idsPorTipo.get(tipo) != null ? new Set<Id>(idsPorTipo.get(tipo)) : new Set<Id>();
    ids.remove(null);
    return ids;
  }

  /** TAREFA_CRIADA e METADE_PRAZO: uma consulta de Task, uma de Lead, uma de Oportunidade e uma de User. */
  private static List<Pendente> montarTarefas(Set<Id> criadas, Set<Id> metade) {
    List<Pendente> pendentes = new List<Pendente>();
    Set<Id> todas = new Set<Id>(criadas);
    todas.addAll(metade);
    List<Task> tarefas = [
      SELECT
        Id,
        Subject,
        Status,
        IsClosed,
        OwnerId,
        CreatedById,
        WhoId,
        WhatId,
        ActivityDate,
        BU_Atividade__c,
        SCO_Tipo_Tarefa__c,
        SCO_Prazo__c,
        SCO_Alerta_Metade_Prazo__c,
        SCO_Alerta_Metade_Enviado__c
      FROM Task
      WHERE Id IN :todas
      WITH SYSTEM_MODE
    ];

    Set<Id> whoIds = new Set<Id>();
    Set<Id> whatIds = new Set<Id>();
    Set<Id> donos = new Set<Id>();
    for (Task t : tarefas) {
      if (t.WhoId != null) {
        whoIds.add(t.WhoId);
      }
      if (t.WhatId != null) {
        whatIds.add(t.WhatId);
      }
      donos.add(t.OwnerId);
    }
    Map<Id, String> nomeRegistro = registrosSco(whoIds, whatIds);
    Set<Id> ativos = usuariosAtivos(donos);
    Map<String, String> rotuloTipo = rotulos(Task.SCO_Tipo_Tarefa__c.getDescribe());
    String base = URL.getOrgDomainUrl().toExternalForm();
    Datetime agora = Datetime.now();

    for (Task t : tarefas) {
      Id registro = registroScoDaTarefa(t, nomeRegistro);
      Boolean aberta = !t.IsClosed && !STATUS_FECHADOS.contains(t.Status);
      Boolean elegivel = t.BU_Atividade__c == BU_SCO && aberta && registro != null && ativos.contains(t.OwnerId);
      if (!elegivel) {
        continue;
      }
      String tipoLabel = t.SCO_Tipo_Tarefa__c == null
        ? 'Manual'
        : (rotuloTipo.containsKey(t.SCO_Tipo_Tarefa__c) ? rotuloTipo.get(t.SCO_Tipo_Tarefa__c) : t.SCO_Tipo_Tarefa__c);
      String corpo = String.join(
        new List<String>{
          'Assunto: ' + texto(t.Subject),
          'Tipo: ' + tipoLabel,
          'Prazo: ' + prazoTexto(t),
          'Registro: ' + texto(nomeRegistro.get(registro)),
          base + '/' + registro
        },
        '\n'
      );

      if (criadas.contains(t.Id) && (t.SCO_Tipo_Tarefa__c != null || t.OwnerId != t.CreatedById)) {
        pendentes.add(new Pendente(TAREFA_CRIADA, t.Id, mensagem(t.OwnerId, 'Nova tarefa: ' + texto(t.Subject), corpo)));
      }
      if (
        metade.contains(t.Id) &&
        t.SCO_Prazo__c != null &&
        !t.SCO_Alerta_Metade_Enviado__c &&
        t.SCO_Alerta_Metade_Prazo__c != null &&
        t.SCO_Alerta_Metade_Prazo__c <= agora
      ) {
        pendentes.add(new Pendente(METADE_PRAZO, t.Id, mensagem(t.OwnerId, 'Metade do prazo: ' + texto(t.Subject), corpo)));
      }
    }
    return pendentes;
  }

  /** Oportunidade SCO (WhatId) tem precedência sobre Lead SCO (WhoId), como no carimbo de BU. */
  private static Id registroScoDaTarefa(Task t, Map<Id, String> nomeRegistro) {
    if (t.WhatId != null && nomeRegistro.containsKey(t.WhatId)) {
      return t.WhatId;
    }
    if (t.WhoId != null && nomeRegistro.containsKey(t.WhoId)) {
      return t.WhoId;
    }
    return null;
  }

  /** Nome dos Leads e Oportunidades com record type SCO entre os Ids informados. */
  private static Map<Id, String> registrosSco(Set<Id> whoIds, Set<Id> whatIds) {
    Map<Id, String> nomes = new Map<Id, String>();
    Set<Id> leadIds = new Set<Id>();
    for (Id i : whoIds) {
      if (i.getSobjectType() == Lead.SObjectType) {
        leadIds.add(i);
      }
    }
    Set<Id> oppIds = new Set<Id>();
    for (Id i : whatIds) {
      if (i.getSobjectType() == Opportunity.SObjectType) {
        oppIds.add(i);
      }
    }
    if (!leadIds.isEmpty()) {
      for (Lead l : [
        SELECT Id, Name
        FROM Lead
        WHERE Id IN :leadIds AND RecordType.DeveloperName = :RECORD_TYPE_SCO
        WITH SYSTEM_MODE
      ]) {
        nomes.put(l.Id, l.Name);
      }
    }
    if (!oppIds.isEmpty()) {
      for (Opportunity o : [
        SELECT Id, Name
        FROM Opportunity
        WHERE Id IN :oppIds AND RecordType.DeveloperName = :RECORD_TYPE_SCO
        WITH SYSTEM_MODE
      ]) {
        nomes.put(o.Id, o.Name);
      }
    }
    return nomes;
  }

  /** EXECUTIVO_DEFINIDO: Lead SCO não convertido com Executivo ativo. */
  private static List<Pendente> montarExecutivo(Set<Id> leadIds) {
    List<Pendente> pendentes = new List<Pendente>();
    List<Lead> leads = [
      SELECT Id, Name, Company, IsConverted, RecordType.DeveloperName, SCO_Executivo_Responsavel__c, SCO_Data_Reuniao_Agendada__c
      FROM Lead
      WHERE Id IN :leadIds
      WITH SYSTEM_MODE
    ];
    Set<Id> executivos = new Set<Id>();
    for (Lead l : leads) {
      if (l.SCO_Executivo_Responsavel__c != null) {
        executivos.add(l.SCO_Executivo_Responsavel__c);
      }
    }
    Set<Id> ativos = usuariosAtivos(executivos);
    String base = URL.getOrgDomainUrl().toExternalForm();
    for (Lead l : leads) {
      if (
        l.RecordType == null ||
        l.RecordType.DeveloperName != RECORD_TYPE_SCO ||
        l.IsConverted ||
        l.SCO_Executivo_Responsavel__c == null ||
        !ativos.contains(l.SCO_Executivo_Responsavel__c)
      ) {
        continue;
      }
      String corpo = String.join(
        new List<String>{
          'Lead: ' + texto(l.Name),
          'Empresa: ' + texto(l.Company),
          'Reunião agendada: ' +
          (l.SCO_Data_Reuniao_Agendada__c == null ? 'a definir' : l.SCO_Data_Reuniao_Agendada__c.format(FORMATO_DATA_HORA, FUSO)),
          base + '/' + l.Id
        },
        '\n'
      );
      pendentes.add(
        new Pendente(
          EXECUTIVO_DEFINIDO,
          l.Id,
          mensagem(l.SCO_Executivo_Responsavel__c, 'Você é o executivo da reunião com ' + texto(l.Company), corpo)
        )
      );
    }
    return pendentes;
  }

  /** OPORTUNIDADE_PARADA: SCO, aberta, fora de "Proposta Pausada" e sem movimentação há 7 dias. */
  private static List<Pendente> montarOportunidadesParadas(Set<Id> oppIds) {
    List<Pendente> pendentes = new List<Pendente>();
    List<Opportunity> opps = [
      SELECT Id, Name, StageName, IsClosed, OwnerId, RecordType.DeveloperName, SCO_Ultima_Movimentacao__c
      FROM Opportunity
      WHERE Id IN :oppIds
      WITH SYSTEM_MODE
    ];
    Set<Id> donos = new Set<Id>();
    for (Opportunity o : opps) {
      donos.add(o.OwnerId);
    }
    Set<Id> ativos = usuariosAtivos(donos);
    Map<String, String> rotuloEtapa = rotulos(Opportunity.StageName.getDescribe());
    String base = URL.getOrgDomainUrl().toExternalForm();
    Datetime limite = Datetime.now().addDays(-DIAS_PARADA);
    for (Opportunity o : opps) {
      if (
        o.RecordType == null ||
        o.RecordType.DeveloperName != RECORD_TYPE_SCO ||
        o.IsClosed ||
        o.StageName == etapaPausada ||
        o.SCO_Ultima_Movimentacao__c == null ||
        o.SCO_Ultima_Movimentacao__c > limite ||
        !ativos.contains(o.OwnerId)
      ) {
        continue;
      }
      String corpo = String.join(
        new List<String>{
          'Oportunidade: ' + texto(o.Name),
          'Etapa: ' + (rotuloEtapa.containsKey(o.StageName) ? rotuloEtapa.get(o.StageName) : texto(o.StageName)),
          'Última movimentação: ' + o.SCO_Ultima_Movimentacao__c.format(FORMATO_DATA_HORA, FUSO),
          base + '/' + o.Id
        },
        '\n'
      );
      pendentes.add(
        new Pendente(OPORTUNIDADE_PARADA, o.Id, mensagem(o.OwnerId, 'Oportunidade parada há 7 dias: ' + texto(o.Name), corpo))
      );
    }
    return pendentes;
  }

  /**
   * CADENCIA_SEM_RESPOSTA (CLICKUP-12164): Oportunidade SCO em "Proposta Emitida",
   * hoje (São Paulo) >= emissão + 30 dias corridos, nenhuma Task da Oportunidade
   * com Resultado do follow-up "Com resposta" e dono ativo. Uma consulta de
   * Opportunity, uma de Task e uma de User.
   */
  private static List<Pendente> montarCadenciasSemResposta(Set<Id> oppIds) {
    List<Pendente> pendentes = new List<Pendente>();
    List<Opportunity> opps = [
      SELECT Id, Name, StageName, OwnerId, RecordType.DeveloperName, SCO_Data_Emissao_Proposta__c
      FROM Opportunity
      WHERE Id IN :oppIds
      WITH SYSTEM_MODE
    ];
    Set<Id> respondidas = new Set<Id>();
    for (Task t : [
      SELECT WhatId
      FROM Task
      WHERE WhatId IN :oppIds AND SCO_Resultado_Follow_Up__c = :RESULTADO_COM_RESPOSTA
      WITH SYSTEM_MODE
    ]) {
      respondidas.add(t.WhatId);
    }
    Set<Id> donos = new Set<Id>();
    for (Opportunity o : opps) {
      donos.add(o.OwnerId);
    }
    Set<Id> ativos = usuariosAtivos(donos);
    Map<String, String> rotuloEtapa = rotulos(Opportunity.StageName.getDescribe());
    String base = URL.getOrgDomainUrl().toExternalForm();
    Date hoje = SOLBusinessHoursHelper.dataEm(Datetime.now(), SOLBusinessHoursHelper.TZ_SAO_PAULO);
    for (Opportunity o : opps) {
      if (
        o.RecordType == null ||
        o.RecordType.DeveloperName != RECORD_TYPE_SCO ||
        o.StageName != ETAPA_PROPOSTA_EMITIDA ||
        o.SCO_Data_Emissao_Proposta__c == null ||
        hoje < o.SCO_Data_Emissao_Proposta__c.addDays(DIAS_CADENCIA) ||
        respondidas.contains(o.Id) ||
        !ativos.contains(o.OwnerId)
      ) {
        continue;
      }
      String corpo = String.join(
        new List<String>{
          'Oportunidade: ' + texto(o.Name),
          'Etapa: ' + (rotuloEtapa.containsKey(o.StageName) ? rotuloEtapa.get(o.StageName) : texto(o.StageName)),
          'Data de emissão da proposta: ' + dataTexto(o.SCO_Data_Emissao_Proposta__c),
          base + '/' + o.Id
        },
        '\n'
      );
      pendentes.add(
        new Pendente(CADENCIA_SEM_RESPOSTA, o.Id, mensagem(o.OwnerId, 'Cadência encerrada sem resposta: ' + texto(o.Name), corpo))
      );
    }
    return pendentes;
  }

  /**
   * PAUSA_11_MESES (CLICKUP-12165): Oportunidade SCO ainda em "Proposta Pausada"
   * com data de entrada na pausa. Destinatários: dono ativo + usuários ativos com
   * papel Diretoria_SCO, sem repetir o mesmo usuário. Uma consulta de Opportunity,
   * uma de User (dono) e uma de User (Diretoria).
   *
   * @param oppIds Oportunidades do scheduled path de 11 meses
   * @return e-mails montados, um por destinatário e Oportunidade
   */
  private static List<Pendente> montarPausasPertoDoLimite(Set<Id> oppIds) {
    List<Pendente> pendentes = new List<Pendente>();
    List<Opportunity> opps = [
      SELECT Id, Name, StageName, OwnerId, RecordType.DeveloperName, SCO_Data_Entrada_Pausa__c, SCO_Data_Prevista_Retomada__c
      FROM Opportunity
      WHERE Id IN :oppIds
      WITH SYSTEM_MODE
    ];
    Set<Id> donos = new Set<Id>();
    for (Opportunity o : opps) {
      donos.add(o.OwnerId);
    }
    Set<Id> ativos = usuariosAtivos(donos);
    List<Id> diretoria = new List<Id>(
      new Map<Id, User>(
          [
            SELECT Id
            FROM User
            WHERE IsActive = TRUE AND UserRole.DeveloperName = :PAPEL_DIRETORIA_SCO
            WITH SYSTEM_MODE
            ORDER BY Id
          ]
        )
        .keySet()
    );
    String base = URL.getOrgDomainUrl().toExternalForm();
    for (Opportunity o : opps) {
      if (
        o.RecordType == null ||
        o.RecordType.DeveloperName != RECORD_TYPE_SCO ||
        o.StageName != etapaPausada ||
        o.SCO_Data_Entrada_Pausa__c == null
      ) {
        continue;
      }
      String corpo = String.join(
        new List<String>{
          'Oportunidade: ' + texto(o.Name),
          'Data de entrada na pausa: ' + dataTexto(o.SCO_Data_Entrada_Pausa__c),
          'Data prevista de retomada: ' + (o.SCO_Data_Prevista_Retomada__c == null ? 'não informada' : dataTexto(o.SCO_Data_Prevista_Retomada__c)),
          'O limite de 12 meses em pausa está próximo: retome ou encerre a oportunidade.',
          base + '/' + o.Id
        },
        '\n'
      );
      Set<Id> destinatarios = new Set<Id>();
      if (ativos.contains(o.OwnerId)) {
        destinatarios.add(o.OwnerId);
      }
      destinatarios.addAll(diretoria);
      for (Id usuario : destinatarios) {
        pendentes.add(new Pendente(PAUSA_11_MESES, o.Id, mensagem(usuario, 'Pausa perto do limite: ' + texto(o.Name), corpo)));
      }
    }
    return pendentes;
  }

  // ---------------------------------------------------------------- apoio

  private static Messaging.SingleEmailMessage mensagem(Id usuarioId, String assunto, String corpo) {
    Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
    m.setTargetObjectId(usuarioId);
    m.setSaveAsActivity(false);
    m.setSubject(PREFIXO_ASSUNTO + assunto);
    m.setPlainTextBody(corpo);
    return m;
  }

  /** Prazo exato em São Paulo; sem ele, a Data de vencimento; sem nenhum, "sem prazo". */
  private static String prazoTexto(Task t) {
    if (t.SCO_Prazo__c != null) {
      return t.SCO_Prazo__c.format(FORMATO_DATA_HORA, FUSO);
    }
    if (t.ActivityDate != null) {
      return dataTexto(t.ActivityDate);
    }
    return 'sem prazo';
  }

  /** Data no formato dd/MM/yyyy. */
  private static String dataTexto(Date d) {
    return String.valueOf(d.day()).leftPad(2, '0') + '/' + String.valueOf(d.month()).leftPad(2, '0') + '/' + d.year();
  }

  private static Set<Id> usuariosAtivos(Set<Id> ids) {
    Set<Id> usuarios = new Set<Id>();
    for (Id i : ids) {
      if (i != null && i.getSobjectType() == User.SObjectType) {
        usuarios.add(i);
      }
    }
    if (usuarios.isEmpty()) {
      return new Set<Id>();
    }
    return new Map<Id, User>([SELECT Id FROM User WHERE Id IN :usuarios AND IsActive = TRUE WITH SYSTEM_MODE]).keySet();
  }

  private static Map<String, String> rotulos(Schema.DescribeFieldResult campo) {
    Map<String, String> m = new Map<String, String>();
    for (Schema.PicklistEntry pe : campo.getPicklistValues()) {
      m.put(pe.getValue(), pe.getLabel());
    }
    return m;
  }

  /**
   * Org-Wide Email Address de "Default No-Reply" (Purpose DefaultNoreply ou
   * UserSelectionAndDefaultNoReply). Null quando a org não tem.
   */
  private static Id remetentePadrao() {
    List<OrgWideEmailAddress> owas = [
      SELECT Id
      FROM OrgWideEmailAddress
      WHERE Purpose IN ('DefaultNoreply', 'UserSelectionAndDefaultNoReply')
      WITH SYSTEM_MODE
      LIMIT 1
    ];
    return owas.isEmpty() ? null : owas[0].Id;
  }

  private static Boolean executandoComoAutomatedProcess() {
    return UserInfo.getUserType() == 'AutomatedProcess' || (Test.isRunningTest() && simularAutomatedProcess);
  }

  /** Marca o envio único do alerta de metade do prazo; falha é registrada, não relançada. */
  private static void marcarAlertaEnviado(List<Task> tarefas) {
    if (tarefas.isEmpty()) {
      return;
    }
    List<Database.SaveResult> srs = Database.update(tarefas, false, AccessLevel.SYSTEM_MODE);
    for (Integer i = 0; i < srs.size(); i++) {
      if (!srs[i].isSuccess()) {
        System.debug(
          LoggingLevel.ERROR,
          'SCONotificacaoEmailService: alerta de metade não marcado em ' + tarefas[i].Id + ': ' + srs[i].getErrors()[0].getMessage()
        );
      }
    }
  }

  private static String ids(List<Pendente> pendentes) {
    List<String> s = new List<String>();
    for (Pendente p : pendentes) {
      s.add(p.tipo + ':' + p.registroId);
    }
    return String.join(s, ', ');
  }

  private static String texto(String valor) {
    return valor == null ? '' : valor;
  }
}
