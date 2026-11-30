/**
 * CLICKUP-12148: excluir o arquivo (no Lightning, só este trigger dispara) recalcula as caixas
 * de anexos da Oportunidade S Company. Sem lógica: tudo em SCOAnexosOportunidadeService.
 */
trigger SCOContentDocumentTrigger on ContentDocument(before delete) {
  SCOAnexosOportunidadeService.aoExcluirDocumentos(Trigger.oldMap.keySet());
}
