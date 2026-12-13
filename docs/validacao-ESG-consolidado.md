# Pacote de validação — ESG Academy (consolidado)

Branch `release/esg-academy` → `dev`. Um PR para as fatias L2–L4, O1–O5, T1–T5 e R1–R4 da ESG Academy (decisão do Omar, 13/12/2026).
Org de desenvolvimento: ArnoneDev (00Dbe000004grIXEAY). A L1 (CLICKUP-12709) já está na `dev` pelo PR #90 e fica fora deste pacote.

## 1. Escopo

| Fatia | Card principal | Branch de origem | Doc da fatia |
|---|---|---|---|
| L2 Entradas e campanhas | CLICKUP-12715 | feature/CLICKUP-12715-esg-l2-entradas | docs/runbook-CLICKUP-12715.md |
| L3 SQL e distribuição | CLICKUP-12721 | feature/CLICKUP-12721-esg-l3-sql-distribuicao | docs/runbook-CLICKUP-12721.md |
| L4 Atendimento e conversão | CLICKUP-12725 | feature/CLICKUP-12725-esg-l4-atendimento-conversao | docs/runbook-CLICKUP-12725.md |
| O1 Oportunidade e catálogo | CLICKUP-12730 | feature/CLICKUP-12730-esg-o1-opp-catalogo (PR #92) | docs/runbook-CLICKUP-12730.md |
| O2 Desconto e aprovação | CLICKUP-12733 | feature/CLICKUP-12733-esg-o2-desconto | — |
| O3 Matrícula | CLICKUP-12736 | feature/CLICKUP-12736-esg-o3-matricula | — |
| O4 Turma e avanço | CLICKUP-12739 | feature/CLICKUP-12739-esg-o4-turma-avanco | — |
| O5 E-commerce | CLICKUP-12743 | feature/CLICKUP-12743-esg-o5-ecommerce | — |
| T1 Turma | CLICKUP-12744 | feature/CLICKUP-12744-esg-t1-turma | — |
| T2 Quórum | CLICKUP-12746 | feature/CLICKUP-12746-esg-t2-quorum | — |
| T3 Fechamento | CLICKUP-12761 | feature/CLICKUP-12761-esg-t3-fechamento | — |
| T4 Reprogramação | CLICKUP-12765 | feature/CLICKUP-12765-esg-t4-reprogramacao | — |
| T5 Pós-venda | CLICKUP-12769 | feature/CLICKUP-12769-esg-t5-posvenda | — |
| R1 Captação e atendimento | CLICKUP-12772 | feature/CLICKUP-12772-esg-r1-captacao-atendimento | docs/validacao-ESG-R1.md |
| R2 Vendas e descontos | CLICKUP-12776 | feature/CLICKUP-12776-esg-r2-vendas-descontos | docs/validacao-ESG-R2.md |
| R3 Turmas e Masterclass | CLICKUP-12774, 12775, 12779 | feature/CLICKUP-12774-esg-r3-turmas-masterclass | docs/validacao-ESG-R3.md |
| R4 Gargalos | CLICKUP-12773 | feature/CLICKUP-12773-esg-r4-gargalos | docs/validacao-ESG-R4.md |

As fatias foram desenvolvidas em paralelo e se cruzam por merges entre si. Por isso o PR é único: PRs por card mostrariam o diff das fatias anteriores misturado.

## 2. Como o branch foi montado

- Base `origin/dev` (`69d57fa`). Merge `--no-ff` das pontas R3, R4, R1, R2 e O4, que juntas contêm as 17 fatias. Nenhum conflito.
- Nenhum marcador de conflito, todos os XML válidos (`xmllint`), nenhuma entrada duplicada nos permission sets.
- Arquivos compartilhados comparados com a ArnoneDev (retrieve de 13/12): `PS_ESG_Comercial`, `PS_Cargo_Gestor`, `PS_Cargo_Vendedor`, FlexiPages `Opportunity_ESG`, `Lead_ESG` e `ESG_Turma_Registro`, os 6 apps, Path `ESG_Opportunity`, StandardValueSets `OpportunityStage`, `CampaignMemberStatus` e `CampaignType`. Conteúdo igual ao da org; as diferenças são só de serialização (`viewAllFields=false` explícito e rótulo "Tabs" do componente de abas).

## 3. Pacote

- Manifesto: `manifest/package-ESG-consolidado.xml`, 304 componentes, gerado a partir do diff com `origin/dev` (366 arquivos).
- CustomObject só os novos: `ESG_Evento_Jornada__c` e `ESG_Turma__c`. Lead, Opportunity, Account, Campaign e Contact entram só pelos filhos (campos, VRs, RTs, compact layouts, list views, business processes).
- Arquivos sem "ESG" no nome que mudam por causa da ESG: apps (atribuição de página), `LeadConvertSettings` (+2 mapeamentos da L4), `Contact.matchingRule` e `Contato_Email_ou_CPF` (L4), `Opportunity.workflow` (alertas e atualizações do desconto ESG, O2; os itens SCO ficam iguais), `BusinessHours.settings` (horário ESG, L3), importação de planilha (L2), testes SCO ajustados às VRs da L4.

## 4. Testes da IA

| Item | Resultado |
|---|---|
| Testes focados e regressão nominal | Por fatia, nos docs da seção 1 |
| E2E na ArnoneDev | Por fatia; R1–R4 com cenários nos docs de validação; Masterclass (R3 8–11) aprovada em 13/12 |
| Validação consolidada (check-only, RunLocalTests) | `0Afbe00000CLZqHCAX` (13/12): 311 componentes e 1.549 testes, 0 falhas. Usuário do deploy com Marketing User (ver 5.1); a 1ª tentativa sem o flag (`0Afbe00000CLZ5VCAX`) foi recusada só no flow `ESG_Campanha_Status_Membro` |
| Cobertura de flow da org | 79,3% (92 de 116 flows ativos autolaunched/record-triggered), pelos registros de FlowTestCoverage da ArnoneDev (último de 13/12 04:14; a validação check-only não grava cobertura). Sem cobertura entre os ESG: `ESG_Lead_BeforeSave_Marcos` (versão 3, da R4, posterior à última medição), `ESG_Turma_Recalculo_Diario` e `ESG_Evento_Jornada_Prazo` (agendados). Medir de novo na UAT antes de produção (mínimo 75%) |

## 5. Deploy na UAT e em produção — pré-requisitos bloqueantes

1. **Usuário do deploy com Marketing User.** O flow `ESG_Campanha_Status_Membro` cria CampaignMemberStatus; sem o flag no usuário que faz o deploy, a plataforma recusa o flow ("You can't create CampaignMemberStatus records in a flow"). Provado em 13/12: mesmo arquivo, sem o flag recusado, com o flag aprovado.
2. **Objetos padrão só pelos filhos.** O `convert` gera `Lead.object`, `Opportunity.object`, `Account.object` e `Campaign.object` com atributos do objeto (`sharingModel`, `actionOverrides`, `searchLayouts` etc.). Deploy por `--metadata-dir` com esses `.object` reduzidos aos filhos do pacote.
3. **Arquivos compartilhados a partir da versão do ambiente.** Retrieve na hora de `PS_ESG_Comercial`, `PS_Cargo_Gestor`, `PS_Cargo_Vendedor`, FlexiPages ESG, apps e `LeadConvertSettings`; junte as entradas ESG e compare a contagem antes e depois.
4. **Pacote com Apex:** desagendar os 4 schedulers SOL antes, reagendar depois e confirmar os 4 em `WAITING`.
5. **Fundação S Company v4** implantada antes (o L4 depende de `SCORodizioService`, `Conta_CNPJ_Unico` e `STE_Pessoa_Fisica`).

## 6. Passos pós-deploy (por ambiente)

- ManagerId e DelegatedApproverId da Diretora ESG e da substituta (aprovação de desconto).
- Usuário com o papel `Diretoria_ESG` (e-mail de contingência).
- `PS_ESG_Comercial` no Default Lead Creator (Web-to-Lead).
- Horário comercial ESG conferido.
- Running user e fuso dos painéis Gerencial_ESG (dev usa `l.leme@grupoarnone.com`; produção com o PO).
- Itens manuais da seção G.3 e dos runbooks da L2, L3, L4 e O1.
- Formulário Web-to-Lead envia `Unidade_Origem__c` = ESG (o RT vem do flow `Lead_AfterCreate_DefinirUnidade`, não do parâmetro `recordType`).

## 7. Roteiro de teste humano

Nos docs de cada fatia (seção 1). Inclui H5 (Masterclass): conferir em português os status "Inscrito" e "Participou" no relatório de inscritos.

## 8. Decisões

### 8.1 Decididas pelo PO em 13/12/2026 (aplicadas neste PR)

- Data do filtro de período dos indicadores de reprogramação e devolução (R3, CLICKUP-12774): **data da matrícula** (`Opportunity$ESG_Data_Matricula__c`) no `timeFrameFilter` de `ESG_Reprogramacoes_Pendentes`, `ESG_Devolucoes`, `ESG_Matriculas_Transferidas` e `ESG_Turmas_Nao_Confirmadas_Detalhe` e nos filtros desses 4 componentes do painel `ESG_Academy_Turmas_Masterclass`. Antes: data de fechamento.
- Período padrão dos relatórios ESG (R1, R2, R4): **ano fiscal corrente + anterior** (`INTERVAL_PREVCURFY`) nos 17 relatórios que usavam `INTERVAL_CURFY`. Relatórios com `INTERVAL_CUSTOM` e as opções do filtro "Período" dos painéis não mudam. Atenção: a proposta original citava `INTERVAL_CURPREV1`, que é trimestre fiscal corrente + anterior (a Analytics API devolve `LAST_AND_THIS_FISCAL_QUARTER`); o valor que corresponde a ano fiscal corrente + anterior é `INTERVAL_PREVCURFY` (a API devolve `THIS_AND_LAST_FISCAL_YEAR`, de 01/01/2025 a 31/12/2026 em 13/12/2026).
- Janela da Conta criada na conversão (`ESG_Lead_Conversao_Ajustes`, CLICKUP-12725): **10 segundos** (antes 2 minutos). Corrige o caso reproduzido em R1 e R3: Conta existente criada pelo mesmo usuário pouco antes era renomeada para "Pessoa <nome>".

### 8.2 Em aberto (não bloqueiam o PR)

- Total do relatório de inscritos conta SQL por campanha (um Lead em duas Masterclass conta duas vezes).
- Leads pela API REST com `Sforce-Auto-Assign: TRUE` perdem o RT ESG pela regra `Atribuicao_Leads` (preexistente).
- Boleto antes da NF não é bloqueado (T5).

## 9. Riscos e rollback

- Rollback por metadado: desativar os flows ESG (`ESG_*`) e retirar as atribuições de página ESG dos apps. Campos e objetos novos ficam sem uso; remoção só com destructive change autorizada à parte.
- O PR #92 (O1) fica substituído por este PR.
