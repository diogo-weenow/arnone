/**
 * CLICKUP-12148: ligar ou desligar arquivo de Oportunidade recalcula as caixas de anexos da
 * Oportunidade S Company. Sem lógica: tudo em SCOAnexosOportunidadeService.
 */
trigger SCOContentDocumentLinkTrigger on ContentDocumentLink(after insert, after delete) {
  SCOAnexosOportunidadeService.aoAlterarLinks(Trigger.isDelete ? Trigger.old : Trigger.new);
}
