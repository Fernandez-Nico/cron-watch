[CmdletBinding()]
param(
    [string]$Baseline = "",
    [string]$SaveBaseline = "",
    [switch]$IncludeMicrosoft,
    [switch]$Quiet,
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Show-Help {
    @"
Uso: .\windows\cron-watch.ps1 [opciones]

Audita tareas programadas en Windows (Get-ScheduledTask) en local.

Opciones:
  -Baseline FILE          Compara el inventario actual con un baseline JSON previo
  -SaveBaseline FILE      Guarda el snapshot actual (JSON) en FILE
  -IncludeMicrosoft       Incluye tareas bajo \Microsoft\ (excluidas por defecto)
  -Quiet                  Salida minima (OK / WARN)
  -Help                   Muestra esta ayuda

Codigos de salida:
  0  Sin hallazgos ni cambios respecto a la linea base
  1  Error de uso o archivo inaccesible
  2  Hallazgos heuristicos o drift frente a la linea base
"@
}

if ($Help) {
    Show-Help
    exit 0
}

if (-not (Get-Command -Name Get-ScheduledTask -ErrorAction SilentlyContinue)) {
    [Console]::Error.WriteLine("Error: Get-ScheduledTask no esta disponible en este entorno.")
    exit 1
}

try {
    $tasks = Get-ScheduledTask -ErrorAction Stop
}
catch {
    [Console]::Error.WriteLine("Error al consultar el Programador de tareas: $($_.Exception.Message)")
    exit 1
}

$entries = New-Object System.Collections.Generic.List[object]

foreach ($task in $tasks) {
    $taskPath = [string]$task.TaskPath
    if (-not $IncludeMicrosoft -and ($taskPath -like "\Microsoft*" -or $taskPath -like "/Microsoft*")) {
        continue
    }

    $actionsText = @()
    $state = [string]$task.State
    $author = ""
    if ($task.Principal -and $task.Principal.UserId) {
        $author = [string]$task.Principal.UserId
    }

    foreach ($action in @($task.Actions)) {
        $exec = [string]$action.Execute
        $argsText = [string]$action.Arguments
        $combined = ($exec + " " + $argsText).Trim()
        if ($combined) {
            $actionsText += $combined
        }
    }

    $commandSummary = if ($actionsText.Count -gt 0) { ($actionsText -join " | ") } else { "<sin accion>" }

    $entries.Add([PSCustomObject]@{
        TaskPath = $taskPath
        TaskName = [string]$task.TaskName
        State    = $state
        Author   = $author
        Command  = $commandSummary
    })
}

$sortedEntries = @($entries | Sort-Object -Property TaskPath, TaskName, Command)

if ($SaveBaseline) {
    $saveDir = Split-Path -Path $SaveBaseline -Parent
    if ($saveDir -and -not (Test-Path -LiteralPath $saveDir)) {
        New-Item -ItemType Directory -Force -Path $saveDir | Out-Null
    }
    $sortedEntries | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $SaveBaseline -Encoding UTF8
}

$findings = New-Object System.Collections.Generic.List[string]

$patternEncoded = '-(enc|encodedcommand|ec)\b'
$patternDownload = '(invoke-webrequest|iwr|invoke-restmethod|irm|downloadstring|downloadfile|start-bitstransfer|bitsadmin|certutil|curl(\.exe)?|wget(\.exe)?)'
$patternHidden = '-(w|windowstyle)\s+hidden\b'
$patternTemp = '(\\appdata\\local\\temp\\|\\users\\public\\|\\programdata\\|\\windows\\temp\\|/tmp/|/dev/shm/)'
$patternDynamic = '(iex\b|invoke-expression\b|frombase64string|bypass\b|mshta(\.exe)?|regsvr32(\.exe)?|rundll32(\.exe)?)'

foreach ($item in $sortedEntries) {
    $cmd = $item.Command
    $cmdLower = $cmd.ToLowerInvariant()
    $reasons = New-Object System.Collections.Generic.List[string]

    if ($cmdLower -match $patternEncoded) {
        $reasons.Add("comando codificado (-EncodedCommand)")
    }
    if ($cmdLower -match $patternDownload) {
        $reasons.Add("patron de descarga/transferencia")
    }
    if ($cmdLower -match $patternHidden) {
        $reasons.Add("ventana oculta")
    }
    if ($cmdLower -match $patternTemp) {
        $reasons.Add("ruta temporal o escribible")
    }
    if ($cmdLower -match $patternDynamic) {
        $reasons.Add("ejecucion dinamica o LOLBin")
    }

    if ($reasons.Count -gt 0) {
        $findings.Add("$($item.TaskPath)$($item.TaskName) -> $($reasons -join ', ') :: $cmd")
    }
}

$added = New-Object System.Collections.Generic.List[string]
$removed = New-Object System.Collections.Generic.List[string]

if ($Baseline) {
    if (-not (Test-Path -LiteralPath $Baseline -PathType Leaf)) {
        [Console]::Error.WriteLine("Error: no se puede leer la linea base: $Baseline")
        exit 1
    }

    try {
        $rawBase = Get-Content -LiteralPath $Baseline -Raw -Encoding UTF8
        $baseItems = if ([string]::IsNullOrWhiteSpace($rawBase)) { @() } else { @($rawBase | ConvertFrom-Json) }
    }
    catch {
        [Console]::Error.WriteLine("Error al parsear la linea base JSON: $($_.Exception.Message)")
        exit 1
    }

    $currMap = @{}
    foreach ($e in $sortedEntries) {
        $key = "$($e.TaskPath)|$($e.TaskName)|$($e.Command)"
        $currMap[$key] = $e
    }

    $baseMap = @{}
    foreach ($b in $baseItems) {
        $key = "$($b.TaskPath)|$($b.TaskName)|$($b.Command)"
        $baseMap[$key] = $b
    }

    foreach ($k in ($currMap.Keys | Sort-Object)) {
        if (-not $baseMap.ContainsKey($k)) {
            $e = $currMap[$k]
            $added.Add("$($e.TaskPath)$($e.TaskName) :: $($e.Command)")
        }
    }

    foreach ($k in ($baseMap.Keys | Sort-Object)) {
        if (-not $currMap.ContainsKey($k)) {
            $b = $baseMap[$k]
            $removed.Add("$($b.TaskPath)$($b.TaskName) :: $($b.Command)")
        }
    }
}

$hasWarn = ($findings.Count -gt 0) -or ($added.Count -gt 0) -or ($removed.Count -gt 0)

if ($Quiet) {
    if ($hasWarn) {
        Write-Output "WARN"
        exit 2
    }
    else {
        Write-Output "OK"
        exit 0
    }
}

Write-Output "Tareas auditadas     : $($sortedEntries.Count)"
Write-Output "Hallazgos heuristicos: $($findings.Count)"
foreach ($f in $findings) {
    Write-Output "  - $f"
}

if ($Baseline) {
    Write-Output "Drift vs baseline    : +$($added.Count) / -$($removed.Count)"
    foreach ($a in $added) {
        Write-Output "  + $a"
    }
    foreach ($r in $removed) {
        Write-Output "  - $r"
    }
}

if ($hasWarn) {
    exit 2
}
exit 0
