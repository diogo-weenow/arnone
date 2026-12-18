/**
 * CLICKUP-12157 — Distribuição de entrada dos Leads da S Company (record type
 * SCO): rodízio de Leads inbound entre os BDRs.
 *
 * É chamada pela camada de acionamento (SCODistribuicaoLeadInvocable, a partir
 * do Flow SCO_Distribuir_Lead) com uma coleção de Ids de Lead.
 *
 * Infraestrutura interna executada em CONTEXTO DE SISTEMA. A classe não faz
 * `WITH USER_MODE` / `stripInaccessible` de propósito: precisa trocar o dono
 * para BDR ou fila e gravar o resultado, independentemente de quem criou o
 * Lead (BDR, Marketing, integração, bot, Automated Process, formulário).
 * `without sharing` controla apenas o compartilhamento em nível de registro;
 * não tem efeito sobre CRUD ou FLS.
 *
 * Regras (Decisões funcionais do card, com a decisão do PO que tirou o canal
 * de entrada da regra):
 * - Só Lead SCO, não convertido, com `SCO_Distribuicao__c` vazio e criado a
 *   partir da vigência do estado `SCO_BDR` (`Inicio_Vigencia__c`). O campo é
 *   gravado uma única vez e o Lead nunca é reprocessado. Os critérios são
 *   revalidados depois do lock no estado. Lead antigo (anterior à vigência) é
 *   ignorado sem escrita; não há backfill.
 * - O flow é magro (padrão SOL_Distribuir_Lead, sem ISNEW): a regra de
 *   atribuição regrava o Lead na mesma transação e o flow after-save é
 *   avaliado como atualização. A idempotência e a vigência ficam aqui.
 * - Origem fora do rodízio (`Lista_Outbound`, `Carteira_Vendedor`) ou origem
 *   que não é inbound: dono inalterado, "Fora do rodízio".
 * - Origem inbound, quem quer que tenha criado ou importado o Lead (inclusive
 *   BDR, Executivo e Diretora): rodízio entre os membros ativos do grupo
 *   `SCO_Rodizio_BDR` via SCORodizioService, na ordem CreatedDate, Id.
 *   "Rodízio".
 * - Sem BDR disponível (lista vazia: estado inativo, grupo vazio ou
 *   inexistente) ou erro inesperado: fila `Fila_Leads_SCO`, "Contingência", e
 *   um e-mail por transação para os usuários ativos com papel `Diretoria_SCO`.
 * - O `update` usa DMLOptions com `useDefaultRule = false`: a assignment rule
 *   não reatribui o Lead já distribuído.
 * - Nunca relança exceção: a criação do Lead não falha por causa do rodízio.
 */
public without sharing class SCODistribuicaoLeadService {
  public static final String RECORD_TYPE_SCO = 'SCO';
  public static final String CHAVE_ESTADO = 'SCO_BDR';
  public static final String GRUPO_RODIZIO = 'SCO_Rodizio_BDR';
  public static final String FILA_CONTINGENCIA = 'Fila_Leads_SCO';

  public static final String RESULTADO_RODIZIO = 'Rodízio';
  public static final String RESULTADO_CONTINGENCIA = 'Contingência';
  public static final String RESULTADO_FORA = 'Fora do rodízio';

  /** Origens inbound (API names de LeadSource) que entram no rodízio. */
  public static final Set<String> ORIGENS_INBOUND = new Set<String>{
    'Pago',
    'Organico_Site',
    'Indicacao',
    'Evento_Webinar',
    'Parceiro',
    // Formulário do site/landing page (valor API = rótulo). Correção de 17/12/2026.
    'Formulário'
  };

  /** Papel que recebe o aviso de contingência. */
  public static final String PAPEL_DIRETORIA_SCO = 'Diretoria_SCO';

  @TestVisible
  private static final String ASSUNTO_CONTINGENCIA = 'S Company — Lead inbound sem BDR disponível no rodízio';
  @TestVisible
  private static final String CORPO_CONTINGENCIA = 'Os Leads abaixo foram para a fila S Company — Inbound porque nenhum BDR estava disponível no rodízio:';

  /** Força uma exceção depois da classificação (teste do caminho de erro). */
  @TestVisible
  private static Boolean forcarErro = false;

  /**
   * Distribui os Leads informados. Bulk-safe: nenhuma consulta ou DML dentro
   * de laço; um único `update` de Leads.
   *
   * @param leadIds Ids de Lead de qualquer record type; só os SCO elegíveis são
   *   processados.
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
      // Pré-filtro SEM lock (até 2 SOQL): Leads antigos editados, criados antes
      // da vigência, saem aqui sem nenhuma escrita. Sem vigência gravada, vale
      // a que será gravada agora (agora - 1 min).
      Datetime vigenciaPrevia = SCORodizioService.inicioVigencia(CHAVE_ESTADO);
      if (vigenciaPrevia == null) {
        vigenciaPrevia = System.now().addMinutes(-1);
      }
      if (filtrarElegiveis(consultarLeads(ids), vigenciaPrevia).isEmpty()) {
        return;
      }

      sp = Database.setSavepoint();

      // Lock no estado (cria e grava a vigência, se preciso) e REVALIDAÇÃO
      // dos Leads depois do lock: uma transação concorrente que já distribuiu
      // estes Leads commitou antes, e a releitura enxerga o campo preenchido.
      Datetime vigencia = SCORodizioService.vigenciaComLock(CHAVE_ESTADO);
      elegiveis = filtrarElegiveis(consultarLeads(ids), vigencia);
      if (elegiveis.isEmpty()) {
        return;
      }

      List<Lead> rodizio = new List<Lead>();
      Id filaId = null;
      for (Lead l : elegiveis) {
        if (classificar(l) == RESULTADO_RODIZIO) {
          rodizio.add(l);
        } else {
          l.SCO_Distribuicao__c = RESULTADO_FORA;
        }
      }

      List<Lead> contingencia = new List<Lead>();
      if (!rodizio.isEmpty()) {
        List<Id> donos = SCORodizioService.proximos(
          CHAVE_ESTADO,
          GRUPO_RODIZIO,
          rodizio.size()
        );
        if (donos.size() == rodizio.size()) {
          for (Integer i = 0; i < rodizio.size(); i++) {
            rodizio[i].OwnerId = donos[i];
            rodizio[i].SCO_Distribuicao__c = RESULTADO_RODIZIO;
          }
        } else {
          filaId = filaContingencia();
          for (Lead l : rodizio) {
            l.OwnerId = filaId;
            l.SCO_Distribuicao__c = RESULTADO_CONTINGENCIA;
          }
          contingencia.addAll(rodizio);
        }
      }

      if (forcarErro && Test.isRunningTest()) {
        throw new DistribuicaoException('Erro forçado em teste.');
      }

      Database.update(elegiveis, opcoesDml(true));

      if (!contingencia.isEmpty()) {
        avisarDiretoria(contingencia);
      }
    } catch (Exception e) {
      System.debug(
        LoggingLevel.ERROR,
        'SCODistribuicaoLeadService.distribuir: ' +
          e.getTypeName() +
          ': ' +
          e.getMessage() +
          '\n' +
          e.getStackTraceString()
      );
      contingenciaPorErro(sp, elegiveis);
    }
  }

  /** Lê os Leads na ordem do rodízio: CreatedDate e depois Id. */
  private static List<Lead> consultarLeads(Set<Id> ids) {
    return [
      SELECT
        Id,
        FirstName,
        LastName,
        Company,
        RecordType.DeveloperName,
        LeadSource,
        CreatedDate,
        OwnerId,
        SCO_Distribuicao__c,
        IsConverted
      FROM Lead
      WHERE Id IN :ids
      ORDER BY CreatedDate ASC, Id ASC
    ];
  }

  /**
   * Elegível: SCO, `SCO_Distribuicao__c` vazio, não convertido e criado a
   * partir da vigência. O resto é ignorado sem escrita (dado histórico não é
   * reinterpretado).
   */
  @TestVisible
  private static List<Lead> filtrarElegiveis(
    List<Lead> leads,
    Datetime vigencia
  ) {
    List<Lead> elegiveis = new List<Lead>();
    for (Lead l : leads) {
      if (
        l.RecordType.DeveloperName == RECORD_TYPE_SCO &&
        String.isBlank(l.SCO_Distribuicao__c) &&
        !l.IsConverted &&
        vigencia != null &&
        l.CreatedDate >= vigencia
      ) {
        elegiveis.add(l);
      }
    }
    return elegiveis;
  }

  /**
   * Classifica um Lead SCO elegível pela origem: Rodízio (inbound) ou Fora do
   * rodízio. Quem criou o Lead não importa (decisão do PO). A contingência é
   * decidida depois, pela disponibilidade de BDR.
   */
  @TestVisible
  private static String classificar(Lead l) {
    return ORIGENS_INBOUND.contains(l.LeadSource)
      ? RESULTADO_RODIZIO
      : RESULTADO_FORA;
  }

  /**
   * Caminho de erro: desfaz o que foi feito (o ponteiro não avança), manda os
   * elegíveis para a fila com "Contingência" em modo best-effort e tenta o
   * aviso. Nunca relança.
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
        atualizar.add(
          new Lead(
            Id = l.Id,
            OwnerId = filaId,
            SCO_Distribuicao__c = RESULTADO_CONTINGENCIA
          )
        );
      }
      List<Database.SaveResult> resultados = Database.update(
        atualizar,
        opcoesDml(false)
      );
      List<Lead> naFila = new List<Lead>();
      for (Integer i = 0; i < resultados.size(); i++) {
        if (resultados[i].isSuccess()) {
          naFila.add(elegiveis[i]);
        } else {
          System.debug(
            LoggingLevel.ERROR,
            'SCODistribuicaoLeadService: contingência não gravada no Lead ' +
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
        'SCODistribuicaoLeadService.contingenciaPorErro: ' +
          e2.getTypeName() +
          ': ' +
          e2.getMessage()
      );
    }
  }

  /** DMLOptions do update: sem assignment rule; allOrNone conforme o caso. */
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
      LIMIT 1
    ];
    if (filas.isEmpty()) {
      throw new DistribuicaoException(
        'Fila "' + FILA_CONTINGENCIA + '" não encontrada.'
      );
    }
    return filas[0].Id;
  }

  /**
   * Um e-mail por transação para cada usuário ativo com papel Diretoria_SCO,
   * listando os Leads que foram para a fila. Sem destinatário, não envia. Falha
   * de envio não interrompe a distribuição.
   */
  @TestVisible
  private static void avisarDiretoria(List<Lead> leads) {
    try {
      List<User> diretoria = [
        SELECT Id
        FROM User
        WHERE
          IsActive = true
          AND UserRole.DeveloperName = :PAPEL_DIRETORIA_SCO
      ];
      if (diretoria.isEmpty() || leads == null || leads.isEmpty()) {
        return;
      }

      String base = URL.getOrgDomainUrl().toExternalForm();
      List<String> linhas = new List<String>{ CORPO_CONTINGENCIA, '' };
      for (Lead l : leads) {
        String nome = String.join(
          new List<String>{
            l.FirstName == null ? '' : l.FirstName,
            l.LastName == null ? '' : l.LastName
          },
          ' '
        ).trim();
        linhas.add(
          nome +
            ' — ' +
            (l.Company == null ? '' : l.Company) +
            ' — ' +
            base +
            '/' +
            l.Id
        );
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
      List<Messaging.SendEmailResult> envios = Messaging.sendEmail(
        mensagens,
        false
      );
      for (Messaging.SendEmailResult envio : envios) {
        if (!envio.isSuccess()) {
          System.debug(
            LoggingLevel.ERROR,
            'SCODistribuicaoLeadService: aviso de contingência não enviado: ' +
              envio.getErrors()[0].getMessage()
          );
        }
      }
    } catch (Exception e) {
      System.debug(
        LoggingLevel.ERROR,
        'SCODistribuicaoLeadService.avisarDiretoria: ' +
          e.getTypeName() +
          ': ' +
          e.getMessage()
      );
    }
  }

  /** Falha controlada da distribuição S Company. */
  public class DistribuicaoException extends Exception {
  }
}
