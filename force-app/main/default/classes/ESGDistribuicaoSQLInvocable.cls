/**
 * CLICKUP-12724 (US-14) — Ação Apex chamada pelo caminho imediato do Flow
 * ESG_Lead_Distribuir_SQL. Só delega ao ESGDistribuicaoSQLService, que decide
 * preservação, rodízio ou contingência em modo sistema. Sem caminho assíncrono
 * nem agendado no Flow: entrevista pendente trava a conversão do Lead.
 */
public with sharing class ESGDistribuicaoSQLInvocable {
  /**
   * @param leadIds Ids dos Leads ESG que entraram em SQL (a plataforma agrupa
   *        as entrevistas do Flow numa só chamada).
   */
  @InvocableMethod(
    label='ESG — Distribuir SQL'
    description='CLICKUP-12723/12724/12726. Distribui o Lead ESG que entrou em SQL: preservação do dono da Oportunidade, rodízio ou contingência; grava prazo e evento.'
    category='ESG Academy'
  )
  public static void distribuir(List<Id> leadIds) {
    ESGDistribuicaoSQLService.distribuir(leadIds);
  }
}
