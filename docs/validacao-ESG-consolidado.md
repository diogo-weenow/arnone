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

- Manifesto: `manifest/package-ESG-consolidado.xml`, 310 componentes: 304 gerados a partir do diff com `origin/dev` (366 arquivos) e +6 dos ajustes de UX de 14/12 (layout `ESG_Turma__c-Turma Layout` e 5 list views de equipe; seção 10). Os demais membros da UX já estavam no manifesto.
- Manifesto só dos ajustes de UX: `manifest/package-ESG-UX-1412.xml` (41 componentes).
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

## 10. Ajustes de UX (14/12)

Fatia ESG-UX-1412, aprovada pelo PO em 14/12/2026. Org ArnoneDev (00Dbe000004grIXEAY). Sem Apex, sem dados alterados, schedulers intocados.

### 10.1 Escopo

| Item | O que mudou | Metadado |
|---|---|---|
| UX-01, UX-09, UX-21 | Orientação do Path: Lead em SQL (substituída), Oportunidade em Negociação (parágrafo acrescentado), Reprogramação Pendente (substituída), Ganho e Perdido (novas). Só o `<info>` dessas etapas | PathAssistant `ESG_Lead`, `ESG_Opportunity` |
| UX-03 | Lista "Eventos da Jornada ESG" no Lead, acima do Histórico da campanha (coluna lateral) | FlexiPage `Lead_ESG` (`lst:dynamicRelatedList`) |
| UX-04 | Lista de Oportunidades na aba Relacionado da Turma, com Conta, Fase, Tipo de vaga, Vagas válidas e Situação do pagamento, por nome | Layout `ESG_Turma__c-Turma Layout` (versionado agora) |
| UX-05 | 5 list views "Equipe" (todas as Oportunidades ESG), só para o papel Diretoria ESG | 5 ListView de Opportunity |
| UX-07 | Aba Importação de leads no app ESG, após Campanhas | CustomApplication `ESG` |
| UX-12 | Descrições de 4 painéis e 26 relatórios em linguagem de negócio | 4 Dashboard, 26 Report |
| UX-18 (parte 1) | Produtos aparecia duas vezes no Relacionado da Oportunidade: removido o componente avulso; fica a lista do layout | FlexiPage `Opportunity_ESG` |

Fora desta fatia: UX-02, UX-06, US-24.2, UX-08, UX-10, UX-11, UX-13 a UX-17, partes 2 e 3 da UX-18, UX-19, UX-20, UX-22 a UX-25.

### 10.2 Decisões

- **UX-01 sem reordenar o `LeadStatus`.** O Path segue a ordem global do StandardValueSet `LeadStatus`, compartilhado por ADV, ESG, SCO e SOL. A única posição de "Desqualificado" sem impacto nas outras BUs faria todo Lead SQL exibir "Desqualificado" como concluído. A correção é só de orientação: o texto da etapa SQL avisa que **Marcar Status como concluído(a)** leva a Desqualificado e ensina a desistir clicando na etapa Desqualificado e depois em "Marcar como Status atual" (rótulo lido na org, pt-BR, Lead UXTEST `00Qbe00000GrKgvEAF`, sem salvar).
- **UX-03 por Dynamic Related List** na FlexiPage, para não tocar o page layout `Lead-Lead Layout`, que é base de 4 BUs.
- **UX-05:** as list views "Minhas" ficam como estão (`filterScope=Mine`, papel Diretoria ESG e subordinados). As de equipe copiam colunas e filtros da original, com `filterScope=Everything` e `sharedTo` só `<role>Diretoria_ESG</role>`, sem subordinados.
- **UX-18:** "Produtos" continua pela lista do layout (`RelatedLineItemList`, presente no `Opportunity-Opportunity Layout` da org); o layout da Opportunity não mudou.

### 10.3 Conferências na org antes de escrever o texto

- **Prazo do 1º contato:** o serviço `ESGDistribuicaoSQLService` grava atribuição + 10 horas úteis do horário "ESG Academy - Horário Comercial" (seg a qui 08h–18h, sex 08h–17h, America/Sao_Paulo). O texto de ajuda do campo diz "1 dia útil após a atribuição", e o texto da orientação usa o mesmo termo. Na sexta o dia útil tem 9 horas, então um SQL atribuído na sexta vence 1 hora depois do início do expediente de segunda.
- **Reprogramação (T4):** confere com o comportamento ativo. O flow before-save `ESG_Oportunidade_Antes_Salvar` (ativo) registra a transferência quando a turma muda saindo da Reprogramação Pendente com a opção Transferência, e volta a etapa para Matrícula Realizada (PJ) ou Paga (demais). Na entrada em Perdido com a opção Devolução e sem motivo, preenche "Turma cancelada por quórum". VRs `ESG_Reprog_Sai_Transferencia_Ou_Perda`, `ESG_Transferencia_Nao_Fecha_Perdido`, `ESG_Troca_Turma_Exige_Transferencia` e `ESG_Devolucao_So_Com_Opcao_Devolucao` coerentes. Texto mantido como proposto.
- **Motivo da perda:** o valor é "Outros" (picklist `ESG_Motivo_Perda__c`). Texto mantido.
- **Limite de caracteres do Path:** nenhum estouro no deploy (maior texto: 523 caracteres, Lead em SQL).
- **Celular:** Setup > Aplicativo móvel do Salesforce, "Listas relacionadas dinâmicas para dispositivos móveis (Beta)" está **Desabilitado** (lido em 14/12, não alterado). No celular, a lista "Eventos da Jornada ESG" só aparece se essa opção beta for ativada.

### 10.4 Drift repo × org encontrado no retrieve (antes de editar)

- App `ESG`: só a ordem dos 38 `profileActionOverrides` (mesmo conteúdo).
- Path `ESG_Opportunity`: só a ordem das etapas.
- FlexiPage `Opportunity_ESG`: a org devolve `label=Tabs` nos dois tabsets (serialização).
- Painéis: a org devolve `<owner>`; no painel Turmas e Masterclass, `showPicturesOnCharts=false` explícito. No painel Vendas e Descontos, o componente do indicador "Valor em aberto (PJ)" está **sem título** na org (o repo tinha `<title>Valor em aberto (PJ)</title>`); mantida a versão da org, conforme o handoff.
- Relatórios: serialização (`language`, `params` padrão, `1/0` no lugar de `True/False`).
- Layout `ESG_Turma__c-Turma Layout`: existia só na org; versionado agora.
- Todos os arquivos editados partiram da versão da org. O deploy foi comparado com um retrieve fresco: relatórios e painéis mudam só a `<description>`, o app só a linha da aba.

### 10.5 Descrições antes → depois

| Componente | Antes | Depois | Caract. |
|---|---|---|---|
| ESG_Atendimento_Conversao_Vendedor | CLICKUP-12781 (US-61): Leads ESG que chegaram a SQL, pelo dono do Lead (N32). Convertido = status Convertido (único status de conversão da ESG). Taxa = convertidos / SQLs. Período pela entrada em SQL. | Leads ESG que chegaram a SQL, pelo dono do Lead. Convertido = status Convertido (único status de conversão da ESG). Taxa = convertidos / SQLs. Período pela data de entrada em SQL. | 179 |
| ESG_Atendimento_Redistribuicoes_Vendedor | CLICKUP-12781 (US-61): ciclos de atendimento com Situação = Prazo vencido, pelo dono do ciclo (quem perdeu o SQL). Cada ciclo vencido conta uma vez, mesmo indo para a fila. Período pelo prazo. | Ciclos de atendimento com Situação = Prazo vencido, pelo dono do ciclo (quem perdeu o SQL). Cada ciclo vencido conta uma vez, mesmo indo para a fila. Período pelo prazo do 1º contato. | 183 |
| ESG_Atendimento_Tempo_Primeiro_Contato | CLICKUP-12781 (US-61): média de horas corridas até o 1º contato (B12 a), por quem fez o contato (ESG_Vendedor_Primeiro_Contato__c), não pelo dono atual. Período pela data do 1º contato. | Média de horas corridas até o 1º contato, por quem fez o contato (Vendedor do 1º contato), não pelo dono atual. Período pela data do 1º contato. | 144 |
| ESG_Descontos_Alcada | CLICKUP-12777 (US-57, N30): desconto > 0 por alçada; E-commerce em grupo próprio. Fora: Exige aprovação da Diretoria (pendente/rejeitado) e perdidas. Inclui negociações abertas. Período: criação. | Desconto maior que zero por alçada; E-commerce em grupo próprio. Fora: Exige aprovação da Diretoria (pendente ou rejeitado) e perdidas. Inclui negociações abertas. Período pela data de criação. | 193 |
| ESG_Descontos_Vendedor_Curso | CLICKUP-12776/12777/12778/12780: US-57: desconto médio concedido por vendedor (dono da Opp) × curso, mesma população do relatório por alçada. Período pela data de criação. | Desconto médio concedido por vendedor (dono da Oportunidade) × curso, mesma população do relatório por alçada. Período pela data de criação. | 140 |
| ESG_Devolucoes | CLICKUP-12779: matrículas com devolução solicitada ou devolvida (indicador). | Matrículas com devolução solicitada ou devolvida (indicador). Período pela data da matrícula. | 93 |
| ESG_Funil_Origem | CLICKUP-12772 (US-52): Leads ESG captados, SQL (ESG_Passou_SQL__c, inclui convertidos) e taxa por origem (LeadSource = origem inicial, N26). Período pela data de criação; marcos do go-live em diante (N25). | Leads ESG captados, SQL (Passou por SQL, inclui convertidos) e taxa por origem (Origem do lead = origem inicial). Período pela data de criação; marcos do go-live em diante. | 172 |
| ESG_Gargalo_1_Lead_SQL | CLICKUP-12773. Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Transição 1: Leads da coorte → SQL (ESG_Passou_SQL__c). | Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Passagem 1: Leads da coorte → SQL (Passou por SQL). | 156 |
| ESG_Gargalo_2_SQL_Oportunidade | CLICKUP-12773. Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Transição 2: SQL → Lead convertido em Oportunidade. | Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Passagem 2: SQL → Lead convertido em Oportunidade. | 155 |
| ESG_Gargalo_3_Oportunidade_Matricula | CLICKUP-12773. Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Transição 3: Lead convertido → Oportunidade com data da matrícula. | Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Passagem 3: Lead convertido → Oportunidade com data da matrícula. | 170 |
| ESG_Gargalo_4_Matricula_Ganha | CLICKUP-12773. Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Transição 4: Oportunidade com matrícula → Ganha (IsWon). | Coorte de Leads ESG pela criação do Lead; conta Lead, não vaga; dias corridos (calendário de São Paulo). Passagem 4: Oportunidade com matrícula → Ganha. | 152 |
| ESG_Gargalo_Direto_Ganha | CLICKUP-12773. Caminho direto: Oportunidades ESG sem Lead de origem, fora do denominador de Leads. Período pela criação da Oportunidade; dias corridos (São Paulo). Matrícula → Ganha. | Caminho direto: Oportunidades ESG sem Lead de origem, fora do denominador de Leads. Período pela criação da Oportunidade; dias corridos (São Paulo). Matrícula → Ganha. | 167 |
| ESG_Gargalo_Direto_Matricula | CLICKUP-12773. Caminho direto: Oportunidades ESG sem Lead de origem, fora do denominador de Leads. Período pela criação da Oportunidade; dias corridos (São Paulo). Oportunidade → matrícula. | Caminho direto: Oportunidades ESG sem Lead de origem, fora do denominador de Leads. Período pela criação da Oportunidade; dias corridos (São Paulo). Oportunidade → matrícula. | 174 |
| ESG_Masterclass_Inscritos_SQL | CLICKUP-12775 (US-55): por edição de Masterclass, inscritos (membros) por status do membro e SQLs (Lead que passou a SQL, inclusive convertido). | Por edição de Masterclass, inscritos (membros) por status do membro e SQLs (Lead que passou a SQL, inclusive convertido). | 121 |
| ESG_Masterclass_Matriculas | CLICKUP-12775 (US-55): matrículas ESG (Data da matrícula preenchida) por edição de Masterclass, pela Campanha principal da Oportunidade (CampaignId). Nenhuma matrícula conta em duas edições. | Matrículas ESG (Data da matrícula preenchida) por edição de Masterclass, pela campanha principal da Oportunidade. Nenhuma matrícula conta em duas edições. | 154 |
| ESG_Matriculas_Transferidas | CLICKUP-12779: matrículas com ao menos uma transferência (ESG_Qtd_Transferencias__c > 0), uma linha por matrícula (indicador). | Matrículas com ao menos uma transferência (Transferências maior que zero), uma linha por matrícula (indicador). Período pela data da matrícula. | 143 |
| ESG_Motivos_Desqualificacao | CLICKUP-12776/12777/12778/12780: US-60: Leads ESG desqualificados por motivo. Período pela data da desqualificação. Não soma com os motivos de perda de Opp. | Leads ESG desqualificados por motivo. Período pela data da desqualificação. Não soma com os motivos de perda da Oportunidade. | 125 |
| ESG_Motivos_Perda | CLICKUP-12776/12777/12778/12780: US-60: Opps perdidas (IsClosed e não IsWon) por motivo da perda ESG. Período pela data de fechamento. Não soma com os motivos de desqualificação de Lead. | Oportunidades perdidas (fechadas e não ganhas) por motivo da perda ESG. Período pela data de fechamento. Não soma com os motivos de desqualificação do Lead. | 156 |
| ESG_Quorum_Turmas | CLICKUP-12774 (US-54): vagas válidas × quórum por turma, lidas da consolidação da T2. Quórum mínimo em ESG_Quorum_Minimo__c. Filtro de situação padrão Aberta, editável. | Vagas válidas × quórum por turma, lidas do cálculo de vagas da turma. Quórum mínimo no campo Quórum mínimo da turma. Filtro de situação padrão Aberta, editável. | 160 |
| ESG_Receita_Curso_Mes_Compra | CLICKUP-12776/12777/12778/12780: US-60 (B10 c): Opps com data da matrícula e não perdidas (abertas ou ganhas), por mês da data da matrícula × curso. Período pela data da matrícula. | Oportunidades com data da matrícula e não perdidas (abertas ou ganhas), por mês da data da matrícula × curso. Período pela data da matrícula. | 141 |
| ESG_Receita_Curso_Mes_Ganho | CLICKUP-12776/12777/12778/12780: US-60: receita vendida (IsWon, Amount) por mês da data de fechamento × curso. Período pela data de fechamento. | Receita vendida (ganhas, campo Valor) por mês da data de fechamento × curso. Período pela data de fechamento. | 109 |
| ESG_Reprogramacoes_Pendentes | CLICKUP-12779: matrículas com situação da reprogramação Pendente (indicador). | Matrículas com situação da reprogramação Pendente (indicador). Período pela data da matrícula. | 94 |
| ESG_Turmas_Nao_Confirmadas | CLICKUP-12779: turmas com situação Não confirmada (indicador). | Turmas com situação Não confirmada (indicador). | 47 |
| ESG_Turmas_Nao_Confirmadas_Detalhe | CLICKUP-12779 (US-59): uma linha por matrícula com ocorrência de reprogramação. Origem = turma original, senão a atual; destino = turma atual. Ordenado pela decisão da turma de origem, da mais recente. | Uma linha por matrícula com ocorrência de reprogramação. Origem = turma original, senão a atual; destino = turma atual. Ordenado pela decisão da turma de origem, da mais recente. Período pela data da matrícula. | 210 |
| ESG_Vendas_Canal_Tipo | CLICKUP-12776 (US-56): vendas ganhas por canal/assistida × PF/PJ. Matrículas = quantidade; vagas = soma de Quantidade de vagas; receita = Amount. Assistida no site = E-commerce, 1 Opp. Período: fechamento. | Vendas ganhas por canal e venda assistida × PF/PJ. Matrículas = quantidade; vagas = soma de Quantidade de vagas; receita = Valor. Assistida no site = E-commerce, 1 Oportunidade. Período pela data de fechamento. | 210 |
| ESG_Vendas_PJ_A_Receber | CLICKUP-12778 (US-58): PJ ganhas com valor em aberto > 0 (Ganho, pagamento não Pago/Estornado). Não é saldo contábil. Por empresa, ordem: valor em aberto. Período: fechamento, sem limite. | Empresas (PJ) ganhas com valor em aberto maior que zero (Ganho, pagamento não Pago nem Estornado). Não é saldo contábil. Por empresa, ordem: valor em aberto. Período pela data de fechamento, sem limite. | 202 |
| ESG_Academy_Turmas_Masterclass | CLICKUP-12774/12779/12775 — quórum das turmas, turmas não confirmadas (indicadores e detalhe) e resultado por Masterclass. Período mapeado por componente: início da turma, data de fechamento da Oportunidade e data de início da campanha. | Quórum das turmas abertas, turmas não confirmadas e resultado por Masterclass. Período: início da turma no quórum; início da turma também nas turmas não confirmadas; data da matrícula em reprogramações, devoluções, transferidas e no detalhe; início da campanha. | 237 |
| ESG_Academy_Captacao_Atendimento | CLICKUP-12772 (US-52) e 12781 (US-61): captação (Leads × SQL por origem) e atendimento dos SQLs (1º contato, redistribuições por prazo, conversão por vendedor). Filtro Período na data de cada relatório. | Captação (Leads × SQL por origem) e atendimento dos SQLs (tempo até o 1º contato, redistribuições por prazo e conversão por vendedor). Filtro Período: data de cada relatório. | 174 |
| ESG_Academy_Vendas_Descontos | CLICKUP-12776 (US-56), 12777 (US-57), 12778 (US-58) e 12780 (US-60): vendas por canal, descontos por alçada, PJ a receber, receita por curso e motivos de perda/desqualificação. Filtro Período na data de cada relatório. | Vendas por canal, descontos por alçada, empresas a receber, receita por curso e motivos de perda e desqualificação. Filtro Período: data de cada relatório. | 155 |
| ESG_Academy_Gargalos | CLICKUP-12773: onde o funil trava. Linha 1: 4 transições do Lead (origem, avançaram, taxa, dias médios em São Paulo). Linha 2: caminho direto. Período: criação do Lead (1–4) e da Oportunidade (direto). | Onde o funil trava: 4 passagens do Lead até o Ganho (quantos avançaram, taxa e dias médios) e o caminho da compra direta. Período: criação do Lead (1 a 4) e da Oportunidade (direto). | 182 |

Observação: no painel Turmas e Masterclass, o texto aprovado diz "data da matrícula em ... turmas não confirmadas". Isso vale para o detalhe (`ESG_Turmas_Nao_Confirmadas_Detalhe`); o indicador `ESG_Turmas_Nao_Confirmadas` filtra pelo início da turma. Mantido o texto aprovado pelo PO (no limite de 255); ajuste fica a critério do PO.

### 10.6 Deploy

| Id | Resultado |
|---|---|
| `0Afbe00000CMFr7CAH` | Recusado, nada aplicado: a coluna `Owner` não existe para a lista dinâmica de `ESG_Eventos_Jornada__r` |
| `0Afbe00000CMGNNCA5` | Aprovado, 41 componentes, `NoTestRun`, `--metadata-dir` com `Opportunity.object` reduzido aos 5 `<listViews>` |

Os aliases de proprietário foram testados por check-only (sem aplicar): `OwnerId`, `CORE.USERS.FULL_NAME`, `OWNER_NAME`, `OWNER.FULL_NAME`, `Owner.Name` e `OWNER.NAME` recusados; `OWNER.ALIAS` e `OWNER.LAST_NAME` aceitos. Ficou `OWNER.ALIAS` (coluna "Alias do proprietário"): a plataforma não oferece o nome completo do proprietário nessa lista.

### 10.7 Testes da IA

Filas `DeployRequest` e `ApexTestQueueItem` zeradas antes de cada deploy. Evidências em `docs/esg-academy-ux-1412/`.

| # | Cenário | Mecanismo | Resultado | Evidência |
|---|---|---|---|---|
| T1 | Orientação do Lead SQL | Retrieve `ESG_Lead` + headless no Lead DOC Patrícia (`00Qbe00000GrE5HEAV`), só leitura | Passou: prazo, Registrar 1º contato, Converter, aviso do botão e "Marcar como Status atual" visíveis | `T1-lead-sql-guidance.png`, `00-lead-path-desqualificado-botao.png` |
| T2 | Orientação da Oportunidade | Retrieve + headless em Bruno (Negociação), Renata (Reprogramação Pendente), Mariana (Ganho), Thiago (Perdido) | Passou: 4 textos novos; Negociação com o texto anterior e o parágrafo do desconto | `T2-opp-*.png` |
| T3 | Eventos no Lead | SOQL: 2 eventos do Lead Gabriela (`00Qbe00000GrEjZEAV`) + headless | Passou: lista com 2; "Exibir tudo" sem erro, 7 colunas, decrescente por Data da atribuição, "Vendedor anterior" = Omar Faruk no evento de redistribuição; sem "Novo". Na coluna lateral a lista aparece em blocos com as 3 primeiras colunas; as 7 aparecem em "Exibir tudo" | `T3-lead-eventos-jornada.png`, `T3-lead-eventos-ver-tudo.png` |
| T4 | Layout base intacto | Retrieve de `Lead-Lead Layout` antes e depois + headless Lead SOL (`00Qbe00000G7ccQEAR`) e SCO (`00Qbe00000Gd0wgEAB`) | Passou: idêntico; sem a lista ESG | `T4-lead-*.png` |
| T5 | Turma | Retrieve do layout + SOQL (3 Oportunidades na Turma `a0Dbe000006GbHtEAK`) + headless | Passou: 3 itens, 6 colunas, por nome crescente | `T5-*.png` |
| T6 | List views de equipe | Retrieve + headless | Passou: `Everything` + `<role>Diretoria_ESG</role>`; colunas e filtros iguais às originais; "Equipe: empresas a receber" mostra Verde Engenharia; "Equipe: matrículas a reprogramar" mostra Renata (ambas de outro dono); as 6 originais sem diferença | `T6-lv-equipe-*.png` |
| T7 | App | Retrieve antes e depois + headless | Passou: `profileActionOverrides` 38 → 38, `actionOverrides` 1 → 1, `formFactors` Small e Large; aba "Importação de leads" após Campanhas | `T7-app-esg-aba-importacao.png` |
| T8 | Descrições | Retrieve + grep `CLICKUP\|US-[0-9]\|__c\|$\|N[0-9]{2}` | Passou: 0 ocorrências em 30 descrições; painel Turmas com "data da matrícula"; os 4 relatórios dizem "Período pela data da matrícula"; diff só em `<description>` | seção 10.5 |
| T9 | Produtos único | Headless Opp Bruno (Negociação), Relacionado | Passou: "Produtos" 1 vez. `esg_lista_historico_aprovacao` presente no metadado da org; não aparece na tela porque nenhuma Oportunidade ESG tem histórico de aprovação | `T9-opp-relacionado-produtos-unico.png` |
| T10 | Regressão do Path de Lead | `LeadStatus`, `SOL_Lead`, `STE_Lead`, `SCO_Lead` (e `ESG_Turma`, `ESG_Turma_Registro`, `Opportunity-Opportunity Layout`) antes e depois | Passou: zero diferença | — |
| T11 | DOC intacto | `LastModifiedDate`/`SystemModstamp` de 12 Leads, 12 Oportunidades e 7 Turmas "(Documentação)"/DOC antes e depois | Passou: nenhum alterado | — |

Sem RunLocalTests (sem Apex).

### 10.8 Roteiro de teste humano

| ID | Persona | Pré-condição | Passos | Esperado | Evidência |
|---|---|---|---|---|---|
| H1 | Vendedor ESG | Lead ESG em SQL | Abrir o Lead e ler a orientação da etapa Qualificado (SQL) | Prazo do 1º contato, ação Registrar 1º contato, botão Converter e aviso sobre "Marcar Status como concluído(a)" | Print |
| H2 | Vendedor ESG | Lead redistribuído | Abrir no computador e no celular | Lista "Eventos da Jornada ESG" com o vendedor anterior em "Exibir tudo"; no celular, só com a opção beta ativada (hoje desabilitada) | Prints |
| H3 | Diretoria ESG | Turma com matrículas | Turma > Relacionado > Oportunidades > Exibir tudo | Matrículas com Conta, Fase, Tipo de vaga, Vagas válidas e Situação do pagamento | Print |
| H4 | Diretoria ESG | Oportunidade de empresa ganha com valor em aberto, de outro dono | Oportunidades > seletor de listas > "ESG — Equipe: empresas a receber" | A Oportunidade aparece | Print |
| H5 | Vendedor ESG | — | Oportunidades > seletor de listas | Não vê as listas "Equipe"; vê as próprias | Print |
| H6 | Usuário com PS_Importacao_Leads | — | App ESG > Importação de leads | O importador abre | Print |
| H7 | Diretoria ESG | — | Abrir os 4 painéis ESG Academy e 2 relatórios | Descrições em linguagem de negócio, sem códigos | Print |
| H8 | Vendedor ESG | Oportunidade em Negociação | Coluna direita > Relacionado | "Produtos" uma vez | Print |

### 10.9 Rollback

- Redeploy do baseline (retrieve de 14/12 antes da edição): PathAssistant `ESG_Lead` e `ESG_Opportunity`, FlexiPage `Lead_ESG` e `Opportunity_ESG`, app `ESG`, 4 painéis e 26 relatórios (as versões anteriores estão no commit pai deste).
- Remover as 5 list views de equipe (destructive change de `ListView`).
- Layout da Turma: redeploy sem o bloco `<relatedLists>` de `Opportunity.ESG_Turma__c`.
