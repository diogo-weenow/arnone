# Validação — ESG Academy R2 (CLICKUP-12776, 12777, 12778, 12780)

Vendas por canal (US-56), descontos por alçada (US-57), PJ a receber (US-58), ganhas e perdidas (US-60).

- **Org:** ArnoneDev (`00Dbe000004grIXEAY`), confirmada pelo coordenador. UAT e produção não foram tocadas.
- **Branch:** `feature/CLICKUP-12776-esg-r2-vendas-descontos`, sobre a T5 (`6e374c6`). Commit local, sem push e sem PR.
- **Manifesto:** `manifest/package-ESG-R2.xml` (8 `Report` e 1 `Dashboard`). Nenhum Apex, Flow, campo, report type, PS, pasta ou app.

## Deploys

| Deploy | Resultado | Observação |
|---|---|---|
| `0Afbe00000CLW2nCAH` | Falhou | description > 255, grouping repetido em colunas, `scope` inválido para Opportunity, `legendPosition` em gráfico sem 2º agrupamento, `showPicturesOnCharts` fora de barra horizontal |
| `0Afbe00000CLW61CAH` | Falhou | nome de relatório > 40 caracteres; FlexTable sem `flexTableSortInfo` |
| `0Afbe00000CLW7dCAH` | Sucesso | 9 componentes |
| `0Afbe00000CLVLGCA5` | Sucesso | relatório 4 virou Summary por Conta (ver desvio 1) |

Antes de cada deploy e de cada execução de Apex anônimo, a fila (`DeployRequest`, `ApexTestQueueItem`) estava vazia.

## Componentes (pasta `Gerencial_ESG`)

| # | API name | Formato | Período padrão |
|---|---|---|---|
| 1 | `ESG_Vendas_Canal_Tipo` | Matrix: canal > venda assistida × tipo de cliente; quantidade, soma de Amount e soma de vagas; gráfico de barras empilhadas | `CLOSE_DATE`, ano fiscal corrente e anterior |
| 2 | `ESG_Descontos_Alcada` | Summary por alçada; quantidade (ordem decrescente) e média do desconto | `CREATED_DATE`, ano fiscal corrente e anterior |
| 3 | `ESG_Descontos_Vendedor_Curso` | Matrix dono × curso; média do desconto | `CREATED_DATE`, ano fiscal corrente e anterior |
| 4 | `ESG_Vendas_PJ_A_Receber` | Summary por Conta, ordenado pelo valor em aberto | `CLOSE_DATE`, sem limite |
| 5 | `ESG_Receita_Curso_Mes_Ganho` | Matrix mês de `CLOSE_DATE` × curso; gráfico de linha | `CLOSE_DATE`, ano fiscal corrente e anterior |
| 6 | `ESG_Receita_Curso_Mes_Compra` | Matrix mês de `ESG_Data_Matricula__c` × curso; gráfico de linha | `ESG_Data_Matricula__c`, ano fiscal corrente e anterior |
| 7 | `ESG_Motivos_Perda` | Summary por motivo da perda, quantidade decrescente | `CLOSE_DATE`, ano fiscal corrente e anterior |
| 8 | `ESG_Motivos_Desqualificacao` | `LeadList`, `Lead.ESG`, Status Desqualificado, Summary por motivo | `ESG_Data_Desqualificacao__c`, ano fiscal corrente e anterior |
| 9 | Painel `ESG_Academy_Vendas_Descontos` | `SpecifiedUser`, `runningUser` `l.leme@grupoarnone.com`, 9 componentes; filtro "Período" (este mês, mês passado, últimos 90 dias, ano fiscal) ligado à data de cada relatório | — |

Filtros aplicados conforme o handoff:

- **Receita:** `IsWon`; nunca o texto da etapa.
- **Desconto concedido:**
  - `ESG_Desconto__c > 0`;
  - alçada em Vendedor, Campanha, Aprovado pela Diretoria ou E-commerce (política do site);
  - Opp aberta ou ganha (`1 AND 2 AND 3 AND (4 OR 5)`).
- **Mês da compra:** data da matrícula preenchida e Opp aberta ou ganha.
- **PJ a receber:** tipo PJ e valor em aberto > 0.

## Premissas das perguntas 3, 4 e 5 ao PO (recomendação do arquiteto)

| Pergunta | Premissa adotada |
|---|---|
| 3 | O e-commerce é um grupo próprio no desconto por alçada |
| 4 | As Opps perdidas ficam fora do desconto concedido |
| 5 | Só a receita por curso tem as duas visões: mês do ganho e mês da compra |

## Desvios do handoff

1. **Relatório 4 em Summary por Conta, não Tabular.**
   - **Motivo:** o componente de tabela do painel recusou o tabular sem limite de linhas. Erro 209: "This report cannot be used as the source for this component… If it is a tabular report with a row limit, specify the Dashboard Settings".
   - **Por que não o limite de linhas:** cortaria o próprio relatório e o export (H5).
   - **Resultado:** todas as colunas pedidas continuam nas linhas de detalhe, ordenadas pelo valor em aberto. A tabela do painel mostra a empresa, o valor em aberto e o Amount, ordenados pelo valor em aberto.
2. **Ajustes de formato:**
   - **Nome do relatório 3:** "ESG — Desconto médio vendedor × curso" (limite de 40 caracteres).
   - **Colunas de detalhe:** os campos de agrupamento saíram delas, porque a plataforma recusa o mesmo campo como agrupamento e como coluna.
3. **"Filtros: curso, tipo, canal / curso, vendedor, alçada":**
   - não criei filtros fixos vazios, que filtrariam "igual a vazio";
   - os campos estão nas colunas ou nos agrupamentos e podem ser filtrados na execução do relatório;
   - o painel tem só o filtro Período, como pede o item 9.
4. **Teto de campanha no CA01 US-57:**
   - **Bloqueio:** o usuário do CLI não é Marketing User, então não pode criar a Campanha (`Campaign.Name` não é gravável).
   - **Como contornei:** gravei o retrato do teto (`ESG_Teto_Campanha_Aplicado__c = 25`) direto na Opp, numa gravação que não muda desconto nem campanha. Assim o Flow `ESG_Oportunidade_Teto_Campanha` não dispara.
   - **O que isso valida:** o agrupamento do relatório, que depende só da fórmula `ESG_Alcada_Desconto__c`.
5. **Valores da massa:**
   - o preço de catálogo do curso é R$ 15.000, então os valores são múltiplos dele, e não os R$ 1.000, R$ 500 e R$ 3.000 do handoff;
   - a célula Vendedor × PJ soma D (3 vagas) e J (1 vaga, usada no CA02 US-58), por isso dá 4 vagas. D sozinha tem 3.

## Massa `ZR2_` (criada e apagada)

**Registros de apoio:**

| Registro | Id |
|---|---|
| Conta `ZR2_Empresa` (PJ) | `001be00000iYBxNAAW` |
| Conta `ZR2_Conta PF` | `001be00000iYBxOAAW` |
| Contato `ZR2_Participante` | `003be00000hrMsrAAE` |
| Turma (curso `01tbe00000CFRM9AAP`, início hoje, Confirmada) | `a0Dbe000006GLoDEAW` |
| Lead `ZR2_Lead Desqualificado` (Sem orçamento) | `00Qbe00000GqVZZEA3` |

**Oportunidades:**

| Opp | Id | Tipo | Desconto | Etapa | Detalhe |
|---|---|---|---|---|---|
| A | `006be00000IlxezAAB` | PF | — | Ganho | E-commerce, assistida, R$ 15.000 |
| B | `006be00000Ilxf0AAB` | PF | 20% aprovado | Perdido | motivo Preço |
| C | `006be00000Ilxf1AAB` | PF | — | Ganho | Vendedor, R$ 15.000 |
| D | `006be00000Ilxf2AAB` | PJ | — | Ganho | Vendedor, 3 vagas, R$ 45.000, boleto emitido |
| J | `006be00000Ilxf3AAB` | PJ | — | Ganho | Vendedor, R$ 15.000, Pago |
| E | `006be00000Ilxf4AAB` | PF | 25% | Negociação | teto 25 |
| F | `006be00000Ilxf5AAB` | PF | 30% pendente | Negociação | — |
| G | `006be00000Ilxf6AAB` | PF | 8% | Negociação | — |
| H | `006be00000Ilxf7AAB` | PF | 0% | Negociação | — |
| I | `006be00000Ilxf8AAB` | PF | 20% aprovado | Negociação | — |
| K | `006be00000Ilxf9AAB` | PF | — | Paga — Aguardando Turma | — |

Limpeza: Opps (linhas em cascata), arquivos `ZR2_`, Lead, Contato, Contas e Turma. Contagem final: Opp 0, Lead 0, Contato 0, Conta 0, Turma 0, arquivo 0. Não houve Task, evento de jornada nem papel de contato residual.

## Esperado × obtido (Analytics REST API, filtro extra temporário `startsWith ZR2_`)

| Cenário | Esperado | Obtido | Resultado |
|---|---|---|---|
| CA01 US-56 | A só na célula E-commerce / assistida / PF | E-commerce, True, PF = {A}, 1 venda, R$ 15.000, 1 vaga; total 4 vendas (A, C, D, J), sem duplicar A | Passou |
| CA02 US-56 | B (perdida) fora de (1), (5) e (6) | B ausente nos três | Passou |
| PF × PJ | C em Vendedor/PF; D e J em Vendedor/PJ; vagas de D = 3 | Vendedor/PF = {C} R$ 15.000; Vendedor/PJ = {D, J} R$ 60.000, 4 vagas (D 3 + J 1) | Passou |
| CA01 US-57 | E (25%, teto 25) em Campanha | Campanha = {E}, média 25 | Passou |
| CA02 US-57 | F (30% pendente) fora de (2) e (3) | F ausente | Passou |
| Desconto 8% / 0% / aprovado / perdida | G em Vendedor; H fora; I em Aprovado pela Diretoria; B fora | Vendedor = {G} (8); Aprovado pela Diretoria = {I} (20); H e B ausentes; (3) dono × curso = {E, G, I}, média 17,67 | Passou |
| CA01 US-58 | D (PJ, boleto emitido) com valor em aberto = Amount | {D}: aberto R$ 45.000 = Amount R$ 45.000 | Passou |
| CA02 US-58 | J (PJ pago) e C (PF ganha) fora | só D | Passou |
| CA01 US-60 | ganhas somam no mês e curso certos em (5) | dez/2026 × curso: {A, C, D, J} = R$ 90.000; K e B ausentes | Passou |
| Mês da compra | as ganhas e K (Paga) em (6); K fora de (5) | dez/2026 × curso: {A, C, D, J, K} = R$ 105.000 | Passou |
| CA02 US-60 | Lead só em (8); B só em (7) | (8) Sem orçamento = {Lead}; (7) Preço = {B}; populações separadas | Passou |
| Sem o filtro `ZR2_` | os 8 relatórios executam sem erro | 8/8 sem `errorCode`. Os totais incluem massa de R1, R3 e R4 em paralelo, então não servem para asserção | Passou |
| Painel | refresh e cada opção do filtro sem `errorCode` | 9 componentes; nenhum erro sem filtro, em este mês, mês passado, últimos 90 dias e ano fiscal (após o desvio 1) | Passou |
| Smoke visual | navegador, desktop | não executado: sem navegador nesta sessão | Pendente para o humano (H1, H2) |

As 5 Opps ESG de demonstração (nenhuma ganha) e a `ZR1_Opp Conversao` não entram nas asserções, porque o filtro é por prefixo.

## Regressão nominal

| Item | Antes | Depois |
|---|---|---|
| Dashboards `LoggedInUser` | 5 | 5 |
| Relatórios `Arnone Comercial` e `Operacional SCO` | 21, `LastModifiedDate` | 21, idênticos (diff vazio) |
| Pastas `Gerencial_ESG` e `Operacional_ESG` (Report e Dashboard), com os compartilhamentos | retrieve | idênticas (diff vazio) |
| Schedulers SOL | 4 `WAITING` | 4 `WAITING` |

## PSA

O usuário do CLI tem `PS_ESG_Comercial` (`0Pabe00000JsF5aCAF`) e `PS_Cargo_Gestor` (`0Pabe00000JsFbpCAF`), atribuições de outra fatia. Os Ids `0Pabe00000Js9zRCAR` e `0Pabe00000Js9zSCAR` citados no início foram removidos pela R1. Conferi os dois PS antes de cada passo de E2E. Nenhuma PSA foi criada nem removida pela R2.

## Roteiro de teste humano

| ID | Persona | Pré-condição | Passos | Esperado | Evidência |
|---|---|---|---|---|---|
| H1 | Diretoria ESG | massa de homologação | Relatórios > Pastas > Gerencial ESG > painel "ESG Academy — Vendas e Descontos" (desktop) | os 9 componentes desenham: barras empilhadas, barras, 2 tabelas, métrica, 2 linhas, 2 barras | print |
| H2 | Diretoria ESG | idem | abrir o painel no app Salesforce do celular e trocar o filtro Período | legível; cada opção atualiza os componentes | print |
| H3 | Diretoria ESG | venda do site assistida e ganha | conferir "Receita vendida por canal" | a venda aparece uma vez, em E-commerce | print |
| H4 | Diretoria ESG | negociação com desconto de 30% pendente | conferir "Descontos concedidos por alçada" e "Desconto médio por vendedor e curso" | não aparece | print |
| H5 | Diretoria ESG | — | abrir "ESG — Empresas (PJ) a receber" e exportar em XLSX | todas as colunas, agrupadas por empresa e ordenadas pelo valor em aberto | arquivo |
| H6 | Vendedor ESG (Login As Diego) | — | Relatórios > Pastas: procurar "Gerencial ESG" | a pasta não aparece | print |

## Riscos e pendências

- **Smoke visual:** pendente para o humano (H1, H2), porque não havia navegador nesta sessão.
- **Filtro Período × padrão do relatório:**
  - o filtro do painel soma-se ao período padrão do relatório (ano fiscal corrente e anterior desde 13/12/2026);
  - em janeiro, "mês passado" e parte de "últimos 90 dias" passaram a ser cobertos pelo padrão `INTERVAL_PREVCURFY`;
  - vale também para as outras fatias com o mesmo padrão;
  - resolvido: o PO decidiu em 13/12/2026 pelo padrão `INTERVAL_PREVCURFY`.
- **Totais de subtotal:** a quantidade (`FORMULA1`) só aparece no nível do agrupamento. O total geral usa a contagem de registros do próprio relatório.
- **CA01 US-57:** validado com o retrato do teto gravado direto (desvio 4), não pelo Flow a partir de uma Campanha real. O Flow tem cobertura na O3/O4.

## Rollback

`destructiveChanges.xml` com os 8 `Report` e o `Dashboard`, apagando primeiro o painel. Não há outra metadata alterada.

## Fontes

- Metadata API Developer Guide: Report (`timeFrameFilter`, `groupingsDown`/`groupingsAcross`, `chart`, `scope`), Dashboard (`dashboardFilters`, `dashboardGridLayout`, `flexComponentProperties`).
- Reports and Dashboards REST API Developer Guide: Execute Sync, Filter Reports on Demand, Dashboard Refresh/Status/Results.
- Salesforce Help: Dashboard Component Source Reports (requisitos de tabular com limite de linhas).
