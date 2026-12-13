/**
 * CLICKUP-12718 (US-08) — Unificação automática de interessado duplicado da
 * ESG Academy (Lead RT ESG). Chamado pelo caminho assíncrono do Flow
 * ESG_Lead_Deduplicar_Entrada (via ESGDeduplicacaoLeadInvocable), para todo
 * Lead ESG criado em qualquer canal (formulário, planilha, Driva, API, tela).
 *
 * Regra (decisões 1 a 8 do handoff, resposta B4a do PO):
 *  - chave = e-mail (minúsculas, sem espaços nas pontas) + curso do catálogo
 *    (ESG_Curso_Interesse__c). O nome não entra na chave;
 *  - candidatos de um Lead novo N: RT ESG, não convertido, Status diferente de
 *    Desqualificado, mesmo e-mail, criado antes de N (desempate pelo Id menor);
 *  - registro que fica = o mais antigo da primeira faixa com candidato:
 *    (a) mesmo curso de N (inclui os dois sem curso); (b) N com curso:
 *    candidato sem curso; (c) N sem curso: qualquer candidato.
 *    Curso diferente nos dois lados não unifica;
 *  - o registro que fica só recebe de N os campos em BRANCO da lista fechada
 *    CAMPOS_PREENCHER; dono, Status, Rating, LeadSource etc. ficam;
 *  - inscrição de N em campanha onde o registro que fica já é membro: fica a
 *    do registro que fica, que recebe o status de N quando o de N é
 *    "respondido" e o dela não; a de N é apagada antes do merge. O merge move
 *    o resto (inscrições, atividades, histórico);
 *  - Lead com MessagingSession (LeadId), de qualquer lado, nunca é tocado;
 *  - falha: os dois ficam como estão e nasce uma Task aberta para o dono.
 *
 * Por que `without sharing` + SYSTEM_MODE: é um processo de sistema disparado
 * por qualquer canal (inclusive o Default Lead Creator e a fila). Quem cria o
 * Lead novo normalmente NÃO enxerga nem edita o Lead mais antigo de outro dono,
 * e a unificação precisa alcançar todos os Leads ESG. O escopo fica fechado
 * pelos filtros (RT ESG + e-mail do lote) — nunca consulta Lead sem RT.
 * O Apex desta org roda em user mode por padrão (API 67.0), por isso o modo
 * sistema é declarado em cada consulta e DML.
 *
 * Volume: no máximo LIMITE_POR_EXECUCAO unificações por transação; o restante
 * segue num Queueable interno. Idempotente: Lead já apagado/unificado some das
 * consultas e é ignorado sem erro.
 */
public without sharing class ESGDeduplicacaoLeadService {
  public static final String RT_ESG = 'ESG';
  public static final String STATUS_DESQUALIFICADO = 'Desqualificado';
  public static final String ASSUNTO_TASK = 'Unificar interessado duplicado — ESG Academy';

  /** Teto de unificações (merges) por transação. */
  @TestVisible
  private static Integer LIMITE_POR_EXECUCAO = 50;

  /** Costura de teste: força a falha do merge para exercitar a Task. */
  @TestVisible
  private static Boolean simularFalhaMerge = false;

  /**
   * Costura de teste: Leads tratados como "com MessagingSession". Em teste não
   * dá para criar MessagingSession (exige canal de mensagens configurado).
   */
  @TestVisible
  private static Set<Id> leadsComSessaoTeste = new Set<Id>();

  /** Lista FECHADA de campos que o registro que fica recebe quando em branco. */
  @TestVisible
  private static final List<String> CAMPOS_PREENCHER = new List<String>{
    'FirstName',
    'Title',
    'Phone',
    'MobilePhone',
    'CPF__c',
    'ESG_Curso_Interesse__c',
    'Curso_de_Interesse__c',
    'UTM_Source__c',
    'UTM_Medium__c',
    'UTM_Campaign__c',
    'UTM_Content__c',
    'UTM_Term__c',
    'UTM_Campaign_Name__c'
  };

  /** Par decidido: o Lead novo (absorvido) e o registro que fica. */
  @TestVisible
  private class Par {
    public Lead novo;
    public Lead fica;
    public String erro;
    Par(Lead novo, Lead fica) {
      this.novo = novo;
      this.fica = fica;
    }
  }

  /** Resultado de uma execução, para teste e log. */
  public class Resultado {
    public Integer unificados = 0;
    public Integer falhas = 0;
    public List<Id> remanescentes = new List<Id>();
    public Id jobContinuacao;
  }

  /** Continua as unificações que passaram do teto da transação. */
  public class Continuacao implements Queueable {
    private final List<Id> ids;
    public Continuacao(List<Id> ids) {
      this.ids = ids;
    }
    public void execute(QueueableContext ctx) {
      unificar(ids);
    }
  }

  // ==================================================================
  //  Entrada
  // ==================================================================

  /**
   * Unifica cada Lead novo informado no seu registro mais antigo equivalente.
   * Ids de Lead já apagado, convertido, de outra BU ou sem e-mail são ignorados.
   */
  public static Resultado unificar(List<Id> leadIds) {
    Resultado res = new Resultado();
    if (leadIds == null || leadIds.isEmpty()) {
      return res;
    }
    Set<Id> idsEntrada = new Set<Id>(leadIds);
    idsEntrada.remove(null);

    List<Lead> novos = consultarNovos(idsEntrada);
    if (novos.isEmpty()) {
      return res;
    }

    Set<String> emails = new Set<String>();
    for (Lead n : novos) {
      emails.add(chaveEmail(n.Email));
    }
    List<Lead> candidatos = consultarCandidatos(emails);

    Set<Id> todosIds = new Set<Id>(idsEntrada);
    for (Lead c : candidatos) {
      todosIds.add(c.Id);
    }
    Set<Id> comSessao = leadsComSessao(todosIds);

    // Candidatos por e-mail, já em ordem de criação (CreatedDate, Id).
    Map<String, List<Lead>> porEmail = new Map<String, List<Lead>>();
    Map<Id, Lead> porId = new Map<Id, Lead>();
    for (Lead c : candidatos) {
      porId.put(c.Id, c);
      String k = chaveEmail(c.Email);
      if (!porEmail.containsKey(k)) {
        porEmail.put(k, new List<Lead>());
      }
      porEmail.get(k).add(c);
    }

    List<Par> pares = new List<Par>();
    Set<Id> absorvidos = new Set<Id>();
    Set<Id> ficam = new Set<Id>();
    for (Lead nConsulta : novos) {
      // Usa a instância da consulta de candidatos (o estado em memória é
      // atualizado a cada par para o próximo novo do mesmo e-mail).
      Lead n = porId.containsKey(nConsulta.Id) ? porId.get(nConsulta.Id) : nConsulta;
      if (comSessao.contains(n.Id) || absorvidos.contains(n.Id) || ficam.contains(n.Id)) {
        continue;
      }
      if (pares.size() >= LIMITE_POR_EXECUCAO) {
        res.remanescentes.add(n.Id);
        continue;
      }
      Lead fica = escolherQueFica(n, porEmail.get(chaveEmail(n.Email)), absorvidos, comSessao);
      if (fica == null) {
        continue;
      }
      absorvidos.add(n.Id);
      ficam.add(fica.Id);
      pares.add(new Par(n, fica));
    }

    executarPares(pares, res);

    if (!res.remanescentes.isEmpty()) {
      res.jobContinuacao = enfileirar(res.remanescentes);
    }
    return res;
  }

  // ==================================================================
  //  Consultas (sempre RT ESG + filtro de Id ou e-mail)
  // ==================================================================

  private static List<Lead> consultarNovos(Set<Id> ids) {
    List<Lead> saida = new List<Lead>();
    for (Lead l : [
      SELECT
        Id,
        Email,
        CreatedDate,
        CreatedById,
        OwnerId,
        Status,
        FirstName,
        Title,
        Phone,
        MobilePhone,
        CPF__c,
        ESG_Curso_Interesse__c,
        Curso_de_Interesse__c,
        UTM_Source__c,
        UTM_Medium__c,
        UTM_Campaign__c,
        UTM_Content__c,
        UTM_Term__c,
        UTM_Campaign_Name__c
      FROM Lead
      WHERE
        Id IN :ids
        AND RecordType.DeveloperName = :RT_ESG
        AND IsConverted = FALSE
        AND Email != NULL
      WITH SYSTEM_MODE
      ORDER BY CreatedDate ASC, Id ASC
    ]) {
      saida.add(l);
    }
    return saida;
  }

  /**
   * Todos os Leads ESG ativos dos e-mails do lote, em ordem de criação. Os
   * próprios novos estão aqui (Status Novo), o que resolve dois novos com a
   * mesma chave na mesma transação. Comparação de e-mail no SOQL é sem
   * diferença de maiúsculas.
   */
  private static List<Lead> consultarCandidatos(Set<String> emails) {
    return [
      SELECT
        Id,
        Email,
        CreatedDate,
        CreatedById,
        OwnerId,
        Status,
        FirstName,
        Title,
        Phone,
        MobilePhone,
        CPF__c,
        ESG_Curso_Interesse__c,
        Curso_de_Interesse__c,
        UTM_Source__c,
        UTM_Medium__c,
        UTM_Campaign__c,
        UTM_Content__c,
        UTM_Term__c,
        UTM_Campaign_Name__c
      FROM Lead
      WHERE
        RecordType.DeveloperName = :RT_ESG
        AND Email IN :emails
        AND IsConverted = FALSE
        AND Status != :STATUS_DESQUALIFICADO
      WITH SYSTEM_MODE
      ORDER BY CreatedDate ASC, Id ASC
    ];
  }

  private static Set<Id> leadsComSessao(Set<Id> ids) {
    Set<Id> saida = new Set<Id>();
    if (Test.isRunningTest()) {
      saida.addAll(leadsComSessaoTeste);
    }
    if (ids.isEmpty()) {
      return saida;
    }
    for (MessagingSession s : [
      SELECT LeadId
      FROM MessagingSession
      WHERE LeadId IN :ids
      WITH SYSTEM_MODE
    ]) {
      saida.add(s.LeadId);
    }
    return saida;
  }

  // ==================================================================
  //  Escolha do registro que fica
  // ==================================================================

  @TestVisible
  private static Lead escolherQueFica(
    Lead n,
    List<Lead> mesmoEmail,
    Set<Id> absorvidos,
    Set<Id> comSessao
  ) {
    if (mesmoEmail == null) {
      return null;
    }
    Id cursoN = n.ESG_Curso_Interesse__c;
    Lead faixaA;
    Lead faixaB;
    Lead faixaC;
    for (Lead c : mesmoEmail) {
      if (
        c.Id == n.Id ||
        absorvidos.contains(c.Id) ||
        comSessao.contains(c.Id) ||
        !criadoAntes(c, n)
      ) {
        continue;
      }
      Id cursoC = c.ESG_Curso_Interesse__c;
      if (faixaA == null && cursoC == cursoN) {
        faixaA = c;
      }
      if (faixaB == null && cursoN != null && cursoC == null) {
        faixaB = c;
      }
      if (faixaC == null && cursoN == null) {
        faixaC = c;
      }
    }
    return faixaA != null ? faixaA : (faixaB != null ? faixaB : faixaC);
  }

  private static Boolean criadoAntes(Lead c, Lead n) {
    if (c.CreatedDate != n.CreatedDate) {
      return c.CreatedDate < n.CreatedDate;
    }
    // Desempate pelo Id de 15 caracteres com compareTo (sensível a maiúsculas,
    // mesma ordem base62 0-9A-Za-z do Id). O operador < em String do Apex
    // ignora maiúsculas e inverte a ordem de Ids criados no mesmo segundo.
    return String.valueOf(c.Id).left(15).compareTo(String.valueOf(n.Id).left(15)) < 0;
  }

  // ==================================================================
  //  Execução: brancos -> inscrições -> merge
  // ==================================================================

  private static void executarPares(List<Par> pares, Resultado res) {
    if (pares.isEmpty()) {
      return;
    }

    // 1) Preenche os brancos do registro que fica (um update bulk). Vários
    //    novos no mesmo registro: o primeiro valor (o novo mais antigo) vale.
    Map<Id, Lead> atualizacoes = new Map<Id, Lead>();
    for (Par p : pares) {
      Lead upd = atualizacoes.containsKey(p.fica.Id)
        ? atualizacoes.get(p.fica.Id)
        : new Lead(Id = p.fica.Id);
      Boolean mudou = false;
      for (String campo : CAMPOS_PREENCHER) {
        Object atual = p.fica.get(campo);
        Object vindo = p.novo.get(campo);
        if (vazio(atual) && !vazio(vindo)) {
          upd.put(campo, vindo);
          p.fica.put(campo, vindo); // estado em memória para o próximo par
          mudou = true;
        }
      }
      if (mudou) {
        atualizacoes.put(p.fica.Id, upd);
      }
    }
    Map<Id, String> erroPorFica = new Map<Id, String>();
    if (!atualizacoes.isEmpty()) {
      List<Lead> lista = atualizacoes.values();
      Database.SaveResult[] srs = Database.update(lista, false, AccessLevel.SYSTEM_MODE);
      for (Integer i = 0; i < srs.size(); i++) {
        if (!srs[i].isSuccess()) {
          erroPorFica.put(lista[i].Id, mensagem(srs[i].getErrors()));
        }
      }
    }
    for (Par p : pares) {
      if (erroPorFica.containsKey(p.fica.Id)) {
        p.erro = 'Falha ao completar o registro que fica: ' + erroPorFica.get(p.fica.Id);
      }
    }

    // 2) Inscrições na mesma campanha.
    tratarInscricoes(pares);

    // 3) Merge, um por par, verificando cada resultado.
    for (Par p : pares) {
      if (p.erro != null) {
        continue;
      }
      if (simularFalhaMerge && Test.isRunningTest()) {
        p.erro = 'Falha simulada de merge (teste).';
        continue;
      }
      try {
        // Master só com o Id: os brancos já foram gravados no passo 1.
        Database.MergeResult mr = Database.merge(
          new Lead(Id = p.fica.Id),
          p.novo.Id,
          false,
          AccessLevel.SYSTEM_MODE
        );
        if (!mr.isSuccess()) {
          p.erro = mensagem(mr.getErrors());
        }
      } catch (Exception e) {
        p.erro = e.getTypeName() + ': ' + e.getMessage();
      }
    }

    List<Task> avisos = new List<Task>();
    for (Par p : pares) {
      if (p.erro == null) {
        res.unificados++;
      } else {
        res.falhas++;
        avisos.add(taskDeFalha(p));
      }
    }
    if (!avisos.isEmpty()) {
      Database.SaveResult[] srs = Database.insert(avisos, false, AccessLevel.SYSTEM_MODE);
      for (Integer i = 0; i < srs.size(); i++) {
        if (!srs[i].isSuccess()) {
          System.debug(
            LoggingLevel.ERROR,
            'ESGDeduplicacaoLeadService: Task de falha não criada: ' +
              mensagem(srs[i].getErrors()) +
              ' | ' +
              avisos[i].Description
          );
        }
      }
    }
  }

  /**
   * Para cada par, a inscrição de N numa campanha em que o registro que fica
   * já é membro é apagada; o registro que fica recebe o status de N quando o de
   * N é respondido e o dele não. Falha aqui marca o par (não faz o merge).
   */
  private static void tratarInscricoes(List<Par> pares) {
    Set<Id> leads = new Set<Id>();
    for (Par p : pares) {
      if (p.erro == null) {
        leads.add(p.novo.Id);
        leads.add(p.fica.Id);
      }
    }
    if (leads.isEmpty()) {
      return;
    }
    // Membros por Lead e campanha.
    Map<Id, Map<Id, CampaignMember>> membros = new Map<Id, Map<Id, CampaignMember>>();
    for (CampaignMember cm : [
      SELECT Id, LeadId, CampaignId, Status, HasResponded
      FROM CampaignMember
      WHERE LeadId IN :leads
      WITH SYSTEM_MODE
    ]) {
      if (!membros.containsKey(cm.LeadId)) {
        membros.put(cm.LeadId, new Map<Id, CampaignMember>());
      }
      membros.get(cm.LeadId).put(cm.CampaignId, cm);
    }
    // Status "respondido" por campanha (para decidir após trocar o status).
    Set<Id> campanhas = new Set<Id>();
    for (Map<Id, CampaignMember> m : membros.values()) {
      campanhas.addAll(m.keySet());
    }
    Map<Id, Set<String>> respondidos = new Map<Id, Set<String>>();
    for (CampaignMemberStatus s : [
      SELECT CampaignId, Label
      FROM CampaignMemberStatus
      WHERE CampaignId IN :campanhas AND HasResponded = TRUE
      WITH SYSTEM_MODE
    ]) {
      if (!respondidos.containsKey(s.CampaignId)) {
        respondidos.put(s.CampaignId, new Set<String>());
      }
      respondidos.get(s.CampaignId).add(s.Label);
    }

    Map<Id, CampaignMember> atualizar = new Map<Id, CampaignMember>();
    Map<Id, Id> apagarPorPar = new Map<Id, Id>(); // membro de N -> Id de N
    Map<Id, Par> parPorNovo = new Map<Id, Par>();
    for (Par p : pares) {
      if (p.erro != null || !membros.containsKey(p.novo.Id)) {
        continue;
      }
      parPorNovo.put(p.novo.Id, p);
      Map<Id, CampaignMember> doFica = membros.containsKey(p.fica.Id)
        ? membros.get(p.fica.Id)
        : new Map<Id, CampaignMember>();
      for (CampaignMember cmN : membros.get(p.novo.Id).values()) {
        CampaignMember cmF = doFica.get(cmN.CampaignId);
        if (cmF == null) {
          // O merge leva a inscrição; registra para o próximo par do mesmo fica.
          doFica.put(cmN.CampaignId, cmN);
          membros.put(p.fica.Id, doFica);
          continue;
        }
        Set<String> resp = respondidos.get(cmN.CampaignId);
        Boolean nRespondeu = resp != null && resp.contains(cmN.Status);
        Boolean fRespondeu = resp != null && resp.contains(cmF.Status);
        if (nRespondeu && !fRespondeu && cmF.LeadId == p.fica.Id) {
          cmF.Status = cmN.Status;
          atualizar.put(cmF.Id, new CampaignMember(Id = cmF.Id, Status = cmN.Status));
        }
        apagarPorPar.put(cmN.Id, p.novo.Id);
      }
    }

    if (!atualizar.isEmpty()) {
      List<CampaignMember> lista = atualizar.values();
      Database.SaveResult[] srs = Database.update(lista, false, AccessLevel.SYSTEM_MODE);
      for (Integer i = 0; i < srs.size(); i++) {
        if (!srs[i].isSuccess()) {
          System.debug(
            LoggingLevel.ERROR,
            'ESGDeduplicacaoLeadService: status de membro não atualizado ' +
              lista[i].Id +
              ': ' +
              mensagem(srs[i].getErrors())
          );
        }
      }
    }
    if (!apagarPorPar.isEmpty()) {
      List<Id> ids = new List<Id>(apagarPorPar.keySet());
      Database.DeleteResult[] drs = Database.delete(ids, false, AccessLevel.SYSTEM_MODE);
      for (Integer i = 0; i < drs.size(); i++) {
        if (!drs[i].isSuccess()) {
          Par p = parPorNovo.get(apagarPorPar.get(ids[i]));
          p.erro = 'Falha ao unir a inscrição em campanha: ' + mensagem(drs[i].getErrors());
        }
      }
    }
  }

  // ==================================================================
  //  Falha: Task para o dono do registro que ficaria
  // ==================================================================

  private static Task taskDeFalha(Par p) {
    Id dono = p.fica.OwnerId != null &&
      p.fica.OwnerId.getSObjectType() == User.SObjectType
      ? p.fica.OwnerId
      : p.novo.CreatedById;
    return new Task(
      Subject = ASSUNTO_TASK,
      WhoId = p.fica.Id,
      OwnerId = dono,
      Description = ('Registro que fica: ' +
        p.fica.Id +
        '\nLead novo (duplicado): ' +
        p.novo.Id +
        '\nErro: ' +
        p.erro)
        .abbreviate(32000)
    );
  }

  // ==================================================================
  //  Helpers
  // ==================================================================

  /**
   * Enfileira a unificação para depois do commit (uma chamada por transação,
   * vinda do Flow ESG_Lead_Deduplicar_Entrada).
   * @return Id do job, ou null se não havia o que enfileirar ou cota de Queueable.
   */
  public static Id agendar(List<Id> leadIds) {
    if (leadIds == null || leadIds.isEmpty()) {
      return null;
    }
    return enfileirar(new List<Id>(leadIds));
  }

  private static Id enfileirar(List<Id> ids) {
    // Em teste Apex a plataforma não permite encadear Queueable a partir de
    // outro Queueable ("Maximum stack depth"); fora de teste o encadeamento vale.
    if (Test.isRunningTest() && System.isQueueable()) {
      System.debug(LoggingLevel.INFO, 'ESGDeduplicacaoLeadService: encadeamento omitido em teste: ' + ids.size());
      return null;
    }
    if (Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
      System.debug(
        LoggingLevel.ERROR,
        'ESGDeduplicacaoLeadService: sem cota de Queueable; não unificados: ' + ids
      );
      return null;
    }
    return System.enqueueJob(new Continuacao(ids));
  }

  public static String chaveEmail(String email) {
    return email == null ? null : email.trim().toLowerCase();
  }

  private static Boolean vazio(Object v) {
    return v == null || String.valueOf(v).trim() == '';
  }

  private static String mensagem(List<Database.Error> errs) {
    List<String> ms = new List<String>();
    for (Database.Error e : errs) {
      ms.add(e.getStatusCode() + ': ' + e.getMessage());
    }
    return String.join(ms, '; ').abbreviate(2000);
  }
}
