# Validação — ESG Academy R1: captação e atendimento

Cards: CLICKUP-12772 (US-52 Funil por jornada de entrada) e CLICKUP-12781 (US-61 Atendimento dos SQLs).
Org: ArnoneDev (00Dbe000004grIXEAY). Branch `feature/CLICKUP-12772-esg-r1-captacao-atendimento`, base L4 `3b73640`.

## 1. Componentes (manifest/package-ESG-R1.xml)

| Tipo | API name | Label | Report type / agrupamento | Período |
|---|---|---|---|---|
| Report | `Gerencial_ESG/ESG_Funil_Origem` | ESG — Leads × SQL por origem | `LeadList`, por `LEAD_SOURCE` | `CREATED_DATE` |
| Report | `Gerencial_ESG/ESG_Atendimento_Tempo_Primeiro_Contato` | ESG — Tempo do 1º contato por vendedor | `LeadList`, por `ESG_Vendedor_Primeiro_Contato__c` | `ESG_Data_Primeiro_Contato__c` |
| Report | `Gerencial_ESG/ESG_Atendimento_Redistribuicoes_Vendedor` | ESG — SQLs redistribuídos por vendedor | `ESG_Evento_Jornada__c` with Lead, por dono do ciclo | `ESG_Prazo__c` |
| Report | `Gerencial_ESG/ESG_Atendimento_Conversao_Vendedor` | ESG — Conversão de SQL por vendedor | `LeadList`, por `OWNER` | `ESG_Data_SQL__c` |
| Dashboard | `Gerencial_ESG/ESG_Academy_Captacao_Atendimento` | ESG Academy — Captação e Atendimento | `SpecifiedUser`, running user `l.leme@grupoarnone.com` (premissa da dev; produção com o PO) | Filtro "Período" |

- Todos os relatórios têm o filtro travado de RT `Lead.ESG` e `timeFrameFilter` explícito (padrão: ano fiscal corrente e anterior, `INTERVAL_PREVCURFY`, decisão do PO em 13/12/2026).
- No relatório 3, o RT é filtrado pelo Lead do ciclo (`FK_LEAD_RECORDTYPE`).
- Filtro "Período" do painel: `THIS_MONTH`, `LAST_MONTH`, `LAST_N_DAYS:90`, `THIS_FISCAL_YEAR`. Cada componente aponta a data do seu relatório: criação, 1º contato, prazo do ciclo e entrada em SQL.
- Os 4 componentes do painel:

| Componente | Relatório | Valores |
|---|---|---|
| Colunas | (1) | Captados e SQL por origem |
| Barra horizontal | (2) | Média de horas, ordem crescente |
| Barra horizontal | (3) | SQLs perdidos, ordem decrescente |
| Barra horizontal | (4) | Taxa de conversão, ordem decrescente |

  Todos com `autoselectColumnsFromReport=false`, `groupingColumn` e `chartSummary` explícitos.

### Deploys
| Deploy | Conteúdo |
|---|---|
| 0Afbe00000CLVptCAH | Dry-run aprovado |
| 0Afbe00000CLVrVCAX | Deploy inicial |
| 0Afbe00000CLVzZCAX | Correção: fórmulas de resumo no nível do agrupamento (no total geral elas não alimentam gráfico nem painel) |
| 0Afbe00000CLW9FCAX | Correção: fórmula de linha "Convertido" |

Todos com `NoTestRun` e o gate de fila (`DeployRequest` e `ApexTestQueueItem`) antes de cada um.

## 2. Ajustes técnicos em relação ao handoff
1. **Fórmula de linha "SQL" (relatório 1).** O relatório não aceita checkbox em fórmula de linha ("Source field Reached SQL is invalid or not supported").
   - Usei `IF(ISBLANK(Lead.ESG_Data_SQL__c), 0, 1)`.
   - É equivalente, porque `ESG_Passou_SQL__c` é, por definição, `NOT(ISBLANK(ESG_Data_SQL__c))`.
2. **Fórmula de linha "Convertido" (relatório 4).** `CONVERTED` também é recusado em fórmula de linha.
   - `ISBLANK` sobre `ESG_Dias_SQL_Ate_Conversao__c` dá 0 para o convertido. Testei pela REST: o número em branco vira zero na fórmula do relatório.
   - Usei `IF(ISPICKVAL(STATUS, "Convertido"), 1, 0)`, validado pela REST. "Convertido" é o único status de conversão do processo ESG; se outro for criado, a fórmula precisa ser atualizada.
3. **"Captados", "SQL" e "Convertidos" são fórmulas de resumo no nível do agrupamento** (`RowCount` e `:SUM`), para alimentar gráfico e painel.
   - O total geral continua nas colunas padrão (contagem de registros e soma da fórmula de linha).
   - "Taxa SQL" e "Taxa de conversão" usam `downGroupingContext` = `LEAD_SOURCE` e `OWNER`, como pedido.
4. **Filtros editáveis de origem e curso no relatório 1 não foram criados como itens de filtro.**
   - Um filtro editável precisa de valor, e "≠ vazio" excluiria Leads sem origem ou sem curso, mudando os Captados.
   - O usuário filtra pela tela (Filtros > Adicionar filtro).
   - Nos relatórios 2, 3 e 4 o filtro de curso existe como "≠ vazio", destravado, porque SQL sempre tem curso (VR da L1).
5. **Relatório 3 usa o report type "Customer Journey Events (ESG) with Lead"**, que existe na org. Por isso tem o filtro de curso e não há limitação.
6. **Nome do relatório 2.** "ESG — Tempo até o 1º contato por vendedor" tem 41 caracteres (o limite é 40). Ficou "ESG — Tempo do 1º contato por vendedor".
7. **Campos que a org acrescenta sozinha** (`<language>` nos relatórios e `<owner>` no painel) não foram versionados.

## 3. Testes executados pela IA

Preparação: PSAs temporárias do usuário do CLI, criadas e removidas pelo Id:
- 0Pabe00000Js9zRCAR (`PS_ESG_Comercial`);
- 0Pabe00000Js9zSCAR (`PS_Cargo_Gestor`).

Não havia atribuição anterior; a contagem final é 0.

Todas as asserções numéricas rodam o relatório salvo pela Analytics REST com um filtro temporário (`LAST_NAME`, ou `FK_NAME` no relatório 3, começando com `ZR1_`). Cada relatório também rodou sem o filtro extra: `allData = true` e nenhum erro.

| # | Cenário | Esperado | Obtido | Resultado |
|---|---|---|---|---|
| 1 | CA01 US-52: 10 Leads Masterclass, 4 em SQL | 10 / 4 / 40% | Masterclass: Captados 10, SQL 4, Taxa 40,0% | Passou |
| 2 | Converter 1 dos 4 SQLs (ZR1_MC04) | continua 10 / 4 | 10 / 4 depois da conversão às 04:16:57 | Passou |
| 3 | CA02: 2 Leads RT SOL | não aparecem | total 14 = 10 + 3 + 1 (os 2 SOL fora) | Passou |
| 4 | 3 Leads Landing page, 0 SQL | grupo 3 / 0 | "Landing page de curso": 3 / 0 / 0,0% | Passou |
| 5 | 1º contato em 2 SQLs | média por quem contatou = SOQL | Diego: média 4,5 h, 2 contatos; SOQL `AVG` = 4.5 | Passou (ver nota) |
| 6 | CA01 US-61: SQL com prazo vencido | 1 para quem perdeu, não para o novo dono | Diego: 1. O Lead está com a fila (Contingência). Prazo 04:17:47, execução 04:19:00 | Passou |
| 7 | CA02 US-61: SQL atendido no prazo | não aparece no relatório 3 | MC01 e MC02 (Atendido) fora; só o ciclo vencido conta | Passou |
| 8 | Conversão por vendedor | Diego: SQLs 4, convertidos 1 | Diego: 4 / 1 / 25,0%. Fila: 1 / 0. SOQL: Diego 3 + 1 convertido | Passou |
| 9 | Painel pela REST, refresh e cada filtro | `DATA` sem `errorCode` | 4 componentes `DATA`, `errorCode` nulo, sem filtro e nas 4 opções. "Mês passado" recalcula para 0 grupos; running user Luiz Leme | Passou |
| 10 | Smoke visual no navegador | barras desenham | **Pendente para o humano** (H1/H2), não aprovado por API | Pendente |

Nota do cenário 5:
- O 1º contato foi simulado como admin, gravando o que a ação da L4 grava: data, vendedor, ciclo Atendido e Task concluída.
- A atribuição foi recuada 3 h e 6 h para ter médias não triviais.
- A tela `ESG_Registrar_Primeiro_Contato` não roda pelo CLI; o uso dela fica no roteiro humano da L4 (H1).

### Massa criada e apagada
**Leads (16):**
- ESG Masterclass ZR1_MC01–10: 00Qbe00000GqUnB…UnK.
- ESG Landing page ZR1_LP1–3: 00Qbe00000GqUnL…UnN.
- ESG Website ZR1_WS1: 00Qbe00000GqUnOEAV.
- SOL ZR1_SOL1–2: 00Qbe00000GqUnPEAV e 00Qbe00000GqUnQEAV.

**Demais registros:**
- Conta 001be00000iY9dpAAC.
- Opp 006be00000IlvRvAAJ.
- Contato 003be00000hrKdkAAE.
- 5 ciclos `ESG_Evento_Jornada__c` e 4 Tasks (2 do 1º contato e 2 da distribuição SOL).

Conferência final por SOQL: 0 Leads, 0 Contas, 0 Opps, 0 Contatos e 0 ciclos com `ZR1_`.

### Regressão nominal
| Item | Antes | Depois |
|---|---|---|
| `Dashboard` com `Type='LoggedInUser'` | 5 | 5 |
| 13 relatórios `Arnone_Comercial/SOL_*` (LastModifiedDate) | — | idênticos |
| `SOL_Funil_Comercial` (LastModifiedDate) | 2026-09-08T02:00:10Z | 2026-09-08T02:00:10Z |
| Schedulers SOL | — | 4 em `WAITING` |
| Folder shares de `Gerencial_ESG` e `Operacional_ESG` (retrieve) | — | idênticos |

## 4. Roteiro de teste humano

| ID | Persona e acesso | Pré-condição | Passos | Resultado esperado | Evidência |
|---|---|---|---|---|---|
| H1 | Diretoria ESG (na UAT; na dev, admin) | massa de homologação | Abrir app ESG > Painéis > "ESG Academy — Captação e Atendimento" no desktop | 4 componentes desenham; números batem com os relatórios | print |
| H2 | Diretoria ESG | idem | Abrir o mesmo painel no app Salesforce do celular | componentes legíveis, filtro Período funciona | print do celular |
| H3 | Diretoria ESG | idem | Trocar o Período para "Mês passado" | todos os componentes recalculam | print |
| H4 | Vendedor ESG (Diego, por "Login As" na dev) | — | Procurar a pasta Gerencial ESG em Relatórios e Painéis | a pasta não aparece | print |
| H5 | Diretoria ESG | idem | Abrir "ESG — Leads × SQL por origem" e exportar em XLSX | arquivo com as colunas de detalhe | arquivo |
| H6 | Diretoria ESG | um SQL redistribuído | Abrir o ranking de redistribuições | o vendedor que perdeu o SQL aparece, não o atual | print |

## 5. Riscos e limitações
- **Running user `l.leme` é premissa da dev.** Em produção, a escolha está com o PO. O painel mostra os dados que o running user enxerga, para qualquer pessoa com acesso à pasta.
- **Converte só o status "Convertido".** A fórmula do relatório 4 depende desse status; outro status de conversão exige ajuste.
- **Origem é editável.** `LeadSource` é tratado como origem inicial (N26) e não há trava de imutabilidade, por decisão do handoff.
- **Achado da L4, reproduzido aqui (fora do escopo da R1).** Uma Conta criada 1,5 min antes pelo mesmo usuário e escolhida na conversão virou Pessoa Física e teve o nome trocado para o da pessoa (heurística de 2 min do `ESG_Lead_Conversao_Ajustes`). Precisa de decisão do arquiteto.

## 6. Rollback
Destructive changes dos 5 componentes, deployados com `--post-destructive-changes` e `NoTestRun`:

```xml
<Package xmlns="http://soap.sforce.com/2006/04/metadata">
    <types><members>Gerencial_ESG/ESG_Academy_Captacao_Atendimento</members><name>Dashboard</name></types>
    <types>
        <members>Gerencial_ESG/ESG_Atendimento_Conversao_Vendedor</members>
        <members>Gerencial_ESG/ESG_Atendimento_Redistribuicoes_Vendedor</members>
        <members>Gerencial_ESG/ESG_Atendimento_Tempo_Primeiro_Contato</members>
        <members>Gerencial_ESG/ESG_Funil_Origem</members>
        <name>Report</name>
    </types>
    <version>67.0</version>
</Package>
```

O painel sai antes dos relatórios, ou no mesmo deploy, porque depende deles. Nada mais foi alterado: nenhum campo, flow, PS, app, pasta ou compartilhamento.
