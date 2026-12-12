/**
 * CLICKUP-12718 (US-08) — Ação Apex chamada pelo caminho imediato do Flow
 * ESG_Lead_Deduplicar_Entrada. Só enfileira o ESGDeduplicacaoLeadService
 * (Queueable, depois do commit), que decide e executa a unificação em modo
 * sistema. Não usa caminho assíncrono do Flow: a entrevista pendente deixaria o
 * Lead "in use by workflow" e barraria a conversão na mesma transação.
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
    ESGDeduplicacaoLeadService.agendar(leadIds);
  }
}
