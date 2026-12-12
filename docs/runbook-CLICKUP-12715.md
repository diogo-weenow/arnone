# Runbook — ESG Academy L2: entradas e campanhas

Cards: CLICKUP-12715 (US-05 formulários), CLICKUP-12716 (US-06 importação de listas), CLICKUP-12717 (US-07 campanhas e eventos), CLICKUP-12718 (US-08 duplicidade).

Este runbook cobre o que **não** sobe por metadado e o que cada ambiente precisa configurar à mão. Nenhum Id fixo: consulte os Ids em cada ambiente com as consultas abaixo.

---

## 1. HTML de referência do formulário ESG (Web-to-Lead)

### 1.1 Ids por ambiente

Rode no ambiente de destino (dev, UAT ou produção). Os Ids mudam de um ambiente para outro.

```bash
# Org Id (valor do campo oid)
sf org display -o <alias> --json | jq -r '.result.id'

# Record Type ESG de Lead (valor do campo recordType)
sf data query -o <alias> -q "SELECT Id FROM RecordType WHERE SobjectType = 'Lead' AND DeveloperName = 'ESG'"

# Ids dos campos personalizados usados no formulário (nome do input = Id de 15 caracteres)
sf data query -o <alias> --use-tooling-api -q "SELECT Id, DeveloperName FROM CustomField WHERE TableEnumOrId = 'Lead' AND DeveloperName IN ('Curso_de_Interesse', 'UTM_Source', 'UTM_Medium', 'UTM_Campaign', 'UTM_Content', 'UTM_Term', 'UTM_Campaign_Name')"
```

O nome do input de um campo personalizado é o Id da consulta **com 15 caracteres** (os 15 primeiros do Id de 18).

### 1.2 Endpoint

- Produção: `https://webto.salesforce.com/servlet/servlet.WebToLead?encoding=UTF-8&orgId=<OID>`
- Sandbox (dev e UAT): `https://<meu-dominio>.sandbox.my.salesforce.com/servlet/servlet.WebToLead?encoding=UTF-8&orgId=<OID>` (na ArnoneDev, `test.salesforce.com` não gerou Lead no E2E de 12/12; confirme no HTML que o Setup gera)

### 1.3 HTML (UTF-8)

Troque cada `<...>` pelos valores da seção 1.1. O curso vai em `<ID_Curso_de_Interesse>` com o **código do produto** (`ProductCode`) do catálogo ESG. O Flow `ESG_Lead_Resolver_Curso` transforma esse código no curso do catálogo (`ESG_Curso_Interesse__c`). Os 6 campos de UTM são preenchidos pelo script da página a partir da URL. O `utm_campaign` precisa ser igual ao **ID externo da campanha** (seção 3).

```html
<!DOCTYPE html>
<html lang="pt-BR">
<head>
  <meta charset="UTF-8">
  <title>Inscrição — ESG Academy</title>
</head>
<body>
<form action="<ENDPOINT>" method="POST" accept-charset="UTF-8">
  <!-- Ocultos: organização, retorno, tipo de registro e origem -->
  <input type="hidden" name="oid" value="<OID>">
  <input type="hidden" name="retURL" value="https://<site-da-academy>/obrigado">
  <input type="hidden" name="recordType" value="<ID_RT_ESG>">
  <input type="hidden" name="lead_source" value="Landing_Page_Curso">

  <!-- Curso: oculto (página de um curso) OU select (página com vários cursos) -->
  <input type="hidden" name="<ID_Curso_de_Interesse>" value="<PRODUCTCODE>">
  <!--
  <label for="curso">Curso</label>
  <select id="curso" name="<ID_Curso_de_Interesse>">
    <option value="<PRODUCTCODE_1>">Nome do curso 1</option>
    <option value="<PRODUCTCODE_2>">Nome do curso 2</option>
  </select>
  -->

  <!-- UTMs (preenchidos pelo script abaixo) -->
  <input type="hidden" id="utm_source"   name="<ID_UTM_Source>">
  <input type="hidden" id="utm_medium"   name="<ID_UTM_Medium>">
  <input type="hidden" id="utm_campaign" name="<ID_UTM_Campaign>">
  <input type="hidden" id="utm_content"  name="<ID_UTM_Content>">
  <input type="hidden" id="utm_term"     name="<ID_UTM_Term>">
  <input type="hidden" id="utm_campaign_name" name="<ID_UTM_Campaign_Name>">

  <!-- Visíveis -->
  <label for="first_name">Nome</label>
  <input id="first_name" name="first_name" type="text" maxlength="40">

  <label for="last_name">Sobrenome</label>
  <input id="last_name" name="last_name" type="text" maxlength="80" required>

  <label for="email">E-mail</label>
  <input id="email" name="email" type="email" maxlength="80" required>

  <label for="phone">Telefone</label>
  <input id="phone" name="phone" type="tel" maxlength="40">

  <label for="company">Empresa</label>
  <input id="company" name="company" type="text" maxlength="40">

  <!-- Consentimento LGPD -->
  <p>
    <input id="consentimento" type="checkbox" required>
    <label for="consentimento">
      Autorizo o Instituto Global ESG / ESG Academy a usar meus dados (nome, e-mail e telefone)
      para contato sobre cursos e eventos, conforme a Política de Privacidade
      (<a href="https://<site-da-academy>/privacidade">link</a>). Posso pedir a exclusão a qualquer momento.
    </label>
  </p>

  <button type="submit">Quero me inscrever</button>
</form>

<script>
  // Copia os parâmetros utm_* da URL para os campos ocultos.
  (function () {
    var p = new URLSearchParams(window.location.search);
    ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term', 'utm_campaign_name'].forEach(function (k) {
      var el = document.getElementById(k);
      if (el && p.get(k)) { el.value = p.get(k); }
    });
    // Pessoa física: sem empresa, envia "Nome Sobrenome" (Company é obrigatório no Lead).
    document.querySelector('form').addEventListener('submit', function () {
      var c = document.getElementById('company');
      if (!c.value.trim()) {
        c.value = (document.getElementById('first_name').value + ' ' + document.getElementById('last_name').value).trim();
      }
    });
  })();
</script>
</body>
</html>
```

Regras que valem no envio:

- E-mail é obrigatório no HTML. Sem e-mail, a VR `ESG_Lead_Exige_Email` (L1) recusa o Lead e o Default Lead Creator recebe o aviso padrão de falha do Web-to-Lead.
- O formulário **não** envia `Campaign_ID` nem `member_status`. A campanha vem só do `utm_campaign` (Flow `Lead_Vincular_Campanha_Por_UTM`), com o status padrão da campanha ESG ("Inscrito").
- Reenvio da mesma pessoa (mesmo e-mail + mesmo curso): o Lead é criado e, segundos depois, unificado no Lead mais antigo (Flow `ESG_Lead_Deduplicar_Entrada`). **Depende do passo 2** para não ser recusado pela regra de duplicidade padrão.

---

## 2. Passo manual por ambiente — regras de duplicidade padrão (opção a, decidida em 12/12)

> **Status:** decidido pelo usuário em 12/12 (opção a: vale para todas as BUs). Aplicado na ArnoneDev; UAT e produção pendentes. Muda o comportamento dos formulários de **todas** as BUs: o reenvio pelo Web-to-Lead deixa de ser recusado pelas regras padrão. Usuários que criam Lead pela tela ou API continuam com o alerta padrão.

**Por quê:** as regras padrão `Standard_Lead_Duplicate_Rule` e `Standard_Rule_for_Leads_with_Duplicate_Contacts` estão ativas. Um reenvio do formulário (mesma pessoa) pode ser bloqueado por elas antes que a unificação automática aconteça. A condição abaixo tira o Default Lead Creator (o usuário que cria os Leads do Web-to-Lead) dessas regras.

**Como (em cada ambiente):**

1. Setup > Web-to-Lead: anote o **Default Lead Creator** do ambiente (username).
2. Setup > Duplicate Rules > `Standard Lead Duplicate Rule` > Edit > Conditions: acrescente
   `Current User: Username` **not equal to** `<username do Default Lead Creator>`.
   Se já houver condições, ajuste a lógica de filtro para `(<lógica atual>) AND <n>`.
3. Repita em `Standard Rule for Leads with Duplicate Contacts`.
4. Salve e confirme as duas regras ativas.

| Ambiente | Default Lead Creator (username) | Executado em | Por |
|---|---|---|---|
| ArnoneDev | `l.leme@grupoarnone.com.dev2weenow` (confirmado: é o criador dos Leads do Web-to-Lead no E2E) | 12/12, deploy de metadados 0Afbe00000CLLAcCAP (equivale ao passo 2-4) | salesforce-expert (L2) |
| ArnoneUAT | consultar no Setup | pendente | — |
| Produção | consultar no Setup | pendente | — |

**Aviso:** os arquivos dessas duas regras estão no repositório **sem** a condição, de propósito (o username muda por ambiente). **Um deploy de `duplicateRules/Lead.Standard_Lead_Duplicate_Rule` ou `Lead.Standard_Rule_for_Leads_with_Duplicate_Contacts` remove a condição.** Depois de qualquer deploy desses arquivos, refaça este passo.

**Equivalente por metadados (o que foi feito na ArnoneDev):** retrieve das duas regras do ambiente, troque `<duplicateRuleFilter xsi:nil="true"/>` pelo bloco abaixo (com o username do ambiente) e faça deploy só dessas duas regras por `--metadata-dir`. Confira com novo retrieve.

```xml
<duplicateRuleFilter>
    <booleanFilter xsi:nil="true"/>
    <duplicateRuleFilterItems>
        <field>Username</field>
        <operation>notEqual</operation>
        <value>USERNAME_DO_DEFAULT_LEAD_CREATOR</value>
        <sortOrder>1</sortOrder>
        <table>User</table>
    </duplicateRuleFilterItems>
</duplicateRuleFilter>
```

**Rollback:** remova a condição do Default Lead Creator nas duas regras (Setup > Duplicate Rules > Edit), ou faça deploy por `--metadata-dir` da versão retirada antes da mudança.

---

## 3. Cadastro de campanha ESG (Marketing)

App ESG Academy > aba **Campanhas** > Novo:

| Campo | Valor |
|---|---|
| Nome da campanha | ex.: "Masterclass ESG — Março/2027" |
| Unidade | **Instituto Global ESG** (ESG) |
| Tipo | **Masterclass** (cada edição é uma campanha) |
| Ativa | marcado |
| ID externo da campanha | o mesmo valor do `utm_campaign` usado nos links da página (ex.: `mc-esg-2027-03`) |

Ao salvar com Unidade = ESG, o Flow `ESG_Campanha_Status_Membro` cria os status de membro **Inscrito** (padrão, não respondido) e **Participou** (respondido) e apaga os padrões "Enviado/Sent" e "Respondeu/Responded" sem membros. Nada a fazer à mão.

Acesso necessário: perfil Marketing User com a caixa **Usuário de marketing** marcada no usuário. O campo "ID externo da campanha" tem FLS só no `PS_Marketing_UTM`: o usuário de Marketing precisa desse PS para preencher o ID (ver pendências).

---

## 4. Modelo da planilha e marcação de presença

### 4.1 Planilha (perfil "Instituto Global ESG — Planilha (e-mail)")

Importador de leads (app ESG Academy) > BU Instituto Global ESG > perfil acima. Arquivo CSV/XLSX com cabeçalho:

| Coluna | Obrigatória | Conteúdo |
|---|---|---|
| E-mail | sim | chave da linha; sem e-mail ou malformado = linha rejeitada com motivo |
| Sobrenome | sim | sem sobrenome = linha rejeitada |
| Nome | não | primeiro nome |
| Empresa | não | vazia = "Nome Sobrenome" (pessoa física) |
| Telefone | não | |
| Curso | não | código (`ProductCode`) ou nome do curso do catálogo ESG |
| Origem | não | valor de API: `Masterclass`, `Landing_Page_Curso`, `Website` ou `Lista_Outbound`; vazia = `Lista_Outbound` |
| Campanha | não | ID externo da campanha (ver pendência sobre FLS) |

Exemplo:

```csv
E-mail,Sobrenome,Nome,Empresa,Telefone,Curso,Origem,Campanha
maria@exemplo.com,Silva,Maria,,11999990000,ESG-001,Masterclass,mc-esg-2027-03
joao@exemplo.com,Souza,João,Empresa X,,Diagnóstico ESG,,
```

Comportamento:

- A planilha **só cria** Leads (RT ESG, Status Novo, dono `Fila_Leads_ESG` pela regra `Distribuicao_Por_Unidade`).
- Linha repetida no arquivo (mesmo e-mail + mesmo texto de curso) = ignorada como duplicada no arquivo.
- Pessoa que já existe como Lead ESG ativo com o mesmo e-mail e curso: o Lead da planilha é criado e, segundos depois, unificado no existente (o existente mantém dono, status e origem; recebe só os campos em branco).

### 4.2 Marcação de presença (só o Marketing, depois do evento)

- Pela lista de membros: Campanha > Membros da campanha > selecione os presentes > **Atualizar status** > **Participou**.
- Em lote: assistente de importação padrão (Setup > Assistente de importação de dados > Membros da campanha > atualizar status para "Participou").

Nada no sistema deduz presença.

---

## 5. Pendências antes de produção

- **reCAPTCHA / filtro anti-robô do Web-to-Lead:** continua desligado (`webToLeadSpamFilter=false`). Card próprio, vale para a org inteira.
- **Base legal das listas importadas (LGPD):** confirmar a origem e o consentimento de cada lista antes de importar em produção.
- **Passo 2 (regras padrão de duplicidade):** decidido (opção a); falta aplicar na UAT e em produção com o username de cada ambiente.
- Limite da org: 500 Leads de Web-to-Lead por dia.
- **Record Type do Web-to-Lead (bloqueia o formulário ESG):** o Web-to-Lead só aplica o `recordType` enviado se o Default Lead Creator puder usar esse RT. Na ArnoneDev o Default Lead Creator é `l.leme@grupoarnone.com.dev2weenow` (perfil System Administrator), e o perfil não tem nenhum RT de Lead visível. O Lead do formulário nasce **sem RT**: o curso não é resolvido, a unificação não age e a VR de e-mail da ESG não barra envio sem e-mail (medido no E2E de 12/12). Decisão do arquiteto, por ambiente: dar ao Default Lead Creator o RT ESG de Lead (perfil ou permission set). Confirme o mesmo ponto na UAT e em produção antes de publicar o formulário.
- **Endpoint em sandbox:** o POST para `test.salesforce.com` não gerou Lead na ArnoneDev; o domínio da própria org (`https://<meu-dominio>.sandbox.my.salesforce.com/servlet/servlet.WebToLead?encoding=UTF-8&orgId=<oid>`) gerou. Use o endpoint que o Setup gera em cada ambiente.
- **Pré-requisito do deploy (UAT e produção, inclusive o usuário do pipeline):** o usuário que faz o deploy precisa ter a flag **Usuário de marketing** (Marketing User). Sem ela, a validação recusa o Flow `ESG_Campanha_Status_Membro` com "You can't create CampaignMemberStatus records in a flow" (medido na ArnoneDev em 12/12: o mesmo arquivo falha sem a flag, 0Afbe00000CLJ2LCAX, e passa com ela, 0Afbe00000CLJ8nCAH).
