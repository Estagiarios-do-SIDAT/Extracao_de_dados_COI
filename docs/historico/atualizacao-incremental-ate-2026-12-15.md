# Histórico — atualização incremental (14/12/2026 a 15/12/2026)

> **Não vale mais.** Em 15/12/2026 a atualização incremental foi retirada do
> modelo (política, `RangeStart`/`RangeEnd` e partições), para o PBIX completo
> poder ser baixado do Power BI Service. O painel volta a fazer carga completa a
> cada atualização (ver `powerbi/powerbi-query.md`, seção "Carga completa (sem
> atualização incremental)"). O texto abaixo é a seção como estava antes da
> retirada, guardada só como registro. O script `tools/reconciliar_particoes.ps1`
> foi movido para `tools/historico/`. As seções 1 a 10 voltaram ao texto
> anterior ao incremental (commit `6a754ce`).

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
