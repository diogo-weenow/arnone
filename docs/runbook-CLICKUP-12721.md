# Runbook — ESG Academy L3: SQL e distribuição

Cards: CLICKUP-12721 (US-11 SQL), CLICKUP-12723 (US-13 preservação do vendedor), CLICKUP-12724 (US-14 rodízio), CLICKUP-12726 (US-16 prazo do 1º contato).

Este runbook cobre os pré-requisitos, o que não sobe por metadado e o que cada ambiente configura à mão. Não use Id fixo: consulte os Ids em cada ambiente.

---

## 1. Pré-requisitos do ambiente de destino

1. **Pacote S Company v4 já implantado.** A L3 usa:
   - `SCORodizioService`;
   - `SCOPrazoHorasUteisInvocable`;
   - o objeto `SOL_Distribuicao_Estado__c`.

   Confira:
   ```bash
   sf data query -o <alias> -q "SELECT Name FROM ApexClass WHERE Name IN ('SCORodizioService','SCOPrazoHorasUteisInvocable')"
   sf sobject describe -o <alias> -s SOL_Distribuicao_Estado__c | head -5
   ```
2. **Horário comercial ESG.** O `Settings:BusinessHours` do pacote traz:
   - a entrada "ESG Academy - Horário Comercial": America/Sao_Paulo, seg a qui 08h–18h, sex 08h–17h, sem fim de semana, ativa e não padrão;
   - os 13 feriados associados a esse horário, além do "S Company - Horário Comercial".

   Antes do deploy, faça o retrieve do `Settings:BusinessHours` do ambiente. Junte a entrada ESG e a associação dos feriados **à versão do ambiente**, preservando os horários e feriados que já existem lá. Depois confira:
   ```bash
   sf data query -o <alias> -q "SELECT Name, IsActive, IsDefault, TimeZoneSidKey FROM BusinessHours WHERE Name = 'ESG Academy - Horário Comercial'"
   ```
   Feriado móvel (Corpus Christi, Sexta-feira Santa): cadastre a data de cada ano e associe aos **dois** horários.
3. **Fila `Fila_Leads_ESG` e papel `Diretoria_ESG`** já existem (fundação ESG). A contingência depende dos dois.

## 2. Deploy

- Manifesto: `manifest/package-ESG-L3.xml`.
- Lead (CustomObject) só pelos filhos: rode o `sf project convert source` do manifesto e reduza o `Lead.object` aos 8 `fields` e à `listViews`. Deploy por `--metadata-dir`.
- `Lead-en_US`: deploye só as traduções dos 8 campos novos.
- Antes do deploy, faça o retrieve na hora dos arquivos compartilhados e junte as entradas da L3 à versão do ambiente:
  - `PS_ESG_Comercial`: +15 `fieldPermissions` somente leitura e +1 `objectPermissions` (ESG_Evento_Jornada__c, só leitura);
  - FlexiPage `Lead_ESG`;
  - Flow `ESG_Lead_BeforeSave_Marcos`;
  - `Settings:BusinessHours`.
- Depois do deploy, confirme os dois flows `Active`:
  ```bash
  sf data query -o <alias> -q "SELECT ApiName, IsActive, TriggerOrder FROM FlowDefinitionView WHERE ApiName IN ('ESG_Lead_BeforeSave_Marcos','ESG_Lead_Distribuir_SQL')"
  ```

## 3. Membros do rodízio (`ESG_Rodizio_SQL`) por ambiente

O grupo público sobe vazio. Os membros são vendedores ESG **diretos** (usuário, não papel nem subgrupo). Inativos são pulados. Grupo vazio manda todo SQL para a fila `Fila_Leads_ESG` (contingência).

| Ambiente | Membros | Quem define |
|---|---|---|
| ArnoneDev | Diego Fonseca (dev) | arquiteto, só para teste |
| Arnone-UAT | vendedores ESG da homologação | PO / Diretoria ESG |
| Produção | vendedores ESG reais | Diretoria ESG |

Setup > Grupos públicos > "ESG Academy — Rodízio de SQL" > Adicionar/remover membros. Confira:
```bash
sf data query -o <alias> -q "SELECT UserOrGroupId FROM GroupMember WHERE Group.DeveloperName = 'ESG_Rodizio_SQL'"
```

Para pausar o rodízio sem tirar membros, mude o registro de `SOL_Distribuicao_Estado__c` com `Chave__c = 'ESG_SQL'` para `Ativo__c = false`. Todo SQL vai para a fila até voltar a `true`.

## 4. PS_ESG_Comercial ao Default Lead Creator (Web-to-Lead)

O Web-to-Lead só aplica o Record Type ESG se o **Default Lead Creator** enxergar esse RT. Sem isso, o Lead do formulário nasce sem RT ESG e não entra em nenhum fluxo ESG.

1. Em Setup > Web-to-Lead, anote o usuário em "Default Lead Creator" (username de cada ambiente).
2. Atribua `PS_ESG_Comercial` a esse usuário. É o mesmo padrão pelo qual ele já tem `PS_STE_Comercial`.
3. Confira:
   ```bash
   sf data query -o <alias> -q "SELECT Id FROM PermissionSetAssignment WHERE PermissionSet.Name = 'PS_ESG_Comercial' AND Assignee.Username = '<username>'"
   ```

Na ArnoneDev este passo (H.2) **aguarda a decisão do usuário**: é acesso de usuário real.

### 4.1 Achado do E2E (ArnoneDev, 13/12): API com regra de atribuição padrão

Um Lead ESG criado pela API REST com a regra de atribuição padrão ligada (cabeçalho `Sforce-Auto-Assign` ausente ou `TRUE`, o padrão) fica assim:
- sem Record Type;
- dono Luiz Leme, pela regra ativa `Atribuicao_Leads`;
- sem passar pela distribuição.

O comportamento é **anterior à L3**: acontece também com um Lead em Novo. Com `Sforce-Auto-Assign: FALSE`, ou criado por Apex ou Flow, o Lead mantém o RT ESG e é distribuído normalmente.

Toda integração que cria Lead ESG pela API precisa enviar `Sforce-Auto-Assign: FALSE`, ou a regra `Atribuicao_Leads` precisa ser revista pelo arquiteto. A L3 não altera a regra.

## 5. Premissas de negócio

- Só a **primeira** entrada do Lead ESG em SQL distribui.
  - `ESG_Data_SQL__c` é gravada uma vez e nunca é limpa.
  - Sair e voltar para SQL não troca o dono nem abre prazo novo.
- Ordem de distribuição:
  1. Preservação: dono ativo da Oportunidade ESG aberta mais recente do mesmo curso e do mesmo cliente (e-mail ou CPF do Contato, ou CNPJ da Conta).
  2. Rodízio.
  3. Contingência.
- A Oportunidade nunca é alterada.
- Contingência:
  - o Lead vai para a fila `Fila_Leads_ESG`, **sem prazo** e sem evento;
  - um e-mail por transação a cada usuário ativo com papel `Diretoria_ESG`;
  - a Diretoria atribui à mão.
- Prazo do 1º contato = atribuição + 10 horas úteis do horário ESG (**1 dia útil = 10 horas úteis**).
- Nesta fatia:
  - ninguém grava `ESG_Data_Primeiro_Contato__c`;
  - nada troca o dono por vencimento.

  Isso fica para a L4.
- Cada atribuição a vendedor cria um `ESG_Evento_Jornada__c` "Em atendimento". O vendedor só lê os próprios eventos; a Diretoria ESG lê todos pela hierarquia; ninguém cria, edita ou apaga evento.

## 6. Rollback

1. Desative o Flow `ESG_Lead_Distribuir_SQL` (Setup > Flows > Desativar). A distribuição para na hora.
2. Faça o deploy dos baselines retirados antes do deploy:
   - `PS_ESG_Comercial`;
   - `Lead_ESG`;
   - `ESG_Lead_BeforeSave_Marcos`;
   - `Settings:BusinessHours`;
   - `Lead-en_US`.
3. Remova os membros do grupo `ESG_Rodizio_SQL` e o PSA do Default Lead Creator.
4. Componentes novos (apagar só com autorização, por destructiveChanges):
   - `ESGDistribuicaoSQLService`, `ESGDistribuicaoSQLInvocable`, `ESGDistribuicaoSQLTest`;
   - Flow `ESG_Lead_Distribuir_SQL`;
   - objeto `ESG_Evento_Jornada__c`;
   - os 8 campos `Lead.ESG_*` da L3 e a list view `Lead.ESG_SQL_Prazo_Vencido`;
   - o grupo `ESG_Rodizio_SQL`;
   - o horário "ESG Academy - Horário Comercial". Horário não se apaga: desative-o.
