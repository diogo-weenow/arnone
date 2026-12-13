# Pacote de validação — ESG R4 (CLICKUP-12773, US-53): onde o funil trava

Branch `feature/CLICKUP-12773-esg-r4-gargalos`, sobre o merge `fc4ccb4` (T3 na R4). Org `ArnoneDev` (00Dbe000004grIXEAY), já confirmada. Nada foi feito em UAT ou produção. Não houve push nem PR.

## 1. Merge e contagens

- Base `fc4ccb4`: merge da T3 (CLICKUP-12761) sobre a L4 (CLICKUP-12725), que já trazia O3, O4 e O5.
- `PS_ESG_Comercial`, contagem de `fieldPermissions`:

  | Onde | Antes | Depois |
  |---|---|---|
  | Repositório | 89 | 90 |
  | Org | 103 | 104 |

  Nos dois casos entra só a linha `Lead.ESG_Data_Conversao__c` (leitura sim, edição não).
- No deploy, o PS foi recuperado da org na hora (`a1/ps-org-antes`) e recebeu só essa linha. O retrieve depois do deploy mostrou que essa é a única diferença. As linhas das fatias paralelas R1, R3 e T5 foram preservadas.

## 2. Contradição com o handoff: DATEVALUE usa o fuso do usuário, não GMT

O handoff partia do tipsheet oficial: "DATEVALUE de Date/Time converte em GMT; o dia de São Paulo é `DATEVALUE(x - 3/24)`".

A prova na ArnoneDev contradiz isso. O teste usou `Formula.recalculateFormulas` em memória, com `CreatedDate` fixado e o usuário em America/Sao_Paulo. O script e o log estão em `scratchpad/r4/prova.apex` e `prova.log`.

| Caso | Instantes | Resultado | GMT daria | Fuso local daria |
|---|---|---|---|---|
| 1 | Criado 20:30 BRT, SQL 22:00 BRT, mesmo dia | 0 | 1 | 0 |
| 3 | 21:30 e 23:30 BRT, dia 10 | 0 | 0 | 0 |
| 5a | Opp criada 22:00 BRT do dia 10, matrícula 10/03 | 0 | −1 | 0 |
| 5b | Opp criada 22:00 BRT do dia 10, matrícula 11/03 | 1 | 0 | 1 |
| 5c | Opp criada 22:00 BRT do dia 10, matrícula 18/03 | 8 | 7 | 8 |

Conclusão: as fórmulas já usam o dia de São Paulo, desde que o leitor esteja em São Paulo. A coordenação revisou o escopo A3 assim:

- `ESG_Dias_Ate_SQL__c` e `ESG_Dias_Ate_Matricula__c` ficam **inalteradas**. Aplicar o −3/24 causaria deslocamento duplo.
- Só `ESG_Dias_SQL_Ate_Conversao__c` muda, para trocar a base `ConvertedDate`, que é Date e não tem hora, pelo marco novo.

Nas fontes oficiais:

- A página de ajuda de DATEVALUE diz que vale o fuso do usuário, exceto em list views, relatórios e related lists, que usariam UTC.
- **Medido no E2E:** os relatórios desta entrega calculam no fuso de São Paulo. As linhas do relatório mostraram L3 com −1 e 1, iguais ao SOQL, enquanto UTC daria 0 e 0. A ressalva da ajuda não se confirmou aqui, mas fica como risco (seção 9).
- O fuso de `$Flow.CurrentDate` não é documentado. O marco usa `$Flow.CurrentDateTime`, que é um instante absoluto e por isso não depende de fuso.

## 3. O que foi feito

**Parte A** (deploy `0Afbe00000CLVxxCAH`, 6/6 componentes, 68/68 testes RunSpecifiedTests, 0 falhas):

- **Campo `Lead.ESG_Data_Conversao__c`** (novo, Date/Time, "Data da conversão"):
  - descrição e ajuda preenchidas, mais a tradução en_US;
  - sem histórico;
  - somente leitura no PS.
- **`Lead.ESG_Dias_SQL_Ate_Conversao__c`**: fórmula trocada.
  - Antes: `IF(OR(NOT(IsConverted), ISBLANK(ESG_Data_SQL__c)), NULL, ConvertedDate - DATEVALUE(ESG_Data_SQL__c))`
  - Depois: `IF(OR(ISBLANK(ESG_Data_Conversao__c), ISBLANK(ESG_Data_SQL__c)), NULL, DATEVALUE(ESG_Data_Conversao__c) - DATEVALUE(ESG_Data_SQL__c))`
- **Flow `ESG_Lead_BeforeSave_Marcos` v3** (Active, trigger order 1000):
  - decisão nova `Decidir_Marco_Conversao`: se `IsConverted` e o marco estiver vazio, segue para `Gravar_Data_Conversao`, que grava `$Flow.CurrentDateTime`;
  - as decisões existentes não mudaram.
- **`PS_ESG_Comercial`**: +1 `fieldPermissions`.
- **`ESGDuracaoFusoTest`**, 5 métodos, todos rodando como usuário America/Sao_Paulo e com instantes fixos:
  - C01/C02/C03 e C01b: das 00:00 às 03:00 BRT, protege contra deslocamento duplo;
  - C04 e C04b: 10:00 e 22:00 BRT = 0;
  - C05 e C05b;
  - C06/C07: conversão real; o marco não é regravado; outra BU fica vazia.

**Parte B**: 6 relatórios e 1 painel na pasta `Gerencial_ESG`, sem mexer na pasta.

| Deploy | Id |
|---|---|
| Dry-run final | `0Afbe00000CLWdtCAH` |
| Primeiro real | `0Afbe00000CLWIvCAP` |
| Real com a correção da média | `0Afbe00000CLVYACA5` |

Relatórios: formato Summary, agrupados pelo tipo de registro, período `CREATED_DATE` no ano fiscal corrente e anterior (`INTERVAL_PREVCURFY`, decisão do PO em 13/12/2026).

| Relatório | Tipo | Filtros fixos | "Avançou" (linha) |
|---|---|---|---|
| ESG_Gargalo_1_Lead_SQL | Leads | RT ESG | `IF(ISBLANK(ESG_Data_SQL__c),0,1)` (= `ESG_Passou_SQL__c`) |
| ESG_Gargalo_2_SQL_Oportunidade | Leads com Oportunidades convertidas | RT ESG, Passou SQL | `IF(ISBLANK(CONVERTED_DATE),0,1)` |
| ESG_Gargalo_3_Oportunidade_Matricula | idem | RT ESG, Convertido | `IF(ISBLANK(ESG_Data_Matricula__c),0,1)` |
| ESG_Gargalo_4_Matricula_Ganha | idem | RT ESG, Convertido, matrícula preenchida | `IF(TEXT(STAGE_NAME)="Ganho",1,0)` |
| ESG_Gargalo_Direto_Matricula | Oportunidades | RT ESG, `ESG_Originada_Lead__c` = falso | matrícula preenchida |
| ESG_Gargalo_Direto_Ganha | Oportunidades | idem + matrícula preenchida | etapa Ganho |

Resumos:

- **Origem:** `RowCount`.
- **Avançaram:** `AVANCOU:SUM`.
- **Taxa:** `AVANCOU:SUM / RowCount`.
- **Tempo médio:** `duração:SUM / TEMTEMPO:SUM`.

Painel `ESG Academy — Gargalos`:

- tipo SpecifiedUser, executado como Luiz Leme (l.leme, America/Sao_Paulo);
- 6 FlexTables: a linha 1 tem as 4 transições e a linha 2 o caminho direto;
- filtro "Período" sobre a data de criação: este mês, mês passado, últimos 90 dias e este ano fiscal.

## 4. Desvios do handoff (com motivo)

1. **Filtro de entrada do flow.** Ganhou o ramo OR `AND(IsConverted, ISBLANK(ESG_Data_Conversao__c))`. Sem ele, o Lead convertido não entra no flow e o marco nunca seria gravado. As decisões existentes ficaram iguais.
2. **Parte A por `--metadata-dir`.** O `.object` foi reduzido ao filho e o PS veio da org. Segue a armadilha do CLAUDE.md sobre filhos de objeto e PS compartilhado.
3. **Fórmulas de linha não aceitam campo booleano.** A plataforma recusou `Passou_SQL`, `CONVERTED` e `WON` com "Source field … is invalid or not supported". Ficou assim:
   - transição 1: `ESG_Data_SQL__c` preenchido, que é a definição da fórmula `ESG_Passou_SQL__c`;
   - transição 2: tipo "Leads com Oportunidades convertidas", com `CONVERTED_DATE` preenchido;
   - Ganha: etapa "Ganho", a única etapa com `IsWon` ativa na org (consultado em `OpportunityStage`).
4. **Tempo médio com denominador próprio.** No E2E, a média do relatório (`:AVG`) contou duração vazia como zero: deu 0,33 em vez de 0,5. Foi trocada por soma ÷ contagem de linhas com duração, usando uma segunda fórmula de linha `TEMTEMPO`.
5. **Curso e origem** ficam como colunas para agrupar ou filtrar no próprio relatório, não como critérios travados.
6. **Títulos** reduzidos para caber no limite de 40 caracteres do nome de relatório.
7. **E2E.** O usuário do CLI não tem o tipo ESG como padrão de Oportunidade. Por isso a conversão foi feita com `setOpportunityId` numa Oportunidade ESG criada antes. A massa também nasceu com `ESG_Distribuicao__c = Preservado`, para não acionar o rodízio real de vendedores.

## 5. `OpportunityLead` traz Leads não convertidos?

Sim. O tipo de relatório "Leads com Oportunidades convertidas" retorna também Leads não convertidos (consulta em `ol-query2.out`). Por isso as transições 3 e 4 filtram Convertido = verdadeiro. A transição 2 usa esse comportamento a seu favor: o denominador são todos os SQL.

## 6. Testes executados pela IA

| Cenário | Mecanismo | Resultado |
|---|---|---|
| C01–C07 | `ESGDuracaoFusoTest` no deploy A e no run `707be00000iCxwD` (5/5) | passou |
| Regressão L1/L3/L4/O4/T3 | deploy A RunSpecifiedTests (68/68) | passou |
| CA01: 4→3→2→1→1 | Analytics REST com prefixo `ZR4_` | 4/3 (75,0%), 3/2 (66,7%), 2/1 (50,0%), 1/1 (100,0%), passou |
| Médias × SOQL | SOQL como usuário SP comparado com o relatório | T1: (0 + −1 + 0)/3 = −0,3; T2: (1 + 0)/2 = 0,5; T3 e T4: 0,0; iguais, passou |
| Fuso do relatório | L3 com SQL às 22:00 BRT de 12/12 e conversão à 01:29 BRT de 13/12 | linha do relatório: −1 e 1 (São Paulo; UTC daria 0 e 0), passou |
| PJ com 5 vagas conta 1 | O4 com 5 vagas (turma com `Vagas_Validas` = 6) | contou 1 nas transições 3 e 4, passou |
| CA02: compra direta | D1 PF direta Ganha | fora de 1–4 (contagens acima) e presente nos relatórios diretos, passou |
| Outra BU fora | Lead ADV `ZR4_L5` | T1 contou 4 de 5 `ZR4_`, passou |
| Sem filtro de prefixo | Analytics REST | T1 5/3, T2 3/2, T3 2/1, T4 1/1, Direto 31/20 e 20/5, sem erro, passou |
| Painel | REST refresh sem filtro e com cada um dos 4 filtros | 6 componentes `DATA`, nenhum `errorCode`; T2 = 0,5 rodando como l.leme, passou |
| Smoke visual | navegador | **pendente para o humano (H1, H2)** |

Detalhes da massa:

- Turma própria criada na hora, com início em +10 dias. Foi confirmada com 6 vagas válidas, acima do quórum de 4.
- O aceite PJ foi anexado em Arquivos da Oportunidade.

Limpeza, toda por Id:

- 3 Oportunidades;
- 1 documento;
- 1 turma;
- 3 contatos;
- 3 contas;
- 5 Leads.

A recontagem deu 0 em todos, e 0 também por nome `ZR4_`.

PSAs:

- O usuário do CLI tinha `PS_Cargo_Gestor` (`0Pabe00000JsFbpCAF`) e `PS_ESG_Comercial` (`0Pabe00000JsF5aCAF`), criadas por outra sessão às 04:25Z.
- A IA conferiu as duas antes de cada passo, as reutilizou e **não criou nem removeu nenhuma**.

Regressão nominal depois do deploy:

- dashboards `LoggedInUser` = 5;
- os 4 schedulers SOL em `WAITING`;
- shares das pastas `Gerencial_ESG` iguais (2 e 2, diff vazio);
- `SOL_Tempo_Medio_*` com o mesmo `LastModifiedDate`;
- PS com +1 linha.

Cobertura de flow da org:

- antes: 126 ativos, 93 cobertos (73,8%);
- depois: 126 ativos, 92 cobertos (73,0%).
- A queda de 1 é a versão nova `ESG_Lead_BeforeSave_Marcos` v3 (`301be00000iY9ltAAC`), que ainda não tem linha em `FlowTestCoverage`.
- A v3 é exercitada pelos testes: C06 converte e grava o marco, e passou no deploy A e no run `707be00000iCxwD`. Mesmo assim, a org não gravou nenhuma linha de `FlowTestCoverage` desde 04:14:54Z (último registro, de qualquer flow).
- **Pendência:** remedir depois da próxima execução de testes da org. Se continuar sem registro, investigar a coleta de cobertura de flow (fora do escopo desta fatia).

## 7. Roteiro de teste humano

| ID | Persona e acesso | Pré-condição | Passos | Resultado esperado | Evidência |
|---|---|---|---|---|---|
| H1 | Diretoria ESG | Massa de homologação de Lead até Ganha | App Instituto Global ESG › Painéis › "ESG Academy — Gargalos" no computador | 4 transições em ordem na linha de cima (origem, avançaram, taxa, tempo médio) e caminho direto embaixo | print |
| H2 | Diretoria ESG | idem | Abrir o mesmo painel no app Salesforce do celular | Tabelas legíveis, sem corte de colunas | print |
| H3 | Vendedor ESG | Interessado virou SQL e foi convertido no mesmo dia, depois das 21h | Relatórios › pasta "Gerencial Instituto Global ESG" › "ESG — Gargalo 2: SQL → Oportunidade" › achar a linha do interessado (o Lead convertido não abre como registro no Lightning e o campo novo não está na página) | "Data da conversão" preenchida e "Dias do SQL até a conversão" = 0 | print |
| H4 | Diretoria ESG | Uma compra direta (Oportunidade sem interessado) | Ver o painel antes e depois de ganhar a compra | Muda só a linha "Caminho direto"; as 4 transições não mudam | print |
| H5 | Vendedor ESG (Login As Diego) | — | Procurar a pasta "Gerencial Instituto Global ESG" em Relatórios | Não aparece | print |
| H6 | Diretoria ESG | — | Abrir uma transição › Exportar › XLSX | Arquivo com as linhas da coorte | arquivo |
| H7 | Diretoria ESG | — | Trocar o filtro "Período" do painel para cada uma das 4 opções | Números mudam sem mensagem de erro | print |

## 8. Pendências

- Smoke visual do painel no computador e no celular: H1 e H2.
- O usuário que executa o painel em produção: confirmar o fuso (ver risco 1).
- Cobertura de flow da v3 sem registro na org (seção 6); remedir.

## 9. Riscos

1. **O resultado depende do fuso de quem lê.** As durações usam o fuso do usuário em contexto. Todos os 13 usuários ativos, incluindo l.leme, estão em America/Sao_Paulo. Na produção, confira o fuso do usuário que executa o painel e de quem abre os relatórios. Um usuário em outro fuso verá dias deslocados perto da meia-noite.
2. **A ressalva da ajuda sobre relatórios em UTC** não se confirmou na medição. Se a Salesforce mudar o comportamento, as médias perto da meia-noite mudam.
3. **Sem backfill.** Leads convertidos antes da R4 ficam com `ESG_Data_Conversao__c` e `ESG_Dias_SQL_Ate_Conversao__c` vazios. Efeitos:
   - eles contam na taxa da transição 2, via `CONVERTED_DATE`, mas não no tempo médio, que usa `TEMTEMPO`;
   - o relatório `ESG_Atendimento_Conversao_Vendedor` da R1 trata "convertido" como `ESG_Dias_SQL_Ate_Conversao__c` preenchido e vai **subcontar** esses Leads. Combine isso com a R1.
4. **Fuso de `$Flow.CurrentDate` não documentado.** Não é usado aqui.
5. **"Ganha" = etapa "Ganho".** Se outra etapa ganha for criada, atualize os relatórios 4 e Direto_Ganha.
6. **C07:** o teste não registra se a edição do Lead convertido foi aceita. O marco é verificado como inalterado nos dois casos.

## 10. Rollback

1. Restaurar a fórmula antiga de `ESG_Dias_SQL_Ate_Conversao__c` (seção 3).
2. Reativar a versão 2 do flow `ESG_Lead_BeforeSave_Marcos` (`301be00000iX9CrAAK`).
3. Remover a linha `Lead.ESG_Data_Conversao__c` do `PS_ESG_Comercial`, partindo da versão da org.
4. Excluir o campo `ESG_Data_Conversao__c` e a tradução.
5. Excluir os 6 relatórios e o painel por destructive changes, nunca a pasta.

## Fontes

- [DATEVALUE — Salesforce Help (Formula Operators and Functions)](https://help.salesforce.com/s/articleView?id=sf.customize_functions_datevalue.htm)
- [Using Date, Date/Time and Time Values in Formulas — tipsheet](https://resources.docs.salesforce.com/latest/latest/en-us/sfdc/pdf/formula_date_time_tipsheet.pdf)
- [LeadConvert Class — Apex Reference Guide](https://developer.salesforce.com/docs/atlas.en-us.apexref.meta/apexref/apex_dml_convertLead.htm)
- [Report — Metadata API Developer Guide](https://developer.salesforce.com/docs/atlas.en-us.api_meta.meta/api_meta/meta_report.htm)
- [Dashboard — Metadata API Developer Guide](https://developer.salesforce.com/docs/atlas.en-us.api_meta.meta/api_meta/meta_dashboard.htm)
- [Reports and Dashboards REST API Developer Guide](https://developer.salesforce.com/docs/atlas.en-us.api_analytics.meta/api_analytics/)
