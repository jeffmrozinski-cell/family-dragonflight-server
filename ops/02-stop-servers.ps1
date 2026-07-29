[CmdletBinding()]
param(
    [bool]$StopBnet = $true,
    [bool]$StopWorld = $true,
    [int]$TimeoutSeconds = 20
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ServerProcessMatches {
    param([Parameter(Mandatory = $true)][string]$ProcessName)

    return @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)
}

function Wait-ForServerExit {
    param(
        [Parameter(Mandatory = $true)][string]$ProcessName,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (@(Get-ServerProcessMatches -ProcessName $ProcessName).Count -eq 0) {
            return $true
        }

        Start-Sleep -Milliseconds 250
    }

    return (@(Get-ServerProcessMatches -ProcessName $ProcessName).Count -eq 0)
}

function Stop-ServerRole {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Requested,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds
    )

    $matches = @(Get-ServerProcessMatches -ProcessName $Name)
    $hadDuplicates = $matches.Count -gt 1

    if (-not $Requested) {
        return [ordered]@{
            name = $Name
            requested = $false
            action = 'skipped'
            countBefore = $matches.Count
            duplicateDetected = $hadDuplicates
            stoppedPids = @()
            verifiedExited = $true
        }
    }

    if ($matches.Count -eq 0) {
        return [ordered]@{
            name = $Name
            requested = $true
            action = 'absent'
            countBefore = 0
            duplicateDetected = $false
            stoppedPids = @()
            verifiedExited = $true
        }
    }

    $pids = @($matches | ForEach-Object { $_.Id })
    $matches | Stop-Process -Force -ErrorAction SilentlyContinue
    $verified = Wait-ForServerExit -ProcessName $Name -TimeoutSeconds $TimeoutSeconds

    return [ordered]@{
        name = $Name
        requested = $true
        action = if ($hadDuplicates) { 'stopped-duplicates' } else { 'stopped' }
        countBefore = $matches.Count
        duplicateDetected = $hadDuplicates
        stoppedPids = $pids
        verifiedExited = $verified
    }
}

function Invoke-StopServers {
    param(
        [bool]$StopBnet = $true,
        [bool]$StopWorld = $true,
        [int]$TimeoutSeconds = 20
    )

    $root = Split-Path -Parent $PSScriptRoot
    $out = Join-Path $root 'out.txt'

    $result = [ordered]@{
        generatedAt = (Get-Date).ToString('o')
        stopBnet = [bool]$StopBnet
        stopWorld = [bool]$StopWorld
        timeoutSeconds = $TimeoutSeconds
        services = @()
    }

    $result.services += @(Stop-ServerRole -Name 'bnetserver' -Requested $StopBnet -TimeoutSeconds $TimeoutSeconds)
    $result.services += @(Stop-ServerRole -Name 'worldserver' -Requested $StopWorld -TimeoutSeconds $TimeoutSeconds)

    foreach ($service in $result.services) {
        if (-not $service.verifiedExited) {
            throw "Failed to verify shutdown for $($service.name)."
        }
    }

    $header = @(
        '===== stop bnetserver and worldserver =====',
        "Generated: $($result.generatedAt)",
        "StopBnet: $($result.stopBnet)",
        "StopWorld: $($result.stopWorld)",
        "TimeoutSeconds: $($result.timeoutSeconds)",
        '===== lifecycle result =====',
        ($result | ConvertTo-Json -Depth 6)
    )

    Set-Content -LiteralPath $out -Value $header -Encoding UTF8
    return $result
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-StopServers -StopBnet:$StopBnet -StopWorld:$StopWorld -TimeoutSeconds $TimeoutSeconds | ConvertTo-Json -Depth 6 | Write-Output
}
