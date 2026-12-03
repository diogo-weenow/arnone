// CLICKUP-12122 fix 02/12 — saneamento das datas automáticas gravadas na conversão de Lead S Company.
//
// Causa: na conversão pela tela, a Oportunidade chegava aos before-save com etapa fechada ("Ganho");
// o SCO_Oportunidade_Datas_Etapa (1500) gravava a data da decisão antes do
// SCO_Oportunidade_Conversao_Ajustes (antes 1600, agora 1400) forçar "Oportunidade".
//
// Regra (handoff):
//  - RT SCO, aberta (IsClosed = false), com SCO_Data_Reuniao_Realizada__c preenchida (marcador de
//    conversão) e CreatedDate >= 2026-11-28 (preserva as 6 Oportunidades de demonstração de 21/07);
//  - limpa SCO_Data_Decisao__c quando preenchida;
//  - limpa SCO_Data_Emissao_Proposta__c quando a etapa é "Oportunidade" ou "Proposta em Emissão".
//  - Fechadas não são tocadas (a data foi regravada no fechamento).
//
// Idempotente: a segunda execução não encontra nada. Não muda etapa, então nenhum flow de etapa
// (datas, movimentação, cadência) é disparado por este update.
//
// Uso: sf apex run -o <alias> -f scripts/apex/sco-saneamento-decisao-12122.apex
// Para só contar, troque APLICAR para false.

Boolean APLICAR = true;
Datetime CORTE = Datetime.newInstanceGmt(2026, 11, 28, 0, 0, 0);
Set<String> ETAPAS_SEM_EMISSAO = new Set<String>{ 'Oportunidade', 'Proposta em Emissão' };

List<Opportunity> candidatas = [
  SELECT Id, Name, StageName, SCO_Data_Decisao__c, SCO_Data_Emissao_Proposta__c
  FROM Opportunity
  WHERE RecordType.DeveloperName = 'SCO'
    AND IsClosed = false
    AND SCO_Data_Reuniao_Realizada__c != null
    AND CreatedDate >= :CORTE
    AND (SCO_Data_Decisao__c != null
      OR (SCO_Data_Emissao_Proposta__c != null AND StageName IN :ETAPAS_SEM_EMISSAO))
];

List<Opportunity> ajustes = new List<Opportunity>();
Integer qtdDecisao = 0;
Integer qtdEmissao = 0;
for (Opportunity o : candidatas) {
  Opportunity a = new Opportunity(Id = o.Id);
  Boolean mudou = false;
  if (o.SCO_Data_Decisao__c != null) {
    a.SCO_Data_Decisao__c = null;
    qtdDecisao++;
    mudou = true;
  }
  if (o.SCO_Data_Emissao_Proposta__c != null && ETAPAS_SEM_EMISSAO.contains(o.StageName)) {
    a.SCO_Data_Emissao_Proposta__c = null;
    qtdEmissao++;
    mudou = true;
  }
  if (mudou) {
    ajustes.add(a);
    System.debug('SANEAMENTO12122 alvo ' + o.Id + ' | ' + o.Name + ' | ' + o.StageName + ' | decisao=' +
      o.SCO_Data_Decisao__c + ' | emissao=' + o.SCO_Data_Emissao_Proposta__c);
  }
}
System.debug('SANEAMENTO12122 antes: ' + ajustes.size() + ' Oportunidade(s); decisao=' + qtdDecisao +
  '; emissao=' + qtdEmissao + '; aplicar=' + APLICAR);

if (APLICAR && !ajustes.isEmpty()) {
  List<Database.SaveResult> rs = Database.update(ajustes, false);
  Integer ok = 0;
  for (Integer i = 0; i < rs.size(); i++) {
    if (rs[i].isSuccess()) {
      ok++;
    } else {
      System.debug('SANEAMENTO12122 ERRO ' + ajustes[i].Id + ': ' + rs[i].getErrors()[0].getMessage());
    }
  }
  System.debug('SANEAMENTO12122 atualizadas: ' + ok + ' de ' + ajustes.size());
}
