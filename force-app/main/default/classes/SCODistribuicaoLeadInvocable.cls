/**
 * CLICKUP-12157 — Entrada em tempo real do rodízio de Leads inbound da
 * S Company.
 *
 * Adaptador fino entre o Record-Triggered Flow SCO_Distribuir_Lead e o serviço
 * SCODistribuicaoLeadService. Não duplica regra, não faz SOQL nem DML e nunca
 * propaga exceção para o Flow: a criação ou atualização do Lead não pode falhar
 * por causa do rodízio. Contingência e erro são responsabilidade do serviço.
 */
public with sharing class SCODistribuicaoLeadInvocable {
  public class Entrada {
    @InvocableVariable(
      label='Id do Lead'
      description='Lead a considerar para a distribuição S Company.'
      required=true
    )
    public Id leadId;
  }

  @InvocableMethod(
    label='S Company — Distribuir Lead inbound'
    description='CLICKUP-12157. Consolida os Ids recebidos e chama SCODistribuicaoLeadService.distribuir uma única vez por execução bulk.'
    category='S Company'
  )
  public static void distribuir(List<Entrada> entradas) {
    if (entradas == null || entradas.isEmpty()) {
      return;
    }
    // Consolida os Ids do lote, preservando a ordem; sem SOQL/DML no laço.
    List<Id> ids = new List<Id>();
    Set<Id> vistos = new Set<Id>();
    for (Entrada entrada : entradas) {
      if (entrada != null && entrada.leadId != null && vistos.add(entrada.leadId)) {
        ids.add(entrada.leadId);
      }
    }
    if (ids.isEmpty()) {
      return;
    }
    try {
      SCODistribuicaoLeadService.distribuir(ids);
    } catch (Exception e) {
      // Blindagem: nem uma exceção inesperada impede a gravação do Lead.
      System.debug(
        LoggingLevel.ERROR,
        'SCODistribuicaoLeadInvocable: ' + e.getTypeName() + ': ' + e.getMessage()
      );
    }
  }
}
