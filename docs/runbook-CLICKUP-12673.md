# Runbook — CLICKUP-12673 — Entrada de leads do Driva por B.U

Entrada de leads do Driva por B.U, fila de espera e rodízio SOL depois do enriquecimento.
Pacote: `manifest/package-CLICKUP-12673.xml`.

O pacote tem Apex. Antes do deploy, desagende os 4 jobs SOL. Depois do deploy, reagende os 4 e confirme que estão em `WAITING`:

- SOL Distribuicao - Reprocessamento (`0 0 * * * ?`)
- SOL Cadencia - Motor de contato diario (`0 15 * * * ?`)
- SOL Prazo Total - Reatribuicao 30 dias uteis (`0 30 * * * ?`)
- SOL Duracao - Varredura de duracao por etapa (`0 45 * * * ?`)

**Pré-requisito para produção:** o `PS_STE_Comercial` sobe inteiro. Em produção ele tem permissões que o repositório não tem (edição em `Lead.STE_Escolaridade__c`, `STE_Id_RD__c`, `STE_Polo__c`, `STE_Turma__c`; flows `STE_Converter_Lead` e `STE_Enviar_WhatsApp`; `RunFlow`). Só promova para produção depois que o card de sincronização desse PS estiver mergeado; senão essas permissões são apagadas.

O pacote leva o `RecordType Lead.SOL`. Faça o deploy por `--metadata-dir`, com o `Lead.object` reduzido aos filhos (`fields`, `validationRules`, `recordTypes`). Veja as armadilhas no `CLAUDE.md`.

## (a) UAT, depois do deploy

1. Abra Setup › Object Manager › Lead › Fields › **B.U escolhida** (`BUEscolhida__c`) › Set Field-Level Security.
2. Deixe o perfil **System Administrator** com Visible marcado e Read-Only desmarcado, ou seja, leitura e edição.
3. Confira que **nenhum outro perfil** tem acesso ao campo. Desmarque Visible em todos os outros.
4. Rode a SOQL do item (c) e compare com o esperado.

## (b) Produção, depois do deploy

1. Abra Setup › Object Manager › Lead › Fields › **B.U escolhida** › **Definir segurança em nível de campo**.
2. Desmarque **Visível** em todos os perfis, **exceto System Administrator**.
3. No System Administrator, deixe Visível marcado e **Somente leitura desmarcado**.
4. Rode a SOQL do item (c).

## (c) Conferência da FLS

```sql
SELECT Parent.Name, Parent.Profile.Name, PermissionsRead, PermissionsEdit
FROM FieldPermissions
WHERE Field = 'Lead.BUEscolhida__c'
```

Resultado esperado:

| Origem | Read | Edit | Observação |
|---|---|---|---|
| Perfil System Administrator | true | true | Ajuste manual dos passos (a) e (b) |
| PS_ADV_Comercial, PS_SOL_Comercial, PS_STE_Comercial, PS_ESG_Comercial, PS_SCO_Comercial | true | false | Sobem com o pacote |
| PSG_SOL_Comercial, PSG_Diretor_Global | true | false | Agregados automaticamente dos PS |
| sfdc_slack, sfdc_a360_sfcrm_data_extract | true | false | Plataforma. Não mexer |

Nenhuma outra linha deve aparecer.

## (d) Driva: só ligue as listas depois do deploy em produção

Não ligue listas no Driva antes do deploy em produção.

### Convenção do nome da lista, para quem configura o Driva

O Driva envia só o **nome da lista** (`NomeLista_Driva__c`). Ele não envia o campo B.U. O Salesforce descobre a B.U pelo **início** do nome da lista. Maiúsculas, minúsculas, acentos e espaços nas pontas não fazem diferença.

| O nome da lista começa com | B.U | Fila |
|---|---|---|
| `Soluções` ou `Solucoes` | Soluções | Fila_Leads_SOL, aguardando enriquecimento |
| `Stech`, `S Tech` ou `S.Tech` | Stech | Fila_Leads_STE |
| `Advogados` | Advogados | Fila_Leads_ADV |
| `Scompany`, `S Company` ou `S.Company` | Scompany | Fila_Leads_SCO |
| `ESG` | ESG Academy | Fila_Leads_ESG |

Exemplos válidos: `Soluções - Indústria SP`, `S Company - Varejo RJ`, `ESG - Educação`.

Só o **início** do nome conta. `Lista Indústria Soluções` é **recusada**, porque a B.U está no meio. Lead com nome de lista fora da convenção é recusado com esta mensagem:

> O nome da lista do Driva precisa começar com a B.U: Soluções, Stech, Advogados, Scompany ou ESG (ex.: “Soluções - Indústria SP”).

Se o lead chegar com o campo B.U escolhida preenchido, esse valor prevalece sobre o nome da lista.

Os leads de Soluções ficam na Fila_Leads_SOL, sem vendedor, até o Coordenador SOL importar a planilha de enriquecimento no importador SOL (perfil SOL_Generico). Quando o CNPJ casa, o lead entra no rodízio, recebe vendedor e a Task "1ª Ligação".

## (e) Remover à mão, em produção, a regra de atribuição inativa `Teste driva`

Essa regra está fora do pacote. Abra Setup › Lead Assignment Rules › **Teste driva** e exclua a regra. Ela está inativa e atribui ao usuário de teste, quando `NomeLista_Driva__c = Teste_Driva_Weenow`.

## Rollback

1. `SOL_Distribuir_Lead`: volte o filtro para `{!$Record.RecordType.DeveloperName} = 'SOL'`.
2. Desative o flow `Lead_BeforeCreate_Driva_Entrada` e as VRs `Driva_Exige_BU_Escolhida` e `BU_Escolhida_Sem_Mapeamento`.
3. `Atribuicao_Leads`: remova as 5 primeiras entradas, as do critério `Lead.BUEscolhida__c`.
4. Devolva a `Pendente` os leads em `Aguardando_Enriquecimento`. O reprocessamento SOL então os distribui.
5. Remova a leitura de `Lead.BUEscolhida__c` dos 5 PS. Parta da versão da org.
