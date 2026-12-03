// CLICKUP-12156 (US-10) — Catálogo S Company: Consultoria, Projetos e ECOA.
// Idempotente: pode rodar várias vezes. Passo pós-deploy na UAT e em produção.
//   sf apex run -o <alias> -f scripts/apex/sco-catalogo-12156.apex
// 1. Cria (ou mantém) os 3 Product2 pelo ProductCode.
// 2. Cria (ou reativa) as entradas de preço R$ 0,00 no catálogo padrão e no "Catálogo S.Company".
// 3. Desativa no Catálogo S.Company as entradas dos produtos de demonstração SCO-001/002/003,
//    SOMENTE se nenhuma linha de Oportunidade as usar; em uso, só registra no log e não mexe.
// Não altera produtos, listas ou linhas de outras BUs.

final String CATALOGO = 'Catálogo S.Company';
final Map<String, List<String>> PRODUTOS = new Map<String, List<String>>{
  'SCO-CONSULTORIA' => new List<String>{ 'Consultoria', 'Consultoria' },
  'SCO-PROJETOS' => new List<String>{ 'Projetos', 'Projetos' },
  'SCO-ECOA' => new List<String>{ 'ECOA', 'ECOA' }
};
final Set<String> DEMO = new Set<String>{ 'SCO-001', 'SCO-002', 'SCO-003' };

Id padraoId = [SELECT Id FROM Pricebook2 WHERE IsStandard = TRUE LIMIT 1].Id;
List<Pricebook2> cats = [SELECT Id FROM Pricebook2 WHERE Name = :CATALOGO AND IsActive = TRUE LIMIT 1];
if (cats.isEmpty()) {
  throw new IllegalArgumentException('Lista de preço ativa "' + CATALOGO + '" não encontrada. Nada foi feito.');
}
Id catalogoId = cats[0].Id;

// 1. Produtos
Map<String, Product2> porCodigo = new Map<String, Product2>();
for (Product2 p : [SELECT Id, ProductCode, Name, Family, IsActive FROM Product2 WHERE ProductCode IN :PRODUTOS.keySet()]) {
  porCodigo.put(p.ProductCode, p);
}
List<Product2> upsertProd = new List<Product2>();
for (String codigo : PRODUTOS.keySet()) {
  Product2 p = porCodigo.containsKey(codigo) ? porCodigo.get(codigo) : new Product2(ProductCode = codigo);
  p.Name = PRODUTOS.get(codigo)[0];
  p.Family = PRODUTOS.get(codigo)[1];
  p.IsActive = true;
  upsertProd.add(p);
}
upsert upsertProd;
for (Product2 p : upsertProd) {
  porCodigo.put(p.ProductCode, p);
}
System.debug(LoggingLevel.ERROR, 'SCO12156 produtos: ' + upsertProd.size());

// 2. Entradas de preço (padrão antes do catálogo)
Map<String, PricebookEntry> pbes = new Map<String, PricebookEntry>();
List<Id> listas = new List<Id>{ padraoId, catalogoId };
for (PricebookEntry e : [
  SELECT Id, Pricebook2Id, Product2Id, IsActive, UnitPrice
  FROM PricebookEntry
  WHERE Product2Id IN :upsertProd AND Pricebook2Id IN :listas
]) {
  pbes.put(e.Pricebook2Id + '|' + e.Product2Id, e);
}
for (Id lista : new List<Id>{ padraoId, catalogoId }) {
  List<PricebookEntry> lote = new List<PricebookEntry>();
  for (Product2 p : upsertProd) {
    PricebookEntry e = pbes.get(lista + '|' + p.Id);
    if (e == null) {
      lote.add(new PricebookEntry(Pricebook2Id = lista, Product2Id = p.Id, UnitPrice = 0, IsActive = true, UseStandardPrice = false));
    } else if (!e.IsActive || e.UnitPrice != 0) {
      e.IsActive = true;
      e.UnitPrice = 0;
      lote.add(e);
    }
  }
  upsert lote;
  System.debug(LoggingLevel.ERROR, 'SCO12156 entradas criadas/ajustadas em ' + lista + ': ' + lote.size());
}

// 3. Demonstração: desativa só o que não estiver em uso
Set<Id> emUso = new Set<Id>();
for (AggregateResult ar : [
  SELECT PricebookEntryId pbe
  FROM OpportunityLineItem
  WHERE PricebookEntry.Pricebook2Id = :catalogoId AND Product2.ProductCode IN :DEMO
  GROUP BY PricebookEntryId
]) {
  emUso.add((Id) ar.get('pbe'));
}
List<PricebookEntry> desativar = new List<PricebookEntry>();
for (PricebookEntry e : [
  SELECT Id, Product2.ProductCode, IsActive
  FROM PricebookEntry
  WHERE Pricebook2Id = :catalogoId AND Product2.ProductCode IN :DEMO AND IsActive = TRUE
]) {
  if (emUso.contains(e.Id)) {
    System.debug(LoggingLevel.ERROR, 'SCO12156 EM USO, não desativada: ' + e.Product2.ProductCode + ' ' + e.Id);
  } else {
    e.IsActive = false;
    desativar.add(e);
  }
}
update desativar;
System.debug(LoggingLevel.ERROR, 'SCO12156 demonstração desativadas: ' + desativar.size() + '; em uso: ' + emUso.size());
