# Consultas do Power BI — COI

Este documento explica como funcionam as consultas que alimentam o painel do
COI: o que cada uma entrega, que página do painel ela atende, como o período é
calculado e como conferir o resultado depois de uma atualização.

São **6 consultas**, todas em `powerbi/`, cada uma com o nome da sua consulta de
referência em `queries/` seguido de `_power_bi`. Cada consulta do Power BI
aplica **a mesma regra** da sua referência; muda apenas o que é necessário para
o uso no painel, marcado no SQL com `[POWER BI]`. O texto SQL de cada uma fica
incorporado ao relatório, na etapa `Sql` da sua consulta do Power Query, e o
período vem de um único parâmetro, `QtdMesesCompletosCOI` (seções 3 e 7).

As regras de cálculo — quem conta como Registrado, quem conta como Encerrado, de
onde vem cada data, a quem se atribui cada registro e cada encerramento — estão
em `docs/coi-calculation.md`. Este documento trata do que é próprio do Power BI.

---

## Índice

1. [As 6 consultas do painel](#1-as-6-consultas-do-painel)
2. [Consultas que ficam só em `queries/`](#2-consultas-que-ficam-só-em-queries)
3. [Período automático](#3-período-automático)
4. [Grupo alvo de Encerrados](#4-grupo-alvo-de-encerrados)
5. [Colunas de diagnóstico do detalhe](#5-colunas-de-diagnóstico-do-detalhe)
6. [Montagem das páginas](#6-montagem-das-páginas)
7. [Manutenção no Power Query](#7-manutenção-no-power-query)
8. [Conferência depois de atualizar](#8-conferência-depois-de-atualizar)
9. [Limitações](#9-limitações)
10. [Alertas de manutenção](#10-alertas-de-manutenção)
11. [Atualização incremental](#11-atualização-incremental)

Há uma versão resumida desta documentação em HTML, para exibir dentro do painel
no visual **HTML Content**: `powerbi/documentacao-powerbi-coi.html`. Ela deriva
deste arquivo; se os dois divergirem, **vale este**.

---

## 1. As 6 consultas do painel

O painel tem sete páginas:

| # | Página | Finalidade | Consulta |
|---|---|---|---|
| 1 | **Início** | navegação para as demais páginas e data e hora da última atualização | nenhuma (`Última Atualização`, do Power Query) |
| 2 | **Visão Geral** | totais de Registrados e Encerrados, evolução Ano → Mês → Dia e a lista dos chamados | detalhe de registrados, encerrados, diário |
| 3 | **Movimentação de Chamados** (menu: *Movimentação*) | distribuição pelos dias do mês (**Por dia**) ou pelas 24 horas do dia (**Por hora**), Registrados ou Encerrados, no mês selecionado | Registrados × Encerrados diário e por hora |
| 4 | **Por Membro** | quantos chamados cada conta registrou e quantos encerramentos cada responsável tem — critério do fornecedor | por membro |
| 5 | **Por Tipo** | evolução mensal de Incidentes e Solicitações, em Registrados e em Encerrados, e a tabela por tipo | detalhe de registrados, encerrados |
| 6 | **Satisfação** | pesquisas de satisfação dos chamados encerrados | satisfação, detalhe |
| 7 | **Documentação** | indicadores, regras, fontes, consultas e funcionamento do painel | nenhuma: exibe `powerbi/documentacao-powerbi-coi.html` |

As cinco páginas analíticas (2 a 6) usam estas consultas:

| Consulta do Power BI | Granularidade | Colunas | Páginas |
|---|---|---|---|
| `consulta_coi_registrados_detalhe_power_bi.sql` | 1 linha por SDM **registrado** | 30, entre elas `SDM`, `Categoria`, `Resumo`, `Item de Configuração`, `DataRegistroCOI`, `DataRegistro`, `HoraRegistro`, `Tipo`, `RegistradorNome`, `FormaRegistroCOI` | Visão Geral (cartão e tabela), Por Tipo |
| `consulta_coi_encerrados_power_bi.sql` | 1 linha por SDM **encerrado** | 14: `SDM`, `Tipo Chamado`, `Símbolo` (categoria), `Resumo`, `Item de Configuração`, `Prioridade`, `Status`, `Código Status`, `Data de Abertura`, `Data de Encerramento`, `Data de Resolução`, `Responsável`, `Grupo Atual`, `UUID Grupo Atual` | Visão Geral (cartão e tabela), Por Tipo |
| `consulta_coi_registrados_encerrados_diario_power_bi.sql` | 1 linha por **dia** do período, inclusive dias sem movimento | `Dia`, `Registrados`, `Encerrados` | Visão Geral (gráfico Ano → Mês → Dia), Movimentação de Chamados (modalidade Por dia) |
| `consulta_coi_registrados_encerrados_por_hora_power_bi.sql` | 1 linha por **mês e hora** (24 por mês, inclusive zero) | `Ano`, `Mes`, `MesAno`, `Hora`, `HoraLabel`, `Registrados`, `Encerrados` | Movimentação de Chamados (modalidade Por hora) |
| `consulta_coi_registrados_encerrados_por_membro_power_bi.sql` | 1 linha por **mês e conta** com registro ou encerramento | `Ano`, `Mes`, `MesAno`, `MembroUUID`, `MembroUserID`, `Membro`, `TipoConta`, `Registrados`, `Encerrados`, `EncerradosComoResponsavel` | Por Membro |
| `consulta_coi_pesquisa_satisfacao_encerrados_detalhe_power_bi.sql` | 1 linha por SDM **encerrado**, com a pesquisa | `SDM`, `TipoChamado`, `DataEncerramento`, `Ano`, `Mes`, `MesAno`, `StatusSatisfacao`, `PerguntaAvaliada`, `RespostaSatisfacao`, `QtdPerguntasRespondidas`, `DataPesquisa`, `PesquisaSolicitada`, `QtdSolicitacoesPesquisa`, `DataSolicitacaoPesquisa`, `SolicitacaoPesquisa` | Satisfação |

Todas devolvem **um único resultado**, com as colunas da referência, na mesma
ordem. Nenhuma tem resultado empilhado.

**Registrados e Encerrados são populações diferentes**, cada uma com a sua data:

| | Regra | Data que alimenta ano, mês, dia e hora |
|---|---|---|
| Registrados | primeira entrada no COI (bloco canônico) | `DataRegistroCOI` |
| Encerrados | fechamento no grupo alvo | `Data de Encerramento` (`close_date`) |

**Equivalência conferida:** para o mesmo período, cada consulta do Power BI
devolve exatamente o resultado da sua consulta de referência — mesmas colunas,
mesmas linhas, mesmos valores.

Três consultas são novas (criadas para o painel, com referência em `queries/`):

- **Registrados × Encerrados por hora** — as duas séries na mesma linha, cada
  uma com a sua regra e a sua hora: `DataRegistroCOI` para Registrados,
  `close_date` para Encerrados, nunca uma no lugar da outra;
- **Registrados × Encerrados por membro** — quem registrou e a quem se atribui
  cada encerramento, com a classificação da conta (seção 6);
- **Satisfação, detalhe** — a classificação da pesquisa chamado a chamado, com
  data, para o filtro Mês/Ano.

---

## 2. Consultas que ficam só em `queries/`

Saíram de `powerbi/` (continuam em `queries/` e recuperáveis pelo histórico Git)
porque não alimentam nenhum visual do painel:

| Consulta de referência | Por que não está no painel |
|---|---|
| `consulta_coi_registrados_mensal.sql` | Não há página Por Mês; o mês sai da hierarquia de datas do diário e dos detalhes |
| `consulta_coi_registrados_por_registrador.sql` | Agrega a mesma população do detalhe por quem abriu, sem mês; a página Por Membro usa a consulta por membro |
| `consulta_coi_registrados_por_evidencia.sql` | Auditoria da composição por evidência |
| `consulta_coi_registrados_validacao.sql` | Asserções de sanidade da regra de Registrados |
| `consulta_coi_registrados_membros.sql` | Conciliação com o relatório do fornecedor: conta pela abertura, com lista de analistas fixa por período (FEV, MAR, JUN) |
| `consulta_coi_registrados_total_com_tecnicos.sql` | Conciliação com o fornecedor, períodos fixos |
| `consulta_coi_registrados_universo_bruto.sql` | Auditoria das contas técnicas, períodos fixos |
| `consulta_coi_pesquisa_satisfacao_encerrados.sql` | Resumo e lista sem data, que não acompanham o filtro Mês/Ano; o detalhe novo traz a mesma classificação por chamado |
| `consulta_coi_registrados_por_hora.sql` | A série `Registrados` da consulta Registrados × Encerrados por hora; referência por hora só de Registrados |
| `consulta_coi_encerrados_por_hora.sql` | A série `Encerrados` da consulta Registrados × Encerrados por hora; referência por hora só de Encerrados |

Elas continuam sendo a ferramenta de auditoria e de conciliação: rodar
`consulta_coi_registrados_validacao.sql` num período confere a regra de
Registrados que o painel usa.

---

## 3. Período automático

O período é calculado a cada atualização, e é **o mesmo nas 6 consultas** —
assim todas as páginas enxergam os mesmos meses carregados:

| Limite | Valor |
|---|---|
| Fim (exclusivo) | dia 1 do mês corrente, 00:00:00, horário de Brasília (UTC−3) |
| Início (inclusivo) | `QtdMesesCompletosCOI` meses antes do fim, mas **nunca antes** de `@PBI_InicioMinimoBR` |

Entram **só meses completos**: o mês em andamento fica de fora.
`@PBI_InicioMinimoBR` vale **01/03/2026**. Numa atualização feita em outubro de
2026, com 12 (ou 24) meses, o período vai de 01/03/2026 a 01/10/2026 — março a
setembro, sete meses, limitados pelo piso; com 3 meses, julho a setembro. A
cobertura cresce sozinha até a quantidade escolhida e depois anda mês a mês.

### Parâmetro `QtdMesesCompletosCOI`

A quantidade de meses é **um único parâmetro do Power Query**, usado pelas seis
consultas:

| Item | Valor |
|---|---|
| Nome | `QtdMesesCompletosCOI` |
| Tipo | número; aceito só inteiro positivo (1, 2, 3…) |
| Padrão | **12** |
| Onde mudar | Power BI Desktop: **Página Inicial › Transformar dados › Editar parâmetros**. Serviço: **Configurações do modelo semântico › Parâmetros** |
| Efeito | na próxima atualização, as seis consultas carregam os últimos N meses completos, nunca antes de 01/03/2026 |

**Parâmetro × filtro Mês/Ano.** O parâmetro define **quantos meses o modelo
carrega**; o filtro Mês/Ano de cada página escolhe **quais dos meses carregados**
o usuário vê. Mudar o filtro não lê o banco; mudar o parâmetro exige atualizar.

**Como o valor chega ao SQL.** Cada consulta do Power BI tem, no bloco
`[POWER BI] PERIODO AUTOMATICO`, a linha:

```sql
DECLARE @PBI_QuantidadeMeses int = 12;
```

O 12 é o valor para rodar o arquivo fora do Power BI (SSMS). No Power BI, a
função compartilhada `Executar consulta COI` (seção 7):

1. valida o parâmetro — se não for inteiro positivo, a atualização falha com a
   mensagem "QtdMesesCompletosCOI inválido";
2. troca essa linha, que precisa aparecer **uma única vez**, por
   `DECLARE @PBI_QuantidadeMeses int = @QtdMesesCompletosCOI;` — se não a
   encontrar, falha com "Consulta COI sem o marcador de período";
3. executa o lote com `Value.NativeQuery`, passando o valor como **parâmetro SQL
   tipado** (`sp_executesql`), e não concatenado ao texto.

O SQL também se protege: `@PBI_QuantidadeMeses` nulo ou menor que 1 interrompe
a consulta (`THROW 50001`), e o início é calculado de forma que valores muito
grandes resultam no piso, sem estouro de data. Nada das regras de Registrados,
Encerrados, responsáveis, tipos ou satisfação depende do parâmetro: ele só move
o início do período.

Conferido no SQL Server, executando as seis consultas exatamente como o Power
Query executa (texto trocado + parâmetro SQL), em 29/10/2026:

| Valor | Período | Resultado |
|---|---|---|
| 12 | mar–set/2026 | Registrados 25.727, Encerrados 4.036, pesquisas solicitadas 2.550, respondidas 2; Por Hora 168 linhas (24 por mês, sem repetição); totais iguais aos validados |
| 3 | jul–set/2026 | cada consulta devolve exatamente o recorte de julho a setembro do resultado com 12 (Registrados 10.800, Encerrados 1.625) |
| 0 | — | a consulta falha com a mensagem de valor inválido (conferido na consulta de Encerrados; o bloco é idêntico nas seis) |
| 2.147.483.647 | mar–set/2026 | igual a 12: limitado pelo piso, sem erro (idem) |

**Por que o piso.** Março de 2026 é o mês em que o novo COI passou a usar o
código de fornecedor atual, o grupo alvo de Encerrados `@COI_Novo` (seção 4), e
entra **inteiro**. Antes dele, os encerramentos do COI são do grupo antigo, de
outro contrato, que a regra não soma; sem o piso, o gráfico da Visão Geral
mostraria meses com Registrados e com Encerrados zerados — uma leitura errada.

**Março é mês de transição.** Os dois grupos encerraram chamados em março: o
grupo antigo até 24/03, `@COI_Novo` a partir de 08/03. O painel conta só
`@COI_Novo` — 478 encerramentos em março, 2 deles em 08/03 e 476 de 09/03 a
31/03, o período do relatório do fornecedor de março. Os encerramentos que
ficaram no grupo antigo são do contrato anterior e não entram, como em qualquer
mês. Registrados não depende do grupo alvo e conta março inteiro.

Para mudar a cobertura, mude só o parâmetro `QtdMesesCompletosCOI`; os seis
arquivos SQL não precisam ser editados. O piso só deve mudar junto com o grupo
alvo.

---

## 4. Grupo alvo de Encerrados

Encerrados identifica o COI por **um** grupo alvo, escolhido em
`@COI_GrupoAlvo`: `@COI_Novo` (fila `COI`) ou `@COI_Antigo` (fila antiga, hoje
`Contrato 7/2023 - COI`). Os dois são declarados em cada consulta que os usa.

| Consulta do Power BI | Grupo alvo |
|---|---|
| Encerrados | `@COI_Novo` — igual à referência |
| Registrados × Encerrados por hora | `@COI_Novo` — igual à referência |
| Registrados × Encerrados por membro | `@COI_Novo` — igual à referência |
| Satisfação, detalhe | `@COI_Novo` — igual à referência |
| Registrados × Encerrados por dia | `@COI_Novo` por padrão |

No **diário**, a referência vem com `@COI_Antigo`, preparada para conferência do
relatório de fevereiro de 2026. Ela própria indica `@COI_Novo` para produção, e
o período automático é sempre de produção; por isso a versão do Power BI usa
`@COI_Novo`. Para consultar o grupo anterior, troque a atribuição:

```sql
DECLARE @COI_GrupoAlvo varbinary(16) = @COI_Novo;     -- padrão do Power BI
DECLARE @COI_GrupoAlvo varbinary(16) = @COI_Antigo;   -- grupo anterior
```

Só a série `Encerrados` muda com essa troca; `Registrados` não usa o grupo alvo.
O grupo antigo não tem encerramentos depois de março de 2026: com ele, a série de
Encerrados fica vazia a partir de abril de 2026.

---

## 5. Colunas de diagnóstico do detalhe

O detalhe traz três colunas sobre grupos, com finalidades diferentes:

| Coluna | O que representa |
|---|---|
| `GrupoInit` | O valor informado em `%GROUP=` no evento de criação do chamado, normalizado. É informação auxiliar e pode não coincidir com o grupo em que o chamado nasceu |
| `PrimeiraOrigemGrupo` | O grupo de origem da primeira transferência de grupo legível do histórico. Quando há transferência, é a principal evidência de onde o chamado estava antes do primeiro movimento |
| `PrimeiroDestinoGrupo` | O grupo de destino dessa mesma primeira transferência. É a fila seguinte ao primeiro movimento, e não precisa ser o COI |

`GrupoInit` diferente de `PrimeiraOrigemGrupo` **não é erro**: o programa de
criação informou um valor e o chamado nasceu em outro grupo.
`InitConsistenteComReconstrucao` mostra essa comparação. As três colunas são de
diagnóstico; a entrada no indicador é decidida pela cadeia de transferências e
pelas demais regras de Registrados.

Exemplo: no SDM 1658863, `GrupoInit` é `VIRTUAL TI.ELABORAR/MANTER DOCUMENTAÇÃO`
— o nome de uma categoria, informado na criação —, `PrimeiraOrigemGrupo` é `COI`
e `PrimeiroDestinoGrupo` é `FORNECEDORES - VIRTUAL`. O chamado nasceu no COI e
entra no indicador como `ABERTO_NO_COI_CADEIA`, datado na abertura.

A descrição completa dessas colunas está na documentação de cálculo. O guia de
leitura das colunas exibidas na tabela de Registrados — com os nomes do painel —
está em [`docs/coi-registrados-colunas.md`](../docs/coi-registrados-colunas.md).

---

## 6. Montagem das páginas

O painel é um **projeto do Power BI** (`painel-coi.pbip`) mantido **fora deste
repositório**: o modelo em `painel-coi.SemanticModel/model.bim` e o relatório em
`painel-coi.Report/` (formato PBIR). O repositório guarda só as consultas SQL e a
documentação; projetos do Power BI (`.pbip`, `.pbix`, `.pbit` e as pastas
`.Report`/`.SemanticModel`) estão no `.gitignore`. Abra o `.pbip` no Power BI
Desktop; para publicar, use **Arquivo › Salvar como** `.pbix` ou publique direto
do Desktop. Uma mudança numa consulta de `powerbi/` só chega ao painel quando o
texto é colado na etapa `Sql` da consulta correspondente (seção 7).

### Tabelas do modelo

| Tabela | Origem | Liga ao Calendário COI por |
|---|---|---|
| `Chamados Registrados` | `consulta_coi_registrados_detalhe_power_bi.sql` | `DataRegistro` (data de `DataRegistroCOI`) |
| `Chamados Encerrados` | `consulta_coi_encerrados_power_bi.sql` | `Data de Encerramento (dia)`, criada no Power Query |
| `Movimentação Diária` | `consulta_coi_registrados_encerrados_diario_power_bi.sql`; coluna calculada `Dia do mês` = `FORMAT(Dia, "dd")`, eixo do gráfico Por dia | `Dia` |
| `Movimentação por Hora` | `consulta_coi_registrados_encerrados_por_hora_power_bi.sql` | `MesInicio` (dia 1 do mês da linha), criada no Power Query |
| `Movimentação por Membro` | `consulta_coi_registrados_encerrados_por_membro_power_bi.sql` | `MesInicio`, idem |
| `Pesquisas de Satisfação` | `consulta_coi_pesquisa_satisfacao_encerrados_detalhe_power_bi.sql` | `DataEncerramento (dia)`, criada no Power Query |
| `Última Atualização` | Power Query: `DateTimeZone.FixedUtcNow()` em UTC−3 | — |
| `Documentação COI` | Power Query: o texto de `documentacao-powerbi-coi.html` | — |
| `Calendário COI` | DAX: um dia por linha, do primeiro ao último `Dia` da Movimentação Diária | — |
| `Tipo de Chamado` | DAX: Incidente, Solicitação | liga `Chamados Registrados[Tipo]` e `Chamados Encerrados[Tipo Chamado]` |
| `Filtro Período` | DAX: cada dia do calendário duas vezes — com o seu Mês/Ano e com **Todos os meses** | filtra o `Calendário COI` (Visão Geral e Por Tipo) |
| `Medidas COI` | DAX: só medidas | — |

Os nomes técnicos dos arquivos SQL viraram nomes curtos; os arquivos continuam
com o nome de sempre. Todos os relacionamentos são **um para muitos, filtro num
sentido só**, da dimensão para a tabela de fatos — exceto `Filtro Período` →
`Calendário COI`, que filtra nos dois sentidos para que a opção escolhida chegue
ao calendário; ela só liga duas tabelas de datas, nunca uma tabela de fatos. Não há relacionamento entre
tabelas de fatos (em particular, nenhum entre Registrados e Encerrados), e a
data/hora automática do Power BI está desligada.

**Cada indicador usa a sua data.** Escolher um mês filtra Registrados pela data
de registro no COI, Encerrados e Satisfação pela data de encerramento, e Por
Hora e Por Membro pelo mês da linha — a mesma semântica das consultas.

`Calendário COI` tem `Mês/Ano` (ordenado por `AnoMes`) e `Mês/Ano (seleção)`:
igual a `Mês/Ano`, exceto que o mês mais recente carregado se chama **Último mês
completo**. É a coluna das páginas de mês único, para que a seleção padrão
acompanhe cada atualização sem regravar o relatório.

### Medidas (`Medidas COI`)

| Medida | Definição |
|---|---|
| `Registrados` | linhas de `Chamados Registrados` (0 se vazio) |
| `Encerrados` | linhas de `Chamados Encerrados` (0 se vazio) |
| `Registrados por tipo`, `Encerrados por tipo` | as mesmas contagens sem completar com zero — Por Tipo: com um mês escolhido, os outros meses saem do eixo |
| `Registrados no dia`, `Encerrados no dia` | soma das colunas da `Movimentação Diária` — gráfico da Visão Geral |
| `Registrados por hora`, `Encerrados por hora` | soma das colunas da `Movimentação por Hora` |
| `Registrados por membro` | soma de `Registrados` da `Movimentação por Membro` |
| `Encerrados por membro` | soma de **`EncerradosComoResponsavel`** — critério do fornecedor; a coluna `Encerrados` (quem executou o encerramento) fica oculta e não entra |
| `Pesquisas solicitadas` | chamados com `PesquisaSolicitada = Sim` |
| `Pesquisas respondidas` | chamados com `StatusSatisfacao = Com satisfação` |
| `Última atualização` | `MAX(UltimaAtualizacao)` no formato `dd/mm/aaaa hh:mm` |
| `Período exibido` e `Título …` | texto do mês ou do intervalo exibido, para os títulos dos visuais |
| `AnoMes exibido`, `Mês exibido` | o mês das páginas de mês único: o selecionado ou, se não houver seleção, o **último mês carregado** — nunca todos os meses |
| `Registrados por dia no mês`, `Encerrados por dia no mês` | `Registrados no dia` e `Encerrados no dia` restritas ao mês exibido — modalidade Por dia da página Movimentação de Chamados |
| `Registrados por hora no mês`, `Encerrados por hora no mês` | as medidas por hora restritas ao mês exibido — modalidade Por hora da página Movimentação de Chamados |
| `Registrados por membro no mês`, `Encerrados por membro no mês` | as medidas por membro restritas ao mês exibido — página Por Membro; Encerrados por `EncerradosComoResponsavel` |
| `Pesquisas respondidas no mês` | `Pesquisas respondidas` no mês exibido — cartão da página Satisfação, a mesma população da tabela |
| `Avaliação no mês exibido` | 1 para o chamado encerrado no mês exibido — filtro da tabela da página Satisfação |
| `Mensagem sem avaliações` | "Nenhuma avaliação registrada em …" quando o mês exibido não tem resposta |

### Páginas

Cada página tem como fundo o PNG 4x exportado do frame do Figma (ajuste
**Ajustar/Alongar**, transparência 0%), em página de 1280 × 720 — a mesma
proporção dos frames. Os visuais nativos ficam sobre as áreas reservadas; os
botões desenhados no fundo (navegação, cartões da Início, Limpar filtro) têm
botões transparentes por cima, com a ação correspondente.

| Página | Visuais | Filtro Mês/Ano |
|---|---|---|
| Início | 6 áreas clicáveis (navegação) e o cartão **Última atualização** | — |
| Visão Geral | cartões Registrados e Encerrados; **Gráfico**: colunas agrupadas `Registrados no dia` × `Encerrados no dia` com eixo Ano › Mês/Ano › Data (drill nativo); **Tabela**: Registrados (16 colunas, ordenada por `DataRegistroCOI`) ou Encerrados (11 colunas, ordenada por `Data de Encerramento`) — colunas abaixo | todos os meses ou um mês |
| Movimentação de Chamados | seletor **Por dia \| Por hora** na caixa *Distribuição* do cabeçalho. **Por dia** — **Gráfico**: colunas `Dia do mês` (01 a 28, 29, 30 ou 31) × `Registrados por dia no mês` **ou** × `Encerrados por dia no mês`; **Tabela**: `Dia` × Registrados × Encerrados, com total. **Por hora** — **Gráfico**: colunas `HoraLabel` (00h–23h) × `Registrados por hora no mês` **ou** × `Encerrados por hora no mês`; **Tabela**: Hora × Registrados × Encerrados, com total | um mês |
| Por Membro | **Tabela** única: `Membro` × `Registrados por membro no mês` × `Encerrados por membro no mês` (rótulo **Encerrados**), com total, ordenada por Registrados; todas as contas com movimento no mês, inclusive Fora do grupo COI | um mês |
| Por Tipo | **Gráficos**, empilhados e na largura toda: colunas agrupadas Ano › Mês/Ano × `Registrados por tipo` (em cima) e × `Encerrados por tipo` (embaixo), com legenda `Tipo de Chamado[Tipo]`; **Tabela**: Tipo × Registrados × Encerrados | todos os meses ou um mês |
| Satisfação | cartão **Pesquisas respondidas** (`Pesquisas respondidas no mês`); tabela das **avaliações registradas**: `SDM`, `DataEncerramento`, `TipoChamado`, `PesquisaSolicitada`, `RespostaSatisfacao`, `DataPesquisa`, com filtros do visual `StatusSatisfacao = Com satisfação` e `Avaliação no mês exibido = 1`; mensagem quando o mês não tem avaliação | um mês |
| Documentação | visual **HTML Content (lite)** com `Documentação COI[HTML]`; conteúdo centralizado no quadro (largura máxima 920 px, `margin: 0 auto`), o mesmo padrão dos painéis FAIA/FARC | — |

### Tabelas de chamados da Visão Geral

Os nomes exibidos são trocados **só no visual** (renomear para este visual); no
SQL, no Power Query e no modelo as colunas mantêm o nome técnico.

| Tabela | Colunas, na ordem — nome exibido (coluna técnica, quando difere) |
|---|---|
| Registrados | SDM · Tipo · Categoria · Resumo · Item de Configuração · Data de Abertura (`DataAbertura`) · Data de Registro no COI (`DataRegistroCOI`) · Data da 1ª Transferência para o COI (`DataPrimeiraEntradaNoCOI`) · Aberto por (`RegistradorNome`) · Origem da 1ª Transferência (`PrimeiraOrigemGrupo`) · Destino da 1ª Transferência (`PrimeiroDestinoGrupo`) · Grupo Atual (`GrupoAtual`) · Forma de Registro no COI (`FormaRegistroCOI`) · Tipo de Automação (`TipoAutomacaoCOI`) · Código da Evidência (`EvidenciaRegistroCOI`) · Grupo Informado na Criação (`GrupoInit`) |
| Encerrados | SDM · Tipo (`Tipo Chamado`) · Categoria (`Símbolo`) · Resumo · Item de Configuração · Prioridade · Status · Data de Abertura · Data de Encerramento · Data de Resolução · Responsável |

- Registrados vai da identificação às datas, depois quem abriu e os grupos, e por
  último a classificação e a auditoria. As cinco primeiras colunas são as mesmas
  nas duas tabelas.
- **Cabeçalhos em uma linha**: quebra de texto do cabeçalho desativada
  (`columnHeaders.wordWrap = false`) e largura fixa por coluna, medida para
  comportar o título; quando as colunas não cabem, a tabela rola na horizontal.
- O que cada coluna de Registrados significa está em
  [`docs/coi-registrados-colunas.md`](../docs/coi-registrados-colunas.md).

### Página Movimentação de Chamados

A antiga página Por Hora, agora com duas distribuições. No menu superior e no cartão
da Início ela se chama **Movimentação**; o título da página é **Movimentação de
Chamados**. Os controles têm três níveis, cada um no seu lugar:

| Nível | Botões | Onde (px, página 1280 × 720) | Efeito |
|---|---|---|---|
| 1. Distribuição | **Por dia \| Por hora** | caixa *Distribuição* do cabeçalho, ao lado da caixa *Mês/Ano*: botões em x 649 e 736, y 94, 84 × 27 | troca a distribuição temporal; mantém Gráfico/Tabela e o indicador escolhidos |
| 2. Apresentação | **Gráfico \| Tabela** | canto superior direito do quadro, na linha y 160: x 1094 e 1172, 76 × 28 | troca o visual da distribuição ativa |
| 3. Indicador | **Registrados \| Encerrados** | mesma linha, à esquerda de Gráfico \| Tabela: x 886 (102 × 28) e 990 (100 × 28) | só com Gráfico: uma série por vez; com Tabela fica oculto, porque a tabela mostra as duas |

Os quatro botões de apresentação e indicador seguem a Visão Geral: mesma linha,
mesma ordem (Registrados | Encerrados, depois Gráfico | Tabela) e mesmas
posições (x 886, 990, 1094 e 1172), altura 28, larguras 102/100 e 76/76, 2 px
dentro de cada par e 4 px entre os pares; ativo e inativo de
cada opção têm a mesma posição e o mesmo tamanho. Gráficos e tabelas ocupam x 58,
y 204, 1194 × 486. A segmentação Mês/Ano da página tem **Seleção única**
(`strictSingleSelect`), como Por Membro, Por Tipo e Satisfação. Seis estados, um indicador
de exibição cada: `Por dia – Gráfico – Registrados`, `Por dia – Gráfico –
Encerrados`, `Por dia – Tabela`, `Por hora – Gráfico – Registrados`, `Por hora –
Gráfico – Encerrados` e `Por hora – Tabela`. Cada um controla os 26 visuais
alternáveis da página (6 de conteúdo e 20 botões) com `suppressData` e
`applyOnlyToTargetVisuals`: não mexe no filtro Mês/Ano, no menu nem nas outras
páginas. Cada opção tem dois botões no mesmo lugar — o ativo, azul-violeta e sem
ação, e o inativo, claro, que aciona o indicador —, e cada estado mostra só um de
cada par. A página abre em **Por dia – Gráfico – Registrados**. O filtro Mês/Ano é
um só para as duas distribuições.

### Menu superior

Fundo de cada página (PNG 4x do Figma) com botões transparentes de navegação por
cima, na mesma geometria. Medidas do componente `COI/Navegação` no Figma, iguais
no estado ativo (azul) e no inativo (branco), em largura fixa:

| Item | Largura (px) | x na página |
|---|---|---|
| Início | 79 | 587 |
| Visão Geral | 92 | 672 |
| **Movimentação** | **108** | **770** |
| Por Membro | 97 | 884 |
| Por Tipo | 75 | 987 |
| Satisfação | 86 | 1068 |
| Documentação | 110 | 1160 |

Todos com altura 32, `y` 20, espaço 6 entre itens, padding horizontal 14, raio 16 e
DIN Medium 12; a largura de cada item é o rótulo (e o ícone, em Início) + 28 + 2. O
menu termina em x 1270 em todas as páginas. O componente-base do botão
(`COI/Navegação/Botão`) tem 67 × 32 fixos nos dois estados.

Desde 2026-12-09 (2ª rodada) este menu é a **referência visual** do menu
superior dos painéis Virtual TI, Decision e Protect4: as mesmas instâncias de
`COI/Navegação/Botão`, com a mesma regra de largura, altura, espaço, `y` e fim em
x 1270, e os nomes de página de cada painel. O menu do COI não mudou.

### Filtros e alternâncias

- **Independentes.** Cada página tem a sua segmentação Mês/Ano, sem
  sincronização: o mês escolhido numa página não muda as outras.
- **Aparência do Limpar filtro** (desde 2026-12-11): pílula branca com borda
  `#DCDCDC` de 1 px, raio 12, **113 × 24**, padding 4/9, ícone de **funil com X**
  12 × 12 (antes, borracha) e o texto *Limpar filtro* (DIN Medium 12, altura de
  linha 14, `#3A3A3A`), centralizados, à direita de um divisor vertical dentro
  do cartão Mês/Ano (cartão x 846, y 66, 421 × 65), centrada na altura do
  cartão. No Figma é a variante **Estilo=Com texto** do conjunto
  `Botão Limpar filtro` (`151:1119`; a variante mantém o id `134:993` do antigo
  componente `COI/Botão Limpar filtro`). A área clicável transparente continua
  em x 1139, y 86,5, 113 × 24, com o indicador de cada página (ação sem
  mudança); só o fundo das páginas mudou. Os painéis Virtual TI, Decision, A2B
  e Protect4 usam a variante **Estilo=Circular** (24 × 24, só o ícone, sem
  texto), com as ações de cada painel. Histórico: 113 × 31, raio 16 até a 3ª
  rodada de 2026-12-09; ícone de borracha até 2026-12-10.
- **Visão Geral e Por Tipo** — segmentação em lista suspensa com **Seleção única**
  sobre `Filtro Período[Período]`: **Todos os meses** (padrão) ou um mês. Não há
  seleção de vários meses. **Limpar filtro** é um indicador que volta a Todos os
  meses. A opção existe como valor porque a seleção única do Power BI sempre
  escolhe um item: sem ela, a página abriria num mês.
- **Movimentação de Chamados, Por Membro e Satisfação** — **Seleção única** sobre
  `Mês/Ano (seleção)`, gravada em **Último mês completo**. **Limpar filtro** é um
  indicador que reaplica essa seleção. O padrão é dinâmico em duas camadas:
  1. o rótulo **Último mês completo** é recalculado a cada atualização — é sempre
     o mês mais recente carregado, então a seleção gravada acompanha os meses
     novos sem regravar o relatório;
  2. os visuais usam as medidas "… no mês", que filtram pelo `AnoMes exibido`:
     se nenhuma opção estiver selecionada, valem para o último mês carregado,
     nunca para a soma de todos os meses.
- **Por Tipo** — com todos os meses, os dois gráficos mostram a evolução mensal
  de Incidentes e Solicitações; com um mês, só esse mês, ainda por tipo. Gráficos
  e tabela seguem o mesmo filtro (interações padrão).
- **Gráfico | Tabela** (Visão Geral, Movimentação de Chamados, Por Tipo),
  **Registrados | Encerrados** (tabela da Visão Geral, gráficos de Movimentação de
  Chamados) e **Por dia | Por hora** (Movimentação de Chamados) são
  indicadores de exibição: mostram e ocultam visuais, sem guardar dados, e não
  alteram o filtro. Os botões da opção ativa aparecem preenchidos em azul-violeta.

**Por Membro segue o critério do fornecedor.** Os encerramentos de cada membro
são os de `EncerradosComoResponsavel`: cada chamado encerrado é atribuído ao seu
**responsável** (`call_req.assignee`), como na tabela por analista do relatório
do fornecedor e na coluna `Responsável` da consulta de encerrados. No painel, essa
coluna aparece com o rótulo **Encerrados**.

A consulta traz também a coluna `Encerrados`, que atribui o mesmo chamado a
**quem executou o encerramento** (regra em `docs/coi-calculation.md`). Ela fica
para auditoria e comparação e não alimenta o indicador. As duas colunas são duas
atribuições dos **mesmos** chamados: cada uma soma o total de Encerrados, e
**nunca** devem ser somadas entre si. Só a atribuição muda; a população de
Encerrados é a mesma em todas as consultas.

**Satisfação — o que contar.** A consulta tem uma linha por chamado encerrado, e
duas colunas respondem perguntas diferentes:

| Leitura | Filtro | Março a setembro de 2026 |
|---|---|---|
| Pesquisas **respondidas** — a regra do COI | `StatusSatisfacao` = `Com satisfação` | 2 |
| Pesquisas **solicitadas** pelo SDM | `PesquisaSolicitada` = `Sim` | 2.550 |
| Encerrados no período | todas as linhas | 4.036 |

A página Satisfação é a das **avaliações registradas**: o cartão Pesquisas
respondidas e a tabela mostram só os chamados com `StatusSatisfacao` = `Com
satisfação` no mês. A filtragem é **do visual**: `StatusSatisfacao` continua
igual na consulta e no modelo, os chamados "Sem satisfação" continuam na tabela
`Pesquisas de Satisfação`, e a medida `Pesquisas solicitadas` continua no modelo,
sem cartão na página. Em agosto de 2026, por exemplo, a tabela mostra os SDMs
1719286 (Bom) e 1725655 (Ótimo).

---

## 7. Manutenção no Power Query

### Estrutura

| Consulta do Power Query | Papel | Carregada no modelo |
|---|---|---|
| `QtdMesesCompletosCOI` | parâmetro: quantos meses completos carregar (padrão 12) | não |
| `RangeStart`, `RangeEnd` | parâmetros da atualização incremental (Data/Hora; no Desktop, 01/01/2020 e 01/01/2100). Ver seção 11 | não |
| `Executar consulta COI` | função compartilhada: valida o parâmetro, troca a linha do período e as duas linhas da partição e executa o SQL parametrizado | não |
| uma consulta por tabela (seis) | etapa `Sql` com o texto **inteiro** do arquivo de `powerbi/`, e etapa `Fonte` que chama a função | sim |

O texto SQL fica **dentro do relatório**, na etapa `Sql` de cada consulta — não
há leitura de arquivo `.sql` do disco, nem caminho local. Não é preciso mudar os
seis textos para mudar o período.

A função:

```powerquery
(TextoSql as text) as table =>
let
    Qtd = QtdMesesCompletosCOI,
    QtdValida =
        if Value.Is(Qtd, type number) and Qtd >= 1 and Qtd = Number.RoundDown(Qtd)
        then Int64.From(Qtd)
        else error Error.Record("QtdMesesCompletosCOI inválido",
            "Informe um número inteiro positivo de meses completos (por exemplo, 12).", Qtd),
    Marcador = "DECLARE @PBI_QuantidadeMeses int = 12;",
    MarcadorParticaoInicio = "DECLARE @PBI_ParticaoInicio datetime2(0) = NULL;",
    MarcadorParticaoFim = "DECLARE @PBI_ParticaoFim    datetime2(0) = NULL;",
    Contar = (m as text) => List.Count(Text.PositionOf(TextoSql, m, Occurrence.All)),
    Ocorrencias = Contar(Marcador),
    TextoParametrizado =
        if Ocorrencias <> 1
        then error Error.Record("Consulta COI sem o marcador de período",
            "A linha " & Marcador & " deve aparecer uma única vez no SQL.", Ocorrencias)
        else if Contar(MarcadorParticaoInicio) <> 1 or Contar(MarcadorParticaoFim) <> 1
        then error Error.Record("Consulta COI sem o marcador de partição",
            "As linhas " & MarcadorParticaoInicio & " e " & MarcadorParticaoFim & " devem aparecer uma única vez no SQL.")
        else Text.Replace(Text.Replace(Text.Replace(TextoSql,
            Marcador, "DECLARE @PBI_QuantidadeMeses int = @QtdMesesCompletosCOI;"),
            MarcadorParticaoInicio, "DECLARE @PBI_ParticaoInicio datetime2(0) = @RangeStart;"),
            MarcadorParticaoFim, "DECLARE @PBI_ParticaoFim    datetime2(0) = @RangeEnd;"),
    Fonte = Value.NativeQuery(
        Sql.Database("bdados-14r", "mdb"),
        TextoParametrizado,
        [QtdMesesCompletosCOI = QtdValida, RangeStart = RangeStart, RangeEnd = RangeEnd]),
    // Colunas binárias (UUIDs) não são carregáveis no modelo: viram texto hexadecimal.
    Binarias = List.Select(Table.ColumnNames(Fonte),
        (c) => Type.Is(Type.NonNullable(Type.TableColumn(Value.Type(Fonte), c)), type binary)),
    Resultado = Table.TransformColumns(Fonte,
        List.Transform(Binarias, (c) => {c, (b) => if b = null then null else Binary.ToText(b, BinaryEncoding.Hex), type nullable text}))
in
    Resultado
```

O parâmetro:

```powerquery
12 meta [IsParameterQuery = true, IsParameterQueryRequired = true, Type = "Number"]
```

Cada consulta de tabela:

```powerquery
let
    Sql = "USE mdb;#(lf)SET NOCOUNT ON;#(lf)...",   // o arquivo de powerbi/ inteiro
    Fonte = #"Executar consulta COI"(Sql),
    // (passos proprios da tabela, quando ha: ComDia, ComMes)
    Particao = Table.SelectRows(Fonte, each DateTime.From([<coluna da partição>]) >= RangeStart
        and DateTime.From([<coluna da partição>]) < RangeEnd)
in
    Particao
```

A coluna da partição de cada tabela está na seção 11.

A fonte de dados é fixa (`bdados-14r`, `mdb`), o que mantém a atualização
compatível com o gateway no Serviço; o parâmetro só altera o valor passado ao
SQL. Na primeira atualização depois de trocar um texto SQL, o Power BI Desktop
pede a aprovação da consulta nativa.

### Atualizar o SQL de uma consulta

**Página Inicial › Transformar dados** › selecione a consulta › etapa **Sql** ›
cole o arquivo de `powerbi/` **inteiro** no lugar do texto anterior (o editor
avançado mostra quebras de linha como `#(lf)`). **Fechar e aplicar**. A linha
`DECLARE @PBI_QuantidadeMeses int = 12;` precisa continuar no texto, assim como as duas linhas
`DECLARE @PBI_ParticaoInicio ... = NULL;` e `DECLARE @PBI_ParticaoFim ... = NULL;`.

### Conexão

| Item | Valor |
|---|---|
| Conector | SQL Server, por `Value.NativeQuery` |
| Banco de dados | `mdb` |
| Modo | Importação |
| SQL | o arquivo inteiro, sem selecionar trecho |
| Parâmetro SQL | `@QtdMesesCompletosCOI` (int), vindo de `QtdMesesCompletosCOI` |

Cada consulta é somente leitura e roda num único lote, uma vez por partição
mensal. No Desktop, que não aplica a política, a consulta roda uma vez com
`RangeStart`/`RangeEnd` largos e carrega o período inteiro. No Serviço, só as
partições do período de atualização são reconsultadas (seção 11).

### Tempo de atualização

As consultas de Registrados (detalhe, diário, por hora e por membro) leem o
histórico de eventos de todos os chamados do período e levam de dois a quatro
minutos cada, para sete meses. As só de Encerrados (encerrados e satisfação)
levam segundos.

---

## 8. Conferência depois de atualizar

1. **Registrados fecham.** Linhas do detalhe de registrados = soma de
   `Registrados` do diário = soma de `Registrados` do por hora = soma de
   `Registrados` do por membro.
2. **Encerrados fecham.** Linhas de encerrados = soma de `Encerrados` do diário
   = soma de `Encerrados` do por hora = soma de `Encerrados` do por membro =
   soma de `EncerradosComoResponsavel` do por membro = linhas do detalhe de
   satisfação.
3. **Calendário completo.** Uma linha por dia no diário; 24 linhas por mês nas
   consulta por hora.
4. **Sem duplicidade.** Nos três detalhes, número de linhas = número de SDMs
   distintos; no por membro, uma linha por mês e conta.
5. **Tipos fecham.** Incidentes + Solicitações = total, em cada detalhe.
6. **Regra de Registrados.** Para o mesmo período, `queries/consulta_coi_registrados_validacao.sql`
   com as 16 asserções em `SIM`.

---

## 9. Limitações

- **Registrados e Encerrados não são o mesmo universo.** Registrado é a primeira
  entrada no COI; Encerrado é o fechamento no grupo alvo. `Registrados` menos
  `Encerrados` não é o estoque em aberto do COI.
- **Cobertura a partir de março de 2026.** O piso de período acompanha o grupo
  alvo de Encerrados (seção 3). Meses anteriores são do contrato antigo e ficam
  para as consultas de `queries/`, com `@COI_Antigo`. Em março, os
  encerramentos que ficaram no grupo antigo também ficam fora.
- **Membro do grupo COI é a composição de hoje.** `TipoConta` usa `grpmem`, que
  guarda os membros atuais dos dois grupos do COI. Quem saiu da equipe aparece
  como `Fora do grupo COI`, inclusive nos meses em que ainda era membro, assim
  como analistas que o relatório do fornecedor lista no COI e que não constam
  hoje de `grpmem`. Por isso `TipoConta` serve para ler a tabela, não para
  filtrar o indicador.
- **Quem registrou é quem abriu.** Registrados por membro usa `log_agent`; num
  chamado transferido para o COI, quem abriu é de outra fila e aparece como
  `Fora do grupo COI`. Os registros das automações aparecem como `Conta técnica
  / automação`.
- **Meses fechados podem mudar.** As consultas leem o estado atual da base; uma
  correção posterior num chamado muda o resultado de uma nova atualização.
- **Satisfação** quase nunca tem resposta nas filas do COI: o SDM registra o
  pedido de pesquisa, mas quase nenhum vira pesquisa respondida.

---

## 10. Alertas de manutenção

- **A regra vive nas consultas de referência.** As consultas do Power BI são o
  texto delas, com as adaptações deste documento marcadas no próprio SQL com
  `[POWER BI]`. Uma mudança de regra é feita na referência e replicada na versão
  do Power BI.
- **Bloco canônico de Registrados.** O trecho entre `INICIO` e `FIM REGRA
  CANONICA DE REGISTRADOS COI` é idêntico, byte a byte, nas nove consultas de
  Registrados de referência (as sete originais e as de Registrados × Encerrados
  por membro e por hora) e nas quatro do Power BI que o usam (detalhe, diário,
  por hora e por membro). A igualdade é conferida pelo SHA256 do trecho.
- **Bloco das contas técnicas.** O trecho `REGRA COMPARTILHADA TECNICOS COI` é
  idêntico nas duas consultas de contas técnicas de `queries/`. Nenhuma consulta
  do painel o usa.
- **Valores que não são parâmetros.** `@TransIniBR`, `@TransFimBR`, os UUIDs do
  COI, a lista de nomes do COI e a lista de filas do Task Scheduler descrevem
  fatos; não são ajustes de período.
- **Colunas.** Os nomes e a ordem das colunas são os da referência. Uma coluna
  nova na referência precisa entrar também na versão do Power BI.

---

## 11. Atualização incremental

A partir do painel `v5-incremental` (14/12/2026), as seis tabelas são carregadas
em **partições mensais** (horário de Brasília). O período não mudou: só meses
completos, de `QtdMesesCompletosCOI` meses antes do mês corrente, nunca antes de
01/03/2026 (seção 3). Como o período é feito de meses inteiros, cada partição
fica inteira dentro ou inteira fora dele. Não é preciso tabela de janela no modelo.

### Por tabela

| Tabela | Grão (chave) | Coluna da partição | O que decide o mês |
|---|---|---|---|
| Chamados Encerrados | um chamado (`SDM`) | `Data de Encerramento` | `close_date` |
| Pesquisas de Satisfação | um chamado encerrado (`SDM`) | `DataEncerramento` | `close_date`. A pesquisa e a solicitação acompanham o chamado, mesmo que cheguem depois |
| Chamados Registrados | um chamado (`SDM`) | `DataRegistroCOI` | primeira entrada no COI, reconstruída sobre a **vida inteira** do chamado |
| Movimentação Diária | um dia (`Dia`) | `Dia` | o dia; Registrados pela `DataRegistroCOI`, Encerrados pelo `close_date` |
| Movimentação por Hora | mês e hora (`Ano`, `Mes`, `Hora`) | `MesInicio` | o mês do evento |
| Movimentação por Membro | mês e conta (`Ano`, `Mes`, `MembroUUID`…) | `MesInicio` | o mês do evento |

Política das seis: **arquivar 12 meses**, **atualizar 3** (mês corrente e dois
anteriores), granularidade mensal, sem detecção de alterações.

- **Por que 12.** É o padrão de `QtdMesesCompletosCOI`: o mês corrente, ainda
  fora do período, mais 12 meses completos.
- **Por que 3.** O mês que acabou de fechar entra quando o mês vira. Ele está
  dentro das 3 partições relidas, assim como o anterior a ele, para ajustes
  logo depois do fechamento.
- **Satisfação.** Nos dados de 14/12/2026, as 3 pesquisas respondidas chegaram no
  mesmo dia ou no dia seguinte ao encerramento, e as 3.264 solicitações foram
  feitas até o encerramento. Uma resposta que chegue mais de dois meses depois só
  aparece na próxima carga completa.

### Como o SQL recebe a partição

Cada arquivo de `powerbi/` tem, logo depois do período automático, as linhas:

```sql
DECLARE @PBI_ParticaoInicio datetime2(0) = NULL;
DECLARE @PBI_ParticaoFim    datetime2(0) = NULL;
```

Fora do Power BI ficam `NULL`, e o resultado é exatamente o de antes. A função
`Executar consulta COI` troca as duas por `@RangeStart` e `@RangeEnd`, passados
como parâmetros SQL tipados. O período vira a **interseção** da partição com o
período automático: o mês corrente e os meses antes de 01/03/2026 saem vazios.
Os filtros em epoch inteiro (`open_date`, `close_date`, `act_log.system_time`)
continuam sargáveis, com `OPTION (RECOMPILE)`.

Regras que **não** mudam com a partição:

- **Registrados.** O conjunto candidato (abertos no período, ou com entrada no
  COI no período) é lido pela partição. A `DataRegistroCOI` continua
  reconstruída sobre todo o histórico do chamado, e o chamado entra na partição
  do mês da primeira entrada. A automação (Task Scheduler/SESUC, Zabbix
  Monitor, Robô COI), as contas técnicas, o registro direto e as ressalvas não
  mudam.
- **`AbertoAntesDoPeriodo`** compara a abertura com o início do **período**
  (`@JanelaInicioEpoch`), nunca com o início da partição. Numa partição antiga,
  que não é relida, a coluna guarda o período da última leitura. Ela não é usada
  em visual nem em medida.
- **Registrador, responsável e autor** continuam distintos: cada coluna vem da
  mesma regra de antes, por chamado.
- **Agregados.** Diário, por hora e por membro agregam dentro do mês. Como a
  partição é o mês, nenhum grão aparece em duas partições.

### Parâmetro `QtdMesesCompletosCOI` e política

No Serviço, a política decide quais meses existem: arquivar 12 limita o período
a 12 meses completos, mesmo com o parâmetro maior. Para mais meses, mude o
parâmetro **e** o "arquivar" da política para o mesmo número. Com o parâmetro
menor que 12, as partições mais antigas existem mas saem vazias.

### Fuso do Serviço

O Serviço decide quais meses existem pela data no fuso da atualização agendada.
Com o fuso em *(UTC-03:00) Brasília*, os meses coincidem com os do período.

Com o fuso padrão (UTC), ou por XMLA (sempre UTC), uma atualização entre 21h e
24h do último dia do mês já está no mês seguinte e descarta o mês mais antigo 3
horas antes. Até a próxima atualização, o painel mostra 11 meses, **nunca mais**
que o período.

### Dados que mudam depois de carregados

Partição com mais de 3 meses não é relida. Ficam desatualizados, até a próxima
carga completa:

- o chamado reaberto, que, se fechar de novo, ganha outra linha no mês novo;
- o chamado que trocou de grupo depois de encerrado (Encerrados exige o grupo
  atual = COI);
- a pesquisa respondida tarde;
- a correção de log que mude a reconstrução da entrada no COI;
- a exclusão.

`DISTINCTCOUNT` não resolve. Tratamento: **carga completa mensal**, depois do
fechamento do mês, e sempre que houver correção conhecida. No Premium ou PPU,
use XMLA `refresh full`. No Pro, republique e atualize. A validação no Serviço
está **pendente**; nenhum agendamento foi criado.

### Conferência (14/12/2026, banco de produção, só leitura)

Para cada tabela, foram comparados o arquivo anterior (HEAD) com o atual sem
partição, e a união das partições de 02/2026 a 12/2026 com a carga completa.
Em todas as seis tabelas, HEAD e atual deram o mesmo resultado. A união das
partições foi igual à carga completa, sem linha fora da partição e sem grão
duplicado. As partições de 02/2026 e 12/2026 saíram vazias.

| Tabela | Linhas | Grão | Totais conferidos (completa = união) |
|---|---|---|---|
| Encerrados | 5 093 | SDM | Incidente 856, Solicitação 4 237; CL 4 298, CLUNRSLV 795 |
| Satisfação | 5 093 | SDM | com satisfação 3, sem 5 090 |
| Registrados (detalhe) | 33 208 | SDM | por tipo, por automação (não automatizado 8 410, Robô COI 5 283, Task Scheduler/SESUC 16 644, Zabbix 2 871) e por forma de registro (automação 14 461, transferido 2 390, aberto no COI 11 357, inferido 4 970, outras 30) |
| Diária | 275 | Dia | Registrados 33 208, Encerrados 5 093 |
| Por hora | 216 | Ano + Mês + Hora | 9 meses em cada uma das 24 horas; mesmas somas |
| Por membro | 1 435 | Ano + Mês + membro + tipo de conta | por tipo de conta; Registrados, Encerrados e Encerrados como responsável |

- **Registrados por mês, de março a novembro:** 4 342, 3 680, 3 422, 3 483,
  3 398, 3 679, 3 723, 3 818 e 3 663.
- **Encerrados por mês, de março a novembro:** 478, 728, 593, 612, 583, 589,
  453, 522 e 535.
- A primeira entrada no COI continua vindo do histórico inteiro do chamado. As
  contagens por forma de registro e por automação foram iguais na versão
  anterior e na atual.
- **Pesquisa respondida tarde:** as 3 pesquisas respondidas chegaram até 1 dia
  depois do encerramento, e as 3 264 solicitações de pesquisa foram feitas até
  o encerramento. Os 3 meses de atualização cobrem esse atraso com folga.
- **Tempo no SQL** (mesmo servidor, execuções em sequência):
  - Registrados: 386 s na carga completa; a maior partição, 72 s.
  - Diária: 247 s na carga completa; a maior partição, 66 s.
  - As três partições de uma atualização incremental somam menos que a carga
    completa.
- **Desktop.** PBIX `painel-coi-atualizado-2026-12-14-v5-incremental.pbix`,
  fora do Git:
  - as seis consultas nativas foram aprovadas só com texto idêntico ao destes
    arquivos;
  - a atualização com a política desativada levou 846 s;
  - as seis tabelas foram iguais ao SQL, linha a linha e em todas as colunas;
  - a Visão Geral mostrou 33 208 registrados e 5 093 encerrados;
  - medidas, relacionamentos e páginas ficaram iguais ao PBIX anterior: só
    mudaram as partições e a política.

### Reconciliação de partições

O script `tools/reconciliar_particoes.ps1` compara, mês a mês, o SQL (só leitura)
com a partição guardada no modelo. Ele imprime, sem executar, o comando TMSL
das partições divergentes. Exemplo:

```powershell
.\tools\reconciliar_particoes.ps1 -ArquivoSql .\powerbi\consulta_coi_encerrados_power_bi.sql `
    -Xmla <endpoint> -Tabela 'Chamados Encerrados' -ColunaParticao 'Data de Encerramento' `
    -Meses 2026-10,2026-11
```

Testado em 14/12/2026 no PBIX v5, sem divergência, em cinco tabelas nos meses
02, 03, 11 e 12/2026: Encerrados, Satisfação, Diária, por Hora e por Membro.

**Registrados** (14/12/2026, PBIX v5, coluna `DataRegistroCOI`, 11/2025 a
12/2026, 595 s):

- 11/2025 a 02/2026 e 12/2026: vazios nos dois lados;
- 03 a 10/2026: iguais, 30 colunas;
- 11/2026: **DIVERGENTE**, com 3 663 linhas dos dois lados. Os SDMs 1748566,
  1748576, 1748581 e 1749203 diferem em categoria, resumo, grupo atual e nas
  contagens derivadas. O `last_mod_dt` do SDM mostra que os quatro foram
  editados em 14/12/2026, entre 15:30 e 15:44, depois de o PBIX ser salvo
  (13:50). É alteração real no SDM, não erro do script nem da regra. 11/2026
  está entre os 3 meses atualizados, então a próxima atualização corrige; o
  script imprimiu o TMSL da partição, que não foi executado.
