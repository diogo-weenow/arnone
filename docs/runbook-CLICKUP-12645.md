# Runbook — CLICKUP-12645 (ADV: fechar Oportunidade como Perdido pela janela do Path)

## Por que existe um passo manual

A janela "Selecionar etapa fechada" do Path só mostra o picklist dependente de Etapa (`ADV_Motivo_Perda__c`) quando o campo está no **page layout clássico atribuído** ao perfil × record type. O card cria o layout `Opportunity-Opportunity Layout ADV` (layout base + Motivo da perda logo abaixo da Etapa), mas a **atribuição do layout ao perfil não sobe pelo pipeline**: `.forceignore` ignora `**/profiles/**`. Sem a atribuição, a dependência sobe, mas a janela continua só com a Etapa e o comercial fica sem caminho para fechar como Perdido.

Faça a atribuição **depois** do deploy do pacote do card (o layout precisa existir).

## Perfis a atribuir (RT Arnone Advogados → `Opportunity Layout ADV`)

Perfis com usuário ativo, levantados em 10/12/2026 (só leitura):

| Org | Perfis |
|---|---|
| ArnoneDev (00Dbe000004grIXEAY) | System Administrator, Standard User — **já feito** (deploy 0Afbe00000CJiWICA1) |
| Arnone-UAT (00D89000006lsj3EAA) | System Administrator, Standard User |
| Produção (00Das00000FfJKhEAN) | System Administrator, Standard User, Marketing User |

Perfis de integração (Sales Insights, SalesforceIQ, Analytics Cloud, Minimum Access - API Only) não abrem a página e ficam fora. Se um perfil novo passar a ter comercial ADV, repita o passo para ele.

## Procedimento A — Setup (recomendado)

1. Setup > Object Manager > Opportunity > Page Layouts > **Page Layout Assignment** > Edit Assignment.
2. Na coluna **Arnone Advogados**, selecione as células dos perfis da tabela acima.
3. Em "Page Layout To Use", escolha **Opportunity Layout ADV** > Save.
4. Não mexa nas outras colunas (as demais BUs continuam no `Opportunity Layout`).

## Procedimento B — deploy dirigido (alternativa)

Profile parcial, só com a atribuição. Ele não leva o restante do perfil:

```
mdprofiles/
  package.xml          -> Profile: Admin, Standard (+ MarketingProfile em produção)
  profiles/Admin.profile
  profiles/Standard.profile
```

Conteúdo de cada `.profile`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<Profile xmlns="http://soap.sforce.com/2006/04/metadata">
    <layoutAssignments>
        <layout>Opportunity-Opportunity Layout ADV</layout>
        <recordType>Opportunity.ADV</recordType>
    </layoutAssignments>
</Profile>
```

`sf project deploy start -o <alias> --metadata-dir mdprofiles --test-level NoTestRun`

## Conferência (as duas formas)

Antes e depois, conte as atribuições (Tooling):

```
sf data query -o <alias> -t -q "SELECT Layout.Name, RecordType.Name, Profile.Name FROM ProfileLayout WHERE TableEnumOrId='Opportunity'"
```

O total de linhas não muda. Só as linhas `<perfil> × Arnone Advogados` dos perfis da tabela passam a `Opportunity Layout ADV`.

Smoke test: com um usuário de cada perfil, abra uma Oportunidade ADV aberta > Path > Closed > Select Closed Stage. A janela "Edit Dependencies" mostra Etapa e "Motivo da perda (ADV)".

## Rollback

1. Page Layout Assignment: coluna Arnone Advogados de volta para `Opportunity Layout` (ou o deploy dirigido com `<layout>Opportunity-Opportunity Layout</layout>`).
2. Redeploy do `ADV_Motivo_Perda__c` sem `controllingField`/`valueSettings` (versão anterior ao card).
3. Destructive change do layout `Opportunity-Opportunity Layout ADV`, depois do passo 1.
