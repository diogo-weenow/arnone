/**
 * CLICKUP-12161 — Executivo responsável automático do Lead da S Company
 * (record type SCO) ao entrar em "Reunião agendada".
 *
 * É chamada pela camada de acionamento (SCOExecutivoResponsavelInvocable, a
 * partir do Flow after-save SCO_Definir_Executivo_Responsavel) com uma coleção
 * de Ids de Lead.
 *
 * Infraestrutura interna executada em CONTEXTO DE SISTEMA. A classe não faz
 * `WITH USER_MODE` / `stripInaccessible` de propósito: precisa ler a Conta
 * cliente (campos S Company sem FLS para BDR) e gravar o Executivo, que é
 * somente leitura para quem agenda a reunião (BDR). `without sharing` controla
 * apenas o compartilhamento em nível de registro; não tem efeito sobre CRUD ou
 * FLS.
 *
 * Regras (Decisões funcionais do card):
 * - Só Lead SCO, em "Reunião agendada", com Executivo vazio e não convertido.
 *   O campo vazio é revalidado aqui (releitura): a automação nunca troca um
 *   Executivo já preenchido.
 * - Prioridade 1: Conta com o mesmo `CNPJ_Normalizado__c` (não vazio), com
 *   `SCO_Cliente_Desde__c` preenchido e `SCO_Executivo__c` ativo. O Executivo é
 *   o da Conta e o ponteiro do rodízio não anda.
 * - Prioridade 2: rodízio entre os membros diretos, do tipo usuário e ativos do
 *   grupo `SCO_Rodizio_Executivo`, via SCORodizioService (chave
 *   `SCO_EXECUTIVO`), na ordem LastModifiedDate, Id.
 * - Sem executivo disponível: Executivo vazio e um e-mail por transação para
 *   os usuários ativos com papel `Diretoria_SCO`.
 * - Em exceção: nada é preenchido (rollback, o ponteiro não anda), o e-mail é
 *   tentado e a exceção não é relançada. O salvamento do Lead nunca falha por
 *   causa deste preenchimento.
 */
public without sharing class SCOExecutivoResponsavelService {
  public static final String RECORD_TYPE_SCO = 'SCO';
  public static final String STATUS_REUNIAO_AGENDADA = 'Reunião agendada';
  public static final String CHAVE_ESTADO = 'SCO_EXECUTIVO';
  public static final String GRUPO_RODIZIO = 'SCO_Rodizio_Executivo';
  public static final String PAPEL_DIRETORIA_SCO = 'Diretoria_SCO';

  @TestVisible
  private static final String ASSUNTO_SEM_EXECUTIVO = 'S Company — Reunião agendada sem executivo disponível no rodízio';
  @TestVisible
  private static final String CORPO_SEM_EXECUTIVO = 'Defina manualmente o Executivo responsável dos Leads abaixo:';

  private static final String FUSO_BRASIL = 'America/Sao_Paulo';

  /** Força uma exceção antes do update (teste do caminho de erro). */
  @TestVisible
  private static Boolean forcarErro = false;

  /**
   * Define o Executivo responsável dos Leads informados. Bulk-safe: número fixo
   * de consultas e um único `update` de Leads, qualquer que seja o lote.
   *
   * @param leadIds Ids de Lead de qualquer record type; só os SCO elegíveis são
   *   processados.
   */
  public static void definir(List<Id> leadIds) {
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
      elegiveis = filtrarElegiveis(consultarLeads(ids));
      if (elegiveis.isEmpty()) {
        return;
      }

      sp = Database.setSavepoint();

      // Prioridade 1: executivo da Conta cliente com o mesmo CNPJ.
      Map<String, Id> executivoPorCnpj = executivosDasContasCliente(elegiveis);
      List<Lead> rodizio = new List<Lead>();
      for (Lead l : elegiveis) {
        Id executivoConta = executivoPorCnpj.get(chaveCnpj(l.CNPJ_Normalizado__c));
        if (executivoConta != null) {
          l.SCO_Executivo_Responsavel__c = executivoConta;
        } else {
          rodizio.add(l);
        }
      }

      // Prioridade 2: rodízio (um executivo por Lead restante, na ordem lida).
      List<Lead> semExecutivo = new List<Lead>();
      if (!rodizio.isEmpty()) {
        List<Id> executivos = SCORodizioService.proximos(
          CHAVE_ESTADO,
          GRUPO_RODIZIO,
          rodizio.size()
        );
        if (executivos.size() == rodizio.size()) {
          for (Integer i = 0; i < rodizio.size(); i++) {
            rodizio[i].SCO_Executivo_Responsavel__c = executivos[i];
          }
        } else {
          semExecutivo.addAll(rodizio);
        }
      }

      if (forcarErro && Test.isRunningTest()) {
        throw new ExecutivoException('Erro forçado em teste.');
      }

      List<Lead> atualizar = new List<Lead>();
      for (Lead l : elegiveis) {
        if (l.SCO_Executivo_Responsavel__c != null) {
          atualizar.add(
            new Lead(
              Id = l.Id,
              SCO_Executivo_Responsavel__c = l.SCO_Executivo_Responsavel__c
            )
          );
        }
      }
      if (!atualizar.isEmpty()) {
        Database.update(atualizar, opcoesDml());
      }

      if (!semExecutivo.isEmpty()) {
        avisarDiretoria(semExecutivo);
      }
    } catch (Exception e) {
      System.debug(
        LoggingLevel.ERROR,
        'SCOExecutivoResponsavelService.definir: ' +
          e.getTypeName() +
          ': ' +
          e.getMessage() +
          '\n' +
          e.getStackTraceString()
      );
      try {
        if (sp != null) {
          Database.rollback(sp);
        }
      } catch (Exception e2) {
        System.debug(
          LoggingLevel.ERROR,
          'SCOExecutivoResponsavelService: rollback falhou: ' + e2.getMessage()
        );
      }
      if (!elegiveis.isEmpty()) {
        avisarDiretoria(elegiveis);
      }
    }
  }

  /** Lê os Leads na ordem do rodízio: LastModifiedDate e depois Id. */
  private static List<Lead> consultarLeads(Set<Id> ids) {
    return [
      SELECT
        Id,
        Name,
        Company,
        Status,
        RecordType.DeveloperName,
        CNPJ_Normalizado__c,
        SCO_Data_Reuniao_Agendada__c,
        SCO_Executivo_Responsavel__c,
        IsConverted
      FROM Lead
      WHERE Id IN :ids
      ORDER BY LastModifiedDate ASC, Id ASC
    ];
  }

  /**
   * Elegível: SCO, "Reunião agendada", Executivo vazio e não convertido. O
   * resto é ignorado sem escrita.
   */
  @TestVisible
  private static List<Lead> filtrarElegiveis(List<Lead> leads) {
    List<Lead> elegiveis = new List<Lead>();
    for (Lead l : leads) {
      if (
        l.RecordType != null &&
        l.RecordType.DeveloperName == RECORD_TYPE_SCO &&
        l.Status == STATUS_REUNIAO_AGENDADA &&
        l.SCO_Executivo_Responsavel__c == null &&
        !l.IsConverted
      ) {
        elegiveis.add(l);
      }
    }
    return elegiveis;
  }

  /**
   * Uma única consulta: Contas cliente (Cliente desde preenchido) com
   * executivo ativo, pelos CNPJs normalizados dos Leads. Chave em maiúsculas,
   * como grava a normalização da Conta.
   */
  private static Map<String, Id> executivosDasContasCliente(List<Lead> leads) {
    Map<String, Id> resultado = new Map<String, Id>();
    Set<String> cnpjs = new Set<String>();
    for (Lead l : leads) {
      String chave = chaveCnpj(l.CNPJ_Normalizado__c);
      if (chave != null) {
        cnpjs.add(chave);
      }
    }
    if (cnpjs.isEmpty()) {
      return resultado;
    }
    for (Account a : [
      SELECT Id, CNPJ_Normalizado__c, SCO_Executivo__c
      FROM Account
      WHERE
        CNPJ_Normalizado__c IN :cnpjs
        AND SCO_Cliente_Desde__c != NULL
        AND SCO_Executivo__c != NULL
        AND SCO_Executivo__r.IsActive = TRUE
    ]) {
      resultado.put(chaveCnpj(a.CNPJ_Normalizado__c), a.SCO_Executivo__c);
    }
    return resultado;
  }

  private static String chaveCnpj(String cnpj) {
    return String.isBlank(cnpj) ? null : cnpj.trim().toUpperCase();
  }

  /** Update sem regra de atribuição (não reatribui o Lead) e tudo ou nada. */
  private static Database.DMLOptions opcoesDml() {
    Database.DMLOptions dmo = new Database.DMLOptions();
    dmo.assignmentRuleHeader.useDefaultRule = false;
    dmo.optAllOrNone = true;
    return dmo;
  }

  /**
   * Um e-mail por transação para cada usuário ativo com papel Diretoria_SCO,
   * com uma linha por Lead (Nome, Empresa, data da reunião e link). Sem
   * destinatário ou sem cota de envio na transação, não envia. Falha de envio
   * não interrompe o salvamento.
   */
  @TestVisible
  private static void avisarDiretoria(List<Lead> leads) {
    try {
      if (leads == null || leads.isEmpty()) {
        return;
      }
      // LimitException não pode ser capturada: protege a transação do usuário.
      if (Limits.getEmailInvocations() >= Limits.getLimitEmailInvocations()) {
        System.debug(
          LoggingLevel.ERROR,
          'SCOExecutivoResponsavelService: sem cota de sendEmail na transação; aviso não enviado.'
        );
        return;
      }
      List<User> diretoria = [
        SELECT Id
        FROM User
        WHERE
          IsActive = TRUE
          AND UserRole.DeveloperName = :PAPEL_DIRETORIA_SCO
      ];
      if (diretoria.isEmpty()) {
        return;
      }

      String base = URL.getOrgDomainUrl().toExternalForm();
      List<String> linhas = new List<String>{ CORPO_SEM_EXECUTIVO, '' };
      for (Lead l : leads) {
        String dataReuniao = l.SCO_Data_Reuniao_Agendada__c == null
          ? ''
          : l.SCO_Data_Reuniao_Agendada__c.format('dd/MM/yyyy HH:mm', FUSO_BRASIL);
        linhas.add(
          (l.Name == null ? '' : l.Name) +
            ' — ' +
            (l.Company == null ? '' : l.Company) +
            ' — ' +
            dataReuniao +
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
        m.setSubject(ASSUNTO_SEM_EXECUTIVO);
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
            'SCOExecutivoResponsavelService: aviso não enviado: ' +
              envio.getErrors()[0].getMessage()
          );
        }
      }
    } catch (Exception e) {
      System.debug(
        LoggingLevel.ERROR,
        'SCOExecutivoResponsavelService.avisarDiretoria: ' +
          e.getTypeName() +
          ': ' +
          e.getMessage()
      );
    }
  }

  /** Falha controlada da definição do Executivo responsável. */
  public class ExecutivoException extends Exception {
  }
}
