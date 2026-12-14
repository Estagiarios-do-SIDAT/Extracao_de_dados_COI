USE mdb;
SET NOCOUNT ON;

--------------------------------------------------------------------------------
-- VERSAO POWER BI de queries/consulta_coi_registrados_encerrados_por_membro.sql
--
-- A regra e a da consulta de /queries, que e a fonte de verdade. Este arquivo
-- e o texto dela sem alteracao, exceto pelas adaptacoes abaixo, marcadas no
-- corpo com [POWER BI]. Se esta versao e a fonte divergirem, vale a fonte.
--
-- Adaptacoes:
--   - periodo automatico: os meses de calendario COMPLETOS anteriores ao mes
--     corrente - ate @PBI_QuantidadeMeses, a partir de @PBI_InicioMinimoBR -,
--     no lugar das datas digitadas;
--   - saida: a fonte ja devolve um unico result set, que sai sem alteracao.
--
-- Power BI: conector SQL Server, banco mdb, modo Importacao, este arquivo
-- inteiro no campo Instrucao SQL, Adicionar colunas de relacao desmarcado.
-- Somente leitura. Batch unico, sem GO.
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- [POWER BI] PERIODO AUTOMATICO
--
-- A fonte recebe o periodo digitado, em meses de calendario com fim EXCLUSIVO.
-- Aqui ele e calculado a cada atualizacao, na mesma forma:
--
--     fim    (exclusivo) = dia 1 do mes corrente, 00:00:00, horario do Brasil
--     inicio (inclusivo) = @PBI_QuantidadeMeses meses antes do fim, mas nunca
--                          antes de @PBI_InicioMinimoBR
--
-- Entram so meses COMPLETOS: o mes em andamento fica de fora. As consultas do
-- painel usam todas este MESMO periodo, para que o filtro Mes/Ano enxergue os
-- mesmos meses em todas as paginas.
--
-- @PBI_InicioMinimoBR = 01/03/2026: mes em que o novo COI passou a usar o
-- codigo de fornecedor atual, o grupo alvo de Encerrados (@COI_Novo). Marco
-- entra INTEIRO. Antes dele, os encerramentos sao do grupo antigo - outro
-- contrato, que a regra de Encerrados nao soma -, e o painel mostraria meses
-- sem Encerrados ao lado de meses com Registrados. O piso so muda se mudar o
-- grupo alvo.
--
-- @PBI_QuantidadeMeses vem do parametro QtdMesesCompletosCOI do Power Query,
-- o MESMO nas seis consultas. O Power Query troca o 12 da linha abaixo pela
-- referencia @QtdMesesCompletosCOI e executa o lote com esse parametro SQL
-- (Value.NativeQuery, sp_executesql); ver powerbi/powerbi-query.md, secao 3.
-- O 12 vale so quando o arquivo roda fora do Power BI. Nao mude o texto da
-- linha: o Power Query a localiza por ele e falha se nao a encontrar.
--------------------------------------------------------------------------------
DECLARE @PBI_QuantidadeMeses int = 12;
DECLARE @PBI_InicioMinimoBR datetime2(0) = '2026-03-01 00:00:00';

IF @PBI_QuantidadeMeses IS NULL OR @PBI_QuantidadeMeses < 1
    THROW 50001, N'[POWER BI] QtdMesesCompletosCOI deve ser um inteiro positivo.', 1;

DECLARE @PBI_HojeBR date =
    CONVERT(date, DATEADD(HOUR, -3, SYSUTCDATETIME()));
DECLARE @PBI_FimBR datetime2(0) =
    CONVERT(datetime2(0), DATEFROMPARTS(YEAR(@PBI_HojeBR), MONTH(@PBI_HojeBR), 1));
-- Fim e piso sao dias 1: "n meses antes do fim depois do piso" equivale a
-- "n menor que os meses entre piso e fim", e esta forma nao estoura o
-- DATEADD quando n e muito grande.
DECLARE @PBI_InicioBR datetime2(0) =
    CASE WHEN @PBI_QuantidadeMeses < DATEDIFF(MONTH, @PBI_InicioMinimoBR, @PBI_FimBR)
         THEN DATEADD(MONTH, -@PBI_QuantidadeMeses, @PBI_FimBR)
         ELSE @PBI_InicioMinimoBR END;


/*
================================================================================
COI - REGISTRADOS x ENCERRADOS pelo COI, por MEMBRO e por mes
================================================================================

Para cada mes do periodo e cada pessoa ou conta, quantos chamados ela
REGISTROU e quantos ela ENCERROU - as duas series lado a lado, com a
classificacao da conta (membro do grupo COI, pessoa fora do grupo, conta
tecnica/automacao).

Saida: UM unico result set.
    Ano, Mes, MesAno, MembroUUID, MembroUserID, Membro, TipoConta,
    Registrados, Encerrados, EncerradosComoResponsavel

    Uma linha por (mes, conta) com ao menos um registro ou um encerramento.
    Com @MostrarDiagnostico = 1, um segundo result set lista, chamado a
    chamado, a quem cada encerramento foi atribuido e por qual evento.

AS DUAS SERIES SAO CALCULADAS SEPARADAMENTE, cada uma com a sua regra e a sua
data - exatamente como em consulta_coi_registrados_encerrados_diario.sql, da
qual esta consulta e a contrapartida "por membro":

    Registrados  populacao: regra canonica de Registrados (bloco abaixo,
                 IDENTICO byte a byte ao das consultas de Registrados).
                 Data: DataRegistroCOI.
                 Atribuicao: quem REGISTROU = call_req.log_agent (o campo
                 "Relatado por"), a mesma definicao de RegistradorUUID no
                 detalhe e de consulta_coi_registrados_por_registrador.sql.
                 Num chamado TRANSFERIDO para o COI, quem abriu e de outra fila;
                 por isso a coluna TipoConta existe.

    Encerrados   populacao: regra oficial de Encerrados, LITERALMENTE a de
                 consulta_coi_encerrados.sql (close_date no periodo, I/R,
                 CL/CLUNRSLV, grupo ATUAL = @COI_GrupoAlvo valido).
                 Data: close_date.
                 Atribuicao: duas, nas duas colunas abaixo - pelo RESPONSAVEL
                 (EncerradosComoResponsavel, o indicador) e por quem
                 EXECUTOU o encerramento (Encerrados, auditoria).

    EncerradosComoResponsavel e a mesma populacao de Encerrados atribuida pelo
    RESPONSAVEL (call_req.assignee, a coluna [Responsável] de
    consulta_coi_encerrados.sql) - a convencao da "Consulta para Auditoria" e
    da tabela por analista do relatorio do fornecedor (Historico Mestre, secoes
    56 e 62). E A SERIE DO INDICADOR: a pagina Por Membro do painel usa
    EncerradosComoResponsavel, com o rotulo "Encerrados". Conferido contra os
    relatorios do fornecedor de 09/03 a 31/03/2026 e de junho/2026: mesmo
    responsavel em 471 de 471 e 612 de 612 chamados comuns, e a tabela por
    analista reproduzida nome a nome. A coluna Encerrados (quem executou o
    encerramento) fica para auditoria e comparacao e nao alimenta o indicador.

    Um mesmo chamado pode contar em Registrados para uma pessoa e em
    Encerrados para outra, so numa das series, ou em nenhuma. As somas de cada
    serie fecham com o detalhe correspondente para o mesmo periodo:
        SUM(Registrados) = linhas de consulta_coi_registrados_detalhe.sql
        SUM(Encerrados)  = linhas de consulta_coi_encerrados.sql
        SUM(EncerradosComoResponsavel) = linhas de consulta_coi_encerrados.sql

QUEM EXECUTOU O ENCERRAMENTO (coluna Encerrados, auditoria) - e por que NAO e
o "Responsavel"

    call_req.assignee (a coluna [Responsável] de consulta_coi_encerrados.sql) e
    o responsavel ATUAL do chamado, nao quem executou o encerramento. Medido em
    01/04/2026 a 01/10/2026 (grupo COI_Novo, 3.558 encerrados), o autor do
    evento que encerrou difere do assignee em 755 deles (21%):
    nos encerramentos automaticos depois da homologacao, por exemplo, o
    assignee continua sendo o analista e quem fechou foi a conta de automacao.

    O SDM registra o encerramento de duas formas, medidas na mesma amostra:
      - evento CL no proprio segundo do close_date ("Status alterado de ... para
        'Resolvido, concluido'" ou "... 'Nao resolvido, fechado'"): 1.062
        chamados;
      - evento SOLN (registro da solucao) de 1 segundo a alguns minutos antes do
        close_date, sem evento de status no fechamento: cerca de 2.250 chamados.

    REGRA: o encerramento e atribuido ao analista (act_log.analyst) do ULTIMO
    evento de status ou de solucao do chamado - tipos CL, ST, CLREQ, RE, RO,
    SOLN - gravado ATE o close_date. Desempate determinístico: system_time
    decrescente e act_log.id decrescente (o id e a ordem de gravacao no SDM).
    O diagnostico mostra o tipo do evento usado e a distancia ate o close_date.

    ISTO NAO E A REGRA DE ENCERRADOS QUE A SECAO 62 DO HISTORICO DERRUBOU. Aquela
    usava o act_log para decidir a POPULACAO (o grupo no encerramento) e foi
    substituida pelo grupo ATUAL. Aqui a populacao continua sendo a da regra
    oficial; o act_log so diz a QUEM cada encerramento ja apurado e atribuido,
    sem parse de texto (le apenas type, system_time e analyst).

TipoConta - classificacao da conta, fora de qualquer contagem
    'Conta técnica / automação'  userid usr_automacoes ou sesuc_auto, ou userid
                                 ou nome contendo SERVICEDESK / SERVICE DESK -
                                 as tres contas tecnicas que o projeto ja
                                 reconhece (consulta_coi_registrados_total_com_tecnicos.sql)
    'Membro do grupo COI'        pessoa que consta HOJE em grpmem de @COI_Novo
                                 ou de @COI_Antigo
    'Fora do grupo COI'          pessoa que nao consta hoje em nenhum dos dois
    'Não identificado'           chamado sem log_agent, encerramento sem evento,
                                 encerramento sem responsavel (assignee nulo),
                                 ou UUID sem contato em ca_contact
    LIMITE: grpmem guarda a composicao ATUAL. Quem saiu da equipe aparece como
    'Fora do grupo COI' nos meses em que ainda era membro, assim como analistas
    que o relatorio do fornecedor lista no COI e que nao constam hoje em
    grpmem. TipoConta nao filtra o indicador.

CONTAGEM POR CHAMADO
    Cada chamado entra UMA vez em cada serie: #Registrados e #EncerradosCOI tem
    uma linha por chamado, e cada linha recebe UMA conta (log_agent, ou o
    analista de UM evento escolhido por TOP (1)). A soma das contas e o total.

O BLOCO CANONICO
    O bloco canonico de Registrados, entre os seus marcadores de inicio e de
    fim, e copiado sem alteracao de consulta_coi_registrados_encerrados_diario.sql. O texto
    interno do bloco ainda cita "SETE consultas": esta e a oitava a usa-lo, e o
    texto nao foi mudado para nao alterar o SHA256 conferido nas demais.

Somente leitura. Batch unico. Nao existe GO neste arquivo.
================================================================================
*/

--------------------------------------------------------------------------------
-- [0] PARAMETROS
--
-- Datas em horario do Brasil. Intervalo SEMIABERTO: >= inicio e < fim.
-- Nao usar 23:59:59 como fim: o chamado do ultimo segundo do dia ficaria de fora.
--
-- open_date e close_date em dbo.call_req sao epoch UTC em segundos (int).
-- Brasil = UTC-3 fixo (sem horario de verao desde 2019).
--------------------------------------------------------------------------------
DECLARE @HorasBrasilParaUTC int = 3;
DECLARE @Epoch datetime2(0) = '1970-01-01 00:00:00';

-- [POWER BI] Periodo automatico, calculado no inicio do arquivo.
DECLARE @InicioBR datetime2(0) = @PBI_InicioBR;   -- inclusivo
DECLARE @FimBR    datetime2(0) = @PBI_FimBR;      -- EXCLUSIVO

-- [POWER BI] Atualizacao incremental. O Power BI executa esta consulta uma vez
-- por particao mensal; a funcao 'Executar consulta COI' do modelo troca as
-- duas linhas @PBI_Particao* abaixo por @RangeStart e @RangeEnd (parametros
-- RangeStart e RangeEnd, horario do Brasil, semiabertos). Fora do Power BI
-- ficam NULL e o periodo e exatamente a janela acima. Com particao, o periodo
-- e a intersecao da particao com a janela: particao fora da janela (mes
-- corrente, meses antes de @PBI_InicioMinimoBR) sai vazia. Os meses sao
-- inteiros nos dois lados, entao nenhum mes fica dividido entre particoes.
DECLARE @PBI_ParticaoInicio datetime2(0) = NULL;
DECLARE @PBI_ParticaoFim    datetime2(0) = NULL;
DECLARE @JanelaInicioBR datetime2(0) = @InicioBR;   -- inicio da janela, sem particao
IF @PBI_ParticaoInicio > @InicioBR SET @InicioBR = @PBI_ParticaoInicio;
IF @PBI_ParticaoFim    < @FimBR SET @FimBR = @PBI_ParticaoFim;
IF @FimBR < @InicioBR SET @InicioBR = @FimBR;   -- particao fora da janela: vazio, sem data alem de 2038 no epoch

DECLARE @InicioEpoch int = DATEDIFF(SECOND, @Epoch, DATEADD(HOUR, @HorasBrasilParaUTC, @InicioBR));
DECLARE @FimEpoch    int = DATEDIFF(SECOND, @Epoch, DATEADD(HOUR, @HorasBrasilParaUTC, @FimBR));
-- AbertoAntesDoPeriodo compara com o inicio da JANELA, nunca com o da particao.
DECLARE @JanelaInicioEpoch int = DATEDIFF(SECOND, @Epoch, DATEADD(HOUR, @HorasBrasilParaUTC, @JanelaInicioBR));

-- Identidade do COI por UUID. Usada no filtro de ENCERRADOS e na classificacao
-- 'Membro do grupo COI'. A regra de Registrados NAO usa UUID: decide por nome
-- historico.
DECLARE @COI_Antigo varbinary(16) = 0xDA7095D797E3FE498A62B79CB7EAED15;  -- 'Contrato 7/2023 - COI'
DECLARE @COI_Novo   varbinary(16) = 0x3C11B3A9EBCE5D498E2F7D7FF385F967;  -- 'COI'

-- Grupo alvo de ENCERRADOS. UM grupo por apuracao: producao/contrato vigente ->
-- @COI_Novo. NAO somar os dois, NAO inferir pela data (os grupos coexistiram).
-- Ver o cabecalho de consulta_coi_encerrados.sql.
DECLARE @COI_GrupoAlvo varbinary(16) = @COI_Novo;

-- 0 = apenas o resultado por membro (uso normal).
-- 1 = acrescenta um result set com a atribuicao de cada encerramento.
DECLARE @MostrarDiagnostico bit = 0;

--------------------------------------------------------------------------------
-- INICIO REGRA CANONICA DE REGISTRADOS COI
--
-- Bloco IDENTICO, byte a byte, nas SETE consultas de Registrados:
--     INDICADORES
--       consulta_coi_registrados_mensal.sql
--       consulta_coi_registrados_encerrados_diario.sql
--       consulta_coi_registrados_por_hora.sql
--     AUDITORIA
--       consulta_coi_registrados_detalhe.sql
--       consulta_coi_registrados_por_registrador.sql
--       consulta_coi_registrados_por_evidencia.sql
--       consulta_coi_registrados_validacao.sql
--
-- Conferir com SHA256 do trecho entre os marcadores. Nao basta parecerem iguais.
--
-- A REGRA
--
--   Um SDM e Registrado pelo COI quando ENTRA NO COI PELA PRIMEIRA VEZ NA VIDA
--   do chamado. Cada SDM produz UMA data:
--
--       DataRegistroCOI
--
--   e os indicadores mensal, diario e por hora sao agrupados por ela - NAO por
--   call_req.open_date. Um SDM conta UMA vez. Reentrada nao gera novo registro.
--
-- O QUE MUDOU: O INIT DEIXOU DE SER A EVIDENCIA PRINCIPAL
--
--   A versao anterior consultava primeiro o '%GROUP=' do evento INIT e, se ele
--   fosse alias do COI, fixava DataRegistroCOI = open_date sem olhar a cadeia.
--   Isso foi REFUTADO por dados: existem chamados cujo INIT declara '10-COI' e
--   cuja primeira mudanca real de grupo prova que eles estavam em OUTRA fila.
--
--       1686505  INIT='10-COI'  aberto 18/03 22:08:45
--                1o evento: GESTAO DE SUPORTE REMOTO -> COI  em 22:09:37
--
--   O chamado nao foi aberto no COI as 22:08:45. Ele ENTROU no COI as 22:09:37.
--   O INIT carrega o grupo PEDIDO no template da automacao, que pode nao ser o
--   grupo em que o chamado efetivamente nasceu.
--
--   Por isso a hierarquia se inverteu. O INIT continua no resultado, como
--   evidencia AUXILIAR e auditavel (colunas GrupoInit e
--   InitConsistenteComReconstrucao), mas NAO decide mais a data.
--
-- HIERARQUIA DE EVIDENCIA - determinista, uma evidencia por SDM
--   (AUTOMACAO_TASK_SCHEDULER entra como ULTIMO ramo; ver PRECEDENCIA)
--
--   1. CADEIA REAL DE MUDANCAS DE GRUPO - evidencia principal
--
--      ABERTO_NO_COI_CADEIA
--          a ORIGEM do primeiro evento real de grupo pertence ao universo
--          logico COI -> DataRegistroCOI = open_date
--          Nao havendo mudanca de grupo anterior, o chamado ja estava no COI
--          antes da primeira transferencia observada.
--
--      TRANSFERIDO_PARA_COI
--          a origem do primeiro evento e legivel e NAO e COI: o chamado nasceu
--          fora -> DataRegistroCOI = primeiro evento cujo DESTINO e COI
--
--      JA_ESTAVA_NO_COI_HISTORICO
--          a origem do primeiro evento e 'CONTRATO 7/2023 - COI', o chamado foi
--          aberto ANTES da transicao, o %GROUP= do INIT nao aponta fila nao-COI
--          e nao ha ancora de grupo ilegivel antes do primeiro evento legivel
--          -> DataRegistroCOI = open_date
--
--          Esse nome e o rotulo POSTERIOR da fila que, antes da transicao, se
--          chamava 'COI'. O act_log grava o nome vigente NO INSTANTE DO EVENTO,
--          entao um chamado de 2023 que so se move em 2026 tem o evento gravado
--          com o nome novo da fila velha. Ler isso como "entrou no COI agora"
--          apaga a entrada historica e joga o SDM para outro mes.
--
--          Caso 1419597: aberto em 2023-05-29, primeiro evento em jun/2026 com
--          origem 'CONTRATO 7/2023 - COI' e destino 'COI'. A primeira entrada e
--          2023, nao junho de 2026.
--
--          AS DUAS TRAVAS, e por que existem. A origem so prova que o SDM estava
--          naquela fila IMEDIATAMENTE ANTES da transferencia - nao que estava la
--          desde a abertura. Entre a abertura e o primeiro evento observavel
--          pode ter havido movimentacao que o log nao mostra. Entao:
--
--            1. se o %GROUP= do INIT nomeia uma fila NAO-COI, ele e evidencia
--               direta e contemporanea de que o chamado nasceu fora. Datar em
--               open_date afirmaria um nascimento que o proprio registro de
--               abertura nega -> CONTRADICAO_INIT_x_CADEIA, ressalva.
--
--               A compatibilidade aqui e TEMPORAL, nao apenas nominal. Para
--               abertura anterior a transicao, so 'COI' e '10-COI' sao INIT
--               compativeis - e '10-COI' entra porque tem evento operacional
--               real desde 13/02/2026. 'CONTRATO 7/2023 - COI' NAO e: esse nome
--               so passa a existir NA transicao, e o INIT e escrito na criacao.
--               Encontra-lo num chamado aberto antes e anomalia a auditar, nao
--               evidencia de pertencimento
--               -> INIT_CONTRATO_INCOMPATIVEL_COM_DATA_ABERTURA, ressalva.
--
--               Note que #AliasInit NAO serve de trava aqui, embora sirva a
--               auditoria geral do rotulo: ela inclui o nome do contrato, e
--               usa-la deixaria passar exatamente o caso anomalo.
--            2. se existe ancora de grupo ILEGIVEL antes do primeiro evento
--               legivel, esse evento pode nao ser o primeiro da vida, e a
--               origem dele nao descreve a abertura
--               -> SEM_RECONSTRUCAO_EVENTO_ILEGIVEL, ressalva.
--
--          Isto NAO devolve o INIT ao topo da hierarquia. Ele nao escolhe data
--          em ramo nenhum; aqui ele so IMPEDE uma inferencia que o contradiz.
--
--      ENTRADA_DEMONSTRAVEL_DESTINO
--          a origem do primeiro evento nao prova a primeira entrada, mas existe
--          evento com DESTINO COI -> DataRegistroCOI = esse evento
--
--          A origem pode falhar de duas maneiras, e as duas caem aqui:
--            ilegivel no TEXTO      "'' -> COI" (caso 1686579)
--            ilegivel no SIGNIFICADO origem 'CONTRATO 7/2023 - COI' em chamado
--                                    aberto DENTRO da janela de renomeacao, em
--                                    que nao se sabe sob que nome aquele UUID
--                                    operava
--
--          Nos dois casos a ENTRADA e demonstravel naquele instante, e so a
--          antecipacao para open_date e que fica impedida - antecipar seria
--          afirmar um nascimento que o log nao mostra.
--
--   2. FALLBACK DE ESTADO - autorizado pelo gerente, SO sem cadeia utilizavel
--
--      ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL
--          nenhum evento de grupo em toda a vida, e group_id atual = COI novo
--          -> DataRegistroCOI = open_date
--          "sem log de mudanca, considerar a fila em que o chamado permaneceu"
--
--      ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL_HISTORICO
--          nenhum evento de grupo, group_id atual = COI antigo, e o chamado foi
--          aberto ANTES da transicao -> DataRegistroCOI = open_date
--          Reconstrucao historica: quando ele nasceu, aquele UUID se chamava
--          'COI' e era a fila do COI.
--
--   3. FORA DO INDICADOR, mas VISIVEL em #RegRessalvas
--
--      SEM_RECONSTRUCAO_EVENTO_ILEGIVEL
--          existe evento com ancora de grupo, mas NENHUM legivel. Nao se pode
--          reconstruir a cadeia - e nao se pode cair no fallback, porque houve
--          movimentacao. Contar aqui seria afirmar permanencia onde houve
--          movimento que nao sabemos ler.
--
--      CONTRADICAO_INIT_x_CADEIA
--          a origem historica sugere pertencimento ao COI, mas o %GROUP= do
--          INIT nomeia explicitamente uma fila nao-COI. As duas evidencias se
--          contradizem e a entrada correta nao e demonstravel. Vai para
--          auditoria em vez de receber open_date inventado.
--
--      INIT_CONTRATO_INCOMPATIVEL_COM_DATA_ABERTURA
--          o chamado abriu ANTES da transicao mas o %GROUP= do INIT ja traz
--          'CONTRATO 7/2023 - COI', nome que a fila so recebeu DEPOIS. O
--          registro de abertura nao pode conhecer um nome futuro: ou a linha
--          INIT nao descreve a criacao, ou a data de abertura nao e a que
--          parece. Qualquer das duas invalida a inferencia historica.
--
--      AMBIGUO_JANELA_TRANSICAO
--          abertura DENTRO da janela de renomeacao E nenhuma entrada
--          demonstravel em fila COI. Duas formas:
--            sem cadeia, group_id atual = COI antigo - o UUID antigo sozinho
--              nao data a abertura ali;
--            com cadeia cuja origem e 'CONTRATO 7/2023 - COI' mas sem nenhum
--              evento com destino COI.
--
--          A ressalva EXIGE ausencia de entrada demonstravel. Ela existe para o
--          caso "nao sei SE entrou", nao para "nao sei QUANDO entrou". Havendo
--          evento com destino em fila COI, o SDM entra pelo ramo
--          ENTRADA_DEMONSTRAVEL_DESTINO, datado nesse evento.
--
--      NAO_ENTRA
--          cadeia existe e nunca toca o COI, ou estado atual nao e COI.
--          Descartado antes de #RegBase.
--
--   A ordem importa: a cadeia real e consultada PRIMEIRO e vence sempre. O
--   fallback so e alcancado quando nao existe NENHUM evento de grupo.
--
-- UNIVERSO LOGICO COI NOS EVENTOS REAIS
--
--   Aceitos:      COI      e  10-COI
--   NAO aceito:   CONTRATO 7/2023 - COI
--
--   '10-COI' entra porque a serie temporal provou que sua atuacao operacional
--   real ficou restrita ao periodo de transicao:
--
--       como destino: 2026-02-13 16:45:06  ate  2026-03-18 19:29:11
--       como origem : 2026-02-27 16:40:06  ate  2026-03-18 20:35:51
--
--   Nenhum evento real com '10-COI' depois disso. Ele foi, temporariamente, o
--   nome da fila do COI - e nesse intervalo transferir para '10-COI' era
--   transferir para o COI.
--
--   'CONTRATO 7/2023 - COI' e ASSIMETRICO, e essa e a correcao mais importante
--   desta regra. Ele vale conforme a POSICAO que ocupa no evento:
--
--     como DESTINO, depois da transicao        NAO cria entrada
--         'OUTRA FILA' -> 'CONTRATO 7/2023 - COI' e movimentacao para a fila do
--         contrato ENCERRADO. Nao e entrada no COI corrente. Por isso o nome
--         NAO esta em #AliasCOI, que so decide destino.
--
--     como ORIGEM, em chamado aberto ANTES da transicao   PROVA pertencimento
--         'CONTRATO 7/2023 - COI' -> 'COI' diz que, imediatamente antes dessa
--         transferencia, o SDM ja estava na fila que naquela epoca se chamava
--         'COI'. Ele ja era do universo logico COI. A primeira entrada e a
--         abertura, nao essa transferencia.
--
--   A assimetria existe porque um evento POSTERIOR a renomeacao registra a
--   origem pelo nome vigente NAQUELE momento. Logo, o primeiro evento historico
--   disponivel pode mostrar o nome NOVO de uma fila na qual o chamado ja estava
--   ANTES da renomeacao.
--
--   Nenhuma linha antiga do act_log e alterada: as linhas gravadas antes da
--   troca continuam com o nome antigo. O que muda e o nome usado pelas linhas
--   gravadas DEPOIS. Ler origem e destino com o mesmo criterio confunde as duas
--   coisas.
--
--   RESTRICAO: a leitura da origem exige abertura ANTES da transicao. Um chamado
--   aberto DEPOIS dela cujo primeiro evento parte de 'CONTRATO 7/2023 - COI'
--   nasceu mesmo na fila do contrato encerrado - ali o nome nao e rotulo
--   retroativo, e a fila de verdade. Esse cai nos ramos normais de entrada por
--   destino. Aberto DENTRO da janela: ressalva.
--
--   O nome 'COI' vale nos DOIS lados da troca. Ele mudou de UUID, mas nao de
--   significado de negocio: dos dois lados ele designa a fila do COI. Como o
--   indicador mede primeira entrada no universo logico COI, e nao pertencimento
--   a um UUID, a troca de identidade do nome nao altera o indicador.
--
-- JANELA DE TRANSICAO
--
--       (2026-03-18 20:35:51 , 2026-03-18 21:48:58]
--
--   Extremos medidos: ultima aparicao operacional de '10-COI' e primeira de
--   'CONTRATO 7/2023 - COI'. Como max(10-COI) < min(CONTRATO), nao ha
--   intercalamento entre os dois nomes.
--
--   A janela impede INFERENCIA, nunca apaga EVIDENCIA. Dentro dela nao se sabe
--   sob que nome o UUID antigo operava, entao nao se pode inferir pertencimento
--   a partir da origem nem do estado atual - mas um evento com destino em fila
--   COI continua provando a entrada, e com instante conhecido.
--
--   Por isso ela so exclui quando NAO ha entrada demonstravel. Confundir as
--   duas coisas faria a regra responder "nao sei se entrou" quando o log diz
--   "entrou as 21:48:58, so nao sei se ja estava antes".
--
-- REENTRADAS - uma contagem por SDM
--
--   DataRegistroCOI e a PRIMEIRA entrada da vida. A busca varre a vida inteira
--   do chamado, sem recorte de janela; so depois a janela filtra. Se o SDM
--   entrou no COI em janeiro, saiu e voltou em fevereiro, ele e de janeiro e
--   nao reaparece em fevereiro.
--
--   Movimentos COI -> 10-COI e 10-COI -> COI sao movimentacao INTERNA do
--   universo logico e nao geram entrada nova: ambos os nomes estao em
--   #AliasCOI, entao a origem do primeiro evento ja e COI e o SDM fica com
--   open_date pelo ramo ABERTO_NO_COI_CADEIA.
--
-- CANDIDATOS - por EVENTO, nunca por idade do chamado
--
--   Para uma DataRegistroCOI cair dentro da janela, so existem dois caminhos:
--
--     A) o chamado ABRIU dentro da janela (nasceu no COI, entrou nela, ou caiu
--        no fallback de estado - todos dao DataRegistroCOI = open_date);
--     B) houve ENTRADA no COI dentro da janela, qualquer que seja a idade.
--
--   Entao o universo e A UNIAO B. Um chamado aberto ha dois anos em outro
--   nucleo, transferido ao COI ontem, entra por B - sem horizonte de abertura.
--
--   Isto NAO e otimizacao: e a diferenca entre "primeira entrada da vida" e
--   "primeira entrada entre os chamados que resolvemos carregar". Um recorte
--   por open_date nao pode ser validado por contador nenhum, porque o que ele
--   exclui fica de fora ANTES de existir para ser contado.
--
-- IDENTIDADE HISTORICA - por texto, nunca por UUID atual
--
--   O act_log grava o grupo por NOME textual historico. Resolver esse nome
--   contra o cadastro ATUAL reescreve o passado com o presente. Por isso os
--   eventos sao decididos por tabela EXPLICITA de aliases, e nao por JOIN em
--   ca_contact nem por LIKE '%COI%'. O UUID so aparece no fallback, que e
--   justamente o ramo em que nao ha texto historico para ler.
--
-- CONTAS TECNICAS: ONDE ENTRAM E ONDE NAO ENTRAM
--
--   ServiceDesk, usr_automacoes e sesuc_auto sao compartilhadas com outros
--   nucleos. Um NOME DE CONTA, sozinho, continua nao provando pertencimento ao
--   COI, e continua nao existindo ramo que conte um chamado so porque ele foi
--   aberto por conta tecnica.
--
--   O que mudou: a modalidade Task Scheduler / SESUC, informada oficialmente
--   pela gestao, e definida por uma TRINCA - interface CMD, %FROM_USERID=
--   servicedesk e %GROUP= dentro de uma lista fechada de filas. A conta e
--   apenas UM dos tres termos, e nenhum dos tres basta sozinho.
--
--   Para Zabbix, log_agent = usr_automacoes participa APENAS da coluna
--   informativa TipoAutomacaoCOI. Nao decide pertencimento nem data: os
--   chamados do Zabbix ja entram pela cadeia real, porque nascem no COI.
--
-- AUTOMACOES OFICIAIS - tres modalidades informadas pela gestao
--
--   A regra deixou de depender EXCLUSIVAMENTE de passagem pela fila COI. O
--   motivo e factual: o Task Scheduler registra direto na fila do NSTI ou do
--   fornecedor, e esses chamados nunca produzem evento de grupo com origem ou
--   destino no COI. Antes, eles nao existiam para o indicador.
--
--   1. TASK SCHEDULER / SESUC     -> DECIDE pertencimento
--
--      Criterio oficial, os tres termos ao mesmo tempo:
--          primeiro log 'Criado via interface CMD'
--          %FROM_USERID= servicedesk
--          %GROUP= em #GrupoTaskSched (lista oficial fechada, [R1c])
--
--      Evidencia propria: AUTOMACAO_TASK_SCHEDULER, com
--      DataRegistroCOI = open_date. O rotulo NAO afirma entrada na fila COI -
--      afirma registro por automacao oficial do COI em fila de destino. Por
--      isso e rotulo separado, e nao reuso de ABERTO_NO_COI_*.
--
--   2. ZABBIX MONITOR             -> so CLASSIFICA
--
--      log_agent = usr_automacoes e type = 'I'. Os exemplos oficiais ja entram
--      pela cadeia (ABERTO_NO_COI_CADEIA): o Zabbix abre no COI e o COI
--      transfere adiante. Nada aqui cria linha nova nem altera data.
--
--      O campo 'Relatado por' da tela corresponde a log_agent.
--      call_req.customer varia entre contas de infraestrutura e NAO e criterio.
--
--   3. ROBO COI / COPILOT STUDIO  -> so CLASSIFICA
--
--      Os exemplos oficiais ja entram pela cadeia ou pelo grupo atual. A
--      assinatura usada aqui e EVIDENCIA TECNICA OBSERVADA, e nao criterio de
--      negocio declarado pela gestao: interface CMD, DUAS ocorrencias de
--      %FROM_USERID= e presenca de %TYPE=, quase sempre com %GROUP=COI.
--
--      %FROM_USERID= gravado NAO e vazio: contem a matricula do solicitante,
--      ou uma conta tecnica. O modelo em branco mostrado pela gestao e marcador
--      de template, nao o valor armazenado.
--
--      Por ser correlacao observada, ela alimenta SOMENTE a coluna informativa
--      TipoAutomacaoCOI. Nenhum chamado entra, sai ou muda de data por causa
--      dela.
--
--   TipoAutomacaoCOI explica a ORIGEM do registro. EvidenciaRegistroCOI explica
--   POR QUE e QUANDO o chamado entrou no indicador. Sao independentes.
--
-- PRECEDENCIA ENTRE CADEIA, AUTOMACAO, FALLBACK E HISTORICO
--
--   1. cadeia real de eventos de grupo    ABERTO_NO_COI_CADEIA,
--                                         JA_ESTAVA_NO_COI_HISTORICO,
--                                         TRANSFERIDO_PARA_COI,
--                                         ENTRADA_DEMONSTRAVEL_DESTINO
--   2. travas e ressalvas de historico e da janela de transicao
--   3. fallback de estado por grupo atual ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL,
--                                         ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL_HISTORICO
--   4. automacao Task Scheduler           AUTOMACAO_TASK_SCHEDULER
--
--   A automacao e o ULTIMO recurso, deliberadamente. Assim nenhum chamado que
--   ja contava por cadeia, historico ou grupo atual muda de evidencia ou de
--   data: os ramos anteriores disparam primeiro. A automacao so alcanca quem
--   antes terminava em NAO_ENTRA.
--
--   Consequencia aceita: se a cadeia esta ilegivel (ancora de grupo sem nenhum
--   evento legivel), o chamado permanece na ressalva
--   SEM_RECONSTRUCAO_EVENTO_ILEGIVEL mesmo sendo elegivel por automacao.
--   Preferiu-se nao deixar a automacao apagar uma ressalva existente. Quantos
--   casos sao, a consulta de validacao mede - nao se supoe.
--------------------------------------------------------------------------------

-- [R0] Identidade da fila COI e janela de transicao.
--      Nomes proprios (@COI_UUID_*) para nao colidir com @COI_Antigo/@COI_Novo
--      que alguns arquivos ja declaram para o lado de Encerrados.
DECLARE @COI_UUID_Antigo varbinary(16) = 0xDA7095D797E3FE498A62B79CB7EAED15;  -- hoje 'CONTRATO 7/2023 - COI'
DECLARE @COI_UUID_Novo   varbinary(16) = 0x3C11B3A9EBCE5D498E2F7D7FF385F967;  -- hoje 'COI'

DECLARE @TransIniBR datetime2(0) = '2026-03-18 20:35:51';  -- ultimo evento real '10-COI'
DECLARE @TransFimBR datetime2(0) = '2026-03-18 21:48:58';  -- 1o evento real 'CONTRATO 7/2023 - COI'
-- Conta tecnica do Zabbix, resolvida por userid e nunca por UUID fixo. Serve
-- exclusivamente a coluna informativa TipoAutomacaoCOI. Se a conta nao existir,
-- fica NULL e a classificacao apenas nao marca Zabbix - nenhum chamado entra
-- ou sai por causa disso.
DECLARE @UUID_UsrAutomacoes varbinary(16) = (
    SELECT TOP (1) k.contact_uuid FROM dbo.ca_contact AS k
    WHERE k.userid COLLATE Latin1_General_CI_AI = N'usr_automacoes');

DECLARE @TransIniEpoch int = DATEDIFF(SECOND, @Epoch, DATEADD(HOUR, @HorasBrasilParaUTC, @TransIniBR));
DECLARE @TransFimEpoch int = DATEDIFF(SECOND, @Epoch, DATEADD(HOUR, @HorasBrasilParaUTC, @TransFimBR));

-- [R1] Universo logico COI nos EVENTOS REAIS de grupo. Tabela explicita.
--      'CONTRATO 7/2023 - COI' NAO esta aqui: ver o bloco de documentacao.
IF OBJECT_ID('tempdb..#AliasCOI') IS NOT NULL DROP TABLE #AliasCOI;
CREATE TABLE #AliasCOI (nome_norm nvarchar(200) COLLATE DATABASE_DEFAULT NOT NULL PRIMARY KEY);
INSERT INTO #AliasCOI (nome_norm) VALUES (N'COI'), (N'10-COI');

-- [R1b] Nomes considerados COI APENAS para auditar o %GROUP= do INIT. Inclui o
--       nome do contrato antigo porque aqui o objetivo e medir consistencia do
--       rotulo, nao decidir pertencimento. Esta tabela NAO entra em nenhuma
--       decisao de DataRegistroCOI.
IF OBJECT_ID('tempdb..#AliasInit') IS NOT NULL DROP TABLE #AliasInit;
CREATE TABLE #AliasInit (nome_norm nvarchar(200) COLLATE DATABASE_DEFAULT NOT NULL PRIMARY KEY);
INSERT INTO #AliasInit (nome_norm) VALUES (N'COI'), (N'10-COI'), (N'CONTRATO 7/2023 - COI');

-- [R1c] Filas oficiais do Task Scheduler / SESUC, exatamente como a gestao
--       informou. A lista e FECHADA: %GROUP= fora dela NAO entra pela
--       automacao, ainda que o chamado seja 'Criado via interface CMD' por
--       servicedesk.
--
--       Os nomes estao SEM ACENTO de proposito. Todo o bloco e ASCII e a
--       comparacao usa Latin1_General_CI_AI, accent-insensitive: 'NSTI
--       SEGURANCA' casa com o nome gravado com cedilha e 'NSTI APLICACAO' casa
--       com o gravado com til. Os valores tambem chegam em caixa alta, porque
--       #RegInitTag ja aplica UPPER.
--
--       '10-COI' e o nome historico do COI e NAO esta na lista oficial. Isso e
--       proposital: chamados assim entram - quando entram - pela cadeia real,
--       e nao pela automacao.
IF OBJECT_ID('tempdb..#GrupoTaskSched') IS NOT NULL DROP TABLE #GrupoTaskSched;
CREATE TABLE #GrupoTaskSched (nome_norm nvarchar(200) COLLATE DATABASE_DEFAULT NOT NULL PRIMARY KEY);
INSERT INTO #GrupoTaskSched (nome_norm) VALUES
    (N'FORNECEDORES - A2B'),
    (N'FORNECEDORES - AMM'),
    (N'FORNECEDORES - BULL'),
    (N'FORNECEDORES BULL - 41/2022 - G1 - FA1/FA2'),
    (N'FORNECEDORES BULL - 41/2022 - G2 - FB1'),
    (N'FORNECEDORES BULL - 45/2020 - G1 - FA3/FA4/FA5'),
    (N'FORNECEDORES BULL - 45/2020 - G2 - FB2'),
    (N'FORNECEDORES BULL - 45/2020 - G3 - FA-NAS-1 / FB3'),
    (N'FORNECEDORES - DECISION'),
    (N'NSTI REDE'),
    (N'NSTI SEGURANCA'),
    (N'NSTI APLICACAO'),
    (N'NSTI AD-WORKPLACE'),
    (N'NSTI BD'),
    (N'NSTI BI-ANALYTICS'),
    (N'NSTI SO'),
    (N'NSTI GCM'),
    (N'NSTI PLAN-DOC'),
    (N'COI');

-- [R2a] CONJUNTO A - chamados I/R abertos DENTRO da janela.
--       open_date e type crus: sargaveis.
IF OBJECT_ID('tempdb..#CandA') IS NOT NULL DROP TABLE #CandA;

SELECT r.id, r.persid
INTO #CandA
FROM dbo.call_req AS r
WHERE r.[type] IN ('I', 'R')
  AND r.open_date >= @InicioEpoch
  AND r.open_date <  @FimEpoch
OPTION (RECOMPILE);

CREATE UNIQUE CLUSTERED INDEX IX_CandA ON #CandA(id);

-- [R2b] CONJUNTO B - chamados que RECEBERAM entrada no COI dentro da janela,
--       com QUALQUER idade de abertura.
--
--       Aqui o act_log e filtrado por system_time, e nao por call_req_id. Se
--       nao houver indice temporal em act_log, este passo e uma varredura da
--       tabela, e o custo esta assumido. A alternativa seria recortar por data
--       de abertura - e era exatamente isso que tornava a regra falsa.
--
--       O LIKE '%COI%' e PRE-FILTRO, nao criterio: 'COI' e '10-COI' contem essa
--       substring, entao ele nao pode perder linha. Serve so para nao levar a
--       tempdb o texto de toda transferencia da janela. Quem decide e a ancora
--       de grupo e o par de aspas, logo abaixo.
IF OBJECT_ID('tempdb..#EvJanela') IS NOT NULL DROP TABLE #EvJanela;

SELECT
    al.call_req_id,
    (CONVERT(nvarchar(max), ISNULL(al.description, N'')) + N' ' +
     CONVERT(nvarchar(max), ISNULL(al.action_desc,  N'')))
        COLLATE Latin1_General_CI_AI AS texto
INTO #EvJanela
FROM dbo.act_log AS al
WHERE al.[type] = 'TR'
  AND al.system_time >= @InicioEpoch
  AND al.system_time <  @FimEpoch
  AND (al.description COLLATE Latin1_General_CI_AI LIKE N'%COI%'
    OR al.action_desc COLLATE Latin1_General_CI_AI LIKE N'%COI%')
OPTION (RECOMPILE);

CREATE CLUSTERED INDEX IX_EvJanela ON #EvJanela(call_req_id);

-- Dos eventos da janela, so os que sao mesmo mudanca de GRUPO com destino COI.
-- "Transferir Responsavel de 'A' para 'B'" grava o mesmo tipo 'TR' e NAO casa
-- com nenhuma das cinco ancoras: troca de analista nao e troca de fila.
IF OBJECT_ID('tempdb..#CandB') IS NOT NULL DROP TABLE #CandB;

SELECT DISTINCT r.id, r.persid
INTO #CandB
FROM #EvJanela AS a
JOIN dbo.call_req AS r
    ON a.call_req_id = r.persid
CROSS APPLY (SELECT p1 = CHARINDEX(N'Grupo de',             a.texto),
                    p2 = CHARINDEX(N'Grupo alterado de',    a.texto),
                    p3 = CHARINDEX(N'Grupo transferido de', a.texto),
                    p4 = CHARINDEX(N'Group from',           a.texto),
                    p5 = CHARINDEX(N'Group changed from',   a.texto)) AS pos
CROSS APPLY (SELECT posicao = CASE
        WHEN pos.p1 > 0 THEN pos.p1 + LEN(N'Grupo de')
        WHEN pos.p2 > 0 THEN pos.p2 + LEN(N'Grupo alterado de')
        WHEN pos.p3 > 0 THEN pos.p3 + LEN(N'Grupo transferido de')
        WHEN pos.p4 > 0 THEN pos.p4 + LEN(N'Group from')
        WHEN pos.p5 > 0 THEN pos.p5 + LEN(N'Group changed from')
        ELSE 0 END) AS anc
CROSS APPLY (SELECT resto = CONVERT(nvarchar(400),
                 SUBSTRING(a.texto, CASE WHEN anc.posicao > 0 THEN anc.posicao ELSE 1 END, 400))) AS g
CROSS APPLY (SELECT q1 = CHARINDEX(N'''', g.resto)) AS c1
CROSS APPLY (SELECT q2 = CASE WHEN c1.q1 > 0 THEN CHARINDEX(N'''', g.resto, c1.q1 + 1) ELSE 0 END) AS c2
CROSS APPLY (SELECT sp = CASE
        WHEN c2.q2 > 0 AND CHARINDEX(N' para ', g.resto, c2.q2) > 0 THEN CHARINDEX(N' para ', g.resto, c2.q2)
        WHEN c2.q2 > 0 THEN CHARINDEX(N' to ', g.resto, c2.q2)
        ELSE 0 END) AS sep
CROSS APPLY (SELECT q3 = CASE WHEN sep.sp > 0 THEN CHARINDEX(N'''', g.resto, sep.sp) ELSE 0 END) AS c3
CROSS APPLY (SELECT q4 = CASE WHEN c3.q3 > 0 THEN CHARINDEX(N'''', g.resto, c3.q3 + 1) ELSE 0 END) AS c4
CROSS APPLY (SELECT nome = CASE WHEN c4.q4 > c3.q3
                                THEN SUBSTRING(g.resto, c3.q3 + 1, c4.q4 - c3.q3 - 1) ELSE N'' END) AS des
CROSS APPLY (SELECT destino_norm = CONVERT(nvarchar(200), LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(
        UPPER(LTRIM(RTRIM(des.nome))), N' ', N'<>'), N'><', N''), N'<>', N' '))))) AS d
WHERE r.[type] IN ('I', 'R')
  AND anc.posicao > 0 AND c3.q3 > 0 AND c4.q4 > c3.q3
  AND EXISTS (SELECT 1 FROM #AliasCOI AS x
              WHERE x.nome_norm COLLATE Latin1_General_CI_AI
                  = d.destino_norm COLLATE Latin1_General_CI_AI);

CREATE UNIQUE CLUSTERED INDEX IX_CandB ON #CandB(id);

-- [R2] CANDIDATOS = A UNIAO B. Uma linha por SDM, sem recorte de idade.
IF OBJECT_ID('tempdb..#RegCand') IS NOT NULL DROP TABLE #RegCand;

SELECT
    r.id, r.persid, r.ref_num, r.[type] AS tipo, r.group_id, r.open_date,
    -- log_agent viaja junto SO PARA AUDITORIA: e a coluna de "quem abriu o
    -- chamado". Ela NAO aparece em nenhum predicado nem na classificacao, e NAO
    -- e o ator que transferiu o chamado para o COI.
    r.log_agent,
    DATEADD(HOUR, -@HorasBrasilParaUTC, DATEADD(SECOND, r.open_date, @Epoch)) AS abertura_br
INTO #RegCand
FROM dbo.call_req AS r
WHERE EXISTS (SELECT 1 FROM #CandA AS a WHERE a.id = r.id)
   OR EXISTS (SELECT 1 FROM #CandB AS b WHERE b.id = r.id)
OPTION (RECOMPILE);

CREATE UNIQUE CLUSTERED INDEX IX_RegCand_id ON #RegCand(id);
CREATE INDEX IX_RegCand_persid ON #RegCand(persid);

-- [R3] VIDA INTEIRA dos candidatos em dbo.act_log. Traz 'TR' (movimentacao) e
--      'INIT' (criacao). O INIT hoje e auxiliar, mas continua sendo lido no
--      mesmo passe - separar as leituras custaria um segundo passe sobre a
--      tabela para produzir uma coluna de auditoria.
--
--      Esta e a SEGUNDA leitura de act_log do bloco, e ela e necessaria. A
--      primeira ([R2b]) foi por FAIXA DE TEMPO e serviu so para descobrir QUEM
--      sao os candidatos; esta e por call_req_id e traz a VIDA INTEIRA deles.
--
--      call_req_id fica CRU no ON - sem funcao, CAST ou COLLATE - preservando o
--      seek em act_log_x0. Qualquer coercao ali inutiliza o indice sobre uma
--      tabela de ~21 GB.
IF OBJECT_ID('tempdb..#RegAtos') IS NOT NULL DROP TABLE #RegAtos;

SELECT
    c.id, al.system_time,
    CONVERT(varchar(30), al.[type]) COLLATE DATABASE_DEFAULT AS tipo_ato,
    (CONVERT(nvarchar(max), ISNULL(al.description, N'')) + N' ' +
     CONVERT(nvarchar(max), ISNULL(al.action_desc,  N'')))
        COLLATE Latin1_General_CI_AI AS texto
INTO #RegAtos
FROM #RegCand AS c
JOIN dbo.act_log AS al
    ON al.call_req_id = c.persid
   AND al.[type] IN ('TR', 'INIT')
   AND al.system_time IS NOT NULL
OPTION (RECOMPILE);

CREATE CLUSTERED INDEX IX_RegAtos ON #RegAtos(id, system_time);

-- [R4] AUXILIAR - %GROUP= do INIT.
--      Continua sendo extraido, mas nao decide mais DataRegistroCOI. Serve as
--      colunas GrupoInit e InitConsistenteComReconstrucao, que existem para
--      medir quanto o rotulo da abertura concorda com a cadeia reconstruida.
--
--      O valor comeca logo depois do '=' e termina no proximo '%'; sem outro
--      '%', vai ate o fim do texto. A busca e pelo literal '%GROUP=', entao
--      '%CATEGORY=COI...' nunca e lido como grupo e '%SUBGROUP=' tambem nao
--      casa. DATALENGTH/2 em vez de LEN porque LEN descarta espacos a direita e
--      erraria o comprimento no caso sem '%' final.
IF OBJECT_ID('tempdb..#RegInitTag') IS NOT NULL DROP TABLE #RegInitTag;

SELECT
    a.id, a.system_time,
    CONVERT(nvarchar(200), LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(
        UPPER(REPLACE(REPLACE(REPLACE(v.bruto, CHAR(13), N' '), CHAR(10), N' '), CHAR(9), N' ')),
        N' ', N'<>'), N'><', N''), N'<>', N' '))))
        COLLATE DATABASE_DEFAULT AS grupo_init
INTO #RegInitTag
FROM #RegAtos AS a
CROSS APPLY (SELECT p = CHARINDEX(N'%GROUP=', a.texto)) AS t
CROSS APPLY (SELECT ini = t.p + 7) AS s
CROSS APPLY (SELECT fim = CASE WHEN t.p > 0 THEN CHARINDEX(N'%', a.texto, s.ini) ELSE 0 END) AS e
CROSS APPLY (SELECT tam = CASE WHEN t.p = 0 THEN 0
                               WHEN e.fim > s.ini THEN e.fim - s.ini
                               ELSE (DATALENGTH(a.texto) / 2) - s.ini + 1 END) AS n
CROSS APPLY (SELECT bruto = CASE WHEN n.tam > 0
                                 THEN LTRIM(RTRIM(SUBSTRING(a.texto, s.ini, n.tam)))
                                 ELSE N'' END) AS v
WHERE a.tipo_ato = 'INIT'
  AND t.p > 0 AND n.tam > 0 AND LEN(LTRIM(RTRIM(v.bruto))) > 0;

CREATE CLUSTERED INDEX IX_RegInitTag ON #RegInitTag(id, system_time);

-- [R4b] AUXILIAR - assinatura de automacao no evento INIT.
--
--       Le o MESMO texto de [R3] - description + action_desc concatenados, sem
--       truncamento - e produz quatro medidas por evento INIT:
--
--           via_cmd      o log comeca por 'Criado via interface CMD'
--           n_from       quantas vezes '%FROM_USERID=' aparece
--           n_type       quantas vezes '%TYPE=' aparece
--           from_userid  o VALOR de '%FROM_USERID=', normalizado
--
--       POR QUE O CORTE E DIFERENTE DO DE [R4]
--
--       [R4] corta o valor no proximo '%'. Isso funciona para %GROUP= porque
--       %AFFECTED_RC= sempre vem depois dele. Nao funciona para
--       %FROM_USERID=, que costuma ser a ULTIMA tag do INIT: sem um '%'
--       seguinte, o valor absorveria todo o texto restante e 'servicedesk'
--       viraria 'servicedesk Criar solicitacao/incidente/...'.
--
--       Por isso aqui o valor termina no PRIMEIRO de { '%', CR, LF }. Quando
--       nao ha nenhum dos tres, vai ate o fim do texto, e DATALENGTH/2 mede
--       esse fim - LEN descartaria espacos a direita e erraria o comprimento.
--
--       A normalizacao final e a mesma de [R4]: CHAR(13), CHAR(10) e CHAR(9)
--       viram espaco ANTES de qualquer comparacao, espacos repetidos colapsam
--       e o resultado vai para caixa alta. RTRIM sozinho nao removeria a quebra
--       de linha que o valor carrega.
--
--       n_from e n_type contam ocorrencias por diferenca de comprimento: o
--       texto sem a tag e mais curto exatamente (ocorrencias x tamanho da tag).
--       '%FROM_USERID=' tem 13 caracteres e '%TYPE=' tem 6.
IF OBJECT_ID('tempdb..#RegAutoTag') IS NOT NULL DROP TABLE #RegAutoTag;

SELECT
    a.id, a.system_time,
    CONVERT(bit, CASE WHEN CHARINDEX(N'Criado via interface CMD', a.texto) > 0
                      THEN 1 ELSE 0 END) AS via_cmd,
    CONVERT(int, ((DATALENGTH(a.texto) / 2)
                  - (DATALENGTH(REPLACE(a.texto, N'%FROM_USERID=', N'')) / 2)) / 13) AS n_from,
    CONVERT(int, ((DATALENGTH(a.texto) / 2)
                  - (DATALENGTH(REPLACE(a.texto, N'%TYPE=', N'')) / 2)) / 6) AS n_type,
    CONVERT(nvarchar(200), LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(
        UPPER(REPLACE(REPLACE(REPLACE(v.bruto, CHAR(13), N' '), CHAR(10), N' '), CHAR(9), N' ')),
        N' ', N'<>'), N'><', N''), N'<>', N' '))))
        COLLATE DATABASE_DEFAULT AS from_userid
INTO #RegAutoTag
FROM #RegAtos AS a
CROSS APPLY (SELECT p = CHARINDEX(N'%FROM_USERID=', a.texto)) AS t
CROSS APPLY (SELECT ini = t.p + 13) AS s
CROSS APPLY (SELECT fim = CASE WHEN t.p = 0 THEN 0 ELSE z.menor END
             FROM (SELECT menor = MIN(w.p)
                   FROM (VALUES (NULLIF(CHARINDEX(N'%',     a.texto, t.p + 13), 0)),
                                (NULLIF(CHARINDEX(CHAR(13), a.texto, t.p + 13), 0)),
                                (NULLIF(CHARINDEX(CHAR(10), a.texto, t.p + 13), 0))
                        ) AS w(p)) AS z) AS e
CROSS APPLY (SELECT tam = CASE WHEN t.p = 0 THEN 0
                               WHEN e.fim > s.ini THEN e.fim - s.ini
                               ELSE (DATALENGTH(a.texto) / 2) - s.ini + 1 END) AS n
CROSS APPLY (SELECT bruto = CASE WHEN n.tam > 0
                                 THEN LTRIM(RTRIM(SUBSTRING(a.texto, s.ini, n.tam)))
                                 ELSE N'' END) AS v
WHERE a.tipo_ato = 'INIT';

CREATE CLUSTERED INDEX IX_RegAutoTag ON #RegAutoTag(id, system_time);

-- [R5] Ancora de GRUPO nos eventos 'TR'. Troca de grupo e troca de responsavel
--      gravam o MESMO tipo 'TR': sem a ancora, "Transferir Responsavel de 'A'
--      para 'B'" entraria como se fosse movimentacao de fila. Nenhuma das cinco
--      ancoras abaixo casa com esse texto, e e por isso que sao literais e nao
--      um padrao generico.
--
--      #RegRaw guarda TODA linha com ancora, inclusive as que o par de aspas
--      nao conseguir ler. Essa contagem e o que separa "nao houve mudanca de
--      grupo" de "houve mudanca que nao sabemos ler" - distincao que decide se
--      o fallback de estado pode ou nao ser aplicado.
IF OBJECT_ID('tempdb..#RegRaw') IS NOT NULL DROP TABLE #RegRaw;

SELECT
    a.id, a.system_time,
    CONVERT(nvarchar(400), SUBSTRING(a.texto, anc.posicao, 400))
        COLLATE DATABASE_DEFAULT AS resto
INTO #RegRaw
FROM #RegAtos AS a
CROSS APPLY (SELECT p1 = CHARINDEX(N'Grupo de',             a.texto),
                    p2 = CHARINDEX(N'Grupo alterado de',    a.texto),
                    p3 = CHARINDEX(N'Grupo transferido de', a.texto),
                    p4 = CHARINDEX(N'Group from',           a.texto),
                    p5 = CHARINDEX(N'Group changed from',   a.texto)) AS pos
CROSS APPLY (SELECT posicao = CASE
        WHEN pos.p1 > 0 THEN pos.p1 + LEN(N'Grupo de')
        WHEN pos.p2 > 0 THEN pos.p2 + LEN(N'Grupo alterado de')
        WHEN pos.p3 > 0 THEN pos.p3 + LEN(N'Grupo transferido de')
        WHEN pos.p4 > 0 THEN pos.p4 + LEN(N'Group from')
        WHEN pos.p5 > 0 THEN pos.p5 + LEN(N'Group changed from')
        ELSE 0 END) AS anc
WHERE a.tipo_ato = 'TR'
  AND anc.posicao > 0;

CREATE CLUSTERED INDEX IX_RegRaw ON #RegRaw(id, system_time);

-- [R6] Origem e destino pelo par de aspas, com o nome normalizado ao lado.
--      Normalizacao LEVE de proposito: UPPER, trim e espacos colapsados, com a
--      PONTUACAO preservada. '10-COI' e 'CONTRATO 7/2023 - COI' se distinguem
--      justamente por ela. O acento e resolvido na comparacao, por collation.
--
--      ATENCAO: origem VAZIA nao e descartada aqui, e isso e deliberado. O
--      evento "Grupo de '' para 'COI'" prova a ENTRADA mesmo sem provar de onde
--      o chamado veio. Descartar a linha faria o SDM parecer sem cadeia e o
--      empurraria para o fallback - conclusao mais forte que a evidencia.
IF OBJECT_ID('tempdb..#RegEv') IS NOT NULL DROP TABLE #RegEv;

SELECT
    g.id, g.system_time AS evento,
    CONVERT(nvarchar(200), LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(
        UPPER(LTRIM(RTRIM(ori.nome))), N' ', N'<>'), N'><', N''), N'<>', N' '))))
        COLLATE DATABASE_DEFAULT AS origem_norm,
    CONVERT(nvarchar(200), LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(
        UPPER(LTRIM(RTRIM(des.nome))), N' ', N'<>'), N'><', N''), N'<>', N' '))))
        COLLATE DATABASE_DEFAULT AS destino_norm
INTO #RegEv
FROM #RegRaw AS g
CROSS APPLY (SELECT q1 = CHARINDEX(N'''', g.resto)) AS c1
CROSS APPLY (SELECT q2 = CASE WHEN c1.q1 > 0 THEN CHARINDEX(N'''', g.resto, c1.q1 + 1) ELSE 0 END) AS c2
CROSS APPLY (SELECT nome = CASE WHEN c2.q2 > c1.q1
                                THEN SUBSTRING(g.resto, c1.q1 + 1, c2.q2 - c1.q1 - 1) ELSE N'' END) AS ori
CROSS APPLY (SELECT posicao = CASE
        WHEN c2.q2 > 0 AND CHARINDEX(N' para ', g.resto, c2.q2) > 0 THEN CHARINDEX(N' para ', g.resto, c2.q2)
        WHEN c2.q2 > 0 THEN CHARINDEX(N' to ', g.resto, c2.q2)
        ELSE 0 END) AS sep
CROSS APPLY (SELECT q3 = CASE WHEN sep.posicao > 0 THEN CHARINDEX(N'''', g.resto, sep.posicao) ELSE 0 END) AS c3
CROSS APPLY (SELECT q4 = CASE WHEN c3.q3 > 0 THEN CHARINDEX(N'''', g.resto, c3.q3 + 1) ELSE 0 END) AS c4
CROSS APPLY (SELECT nome = CASE WHEN c4.q4 > c3.q3
                                THEN SUBSTRING(g.resto, c3.q3 + 1, c4.q4 - c3.q3 - 1) ELSE N'' END) AS des
WHERE c1.q1 > 0 AND c2.q2 > c1.q1 AND sep.posicao > 0 AND c3.q3 > 0 AND c4.q4 > c3.q3;

CREATE CLUSTERED INDEX IX_RegEv ON #RegEv(id, evento);

-- [R7] UMA linha por SDM com a DataRegistroCOI e a evidencia.
--
--      Todos os APPLY sao TOP (1) ou agregacao escalar: nao ha caminho por onde
--      um SDM se multiplique, e nao ha DISTINCT no final escondendo join que
--      multiplicou. A deduplicacao acontece na modelagem, nao no fim.
--
--      A janela ainda NAO foi aplicada aqui. Isso e proposital: a primeira
--      entrada tem de ser apurada sobre a vida inteira antes de qualquer
--      recorte, senao "primeira entrada" viraria "primeira entrada da janela".
IF OBJECT_ID('tempdb..#RegBase') IS NOT NULL DROP TABLE #RegBase;

SELECT
    c.id, c.ref_num AS SDM, c.tipo, c.open_date, c.abertura_br,
    c.log_agent, c.group_id AS grupo_atual,
    CONVERT(nvarchar(200), ISNULL(gn.nome, N'')) COLLATE DATABASE_DEFAULT AS grupo_atual_nome,
    CONVERT(nvarchar(200), ISNULL(ig.grupo_init, N'')) COLLATE DATABASE_DEFAULT AS grupo_init,
    CONVERT(nvarchar(200), ISNULL(pri.origem_norm,  N'')) COLLATE DATABASE_DEFAULT AS grupo_hist_inicial,
    CONVERT(nvarchar(200), ISNULL(pri.destino_norm, N'')) COLLATE DATABASE_DEFAULT AS grupo_hist_destino,
    pri.evento   AS primeiro_evento_grupo,
    ev.n         AS qtd_evento_grupo,
    anc.n        AS qtd_ancora_grupo,
    -- ancoras ilegiveis antes do 1o evento legivel. Hoje TRAVA apenas o ramo
    -- historico; nos demais viaja como auditoria, para que o efeito de
    -- estende-la a eles seja MEDIDO antes de ser decidido.
    ilg.n        AS qtd_ancora_antes_do_1o,
    ent.entrada  AS primeiro_destino_coi,
    CONVERT(varchar(46), k.evidencia) COLLATE DATABASE_DEFAULT AS evidencia_coi,
    CONVERT(nvarchar(200), k.alias_evid) COLLATE DATABASE_DEFAULT AS alias_evidencia,
    k.data_registro,
    ic.init_consistente,
    CONVERT(nvarchar(40), tp.tipo_automacao) COLLATE DATABASE_DEFAULT AS tipo_automacao
INTO #RegBase
FROM #RegCand AS c
-- nome do grupo ATUAL: coluna de auditoria. Nao entra em nenhuma decisao de
-- evidencia - quem decide o fallback e o UUID, nao o nome de hoje.
OUTER APPLY (SELECT TOP (1) nome = LTRIM(RTRIM(CONCAT(ISNULL(g2.first_name, N''), N' ',
                                                      ISNULL(g2.last_name,  N''))))
             FROM dbo.ca_contact AS g2
             WHERE g2.contact_uuid = c.group_id) AS gn
-- %GROUP= do INIT: AUXILIAR. O primeiro, se houver mais de um evento INIT.
OUTER APPLY (SELECT TOP (1) t.grupo_init
             FROM #RegInitTag AS t
             WHERE t.id = c.id
             ORDER BY t.system_time, t.grupo_init) AS ig
-- assinatura de automacao do PRIMEIRO evento INIT. Mesmo criterio de desempate
-- de 'ig': o INIT mais antigo. Um chamado com varios INIT usa o da criacao.
OUTER APPLY (SELECT TOP (1) u.via_cmd, u.n_from, u.n_type, u.from_userid
             FROM #RegAutoTag AS u
             WHERE u.id = c.id
             ORDER BY u.system_time, u.from_userid) AS au
-- PRIMEIRO evento real de grupo da vida. Origem vazia NAO e filtrada: e o caso
-- em que a entrada se prova pelo destino.
OUTER APPLY (SELECT TOP (1) e.evento, e.origem_norm, e.destino_norm
             FROM #RegEv AS e
             WHERE e.id = c.id
             ORDER BY e.evento, e.origem_norm, e.destino_norm) AS pri
OUTER APPLY (SELECT n = COUNT(*) FROM #RegEv  AS e WHERE e.id = c.id) AS ev
OUTER APPLY (SELECT n = COUNT(*) FROM #RegRaw AS w WHERE w.id = c.id) AS anc
-- ancoras de grupo ANTERIORES ao primeiro evento legivel. Como 'pri' e o mais
-- antigo evento LEGIVEL, toda ancora estritamente anterior a ele e, por
-- definicao, ilegivel - nao precisa de anti-join para descobrir isso.
-- Sem evento legivel algum, conta todas, e o numero coincide com anc.n.
OUTER APPLY (SELECT n = COUNT(*) FROM #RegRaw AS w2
             WHERE w2.id = c.id
               AND w2.system_time < ISNULL(pri.evento, 2147483647)) AS ilg
-- PRIMEIRA entrada da VIDA no universo logico COI, pelo destino. Sem recorte de
-- janela: e isto que faz a reentrada nao contar duas vezes.
OUTER APPLY (SELECT entrada = MIN(e.evento)
             FROM #RegEv AS e
             WHERE e.id = c.id
               AND EXISTS (SELECT 1 FROM #AliasCOI AS a
                           WHERE a.nome_norm COLLATE Latin1_General_CI_AI
                               = e.destino_norm COLLATE Latin1_General_CI_AI)) AS ent
CROSS APPLY (SELECT
        pri_origem_coi = CASE WHEN EXISTS (
            SELECT 1 FROM #AliasCOI AS a
            WHERE a.nome_norm COLLATE Latin1_General_CI_AI
                = pri.origem_norm COLLATE Latin1_General_CI_AI) THEN 1 ELSE 0 END,
        pri_origem_legivel = CASE WHEN NULLIF(pri.origem_norm, N'') IS NOT NULL
                                  THEN 1 ELSE 0 END,
        -- origem = nome POSTERIOR da fila que antes da transicao era o COI
        pri_origem_contrato = CASE WHEN pri.origem_norm COLLATE Latin1_General_CI_AI
                                        = N'CONTRATO 7/2023 - COI' THEN 1 ELSE 0 END,
        atual_novo   = CASE WHEN c.group_id = @COI_UUID_Novo   THEN 1 ELSE 0 END,
        atual_antigo = CASE WHEN c.group_id = @COI_UUID_Antigo THEN 1 ELSE 0 END,
        antes_transicao = CASE WHEN c.open_date <= @TransIniEpoch THEN 1 ELSE 0 END,
        na_janela_transicao = CASE WHEN c.open_date >  @TransIniEpoch
                                    AND c.open_date <= @TransFimEpoch
                                   THEN 1 ELSE 0 END,
        -- o %GROUP= do INIT. Calculado AQUI, antes da hierarquia, porque agora
        -- ele participa como TRAVA - nao como decisor de data.
        init_eh_coi = CASE WHEN EXISTS (
            SELECT 1 FROM #AliasInit AS a
            WHERE a.nome_norm COLLATE Latin1_General_CI_AI
                = ig.grupo_init COLLATE Latin1_General_CI_AI) THEN 1 ELSE 0 END,
        -- INIT existe, e legivel (#RegInitTag so guarda valor nao vazio) e
        -- nomeia fila que nao pertence ao universo COI
        init_contradiz = CASE
            WHEN ig.grupo_init IS NULL THEN 0
            WHEN EXISTS (SELECT 1 FROM #AliasInit AS a
                         WHERE a.nome_norm COLLATE Latin1_General_CI_AI
                             = ig.grupo_init COLLATE Latin1_General_CI_AI) THEN 0
            ELSE 1 END,
        -- o INIT traz o nome que a fila so recebeu NA transicao. Num chamado
        -- aberto antes dela, isso e anomalia - nao compatibilidade.
        init_contrato = CASE WHEN ig.grupo_init COLLATE Latin1_General_CI_AI
                                  = N'CONTRATO 7/2023 - COI' THEN 1 ELSE 0 END,
        -- AUTOMACAO 1 - Task Scheduler / SESUC. UNICA que decide pertencimento.
        -- Os tres termos oficiais precisam valer ao mesmo tempo; nenhum deles
        -- sozinho classifica coisa alguma.
        auto_task_sched = CASE
            WHEN au.via_cmd = 1
             AND au.from_userid COLLATE Latin1_General_CI_AI = N'SERVICEDESK'
             AND EXISTS (SELECT 1 FROM #GrupoTaskSched AS gt
                         WHERE gt.nome_norm COLLATE Latin1_General_CI_AI
                             = ig.grupo_init COLLATE Latin1_General_CI_AI)
            THEN 1 ELSE 0 END,
        -- AUTOMACAO 2 - Zabbix. SO CLASSIFICA. Nao aparece em nenhum ramo da
        -- hierarquia de evidencia nem em data_registro.
        auto_zabbix = CASE
            WHEN @UUID_UsrAutomacoes IS NOT NULL
             AND c.log_agent = @UUID_UsrAutomacoes
             AND c.tipo = 'I'
            THEN 1 ELSE 0 END,
        -- AUTOMACAO 3 - Robo COI / Copilot Studio. SO CLASSIFICA. Assinatura
        -- tecnica OBSERVADA, nao criterio declarado: CMD + %FROM_USERID=
        -- duplicado + %TYPE= presente.
        auto_robo = CASE
            WHEN au.via_cmd = 1 AND au.n_from = 2 AND au.n_type >= 1
            THEN 1 ELSE 0 END) AS f
-- A hierarquia. A cadeia real e consultada PRIMEIRO e vence sempre; o fallback
-- de estado so e alcancado quando nao existe NENHUM evento de grupo.
CROSS APPLY (SELECT
        evidencia = CASE
            WHEN ev.n > 0 AND f.pri_origem_coi = 1
                 THEN 'ABERTO_NO_COI_CADEIA'
            -- TRAVA 1a: INIT anterior a transicao nao pode trazer o nome que a
            -- fila so recebeu depois. Vem ANTES da 1b porque #AliasInit aceita
            -- esse nome e, sozinha, deixaria o caso anomalo passar.
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND f.init_contrato = 1
                 THEN 'INIT_CONTRATO_INCOMPATIVEL_COM_DATA_ABERTURA'
            -- TRAVA 1b: o registro de abertura nomeia fila nao-COI. A origem
            -- historica nao pode sobrepor evidencia contemporanea da abertura.
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND f.init_contradiz = 1
                 THEN 'CONTRADICAO_INIT_x_CADEIA'
            -- TRAVA 2: ha ancora ilegivel antes do 1o evento legivel, entao ele
            -- pode nao ser o primeiro da vida e sua origem nao descreve a abertura
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND ilg.n > 0
                 THEN 'SEM_RECONSTRUCAO_EVENTO_ILEGIVEL'
            -- origem e o rotulo posterior da fila antiga: ja era COI na abertura
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                 THEN 'JA_ESTAVA_NO_COI_HISTORICO'
            -- origem 'CONTRATO' dentro da janela: o nome nao prova de onde o
            -- chamado veio, mas se ha evento com destino em fila COI a entrada
            -- esta provada e datada. A ambiguidade impede antecipar para
            -- open_date, nao apaga a entrada.
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.na_janela_transicao = 1
                         AND ent.entrada IS NOT NULL
                 THEN 'ENTRADA_DEMONSTRAVEL_DESTINO'
            -- sem entrada demonstravel: ai sim nao se sabe SE entrou
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.na_janela_transicao = 1
                 THEN 'AMBIGUO_JANELA_TRANSICAO'
            WHEN ev.n > 0 AND f.pri_origem_legivel = 1 AND ent.entrada IS NOT NULL
                 THEN 'TRANSFERIDO_PARA_COI'
            WHEN ev.n > 0 AND ent.entrada IS NOT NULL
                 THEN 'ENTRADA_DEMONSTRAVEL_DESTINO'
            -- AUTOMACAO como ULTIMO recurso do ramo com cadeia: o chamado tem
            -- eventos de grupo, nenhum deles toca o COI, e antes disso ele
            -- terminava em NAO_ENTRA. Nenhum ramo acima muda de resultado.
            WHEN ev.n > 0 AND f.auto_task_sched = 1
                 THEN 'AUTOMACAO_TASK_SCHEDULER'
            WHEN ev.n > 0
                 THEN 'NAO_ENTRA'
            WHEN anc.n > 0
                 THEN 'SEM_RECONSTRUCAO_EVENTO_ILEGIVEL'
            WHEN f.atual_novo = 1
                 THEN 'ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL'
            WHEN f.atual_antigo = 1 AND f.antes_transicao = 1
                 THEN 'ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL_HISTORICO'
            WHEN f.atual_antigo = 1 AND f.na_janela_transicao = 1
                 THEN 'AMBIGUO_JANELA_TRANSICAO'
            -- AUTOMACAO como ULTIMO recurso do ramo sem cadeia: e o caso dos
            -- chamados que nascem direto na fila do NSTI ou do fornecedor e
            -- nunca produzem evento de grupo.
            WHEN f.auto_task_sched = 1
                 THEN 'AUTOMACAO_TASK_SCHEDULER'
            ELSE 'NAO_ENTRA' END,
        alias_evid = CASE
            WHEN ev.n > 0 AND f.pri_origem_coi = 1       THEN pri.origem_norm
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND f.init_contrato = 1         THEN ig.grupo_init
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND f.init_contradiz = 1        THEN ig.grupo_init
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND ilg.n > 0                   THEN N'(ancora ilegivel antes do 1o evento)'
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                                                         THEN pri.origem_norm
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.na_janela_transicao = 1
                         AND ent.entrada IS NOT NULL     THEN N'(destino COI na 1a entrada)'
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.na_janela_transicao = 1
                                                         THEN pri.origem_norm
            WHEN ev.n > 0 AND ent.entrada IS NOT NULL    THEN N'(destino COI na 1a entrada)'
            WHEN ev.n > 0 AND f.auto_task_sched = 1      THEN ig.grupo_init
            WHEN ev.n > 0                                THEN NULL
            WHEN anc.n > 0                               THEN N'(evento de grupo ilegivel)'
            WHEN f.atual_novo = 1                        THEN N'COI'
            WHEN f.atual_antigo = 1 AND f.antes_transicao = 1
                                                         THEN N'CONTRATO 7/2023 - COI'
            WHEN f.atual_antigo = 1 AND f.na_janela_transicao = 1
                                                         THEN N'CONTRATO 7/2023 - COI'
            -- a fila em que a automacao registrou. NAO e alias do COI: e o
            -- destino oficial do agendamento, e a coluna diz exatamente isso.
            WHEN f.auto_task_sched = 1                   THEN ig.grupo_init
            ELSE NULL END,
        data_registro = CASE
            WHEN ev.n > 0 AND f.pri_origem_coi = 1       THEN c.open_date
            -- as duas ressalvas recebem data so para poderem ser filtradas por
            -- periodo em #RegRessalvas. Elas nao entram em #Registrados.
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND f.init_contrato = 1         THEN c.open_date
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND f.init_contradiz = 1        THEN c.open_date
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                         AND ilg.n > 0                   THEN c.open_date
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.antes_transicao = 1
                                                         THEN c.open_date
            -- dentro da janela COM entrada demonstravel: data e a ENTRADA,
            -- nunca open_date - a abertura nao e demonstravel como 1a entrada
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.na_janela_transicao = 1
                         AND ent.entrada IS NOT NULL     THEN ent.entrada
            -- ressalva de janela recebe data so para poder ser filtrada por periodo
            WHEN ev.n > 0 AND f.pri_origem_contrato = 1 AND f.na_janela_transicao = 1
                                                         THEN c.open_date
            WHEN ev.n > 0 AND ent.entrada IS NOT NULL    THEN ent.entrada
            WHEN ev.n > 0 AND f.auto_task_sched = 1      THEN c.open_date
            WHEN ev.n > 0                                THEN NULL
            -- as duas linhas abaixo recebem data SO para poderem ser filtradas
            -- por periodo em #RegRessalvas. Elas nao entram em #Registrados.
            WHEN anc.n > 0                               THEN c.open_date
            WHEN f.atual_novo = 1                        THEN c.open_date
            WHEN f.atual_antigo = 1 AND f.antes_transicao = 1
                                                         THEN c.open_date
            WHEN f.atual_antigo = 1 AND f.na_janela_transicao = 1
                                                         THEN c.open_date
            -- pertencimento exclusivamente por automacao: a data e a ABERTURA.
            -- Nao ha entrada em fila COI para datar, e inventar uma seria pior
            -- do que usar o unico instante demonstravel do registro.
            WHEN f.auto_task_sched = 1                   THEN c.open_date
            ELSE NULL END) AS k
-- auditoria do rotulo: o %GROUP= da abertura concorda com o que a cadeia mostra?
-- f.init_eh_coi ja foi calculado acima, porque a hierarquia precisa dele.
CROSS APPLY (SELECT init_consistente = CASE
        WHEN ig.grupo_init IS NULL THEN NULL
        -- por construcao alias_evidencia = grupo_init neste ramo: o rotulo da
        -- abertura e exatamente a fila que a regra afirma. Nao ha o que
        -- contradizer, com %GROUP=COI ou com qualquer outra fila da lista.
        WHEN k.evidencia = 'AUTOMACAO_TASK_SCHEDULER' THEN CONVERT(bit, 1)
        WHEN f.init_eh_coi = 1 AND k.evidencia IN (
                 'ABERTO_NO_COI_CADEIA',
                 'JA_ESTAVA_NO_COI_HISTORICO',
                 'ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL',
                 'ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL_HISTORICO') THEN CONVERT(bit, 1)
        WHEN f.init_eh_coi = 0 AND k.evidencia NOT IN (
                 'ABERTO_NO_COI_CADEIA',
                 'JA_ESTAVA_NO_COI_HISTORICO',
                 'ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL',
                 'ABERTO_NO_COI_INFERIDO_GRUPO_ATUAL_HISTORICO') THEN CONVERT(bit, 1)
        ELSE CONVERT(bit, 0) END) AS ic
-- MODALIDADE DE AUTOMACAO - coluna INFORMATIVA.
--
--   Nao participa de nenhuma decisao de pertencimento nem de data. Serve para
--   explicar a ORIGEM do registro ao lado de evidencia_coi, que explica por que
--   e quando o chamado entrou.
--
--   As tres assinaturas sao disjuntas nos dados observados - servicedesk contra
--   matricula, %FROM_USERID= unico contra duplicado, CMD contra ausencia de
--   CMD. A ordem do CASE existe so para tornar o resultado determinista caso
--   alguma delas passe a se sobrepor no futuro; a consulta de validacao mede se
--   isso aconteceu, em vez de confiar na ordem.
--
--   'Criado via interface CMD' por servicedesk com %GROUP= FORA da lista
--   oficial fica deliberadamente NAO classificado. A modalidade oficial e a
--   trinca inteira, e a validacao conta esses casos para que a lacuna seja
--   visivel e nao silenciosa.
CROSS APPLY (SELECT tipo_automacao = CASE
        WHEN f.auto_task_sched = 1 THEN N'Task Scheduler / SESUC'
        WHEN f.auto_zabbix     = 1 THEN N'Zabbix Monitor'
        WHEN f.auto_robo       = 1 THEN N'Robo COI'
        ELSE NULL END) AS tp
WHERE k.evidencia <> 'NAO_ENTRA';

CREATE UNIQUE CLUSTERED INDEX IX_RegBase ON #RegBase(id);

-- [R8] A janela e aplicada AGORA, sobre DataRegistroCOI - e nao sobre
--      open_date. E aqui que o eixo temporal do indicador muda de fato.
--
--      As duas categorias de ressalva saem do indicador e vao para
--      #RegRessalvas. Elas nao sao descartadas em silencio: a consulta de
--      validacao as lista, para que a consequencia seja medida e nao suposta.
IF OBJECT_ID('tempdb..#Registrados') IS NOT NULL DROP TABLE #Registrados;

SELECT
    b.id, b.SDM, b.tipo, b.abertura_br, b.log_agent,
    b.grupo_atual, b.grupo_atual_nome,
    b.grupo_init, b.grupo_hist_inicial, b.grupo_hist_destino,
    b.qtd_evento_grupo, b.qtd_ancora_grupo, b.qtd_ancora_antes_do_1o,
    b.init_consistente, b.tipo_automacao,
    b.evidencia_coi, b.alias_evidencia, b.data_registro,
    DATEADD(HOUR, -@HorasBrasilParaUTC, DATEADD(SECOND, b.data_registro, @Epoch)) AS registro_br,
    CASE WHEN b.primeiro_evento_grupo IS NULL THEN NULL
         ELSE DATEADD(HOUR, -@HorasBrasilParaUTC,
                      DATEADD(SECOND, b.primeiro_evento_grupo, @Epoch)) END AS primeiro_evento_grupo_br,
    CASE WHEN b.primeiro_destino_coi IS NULL THEN NULL
         ELSE DATEADD(HOUR, -@HorasBrasilParaUTC,
                      DATEADD(SECOND, b.primeiro_destino_coi, @Epoch)) END AS primeira_transf_coi_br,
    CONVERT(bit, CASE WHEN b.open_date < @JanelaInicioEpoch THEN 1 ELSE 0 END) AS aberto_antes_periodo,
    CONVERT(bit, CASE WHEN b.data_registro < b.open_date THEN 1 ELSE 0 END) AS anomalia_data
INTO #Registrados
FROM #RegBase AS b
WHERE b.data_registro >= @InicioEpoch
  AND b.data_registro <  @FimEpoch
  AND b.evidencia_coi NOT IN ('AMBIGUO_JANELA_TRANSICAO',
                              'SEM_RECONSTRUCAO_EVENTO_ILEGIVEL',
                              'CONTRADICAO_INIT_x_CADEIA',
                              'INIT_CONTRATO_INCOMPATIVEL_COM_DATA_ABERTURA');

-- Indice NAO unico de proposito: se algum dia a regra passar a duplicar SDM, o
-- erro deve aparecer numa conferencia COUNT(*) x COUNT(DISTINCT SDM), e nao
-- como falha bruta de criacao de indice que esconde o diagnostico.
CREATE CLUSTERED INDEX IX_Registrados ON #Registrados(id);

-- [R9] RESSALVAS - candidatos do periodo que a regra NAO conta, e por que.
--      Existe para que "ficou de fora" seja um numero conferivel, com os SDMs
--      nominais, e nao uma nota de rodape.
IF OBJECT_ID('tempdb..#RegRessalvas') IS NOT NULL DROP TABLE #RegRessalvas;

SELECT
    b.id, b.SDM, b.tipo, b.abertura_br, b.grupo_atual, b.grupo_atual_nome,
    b.grupo_init, b.grupo_hist_inicial, b.grupo_hist_destino,
    b.qtd_evento_grupo, b.qtd_ancora_grupo, b.qtd_ancora_antes_do_1o,
    b.evidencia_coi, b.alias_evidencia, b.tipo_automacao,
    DATEADD(HOUR, -@HorasBrasilParaUTC, DATEADD(SECOND, b.data_registro, @Epoch)) AS referencia_br
INTO #RegRessalvas
FROM #RegBase AS b
WHERE b.data_registro >= @InicioEpoch
  AND b.data_registro <  @FimEpoch
  AND b.evidencia_coi IN ('AMBIGUO_JANELA_TRANSICAO',
                          'SEM_RECONSTRUCAO_EVENTO_ILEGIVEL',
                          'CONTRADICAO_INIT_x_CADEIA',
                          'INIT_CONTRATO_INCOMPATIVEL_COM_DATA_ABERTURA');

CREATE CLUSTERED INDEX IX_RegRessalvas ON #RegRessalvas(id);

--------------------------------------------------------------------------------
-- FIM REGRA CANONICA DE REGISTRADOS COI
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- INICIO REGRA OFICIAL DE ENCERRADOS COI  (NAO ALTERAR SEM REVALIDAR)
--
-- Identica a queries/consulta_coi_encerrados.sql, inclusive a validacao do grupo
-- alvo:
--     close_date na janela  E  type IN ('I','R')  E  status IN ('CL','CLUNRSLV')
--     E  group_id ATUAL = @COI_GrupoAlvo, que precisa existir, estar ativo e ter
--     ao menos um membro em grpmem.
--------------------------------------------------------------------------------
DECLARE @GrupoNome     nvarchar(200);
DECLARE @GrupoInativo  int;
DECLARE @GrupoMembros  bigint;

SELECT
    @GrupoNome    = LTRIM(RTRIM(COALESCE(NULLIF(c.last_name, N''), NULLIF(c.userid, N''), N'(sem nome)'))),
    @GrupoInativo = c.inactive
FROM dbo.ca_contact AS c
WHERE c.contact_uuid = @COI_GrupoAlvo;

SELECT @GrupoMembros = COUNT_BIG(*)
FROM dbo.grpmem AS gm
WHERE gm.group_id = @COI_GrupoAlvo;

DECLARE @GrupoAlvoValido bit =
    CASE WHEN @GrupoNome IS NOT NULL AND @GrupoInativo = 0 AND @GrupoMembros > 0
         THEN 1 ELSE 0 END;

IF @GrupoAlvoValido = 0
    PRINT N'ATENCAO: o grupo alvo NAO passa no filtro da Consulta para Auditoria '
        + N'(precisa existir, estar com inactive = 0 e ter ao menos um membro em grpmem). '
        + N'A serie Encerrados sera ZERO por causa disso, e nao por ausencia de encerramentos.';

IF OBJECT_ID('tempdb..#EncerradosCOI') IS NOT NULL DROP TABLE #EncerradosCOI;

SELECT
    r.id,
    r.persid,
    r.ref_num AS SDM,
    r.close_date,
    r.assignee,
    DATEADD(HOUR, -@HorasBrasilParaUTC, DATEADD(SECOND, r.close_date, @Epoch)) AS encerramento_br
INTO #EncerradosCOI
FROM dbo.call_req AS r
WHERE r.close_date >= @InicioEpoch
  AND r.close_date <  @FimEpoch
  AND r.[type]   IN ('I', 'R')
  AND r.status   IN ('CL', 'CLUNRSLV')
  AND r.group_id = @COI_GrupoAlvo
  AND @GrupoAlvoValido = 1
OPTION (RECOMPILE);

CREATE UNIQUE CLUSTERED INDEX IX_EncerradosCOI ON #EncerradosCOI(id);
--------------------------------------------------------------------------------
-- FIM REGRA OFICIAL DE ENCERRADOS COI
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- [E1] QUEM ENCERROU - o ultimo evento de status ou de solucao ate o close_date.
--
--      TOP (1) por chamado, entao cada encerramento recebe no maximo UMA conta.
--      Sem nenhum evento desses tipos ate o close_date, o analista fica NULL e
--      o encerramento conta como 'Não identificado' - nao e descartado.
--------------------------------------------------------------------------------
IF OBJECT_ID('tempdb..#Encerrador') IS NOT NULL DROP TABLE #Encerrador;

SELECT
    e.id,
    e.SDM,
    e.encerramento_br,
    ult.analyst,
    ult.tipo_evento,
    CASE WHEN ult.system_time IS NULL THEN NULL
         ELSE e.close_date - ult.system_time END AS segundos_ate_encerramento
INTO #Encerrador
FROM #EncerradosCOI AS e
OUTER APPLY (
    SELECT TOP (1)
        al.analyst,
        CONVERT(varchar(12), al.[type]) AS tipo_evento,
        al.system_time
    FROM dbo.act_log AS al
    WHERE al.call_req_id = e.persid
      AND al.system_time IS NOT NULL
      AND al.system_time <= e.close_date
      AND al.[type] IN ('CL', 'ST', 'CLREQ', 'RE', 'RO', 'SOLN')
    ORDER BY al.system_time DESC, al.id DESC
) AS ult;

CREATE UNIQUE CLUSTERED INDEX IX_Encerrador ON #Encerrador(id);

--------------------------------------------------------------------------------
-- [M1] ATRIBUICOES - uma linha por chamado e por serie (R registro, E quem
--      encerrou, A responsavel atual do encerrado), com o mes da data que
--      alimenta a serie e a conta atribuida. Nenhuma linha some: conta NULL vira
--      'Não identificado', com o motivo no nome.
--------------------------------------------------------------------------------
IF OBJECT_ID('tempdb..#Atribuicao') IS NOT NULL DROP TABLE #Atribuicao;

SELECT
    'R' AS serie,
    YEAR(r.registro_br)  AS Ano,
    MONTH(r.registro_br) AS Mes,
    r.log_agent          AS conta,
    CONVERT(nvarchar(60), N'(sem registrador no chamado)') AS sem_conta
INTO #Atribuicao
FROM #Registrados AS r
UNION ALL
SELECT
    'E',
    YEAR(x.encerramento_br),
    MONTH(x.encerramento_br),
    x.analyst,
    CONVERT(nvarchar(60), N'(encerramento sem evento de status)')
FROM #Encerrador AS x
UNION ALL
SELECT
    'A',
    YEAR(e.encerramento_br),
    MONTH(e.encerramento_br),
    e.assignee,
    CONVERT(nvarchar(60), N'(encerrado sem responsável)')
FROM #EncerradosCOI AS e;

--------------------------------------------------------------------------------
-- [M2] CLASSIFICACAO DAS CONTAS que aparecem nas atribuicoes.
--      Uma linha por conta: contact_uuid e a chave de ca_contact; grpmem entra
--      so em EXISTS, que nao multiplica linha.
--------------------------------------------------------------------------------
IF OBJECT_ID('tempdb..#Conta') IS NOT NULL DROP TABLE #Conta;

SELECT
    u.conta,
    c.contact_uuid,
    NULLIF(LTRIM(RTRIM(c.userid)), N'') AS userid,
    CASE
        WHEN c.contact_uuid IS NULL THEN N'(UUID sem contato em ca_contact)'
        WHEN (ISNULL(c.first_name, N'') <> N'' OR ISNULL(c.last_name, N'') <> N'')
            THEN LTRIM(RTRIM(CONCAT(ISNULL(c.first_name, N''), N' ', ISNULL(c.last_name, N''))))
        WHEN ISNULL(c.userid, N'') <> N'' THEN LTRIM(RTRIM(c.userid))
        ELSE N'(contato sem nome)'
    END AS nome,
    CONVERT(nvarchar(40), CASE
        WHEN c.contact_uuid IS NULL THEN N'Não identificado'
        WHEN c.userid COLLATE Latin1_General_CI_AI IN (N'USR_AUTOMACOES', N'SESUC_AUTO')
          OR c.userid COLLATE Latin1_General_CI_AI LIKE N'%SERVICEDESK%'
          OR CONCAT(c.first_name, N' ', c.last_name) COLLATE Latin1_General_CI_AI LIKE N'%SERVICEDESK%'
          OR CONCAT(c.first_name, N' ', c.last_name) COLLATE Latin1_General_CI_AI LIKE N'%SERVICE DESK%'
            THEN N'Conta técnica / automação'
        WHEN EXISTS (SELECT 1 FROM dbo.grpmem AS gm
                     WHERE gm.member = c.contact_uuid
                       AND gm.group_id IN (@COI_Novo, @COI_Antigo))
            THEN N'Membro do grupo COI'
        ELSE N'Fora do grupo COI'
    END) AS tipo_conta
INTO #Conta
FROM (SELECT DISTINCT a.conta FROM #Atribuicao AS a WHERE a.conta IS NOT NULL) AS u
LEFT JOIN dbo.ca_contact AS c
    ON c.contact_uuid = u.conta;

CREATE UNIQUE CLUSTERED INDEX IX_Conta ON #Conta(conta);

--------------------------------------------------------------------------------
-- RESULTADO - Registrados x Encerrados por mes e por conta
--------------------------------------------------------------------------------
SELECT
    a.Ano,
    a.Mes,
    CONVERT(char(7), CONCAT(a.Ano, N'-', RIGHT(CONCAT(N'0', a.Mes), 2))) AS MesAno,
    a.conta                                                     AS MembroUUID,
    ISNULL(k.userid, N'-')                                      AS MembroUserID,
    CASE WHEN a.conta IS NULL THEN a.sem_conta ELSE k.nome END  AS Membro,
    CASE WHEN a.conta IS NULL THEN N'Não identificado' ELSE k.tipo_conta END AS TipoConta,
    SUM(CASE WHEN a.serie = 'R' THEN 1 ELSE 0 END)              AS Registrados,
    SUM(CASE WHEN a.serie = 'E' THEN 1 ELSE 0 END)              AS Encerrados,
    SUM(CASE WHEN a.serie = 'A' THEN 1 ELSE 0 END)              AS EncerradosComoResponsavel
FROM #Atribuicao AS a
LEFT JOIN #Conta AS k
    ON k.conta = a.conta
GROUP BY
    a.Ano, a.Mes, a.conta, k.userid,
    CASE WHEN a.conta IS NULL THEN a.sem_conta ELSE k.nome END,
    CASE WHEN a.conta IS NULL THEN N'Não identificado' ELSE k.tipo_conta END
ORDER BY
    a.Ano, a.Mes,
    SUM(CASE WHEN a.serie = 'R' THEN 1 ELSE 0 END) + SUM(CASE WHEN a.serie = 'E' THEN 1 ELSE 0 END) DESC,
    Membro;

--------------------------------------------------------------------------------
-- DIAGNOSTICO (opcional) - a quem cada encerramento foi atribuido, e por qual
-- evento. Le a temp table do passo [E1]; a regra nao e reescrita aqui.
--------------------------------------------------------------------------------
IF @MostrarDiagnostico = 1
SELECT
    x.SDM,
    x.encerramento_br AS DataEncerramento,
    x.analyst         AS EncerradoPorUUID,
    ISNULL(k.userid, N'-') AS EncerradoPorUserID,
    CASE WHEN x.analyst IS NULL THEN N'(encerramento sem evento de status)' ELSE k.nome END AS EncerradoPor,
    CASE WHEN x.analyst IS NULL THEN N'Não identificado' ELSE k.tipo_conta END AS TipoConta,
    ISNULL(x.tipo_evento, N'-') AS EventoUsado,
    x.segundos_ate_encerramento AS SegundosAteEncerramento,
    ISNULL(kr.nome, N'(encerrado sem responsável)') AS ResponsavelAtual
FROM #Encerrador AS x
JOIN #EncerradosCOI AS e
    ON e.id = x.id
LEFT JOIN #Conta AS k
    ON k.conta = x.analyst
LEFT JOIN #Conta AS kr
    ON kr.conta = e.assignee
ORDER BY x.encerramento_br, x.SDM;
