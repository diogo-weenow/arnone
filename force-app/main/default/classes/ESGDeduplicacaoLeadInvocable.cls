/**
 * CLICKUP-12718 (US-08) — Ação Apex chamada pelo caminho assíncrono do Flow
 * ESG_Lead_Deduplicar_Entrada. Só delega ao ESGDeduplicacaoLeadService, que
 * decide e executa a unificação em modo sistema.
 */
public with sharing class ESGDeduplicacaoLeadInvocable {
  /**
   * @param leadIds Ids dos Leads ESG recém-criados (um por entrevista do Flow;
   *        a plataforma agrupa as entrevistas numa só chamada).
   */
  @InvocableMethod(
    label='ESG — Unificar interessado duplicado'
    description='CLICKUP-12718. Unifica o Lead ESG recém-criado no Lead mais antigo com o mesmo e-mail e curso.'
    category='ESG Academy'
  )
  public static void unificar(List<Id> leadIds) {
    ESGDeduplicacaoLeadService.unificar(leadIds);
  }
}
