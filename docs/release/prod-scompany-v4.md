# RELEASE-PROD-SCOMPANY-V4: runbook de validação, deploy e pós-deploy

Org de produção: alias `ArnonePrd`, org `00Das00000FfJKhEAN` (https://grupoarnone.my.salesforce.com).
Worktree: `/Users/omarfaruk/Dev/Salesforce/arnone/.worktrees/release-prod-scompany-v4`, branch `release/prod-scompany-v4`.

| Pasta / arquivo | O que é |
|---|---|
| `release/prd-mdapi/` | Pacote mdapi reconciliado: o que sobe |
| `manifest/package-prod-scompany-v4.xml` | Cópia do `package.xml` do pacote |
| `release/prd-antes/` | Snapshot de produção de 17/12/2026 dos componentes que já existiam: base do rollback nível 2 |

> **Gate.** Nada é escrito em produção sem a frase `AUTORIZADO VALIDAR EM PRD` (validação) e, depois, a autorização do deploy.
> **Nunca** faça push na `production` nem abra PR para ela: o push dispara o `deploy-prod.yml` com o delta inteiro da uat.
> **Fix incorporada:** os 8 arquivos da `fix/sco-desconto-aprovado` (commit `3840d56`) já estão no pacote. São 240 componentes.

---

## 0. Antes de validar: pré-requisitos

1. **Arquivos da `fix/sco-desconto-aprovado`:** já incorporados (commit `3840d56`):
   - VR `Opportunity.SCO_Emissao_Exige_Desconto_Aprovado`;
   - `SCOProdutosDescontoTest`, `SCODistribuicaoLeadService` e `SCODistribuicaoLeadTest`;
   - relatórios `SCO_Leads_Status_Origem`, `SCO_Pipeline_Executivo` e `SCO_Pipeline_Produto`, agora com escopo amplo.
2. **Idioma do Omar em produção.** Tem de ser `en_US`. Os testes buscam `Profile.Name = 'Standard User'`.
3. **PSA do Omar** (deployer), para os testes rodarem com o usuário do deploy. Atribua `PS_SCO_Comercial` e `PS_Importacao_Leads`. Mantenha os PS SOL e ADV que já estão atribuídos.

   ```bash
   sf data create record -o ArnonePrd -s PermissionSetAssignment -v "AssigneeId=<Id do Omar> PermissionSetId=<Id PS_SCO_Comercial>"
   sf data create record -o ArnonePrd -s PermissionSetAssignment -v "AssigneeId=<Id do Omar> PermissionSetId=<Id PS_Importacao_Leads>"
   ```

4. **Desagende os 4 jobs SOL.** Em produção até a validação é bloqueada pelos jobs, com o erro "schedulable class has jobs pending".

   ```bash
   cat > /tmp/desagendar.apex <<'APEX'
   SOLDistribuicaoReprocessamentoScheduler.desagendar();
   SOLCadenciaMotorScheduler.desagendar();
   SOLPrazoTotalScheduler.desagendar();
   SOLDuracaoEtapaScheduler.desagendar();
   APEX
   sf apex run -o ArnonePrd -f /tmp/desagendar.apex
   sf data query -o ArnonePrd -q "SELECT CronJobDetail.Name, CronExpression, State FROM CronTrigger WHERE CronJobDetail.Name LIKE 'SOL%'"   # esperado: 0
   ```

## 1. Validação (check-only), só com `AUTORIZADO VALIDAR EM PRD`

```bash
cd /Users/omarfaruk/Dev/Salesforce/arnone/.worktrees/release-prod-scompany-v4 && sf project deploy validate --metadata-dir release/prd-mdapi --target-org ArnonePrd --test-level RunSpecifiedTests --tests AcessoPorBUAtividadeTest --tests AcessoPorBUTest --tests CnpjNormalizadoBackfillBatchTest --tests DrivaEntradaLeadTest --tests FlowsSemTesteCoberturaTest --tests ImportacaoLeadsBatchTest --tests ImportacaoLeadsControllerTest --tests ImportacaoLeadsDocumentoTest --tests SCOCadenciaFollowUpTest --tests SCOConcluirEmitirPropostaTest --tests SCOConcluirTarefasLeadTest --tests SCOConfirmacaoReuniaoTest --tests SCOConversaoLeadTest --tests SCODistribuicaoLeadTest --tests SCOEncerramentoOportunidadeTest --tests SCOEntradaLeadTest --tests SCOExecutivoResponsavelTest --tests SCOFunilLeadTest --tests SCOFunilOportunidadeTest --tests SCOMetadePrazoTest --tests SCONotificacaoEmailTest --tests SCONutricaoDesqualificacaoLeadTest --tests SCOOportunidadeFuturaTest --tests SCOPendenciasPropostaTest --tests SCOPrazoHorasUteisTest --tests SCOProdutosDescontoTest --tests SCOPropostaPausadaTest --tests SCORodizioServiceTest --tests SCOStatusAutomaticoLeadTest --tests SCOTarefasPrazoTest --tests SOLAcompanhamentoCalculoTest --tests SOLCadenciaContatoTest --tests SOLCadenciaMotorTest --tests SOLCancelamentoContatoEfetivadoTest --tests SOLConsolidarReuniaoTest --tests SOLContatoEfetivadoTest --tests SOLDistribuicaoCriadorTest --tests SOLDistribuicaoInvocableTest --tests SOLDistribuicaoReprocessamentoTest --tests SOLDistribuicaoServiceTest --tests SOLDuracaoEtapaTest --tests SOLEventoJornadaTest --tests SOLFechamentoTest --tests SOLNegocioPerdidoTest --tests SOLOptOutTest --tests SOLPrazoTotalTest --tests SOLProcuracaoAcompanhamentoTest --tests SOLProdutoBackfillBatchTest --tests SOLProdutoHelperTest --tests SOLReatribuicaoContatoInvocableTest --tests SOLReatribuicaoContatoServiceTest --tests SOLReuniaoComercialTest --tests SOLReuniaoFinalTest --tests SOLSolicitarCalculoTest --tests SOLTarefasRestritasTest --tests SOLValidacaoAvancoTest --tests SOL_ConverterLeadTest --tests SOL_FlowsSemInvocableTest --tests STE_BotAtualizarCampoTest --tests STE_BotConsultarCandidatoTest --tests STE_BotRegistrarCandidatoFaixaRegiaoTest --tests STE_BotRegistrarCandidatoQuenteTest --tests STE_BotRegistrarCandidatoTest --tests STE_BotRegistrarEtapaTest --tests STE_BusinessHoursCheckerTest --tests STE_ConverterLeadTest --tests STE_DesqualificarCategoriaATest --tests STE_NormalizarTelefoneTest --tests STE_ParametrosMensagemTest --tests STE_RoutingResolverTest --tests STE_TelefoneTest --wait 240 --verbose
```

São 71 classes:

- as 22 `SCO*Test`;
- as 7 do handoff;
- as 12 da validação `0AfN500000217azKAA` (Driva);
- todas as classes de teste locais que estão hoje em produção (`AcessoPorBU*`, `CnpjNormalizado*`, `Importacao*`, `SOL*`, `STE_*`). Elas substituem a lista da `0AfN5000001sv7BKAQ`, cujo relatório já expirou (InvalidDeployIdError).

Ficam fora as classes padrão de Communities/Site e o `ImportacaoLeadsTestFactory`, que não tem método de teste.

**Cobertura de flow:** produção tem `enableFlowDeployAsActiveEnabled`, que exige 75% dos flows ativos da org cobertos. A estimativa está no relatório da release: fica perto do limite. Se a validação falhar por cobertura, não suba os flows como Draft, porque os testes dependem deles ativos. O caminho é cobrir os 6 flows SCO de caminho agendado (lista abaixo) ou outros flows sem teste.

Na saída, confira:

- `Status: Succeeded`;
- 0 falhas de teste;
- a linha de cobertura de flow.

Anote o **Job ID** da validação.

Depois da validação, faça **sempre**, com sucesso ou falha:

1. reagende os 4 jobs (passo 3.1);
2. confira o estado das PSA do Omar.

**Validação feita em 17/12/2026:** `0AfN50000022V8DKAU`, status Succeeded.

| Item | Resultado |
|---|---|
| Componentes | 240 de 240 |
| Testes | 1330, com 0 falhas |
| Flows cobertos | 79 de 103 (76,7%) |
| Menor cobertura de Apex do pacote | `SCOExecutivoResponsavelInvocable`, 76,9% |

A primeira tentativa, `0AfN50000022V09KAE`, falhou antes dos testes: o `Opportunity.object` tinha `<fields>` duplicados do compact layout. A correção está no commit `3b09607`.

## 2. Deploy (quick deploy da validação), só com autorização do deploy

1. Repita o passo 0.4: desagende os 4 jobs.
2. Rode o quick deploy:

   ```bash
   sf project deploy quick --job-id <JobId da validação> --target-org ArnonePrd --wait 60
   ```

   Ele vale por 10 dias. Se der `INVALID_ID_FIELD` ou se a validação expirou, valide de novo.
3. Rode o passo 3 inteiro.

## 3. Pós-deploy

### 3.1 Jobs SOL de volta, em WAITING

```bash
cat > /tmp/agendar.apex <<'APEX'
SOLDistribuicaoReprocessamentoScheduler.agendar();
SOLCadenciaMotorScheduler.agendar();
SOLPrazoTotalScheduler.agendar();
SOLDuracaoEtapaScheduler.agendar();
APEX
sf apex run -o ArnonePrd -f /tmp/agendar.apex
sf data query -o ArnonePrd -q "SELECT CronJobDetail.Name, CronExpression, State FROM CronTrigger WHERE CronJobDetail.Name LIKE 'SOL%' ORDER BY CronExpression"
```

O resultado esperado são 4 linhas em `WAITING`:

| Cron | Job |
|---|---|
| `0 0 * * * ?` | Reprocessamento |
| `0 15 * * * ?` | Cadência |
| `0 30 * * * ?` | Prazo Total |
| `0 45 * * * ?` | Duração |

### 3.2 Flows ativos

São 40 flows: 39 `SCO_*` e mais o `Account_BeforeSave_Normalizar_CNPJ`. Os 2 flows de retomada do Lead ficam fora do pacote e não existem em produção.

```bash
sf data query -o ArnonePrd -q "SELECT ApiName, IsActive FROM FlowDefinitionView WHERE ApiName LIKE 'SCO_%' OR ApiName = 'Account_BeforeSave_Normalizar_CNPJ'"
```

O resultado esperado são 40 flows, todos com `IsActive = true`. Nenhum flow `SCO_Lead_Agendar_Retomada` ou `SCO_Lead_Criar_Tarefa_Retomada` pode aparecer.

### 3.3 Contagem de FLS

```bash
sf data query -o ArnonePrd -q "SELECT Parent.Name, COUNT(Id) n FROM FieldPermissions WHERE Parent.Name IN ('PS_SCO_Comercial','PS_Admin','PS_Cargo_Gestor','PS_SCO_Importar_Leads') GROUP BY Parent.Name"
```

| PS | Antes (17/12) | Esperado depois |
|---|---|---|
| PS_SCO_Comercial | 14 | 85 |
| PS_Admin | 30 | 30 |
| PS_Cargo_Gestor | 0 | 1 |
| PS_SCO_Importar_Leads | (não existia) | 0 |

Os PS de outras BUs não entram no pacote: `PS_SOL_Comercial`, `PS_STE_Comercial`, `PS_ADV_Comercial` e `PS_ESG_Comercial` ficam iguais. O `PSG_Diretor_Global` contém `PS_SCO_Comercial` e recalcula sozinho. Confirme que o `Status` dele volta a `Updated`.

### 3.4 Remetente (OrgWide no-reply): PENDENTE

Produção não tem Org-Wide Email Address com Purpose `DefaultNoreply`. Hoje só existem `candidatos@stech.org.br` e `salesforce@grupoarnone.com`, ambos `UserSelection`. O usuário decidiu subir sem ele.

O que isso quer dizer na prática:

- **Os e-mails não saem:**
  - alertas que rodam como Automated Process: `SCO_Oportunidade_Parada` (7 dias), `SCO_Oportunidade_Fim_Cadencia` (30 dias) e o alerta de metade do prazo;
  - avisos enviados pelo `SCONotificacaoEmailService` em contexto de sistema.

  O serviço registra o motivo "Sem Org-Wide Email Address Default No-Reply" e não envia.
- **O alerta de workflow sai:** `SCO_Alerta_Desconto_Rejeitado` usa `senderType CurrentUser` e sai com o usuário que rejeita.
- **Enquanto o endereço não existir, os e-mails ficam desligados.** Quando existir, cadastre-o em Setup > Organization-Wide Addresses com Purpose "Default No-Reply" e verifique-o. Não precisa de deploy.

### 3.5 Catálogo e produtos

Isso é dado, não metadado. Crie à mão ou por `sf data create record`:

1. Pricebook2 **"Catálogo S.Company"**, com `IsActive = true`. O flow `SCO_Oportunidade_Lista_Preco_Padrao` procura o catálogo pelo nome exato.
2. Product2 com `IsActive = true` e `Unidade__c = 'SCO'`, se o campo exigir:
   - `ProductCode = 'SCO-CONSULTORIA'`;
   - `ProductCode = 'SCO-PROJETOS'`;
   - `ProductCode = 'SCO-ECOA'`. O flow `SCO_Linha_Produto_Regras` identifica o ECOA por este código.
3. PricebookEntry com `UnitPrice = 0` e `IsActive = true` para os 3 produtos:
   - no **Standard Price Book** (`01sas000001ZWjhAAG`);
   - no **Catálogo S.Company**.

### 3.6 Natalia Carolina Gomes (Diretora, papel `Diretoria_SCO`, Standard User)

- **PSA:** `PS_SCO_Comercial`, `PS_Cargo_Gestor` e `PS_Importacao_Leads`.
- **Membro das filas:**
  - `SCO_Aprovacao_Desconto` (nova; o deploy cria a fila sem membros);
  - `Fila_Leads_SCO` (fila de contingência do rodízio; hoje está vazia).
- **Grupos de rodízio:** `SCO_Rodizio_BDR` e `SCO_Rodizio_Executivo` sobem **vazios** e ficam assim até haver BDR e Executivo. Enquanto estiverem vazios, o Lead inbound vai para a `Fila_Leads_SCO`, na regra de contingência, e a Diretora recebe o aviso. Isso depende do remetente (veja 3.4).

### 3.7 Fila_SCO

Tire o Joao Silva (inativo, `joao.silva.weenow@weenow.com.br`) da `Fila_SCO`. Hoje ele é o único membro: `005as000003QuzJAAS`.

### 3.8 Os 63 Leads SCO

Os 63 Leads estão em "Novo" e com o dono Luiz Leme. **Não rode script neles.** A Diretora vai distribuí-los à mão.

Com o RT agora no `Captacao_SCO`, o status "Novo" continua válido. Os flows SCO só agem quando o Lead é editado.

### 3.9 Importador

O `Perfil_Importacao.SCO_Generico` sobe **ativo**:

| Campo | Valor |
|---|---|
| Chave | CNPJ |
| `Modo_Dono__c` | `DISTRIBUICAO_SOL` |
| Coluna Origem | `LeadSource` |
| Permissão | `SCO_Importar_Leads` |

Quem pode usar: só a Diretora ou um admin. Nenhum BDR recebe `PS_SCO_Importar_Leads` por enquanto. A planilha tem de vir com a **Origem em valor API**: `Indicacao`, `Lista_Outbound`, `Evento_Webinar`, `Organico_Site`, `Pago`, `Parceiro`, `Carteira_Vendedor` ou `Formulário`.

### 3.10 Página por app × RT × perfil × Large/Small

Conte os overrides de cada app. Os números esperados vêm do pacote:

| App | Overrides antes | Overrides depois |
|---|---|---|
| Arnone | 27 | 35 |
| Arnone_Atendimento | 14 | 18 |
| ADV | 23 | 31 |
| SOL | 25 | 33 |
| standard__LightningSales | 5 | 13 |
| standard__LightningSalesConsole | 5 | 13 |
| SCO | 21 | 31 (+2 `actionOverrides` de Conta para `Account_SCO`) |

Combinações a abrir:

- RT `Lead.SCO` com `Lead_SCO`;
- RT `Opportunity.SCO` com `Opportunity_SCO`.

Em cada uma: perfil `Admin` e `Standard`, com `Large` (desktop) e `Small` (celular). No app SCO, a Conta abre `Account_SCO`.

```bash
sf project retrieve start -o ArnonePrd -m CustomApplication:SCO -m CustomApplication:Arnone --target-metadata-dir /tmp/apps-pos --unzip
```

Depois conte os `<profileActionOverrides>`. Faça também o smoke visual: um Lead SCO e uma Oportunidade SCO no desktop e no celular, como a Natalia.

### 3.11 Smoke "SMOKE PRD SCO"

Use o prefixo `SMOKE PRD SCO` no nome de todos os registros e **apague tudo no fim**.

| # | Cenário | Esperado |
|---|---|---|
| S1 | Lead SCO com origem `Formulário` | Sem BDR no grupo: vai para a `Fila_Leads_SCO` (contingência) e avisa a Diretora. O aviso depende do remetente (3.4) |
| S2 | Lead em "Reunião agendada" com data e Executivo | Status e tarefa de confirmação criados; Executivo vazio porque o rodízio está vazio |
| S3 | Reunião realizada, depois conversão | Oportunidade SCO em "Oportunidade"; CNPJ, BDR, Executivo e data da reunião copiados; Conta com `CNPJ_Normalizado__c` |
| S4 | Produto ECOA com desconto de 50% ou mais | Vai para aprovação pela fila `SCO_Aprovacao_Desconto`; emissão barrada sem desconto aprovado; recall barrado |
| S5 | Anexo em Lead STE e em Lead SOL | Salva normalmente; os triggers de arquivo não gravam nada fora da Oportunidade SCO |
| S6 | Conversão de Lead SOL | Converte como antes, sem campo SCO e sem regra SCO |
| S7 | Conta de outra BU com o mesmo CNPJ de uma Conta existente | Bloqueada pela `Conta_CNPJ_Unico` |
| S8 | Lead SCO desqualificado com motivo, lido pelo usuário Marketing | O usuário Marketing (PSG_Diretor_Global, que inclui o PS_SCO_Comercial) lê `SCO_Motivo_Desqualificacao__c` e o Lead entra no opt-out |

### 3.12 Rollback

**Nível 1** (sem deploy de código, reversível):

- **Flows:** FlowDefinition com `activeVersionNumber` 0 nos 40 flows do pacote (39 `SCO_*` e o `Account_BeforeSave_Normalizar_CNPJ`). Lembre-se: o status Obsolete não desativa o flow. Use o FlowDefinition ou a desativação pela UI.
- **VRs SCO:** `<active>false</active>` nas VRs SCO de Lead, Opp, OLI e Task.
- **RT `Lead.SCO`:** de volta ao `Captacao_Padrao`. O `objects/Lead.object` em `release/prd-antes` traz o RT com esse business process.

**Nível 2:** deploy de `release/prd-antes`, que restaura os 29 componentes que já existiam.

```bash
sf project deploy start --metadata-dir release/prd-antes --target-org ArnonePrd --test-level RunSpecifiedTests --tests AcessoPorBUTest --wait 120
```

Antes desse deploy, desagende os jobs SOL; depois, reagende.

O nível 2 não apaga o que foi criado:

- classes, flows, campos, VRs, grupos e fila novos;
- matching rules e alert/field updates do workflow; em produção não havia nenhum.

Para apagar, é preciso um `destructiveChanges.xml` próprio. Os StandardValueSets do `prd-antes` não trazem os valores novos. Confira na documentação o efeito sobre valores em uso antes de usá-los no rollback.
