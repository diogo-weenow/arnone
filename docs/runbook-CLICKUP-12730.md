# Runbook CLICKUP-12730 / 12731 / 12732 — Catálogo da ESG Academy por ambiente

Fatia ESG O1 (Oportunidade, funil e catálogo da ESG Academy). O catálogo de cursos é **dado**, não metadado:
o admin/Weenow o carrega em cada ambiente. Vendedor e Diretoria ESG só leem produtos.

Use este runbook na UAT e em produção depois do deploy da fatia, quando a planilha de cursos chegar.
Na dev (ArnoneDev), o price book `Catálogo Instituto Global ESG` já existe.

## Pré-requisitos

- Deploy da fatia O1 concluído no ambiente (flows `ESG_Oportunidade_Lista_Preco_Padrao`,
  `ESG_Linha_Produto_Curso`, `ESG_Linha_Produto_Remover_Curso` ativos; VRs ESG de OpportunityLineItem ativas).
- Planilha de cursos com, para cada curso: código, nome e preço (BRL).
- **Sem cursos In Company** nesta carga.
- Usuário com permissão de criar Product2, Pricebook2 e PricebookEntry (admin).

## 1. Price book `Catálogo Instituto Global ESG`

O flow `ESG_Oportunidade_Lista_Preco_Padrao` procura o price book **pelo nome exato** e ativo.
Sem ele, a Oportunidade ESG nasce sem lista de preço (sem erro).

```bash
sf data query -o <alias> -q "SELECT Id, Name, IsActive FROM Pricebook2 WHERE Name = 'Catálogo Instituto Global ESG'"
```

Se não existir:

```bash
sf data create record -o <alias> -s Pricebook2 -v "Name='Catálogo Instituto Global ESG' IsActive=true Description='Catálogo de cursos da ESG Academy (CLICKUP-12731)'"
```

Se existir inativo, ative (`sf data update record -s Pricebook2 -i <Id> -v "IsActive=true"`).

## 2. Produtos (cursos)

Para cada curso da planilha, crie um Product2 com:

| Campo | Valor |
|---|---|
| Name | nome do curso |
| ProductCode | `ESGA-<código>` |
| Unidade__c | `ESG` (a VR `ESG_Linha_Exige_Curso_ESG` recusa outro valor na Oportunidade ESG) |
| Family | `Educação & Treinamento` |
| IsActive | true |

Carga em lote (CSV com cabeçalho `Name,ProductCode,Unidade__c,Family,IsActive`):

```bash
sf data import bulk -o <alias> -s Product2 -f cursos-esg.csv -w 10
```

## 3. Entradas de preço

Cada curso precisa de duas PricebookEntry **com o mesmo preço**:

1. no `Standard Price Book` (exigência da plataforma, criada primeiro);
2. no `Catálogo Instituto Global ESG`.

O preço de venda na Oportunidade é sempre o preço do catálogo (VR `ESG_Linha_Preco_Igual_Tabela`).

```bash
# Ids de referência
sf data query -o <alias> -q "SELECT Id FROM Pricebook2 WHERE IsStandard = true"
sf data query -o <alias> -q "SELECT Id FROM Pricebook2 WHERE Name = 'Catálogo Instituto Global ESG'"
sf data query -o <alias> -q "SELECT Id, ProductCode FROM Product2 WHERE ProductCode LIKE 'ESGA-%'" -r csv > produtos.csv
```

Monte `entradas-padrao.csv` e `entradas-esg.csv` com `Pricebook2Id,Product2Id,UnitPrice,IsActive`
(mesmo UnitPrice nos dois arquivos) e carregue o padrão antes do catálogo:

```bash
sf data import bulk -o <alias> -s PricebookEntry -f entradas-padrao.csv -w 10
sf data import bulk -o <alias> -s PricebookEntry -f entradas-esg.csv -w 10
```

## 4. Conferência

```bash
# Cada curso ESGA- com exatamente 2 entradas ativas e preços iguais
sf data query -o <alias> -q "SELECT Product2.ProductCode, Pricebook2.Name, UnitPrice, IsActive FROM PricebookEntry WHERE Product2.ProductCode LIKE 'ESGA-%' ORDER BY Product2.ProductCode, Pricebook2.Name"

# Nenhum curso ESGA- fora da unidade ESG ou da família correta
sf data query -o <alias> -q "SELECT Id, ProductCode, Unidade__c, Family FROM Product2 WHERE ProductCode LIKE 'ESGA-%' AND (Unidade__c != 'ESG' OR Family != 'Educação & Treinamento')"
```

O segundo comando deve voltar 0 linhas. Teste de fumaça: como vendedor ESG, crie uma Oportunidade
"Instituto Global ESG", confira que ela nasce com o catálogo e que Produtos > Adicionar lista os cursos.

## 5. Rollback

Não apague produtos que já estejam em Oportunidades. Para retirar o catálogo, **desative**:

```bash
sf data query -o <alias> -q "SELECT Id FROM Product2 WHERE ProductCode LIKE 'ESGA-%'" -r csv > desativar.csv
# acrescente a coluna IsActive=false ao CSV e:
sf data update bulk -o <alias> -s Product2 -f desativar.csv -w 10
```

Se o price book foi criado por esta carga e não tem Oportunidades, desative-o também
(`IsActive=false`). Com o price book inativo, o flow deixa de atribuí-lo às novas Oportunidades ESG.
