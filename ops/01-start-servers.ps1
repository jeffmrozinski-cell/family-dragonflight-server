[CmdletBinding()]
param(
    [bool]$StartBnet = $true,
    [bool]$StartWorld = $true,
    [switch]$Visible
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-ServerPath {
    param(
        [Parameter(Mandatory = $true)][string]$BinDirectory,
        [Parameter(Mandatory = $true)][string]$FileName
    )

    $path = Join-Path $BinDirectory $FileName
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Server executable not found: $path"
    }

    return [System.IO.Path]::GetFullPath($path)
}

function Get-ServerProcessMatches {
    param([Parameter(Mandatory = $true)][string]$ProcessName)

    return @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)
}

function New-ServerStartResult {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Requested,
        [Parameter(Mandatory = $true)][string]$ExecutablePath,
        [string]$Action,
        [int]$ProcessId,
        [string]$ObservedPath,
        [int]$MatchCount
    )

    return [ordered]@{
        name = $Name
        requested = $Requested
        action = $Action
        pid = $ProcessId
        executablePath = $ExecutablePath
        observedPath = $ObservedPath
        matchCount = $MatchCount
    }
}

function Start-ServerRole {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Requested,
        [Parameter(Mandatory = $true)][string]$ExecutablePath,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [Parameter(Mandatory = $true)][bool]$UseVisibleMode
    )

    $matches = @(Get-ServerProcessMatches -ProcessName $Name)
    if (-not $Requested) {
        return (New-ServerStartResult -Name $Name -Requested $false -ExecutablePath $ExecutablePath -Action 'skipped' -MatchCount $matches.Count)
    }

    if ($matches.Count -gt 1) {
        $pids = ($matches | ForEach-Object { $_.Id }) -join ', '
        throw "Duplicate process detection for $Name failed closed. PIDs: $pids"
    }

    if ($matches.Count -eq 1) {
        $existing = $matches[0]
        $observedPath = $null
        try {
            $observedPath = $existing.Path
        }
        catch {
            $observedPath = $null
        }

        return (New-ServerStartResult -Name $Name -Requested $true -ExecutablePath $ExecutablePath -Action 'reused' -ProcessId $existing.Id -ObservedPath $observedPath -MatchCount 1)
    }

    $windowStyle = if ($UseVisibleMode) { 'Normal' } else { 'Hidden' }
    $started = Start-Process -FilePath $ExecutablePath -WorkingDirectory $WorkingDirectory -PassThru -WindowStyle $windowStyle

    Start-Sleep -Milliseconds 300
    if ($started.HasExited) {
        throw "$Name exited immediately after launch."
    }

    $startedPath = $null
    try {
        $startedPath = $started.Path
    }
    catch {
        $startedPath = $ExecutablePath
    }

    return (New-ServerStartResult -Name $Name -Requested $true -ExecutablePath $ExecutablePath -Action 'startedByRun' -ProcessId $started.Id -ObservedPath $startedPath -MatchCount 1)
}

function Invoke-StartServers {
    param(
        [bool]$StartBnet = $true,
        [bool]$StartWorld = $true,
        [switch]$Visible
    )

    $root = Split-Path -Parent $PSScriptRoot
    $bin = Join-Path $root 'runtime\bin'
    $out = Join-Path $root 'out.txt'

    $bnetPath = Resolve-ServerPath -BinDirectory $bin -FileName 'bnetserver.exe'
    $worldPath = Resolve-ServerPath -BinDirectory $bin -FileName 'worldserver.exe'

    $result = [ordered]@{
        generatedAt = (Get-Date).ToString('o')
        visibleMode = [bool]$Visible
        startBnet = [bool]$StartBnet
        startWorld = [bool]$StartWorld
        services = @()
    }

    $result.services += @(Start-ServerRole -Name 'bnetserver' -Requested $StartBnet -ExecutablePath $bnetPath -WorkingDirectory $bin -UseVisibleMode:$Visible)
    $result.services += @(Start-ServerRole -Name 'worldserver' -Requested $StartWorld -ExecutablePath $worldPath -WorkingDirectory $bin -UseVisibleMode:$Visible)

    $resultJson = $result | ConvertTo-Json -Depth 6
    $header = @(
        '===== start bnetserver and worldserver =====',
        "Generated: $($result.generatedAt)",
        "VisibleMode: $($result.visibleMode)",
        "StartBnet: $($result.startBnet)",
        "StartWorld: $($result.startWorld)",
        '===== lifecycle result =====',
        $resultJson
    )

    Set-Content -LiteralPath $out -Value $header -Encoding UTF8
    return $result
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-StartServers -StartBnet:$StartBnet -StartWorld:$StartWorld -Visible:$Visible | ConvertTo-Json -Depth 6 | Write-Output
}


