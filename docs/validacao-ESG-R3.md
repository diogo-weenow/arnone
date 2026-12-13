# Validação ESG R3 — Quórum, turmas não confirmadas e Masterclass

Cards: CLICKUP-12774 (US-54), CLICKUP-12779 (US-59), CLICKUP-12775 (US-55).
Org: ArnoneDev (`00Dbe000004grIXEAY`). Branch `feature/CLICKUP-12774-esg-r3-turmas-masterclass`. Sem push nem PR.

## 1. Merge da base

- Base L4 `3b73640`, mais `git merge --no-ff` da T4 `373032c` (commit de merge `435556e`).
- Conflito único: `PS_ESG_Comercial`. Resolvido pela união dos dois lados, sem conflito de valor.
- `fieldPermissions` do `PS_ESG_Comercial`: L4 = 89, T4 = 76, resultado = 98 (maior que cada pai).
- `Opportunity_ESG`, `ESGOportunidadeCatalogoTest` e `ESGOportunidadeMatriculaTest` foram mesclados automaticamente. Nenhum arquivo compartilhado entra no pacote da R3.

## 2. Componentes (manifest/package-ESG-R3.xml)

| Tipo | API name | Observação |
|---|---|---|
| ReportType | `ESG_Oportunidades_com_Turma` | Base Opportunity, sem filho. Campos via lookup de `ESG_Turma__c` e de `ESG_Turma_Original__c` |
| Report | `Operacional_ESG/ESG_Quorum_Turmas` | Tabular. Filtro Situação = Aberta e Curso ≠ vazio, os dois editáveis. Ordem: decisão crescente. Período: início da turma |
| Report | `Gerencial_ESG/ESG_Turmas_Nao_Confirmadas_Detalhe` | Tabular. Fórmula de linha `CDF1` "Decisão da turma de origem" (DateOnly), ordem decrescente por ela |
| Report | `Gerencial_ESG/ESG_Turmas_Nao_Confirmadas` | Summary por Situação (indicador) |
| Report | `Gerencial_ESG/ESG_Reprogramacoes_Pendentes` | Summary por RT (indicador) |
| Report | `Gerencial_ESG/ESG_Matriculas_Transferidas` | Summary por RT (indicador) |
| Report | `Gerencial_ESG/ESG_Devolucoes` | Summary por RT, soma do valor devolvido (indicador) |
| Report | `Gerencial_ESG/ESG_Masterclass_Inscritos_SQL` | Matrix `CampaignLeadLifetime`: linhas StartDate > Campanha, colunas status do membro, SUM de `CDF1` (SQL) |
| Report | `Gerencial_ESG/ESG_Masterclass_Matriculas` | Summary `OpportunityCampaign` por campanha (Campanha principal da Opp) |
| Dashboard | `Gerencial_ESG/ESG_Academy_Turmas_Masterclass` | SpecifiedUser, `runningUser` `l.leme@grupoarnone.com`. Filtro "Período" com THIS_MONTH, LAST_MONTH, LAST_N_DAYS:90 e THIS_FISCAL_YEAR |

Mapeamento do filtro Período por componente:
- Quórum e Turmas não confirmadas: `ESG_Data_Inicio__c` da turma.
- Indicadores de Opp e detalhe: `CloseDate` da Opp (premissa, ver Pendências).
- Masterclass inscritos: `START_DATE`. Masterclass matrículas: `CAMPAIGN_STARTDATE`.

Deploys: `0Afbe00000CLVI1CAP` (report type), `0Afbe00000CLW4PCAX` (8 relatórios), `0Afbe00000CLWSbCAP` (painel), `0Afbe00000CLWXRCA5` (indicadores em Summary). O `0Afbe00000CLWVpCAP` falhou: coluna igual ao agrupamento, corrigido.

## 3. Ajustes técnicos e provas

1. **A fórmula de linha aceita campos via lookup.** Provado por execução: `CDF1` = decisão da turma original quando preenchida, senão a da turma atual. Resultado: 12/12, 11/12, 10/12 e 06/12, na ordem decrescente esperada.
2. **O tipo da fórmula de linha é `DateOnly`.** `Date`, `date` e `Datetime` são recusados pelo Metadata API, e `DateTime` é incompatível com o resultado Date.
3. **SQL na fórmula de linha da Masterclass.** O checkbox `Lead.ESG_Passou_SQL__c` é recusado em fórmula de linha nos tipos `CampaignLeadLifetime` e `CampaignLead` ("Source field Reached SQL is invalid or not supported"). Usei `IF(ISBLANK(Lead.ESG_Data_SQL__c), 0, 1)`, que é a mesma regra da fórmula do checkbox (`NOT(ISBLANK(ESG_Data_SQL__c))`).
4. **`CampaignLeadLifetime` não aceita `timeFrameFilter`.** O período fica no agrupamento por StartDate e no filtro do painel, que respondeu sem erro.
5. **Indicadores de Opp e de Turma viraram Summary.** Uma métrica de painel recusa relatório Tabular sem limite de linhas (erro 209).
6. **Nomes de coluna em tabela de painel.** A tabela de painel usa o nome da Analytics REST (`Opportunity.X`, `...Name__lookup`, `Opportunity.Owner.Name`), não o do relatório (`Opportunity$X`).
7. **Filtros "curso" e "vendedor".** São critérios editáveis "≠ vazio": aparecem no painel de filtros sem restringir os dados.
8. **Nome de relatório tem no máximo 40 caracteres.** A Masterclass virou "ESG — Masterclass: inscritos e SQL".

## 4. Cenários (REST com filtro extra no prefixo `ZR3_`)

| # | Cenário | Esperado | Obtido | Resultado |
|---|---|---|---|---|
| 1 | CA01 US-54 | 3 válidas, 1 faltante | 3 e 1 | passou |
| 2 | CA02 US-54 | 5 válidas, 0 faltante | 5 e 0 | passou |
| 3 | Cortesia não conta | 5 continua 5 com a 6ª venda Cortesia | 5 | passou |
| 4 | CA01 US-59: transferência | 1 linha; origem = NC1, destino = B1, `Transferida` | igual | passou |
| 5 | CA02 US-59: Confirmada sem ocorrência | fora do detalhe | fora | passou |
| 6 | Duas transferências (N31) | origem = NC2, 1 linha, Qtd 2; indicador conta 1 linha | igual (indicador = 2 linhas: NC1 e NC2) | passou |
| 7 | Devolução realizada | `Devolvida` em ESG_Devolucoes | 1 linha, R$ 1.500 | passou |
| — | Reprogramação pendente (indicador) | 1 | 1 | passou |
| — | Indicador Turmas não confirmadas | 4 (NC1, NC2, NC3 e B2) | 4 | passou |
| 8 | CA01 US-55 | 3 / 2 / 1 | não executado | **bloqueado** |
| 9 | SQL convertido continua | 1 SQL | não executado | **bloqueado** |
| 10 | B11: 1 matrícula só na edição do CampaignId | 1 em MC3, 0 em MC2 | não executado | **bloqueado** |
| 11 | CA02 US-55 | sem Lead fora e sem outro tipo | não executado | **bloqueado** |
| 12 | Painel com refresh e 4 filtros | sem `errorCode` | 8 componentes com DATA, `errorCode` null nas 5 execuções | passou |

Execução sem filtro de prefixo (pelo painel): nenhum erro. O quórum mostrou 5 turmas Abertas na org (4 `ZR3_` e 1 preexistente).

**Bloqueio da Masterclass (8 a 11) e prova do `CampaignLeadLifetime`.** Há duas causas:
- **Campanha:** o usuário do CLI não é Marketing User. "Field is not writeable: Campaign.Name" impede criar Campanha. A org não tem nenhuma Campanha nem Lead convertido membro de campanha para usar como prova.
- **Conversão:** o tipo de Oportunidade padrão do usuário do CLI é Master, e `Database.LeadConvert.setOpportunityRecord` falha com UNKNOWN_EXCEPTION. A conversão criaria uma Opp fora do RT ESG, que a VR da L4 recusa.

A decisão está com o usuário: ligar temporariamente o Marketing User no usuário do CLI (é uma alteração de configuração do usuário) ou levar 8 a 11 para o roteiro humano (H5). O relatório 5 já está implantado com `CampaignLeadLifetime`; a prova de que o Lead convertido continua membro segue pendente.

## 5. Massa, PSA e limpeza

- **Massa:**
  - Curso `ZR3_A`, conta e participante `ZR3_`.
  - 10 turmas: Q3, Q5, NC1, NC2, NC3, CONF, B1, B2, C2 e NC4.
  - 14 vendas `ZR3_ Venda *`.
  - CONF confirmada com o padrão `semQuorum` (quórum mínimo 0).
- **Limpeza:** apaguei as Opps, as turmas pelos Ids impressos, o contato, a conta, as PricebookEntry e o Product2. Contagem final 0 em Opp, Turma, Contact, Account, Lead, Campaign, Product2 e PricebookEntry com o marcador.
- **PSA:**
  - As atribuições 0Pabe00000Js9zRCAR e 0Pabe00000Js9zSCAR, de outra fatia, existiam no início e foram removidas pela R1 no meio do E2E. Não mexi nelas.
  - Criei 0Pabe00000JsF5aCAF (PS_ESG_Comercial) e 0Pabe00000JsFbpCAF (PS_Cargo_Gestor) e removi as duas pelo Id. Contagem final: 0.

## 6. Regressão nominal

| Item | Resultado |
|---|---|
| Dashboards `LoggedInUser` | 5 (igual) |
| 4 schedulers SOL | `WAITING` |
| Folder shares de `Gerencial_ESG` e `Operacional_ESG` (relatórios e painéis) | md5 iguais antes e depois |
| List views da T5 (`ESG_Entregas_A_Registrar`, `ESG_PJ_A_Receber`) | LastModifiedDate inalterado |
| `Arnone_Comercial/*` | 21 relatórios, última alteração 2026-09-08 (inalterado) |

## 7. Roteiro de teste humano

| ID | Persona | Pré-condição | Passos | Esperado | Evidência |
|---|---|---|---|---|---|
| H1 | Diretoria ESG | Turmas de homologação | Abrir o painel "ESG Academy — Turmas e Masterclass" no desktop e no celular; trocar o filtro Período | Os 8 componentes desenham | Prints |
| H2 | Vendedor ESG (Login As Diego) | — | Relatórios > Operacional ESG > ESG — Quórum das Turmas | Vê a lista, sem valores de venda | Print |
| H3 | Vendedor ESG | — | Procurar a pasta Gerencial Instituto Global ESG | Não aparece | Print |
| H4 | Diretoria ESG | Transferência feita | Abrir "ESG — Turmas não confirmadas (detalhe)" | Uma linha por matrícula, origem e destino corretos | Print |
| H5 | Diretoria ESG | Masterclass com presença marcada e um Lead SQL convertido | Conferir inscritos, presentes, SQL e matrículas por edição | Batem com a campanha; o convertido continua contando | Print |
| H6 | Diretoria ESG | — | Exportar o quórum em XLSX | Arquivo gerado | Arquivo |

Smoke visual: pendente para o humano (sem navegador nesta execução).

## 8. Pendências e riscos

- Cenários 8 a 11 e a prova do `CampaignLeadLifetime`, conforme a seção 4.
- **Período das Opps:** o handoff não define a data. Usei `CloseDate`. Na massa, `CloseDate` = hoje + 30, então "Este mês" zera os indicadores de Opp. O arquiteto deve confirmar a data (ex.: `ESG_Data_Matricula__c`).
- O `runningUser` `l.leme@grupoarnone.com` foi aceito na sandbox. O deploy resolve o sufixo da sandbox.

## 9. Rollback

Apagar o painel, os 8 relatórios e o report type (destructiveChanges com os mesmos membros do `package-ESG-R3.xml`). Não há campo, Flow, PS nem dado de negócio a reverter.
