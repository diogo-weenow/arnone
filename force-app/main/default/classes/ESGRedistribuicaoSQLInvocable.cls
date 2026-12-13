/**
 * CLICKUP-12727 (US-17, B15a) — ESG Academy: redistribuição do SQL cujo
 * prazo do 1º contato venceu. Chamada pelo caminho agendado "No prazo" do
 * Flow ESG_Evento_Jornada_Prazo, com o Id de cada ciclo de atendimento.
 * Toda a regra fica no ESGDistribuicaoSQLService.redistribuir.
 */
public with sharing class ESGRedistribuicaoSQLInvocable {
  /**
   * @param eventoIds Ids de ESG_Evento_Jornada__c cujo prazo chegou.
   */
  @InvocableMethod(
    label='ESG — Redistribuir SQL vencido'
    description='CLICKUP-12727. Revalida o ciclo de atendimento sob lock e passa o SQL sem 1º contato ao próximo vendedor do rodízio.'
    category='ESG Academy'
  )
  public static void redistribuir(List<Id> eventoIds) {
    ESGDistribuicaoSQLService.redistribuir(eventoIds);
  }
}
