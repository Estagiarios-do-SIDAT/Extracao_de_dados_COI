# =============================================================================
# HISTORICO - NAO USAR. Ferramenta da atualizacao incremental (particoes
# mensais com TMSL/XMLA no Power BI Desktop), removida em 15/12/2026: os paineis
# voltaram a carga completa convencional para que o PBIX completo possa ser
# baixado do Power BI Service. Mantida so como registro do que foi feito ate
# 14/12/2026. Nunca execute TMSL/XMLA contra o Power BI Service.
# =============================================================================
<#
.SYNOPSIS
    Reconciliacao de particoes da atualizacao incremental: compara, mes a mes, o
    que o SQL devolve HOJE (fonte) com o que esta guardado no modelo (destino).

.DESCRIPTION
    Uma particao fora do periodo de atualizacao nao e relida pelo Power BI. Se o
    SDM mudou depois (reabertura, fechamento retroativo, troca de grupo, correcao
    de log, pesquisa tardia, exclusao), a particao fica diferente de uma carga
    completa. Este script encontra essas particoes:

      1. Fonte: para cada mes, executa a consulta do Power BI exatamente como o
         Power BI executa (mesmo texto SQL, parametros @RangeStart/@RangeEnd e,
         quando houver, @Feriados e @QtdMesesCompletosCOI). Somente leitura.
      2. Destino: le as linhas do mesmo mes na tabela do modelo, pelo endpoint
         XMLA (Power BI Desktop local: localhost:<porta>; Servico: endpoint XMLA
         do workspace, que exige Premium/PPU e autenticacao propria do usuario).
      3. Compara o multiconjunto das linhas (todas as colunas em comum; texto sem
         diferenca de maiusculas nem espaco final, como o VertiPaq guarda).
      4. Lista os meses divergentes e IMPRIME o comando TMSL para atualizar so
         essas particoes. O script NAO executa o comando: quem decide e executa e
         o responsavel pelo modelo publicado.

    Fonte da consulta (um dos dois):
      -ArquivoM    .m gerado por tools/gerar_powerbi_m.ps1 (Protect4, Decision,
                   Virtual TI): o SqlTexto e extraido do .m; @Feriados vem do
                   arquivo de feriados do repositorio.
      -ArquivoSql  arquivo de powerbi/ do COI: as linhas
                   @PBI_QuantidadeMeses/@PBI_ParticaoInicio/@PBI_ParticaoFim sao
                   trocadas pelos parametros, como faz a funcao Executar consulta COI.

.EXAMPLE
    .\tools\reconciliar_particoes.ps1 -ArquivoM .\powerbi\consulta_protect4_faia_farc_power_bi.m `
        -Xmla localhost:56875 -Tabela Apuracao -ColunaParticao 'Início do Ciclo' -Meses 2026-11,2026-12
#>
param(
    [string]$ArquivoM,
    [string]$ArquivoSql,
    [Parameter(Mandatory = $true)][string]$Xmla,
    [string]$Catalogo,
    [Parameter(Mandatory = $true)][string]$Tabela,
    [Parameter(Mandatory = $true)][string]$ColunaParticao,
    [Parameter(Mandatory = $true)][string[]]$Meses,
    [int]$QtdMesesCompletosCOI = 12,
    [string]$ArquivoFeriados,
    [switch]$Detalhe,
    [string]$Servidor = 'bdados-14r',
    [string]$Banco = 'mdb',
    [string]$AdomdDll = 'C:\Program Files (x86)\Microsoft SQL Server Management Studio 19\Common7\IDE\Microsoft.AnalysisServices.AdomdClient.dll'
)
$ErrorActionPreference = 'Stop'
if ([bool]$ArquivoM -eq [bool]$ArquivoSql) { throw 'Informe -ArquivoM ou -ArquivoSql (um dos dois).' }
# Com powershell.exe -File, "-Meses 2026-11,2026-12" chega como um texto so.
$Meses = @($Meses | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$inv = [System.Globalization.CultureInfo]::InvariantCulture

# ---- Texto SQL, como o Power BI envia ------------------------------------------
$parametros = @{}
if ($ArquivoM) {
    $m = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $ArquivoM).Path, [Text.Encoding]::UTF8)
    $i = $m.IndexOf('SqlTexto = "'); if ($i -lt 0) { throw 'SqlTexto nao encontrado no .m' }
    $i += 'SqlTexto = "'.Length; $sb = New-Object Text.StringBuilder
    while ($true) {
        $c = $m[$i]
        if ($c -eq '"') { if ($m[$i + 1] -eq '"') { [void]$sb.Append('"'); $i += 2; continue }; break }
        [void]$sb.Append($c); $i++
    }
    $sql = $sb.ToString().Replace('#(#)(', '#(')
    if (-not $sql.Contains('@RangeStart')) { throw 'O .m nao e de atualizacao incremental (sem @RangeStart).' }
    if ($sql.Contains('@Feriados')) {
        . (Join-Path $PSScriptRoot 'feriados.ps1')
        if (-not $ArquivoFeriados) { $ArquivoFeriados = Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\feriados.txt' }
        $parametros['@Feriados'] = ConvertTo-FeriadosJson -Lista (Get-ListaFeriados -Feriados (Read-ArquivoFeriados -Arquivo $ArquivoFeriados))
    }
} else {
    $sql = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $ArquivoSql).Path, [Text.Encoding]::UTF8).Replace("`r`n", "`n")
    foreach ($par in @(
        @('DECLARE @PBI_QuantidadeMeses int = 12;', 'DECLARE @PBI_QuantidadeMeses int = @QtdMesesCompletosCOI;'),
        @('DECLARE @PBI_ParticaoInicio datetime2(0) = NULL;', 'DECLARE @PBI_ParticaoInicio datetime2(0) = @RangeStart;'),
        @('DECLARE @PBI_ParticaoFim    datetime2(0) = NULL;', 'DECLARE @PBI_ParticaoFim    datetime2(0) = @RangeEnd;'))) {
        $n = ([regex]::Matches($sql, [regex]::Escape($par[0]))).Count
        if ($n -ne 1) { throw "Marcador '$($par[0])' aparece $n vezes (esperado 1)." }
        $sql = $sql.Replace($par[0], $par[1])
    }
    $parametros['@QtdMesesCompletosCOI'] = $QtdMesesCompletosCOI
}

function Normalizar($v) {
    if ($null -eq $v -or $v -is [DBNull]) { return '' }
    if ($v -is [datetime]) { return $v.ToString('yyyy-MM-dd HH:mm:ss', $inv) }
    if ($v -is [byte[]]) { return ([BitConverter]::ToString($v)).Replace('-', '').ToLowerInvariant() }
    if ($v -is [bool]) { return $v.ToString() }
    if ($v -is [IFormattable]) { return ([math]::Round([double]$v, 9)).ToString('R', $inv) }
    return ([string]$v).TrimEnd().ToLowerInvariant()
}
function Contar($linhas) { $h = @{}; foreach ($l in $linhas) { if ($h.ContainsKey($l)) { $h[$l]++ } else { $h[$l] = 1 } }; return $h }

Add-Type -Path $AdomdDll
$cnA = New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection ("Data Source=$Xmla" + $(if ($Catalogo) { ";Initial Catalog=$Catalogo" } else { '' }))
$cnA.Open()
$cnS = New-Object System.Data.SqlClient.SqlConnection ("Server=$Servidor;Database=$Banco;Integrated Security=SSPI;Application Name=FAIA-FARC reconciliar_particoes;ApplicationIntent=ReadOnly")
$cnS.Open()
$tq = "'" + $Tabela.Replace("'", "''") + "'"; $cq = "[" + $ColunaParticao.Replace(']', ']]') + "]"
$divergentes = @()
try {
    foreach ($mes in $Meses) {
        $ini = [datetime]::ParseExact($mes + '-01', 'yyyy-MM-dd', $inv); $fim = $ini.AddMonths(1)
        # Fonte
        $cmd = $cnS.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 3600
        foreach ($k in $parametros.Keys) { [void]$cmd.Parameters.AddWithValue($k, $parametros[$k]) }
        $p1 = $cmd.Parameters.Add('@RangeStart', [Data.SqlDbType]::DateTime); $p1.Value = $ini
        $p2 = $cmd.Parameters.Add('@RangeEnd', [Data.SqlDbType]::DateTime); $p2.Value = $fim
        $rd = $cmd.ExecuteReader(); while ($rd.FieldCount -eq 0 -and $rd.NextResult()) { }
        $colsF = @(0..($rd.FieldCount - 1) | ForEach-Object { $rd.GetName($_) }); $fonte = @()
        while ($rd.Read()) { $v = New-Object object[] $rd.FieldCount; [void]$rd.GetValues($v); $fonte += ,$v }  # GetValues: byte[] nao e desenrolado pelo pipeline
        $rd.Close()
        # A coluna da particao filtra a fonte como o filtro semiaberto do .m.
        $ip = [array]::IndexOf($colsF, $ColunaParticao)
        if ($ip -ge 0) { $fonte = @($fonte | Where-Object { $_[$ip] -isnot [DBNull] -and [datetime]$_[$ip] -ge $ini -and [datetime]$_[$ip] -lt $fim }) }
        # Destino
        $dax = "EVALUATE FILTER($tq, $tq$cq >= DATE($($ini.Year), $($ini.Month), 1) && $tq$cq < DATE($($fim.Year), $($fim.Month), 1))"
        $c2 = $cnA.CreateCommand(); $c2.CommandText = $dax; $r2 = $c2.ExecuteReader()
        $colsD = @(0..($r2.FieldCount - 1) | ForEach-Object { $n = $r2.GetName($_); if ($n -match '\[(.*)\]$') { $Matches[1] } else { $n } })
        $destino = @(); while ($r2.Read()) { $v = New-Object object[] $r2.FieldCount; [void]$r2.GetValues($v); $destino += ,$v }
        $r2.Close()
        $comuns = @($colsF | Where-Object { $colsD -contains $_ })
        $iF = @($comuns | ForEach-Object { [array]::IndexOf($colsF, $_) }); $iD = @($comuns | ForEach-Object { [array]::IndexOf($colsD, $_) })
        $hF = Contar @($fonte | ForEach-Object { $l = $_; ($iF | ForEach-Object { Normalizar $l[$_] }) -join [char]0x1F })
        $hD = Contar @($destino | ForEach-Object { $l = $_; ($iD | ForEach-Object { Normalizar $l[$_] }) -join [char]0x1F })
        $igual = ($hF.Count -eq $hD.Count) -and -not @($hF.Keys | Where-Object { $hD[$_] -ne $hF[$_] })
        "{0}: fonte {1} linhas, modelo {2} linhas, {3} colunas comparadas -> {4}" -f $mes, $fonte.Count, $destino.Count, $comuns.Count, $(if ($igual) { 'igual' } else { 'DIVERGENTE' })
        if (-not $igual) {
            $divergentes += $ini
            if ($Detalhe) {
                $sF = @($hF.Keys | Where-Object { $hD[$_] -ne $hF[$_] } | Select-Object -First 3)
                $sD = @($hD.Keys | Where-Object { $hF[$_] -ne $hD[$_] } | Select-Object -First 3)
                '  colunas: ' + ($comuns -join ' | ')
                foreach ($k in $sF) { '  so na fonte : ' + $k.Replace([string][char]0x1F, ' | ') }
                foreach ($k in $sD) { '  so no modelo: ' + $k.Replace([string][char]0x1F, ' | ') }
            }
        }
    }
    if ($divergentes.Count -eq 0) { 'Nenhuma particao divergente.'; return }
    # Nomes das particoes de politica (so existem no Servico; no Desktop ha uma particao so).
    $c3 = $cnA.CreateCommand()
    $c3.CommandText = "SELECT [Name], [RangeStart], [RangeEnd], [TableID] FROM `$SYSTEM.TMSCHEMA_PARTITIONS"
    $r3 = $c3.ExecuteReader(); $parts = @(); while ($r3.Read()) { $parts += [pscustomobject]@{ Nome = $r3.GetValue(0); Ini = $r3.GetValue(1); Fim = $r3.GetValue(2) } }; $r3.Close()
    $nomes = foreach ($d in $divergentes) { $p = $parts | Where-Object { $_.Ini -isnot [DBNull] -and $_.Ini -le $d -and $_.Fim -gt $d } | Select-Object -First 1; if ($p) { $p.Nome } else { "<particao de $($d.ToString('yyyy-MM'))>" } }
    $c4 = $cnA.CreateCommand(); $c4.CommandText = 'select [CATALOG_NAME] from $SYSTEM.DBSCHEMA_CATALOGS'; $r4 = $c4.ExecuteReader(); [void]$r4.Read(); $db = if ($Catalogo) { $Catalogo } else { $r4.GetValue(0) }; $r4.Close()
    $objs = ($nomes | ForEach-Object { '{"database":"' + $db + '","table":"' + $Tabela + '","partition":"' + $_ + '"}' }) -join ','
    ''
    'Particoes divergentes: ' + (($divergentes | ForEach-Object { $_.ToString('yyyy-MM') }) -join ', ')
    'Comando TMSL sugerido (NAO executado; rodar no endpoint XMLA do Servico, Premium/PPU, depois de conferir):'
    '{"refresh":{"type":"full","objects":[' + $objs + ']}}'
    'Depois, se houver tabelas calculadas (ex.: Decision), rode {"refresh":{"type":"calculate","objects":[{"database":"' + $db + '"}]}}.'
} finally { $cnS.Close(); $cnA.Close() }
