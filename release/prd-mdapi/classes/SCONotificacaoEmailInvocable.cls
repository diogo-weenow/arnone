/**
 * CLICKUP-12145 (US-07) — Camada de acionamento dos e-mails da S Company a
 * partir dos flows (SCO_Notificar_Tarefa_Criada, SCO_Tarefa_Alerta_Metade_Prazo,
 * SCO_Notificar_Executivo e SCO_Oportunidade_Parada). A plataforma agrupa as
 * interviews do lote numa só chamada; o serviço envia tudo com uma única
 * chamada de Messaging.sendEmail. Nunca lança exceção: falha de envio não
 * impede o salvamento.
 */
public with sharing class SCONotificacaoEmailInvocable {
  /** Entrada da ação. */
  public class Entrada {
    @InvocableVariable(
      label='Tipo'
      description='TAREFA_CRIADA, METADE_PRAZO, EXECUTIVO_DEFINIDO ou OPORTUNIDADE_PARADA.'
      required=true
    )
    public String tipo;

    @InvocableVariable(label='Id do registro' description='Task, Lead ou Opportunity, conforme o tipo.' required=true)
    public Id recordId;
  }

  /**
   * Agrupa por tipo e delega ao SCONotificacaoEmailService.
   *
   * @param entradas uma por interview do Flow
   */
  @InvocableMethod(
    label='S Company — Enviar notificação por e-mail'
    description='CLICKUP-12145. Revalida as regras e envia os e-mails S Company (tarefa criada, metade do prazo, executivo definido, oportunidade parada) numa única chamada.'
    category='S Company'
  )
  public static void enviar(List<Entrada> entradas) {
    Map<String, Set<Id>> idsPorTipo = new Map<String, Set<Id>>();
    for (Entrada e : entradas) {
      if (e == null || String.isBlank(e.tipo) || e.recordId == null) {
        continue;
      }
      String tipo = e.tipo.trim().toUpperCase();
      if (!idsPorTipo.containsKey(tipo)) {
        idsPorTipo.put(tipo, new Set<Id>());
      }
      idsPorTipo.get(tipo).add(e.recordId);
    }
    if (!idsPorTipo.isEmpty()) {
      SCONotificacaoEmailService.enviar(idsPorTipo);
    }
  }
}
