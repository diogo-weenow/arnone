/**
 * CLICKUP-12148 (US-09) — Caixas de anexos da Oportunidade S Company.
 *
 * Mantém SCO_Documento_Assinado_Anexado__c e SCO_Proposta_Comercial_Anexada__c em dia com os
 * arquivos ligados à Oportunidade: cada caixa fica marcada quando existe pelo menos um arquivo
 * ligado cuja versão mais recente (ContentDocument.LatestPublishedVersion) tem o
 * SCO_Tipo_Documento__c correspondente. A VR SCO_Ganho_Exige_Anexos usa as caixas.
 *
 * Acionado por três triggers finos (SCOContentVersionTrigger, SCOContentDocumentLinkTrigger e
 * SCOContentDocumentTrigger). Por que trigger e não flow: ContentDocumentLink não pode ser
 * objeto de flow record-triggered (deploy de validação 0Afbe00000CAeJqCAL na ArnoneDev:
 * "A flow can't be triggered by ContentDocumentLink records").
 *
 * Os triggers valem para arquivos de todas as BUs; só Oportunidades com RT SCO são recalculadas.
 *
 * without sharing: o recálculo é consequência de anexar/excluir um arquivo e precisa ver todos os
 * links e gravar as caixas (somente leitura para o comercial) independentemente do acesso de
 * quem mexeu no arquivo.
 */
public without sharing class SCOAnexosOportunidadeService {
  public static final String RT_SCO = 'SCO';
  public static final String TIPO_DOCUMENTO_ASSINADO = 'Documento assinado';
  public static final String TIPO_PROPOSTA_COMERCIAL = 'Proposta comercial';

  private static final Schema.SObjectType OPORTUNIDADE = Opportunity.SObjectType;

  /**
   * Locais (FirstPublishLocationId) de arquivos em upload no DML corrente de ContentVersion.
   * O link criado pelo FirstPublishLocationId dispara o trigger de ContentDocumentLink uma vez
   * POR ARQUIVO, antes do after insert de ContentVersion (evidência: log de 5 uploads num insert
   * só). Esses links são ignorados ali e recalculados de uma vez no after insert de
   * ContentVersion, que é em lote. Sem isso, 200 arquivos = 400 SOQL.
   */
  private static Set<Id> locaisEmUpload = new Set<Id>();

  /**
   * Recalcula as caixas das Oportunidades informadas. Ids que não são de Oportunidade SCO são
   * ignorados. Atualiza só as Oportunidades cujas caixas mudaram.
   */
  public static void recalcular(Set<Id> oportunidadeIds) {
    recalcular(oportunidadeIds, new Set<Id>());
  }

  /**
   * ContentVersion after insert/update: versão nova (novo arquivo com classificação ou nova
   * versão de arquivo existente) ou mudança de SCO_Tipo_Documento__c.
   */
  /** ContentVersion before insert: registra os locais do upload (ver locaisEmUpload). */
  public static void antesDoUpload(List<ContentVersion> versoes) {
    for (ContentVersion cv : versoes) {
      if (ehOportunidade(cv.FirstPublishLocationId)) {
        locaisEmUpload.add(cv.FirstPublishLocationId);
      }
    }
  }

  public static void aoSalvarVersoes(List<ContentVersion> versoes, Map<Id, ContentVersion> anteriores) {
    if (anteriores == null) {
      // after insert: os links do upload já existem; o recálculo deles é feito aqui, em lote.
      locaisEmUpload.clear();
    }
    Set<Id> documentos = new Set<Id>();
    Set<Id> oportunidades = new Set<Id>();
    for (ContentVersion cv : versoes) {
      // Upload em Oportunidade: o link foi ignorado no trigger de ContentDocumentLink, então a
      // Oportunidade é recalculada aqui mesmo quando a versão não tem classificação.
      if (anteriores == null && ehOportunidade(cv.FirstPublishLocationId)) {
        oportunidades.add(cv.FirstPublishLocationId);
      }
      if (versaoRelevante(cv, anteriores)) {
        documentos.add(cv.ContentDocumentId);
      }
    }
    if (!documentos.isEmpty()) {
      oportunidades.addAll(oportunidadesDosDocumentos(documentos));
    }
    recalcular(oportunidades);
  }

  /** ContentDocumentLink after insert (Trigger.new) e after delete (Trigger.old). */
  public static void aoAlterarLinks(List<ContentDocumentLink> links) {
    Set<Id> oportunidades = new Set<Id>();
    for (ContentDocumentLink l : links) {
      if (ehOportunidade(l.LinkedEntityId) && !locaisEmUpload.contains(l.LinkedEntityId)) {
        oportunidades.add(l.LinkedEntityId);
      }
    }
    recalcular(oportunidades);
  }

  /**
   * ContentDocument before delete. No Lightning, excluir o arquivo não dispara o trigger de
   * ContentDocumentLink; os links ainda existem aqui, então o documento é ignorado no recálculo.
   */
  public static void aoExcluirDocumentos(Set<Id> documentoIds) {
    if (documentoIds == null || documentoIds.isEmpty()) {
      return;
    }
    recalcular(oportunidadesDosDocumentos(documentoIds), documentoIds);
  }

  // ------------------------------------------------------------------ internos

  private static Boolean versaoRelevante(ContentVersion cv, Map<Id, ContentVersion> anteriores) {
    if (anteriores == null) {
      // Insert: na primeira versão, o único link de Oportunidade é o do FirstPublishLocationId,
      // já tratado no chamador; nova versão de arquivo existente recalcula todos os links
      // (vale a versão mais recente).
      return cv.VersionNumber != '1';
    }
    ContentVersion antes = anteriores.get(cv.Id);
    return antes == null || antes.SCO_Tipo_Documento__c != cv.SCO_Tipo_Documento__c;
  }

  private static Boolean ehOportunidade(Id registro) {
    return registro != null && registro.getSObjectType() == OPORTUNIDADE;
  }

  private static Set<Id> oportunidadesDosDocumentos(Set<Id> documentoIds) {
    Set<Id> oportunidades = new Set<Id>();
    for (ContentDocumentLink l : [
      SELECT LinkedEntityId
      FROM ContentDocumentLink
      WHERE ContentDocumentId IN :documentoIds
      WITH SYSTEM_MODE
    ]) {
      if (ehOportunidade(l.LinkedEntityId)) {
        oportunidades.add(l.LinkedEntityId);
      }
    }
    return oportunidades;
  }

  private static void recalcular(Set<Id> ids, Set<Id> documentosIgnorados) {
    Map<Id, Opportunity> oportunidades = oportunidadesSco(ids);
    if (oportunidades.isEmpty()) {
      return;
    }
    Map<String, Set<Id>> porTipo = oportunidadesPorTipo(oportunidades.keySet(), documentosIgnorados);
    gravar(mudancas(oportunidades.values(), porTipo));
  }

  /** Relê as Oportunidades e mantém só as de RT SCO. */
  private static Map<Id, Opportunity> oportunidadesSco(Set<Id> ids) {
    Set<Id> candidatas = new Set<Id>();
    for (Id i : ids) {
      if (ehOportunidade(i)) {
        candidatas.add(i);
      }
    }
    if (candidatas.isEmpty()) {
      return new Map<Id, Opportunity>();
    }
    return new Map<Id, Opportunity>(
      [
        SELECT Id, SCO_Documento_Assinado_Anexado__c, SCO_Proposta_Comercial_Anexada__c
        FROM Opportunity
        WHERE Id IN :candidatas AND RecordType.DeveloperName = :RT_SCO
        WITH SYSTEM_MODE
      ]
    );
  }

  /** Tipo do documento (versão mais recente) -> Oportunidades que têm pelo menos um arquivo dele. */
  private static Map<String, Set<Id>> oportunidadesPorTipo(Set<Id> oportunidadeIds, Set<Id> documentosIgnorados) {
    Map<String, Set<Id>> porTipo = new Map<String, Set<Id>>{
      TIPO_DOCUMENTO_ASSINADO => new Set<Id>(),
      TIPO_PROPOSTA_COMERCIAL => new Set<Id>()
    };
    for (ContentDocumentLink l : [
      SELECT LinkedEntityId, ContentDocumentId, ContentDocument.LatestPublishedVersion.SCO_Tipo_Documento__c
      FROM ContentDocumentLink
      WHERE LinkedEntityId IN :oportunidadeIds
      WITH SYSTEM_MODE
    ]) {
      String tipo = l.ContentDocument?.LatestPublishedVersion?.SCO_Tipo_Documento__c;
      if (!documentosIgnorados.contains(l.ContentDocumentId) && porTipo.containsKey(tipo)) {
        porTipo.get(tipo).add(l.LinkedEntityId);
      }
    }
    return porTipo;
  }

  /** Só as Oportunidades cujas caixas mudaram. */
  private static List<Opportunity> mudancas(List<Opportunity> oportunidades, Map<String, Set<Id>> porTipo) {
    List<Opportunity> resultado = new List<Opportunity>();
    for (Opportunity o : oportunidades) {
      Boolean assinado = porTipo.get(TIPO_DOCUMENTO_ASSINADO).contains(o.Id);
      Boolean proposta = porTipo.get(TIPO_PROPOSTA_COMERCIAL).contains(o.Id);
      if (o.SCO_Documento_Assinado_Anexado__c != assinado || o.SCO_Proposta_Comercial_Anexada__c != proposta) {
        resultado.add(
          new Opportunity(
            Id = o.Id,
            SCO_Documento_Assinado_Anexado__c = assinado,
            SCO_Proposta_Comercial_Anexada__c = proposta
          )
        );
      }
    }
    return resultado;
  }

  /**
   * Sucesso parcial: uma Oportunidade que não pode ser salva (por exemplo, outra regra de
   * validação pendente no registro) não pode impedir o anexo ou a exclusão do arquivo. A falha
   * fica no log de depuração com o Id e o erro.
   */
  private static void gravar(List<Opportunity> oportunidades) {
    if (oportunidades.isEmpty()) {
      return;
    }
    List<Database.SaveResult> resultados = Database.update(oportunidades, false, AccessLevel.SYSTEM_MODE);
    for (Integer i = 0; i < resultados.size(); i++) {
      if (!resultados[i].isSuccess()) {
        System.debug(
          LoggingLevel.ERROR,
          'SCOAnexosOportunidadeService: caixas de anexos não gravadas na Oportunidade ' +
          oportunidades[i].Id +
          ': ' +
          resultados[i].getErrors()
        );
      }
    }
  }
}
