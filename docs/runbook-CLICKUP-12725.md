# Runbook — ESG Academy L4: atendimento, redistribuição e conversão

Cards: CLICKUP-12725 (US-15 registro do 1º contato), CLICKUP-12727 (US-17 redistribuição por prazo vencido), CLICKUP-12728 (US-18 conversão), CLICKUP-12729 (US-19 reúso de Conta e Contato).

Este runbook cobre os pré-requisitos, o que não sobe por metadado e o que cada ambiente confere à mão. Não use Id fixo: consulte os Ids em cada ambiente.

---

## 1. Pré-requisitos do ambiente de destino

1. **L3 implantada** (CLICKUP-12721): objeto `ESG_Evento_Jornada__c`, flow `ESG_Lead_Distribuir_SQL`, `ESGDistribuicaoSQLService`, grupo `ESG_Rodizio_SQL`, horário "ESG Academy - Horário Comercial".
2. **O1 a O5 implantadas**: o flow `ESG_Oportunidade_Lista_Preco_Padrao` (O1) põe o Catálogo e a etapa Negociação na Opp convertida; o `ESG_Oportunidade_Antes_Salvar` (O3) preenche o participante PF. As VRs da O2/O4/O5 valem para a Opp convertida.
3. **Fundação S Company v4**: `SCORodizioService`, a duplicate rule `Conta_CNPJ_Unico` (Account) e o RT `STE_Pessoa_Fisica` ficam como estão.
4. **Catálogo "Catálogo Instituto Global ESG"** ativo, com preço ativo para cada curso que pode chegar num SQL. Sem preço, a conversão é recusada com a mensagem "O curso do interessado não tem preço ativo no Catálogo Instituto Global ESG. Peça à Diretoria para revisar o catálogo.".
5. **Status de conversão** `Convertido` ativo no LeadStatus (já existe).

## 2. Deploy

- Manifesto: `manifest/package-ESG-L4.xml`.
- Lead, Account e Opportunity (CustomObject) só pelos filhos: `sf project convert source` do manifesto e reduza:
  - `Lead.object` aos 5 `fields` e às 4 `validationRules`;
  - `Opportunity.object` ao campo `ESG_Originada_Lead__c`;
  - `Account.object` ao `recordTypes` `Pessoa_Fisica`.
  Deploy por `--metadata-dir`, com `cd` para o repositório no mesmo comando.
- Traduções: `Lead-en_US` só os 5 campos novos, `Opportunity-en_US` só o campo novo, `Account-en_US` só o RT `Pessoa_Fisica` ("Individual").
- **Arquivos compartilhados — retrieve na hora e junte as entradas da L4 à versão do ambiente** (deploy de PermissionSet substitui as `fieldPermissions`):
  - `PS_ESG_Comercial`: +6 `fieldPermissions` (`Lead.ESG_Tipo_Cliente__c` edita; os outros 5 só leitura);
  - `PS_Cargo_Vendedor` e `PS_Cargo_Gestor`: +`customPermissions` `ESG_Converter_Lead`;
  - FlexiPage `Lead_ESG`: ação dinâmica "Registrar 1º contato" (visível em `Qualificado_SQL`), campos novos nas seções Interesse, Atendimento e Indicadores;
  - Path `ESG_Lead`: `ESG_Tipo_Cliente__c` como key field da etapa Qualificado (SQL);
  - `LeadConvertSettings`: +2 mapeamentos (Lead `CPF__c` → Contact `CPF__c`; Lead `ESG_Tipo_Cliente__c` → Opportunity `ESG_Tipo_Cliente__c`). Compare a contagem de `mappingFields` antes e depois (+2).
  - `Contact.matchingRule`: o arquivo leva só a regra nova `Contato_Email_ou_CPF`; as regras padrão não são retrieváveis e não são tocadas.
- Confira depois do deploy:
  ```bash
  sf data query -o <alias> --use-tooling-api -q "SELECT DeveloperName, ActiveVersion.VersionNumber FROM FlowDefinition WHERE DeveloperName IN ('ESG_Evento_Jornada_Prazo','ESG_Lead_Conversao_Ajustes','ESG_Registrar_Primeiro_Contato')"
  sf data query -o <alias> -q "SELECT DeveloperName, IsActive FROM DuplicateRule WHERE SobjectType = 'Contact'"
  ```
  Os 3 flows ativos; 3 duplicate rules de Contato ativas (as 2 padrão e a `Contato_Email_ou_CPF`, só relatório).

## 3. Permissão de conversão (custom permission no PS de cargo)

- A conversão de Lead ESG exige a custom permission `ESG_Converter_Lead` (VR `ESG_Conversao_Exige_Permissao`).
- Ela vai **pelo repositório**, dentro do `PS_Cargo_Vendedor` e do `PS_Cargo_Gestor`. Não atribua à mão nem crie PS novo.
- Quem não tem um desses PS (Marketing, administrador sem PS de cargo) recebe "Somente vendedores e a Diretoria da ESG Academy convertem interessados.".
- Os PS de cargo são compartilhados com as outras BUs, mas a VR só vale para RT ESG: vendedores de outras BUs ganham a permissão sem efeito fora da ESG.

## 4. Cuidados conhecidos

### 4.1 CPFs formatados não casam
A matching rule `Contato_Email_ou_CPF` compara o CPF de forma **exata**. `123.456.789-09` e `12345678909` não casam. Enquanto o card de saneamento de CPF não padronizar o formato, a sugestão de Contato existente depende do e-mail ou de o CPF estar no mesmo formato nos dois registros. A regra é só relatório: nada é bloqueado.

### 4.2 Teste humano do prazo na UAT (prazo curto)
O prazo real do 1º contato é em horas úteis. Para testar a redistribuição (H3/H4) sem esperar:
1. Distribua o SQL normalmente (fica com um vendedor, ciclo "Em atendimento").
2. Como administrador, abra o registro do **Evento da jornada** (Em atendimento) do Lead e altere `ESG_Prazo__c` para daqui a 2–5 minutos.
   - A alteração reagenda o caminho agendado do flow `ESG_Evento_Jornada_Prazo` (a condição de entrada exige mudança no registro).
3. Aguarde o prazo + o atraso do scheduled path (4.3). O SQL vai ao próximo vendedor do rodízio; o contador "Redistribuições" sobe.
- Use pelo menos 2 vendedores no grupo `ESG_Rodizio_SQL`. Só com o dono no grupo, o SQL vai para a fila `Fila_Leads_ESG` (Contingência) e a Diretoria ESG recebe e-mail.

### 4.3 Atraso do scheduled path
O caminho agendado roda pelo processamento em lote da plataforma, normalmente alguns minutos depois do horário (pode passar de 15 minutos). Não conte com precisão de minuto. A redistribuição revalida tudo na hora em que roda: se o 1º contato foi registrado, o Lead foi convertido, saiu de SQL ou trocou de dono, ninguém é redistribuído.
- Acompanhe em Configuração > Fluxos agendados (Scheduled Jobs, tipo "Scheduled Path").

### 4.4 Lead criado pela API REST com regra de atribuição
Achado da L3, ainda válido: Lead ESG criado por REST com `Sforce-Auto-Assign` padrão (TRUE) passa pela regra de atribuição `Atribuicao_Leads` e perde o RT ESG. Integrações devem enviar `Sforce-Auto-Assign: FALSE`.

### 4.5 Conta Pessoa Física
- A conversão de um SQL PF que **cria** a Conta grava RT `Pessoa_Fisica` e o nome da pessoa. Conta escolhida no diálogo de conversão não é alterada.
- "Criada pela conversão" = `CreatedDate >= LastModifiedDate - 10 s` (antes 2 min; decisão do PO em 13/12/2026) e mesmo criador e último modificador.

## 5. Rollback

1. Desative os 3 flows: `ESG_Evento_Jornada_Prazo`, `ESG_Lead_Conversao_Ajustes`, `ESG_Registrar_Primeiro_Contato` (com o primeiro desativado, nenhum SQL é redistribuído).
2. Desative a duplicate rule `Contact.Contato_Email_ou_CPF` (e a matching rule depois).
3. Remova a custom permission `ESG_Converter_Lead` dos PS de cargo **e** desative as 4 VRs `ESG_Conversao_Exige_*` (sem a permissão e com a VR ativa, ninguém converte Lead ESG).
4. Deploy dos baselines dos arquivos compartilhados (PS ×3, `Lead_ESG`, `ESG_Lead`, `LeadConvertSettings`), a partir do retrieve feito antes do deploy.
5. Campos, RT `Pessoa_Fisica` e a classe podem ficar (não mudam comportamento com os flows desativados).
