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
| 8 | CA01 US-55 | MC1: 3 membros / 2 Participou / 1 SQL | MC1: 3 / 2 (L1, L2) / 1 (L3) | passou |
| 9 | SQL convertido continua (`CampaignLeadLifetime`) | MC1 segue 3 membros e 1 SQL | antes e depois da conversão de L3: 3 e 1 | passou |
| 10 | B11: 1 matrícula só na edição do CampaignId | 1 em MC3, 0 em MC2 | MC3 = 1 (`ZR3_ Opp L4`); MC2 fora; Opp do L3 (sem matrícula) fora | passou |
| 11 | CA02 US-55 | sem Lead fora e sem outro tipo | L5 (sem associação) e `ZR3_ Evento outro tipo` (L6) ausentes; só MC1, MC2 e MC3 | passou |
| 12 | Painel com refresh e 4 filtros | sem `errorCode` | 8 componentes com DATA, `errorCode` null nas 5 execuções | passou |

Execução sem filtro de prefixo (pelo painel): nenhum erro. O quórum mostrou 5 turmas Abertas na org (4 `ZR3_` e 1 preexistente).

**Masterclass (8 a 11) e prova do `CampaignLeadLifetime`.** Executados em 13/12 depois que o usuário autorizou o Marketing User temporário no usuário do CLI. O flag foi desligado no fim (`UserPermissionsMarketingUser = false`, confirmado por query).
- **Massa:** MC1 (hoje: L1 e L2 Participou, L3 SQL Inscrito), MC2 (hoje − 7: L4 SQL Inscrito), MC3 (hoje − 1: L4 Participou), `ZR3_ Evento outro tipo` (Event: L6) e L5 sem associação.
- **Conversão:** para cada Lead SQL criei antes uma Opp RT ESG `ZR3_` (Negociação, PF, curso) e converti com `setOpportunityId` + `setAccountId` + status `Convertido`.
- **Prova do `CampaignLeadLifetime`:** depois da conversão, o `CampaignMember` do L3 continua com o mesmo `LeadId` e ganhou o `ContactId` do contato convertido. A matriz da MC1 continua com 3 membros e 1 SQL. O L4 convertido também continua em MC2 e MC3.
- **Campanha principal (B11):** ao converter na Opp existente, a plataforma preencheu `CampaignId` sozinha: MC1 na Opp do L3 e MC3, a associação mais recente, na Opp do L4. Não precisei preencher à mão. Com a Opp do L4 em "Paga — Aguardando Turma", `ESG_Data_Matricula__c` foi preenchida e a matrícula aparece só em MC3.
- **Leitura da matriz:** o SQL é contado por associação. O L4 conta 1 em MC2 e 1 em MC3, então o total geral do recorte é 3 SQL para 2 Leads. Isso segue o desenho (SQL por edição). No total geral, use os números por edição.
- **Rótulos do status:** pela API (usuário do CLI em en_US), as colunas aparecem como "Attended"/"Registered", que são as traduções do picklist de status do membro. Em pt_BR elas aparecem como Participou/Inscrito. Fica para conferir no H5.
- **Achados da org, fora do escopo e sem alteração:** (1) a conversão PF renomeia a Conta para "Pessoa <nome do Lead>". A conta `ZR3_ Conta PF` virou "Pessoa ZR3_ L3" e depois "Pessoa ZR3_ L4". (2) O produto da Opp é criado automaticamente a partir de `ESG_Curso__c`. Um insert manual de `OpportunityLineItem` é recusado pela VR de curso único.

## 5. Massa, PSA e limpeza

- **Massa:**
  - Curso `ZR3_A`, conta e participante `ZR3_`.
  - 10 turmas: Q3, Q5, NC1, NC2, NC3, CONF, B1, B2, C2 e NC4.
  - 14 vendas `ZR3_ Venda *`.
  - CONF confirmada com o padrão `semQuorum` (quórum mínimo 0).
- **Limpeza:** apaguei as Opps, as turmas pelos Ids impressos, o contato, a conta, as PricebookEntry e o Product2. Contagem final 0 em Opp, Turma, Contact, Account, Lead, Campaign, Product2 e PricebookEntry com o marcador.
- **Massa Masterclass (13/12):** curso `ZR3_A` com PBEs, conta e participante, 1 turma (a0Dbe000006GTQnEAO), 4 campanhas, 6 Leads e 2 Opps. Limpeza: Opps, turma, membros, campanhas, Leads, contatos, conta (pelo Id, por causa do novo nome), PBEs e Product2. Contagem final 0 em todos, inclusive a conta 001be00000iZyeHAAS.
- **PSA:**
  - Masterclass: criei 0Pabe00000JtKsoCAF (PS_ESG_Comercial) e 0Pabe00000JtLorCAF (PS_Cargo_Gestor) e removi as duas pelo Id. Contagem final: 0.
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

- Masterclass: confirmar no H5 os rótulos de status em pt_BR e a leitura do total geral (SQL contado por associação).
- **Período das Opps:** o handoff não define a data. Usei `CloseDate`. Na massa, `CloseDate` = hoje + 30, então "Este mês" zera os indicadores de Opp. O arquiteto deve confirmar a data (ex.: `ESG_Data_Matricula__c`).
- O `runningUser` `l.leme@grupoarnone.com` foi aceito na sandbox. O deploy resolve o sufixo da sandbox.

## 9. Rollback

Apagar o painel, os 8 relatórios e o report type (destructiveChanges com os mesmos membros do `package-ESG-R3.xml`). Não há campo, Flow, PS nem dado de negócio a reverter.
