<?xml version="1.0" encoding="UTF-8"?>
<Workflow xmlns="http://soap.sforce.com/2006/04/metadata">
    <alerts>
        <fullName>SCO_Alerta_Desconto_Rejeitado</fullName>
        <description>S Company: avisa o dono da Oportunidade que o desconto do ECOA foi rejeitado. Ação de rejeição final do processo SCO_Aprovacao_Desconto_ECOA. CLICKUP-12156.</description>
        <protected>false</protected>
        <recipients>
            <type>owner</type>
        </recipients>
        <senderType>CurrentUser</senderType>
        <template>unfiled$public/SCO_Desconto_Rejeitado</template>
    </alerts>
    <fieldUpdates>
        <fullName>SCO_Desconto_Status_Aprovado</fullName>
        <description>S Company: status da aprovação do desconto = Aprovado (aprovação final). CLICKUP-12156.</description>
        <field>SCO_Status_Aprovacao_Desconto__c</field>
        <literalValue>Aprovado</literalValue>
        <name>SCO Desconto Status Aprovado</name>
        <notifyAssignee>false</notifyAssignee>
        <operation>Literal</operation>
        <protected>false</protected>
        <reevaluateOnChange>false</reevaluateOnChange>
    </fieldUpdates>
    <fieldUpdates>
        <fullName>SCO_Desconto_Status_Nao_Necessaria</fullName>
        <description>S Company: status da aprovação do desconto = Não necessária (recall). CLICKUP-12156.</description>
        <field>SCO_Status_Aprovacao_Desconto__c</field>
        <literalValue>Não necessária</literalValue>
        <name>SCO Desconto Status Não necessária</name>
        <notifyAssignee>false</notifyAssignee>
        <operation>Literal</operation>
        <protected>false</protected>
        <reevaluateOnChange>false</reevaluateOnChange>
    </fieldUpdates>
    <fieldUpdates>
        <fullName>SCO_Desconto_Status_Pendente</fullName>
        <description>S Company: status da aprovação do desconto = Pendente (submissão inicial). CLICKUP-12156.</description>
        <field>SCO_Status_Aprovacao_Desconto__c</field>
        <literalValue>Pendente</literalValue>
        <name>SCO Desconto Status Pendente</name>
        <notifyAssignee>false</notifyAssignee>
        <operation>Literal</operation>
        <protected>false</protected>
        <reevaluateOnChange>false</reevaluateOnChange>
    </fieldUpdates>
    <fieldUpdates>
        <fullName>SCO_Desconto_Status_Rejeitado</fullName>
        <description>S Company: status da aprovação do desconto = Rejeitado (rejeição final). CLICKUP-12156.</description>
        <field>SCO_Status_Aprovacao_Desconto__c</field>
        <literalValue>Rejeitado</literalValue>
        <name>SCO Desconto Status Rejeitado</name>
        <notifyAssignee>false</notifyAssignee>
        <operation>Literal</operation>
        <protected>false</protected>
        <reevaluateOnChange>false</reevaluateOnChange>
    </fieldUpdates>
    <fieldUpdates>
        <fullName>SCO_Desconto_Status_Valor_Aprovado</fullName>
        <description>S Company: grava em Desconto aprovado o maior desconto do ECOA no momento da aprovação final. CLICKUP-12156.</description>
        <field>SCO_Desconto_Aprovado__c</field>
        <formula>SCO_Maior_Desconto_ECOA__c</formula>
        <name>SCO Desconto Status Valor Aprovado</name>
        <notifyAssignee>false</notifyAssignee>
        <operation>Formula</operation>
        <protected>false</protected>
        <reevaluateOnChange>false</reevaluateOnChange>
    </fieldUpdates>
</Workflow>
