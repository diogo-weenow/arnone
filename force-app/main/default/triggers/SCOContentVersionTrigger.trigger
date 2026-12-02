/**
 * CLICKUP-12148: nova versão ou reclassificação de arquivo recalcula as caixas de anexos da
 * Oportunidade S Company. Sem lógica: tudo em SCOAnexosOportunidadeService.
 * before insert só registra o local do upload, para o recálculo sair em lote no after insert.
 */
trigger SCOContentVersionTrigger on ContentVersion(before insert, after insert, after update) {
  if (Trigger.isBefore) {
    SCOAnexosOportunidadeService.antesDoUpload(Trigger.new);
  } else {
    SCOAnexosOportunidadeService.aoSalvarVersoes(Trigger.new, Trigger.isUpdate ? Trigger.oldMap : null);
  }
}
