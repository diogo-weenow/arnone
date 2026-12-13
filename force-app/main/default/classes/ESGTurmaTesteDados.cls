/**
 * ESG Academy — massa de teste compartilhada pelas fatias T3, T4 e T5 (CLICKUP-12761 a 12764).
 *
 * Cria curso no "Catálogo Instituto Global ESG", conta PJ com CNPJ válido e único, participante PF completo,
 * turma da Diretoria (Aberta, Confirmada, Não confirmada, Realizada) e vendas prontas para o fechamento:
 * PF paga em "Paga — Aguardando Turma" e PJ formalizada em "Matrícula Realizada — Aguardando Turma".
 *
 * Os métodos recebem os usuários do chamador (Diretoria com PS_Cargo_Gestor, dona da venda). A turma é criada e
 * decidida em System.runAs da Diretoria (user mode, como em ESGTurmaDecisaoTest); a massa de Oportunidade é
 * gravada "as system", como em ESGOportunidadeMatriculaTest e ESGTurmaQuorumTest. Sem SeeAllData.
 *
 * Datas da turma: início em hoje + 5 faz a data de decisão (D-10) já ter passado, então a Diretoria decide hoje
 * sem exceção. Quórum: semQuorum grava o mínimo 0 (padrão da T2 em ESGTurmaDecisaoTest) para massa que não
 * testa quórum; quem quer o quórum real (4 vagas válidas) vincula as vendas antes de confirmar.
 */
@IsTest
public class ESGTurmaTesteDados {
  public static final String CATALOGO_ESG = 'Catálogo Instituto Global ESG';
  public static final String NEGOCIACAO = 'Negociação';
  public static final String PAGA = 'Paga — Aguardando Turma';
  public static final String MATRICULA = 'Matrícula Realizada — Aguardando Turma';
  public static final String GANHO = 'Ganho';
  public static final String PERDIDO = 'Perdido';
  public static final Decimal PRECO = 1500;
  public static final Integer DIAS_ATE_INICIO = 5;

  private static Integer sequencia = 0;

  // ============================================================ catálogo, conta e participante

  /** Curso ESG ativo com preço no catálogo padrão e no "Catálogo Instituto Global ESG" (criado se não existir). */
  public static Id curso(String codigo) {
    Product2 p = new Product2(Name = 'Curso ' + codigo, ProductCode = codigo, Unidade__c = 'ESG', Family = 'Educação & Treinamento', IsActive = true);
    insert as system p;
    List<Pricebook2> cats = [SELECT Id FROM Pricebook2 WHERE Name = :CATALOGO_ESG WITH SYSTEM_MODE LIMIT 1];
    Pricebook2 catalogo;
    if (cats.isEmpty()) {
      catalogo = new Pricebook2(Name = CATALOGO_ESG, IsActive = true);
      insert as system catalogo;
    } else {
      catalogo = cats[0];
    }
    insert as system new List<PricebookEntry>{
      new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = p.Id, UnitPrice = PRECO, IsActive = true),
      new PricebookEntry(Pricebook2Id = catalogo.Id, Product2Id = p.Id, UnitPrice = PRECO, IsActive = true)
    };
    return p.Id;
  }

  /** Entrada do curso no catálogo ESG. */
  public static Id entrada(Id cursoId) {
    return entradaCompleta(cursoId).Id;
  }

  /** Entrada do curso no catálogo ESG com o preço (a VR da linha exige o preço do catálogo). */
  private static PricebookEntry entradaCompleta(Id cursoId) {
    return [
      SELECT Id, UnitPrice
      FROM PricebookEntry
      WHERE Pricebook2.Name = :CATALOGO_ESG AND Product2Id = :cursoId
      WITH SYSTEM_MODE
      LIMIT 1
    ];
  }

  /** Conta PJ com CNPJ válido e único (dígitos verificadores calculados). */
  public static Id contaPj(String nome) {
    Account a = new Account(Name = nome, CNPJ__c = cnpjValido());
    insert as system a;
    return a.Id;
  }

  /** Participante PF completo (nome, sobrenome, CPF válido, e-mail, celular) na conta informada. */
  public static Id participante(Id contaId, String sobrenome) {
    Integer n = proximo();
    Contact c = new Contact(
      FirstName = 'Ana',
      LastName = sobrenome,
      CPF__c = cpfValido(),
      Email = 'esg.teste.' + n + '.' + Math.abs(Crypto.getRandomInteger()) + '@arnone.invalid',
      MobilePhone = '119' + String.valueOf(10000000 + Math.mod(Math.abs(Crypto.getRandomInteger()), 89999999)),
      AccountId = contaId
    );
    insert as system c;
    return c.Id;
  }

  // ============================================================ turma

  /** Turma Aberta criada pela Diretoria (user mode). Chamar fora de outro runAs. */
  public static Id turma(User diretoria, Id cursoId, Integer diasAteInicio) {
    Id criada;
    System.runAs(diretoria) {
      Database.SaveResult sr = Database.insert(
        new ESG_Turma__c(Name = 'Nome provisório', ESG_Curso__c = cursoId, ESG_Data_Inicio__c = Date.today().addDays(diasAteInicio)),
        false,
        AccessLevel.USER_MODE
      );
      Assert.isTrue(sr.isSuccess(), 'Massa: a Diretoria cria a turma. Erros: ' + erros(sr.getErrors()));
      criada = sr.getId();
    }
    return criada;
  }

  /** Quórum mínimo 0 (padrão da T2 para massa que não testa quórum). */
  public static void semQuorum(List<Id> turmas) {
    List<ESG_Turma__c> us = new List<ESG_Turma__c>();
    for (Id t : turmas) {
      us.add(new ESG_Turma__c(Id = t, ESG_Quorum_Minimo__c = 0));
    }
    update as system us;
  }

  /** Registra a situação como Diretoria (user mode) e exige sucesso. Chamar fora de outro runAs. */
  public static void decidir(User diretoria, Id turmaId, String situacao) {
    System.runAs(diretoria) {
      Database.SaveResult sr = Database.update(new ESG_Turma__c(Id = turmaId, ESG_Status__c = situacao), false, AccessLevel.USER_MODE);
      Assert.isTrue(sr.isSuccess(), 'Massa: a Diretoria registra "' + situacao + '". Erros: ' + erros(sr.getErrors()));
    }
  }

  /** Turma Confirmada sem depender de vendas (quórum 0). */
  public static Id turmaConfirmada(User diretoria, Id cursoId) {
    Id t = turma(diretoria, cursoId, DIAS_ATE_INICIO);
    semQuorum(new List<Id>{ t });
    decidir(diretoria, t, 'Confirmada');
    return t;
  }

  /** Turma Confirmada que começa hoje (pode ser marcada Realizada depois que as vendas estiverem vinculadas). */
  public static Id turmaConfirmadaComecaHoje(User diretoria, Id cursoId) {
    Id t = turma(diretoria, cursoId, 0);
    semQuorum(new List<Id>{ t });
    decidir(diretoria, t, 'Confirmada');
    return t;
  }

  /** Turma Não confirmada (decisão hoje). */
  public static Id turmaNaoConfirmada(User diretoria, Id cursoId) {
    Id t = turma(diretoria, cursoId, DIAS_ATE_INICIO);
    decidir(diretoria, t, 'Não confirmada');
    return t;
  }

  /** Marca Realizada uma turma Confirmada que já começou. */
  public static void realizar(User diretoria, Id turmaId) {
    decidir(diretoria, turmaId, 'Realizada');
  }

  // ============================================================ vendas

  /**
   * Vendas PF em Negociação com a linha do curso da turma (1 vaga, desconto opcional), participante completo,
   * pagamento Pago (Pix, hoje) e turma vinculada. Desconto acima de 10% nasce aprovado pela Diretoria.
   */
  public static List<Opportunity> oppsPfNegociacao(Integer n, Id contaId, Id participanteId, Id turmaId, Id donoId, String prefixo, Decimal desconto) {
    Id cursoId = cursoDaTurma(turmaId);
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < n; i++) {
      Opportunity o = base(contaId, donoId, prefixo + ' PF ' + i, 'PF', cursoId, turmaId);
      o.ESG_Participante__c = participanteId;
      o.ESG_Situacao_Pagamento__c = 'Pago';
      o.ESG_Data_Pagamento__c = Date.today();
      o.ESG_Forma_Pagamento__c = 'Pix';
      aprovar(o, desconto);
      os.add(o);
    }
    insert as system os;
    inserirLinhas(os, cursoId, desconto);
    return os;
  }

  /** Vendas PF pagas em "Paga — Aguardando Turma" (a data da matrícula é carimbada hoje). */
  public static List<Opportunity> oppsPfPagas(Integer n, Id contaId, Id participanteId, Id turmaId, Id donoId, String prefixo, Decimal desconto) {
    List<Opportunity> os = oppsPfNegociacao(n, contaId, participanteId, turmaId, donoId, prefixo, desconto);
    mover(os, PAGA);
    return os;
  }

  /** Vendas PJ formalizadas (arquivo enviado na Opp, compromisso e data) em "Matrícula Realizada — Aguardando Turma". */
  public static List<Opportunity> oppsPjFormalizadas(Integer n, Id contaPjId, Id turmaId, Id donoId, String prefixo) {
    List<Opportunity> os = oppsPjComArquivo(n, contaPjId, turmaId, donoId, prefixo);
    formalizar(os);
    return os;
  }

  /**
   * Vendas PJ em Negociação com a linha do curso da turma e o arquivo do compromisso já enviado, ainda sem formalizar.
   * Separado de formalizar() para massas grandes caberem em contextos de limites diferentes.
   */
  public static List<Opportunity> oppsPjComArquivo(Integer n, Id contaPjId, Id turmaId, Id donoId, String prefixo) {
    Id cursoId = cursoDaTurma(turmaId);
    List<Opportunity> os = new List<Opportunity>();
    for (Integer i = 0; i < n; i++) {
      os.add(base(contaPjId, donoId, prefixo + ' PJ ' + i, 'PJ', cursoId, turmaId));
    }
    insert as system os;
    inserirLinhas(os, cursoId, null);
    List<ContentVersion> arquivos = new List<ContentVersion>();
    for (Opportunity o : os) {
      arquivos.add(arquivo(o.Id));
    }
    insert as system arquivos;
    return os;
  }

  /** Formaliza o compromisso (data de hoje) e move para "Matrícula Realizada — Aguardando Turma"; exige sucesso. */
  public static void formalizar(List<Opportunity> os) {
    List<Opportunity> us = new List<Opportunity>();
    for (Opportunity o : os) {
      us.add(new Opportunity(Id = o.Id, StageName = MATRICULA, ESG_Compromisso_Formalizado__c = true, ESG_Data_Compromisso__c = Date.today()));
    }
    exigirSucesso(Database.update(us, false, AccessLevel.SYSTEM_MODE), 'Massa: PJ formalizada em Matrícula Realizada');
  }

  /** Arquivo comum (PDF) enviado na própria Oportunidade. */
  public static ContentVersion arquivo(Id oppId) {
    return new ContentVersion(
      Title = 'ESG Teste Documento',
      PathOnClient = 'documento.pdf',
      VersionData = Blob.valueOf('documento de teste'),
      FirstPublishLocationId = oppId
    );
  }

  /** Muda a etapa de todas como sistema e exige sucesso. */
  public static void mover(List<Opportunity> os, String etapa) {
    List<Opportunity> us = new List<Opportunity>();
    for (Opportunity o : os) {
      us.add(new Opportunity(Id = o.Id, StageName = etapa));
    }
    exigirSucesso(Database.update(us, false, AccessLevel.SYSTEM_MODE), 'Massa: etapa ' + etapa);
  }

  public static String erros(List<Database.Error> es) {
    List<String> ms = new List<String>();
    for (Database.Error e : es) {
      ms.add(e.getMessage());
    }
    return String.join(ms, ' | ');
  }

  // ============================================================ apoio interno

  private static Opportunity base(Id contaId, Id donoId, String nome, String tipo, Id cursoId, Id turmaId) {
    // Curso informado direto (como a linha faria) para o filtro do lookup da turma aceitar o vínculo já na criação.
    return new Opportunity(
      RecordTypeId = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get('ESG').getRecordTypeId(),
      Name = nome,
      AccountId = contaId,
      OwnerId = donoId,
      CloseDate = Date.today().addDays(30),
      StageName = NEGOCIACAO,
      ESG_Tipo_Cliente__c = tipo,
      ESG_Curso__c = cursoId,
      ESG_Turma__c = turmaId
    );
  }

  private static void aprovar(Opportunity o, Decimal desconto) {
    if (desconto != null && desconto > 10) {
      o.ESG_Status_Aprovacao_Desconto__c = 'Aprovado';
      o.ESG_Desconto_Aprovado__c = desconto;
    }
  }

  private static void inserirLinhas(List<Opportunity> os, Id cursoId, Decimal desconto) {
    // Preço do próprio catálogo: o curso pode ter sido criado por outra classe com outro preço.
    PricebookEntry pbe = entradaCompleta(cursoId);
    List<OpportunityLineItem> linhas = new List<OpportunityLineItem>();
    for (Opportunity o : os) {
      linhas.add(new OpportunityLineItem(OpportunityId = o.Id, PricebookEntryId = pbe.Id, Quantity = 1, UnitPrice = pbe.UnitPrice, Discount = desconto));
    }
    insert as system linhas;
  }

  private static Id cursoDaTurma(Id turmaId) {
    return [SELECT ESG_Curso__c FROM ESG_Turma__c WHERE Id = :turmaId WITH SYSTEM_MODE].ESG_Curso__c;
  }

  private static void exigirSucesso(List<Database.SaveResult> rs, String contexto) {
    for (Database.SaveResult r : rs) {
      Assert.isTrue(r.isSuccess(), contexto + '. Erros: ' + erros(r.getErrors()));
    }
  }

  private static Integer proximo() {
    return ++sequencia;
  }

  private static List<Integer> digitosAleatorios(Integer quantos) {
    List<Integer> ds = new List<Integer>();
    for (Integer i = 0; i < quantos; i++) {
      ds.add(Math.mod(Math.abs(Crypto.getRandomInteger()), 10));
    }
    return ds;
  }

  private static Integer digitoVerificador(List<Integer> ds, List<Integer> pesos) {
    Integer soma = 0;
    for (Integer i = 0; i < ds.size(); i++) {
      soma += ds[i] * pesos[i];
    }
    Integer resto = Math.mod(soma, 11);
    return resto < 2 ? 0 : 11 - resto;
  }

  private static String juntar(List<Integer> ds) {
    String s = '';
    for (Integer d : ds) {
      s += String.valueOf(d);
    }
    return s;
  }

  /** CPF com dígitos verificadores válidos (evita sequências repetidas). */
  public static String cpfValido() {
    List<Integer> ds = digitosAleatorios(9);
    ds[0] = 1 + Math.mod(ds[0], 9);
    ds[8] = Math.mod(ds[0] + 3, 10);
    ds.add(digitoVerificador(ds, new List<Integer>{ 10, 9, 8, 7, 6, 5, 4, 3, 2 }));
    ds.add(digitoVerificador(ds, new List<Integer>{ 11, 10, 9, 8, 7, 6, 5, 4, 3, 2 }));
    return juntar(ds);
  }

  /** CNPJ (matriz 0001) com dígitos verificadores válidos. */
  public static String cnpjValido() {
    List<Integer> ds = digitosAleatorios(8);
    ds[0] = 1 + Math.mod(ds[0], 9);
    ds.addAll(new List<Integer>{ 0, 0, 0, 1 });
    ds.add(digitoVerificador(ds, new List<Integer>{ 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2 }));
    ds.add(digitoVerificador(ds, new List<Integer>{ 6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2 }));
    return juntar(ds);
  }
}
