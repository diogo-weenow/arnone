/**
 * CLICKUP-12161 — Executivo responsável automático do Lead da S Company.
 *
 * Adaptador fino entre o Record-Triggered Flow SCO_Definir_Executivo_Responsavel
 * e o serviço SCOExecutivoResponsavelService. Não duplica regra, não faz SOQL
 * nem DML e nunca propaga exceção para o Flow: o salvamento do Lead não pode
 * falhar por causa deste preenchimento.
 */
public with sharing class SCOExecutivoResponsavelInvocable {
  public class Entrada {
    @InvocableVariable(
      label='Id do Lead'
      description='Lead S Company que entrou em Reunião agendada.'
      required=true
    )
    public Id leadId;
  }

  @InvocableMethod(
    label='S Company — Definir Executivo responsável'
    description='CLICKUP-12161. Consolida os Ids recebidos e chama SCOExecutivoResponsavelService.definir uma única vez por execução bulk.'
    category='S Company'
  )
  public static void definir(List<Entrada> entradas) {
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
      SCOExecutivoResponsavelService.definir(ids);
    } catch (Exception e) {
      // Blindagem: nem uma exceção inesperada impede a gravação do Lead.
      System.debug(
        LoggingLevel.ERROR,
        'SCOExecutivoResponsavelInvocable: ' + e.getTypeName() + ': ' + e.getMessage()
      );
    }
  }
}
