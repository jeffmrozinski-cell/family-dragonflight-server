[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(Position = 0)]
    [ValidateSet('run', 'status', 'recover-owned-client')]
    [string]$Command = 'run',

    [Parameter(ParameterSetName = 'Run')]
    [Alias('json-file')]
    [string]$JsonFile,

    [Parameter(ParameterSetName = 'Run')]
    [switch]$Stdin,

    [Parameter(ParameterSetName = 'Run')]
    [ValidateSet('ensure-ready', 'reuse-if-running', 'not-required')]
    [string]$Server,

    [Parameter(ParameterSetName = 'Run')]
    [ValidateSet('ensure-running', 'reuse-if-running', 'not-required')]
    [string]$Client,

    [Parameter(ParameterSetName = 'Run')]
    [ValidateSet('none', 'started-by-run', 'all-requested-processes')]
    [string]$Cleanup,

    [Parameter(ParameterSetName = 'Run')]
    [ValidateSet('manual', 'keyboard-local')]
    [string]$Login,

    [Parameter(ParameterSetName = 'Status')]
    [Parameter(ParameterSetName = 'Recovery')]
    [Alias('request-id')]
    [string]$RequestId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ContractSchemaVersion = 1
$script:ContractScenario = 'character.move-round-trip'

$script:DefaultPolicy = [ordered]@{
    server = 'ensure-ready'
    client = 'not-required'
    cleanup = 'none'
    login = 'manual'
}

$script:ExitCodes = [ordered]@{
    PASS = 0
    FAIL = 1
}

$script:RuntimeLockTimeoutMilliseconds = 10000
$script:KeyboardLocalConfigPath = 'tools/testing/wowtest.keyboard.local.json'
$script:KeyboardLocalPassword = $null
$script:LastForegroundVerificationDiagnostics = $null

function Get-UtcNow {
    return [DateTime]::UtcNow
}

function Get-CurrentProcessId {
    return $PID
}

function Test-ProcessIdAlive {
    param([Parameter(Mandatory = $true)][int]$ProcessId)

    return @(Get-Process -Id $ProcessId -ErrorAction SilentlyContinue).Count -eq 1
}

function Get-WowTestResultsDirectory {
    $path = Resolve-AbsolutePath -Path 'tools/testing/results'
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path | Out-Null
    }

    return $path
}

function Get-RepositoryRootPath {
    return [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..'))
}

function Get-RuntimeLockName {
    $repoRoot = (Get-RepositoryRootPath).ToLowerInvariant()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($repoRoot)
    $hasher = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $hasher.ComputeHash($bytes)
    }
    finally {
        $hasher.Dispose()
    }

    $hex = -join ($hash | ForEach-Object { $_.ToString('x2') })
    return ('Local\wow-test-runtime-{0}' -f $hex.Substring(0, 24))
}

function Get-RuntimeActiveRunPath {
    return (Join-Path (Get-WowTestResultsDirectory) 'wow-test-runtime-active.json')
}

function Write-RuntimeActiveRun {
    param(
        [Parameter(Mandatory = $true)][string]$RequestId,
        [Parameter(Mandatory = $true)][int]$OwningPid,
        [Parameter(Mandatory = $true)][string]$State,
        [Parameter(Mandatory = $true)][DateTime]$StartedUtc,
        [Parameter(Mandatory = $true)][string]$ResultArtifactPath,
        [string]$RunInstanceId,
        [string]$LockName,
        [bool]$RecoveredAbandonedMutex = $false,
        $OwnedClientPid,
        [string]$OwnedClientPath,
        [DateTime]$OwnedClientRecordedUtc
    )

    $ownedClientPidValue = $null
    if ($null -ne $OwnedClientPid -and -not [string]::IsNullOrWhiteSpace([string]$OwnedClientPid)) {
        $ownedClientPidValue = [int]$OwnedClientPid
    }

    $payload = [ordered]@{
        requestId = $RequestId
        owningPid = $OwningPid
        state = $State
        startedUtc = $StartedUtc.ToString('o')
        lastUpdatedUtc = (Get-UtcNow).ToString('o')
        resultArtifactPath = $ResultArtifactPath
        runInstanceId = if ([string]::IsNullOrWhiteSpace($RunInstanceId)) { $null } else { $RunInstanceId }
        lockName = $LockName
        recoveredAbandonedMutex = $RecoveredAbandonedMutex
        ownedClientPid = $ownedClientPidValue
        ownedClientPath = if ([string]::IsNullOrWhiteSpace($OwnedClientPath)) { $null } else { $OwnedClientPath }
        ownedClientRecordedUtc = if ($OwnedClientRecordedUtc -and $OwnedClientRecordedUtc -ne [DateTime]::MinValue) { $OwnedClientRecordedUtc.ToString('o') } else { $null }
    }

    Write-JsonFile -Path (Get-RuntimeActiveRunPath) -Payload $payload -Depth 8
}

function Remove-RuntimeActiveRunIfExists {
    Remove-FileIfExists -Path (Get-RuntimeActiveRunPath)
}

function Set-RuntimeActiveRunState {
    param(
        [Parameter(Mandatory = $true)][string]$RequestId,
        [Parameter(Mandatory = $true)][int]$OwningPid,
        [Parameter(Mandatory = $true)][DateTime]$StartedUtc,
        [Parameter(Mandatory = $true)][string]$ResultArtifactPath,
        [Parameter(Mandatory = $true)][string]$State,
        [string]$RunInstanceId,
        [string]$LockName,
        [bool]$RecoveredAbandonedMutex = $false
    )

    $existingOwnedClientPid = $null
    $existingOwnedClientPath = $null
    $existingOwnedClientRecordedUtc = [DateTime]::MinValue

    $existingPath = Get-RuntimeActiveRunPath
    $existing = $null
    if (Test-Path -LiteralPath $existingPath) {
        $existing = Read-RuntimeActiveRunRaw
    }

    if ($existing) {
        $existingRequestId = [string]$existing.requestId
        $existingRunInstanceId = [string]$existing.runInstanceId
        $sameRequest = [string]::Equals($existingRequestId, $RequestId, [System.StringComparison]::Ordinal)
        $sameRun = $sameRequest -and -not [string]::IsNullOrWhiteSpace($RunInstanceId) -and -not [string]::IsNullOrWhiteSpace($existingRunInstanceId) -and [string]::Equals($existingRunInstanceId, $RunInstanceId, [System.StringComparison]::Ordinal)

        if ($sameRun) {
            if ([string]::IsNullOrWhiteSpace($LockName) -and -not [string]::IsNullOrWhiteSpace([string]$existing.lockName)) {
                $LockName = [string]$existing.lockName
            }
            if (-not $RecoveredAbandonedMutex) {
                $RecoveredAbandonedMutex = [bool]$existing.recoveredAbandonedMutex
            }

            $hasOwnedClientPidEvidence = $null -ne $existing.ownedClientPid -and -not [string]::IsNullOrWhiteSpace([string]$existing.ownedClientPid)
            $hasOwnedClientPathEvidence = -not [string]::IsNullOrWhiteSpace([string]$existing.ownedClientPath)
            $hasOwnedClientRecordedUtcEvidence = -not [string]::IsNullOrWhiteSpace([string]$existing.ownedClientRecordedUtc)
            $hasOwnedEvidence = $hasOwnedClientPidEvidence -or $hasOwnedClientPathEvidence -or $hasOwnedClientRecordedUtcEvidence

            if ($hasOwnedClientPidEvidence) {
                try {
                    $existingOwnedClientPid = [int]$existing.ownedClientPid
                }
                catch {
                    throw 'RUNTIME: same-run ownership evidence overwrite blocked.'
                }
            }
            if ($hasOwnedClientPathEvidence) {
                $existingOwnedClientPath = [string]$existing.ownedClientPath
            }
            if ($hasOwnedClientRecordedUtcEvidence) {
                try {
                    $existingOwnedClientRecordedUtc = [DateTime]::Parse([string]$existing.ownedClientRecordedUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                }
                catch {
                    throw 'RUNTIME: same-run ownership evidence overwrite blocked.'
                }
            }

            if ($hasOwnedEvidence) {
                $preservedEvidence = ($null -ne $existingOwnedClientPid) -or -not [string]::IsNullOrWhiteSpace($existingOwnedClientPath) -or ($existingOwnedClientRecordedUtc -ne [DateTime]::MinValue)
                if (-not $preservedEvidence) {
                    throw 'RUNTIME: same-run ownership evidence overwrite blocked.'
                }
            }
        }
    }

    Write-RuntimeActiveRun -RequestId $RequestId -OwningPid $OwningPid -State $State -StartedUtc $StartedUtc -ResultArtifactPath $ResultArtifactPath -RunInstanceId $RunInstanceId -LockName $LockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex -OwnedClientPid $existingOwnedClientPid -OwnedClientPath $existingOwnedClientPath -OwnedClientRecordedUtc $existingOwnedClientRecordedUtc
}

function Read-RuntimeActiveRunRaw {
    $runtimePath = Get-RuntimeActiveRunPath
    if (-not (Test-Path -LiteralPath $runtimePath)) {
        return $null
    }

    try {
        return Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json
    }
    catch {
        return $null
    }
}

function Get-RuntimeActiveRunResolutionState {
    $runtimePath = Get-RuntimeActiveRunPath
    if (-not (Test-Path -LiteralPath $runtimePath)) {
        return [ordered]@{ state = 'absent'; marker = $null }
    }

    $marker = Read-RuntimeActiveRunRaw
    if (-not $marker) {
        return [ordered]@{ state = 'malformed'; marker = $null }
    }

    $ownerPid = 0
    try {
        $ownerPid = [int]$marker.owningPid
    }
    catch {
        $ownerPid = 0
    }

    if ($ownerPid -gt 0 -and (Test-ProcessIdAlive -ProcessId $ownerPid)) {
        return [ordered]@{ state = 'active'; marker = $marker }
    }

    return [ordered]@{ state = 'stale'; marker = $marker }
}

function Set-RuntimeOwnedClientIdentity {
    param(
        [Parameter(Mandatory = $true)][string]$RequestId,
        [Parameter(Mandatory = $true)][int]$OwningPid,
        [Parameter(Mandatory = $true)][string]$ResultArtifactPath,
        [Parameter(Mandatory = $true)][DateTime]$StartedUtc,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$RunInstanceId,
        [Parameter(Mandatory = $true)][int]$OwnedClientPid,
        [Parameter(Mandatory = $true)][string]$OwnedClientPath
    )

    if ([string]::IsNullOrWhiteSpace($RunInstanceId)) {
        return [ordered]@{ persisted = $false; reason = 'runtime-marker-run-instance-missing' }
    }

    $active = Read-RuntimeActiveRunRaw
    if (-not $active) {
        return [ordered]@{ persisted = $false; reason = 'runtime-marker-missing-or-malformed' }
    }

    if ([string]$active.requestId -ne $RequestId) {
        return [ordered]@{ persisted = $false; reason = 'runtime-marker-request-mismatch' }
    }

    if ([string]::IsNullOrWhiteSpace([string]$active.runInstanceId)) {
        return [ordered]@{ persisted = $false; reason = 'runtime-marker-run-instance-missing' }
    }

    if ([string]$active.runInstanceId -ne $RunInstanceId) {
        return [ordered]@{ persisted = $false; reason = 'runtime-marker-run-instance-mismatch' }
    }

    Write-RuntimeActiveRun -RequestId $RequestId -OwningPid $OwningPid -State ([string]$active.state) -StartedUtc $StartedUtc -ResultArtifactPath $ResultArtifactPath -RunInstanceId $RunInstanceId -LockName ([string]$active.lockName) -RecoveredAbandonedMutex:([bool]$active.recoveredAbandonedMutex) -OwnedClientPid $OwnedClientPid -OwnedClientPath $OwnedClientPath -OwnedClientRecordedUtc (Get-UtcNow)
    return [ordered]@{ persisted = $true; reason = 'ok' }
}

function Invoke-OwnedClientCleanupFromRuntimeMarker {
    param(
        [Parameter(Mandatory = $true)][string]$RequestId,
        [string]$RunInstanceId,
        [Parameter(Mandatory = $true)][string]$CanonicalClientPath,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds,
        $RuntimeMarker
    )

    $marker = if ($RuntimeMarker) { $RuntimeMarker } else { Read-RuntimeActiveRunRaw }
    if (-not $marker) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'runtime-marker-missing-or-malformed'; ownedClientPid = $null; ownedClientPath = $null }
    }

    if ([string]$marker.requestId -ne $RequestId) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'runtime-marker-request-mismatch'; ownedClientPid = $null; ownedClientPath = $null }
    }

    if ([string]$marker.runInstanceId -ne $RunInstanceId) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'runtime-marker-run-instance-mismatch'; ownedClientPid = $null; ownedClientPath = $null }
    }

    $ownedClientPid = 0
    try {
        $ownedClientPid = [int]$marker.ownedClientPid
    }
    catch {
        $ownedClientPid = 0
    }

    $ownedClientPath = [string]$marker.ownedClientPath
    if ($ownedClientPid -le 0 -or [string]::IsNullOrWhiteSpace($ownedClientPath)) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'runtime-marker-owned-client-missing'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
    }

    $canonicalFullPath = $null
    $ownedFullPath = $null
    try {
        $canonicalFullPath = [System.IO.Path]::GetFullPath($CanonicalClientPath)
        $ownedFullPath = [System.IO.Path]::GetFullPath($ownedClientPath)
    }
    catch {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'runtime-marker-owned-client-path-invalid'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
    }

    if (-not [string]::Equals($canonicalFullPath, $ownedFullPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'runtime-marker-owned-client-path-not-canonical'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
    }

    if (-not (Test-ProcessIdAlive -ProcessId $ownedClientPid)) {
        return [ordered]@{ cleaned = $true; stopped = $false; reason = 'owned-client-already-stopped'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
    }

    if (-not (Test-ProcessIdMatchesPath -ProcessId $ownedClientPid -ExpectedPath $ownedClientPath)) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'owned-client-path-mismatch'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
    }

    $stopped = Stop-RequestedProcessIds -ProcessIds @($ownedClientPid) -TimeoutSeconds $TimeoutSeconds
    if (-not $stopped) {
        return [ordered]@{ cleaned = $false; stopped = $false; reason = 'owned-client-stop-verification-failed'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
    }

    return [ordered]@{ cleaned = $true; stopped = $true; reason = 'owned-client-stopped'; ownedClientPid = $ownedClientPid; ownedClientPath = $ownedClientPath }
}

function Invoke-WowTestRecoverOwnedClient {
    param([Parameter(Mandatory = $true)][string]$RequestId)

    $marker = Read-RuntimeActiveRunRaw
    if (-not $marker) {
        return [ordered]@{ requestId = $RequestId; status = 'uncertain'; detail = 'runtime-marker-missing-or-malformed'; stopped = $false; markersCleared = $false }
    }

    if ([string]$marker.requestId -ne $RequestId) {
        return [ordered]@{ requestId = $RequestId; status = 'uncertain'; detail = 'runtime-marker-request-mismatch'; stopped = $false; markersCleared = $false; markerRequestId = [string]$marker.requestId }
    }

    $ownerPid = 0
    try {
        $ownerPid = [int]$marker.owningPid
    }
    catch {
        $ownerPid = 0
    }

    if ($ownerPid -gt 0 -and (Test-ProcessIdAlive -ProcessId $ownerPid)) {
        return [ordered]@{ requestId = $RequestId; status = 'uncertain'; detail = 'runtime-owner-still-alive'; stopped = $false; markersCleared = $false; owningPid = $ownerPid }
    }

    $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId $RequestId -RunInstanceId ([string]$marker.runInstanceId) -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 45 -RuntimeMarker $marker
    if (-not $cleanup.cleaned) {
        return [ordered]@{ requestId = $RequestId; status = 'uncertain'; detail = [string]$cleanup.reason; stopped = $false; markersCleared = $false; ownedClientPid = $cleanup.ownedClientPid; ownedClientPath = $cleanup.ownedClientPath }
    }

    Remove-RuntimeActiveRunIfExists
    Remove-FileIfExists -Path (Get-ActiveStatusPath -RequestId $RequestId)
    return [ordered]@{ requestId = $RequestId; status = 'success'; detail = [string]$cleanup.reason; stopped = [bool]$cleanup.stopped; markersCleared = $true; ownedClientPid = $cleanup.ownedClientPid; ownedClientPath = $cleanup.ownedClientPath }
}

function Acquire-RuntimeLock {
    param([Parameter(Mandatory = $true)][int]$TimeoutMilliseconds)

    $name = Get-RuntimeLockName
    $mutex = New-Object System.Threading.Mutex($false, $name)
    $acquired = $false
    $abandoned = $false

    try {
        try {
            $acquired = $mutex.WaitOne($TimeoutMilliseconds)
        }
        catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
            $abandoned = $true
        }

        if (-not $acquired) {
            throw 'RUNTIME: runtime-lock-unavailable'
        }

        return [ordered]@{
            mutex = $mutex
            name = $name
            abandoned = $abandoned
        }
    }
    catch {
        if (-not $acquired) {
            $mutex.Dispose()
        }
        throw
    }
}

function Release-RuntimeLock {
    param($LockHandle)

    if (-not $LockHandle) {
        return
    }

    try {
        if ($LockHandle.mutex) {
            $LockHandle.mutex.ReleaseMutex()
        }
    }
    finally {
        if ($LockHandle.mutex) {
            $LockHandle.mutex.Dispose()
        }
    }
}

function ConvertTo-FileSafeName {
    param([Parameter(Mandatory = $true)][string]$Value)

    return ($Value -replace '[^A-Za-z0-9_.-]', '_')
}

function Get-ActiveStatusPath {
    param([Parameter(Mandatory = $true)][string]$RequestId)

    $safe = ConvertTo-FileSafeName -Value $RequestId
    return (Join-Path (Get-WowTestResultsDirectory) ("wow-test-active-{0}.json" -f $safe))
}

function New-ResultArtifactPath {
    param([Parameter(Mandatory = $true)][string]$RequestId)

    $safe = ConvertTo-FileSafeName -Value $RequestId
    $stamp = (Get-UtcNow).ToString('yyyyMMddTHHmmssfffZ')
    return (Join-Path (Get-WowTestResultsDirectory) ("wow-test-result-{0}-{1}.json" -f $safe, $stamp))
}

function Find-LatestResultArtifactPath {
    param([Parameter(Mandatory = $true)][string]$RequestId)

    $safe = ConvertTo-FileSafeName -Value $RequestId
    $items = @(Get-ChildItem -Path (Get-WowTestResultsDirectory) -Filter ("wow-test-result-{0}-*.json" -f $safe) -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)
    if ($items.Count -eq 0) {
        return $null
    }

    return $items[0].FullName
}

function Write-JsonFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Payload,
        [int]$Depth = 14
    )

    ($Payload | ConvertTo-Json -Depth $Depth) | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Remove-FileIfExists {
    param([Parameter(Mandatory = $true)][string]$Path)

    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
}

function Write-ActiveStatus {
    param(
        [Parameter(Mandatory = $true)][string]$RequestId,
        [Parameter(Mandatory = $true)][int64]$CharacterGuid,
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)][DateTime]$StartedUtc,
        [Parameter(Mandatory = $true)][DateTime]$DeadlineUtc,
        [Parameter(Mandatory = $true)][DateTime]$LastPollUtc,
        [Parameter(Mandatory = $true)][string]$State,
        [Parameter(Mandatory = $true)][string]$ActiveStatusPath,
        [Parameter(Mandatory = $true)][string]$ResultArtifactPath
    )

    $payload = [ordered]@{
        requestId = $RequestId
        processId = $ProcessId
        state = $State
        characterGuid = $CharacterGuid
        startedUtc = $StartedUtc.ToString('o')
        deadlineUtc = $DeadlineUtc.ToString('o')
        lastPollUtc = $LastPollUtc.ToString('o')
        resultArtifactPath = $ResultArtifactPath
    }

    Write-JsonFile -Path $ActiveStatusPath -Payload $payload -Depth 8
}

function Resolve-AbsolutePath {
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path)) {
        return [System.IO.Path]::GetFullPath($Path)
    }

    return [System.IO.Path]::GetFullPath((Join-Path -Path (Get-Location) -ChildPath $Path))
}

function ConvertTo-FiniteDouble {
    param(
        [Parameter(Mandatory = $true)]$Value,
        [Parameter(Mandatory = $true)][string]$FieldName
    )

    try {
        $parsed = [double]::Parse($Value.ToString(), [System.Globalization.CultureInfo]::InvariantCulture)
    }
    catch {
        throw "SCHEMA: $FieldName must be numeric."
    }

    if ([double]::IsNaN($parsed) -or [double]::IsInfinity($parsed)) {
        throw "SCHEMA: $FieldName must be a finite numeric value."
    }

    return $parsed
}

function ConvertTo-PositiveInt {
    param(
        [Parameter(Mandatory = $true)]$Value,
        [Parameter(Mandatory = $true)][string]$FieldName
    )

    $parsed = ConvertTo-FiniteDouble -Value $Value -FieldName $FieldName
    if ($parsed -ne [Math]::Truncate($parsed) -or $parsed -le 0) {
        throw "SCHEMA: $FieldName must be a positive integer."
    }

    return [int]$parsed
}

function Assert-ExactObjectKeys {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string[]]$Expected,
        [Parameter(Mandatory = $true)][string]$Path
    )

    $actual = @($Object.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($name in $actual) {
        if ($name -notin $Expected) {
            throw "SCHEMA: unknown field '$Path.$name'."
        }
    }

    foreach ($name in $Expected) {
        if ($name -notin $actual) {
            throw "SCHEMA: missing required field '$Path.$name'."
        }
    }
}

function Get-CanonicalClientPath {
    return 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe'
}

function Write-OperatorStatus {
    param([Parameter(Mandatory = $true)][string]$Message)

    [Console]::Error.WriteLine($Message)
}

function New-Phase {
    param([string]$Name)

    return [ordered]@{
        name = $Name
        status = 'not-started'
        detail = $null
        elapsedMs = $null
    }
}

function Get-ProcessRoleByName {
    param([Parameter(Mandatory = $true)][string]$Name)

    if ($Name -eq 'bnetserver') {
        return 'bnetserver'
    }

    if ($Name -eq 'worldserver') {
        return 'worldserver'
    }

    if ($Name -eq 'WoW 10.2.7 - Firestorm') {
        return 'client'
    }

    return 'unknown'
}

function New-RuntimeProcessEvidence {
    param(
        [Parameter(Mandatory = $true)]$RuntimeInitial,
        [string[]]$ReusedNames = @(),
        [string[]]$StartedByRunNames = @(),
        [int[]]$StartedByRunPids = @(),
        [string[]]$StoppedByRunNames = @(),
        [int[]]$StoppedByRunPids = @()
    )

    $records = New-Object System.Collections.Generic.List[object]

    foreach ($name in @($ReusedNames)) {
        $role = Get-ProcessRoleByName -Name $name
        $descriptor = $RuntimeInitial.$role
        $pids = @()
        if ($descriptor -and $descriptor.pids) {
            $pids = @($descriptor.pids)
        }

        if ($pids.Count -eq 0) {
            $records.Add([ordered]@{
                role = $role
                processName = $name
                pid = $null
                pidStatus = 'unavailable'
                ownership = 'reused'
            }) | Out-Null
            continue
        }

        foreach ($processId in $pids) {
            $records.Add([ordered]@{
                role = $role
                processName = $name
                pid = [int]$processId
                pidStatus = 'available'
                ownership = 'reused'
            }) | Out-Null
        }
    }

    foreach ($name in @($StartedByRunNames)) {
        $role = Get-ProcessRoleByName -Name $name
        $pids = @($StartedByRunPids)
        if ($role -ne 'client') {
            $pids = @()
        }

        if ($pids.Count -eq 0) {
            $records.Add([ordered]@{
                role = $role
                processName = $name
                pid = $null
                pidStatus = 'unavailable'
                ownership = 'started-by-run'
            }) | Out-Null
            continue
        }

        foreach ($processId in $pids) {
            $records.Add([ordered]@{
                role = $role
                processName = $name
                pid = [int]$processId
                pidStatus = 'available'
                ownership = 'started-by-run'
            }) | Out-Null
        }
    }

    foreach ($name in @($StoppedByRunNames)) {
        $role = Get-ProcessRoleByName -Name $name
        $pids = @($StoppedByRunPids)
        if ($role -ne 'client') {
            $pids = @()
        }

        if ($pids.Count -eq 0) {
            $records.Add([ordered]@{
                role = $role
                processName = $name
                pid = $null
                pidStatus = 'unavailable'
                ownership = 'stopped-by-run'
            }) | Out-Null
            continue
        }

        foreach ($processId in $pids) {
            $records.Add([ordered]@{
                role = $role
                processName = $name
                pid = [int]$processId
                pidStatus = 'available'
                ownership = 'stopped-by-run'
            }) | Out-Null
        }
    }

    return @($records.ToArray())
}

function Get-PhaseExecutionOrder {
    return @(
        'runtimeDetection',
        'runtimePreparation',
        'loginPreparation',
        'credentialSubmission',
        'characterEntrySubmission',
        'sessionVerification',
        'preflight',
        'snapshot',
        'execute',
        'destinationVerification',
        'restoration',
        'restorationVerification',
        'runtimeTeardown'
    )
}

function Finalize-PhaseStatesAfterFailure {
    param(
        [Parameter(Mandatory = $true)]$Phases,
        [string]$FailedPhaseName,
        [string]$FailureDetail
    )

    $phaseOrder = @(Get-PhaseExecutionOrder)
    $failedIndex = -1
    if (-not [string]::IsNullOrWhiteSpace($FailedPhaseName)) {
        $failedIndex = [Array]::IndexOf($phaseOrder, $FailedPhaseName)
    }

    if ($failedIndex -ge 0) {
        $failedPhase = $Phases.$FailedPhaseName
        if ($failedPhase -and $failedPhase.status -eq 'running') {
            $failedPhase.status = 'failed'
            if ([string]::IsNullOrWhiteSpace([string]$failedPhase.detail) -and -not [string]::IsNullOrWhiteSpace($FailureDetail)) {
                $failedPhase.detail = $FailureDetail
            }
        }
    }

    for ($i = 0; $i -lt $phaseOrder.Count; $i++) {
        $phaseName = $phaseOrder[$i]
        $entry = $Phases.$phaseName
        if (-not $entry) {
            continue
        }

        if ($entry.status -ne 'running') {
            continue
        }

        if ($phaseName -eq $FailedPhaseName) {
            continue
        }

        if ($failedIndex -ge 0 -and $i -gt $failedIndex) {
            $entry.status = 'skipped'
            if ([string]::IsNullOrWhiteSpace([string]$entry.detail)) {
                $entry.detail = 'Skipped after earlier phase failure.'
            }
            continue
        }

        if ($failedIndex -lt 0) {
            $entry.status = 'skipped'
            if ([string]::IsNullOrWhiteSpace([string]$entry.detail)) {
                $entry.detail = 'Skipped after earlier phase failure.'
            }
        }
    }
}

function New-ProcessDescriptor {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$ExpectedPath,
        [int[]]$Ports
    )

    return [ordered]@{
        name = $Name
        expectedPath = $ExpectedPath
        ports = @($Ports)
        state = 'absent'
        count = 0
        pids = @()
        paths = @()
        readiness = [ordered]@{
            portsReady = $false
            wowTestReady = $false
        }
    }
}

function Get-ProcessInstances {
    param([Parameter(Mandatory = $true)][string]$Name)

    return @(Get-Process -Name $Name -ErrorAction SilentlyContinue)
}

function Get-ClientProcessMatchesByPath {
    param([Parameter(Mandatory = $true)][string]$ClientPath)

    $matches = New-Object System.Collections.Generic.List[object]
    foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
        $procPath = $null
        try {
            $procPath = $proc.Path
        }
        catch {
            $procPath = $null
        }

        if ([string]::IsNullOrWhiteSpace($procPath)) {
            continue
        }

        if ([string]::Equals([System.IO.Path]::GetFullPath($procPath), [System.IO.Path]::GetFullPath($ClientPath), [System.StringComparison]::OrdinalIgnoreCase)) {
            $matches.Add($proc) | Out-Null
        }
    }

    return @($matches.ToArray())
}

function Test-ProcessIdMatchesPath {
    param(
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)][string]$ExpectedPath
    )

    $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if (-not $proc) {
        return $false
    }

    $procPath = $null
    try {
        $procPath = $proc.Path
    }
    catch {
        return $false
    }

    if ([string]::IsNullOrWhiteSpace($procPath)) {
        return $false
    }

    return [string]::Equals([System.IO.Path]::GetFullPath($procPath), [System.IO.Path]::GetFullPath($ExpectedPath), [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-PortReady {
    param([Parameter(Mandatory = $true)][int]$Port)

    $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -eq $Port })
    return $listeners.Count -gt 0
}

function Invoke-HealthRequest {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][int]$RequestSeconds,
        [Parameter(Mandatory = $true)][string]$RequestId
    )

    $body = @{
        schemaVersion = 1
        requestId = $RequestId
        operation = 'health'
    }

    $json = $body | ConvertTo-Json -Compress -Depth 8
    try {
        $resp = Invoke-WebRequest -Uri $Endpoint -Method Post -Headers @{ Authorization = "Bearer $Token" } -ContentType 'application/json' -Body $json -TimeoutSec $RequestSeconds -UseBasicParsing
        if ([int]$resp.StatusCode -ne 200) {
            return $false
        }

        $parsed = $resp.Content | ConvertFrom-Json
        return $parsed.status -eq 'success' -and $parsed.result.worldserver -eq 'ready'
    }
    catch {
        return $false
    }
}

function Get-RuntimeState {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][int]$RequestSeconds,
        [Parameter(Mandatory = $true)][string]$ClientPath
    )

    $bnet = New-ProcessDescriptor -Name 'bnetserver' -Ports @(1119)
    $world = New-ProcessDescriptor -Name 'worldserver' -Ports @(8085)
    $client = New-ProcessDescriptor -Name 'WoW 10.2.7 - Firestorm' -ExpectedPath $ClientPath -Ports @()

    foreach ($entry in @($bnet, $world, $client)) {
        $instances = if ($entry.name -eq 'WoW 10.2.7 - Firestorm') {
            @(Get-ClientProcessMatchesByPath -ClientPath $ClientPath)
        }
        else {
            @(Get-ProcessInstances -Name $entry.name)
        }
        $instances = @($instances)
        $entry.count = $instances.Count
        $entry.pids = @($instances | ForEach-Object { $_.Id })
        $startTime = $null
        if ($instances.Count -eq 1) {
            try {
                $startTime = ($instances | Select-Object -First 1).StartTime
            }
            catch {
                $startTime = $null
            }
        }
        $entry.paths = @($instances | ForEach-Object {
            try { $_.Path } catch { $null }
        } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

        if ($entry.count -eq 0) {
            $entry.state = 'absent'
            continue
        }

        if ($entry.count -gt 1) {
            $entry.state = 'duplicated'
            continue
        }

        $portsReady = $true
        foreach ($port in $entry.ports) {
            if (-not (Test-PortReady -Port $port)) {
                $portsReady = $false
                break
            }
        }
        $entry.readiness.portsReady = $portsReady

        if ($entry.name -eq 'worldserver') {
            $entry.readiness.wowTestReady = Invoke-HealthRequest -Endpoint $Endpoint -Token $Token -RequestSeconds $RequestSeconds -RequestId ("runtime-health-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
            if ($portsReady -and $entry.readiness.wowTestReady) {
                $entry.state = 'ready'
            }
            elseif ($startTime -and (([DateTime]::Now - $startTime).TotalSeconds -lt 120.0)) {
                $entry.state = 'starting'
            }
            else {
                $entry.state = 'unhealthy/stale'
            }
            continue
        }

        if ($entry.name -eq 'bnetserver') {
            if ($portsReady) {
                $entry.state = 'ready'
            }
            elseif ($startTime -and (([DateTime]::Now - $startTime).TotalSeconds -lt 120.0)) {
                $entry.state = 'starting'
            }
            else {
                $entry.state = 'unhealthy/stale'
            }
            continue
        }

        if ($entry.name -eq 'WoW 10.2.7 - Firestorm') {
            if ($entry.expectedPath -and $entry.paths.Count -gt 0 -and (($entry.paths | Select-Object -First 1) -ne $entry.expectedPath)) {
                $entry.state = 'unhealthy/stale'
            }
            else {
                $entry.state = 'running'
            }
        }
    }

    return [ordered]@{
        bnetserver = $bnet
        worldserver = $world
        client = $client
    }
}

function Test-CharacterOnline {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][int]$RequestSeconds,
        [Parameter(Mandatory = $true)][int64]$CharacterGuid,
        [Parameter(Mandatory = $true)][string]$RequestId
    )

    $body = @{
        schemaVersion = 1
        requestId = $RequestId
        operation = 'character.get-state'
        target = @{ characterGuid = $CharacterGuid }
    }

    $json = $body | ConvertTo-Json -Compress -Depth 8
    try {
        $resp = Invoke-WebRequest -Uri $Endpoint -Method Post -Headers @{ Authorization = "Bearer $Token" } -ContentType 'application/json' -Body $json -TimeoutSec $RequestSeconds -UseBasicParsing
        if ([int]$resp.StatusCode -ne 200) {
            return [ordered]@{ state = 'offline'; detail = 'character-get-state-not-200' }
        }

        $parsed = $resp.Content | ConvertFrom-Json
        if ($parsed.status -eq 'success') {
            return [ordered]@{ state = 'online'; detail = 'character-get-state-success' }
        }

        return [ordered]@{ state = 'offline'; detail = 'character-get-state-not-success' }
    }
    catch {
        $response = $_.Exception.Response
        if ($response -and [int]$response.StatusCode -eq 404) {
            return [ordered]@{ state = 'offline'; detail = 'character-session-unavailable' }
        }

        return [ordered]@{ state = 'offline'; detail = 'character-get-state-error' }
    }
}

function ConvertFrom-PetBattleStateResponse {
    param(
        [Parameter(Mandatory = $true)][int]$StatusCode,
        [Parameter(Mandatory = $true)][AllowNull()]$Body,
        [bool]$BodyParseFailed = $false
    )

    if ($null -eq $Body) {
        $nullBodyDetail = if ($BodyParseFailed) { 'pet-battle-get-state-unparseable-response-body' } else { 'pet-battle-get-state-empty-response-body' }
        return [ordered]@{ kind = 'error'; state = 'error'; status = $null; round = $null; detail = $nullBodyDetail; httpStatusCode = $StatusCode; response = $null }
    }

    if ($StatusCode -eq 200 -and $Body -and $Body.status -eq 'success' -and $Body.result -and $Body.result.battle) {
        $battleState = [string]$Body.result.battle.state
        if ($battleState -eq 'not-in-battle') {
            return [ordered]@{ kind = 'success'; state = 'not-in-battle'; status = $null; round = $null; detail = 'pet-battle-get-state-success'; httpStatusCode = $StatusCode; response = $Body }
        }

        if ($battleState -eq 'active') {
            return [ordered]@{
                kind = 'success'
                state = 'active'
                status = [string]$Body.result.battle.status
                round = if ($null -ne $Body.result.battle.round) { [int]$Body.result.battle.round } else { $null }
                detail = 'pet-battle-get-state-success'
                httpStatusCode = $StatusCode
                response = $Body
            }
        }

        return [ordered]@{ kind = 'error'; state = 'error'; status = $null; round = $null; detail = 'pet-battle-get-state-invalid-success-payload'; httpStatusCode = $StatusCode; response = $Body }
    }

    if ($StatusCode -eq 404 -and $Body -and $Body.error.code -eq 'character-session-unavailable') {
        return [ordered]@{ kind = 'offline'; state = 'offline'; status = $null; round = $null; detail = 'character-session-unavailable'; httpStatusCode = $StatusCode; response = $Body }
    }

    if ($StatusCode -eq 409 -and $Body -and $Body.error.code -eq 'pet-battle-state-inconsistent') {
        return [ordered]@{ kind = 'inconsistent'; state = 'inconsistent'; status = $null; round = $null; detail = 'pet-battle-state-inconsistent'; httpStatusCode = $StatusCode; response = $Body }
    }

    return [ordered]@{ kind = 'error'; state = 'error'; status = $null; round = $null; detail = 'pet-battle-get-state-error'; httpStatusCode = $StatusCode; response = $Body }
}

function Get-PetBattleState {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][int]$RequestSeconds,
        [Parameter(Mandatory = $true)][int64]$CharacterGuid,
        [Parameter(Mandatory = $true)][string]$RequestId
    )

    $body = @{
        schemaVersion = 1
        requestId = $RequestId
        operation = 'pet-battle.get-state'
        target = @{ characterGuid = $CharacterGuid }
    }

    $json = $body | ConvertTo-Json -Compress -Depth 8
    try {
        $resp = Invoke-WebRequest -Uri $Endpoint -Method Post -Headers @{ Authorization = "Bearer $Token" } -ContentType 'application/json' -Body $json -TimeoutSec $RequestSeconds -UseBasicParsing
        $rawBody = [string]$resp.Content
        if ([string]::IsNullOrWhiteSpace($rawBody)) {
            return ConvertFrom-PetBattleStateResponse -StatusCode ([int]$resp.StatusCode) -Body $null
        }

        $parsed = $null
        try {
            $parsed = $rawBody | ConvertFrom-Json
        }
        catch {
            return ConvertFrom-PetBattleStateResponse -StatusCode ([int]$resp.StatusCode) -Body $null -BodyParseFailed:$true
        }

        return ConvertFrom-PetBattleStateResponse -StatusCode ([int]$resp.StatusCode) -Body $parsed
    }
    catch {
        $response = $null
        if ($_.Exception -and ($_.Exception.PSObject.Properties.Name -contains 'Response')) {
            $response = $_.Exception.Response
        }

        if ($response) {
            $httpStatusCode = [int]$response.StatusCode
            $rawBody = $null
            $streamReadFailed = $false

            $respStream = $null
            try {
                $respStream = $response.GetResponseStream()
            }
            catch {
                $streamReadFailed = $true
            }

            if ($respStream) {
                if ($respStream.CanSeek) {
                    try {
                        $null = $respStream.Seek(0, [System.IO.SeekOrigin]::Begin)
                    }
                    catch {
                    }
                }

                $reader = New-Object System.IO.StreamReader($respStream)
                try {
                    $rawBody = $reader.ReadToEnd()
                }
                catch {
                    $streamReadFailed = $true
                }
                finally {
                    $reader.Dispose()
                }
            }

            if ($streamReadFailed -or [string]::IsNullOrWhiteSpace($rawBody)) {
                return ConvertFrom-PetBattleStateResponse -StatusCode $httpStatusCode -Body $null
            }

            $parsed = $null
            try {
                $parsed = $rawBody | ConvertFrom-Json
            }
            catch {
                return ConvertFrom-PetBattleStateResponse -StatusCode $httpStatusCode -Body $null -BodyParseFailed:$true
            }

            return ConvertFrom-PetBattleStateResponse -StatusCode $httpStatusCode -Body $parsed
        }

        return [ordered]@{ kind = 'error'; state = 'error'; status = $null; round = $null; detail = 'pet-battle-get-state-transport-error'; httpStatusCode = $null; response = $null }
    }
}

function Wait-ForReadiness {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Probe,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds,
        [int]$IntervalMilliseconds = 1000
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (& $Probe) {
            return $true
        }

        Start-Sleep -Milliseconds $IntervalMilliseconds
    }

    return $false
}

function Wait-ForCharacterOnline {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][int]$RequestSeconds,
        [Parameter(Mandatory = $true)][int64]$CharacterGuid,
        [Parameter(Mandatory = $true)][int]$SessionSeconds,
        [Parameter(Mandatory = $true)][string]$RequestId,
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)][string]$ActiveStatusPath,
        [Parameter(Mandatory = $true)][string]$ResultArtifactPath,
        [Parameter(Mandatory = $true)][DateTime]$ActiveRunStartedUtc,
        [string]$RunInstanceId,
        [int]$OwnedClientPid,
        [string]$OwnedClientPath
    )

    $started = Get-UtcNow
    $deadline = $started.AddSeconds($SessionSeconds)
    Set-RuntimeActiveRunState -RequestId $RequestId -OwningPid $ProcessId -StartedUtc $ActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'waiting-for-login' -RunInstanceId $RunInstanceId

    # The durable marker proves an active process is waiting for manual login.
    Write-ActiveStatus -RequestId $RequestId -CharacterGuid $CharacterGuid -ProcessId $ProcessId -StartedUtc $started -DeadlineUtc $deadline -LastPollUtc $started -State 'waiting-for-character-session' -ActiveStatusPath $ActiveStatusPath -ResultArtifactPath $ResultArtifactPath

    while ((Get-UtcNow) -lt $deadline) {
        $now = Get-UtcNow
        Write-ActiveStatus -RequestId $RequestId -CharacterGuid $CharacterGuid -ProcessId $ProcessId -StartedUtc $started -DeadlineUtc $deadline -LastPollUtc $now -State 'waiting-for-character-session' -ActiveStatusPath $ActiveStatusPath -ResultArtifactPath $ResultArtifactPath
        Set-RuntimeActiveRunState -RequestId $RequestId -OwningPid $ProcessId -StartedUtc $ActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'waiting-for-login' -RunInstanceId $RunInstanceId

        if ($OwnedClientPid -gt 0 -and -not [string]::IsNullOrWhiteSpace($OwnedClientPath)) {
            if (-not (Test-ProcessIdMatchesPath -ProcessId $OwnedClientPid -ExpectedPath $OwnedClientPath)) {
                throw 'RUNTIME: owned client exited while waiting for character session.'
            }
        }

        $state = Test-CharacterOnline -Endpoint $Endpoint -Token $Token -RequestSeconds $RequestSeconds -CharacterGuid $CharacterGuid -RequestId ("session-online-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        if ($state.state -eq 'online') {
            return $true
        }

        Start-Sleep -Seconds 2
    }

    return $false
}

function Assert-RealProcessLaunchAllowed {
    param([Parameter(Mandatory = $true)][string]$Operation)

    if ($env:WOW_TEST_TEST_MODE -eq '1') {
        throw ('TEST-SAFETY: real process launch forbidden ({0})' -f $Operation)
    }
}

function New-RealRuntimeAdapter {
    return [ordered]@{
        startServer = {
            param([bool]$StartBnet, [bool]$StartWorld)

            Assert-RealProcessLaunchAllowed -Operation 'server-launch'
            $scriptPath = Resolve-AbsolutePath -Path 'ops/01-start-servers.ps1'
            & $scriptPath -StartBnet:$StartBnet -StartWorld:$StartWorld
        }
        startClient = {
            Assert-RealProcessLaunchAllowed -Operation 'client-launch'
            $scriptPath = Resolve-AbsolutePath -Path 'ops/02-launch-client.ps1'
            & $scriptPath
        }
    }
}

function Invoke-ServerStartScript {
    param(
        [Parameter(Mandatory = $true)][bool]$StartBnet,
        [Parameter(Mandatory = $true)][bool]$StartWorld,
        [Parameter(Mandatory = $true)]$RuntimeAdapter
    )

    if (-not $RuntimeAdapter.startServer) {
        throw 'TEST-SAFETY: runtime adapter missing startServer.'
    }

    & $RuntimeAdapter.startServer $StartBnet $StartWorld
}

function Invoke-ClientStartScript {
    param([Parameter(Mandatory = $true)]$RuntimeAdapter)

    if (-not $RuntimeAdapter.startClient) {
        throw 'TEST-SAFETY: runtime adapter missing startClient.'
    }

    & $RuntimeAdapter.startClient
}

function Stop-RequestedProcesses {
    param(
        [Parameter(Mandatory = $true)][string[]]$Names,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds
    )

    foreach ($name in $Names) {
        Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }

    return Wait-ForReadiness -TimeoutSeconds $TimeoutSeconds -Probe {
        foreach ($name in $Names) {
            if ((Get-Process -Name $name -ErrorAction SilentlyContinue | Measure-Object).Count -gt 0) {
                return $false
            }
        }

        return $true
    }
}

function Stop-RequestedProcessIds {
    param(
        [Parameter(Mandatory = $true)][int[]]$ProcessIds,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds
    )

    $uniquePids = @($ProcessIds | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    foreach ($pidToStop in $uniquePids) {
        Stop-Process -Id $pidToStop -Force -ErrorAction SilentlyContinue
    }

    return Wait-ForReadiness -TimeoutSeconds $TimeoutSeconds -Probe {
        foreach ($pidToCheck in $uniquePids) {
            if (@(Get-Process -Id $pidToCheck -ErrorAction SilentlyContinue).Count -gt 0) {
                return $false
            }
        }

        return $true
    }
}

function Read-TokenConfig {
    param([Parameter(Mandatory = $true)][string]$Path)

    $absolute = Resolve-AbsolutePath -Path $Path
    if (-not (Test-Path -LiteralPath $absolute)) {
        throw 'CONFIG: local wowtest token config file not found.'
    }

    $config = Get-Content -LiteralPath $absolute -Raw | ConvertFrom-Json
    if ([string]::IsNullOrWhiteSpace($config.endpoint)) {
        throw 'CONFIG: endpoint is required in local wowtest config.'
    }

    if ([string]::IsNullOrWhiteSpace($config.token)) {
        throw 'CONFIG: token is required in local wowtest config.'
    }

    return [ordered]@{
        endpoint = [string]$config.endpoint
        token = [string]$config.token
    }
}

function Clear-KeyboardLocalPassword {
    $script:KeyboardLocalPassword = $null
}

function Clear-LastForegroundVerificationDiagnostics {
    $script:LastForegroundVerificationDiagnostics = $null
}

function Set-LastForegroundVerificationDiagnostics {
    param([Parameter(Mandatory = $true)]$Diagnostics)

    $script:LastForegroundVerificationDiagnostics = $Diagnostics
}

function Get-LastForegroundVerificationDiagnostics {
    return $script:LastForegroundVerificationDiagnostics
}

function Read-KeyboardLocalConfig {
    param([Parameter(Mandatory = $true)][string]$Path)

    $absolute = Resolve-AbsolutePath -Path $Path
    if (-not (Test-Path -LiteralPath $absolute)) {
        throw 'CONFIG: local wowtest keyboard config file not found.'
    }

    $config = Get-Content -LiteralPath $absolute -Raw | ConvertFrom-Json
    Assert-ExactObjectKeys -Object $config -Expected @('accountNameExpected', 'password', 'characterGuid', 'characterName', 'loginSubmitDelayMilliseconds', 'characterSelectDelaySeconds', 'sessionTimeoutSeconds', 'automationEnabled') -Path '$.keyboardLocal'

    if ([string]::IsNullOrWhiteSpace([string]$config.accountNameExpected)) {
        throw 'CONFIG: keyboard-local accountNameExpected is required.'
    }

    if ([string]::IsNullOrWhiteSpace([string]$config.password)) {
        throw 'CONFIG: keyboard-local password is required.'
    }

    $characterGuid = ConvertTo-PositiveInt -Value $config.characterGuid -FieldName '$.keyboardLocal.characterGuid'
    if ([string]::IsNullOrWhiteSpace([string]$config.characterName)) {
        throw 'CONFIG: keyboard-local characterName is required.'
    }

    $loginSubmitDelayMilliseconds = ConvertTo-PositiveInt -Value $config.loginSubmitDelayMilliseconds -FieldName '$.keyboardLocal.loginSubmitDelayMilliseconds'
    $characterSelectDelaySeconds = ConvertTo-PositiveInt -Value $config.characterSelectDelaySeconds -FieldName '$.keyboardLocal.characterSelectDelaySeconds'
    $sessionTimeoutSeconds = ConvertTo-PositiveInt -Value $config.sessionTimeoutSeconds -FieldName '$.keyboardLocal.sessionTimeoutSeconds'

    if ($null -eq $config.automationEnabled -or $config.automationEnabled.GetType() -ne [bool]) {
        throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
    }

    $script:KeyboardLocalPassword = [string]$config.password

    return [ordered]@{
        accountNameExpected = [string]$config.accountNameExpected
        characterGuid = [int64]$characterGuid
        characterName = [string]$config.characterName
        loginSubmitDelayMilliseconds = [int]$loginSubmitDelayMilliseconds
        characterSelectDelaySeconds = [int]$characterSelectDelaySeconds
        sessionTimeoutSeconds = [int]$sessionTimeoutSeconds
        automationEnabled = $config.automationEnabled
        configPath = $absolute
    }
}

function Get-WtfSettingValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$SettingName
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    foreach ($line in @(Get-Content -LiteralPath $Path -ErrorAction Stop)) {
        if ($line -match ('^\s*SET\s+{0}\s+"([^"]*)"\s*$' -f [regex]::Escape($SettingName))) {
            return $Matches[1]
        }
    }

    return $null
}

function Parse-DatabaseConnectionString {
    param(
        [Parameter(Mandatory = $true)][string]$ConnectionString,
        [Parameter(Mandatory = $true)][string]$SettingName
    )

    $parts = @($ConnectionString.Trim('"') -split ';')
    if ($parts.Count -lt 5) {
        throw "CONFIG: $SettingName is invalid."
    }

    return [ordered]@{
        host = [string]$parts[0]
        port = [string]$parts[1]
        user = [string]$parts[2]
        password = [string]$parts[3]
        database = [string]$parts[4]
    }
}

function Get-ConfigAssignmentValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$SettingName
    )

    foreach ($line in @(Get-Content -LiteralPath $Path -ErrorAction Stop)) {
        if ($line -match ('^\s*{0}\s*=\s*(.+?)\s*$' -f [regex]::Escape($SettingName))) {
            return $Matches[1].Trim().Trim('"')
        }
    }

    throw "CONFIG: $SettingName is not configured in $Path."
}

function Get-KeyboardLocalDatabaseContext {
    $worldConfigPath = Resolve-AbsolutePath -Path 'runtime/bin/worldserver.conf'
    $bnetConfigPath = Resolve-AbsolutePath -Path 'runtime/bin/bnetserver.conf'

    $loginDb = Parse-DatabaseConnectionString -ConnectionString (Get-ConfigAssignmentValue -Path $worldConfigPath -SettingName 'LoginDatabaseInfo') -SettingName 'LoginDatabaseInfo'
    $characterDb = Parse-DatabaseConnectionString -ConnectionString (Get-ConfigAssignmentValue -Path $worldConfigPath -SettingName 'CharacterDatabaseInfo') -SettingName 'CharacterDatabaseInfo'

    $mysqlExecutable = $null
    try {
        $mysqlExecutable = Get-ConfigAssignmentValue -Path $bnetConfigPath -SettingName 'MySQLExecutable'
    }
    catch {
        $mysqlExecutable = $null
    }

    if ([string]::IsNullOrWhiteSpace($mysqlExecutable)) {
        $command = Get-Command -Name 'mysql.exe' -ErrorAction SilentlyContinue
        if (-not $command) {
            throw 'CONFIG: mysql.exe is required for keyboard-local account safety checks.'
        }

        $mysqlExecutable = $command.Source
    }

    return [ordered]@{
        mysqlExecutable = $mysqlExecutable
        loginDatabase = $loginDb
        characterDatabase = $characterDb
    }
}

function Invoke-KeyboardLocalMySqlQuery {
    param(
        [Parameter(Mandatory = $true)]$DatabaseContext,
        [Parameter(Mandatory = $true)][string]$Query
    )

    $defaultsPath = [System.IO.Path]::GetTempFileName()
    try {
        $defaultsText = @(
            '[client]',
            ('host={0}' -f $DatabaseContext.loginDatabase.host),
            ('port={0}' -f $DatabaseContext.loginDatabase.port),
            ('user={0}' -f $DatabaseContext.loginDatabase.user),
            ('password={0}' -f $DatabaseContext.loginDatabase.password)
        ) -join [Environment]::NewLine

        Set-Content -LiteralPath $defaultsPath -Value $defaultsText -Encoding ASCII
        $output = & $DatabaseContext.mysqlExecutable ("--defaults-extra-file=$defaultsPath") '--batch' '--skip-column-names' '-e' $Query 2>$null
        return @($output)
    }
    finally {
        Remove-FileIfExists -Path $defaultsPath
    }
}

function Get-PreferredGameAccountIndexFromAccountList {
    param([Parameter(Mandatory = $true)][string]$AccountListValue)

    if ([string]::IsNullOrWhiteSpace($AccountListValue)) {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    $value = $AccountListValue.Trim()
    if ($value.StartsWith('!')) {
        $value = $value.Substring(1)
    }

    $tokens = @($value -split '\|' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($tokens.Count -lt 1) {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    $first = [string]$tokens[0]
    if ($first -notmatch '^WoW([0-9]+)$') {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    $index = [int]$Matches[1]
    if ($index -le 0) {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    return $index
}

function Get-KeyboardLocalCharacterSafety {
    param([Parameter(Mandatory = $true)]$KeyboardConfig)

    $clientConfigPath = Join-Path (Split-Path -Parent (Get-CanonicalClientPath)) 'WTF\Config.wtf'
    $rememberedAccount = Get-WtfSettingValue -Path $clientConfigPath -SettingName 'accountName'
    if ([string]::IsNullOrWhiteSpace($rememberedAccount) -or -not [string]::Equals($rememberedAccount, $KeyboardConfig.accountNameExpected, [System.StringComparison]::Ordinal)) {
        throw 'PRECONDITION: remembered account does not match keyboard-local expected account.'
    }

    $accountList = Get-WtfSettingValue -Path $clientConfigPath -SettingName 'accountList'
    $preferredGameAccountIndex = Get-PreferredGameAccountIndexFromAccountList -AccountListValue ([string]$accountList)

    $databaseContext = Get-KeyboardLocalDatabaseContext
    $escapedAccount = $KeyboardConfig.accountNameExpected.Replace("'", "''")

    $accountQuery = @"
SELECT a.id, a.battlenet_index
FROM $($databaseContext.loginDatabase.database).battlenet_accounts ba
INNER JOIN $($databaseContext.loginDatabase.database).account a ON a.battlenet_account = ba.id
WHERE ba.email = '$escapedAccount'
  AND a.battlenet_index = $preferredGameAccountIndex
ORDER BY a.id;
"@

    $accountRows = @(Invoke-KeyboardLocalMySqlQuery -DatabaseContext $databaseContext -Query $accountQuery)
    if ($accountRows.Count -ne 1) {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    $accountParts = @($accountRows[0] -split "`t")
    if ($accountParts.Count -lt 2) {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    $accountId = 0
    try {
        $accountId = [int]$accountParts[0]
    }
    catch {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    if ($accountId -le 0) {
        throw 'PRECONDITION: game-account-mapping-unavailable'
    }

    $targetCharacterQuery = @"
SELECT c.guid, c.name
FROM $($databaseContext.characterDatabase.database).characters c
WHERE c.account = $accountId
  AND c.guid = $([int64]$KeyboardConfig.characterGuid)
ORDER BY c.guid;
"@

    $targetRows = @(Invoke-KeyboardLocalMySqlQuery -DatabaseContext $databaseContext -Query $targetCharacterQuery)
    if ($targetRows.Count -ne 1) {
        throw 'PRECONDITION: last-played-character-unavailable'
    }

    $targetParts = @($targetRows[0] -split "`t")
    if ($targetParts.Count -lt 2) {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $targetCharacterGuid = 0
    try {
        $targetCharacterGuid = [int64]$targetParts[0]
    }
    catch {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $targetCharacterName = [string]$targetParts[1]
    if ($targetCharacterGuid -ne [int64]$KeyboardConfig.characterGuid -or -not [string]::Equals($targetCharacterName, $KeyboardConfig.characterName, [System.StringComparison]::Ordinal)) {
        throw 'PRECONDITION: last-played-character-mismatch'
    }

    $subRegionQuery = @"
SELECT rl.region, rl.battlegroup, rl.id
FROM $($databaseContext.loginDatabase.database).realmcharacters rc
INNER JOIN $($databaseContext.loginDatabase.database).realmlist rl ON rl.id = rc.realmid
WHERE rc.acctid = $accountId
  AND rc.numchars > 0
ORDER BY rc.realmid;
"@

    $subRegionRows = @(Invoke-KeyboardLocalMySqlQuery -DatabaseContext $databaseContext -Query $subRegionQuery)
    if ($subRegionRows.Count -eq 0) {
        throw 'PRECONDITION: last-played-character-unavailable'
    }
    if ($subRegionRows.Count -gt 1) {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $subRegionParts = @($subRegionRows[0] -split "`t")
    if ($subRegionParts.Count -lt 3) {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $region = 0
    $battlegroup = 0
    $realmId = 0
    try {
        $region = [int]$subRegionParts[0]
        $battlegroup = [int]$subRegionParts[1]
        $realmId = [int]$subRegionParts[2]
    }
    catch {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $lastPlayedQuery = @"
SELECT lpc.region, lpc.battlegroup, lpc.realmId, lpc.characterName, lpc.characterGUID, lpc.lastPlayedTime
FROM $($databaseContext.loginDatabase.database).account_last_played_character lpc
WHERE lpc.accountId = $accountId
  AND lpc.region = $region
  AND lpc.battlegroup = $battlegroup
  AND lpc.realmId = $realmId
ORDER BY lpc.lastPlayedTime DESC;
"@

    $lastPlayedRows = @(Invoke-KeyboardLocalMySqlQuery -DatabaseContext $databaseContext -Query $lastPlayedQuery)
    if ($lastPlayedRows.Count -eq 0) {
        throw 'PRECONDITION: last-played-character-unavailable'
    }
    if ($lastPlayedRows.Count -gt 1) {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $lastPlayedParts = @($lastPlayedRows[0] -split "`t")
    if ($lastPlayedParts.Count -lt 6) {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $lastPlayedRegion = 0
    $lastPlayedBattlegroup = 0
    $lastPlayedRealmId = 0
    $lastPlayedCharacterGuid = 0
    $lastPlayedTime = 0
    try {
        $lastPlayedRegion = [int]$lastPlayedParts[0]
        $lastPlayedBattlegroup = [int]$lastPlayedParts[1]
        $lastPlayedRealmId = [int]$lastPlayedParts[2]
        $lastPlayedCharacterGuid = [int64]$lastPlayedParts[4]
        $lastPlayedTime = [int64]$lastPlayedParts[5]
    }
    catch {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    $lastPlayedCharacterName = [string]$lastPlayedParts[3]
    if ($lastPlayedRegion -ne $region -or $lastPlayedBattlegroup -ne $battlegroup -or $lastPlayedRealmId -ne $realmId) {
        throw 'PRECONDITION: last-played-character-inconsistent'
    }

    if ($lastPlayedCharacterGuid -ne [int64]$KeyboardConfig.characterGuid -or -not [string]::Equals($lastPlayedCharacterName, $KeyboardConfig.characterName, [System.StringComparison]::Ordinal)) {
        throw 'PRECONDITION: last-played-character-mismatch'
    }

    return [ordered]@{
        accountNameExpected = $KeyboardConfig.accountNameExpected
        characterGuid = $lastPlayedCharacterGuid
        characterName = $lastPlayedCharacterName
        selectionPolicy = 'authoritative-last-played-current-subregion'
        subregion = [ordered]@{
            region = $region
            battlegroup = $battlegroup
            realmId = $realmId
        }
        lastPlayedTime = $lastPlayedTime
    }
}

function Ensure-WowTestKeyboardTypes {
    if ('WowTest.KeyboardNativeMethods' -as [type]) {
        return
    }

    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

namespace WowTest
{
    public static class KeyboardNativeMethods
    {
        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        [DllImport("kernel32.dll")]
        public static extern uint GetCurrentThreadId();

        [DllImport("user32.dll")]
        public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

        [DllImport("user32.dll")]
        public static extern bool BringWindowToTop(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr SetActiveWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr SetFocus(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowTextW(IntPtr hWnd, System.Text.StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll")]
        public static extern int GetWindowTextLengthW(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassNameW(IntPtr hWnd, System.Text.StringBuilder lpClassName, int nMaxCount);
    }
}
"@
}

function Convert-WindowHandleToStableString {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    if ($null -eq $WindowHandle) {
        return $null
    }

    try {
        return [string]([Int64]$WindowHandle.ToInt64())
    }
    catch {
        return $null
    }
}

function Get-ForegroundWindowHandle {
    Ensure-WowTestKeyboardTypes
    return [WowTest.KeyboardNativeMethods]::GetForegroundWindow()
}

function Get-WindowProcessIdFromHandle {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    if ($WindowHandle -eq [IntPtr]::Zero) {
        return 0
    }

    Ensure-WowTestKeyboardTypes
    $processId = 0
    [void][WowTest.KeyboardNativeMethods]::GetWindowThreadProcessId($WindowHandle, [ref]$processId)
    return [int]$processId
}

function Get-WindowThreadIdFromHandle {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    if ($WindowHandle -eq [IntPtr]::Zero) {
        return 0
    }

    Ensure-WowTestKeyboardTypes
    $processId = 0
    $threadId = [WowTest.KeyboardNativeMethods]::GetWindowThreadProcessId($WindowHandle, [ref]$processId)
    return [int]$threadId
}

function Get-CurrentInputThreadId {
    Ensure-WowTestKeyboardTypes
    return [int][WowTest.KeyboardNativeMethods]::GetCurrentThreadId()
}

function Get-WindowTitleFromHandle {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    if ($WindowHandle -eq [IntPtr]::Zero) {
        return $null
    }

    Ensure-WowTestKeyboardTypes

    $textLength = [WowTest.KeyboardNativeMethods]::GetWindowTextLengthW($WindowHandle)
    if ($textLength -le 0) {
        return $null
    }

    $maxLength = [Math]::Min(($textLength + 1), 256)
    $builder = New-Object System.Text.StringBuilder($maxLength)
    $copied = [WowTest.KeyboardNativeMethods]::GetWindowTextW($WindowHandle, $builder, $builder.Capacity)
    if ($copied -le 0) {
        return $null
    }

    return [string]$builder.ToString()
}

function Get-WindowClassFromHandle {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    if ($WindowHandle -eq [IntPtr]::Zero) {
        return $null
    }

    Ensure-WowTestKeyboardTypes

    $builder = New-Object System.Text.StringBuilder(256)
    $copied = [WowTest.KeyboardNativeMethods]::GetClassNameW($WindowHandle, $builder, $builder.Capacity)
    if ($copied -le 0) {
        return $null
    }

    return [string]$builder.ToString()
}

function Invoke-ShowWindowAsync {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    Ensure-WowTestKeyboardTypes
    return [bool][WowTest.KeyboardNativeMethods]::ShowWindowAsync($WindowHandle, 9)
}

function Invoke-AppActivateByProcessId {
    param([Parameter(Mandatory = $true)][int]$ProcessId)

    $shell = New-Object -ComObject WScript.Shell
    try {
        return [bool]$shell.AppActivate($ProcessId)
    }
    catch {
        return $false
    }
}

function Invoke-SetForegroundWindow {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    Ensure-WowTestKeyboardTypes
    return [bool][WowTest.KeyboardNativeMethods]::SetForegroundWindow($WindowHandle)
}

function Invoke-AttachThreadInput {
    param(
        [Parameter(Mandatory = $true)][int]$AttachThreadId,
        [Parameter(Mandatory = $true)][int]$AttachToThreadId,
        [Parameter(Mandatory = $true)][bool]$Attach
    )

    Ensure-WowTestKeyboardTypes
    return [bool][WowTest.KeyboardNativeMethods]::AttachThreadInput([uint32]$AttachThreadId, [uint32]$AttachToThreadId, $Attach)
}

function Invoke-BringWindowToTop {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    Ensure-WowTestKeyboardTypes
    return [bool][WowTest.KeyboardNativeMethods]::BringWindowToTop($WindowHandle)
}

function Invoke-SetActiveWindow {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    Ensure-WowTestKeyboardTypes
    return [WowTest.KeyboardNativeMethods]::SetActiveWindow($WindowHandle)
}

function Invoke-SetFocus {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    Ensure-WowTestKeyboardTypes
    return [WowTest.KeyboardNativeMethods]::SetFocus($WindowHandle)
}

function Get-WindowTitleSafe {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    try {
        return (Get-WindowTitleFromHandle -WindowHandle $WindowHandle)
    }
    catch {
        return $null
    }
}

function Get-WindowClassSafe {
    param([Parameter(Mandatory = $true)]$WindowHandle)

    try {
        return (Get-WindowClassFromHandle -WindowHandle $WindowHandle)
    }
    catch {
        return $null
    }
}

function Get-ProcessMainWindowHandle {
    param(
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds
    )

    $deadline = (Get-UtcNow).AddSeconds($TimeoutSeconds)
    while ((Get-UtcNow) -lt $deadline) {
        $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        if ($proc) {
            $proc.Refresh()
            if ($proc.MainWindowHandle -ne 0) {
                return [IntPtr]$proc.MainWindowHandle
            }
        }

        Start-Sleep -Milliseconds 250
    }

    throw 'RUNTIME: owned client window was not ready for keyboard automation.'
}

function Get-ForegroundWindowProcessId {
    $windowHandle = Get-ForegroundWindowHandle
    return (Get-WindowProcessIdFromHandle -WindowHandle $windowHandle)
}

function Set-ClientWindowForeground {
    param(
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)]$WindowHandle
    )

    $focusStartUtc = Get-UtcNow
    $focusWatch = [System.Diagnostics.Stopwatch]::StartNew()
    Clear-LastForegroundVerificationDiagnostics

    $initialForegroundWindowHandle = Get-ForegroundWindowHandle
    $initialForegroundProcessId = Get-WindowProcessIdFromHandle -WindowHandle $initialForegroundWindowHandle

    $showWindowAsyncResult = $false
    $appActivateResult = $false
    $setForegroundWindowResult = $false
    $currentThreadId = 0
    $initialForegroundThreadId = 0
    $ownedWindowThreadId = 0
    $attachCurrentToForegroundResult = $null
    $attachCurrentToOwnedResult = $null
    $detachCurrentToOwnedResult = $null
    $detachCurrentToForegroundResult = $null
    $bringWindowToTopResult = $null
    $setActiveWindowResultHandle = $null
    $setFocusResultHandle = $null
    $fallbackSetForegroundWindowResult = $null
    $fallbackAttempted = $false
    $fallbackSucceeded = $false

    $ownedWindowProcessId = Get-WindowProcessIdFromHandle -WindowHandle $WindowHandle
    if ($WindowHandle -eq [IntPtr]::Zero -or [int]$ownedWindowProcessId -ne [int]$ProcessId) {
        $finalForegroundWindowHandle = Get-ForegroundWindowHandle
        $finalForegroundProcessId = Get-WindowProcessIdFromHandle -WindowHandle $finalForegroundWindowHandle
        $focusWatch.Stop()

        $focusDiagnostics = [ordered]@{
            timestampUtc = $focusStartUtc.ToString('o')
            elapsedMilliseconds = [int64]$focusWatch.ElapsedMilliseconds
            ownedClientPid = [int]$ProcessId
            ownedWindowHandle = Convert-WindowHandleToStableString -WindowHandle $WindowHandle
            ownedWindowProcessId = [int]$ownedWindowProcessId
            foregroundWindowHandle = Convert-WindowHandleToStableString -WindowHandle $finalForegroundWindowHandle
            foregroundProcessId = [int]$finalForegroundProcessId
            showWindowAsyncResult = [bool]$showWindowAsyncResult
            appActivateResult = [bool]$appActivateResult
            setForegroundWindowResult = [bool]$setForegroundWindowResult
            ownedPidEqualsOwnedWindowPid = ([int]$ProcessId -eq [int]$ownedWindowProcessId)
            ownedPidEqualsForegroundPid = ([int]$ProcessId -eq [int]$finalForegroundProcessId)
            ownedWindowTitle = Get-WindowTitleSafe -WindowHandle $WindowHandle
            ownedWindowClass = Get-WindowClassSafe -WindowHandle $WindowHandle
            foregroundWindowTitle = Get-WindowTitleSafe -WindowHandle $finalForegroundWindowHandle
            foregroundWindowClass = Get-WindowClassSafe -WindowHandle $finalForegroundWindowHandle
            initialForegroundWindowHandle = Convert-WindowHandleToStableString -WindowHandle $initialForegroundWindowHandle
            initialForegroundProcessId = [int]$initialForegroundProcessId
            currentThreadId = [int]$currentThreadId
            initialForegroundThreadId = [int]$initialForegroundThreadId
            ownedWindowThreadId = [int]$ownedWindowThreadId
            attachCurrentToForegroundResult = $attachCurrentToForegroundResult
            attachCurrentToOwnedResult = $attachCurrentToOwnedResult
            bringWindowToTopResult = $bringWindowToTopResult
            setActiveWindowResult = if ($null -eq $setActiveWindowResultHandle) { $null } else { Convert-WindowHandleToStableString -WindowHandle $setActiveWindowResultHandle }
            setFocusResult = if ($null -eq $setFocusResultHandle) { $null } else { Convert-WindowHandleToStableString -WindowHandle $setFocusResultHandle }
            fallbackSetForegroundWindowResult = $fallbackSetForegroundWindowResult
            detachCurrentToOwnedResult = $detachCurrentToOwnedResult
            detachCurrentToForegroundResult = $detachCurrentToForegroundResult
            finalForegroundWindowHandle = Convert-WindowHandleToStableString -WindowHandle $finalForegroundWindowHandle
            finalForegroundProcessId = [int]$finalForegroundProcessId
            fallbackAttempted = [bool]$fallbackAttempted
            fallbackSucceeded = [bool]$fallbackSucceeded
        }

        Set-LastForegroundVerificationDiagnostics -Diagnostics $focusDiagnostics
        throw 'RUNTIME: foreground verification failed for owned client window.'
    }

    $showWindowAsyncResult = Invoke-ShowWindowAsync -WindowHandle $WindowHandle
    $appActivateResult = Invoke-AppActivateByProcessId -ProcessId $ProcessId
    $setForegroundWindowResult = Invoke-SetForegroundWindow -WindowHandle $WindowHandle
    Start-Sleep -Milliseconds 200

    $finalForegroundWindowHandle = Get-ForegroundWindowHandle
    $finalForegroundProcessId = Get-WindowProcessIdFromHandle -WindowHandle $finalForegroundWindowHandle

    if ([int]$finalForegroundProcessId -ne [int]$ProcessId) {
        $fallbackAttempted = $true
        $attachedCurrentToForeground = $false
        $attachedCurrentToOwned = $false
        try {
            $currentThreadId = Get-CurrentInputThreadId
            $initialForegroundThreadId = Get-WindowThreadIdFromHandle -WindowHandle $initialForegroundWindowHandle
            $ownedWindowThreadId = Get-WindowThreadIdFromHandle -WindowHandle $WindowHandle

            if ($currentThreadId -gt 0 -and $initialForegroundThreadId -gt 0 -and $ownedWindowThreadId -gt 0) {
                if ($currentThreadId -ne $initialForegroundThreadId) {
                    try {
                        $attachCurrentToForegroundResult = Invoke-AttachThreadInput -AttachThreadId $currentThreadId -AttachToThreadId $initialForegroundThreadId -Attach $true
                    }
                    catch {
                        $attachCurrentToForegroundResult = $false
                    }
                    if ($attachCurrentToForegroundResult) {
                        $attachedCurrentToForeground = $true
                    }
                }

                if ($currentThreadId -ne $ownedWindowThreadId -and $ownedWindowThreadId -ne $initialForegroundThreadId) {
                    try {
                        $attachCurrentToOwnedResult = Invoke-AttachThreadInput -AttachThreadId $currentThreadId -AttachToThreadId $ownedWindowThreadId -Attach $true
                    }
                    catch {
                        $attachCurrentToOwnedResult = $false
                    }
                    if ($attachCurrentToOwnedResult) {
                        $attachedCurrentToOwned = $true
                    }
                }

                try {
                    [void](Invoke-ShowWindowAsync -WindowHandle $WindowHandle)
                    $bringWindowToTopResult = Invoke-BringWindowToTop -WindowHandle $WindowHandle
                    $setActiveWindowResultHandle = Invoke-SetActiveWindow -WindowHandle $WindowHandle
                    $setFocusResultHandle = Invoke-SetFocus -WindowHandle $WindowHandle
                    $fallbackSetForegroundWindowResult = Invoke-SetForegroundWindow -WindowHandle $WindowHandle
                }
                catch {
                    # Fail closed on fallback API errors; final foreground PID check remains authoritative.
                }
            }
        }
        catch {
            # Fail closed on fallback pre-activation errors; final foreground PID check remains authoritative.
        }
        finally {
            if ($attachedCurrentToOwned) {
                try {
                    $detachCurrentToOwnedResult = Invoke-AttachThreadInput -AttachThreadId $currentThreadId -AttachToThreadId $ownedWindowThreadId -Attach $false
                }
                catch {
                    $detachCurrentToOwnedResult = $false
                }
            }
            if ($attachedCurrentToForeground) {
                try {
                    $detachCurrentToForegroundResult = Invoke-AttachThreadInput -AttachThreadId $currentThreadId -AttachToThreadId $initialForegroundThreadId -Attach $false
                }
                catch {
                    $detachCurrentToForegroundResult = $false
                }
            }
        }

        Start-Sleep -Milliseconds 200
        $finalForegroundWindowHandle = Get-ForegroundWindowHandle
        $finalForegroundProcessId = Get-WindowProcessIdFromHandle -WindowHandle $finalForegroundWindowHandle
        $fallbackSucceeded = ([int]$finalForegroundProcessId -eq [int]$ProcessId)
    }

    $focusWatch.Stop()

    $focusDiagnostics = [ordered]@{
        timestampUtc = $focusStartUtc.ToString('o')
        elapsedMilliseconds = [int64]$focusWatch.ElapsedMilliseconds
        ownedClientPid = [int]$ProcessId
        ownedWindowHandle = Convert-WindowHandleToStableString -WindowHandle $WindowHandle
        ownedWindowProcessId = [int]$ownedWindowProcessId
        foregroundWindowHandle = Convert-WindowHandleToStableString -WindowHandle $finalForegroundWindowHandle
        foregroundProcessId = [int]$finalForegroundProcessId
        showWindowAsyncResult = [bool]$showWindowAsyncResult
        appActivateResult = [bool]$appActivateResult
        setForegroundWindowResult = [bool]$setForegroundWindowResult
        ownedPidEqualsOwnedWindowPid = ([int]$ProcessId -eq [int]$ownedWindowProcessId)
        ownedPidEqualsForegroundPid = ([int]$ProcessId -eq [int]$finalForegroundProcessId)
        ownedWindowTitle = Get-WindowTitleSafe -WindowHandle $WindowHandle
        ownedWindowClass = Get-WindowClassSafe -WindowHandle $WindowHandle
        foregroundWindowTitle = Get-WindowTitleSafe -WindowHandle $finalForegroundWindowHandle
        foregroundWindowClass = Get-WindowClassSafe -WindowHandle $finalForegroundWindowHandle
        initialForegroundWindowHandle = Convert-WindowHandleToStableString -WindowHandle $initialForegroundWindowHandle
        initialForegroundProcessId = [int]$initialForegroundProcessId
        currentThreadId = [int]$currentThreadId
        initialForegroundThreadId = [int]$initialForegroundThreadId
        ownedWindowThreadId = [int]$ownedWindowThreadId
        attachCurrentToForegroundResult = $attachCurrentToForegroundResult
        attachCurrentToOwnedResult = $attachCurrentToOwnedResult
        bringWindowToTopResult = $bringWindowToTopResult
        setActiveWindowResult = if ($null -eq $setActiveWindowResultHandle) { $null } else { Convert-WindowHandleToStableString -WindowHandle $setActiveWindowResultHandle }
        setFocusResult = if ($null -eq $setFocusResultHandle) { $null } else { Convert-WindowHandleToStableString -WindowHandle $setFocusResultHandle }
        fallbackSetForegroundWindowResult = $fallbackSetForegroundWindowResult
        detachCurrentToOwnedResult = $detachCurrentToOwnedResult
        detachCurrentToForegroundResult = $detachCurrentToForegroundResult
        finalForegroundWindowHandle = Convert-WindowHandleToStableString -WindowHandle $finalForegroundWindowHandle
        finalForegroundProcessId = [int]$finalForegroundProcessId
        fallbackAttempted = [bool]$fallbackAttempted
        fallbackSucceeded = [bool]$fallbackSucceeded
    }

    if ([int]$finalForegroundProcessId -ne [int]$ProcessId) {
        Set-LastForegroundVerificationDiagnostics -Diagnostics $focusDiagnostics
        throw 'RUNTIME: foreground verification failed for owned client window.'
    }

    Clear-LastForegroundVerificationDiagnostics
}

function ConvertTo-SendKeysLiteral {
    param([Parameter(Mandatory = $true)][string]$Text)

    $builder = New-Object System.Text.StringBuilder
    foreach ($character in $Text.ToCharArray()) {
        switch ($character) {
            '+' { [void]$builder.Append('{+}') }
            '^' { [void]$builder.Append('{^}') }
            '%' { [void]$builder.Append('{%}') }
            '~' { [void]$builder.Append('{~}') }
            '(' { [void]$builder.Append('{(}') }
            ')' { [void]$builder.Append('{)}') }
            '[' { [void]$builder.Append('{[}') }
            ']' { [void]$builder.Append('{]}') }
            '{' { [void]$builder.Append('{{}') }
            '}' { [void]$builder.Append('{}}') }
            default { [void]$builder.Append($character) }
        }
    }

    return $builder.ToString()
}

function Send-KeysToOwnedClient {
    param(
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)]$WindowHandle,
        [Parameter(Mandatory = $true)][string]$Keys,
        [Parameter(Mandatory = $true)][string]$Purpose
    )

    Set-ClientWindowForeground -ProcessId $ProcessId -WindowHandle $WindowHandle
    if ((Get-ForegroundWindowProcessId) -ne $ProcessId) {
        throw "RUNTIME: foreground verification failed before $Purpose."
    }

    Invoke-KeyboardTransport $Keys
}

function Invoke-KeyboardTransport {
    param([Parameter(Mandatory = $true)][string]$Payload)

    $shell = New-Object -ComObject WScript.Shell
    $shell.SendKeys($Payload)
}

function Invoke-KeyboardLocalLogin {
    param(
        [Parameter(Mandatory = $true)]$KeyboardConfig,
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)]$TokenConfig,
        [Parameter(Mandatory = $true)][int]$OwnedClientPid,
        [Parameter(Mandatory = $true)][string]$OwnedClientPath,
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)][string]$RequestId,
        [Parameter(Mandatory = $true)][string]$ActiveStatusPath,
        [Parameter(Mandatory = $true)][string]$ResultArtifactPath,
        [Parameter(Mandatory = $true)][DateTime]$ActiveRunStartedUtc,
        [string]$RunInstanceId
    )

    if (-not $KeyboardConfig.automationEnabled) {
        throw 'POLICY: keyboard-local automation requires automationEnabled=true.'
    }

    if ([int64]$KeyboardConfig.characterGuid -ne [int64]$Request.target.characterGuid) {
        throw 'PRECONDITION: keyboard-local config characterGuid does not match scenario target.'
    }

    $currentState = Test-CharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -RequestId ("keyboard-precheck-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    if ($currentState.state -eq 'online') {
        throw 'PRECONDITION: character is already online before keyboard-local automation.'
    }

    $safety = Get-KeyboardLocalCharacterSafety -KeyboardConfig $KeyboardConfig
    $windowHandle = Get-ProcessMainWindowHandle -ProcessId $OwnedClientPid -TimeoutSeconds 30

    $passwordSubmissionCount = 0
    $loginEnterCount = 0
    $characterEnterCount = 0

    try {
        $passwordToSend = ConvertTo-SendKeysLiteral -Text $script:KeyboardLocalPassword
        Send-KeysToOwnedClient $OwnedClientPid $windowHandle $passwordToSend 'credential submission'
        $passwordSubmissionCount++
        Start-Sleep -Milliseconds $KeyboardConfig.loginSubmitDelayMilliseconds
        Send-KeysToOwnedClient $OwnedClientPid $windowHandle '{ENTER}' 'credential submit enter'
        $loginEnterCount++
    }
    finally {
        Clear-KeyboardLocalPassword
    }

    Start-Sleep -Seconds $KeyboardConfig.characterSelectDelaySeconds
    Send-KeysToOwnedClient $OwnedClientPid $windowHandle '{ENTER}' 'character entry submission'
    $characterEnterCount++

    $onlineReady = Wait-ForCharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -SessionSeconds $KeyboardConfig.sessionTimeoutSeconds -RequestId $RequestId -ProcessId $ProcessId -ActiveStatusPath $ActiveStatusPath -ResultArtifactPath $ResultArtifactPath -ActiveRunStartedUtc $ActiveRunStartedUtc -RunInstanceId $RunInstanceId -OwnedClientPid $OwnedClientPid -OwnedClientPath $OwnedClientPath

    return [ordered]@{
        onlineReady = [bool]$onlineReady
        passwordSubmissionCount = $passwordSubmissionCount
        loginEnterCount = $loginEnterCount
        characterEnterCount = $characterEnterCount
        selectionPolicy = $safety.selectionPolicy
        subregion = $safety.subregion
    }
}

function Parse-ScenarioRequest {
    param([Parameter(Mandatory = $true)][string]$Json)

    $request = $Json | ConvertFrom-Json
    Assert-ExactObjectKeys -Object $request -Expected @('schemaVersion', 'requestId', 'scenario', 'runtime', 'target', 'movement', 'timeouts') -Path '$'

    if ([int]$request.schemaVersion -ne $script:ContractSchemaVersion) {
        throw 'SCHEMA: schemaVersion must be 1.'
    }

    if ([string]::IsNullOrWhiteSpace($request.requestId)) {
        throw 'SCHEMA: requestId must be nonempty.'
    }

    if ([string]$request.scenario -ne $script:ContractScenario) {
        throw "SCHEMA: scenario must be '$script:ContractScenario'."
    }

    $runtimeActual = @($request.runtime.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($name in $runtimeActual) {
        if ($name -notin @('server', 'client', 'cleanup', 'loginPolicy')) {
            throw "SCHEMA: unknown field '$.runtime.$name'."
        }
    }

    foreach ($name in @('server', 'client', 'cleanup')) {
        if ($name -notin $runtimeActual) {
            throw "SCHEMA: missing required field '$.runtime.$name'."
        }
    }

    if ($request.runtime.server -notin @('ensure-ready', 'reuse-if-running', 'not-required')) {
        throw 'SCHEMA: runtime.server is invalid.'
    }
    if ($request.runtime.client -notin @('ensure-running', 'reuse-if-running', 'not-required')) {
        throw 'SCHEMA: runtime.client is invalid.'
    }
    if ($request.runtime.cleanup -notin @('none', 'started-by-run', 'all-requested-processes')) {
        throw 'SCHEMA: runtime.cleanup is invalid.'
    }
    $hasLoginPolicy = $runtimeActual -contains 'loginPolicy'
    if ($hasLoginPolicy -and $request.runtime.loginPolicy -notin @('manual', 'keyboard-local')) {
        throw 'SCHEMA: runtime.loginPolicy is invalid.'
    }

    Assert-ExactObjectKeys -Object $request.target -Expected @('characterGuid') -Path '$.target'
    $characterGuid = ConvertTo-PositiveInt -Value $request.target.characterGuid -FieldName '$.target.characterGuid'

    Assert-ExactObjectKeys -Object $request.movement -Expected @('offset', 'positionTolerance', 'orientationTolerance') -Path '$.movement'
    Assert-ExactObjectKeys -Object $request.movement.offset -Expected @('x', 'y', 'z', 'orientation') -Path '$.movement.offset'

    $offsetX = ConvertTo-FiniteDouble -Value $request.movement.offset.x -FieldName '$.movement.offset.x'
    $offsetY = ConvertTo-FiniteDouble -Value $request.movement.offset.y -FieldName '$.movement.offset.y'
    $offsetZ = ConvertTo-FiniteDouble -Value $request.movement.offset.z -FieldName '$.movement.offset.z'
    $offsetOrientation = ConvertTo-FiniteDouble -Value $request.movement.offset.orientation -FieldName '$.movement.offset.orientation'

    $positionTolerance = ConvertTo-FiniteDouble -Value $request.movement.positionTolerance -FieldName '$.movement.positionTolerance'
    if ($positionTolerance -le 0.0) {
        throw 'SCHEMA: movement.positionTolerance must be positive.'
    }

    $orientationTolerance = ConvertTo-FiniteDouble -Value $request.movement.orientationTolerance -FieldName '$.movement.orientationTolerance'
    if ($orientationTolerance -le 0.0) {
        throw 'SCHEMA: movement.orientationTolerance must be positive.'
    }

    Assert-ExactObjectKeys -Object $request.timeouts -Expected @('requestSeconds', 'readinessSeconds', 'sessionSeconds') -Path '$.timeouts'
    $requestSeconds = ConvertTo-PositiveInt -Value $request.timeouts.requestSeconds -FieldName '$.timeouts.requestSeconds'
    $readinessSeconds = ConvertTo-PositiveInt -Value $request.timeouts.readinessSeconds -FieldName '$.timeouts.readinessSeconds'
    $sessionSeconds = ConvertTo-PositiveInt -Value $request.timeouts.sessionSeconds -FieldName '$.timeouts.sessionSeconds'

    $rawRequestText = $Json
    if ($rawRequestText -match '(?i)token') {
        throw 'SCHEMA: scenario request must not include token-bearing fields.'
    }

    return [ordered]@{
        schemaVersion = 1
        requestId = [string]$request.requestId
        scenario = [string]$request.scenario
        runtime = [ordered]@{
            server = [string]$request.runtime.server
            client = [string]$request.runtime.client
            cleanup = [string]$request.runtime.cleanup
            loginPolicy = if ($hasLoginPolicy) { [string]$request.runtime.loginPolicy } else { $script:DefaultPolicy.login }
        }
        target = [ordered]@{ characterGuid = [int64]$characterGuid }
        movement = [ordered]@{
            offset = [ordered]@{ x = $offsetX; y = $offsetY; z = $offsetZ; orientation = $offsetOrientation }
            positionTolerance = $positionTolerance
            orientationTolerance = $orientationTolerance
        }
        timeouts = [ordered]@{
            requestSeconds = $requestSeconds
            readinessSeconds = $readinessSeconds
            sessionSeconds = $sessionSeconds
        }
    }
}

function Resolve-RuntimePolicy {
    param(
        [Parameter(Mandatory = $true)]$Request,
        [string]$ServerOverride,
        [string]$ClientOverride,
        [string]$CleanupOverride,
        [string]$LoginOverride
    )

    if ($ServerOverride -and $ServerOverride -eq 'not-required' -and $ClientOverride -and $ClientOverride -eq 'ensure-running') {
        throw 'POLICY: conflicting overrides for server not-required and client ensure-running are not allowed.'
    }

    return [ordered]@{
        server = if ($ServerOverride) { $ServerOverride } elseif ($Request.runtime.server) { $Request.runtime.server } else { $script:DefaultPolicy.server }
        client = if ($ClientOverride) { $ClientOverride } elseif ($Request.runtime.client) { $Request.runtime.client } else { $script:DefaultPolicy.client }
        cleanup = if ($CleanupOverride) { $CleanupOverride } elseif ($Request.runtime.cleanup) { $Request.runtime.cleanup } else { $script:DefaultPolicy.cleanup }
        login = if ($LoginOverride) { $LoginOverride } elseif (($Request.runtime.PSObject.Properties.Name -contains 'loginPolicy')) { $Request.runtime.loginPolicy } else { $script:DefaultPolicy.login }
    }
}

function Convert-ScenarioToLegacyRunnerConfig {
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)]$TokenConfig
    )

    return [ordered]@{
        endpoint = $TokenConfig.endpoint
        token = $TokenConfig.token
        characterGuid = [int]$Request.target.characterGuid
        offset = [ordered]@{
            x = $Request.movement.offset.x
            y = $Request.movement.offset.y
            z = $Request.movement.offset.z
            orientation = $Request.movement.offset.orientation
        }
        positionTolerance = $Request.movement.positionTolerance
        orientationTolerance = $Request.movement.orientationTolerance
        requestTimeoutSeconds = [int]$Request.timeouts.requestSeconds
        resultDirectory = 'tools/testing/results'
    }
}

function Invoke-PetBattleStateProofExecution {
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)]$TokenConfig,
        [Parameter(Mandatory = $true)][string]$ExpectedCharacterName
    )

    $operation = 'pet-battle.get-state'
    $helperCallCount = 0
    $petBattle = $null

    try {
        $helperCallCount++
        $petBattle = Get-PetBattleState -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -RequestId ("pet-battle-state-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    }
    catch {
        $reason = $_.Exception.Message
        $diag = [ordered]@{
            category = 'pet-battle-proof'
            state = 'failed'
            detail = "helper-threw: $reason"
            requestId = [string]$Request.requestId
            operation = $operation
            helperCallCount = [int]$helperCallCount
            parsedKind = $null
            parsedDetail = $reason
            characterGuid = $null
            characterName = $null
            battleState = $null
            battleHasStatusProperty = $false
            battleHasRoundProperty = $false
            authoritativeOnlineStateBeforeRequest = 'online'
        }

        return [ordered]@{
            ExitCode = 1
            proofDiagnostic = $diag
            Result = [ordered]@{
                runs = @(
                    [ordered]@{
                        phases = [ordered]@{
                            preflight = [ordered]@{ status = 'success'; elapsedMs = 1; detail = 'authoritative-online-confirmed' }
                            snapshot = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-required-for-pet-battle-proof' }
                            execute = [ordered]@{ status = 'failed'; elapsedMs = 1; detail = $diag.detail }
                            destinationVerification = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-applicable' }
                            restoration = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-applicable' }
                            restorationVerification = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-applicable' }
                        }
                        primaryOutcome = [ordered]@{ status = 'failed'; category = 'runtime-or-scenario-failure'; message = "PET-BATTLE: $($diag.detail)" }
                        cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }
                    }
                )
            }
        }
    }

    $response = if ($petBattle) { $petBattle.response } else { $null }
    $characterGuid = $null
    $characterName = $null
    $battleState = $null
    $battleHasStatusProperty = $false
    $battleHasRoundProperty = $false

    $hasResultProperty = $response -and ($response.PSObject.Properties.Name -contains 'result')
    if ($hasResultProperty -and $response.result) {
        $resultNode = $response.result
        $hasCharacterProperty = $resultNode.PSObject.Properties.Name -contains 'character'
        $hasBattleProperty = $resultNode.PSObject.Properties.Name -contains 'battle'

        if ($hasCharacterProperty -and $resultNode.character) {
            $characterGuid = $resultNode.character.guid
            $characterName = [string]$resultNode.character.name
        }

        if ($hasBattleProperty -and $resultNode.battle) {
            $battleState = [string]$resultNode.battle.state
            $battlePropertyNames = @($resultNode.battle.PSObject.Properties | ForEach-Object { $_.Name })
            $battleHasStatusProperty = $battlePropertyNames -contains 'status'
            $battleHasRoundProperty = $battlePropertyNames -contains 'round'
        }
    }

    $valid = $true
    $failureReason = $null

    if (-not $petBattle -or [string]$petBattle.kind -ne 'success') {
        $valid = $false
        $failureReason = 'kind-not-success'
    }
    elseif ([int64]$characterGuid -ne [int64]$Request.target.characterGuid) {
        $valid = $false
        $failureReason = 'character-guid-mismatch'
    }
    elseif (-not [string]::Equals($characterName, $ExpectedCharacterName, [System.StringComparison]::Ordinal)) {
        $valid = $false
        $failureReason = 'character-name-mismatch'
    }
    elseif ($battleState -ne 'not-in-battle') {
        $valid = $false
        $failureReason = 'battle-state-not-not-in-battle'
    }
    elseif ($battleHasStatusProperty) {
        $valid = $false
        $failureReason = 'battle-status-property-present'
    }
    elseif ($battleHasRoundProperty) {
        $valid = $false
        $failureReason = 'battle-round-property-present'
    }

    $diagState = if ($valid) { 'validated' } else { 'failed' }
    $diagDetail = if ($valid) { 'ok' } else { $failureReason }
    $diag = [ordered]@{
        category = 'pet-battle-proof'
        state = $diagState
        detail = $diagDetail
        requestId = [string]$Request.requestId
        operation = $operation
        helperCallCount = [int]$helperCallCount
        parsedKind = if ($petBattle) { [string]$petBattle.kind } else { $null }
        parsedDetail = if ($petBattle) { [string]$petBattle.detail } else { $null }
        characterGuid = if ($null -ne $characterGuid) { [int64]$characterGuid } else { $null }
        characterName = $characterName
        battleState = $battleState
        battleHasStatusProperty = [bool]$battleHasStatusProperty
        battleHasRoundProperty = [bool]$battleHasRoundProperty
        authoritativeOnlineStateBeforeRequest = 'online'
    }

    return [ordered]@{
        ExitCode = if ($valid) { 0 } else { 1 }
        proofDiagnostic = $diag
        Result = [ordered]@{
            runs = @(
                [ordered]@{
                    phases = [ordered]@{
                        preflight = [ordered]@{ status = 'success'; elapsedMs = 1; detail = 'authoritative-online-confirmed' }
                        snapshot = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-required-for-pet-battle-proof' }
                        execute = [ordered]@{ status = if ($valid) { 'success' } else { 'failed' }; elapsedMs = 1; detail = $diagDetail }
                        destinationVerification = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-applicable' }
                        restoration = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-applicable' }
                        restorationVerification = [ordered]@{ status = 'skipped'; elapsedMs = 0; detail = 'not-applicable' }
                    }
                    primaryOutcome = [ordered]@{ status = if ($valid) { 'success' } else { 'failed' }; category = if ($valid) { 'success' } else { 'runtime-or-scenario-failure' }; message = if ($valid) { $null } else { "PET-BATTLE: $diagDetail" } }
                    cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                }
            )
        }
    }
}

function Invoke-WowTestPetBattleStateProof {
    param(
        [string]$RequestId,
        [int64]$CharacterGuid = 8,
        [string]$ExpectedCharacterName = 'Test',
        [int]$RequestSeconds = 5,
        [int]$ReadinessSeconds = 45,
        [int]$SessionSeconds = 90,
        [string]$Server = 'ensure-ready',
        [string]$Client = 'ensure-running',
        [string]$Cleanup = 'started-by-run',
        [string]$Login = 'keyboard-local',
        $RuntimeAdapter
    )

    if ([string]::IsNullOrWhiteSpace($RequestId)) {
        $RequestId = "issue6-live-pet-battle-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    }

    $request = [ordered]@{
        schemaVersion = 1
        requestId = $RequestId
        scenario = $script:ContractScenario
        runtime = [ordered]@{
            server = $Server
            client = $Client
            cleanup = $Cleanup
            loginPolicy = $Login
        }
        target = [ordered]@{ characterGuid = [int64]$CharacterGuid }
        movement = [ordered]@{
            offset = [ordered]@{ x = 0.0; y = 0.0; z = 0.0; orientation = 0.0 }
            positionTolerance = 0.05
            orientationTolerance = 0.01
        }
        timeouts = [ordered]@{
            requestSeconds = [int]$RequestSeconds
            readinessSeconds = [int]$ReadinessSeconds
            sessionSeconds = [int]$SessionSeconds
        }
    }

    $scenarioPath = [System.IO.Path]::GetTempFileName()
    try {
        ($request | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $scenarioPath -Encoding UTF8

        return Invoke-WowTestRun -JsonFile $scenarioPath -ServerOverride $Server -ClientOverride $Client -CleanupOverride $Cleanup -LoginOverride $Login -RuntimeAdapter $RuntimeAdapter -PetBattleProof -ExpectedCharacterName $ExpectedCharacterName
    }
    finally {
        Remove-Item -LiteralPath $scenarioPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-MoveRoundTripScenario {
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)]$Policy,
        [Parameter(Mandatory = $true)]$TokenConfig,
        [string]$ResultArtifactPath,
        [Nullable[DateTime]]$ActiveRunStartedUtc,
        [string]$RunInstanceId,
        [string]$RuntimeLockName,
        [bool]$RecoveredAbandonedMutex = $false,
        $RuntimeAdapter,
        [switch]$PetBattleProof,
        [string]$ExpectedCharacterName = 'Test'
    )

    if (-not $RuntimeAdapter) {
        $RuntimeAdapter = New-RealRuntimeAdapter
    }

    if ([string]::IsNullOrWhiteSpace($ResultArtifactPath)) {
        $ResultArtifactPath = New-ResultArtifactPath -RequestId $Request.requestId
    }

    Clear-LastForegroundVerificationDiagnostics

    $phase = [ordered]@{
        runtimeDetection = (New-Phase -Name 'runtimeDetection')
        runtimePreparation = (New-Phase -Name 'runtimePreparation')
        loginPreparation = (New-Phase -Name 'loginPreparation')
        credentialSubmission = (New-Phase -Name 'credentialSubmission')
        characterEntrySubmission = (New-Phase -Name 'characterEntrySubmission')
        sessionVerification = (New-Phase -Name 'sessionVerification')
        preflight = (New-Phase -Name 'preflight')
        snapshot = (New-Phase -Name 'snapshot')
        execute = (New-Phase -Name 'execute')
        destinationVerification = (New-Phase -Name 'destinationVerification')
        restoration = (New-Phase -Name 'restoration')
        restorationVerification = (New-Phase -Name 'restorationVerification')
        runtimeTeardown = (New-Phase -Name 'runtimeTeardown')
    }

    $runtime = [ordered]@{
        initial = [ordered]@{}
        resolvedPolicy = $Policy
        reused = @()
        startedByRun = @()
        stoppedByRun = @()
        processes = @()
    }

    $diagnostics = New-Object System.Collections.Generic.List[object]
    $startedOwned = New-Object System.Collections.Generic.List[string]
    $startedOwnedPids = New-Object System.Collections.Generic.List[int]
    $requestedProcessNames = @('bnetserver', 'worldserver')
    if ($Policy.client -ne 'not-required') {
        $requestedProcessNames += @('WoW 10.2.7 - Firestorm')
    }

    $overallStatus = 'PASS'
    $primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
    $cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }

    $scenarioStart = [System.Diagnostics.Stopwatch]::StartNew()
    $legacyRun = $null
    $activeStatusPath = Get-ActiveStatusPath -RequestId $Request.requestId
    $currentProcessId = Get-CurrentProcessId
    $selectedClientPid = 0
    $selectedClientPath = Get-CanonicalClientPath
    $selectedClientOwnedByRun = $false
    $activePhaseName = $null
    $effectiveActiveRunStartedUtc = if ($null -eq $ActiveRunStartedUtc -or ([DateTime]$ActiveRunStartedUtc -eq [DateTime]::MinValue) ) {
        Get-UtcNow
    }
    else {
        [DateTime]$ActiveRunStartedUtc
    }
    if ([string]::IsNullOrWhiteSpace($RunInstanceId)) {
        $RunInstanceId = [Guid]::NewGuid().ToString('N')
    }

    if ($RecoveredAbandonedMutex) {
        $diagnostics.Add([ordered]@{ category = 'runtime-lock'; state = 'recovered-abandoned'; detail = $RuntimeLockName }) | Out-Null
    }

    try {
        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'runtime-detection' -RunInstanceId $RunInstanceId -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
        $activePhaseName = 'runtimeDetection'
        $phase.runtimeDetection.status = 'running'
        $detectWatch = [System.Diagnostics.Stopwatch]::StartNew()
        $runtimeState = Get-RuntimeState -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -ClientPath (Get-CanonicalClientPath)
        $detectWatch.Stop()
        $phase.runtimeDetection.status = 'success'
        $phase.runtimeDetection.elapsedMs = $detectWatch.ElapsedMilliseconds
        $runtime.initial = $runtimeState

        if ($runtimeState.bnetserver.state -eq 'duplicated') {
            throw 'RUNTIME: duplicated bnetserver process detected.'
        }
        if ($runtimeState.worldserver.state -eq 'duplicated') {
            throw 'RUNTIME: duplicated worldserver process detected.'
        }

        $phase.runtimePreparation.status = 'running'
    $activePhaseName = 'runtimePreparation'
        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'runtime-preparation' -RunInstanceId $RunInstanceId -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
        $prepWatch = [System.Diagnostics.Stopwatch]::StartNew()

        $needStartBnet = $false
        $needStartWorld = $false

        if ($Policy.server -eq 'ensure-ready') {
            if ($runtimeState.bnetserver.state -eq 'absent') {
                $needStartBnet = $true
            }
            elseif ($runtimeState.bnetserver.state -ne 'ready') {
                throw 'RUNTIME: bnetserver exists but is not ready.'
            }

            if ($runtimeState.worldserver.state -eq 'absent') {
                $needStartWorld = $true
            }
            elseif ($runtimeState.worldserver.state -ne 'ready') {
                throw 'RUNTIME: worldserver exists but is not ready.'
            }

            if ($needStartBnet -or $needStartWorld) {
                Write-OperatorStatus 'runtime: starting missing server processes via ops/01-start-servers.ps1'
                Invoke-ServerStartScript -StartBnet:$needStartBnet -StartWorld:$needStartWorld -RuntimeAdapter $RuntimeAdapter | Out-Null

                if ($needStartBnet) { $startedOwned.Add('bnetserver') | Out-Null }
                if ($needStartWorld) { $startedOwned.Add('worldserver') | Out-Null }
            }

            $serversReady = Wait-ForReadiness -TimeoutSeconds $Request.timeouts.readinessSeconds -Probe {
                $current = Get-RuntimeState -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -ClientPath (Get-CanonicalClientPath)
                return $current.bnetserver.state -eq 'ready' -and $current.worldserver.state -eq 'ready'
            }

            if (-not $serversReady) {
                throw 'RUNTIME: ensure-ready timed out waiting for server readiness.'
            }
        }
        elseif ($Policy.server -eq 'reuse-if-running') {
            if ($runtimeState.bnetserver.state -eq 'duplicated' -or $runtimeState.worldserver.state -eq 'duplicated') {
                throw 'RUNTIME: duplicate server process detected under reuse-if-running.'
            }
        }

        if ($Policy.client -eq 'ensure-running') {
            if ($runtimeState.client.state -eq 'absent') {
                $preLaunchMatches = @(Get-ClientProcessMatchesByPath -ClientPath $selectedClientPath)
                if ($preLaunchMatches.Count -gt 1) {
                    throw 'RUNTIME: duplicate-client-processes detected.'
                }

                if ($preLaunchMatches.Count -eq 1) {
                    if ($Policy.login -eq 'keyboard-local') {
                        throw 'RUNTIME: keyboard-local requires the client to be launched by the current invocation.'
                    }

                    $selectedClientPid = [int]$preLaunchMatches[0].Id
                }
                else {
                    Write-OperatorStatus 'runtime: launching canonical Firestorm client via ops/02-launch-client.ps1'
                    Invoke-ClientStartScript -RuntimeAdapter $RuntimeAdapter | Out-Null

                    $clientRegistered = Wait-ForReadiness -TimeoutSeconds ([Math]::Max(5, [Math]::Min($Request.timeouts.sessionSeconds, 30))) -Probe {
                        $matchesNow = @(Get-ClientProcessMatchesByPath -ClientPath $selectedClientPath)
                        return $matchesNow.Count -ge 1
                    }

                    if (-not $clientRegistered) {
                        throw 'RUNTIME: launched client did not register within bounded startup window.'
                    }

                    $postLaunchMatches = @(Get-ClientProcessMatchesByPath -ClientPath $selectedClientPath)
                    if ($postLaunchMatches.Count -gt 1) {
                        throw 'RUNTIME: duplicate-client-processes detected after launch.'
                    }

                    if ($postLaunchMatches.Count -ne 1) {
                        throw 'RUNTIME: launched client process could not be resolved.'
                    }

                    $selectedClientPid = [int]$postLaunchMatches[0].Id
                    $selectedClientOwnedByRun = $true
                    $startedOwned.Add('WoW 10.2.7 - Firestorm') | Out-Null
                    $startedOwnedPids.Add($selectedClientPid) | Out-Null

                    if (-not (Test-ProcessIdMatchesPath -ProcessId $selectedClientPid -ExpectedPath $selectedClientPath)) {
                        throw 'RUNTIME: launched owned client path mismatch.'
                    }

                    $ownershipPersisted = Set-RuntimeOwnedClientIdentity -RequestId $Request.requestId -OwningPid $currentProcessId -ResultArtifactPath $ResultArtifactPath -StartedUtc $effectiveActiveRunStartedUtc -RunInstanceId $RunInstanceId -OwnedClientPid $selectedClientPid -OwnedClientPath $selectedClientPath
                    if (-not [bool]$ownershipPersisted.persisted) {
                        throw ('RUNTIME: unable to persist owned client identity ({0}).' -f [string]$ownershipPersisted.reason)
                    }
                }
            }
            elseif ($runtimeState.client.state -eq 'duplicated') {
                throw 'RUNTIME: duplicate-client-processes detected.'
            }
            elseif ($runtimeState.client.state -eq 'running') {
                if ($Policy.login -eq 'keyboard-local') {
                    throw 'RUNTIME: keyboard-local requires the client to be launched by the current invocation.'
                }

                $reuseMatches = @(Get-ClientProcessMatchesByPath -ClientPath $selectedClientPath)
                if ($reuseMatches.Count -gt 1) {
                    throw 'RUNTIME: duplicate-client-processes detected.'
                }

                if ($reuseMatches.Count -ne 1) {
                    throw 'RUNTIME: client liveness changed unexpectedly before wait.'
                }

                $selectedClientPid = [int]$reuseMatches[0].Id
            }
            else {
                throw 'RUNTIME: client is not in a reusable running state.'
            }

            if ($Policy.login -eq 'manual') {
                Write-OperatorStatus 'Please log in character Test.'
                $activePhaseName = 'sessionVerification'
                $phase.sessionVerification.status = 'running'
                $onlineReady = Wait-ForCharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -SessionSeconds $Request.timeouts.sessionSeconds -RequestId $Request.requestId -ProcessId $currentProcessId -ActiveStatusPath $activeStatusPath -ResultArtifactPath $ResultArtifactPath -ActiveRunStartedUtc $effectiveActiveRunStartedUtc -RunInstanceId $RunInstanceId -OwnedClientPid $selectedClientPid -OwnedClientPath $selectedClientPath
                $phase.sessionVerification.status = if ($onlineReady) { 'success' } else { 'failed' }
                if (-not $onlineReady) {
                    throw 'RUNTIME: session timeout waiting for character to become online.'
                }
            }
            elseif ($Policy.login -eq 'keyboard-local') {
                if (-not $selectedClientOwnedByRun) {
                    throw 'RUNTIME: keyboard-local requires owned client process.'
                }

                $activePhaseName = 'loginPreparation'
                $phase.loginPreparation.status = 'running'
                $keyboardConfig = Read-KeyboardLocalConfig -Path $script:KeyboardLocalConfigPath
                $phase.loginPreparation.status = 'success'

                $activePhaseName = 'credentialSubmission'
                $phase.credentialSubmission.status = 'running'
                try {
                    $keyboardLogin = Invoke-KeyboardLocalLogin -KeyboardConfig $keyboardConfig -Request $Request -TokenConfig $TokenConfig -OwnedClientPid $selectedClientPid -OwnedClientPath $selectedClientPath -ProcessId $currentProcessId -RequestId $Request.requestId -ActiveStatusPath $activeStatusPath -ResultArtifactPath $ResultArtifactPath -ActiveRunStartedUtc $effectiveActiveRunStartedUtc -RunInstanceId $RunInstanceId
                    $onlineReady = if ($keyboardLogin -is [bool]) { [bool]$keyboardLogin } else { [bool]$keyboardLogin.onlineReady }
                    $phase.credentialSubmission.status = 'success'
                    $phase.characterEntrySubmission.status = 'success'
                    $phase.sessionVerification.status = if ($onlineReady) { 'success' } else { 'failed' }
                    $activePhaseName = 'sessionVerification'

                    if ($keyboardLogin -and $keyboardLogin -isnot [bool]) {
                        $diagnostics.Add([ordered]@{
                            category = 'keyboard-submission-counts'
                            state = 'recorded'
                            detail = ('password={0};loginEnter={1};characterEnter={2}' -f $keyboardLogin.passwordSubmissionCount, $keyboardLogin.loginEnterCount, $keyboardLogin.characterEnterCount)
                        }) | Out-Null
                    }
                }
                finally {
                    Clear-KeyboardLocalPassword
                }

                if (-not $onlineReady) {
                    throw 'RUNTIME: unattended-login-failed.'
                }
            }
        }
        elseif ($Policy.client -eq 'reuse-if-running') {
            if ($runtimeState.client.state -eq 'duplicated') {
                throw 'RUNTIME: duplicated client process detected under reuse-if-running.'
            }
        }

        $postPrepRuntime = Get-RuntimeState -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -ClientPath (Get-CanonicalClientPath)
        foreach ($name in @('bnetserver', 'worldserver', 'client')) {
            if ($postPrepRuntime.$name.state -in @('ready', 'running')) {
                if ($postPrepRuntime.$name.name -notin $startedOwned) {
                    $runtime.reused += @($postPrepRuntime.$name.name)
                }
            }
        }
        $runtime.startedByRun = @($startedOwned.ToArray())

        $prepWatch.Stop()
        $phase.runtimePreparation.status = 'success'
        $phase.runtimePreparation.elapsedMs = $prepWatch.ElapsedMilliseconds

        $activePhaseName = 'preflight'
        $characterState = Test-CharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -RequestId ("session-check-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        $diagnostics.Add([ordered]@{ category = 'character-session'; state = $characterState.state; detail = $characterState.detail }) | Out-Null
        if ($characterState.state -ne 'online') {
            throw 'PRECONDITION: character session is offline before scenario execution.'
        }

        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'scenario-execution' -RunInstanceId $RunInstanceId -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
        $activePhaseName = 'execute'

        if ($PetBattleProof) {
            $legacyRun = Invoke-PetBattleStateProofExecution -Request $Request -TokenConfig $TokenConfig -ExpectedCharacterName $ExpectedCharacterName
            if ($legacyRun -and ($legacyRun.PSObject.Properties.Name -contains 'proofDiagnostic') -and $legacyRun.proofDiagnostic) {
                $diagnostics.Add($legacyRun.proofDiagnostic) | Out-Null
            }
        }
        else {
            if (-not (Get-Command -Name Invoke-WowTestMoveRoundTrip -ErrorAction SilentlyContinue)) {
                $runnerScript = Resolve-AbsolutePath -Path 'tools/testing/Invoke-WowTestMoveRoundTrip.ps1'
                . $runnerScript
            }

            $legacyConfig = Convert-ScenarioToLegacyRunnerConfig -Request $Request -TokenConfig $TokenConfig

            $tempConfigPath = [System.IO.Path]::GetTempFileName()
            try {
                ($legacyConfig | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $tempConfigPath -Encoding UTF8
                $legacyRun = Invoke-WowTestMoveRoundTrip -ConfigPath $tempConfigPath
            }
            finally {
                Remove-Item -LiteralPath $tempConfigPath -Force -ErrorAction SilentlyContinue
            }
        }

        if ($legacyRun.Result.runs.Count -gt 0) {
            $run = $legacyRun.Result.runs[$legacyRun.Result.runs.Count - 1]
            foreach ($phaseName in @('preflight', 'snapshot', 'execute', 'destinationVerification', 'restoration', 'restorationVerification')) {
                if ($run.phases.$phaseName) {
                    $phase.$phaseName.status = [string]$run.phases.$phaseName.status
                    $phase.$phaseName.elapsedMs = $run.phases.$phaseName.elapsedMs
                    $phase.$phaseName.detail = $run.phases.$phaseName.detail
                }
            }
            $primaryOutcome = $run.primaryOutcome
            $cleanupOutcome = $run.cleanupOutcome
        }

        if ($legacyRun.ExitCode -ne 0) {
            $overallStatus = 'FAIL'
        }
    }
    catch {
        $overallStatus = 'FAIL'
        $message = $_.Exception.Message

        $foregroundDiagnostics = Get-LastForegroundVerificationDiagnostics
        if ($foregroundDiagnostics) {
            $diagnostics.Add([ordered]@{
                category = 'foreground-verification'
                state = 'failed'
                detail = 'owned-client-foreground-mismatch'
                data = $foregroundDiagnostics
            }) | Out-Null
            Clear-LastForegroundVerificationDiagnostics
        }

        Finalize-PhaseStatesAfterFailure -Phases $phase -FailedPhaseName $activePhaseName -FailureDetail $message
        if ($phase.runtimePreparation.status -eq 'running') {
            $phase.runtimePreparation.status = 'failed'
            if ([string]::IsNullOrWhiteSpace([string]$phase.runtimePreparation.detail)) {
                $phase.runtimePreparation.detail = $message
            }
        }
        if ($phase.runtimeDetection.status -eq 'running') {
            $phase.runtimeDetection.status = 'failed'
            if ([string]::IsNullOrWhiteSpace([string]$phase.runtimeDetection.detail)) {
                $phase.runtimeDetection.detail = $message
            }
        }
        $category = if ($message.StartsWith('PRECONDITION:')) { 'config-preflight-failure' } elseif ($message.StartsWith('RUNTIME:')) { 'infrastructure-failure' } else { 'runtime-or-scenario-failure' }
        $primaryOutcome = [ordered]@{ status = 'failed'; category = $category; message = $message }
        $cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }
    }
    finally {
        Remove-FileIfExists -Path $activeStatusPath
        Clear-LastForegroundVerificationDiagnostics
        $runtime.startedByRun = @($startedOwned.ToArray())

        $phase.runtimeTeardown.status = 'running'
        $teardownWatch = [System.Diagnostics.Stopwatch]::StartNew()

        try {
            Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'runtime-teardown' -RunInstanceId $RunInstanceId -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex

            if ($Policy.cleanup -eq 'started-by-run') {
                if ($startedOwned.Count -gt 0) {
                    $nonClientOwnedNames = @($startedOwned.ToArray() | Where-Object { $_ -ne 'WoW 10.2.7 - Firestorm' })
                    $stoppedNames = $true
                    if ($nonClientOwnedNames.Count -gt 0) {
                        $stoppedNames = Stop-RequestedProcesses -Names $nonClientOwnedNames -TimeoutSeconds $Request.timeouts.readinessSeconds
                    }

                    $stoppedPids = $true
                    if ($startedOwned -contains 'WoW 10.2.7 - Firestorm') {
                        $ownedCleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId $Request.requestId -RunInstanceId $RunInstanceId -CanonicalClientPath $selectedClientPath -TimeoutSeconds $Request.timeouts.readinessSeconds
                        $stoppedPids = [bool]$ownedCleanup.cleaned
                        if (-not $stoppedPids) {
                            throw ('TEARDOWN: owned client cleanup uncertainty ({0}).' -f [string]$ownedCleanup.reason)
                        }
                    }

                    $stopped = ($stoppedNames -and $stoppedPids)
                    if (-not $stopped) {
                        throw 'TEARDOWN: failed to verify started-by-run process shutdown.'
                    }
                    $runtime.stoppedByRun = @($startedOwned.ToArray())
                }
            }
            elseif ($Policy.cleanup -eq 'all-requested-processes') {
                $stopped = Stop-RequestedProcesses -Names $requestedProcessNames -TimeoutSeconds $Request.timeouts.readinessSeconds
                if (-not $stopped) {
                    throw 'TEARDOWN: failed to verify requested-process shutdown.'
                }
                $runtime.stoppedByRun = @($requestedProcessNames)
            }

            $phase.runtimeTeardown.status = 'success'
        }
        catch {
            $phase.runtimeTeardown.status = 'failed'
            $phase.runtimeTeardown.detail = $_.Exception.Message
            if ($overallStatus -eq 'PASS') {
                $overallStatus = 'FAIL'
            }
            $diagnostics.Add([ordered]@{ category = 'runtime-teardown'; state = 'failed'; detail = $_.Exception.Message }) | Out-Null
        }

        $teardownWatch.Stop()
        $phase.runtimeTeardown.elapsedMs = $teardownWatch.ElapsedMilliseconds
        $scenarioStart.Stop()

        $runtime.processes = @(New-RuntimeProcessEvidence -RuntimeInitial $runtime.initial -ReusedNames @($runtime.reused) -StartedByRunNames @($runtime.startedByRun) -StartedByRunPids @($startedOwnedPids.ToArray()) -StoppedByRunNames @($runtime.stoppedByRun) -StoppedByRunPids @($startedOwnedPids.ToArray()))
    }

    return [ordered]@{
        schemaVersion = 1
        requestId = $Request.requestId
        scenario = $Request.scenario
        status = $overallStatus
        runtime = $runtime
        phases = $phase
        primaryOutcome = $primaryOutcome
        cleanupOutcome = $cleanupOutcome
        diagnostics = @($diagnostics.ToArray())
        timingMs = $scenarioStart.ElapsedMilliseconds
    }
}

function Invoke-WowTestRun {
    param(
        [string]$JsonFile,
        [switch]$Stdin,
        [string]$ServerOverride,
        [string]$ClientOverride,
        [string]$CleanupOverride,
        [string]$LoginOverride,
        $RuntimeAdapter,
        [switch]$PetBattleProof,
        [string]$ExpectedCharacterName = 'Test'
    )

    if ([string]::IsNullOrWhiteSpace($JsonFile) -and -not $Stdin) {
        throw 'CLI: provide --JsonFile or --Stdin.'
    }

    if (-not [string]::IsNullOrWhiteSpace($JsonFile) -and $Stdin) {
        throw 'CLI: --JsonFile and --Stdin are mutually exclusive.'
    }

    $requestText = if ($Stdin) {
        [Console]::In.ReadToEnd()
    }
    else {
        Get-Content -LiteralPath (Resolve-AbsolutePath -Path $JsonFile) -Raw
    }

    $request = Parse-ScenarioRequest -Json $requestText
    $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $ServerOverride -ClientOverride $ClientOverride -CleanupOverride $CleanupOverride -LoginOverride $LoginOverride
    $tokenConfig = Read-TokenConfig -Path 'tools/testing/wowtest.config.local.json'
    $resultArtifactPath = New-ResultArtifactPath -RequestId $request.requestId

    $runtimeMarkerState = Get-RuntimeActiveRunResolutionState
    if ($runtimeMarkerState.state -in @('stale', 'malformed')) {
        throw 'RUNTIME: unresolved-stale-runtime-marker'
    }

    $lockHandle = $null
    $lockStartedUtc = Get-UtcNow
    try {
        $lockHandle = Acquire-RuntimeLock -TimeoutMilliseconds $script:RuntimeLockTimeoutMilliseconds
        $runInstanceId = [Guid]::NewGuid().ToString('N')
        Set-RuntimeActiveRunState -RequestId $request.requestId -OwningPid (Get-CurrentProcessId) -StartedUtc $lockStartedUtc -ResultArtifactPath $resultArtifactPath -State 'runtime-detection' -RunInstanceId $runInstanceId -LockName $lockHandle.name -RecoveredAbandonedMutex:$lockHandle.abandoned
        if ($lockHandle.abandoned) {
            Write-OperatorStatus ('runtime: recovered abandoned runtime lock {0}' -f $lockHandle.name)
        }

        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig $tokenConfig -ResultArtifactPath $resultArtifactPath -ActiveRunStartedUtc $lockStartedUtc -RunInstanceId $runInstanceId -RuntimeLockName $lockHandle.name -RecoveredAbandonedMutex:$lockHandle.abandoned -RuntimeAdapter $RuntimeAdapter -PetBattleProof:$PetBattleProof -ExpectedCharacterName $ExpectedCharacterName
    }
    catch {
        if ($_.Exception.Message -eq 'RUNTIME: runtime-lock-unavailable') {
            $result = [ordered]@{
                schemaVersion = 1
                requestId = $request.requestId
                scenario = $request.scenario
                status = 'FAIL'
                runtime = [ordered]@{
                    initial = [ordered]@{}
                    resolvedPolicy = $policy
                    reused = @()
                    startedByRun = @()
                    stoppedByRun = @()
                }
                phases = [ordered]@{
                    runtimeDetection = (New-Phase -Name 'runtimeDetection')
                    runtimePreparation = (New-Phase -Name 'runtimePreparation')
                    loginPreparation = (New-Phase -Name 'loginPreparation')
                    credentialSubmission = (New-Phase -Name 'credentialSubmission')
                    characterEntrySubmission = (New-Phase -Name 'characterEntrySubmission')
                    sessionVerification = (New-Phase -Name 'sessionVerification')
                    preflight = (New-Phase -Name 'preflight')
                    snapshot = (New-Phase -Name 'snapshot')
                    execute = (New-Phase -Name 'execute')
                    destinationVerification = (New-Phase -Name 'destinationVerification')
                    restoration = (New-Phase -Name 'restoration')
                    restorationVerification = (New-Phase -Name 'restorationVerification')
                    runtimeTeardown = (New-Phase -Name 'runtimeTeardown')
                }
                primaryOutcome = [ordered]@{ status = 'failed'; category = 'infrastructure-failure'; message = 'RUNTIME: runtime-lock-unavailable' }
                cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }
                diagnostics = @(
                    [ordered]@{ category = 'runtime-lock'; state = 'unavailable'; detail = ('timeoutMs={0}' -f $script:RuntimeLockTimeoutMilliseconds) }
                )
                timingMs = 0
            }
        }
        else {
            throw
        }
    }
    finally {
        if ($lockHandle) {
            Remove-RuntimeActiveRunIfExists
            Release-RuntimeLock -LockHandle $lockHandle
        }
    }

    $json = $result | ConvertTo-Json -Depth 14
    Write-JsonFile -Path $resultArtifactPath -Payload $result -Depth 14

    $exitCode = if ($result.status -eq 'PASS') { $script:ExitCodes.PASS } else { $script:ExitCodes.FAIL }
    $statusText = ('wow-test: {0} requestId={1} scenario={2}' -f $result.status, $result.requestId, $result.scenario)

    return [ordered]@{
        exitCode = $exitCode
        statusText = $statusText
        result = $result
        resultJson = $json
        resultArtifactPath = $resultArtifactPath
    }
}

function Get-RuntimeActiveRunIfAlive {
    $resolution = Get-RuntimeActiveRunResolutionState
    if ($resolution.state -ne 'active') {
        return $null
    }

    return $resolution.marker
}

function Get-StatusFromResult {
    param([Parameter(Mandatory = $true)]$Result)

    if ([string]$Result.status -eq 'PASS') {
        return 'completed'
    }

    $message = ''
    try {
        $message = [string]$Result.primaryOutcome.message
    }
    catch {
        $message = ''
    }

    if ($message -match 'session timeout') {
        return 'timed-out'
    }

    return 'failed'
}

function Invoke-WowTestStatus {
    param([Parameter(Mandatory = $true)][string]$RequestId)

    $activePath = Get-ActiveStatusPath -RequestId $RequestId
    $runtimeActive = Get-RuntimeActiveRunIfAlive
    $latestResultPath = Find-LatestResultArtifactPath -RequestId $RequestId

    if ($runtimeActive -and ([string]$runtimeActive.requestId -eq $RequestId)) {
        $runtimeState = [string]$runtimeActive.state
        $status = if ($runtimeState -eq 'waiting-for-login') { 'waiting-for-login' } else { 'running' }
        return [ordered]@{
            requestId = [string]$runtimeActive.requestId
            status = $status
            processId = [int]$runtimeActive.owningPid
            activeStatusPath = (Get-RuntimeActiveRunPath)
            resultArtifactPath = [string]$runtimeActive.resultArtifactPath
            startedUtc = [string]$runtimeActive.startedUtc
            deadlineUtc = $null
            lastPollUtc = [string]$runtimeActive.lastUpdatedUtc
        }
    }

    if (Test-Path -LiteralPath $activePath) {
        $active = Get-Content -LiteralPath $activePath -Raw | ConvertFrom-Json
        if (Test-ProcessIdAlive -ProcessId ([int]$active.processId)) {
            $state = if ([string]$active.state -eq 'waiting-for-character-session') { 'waiting-for-login' } else { 'running' }
            return [ordered]@{
                requestId = $active.requestId
                status = $state
                processId = [int]$active.processId
                activeStatusPath = $activePath
                resultArtifactPath = [string]$active.resultArtifactPath
                startedUtc = [string]$active.startedUtc
                deadlineUtc = [string]$active.deadlineUtc
                lastPollUtc = [string]$active.lastPollUtc
            }
        }

        Remove-FileIfExists -Path $activePath
    }

    if ($latestResultPath) {
        $result = Get-Content -LiteralPath $latestResultPath -Raw | ConvertFrom-Json
        return [ordered]@{
            requestId = [string]$result.requestId
            status = (Get-StatusFromResult -Result $result)
            processId = $null
            activeStatusPath = $null
            resultArtifactPath = $latestResultPath
            startedUtc = $null
            deadlineUtc = $null
            lastPollUtc = $null
        }
    }

    return [ordered]@{
        requestId = $RequestId
        status = 'not-found'
        processId = $null
        activeStatusPath = $null
        resultArtifactPath = $null
        startedUtc = $null
        deadlineUtc = $null
        lastPollUtc = $null
    }
}

if (-not $env:WOW_TEST_DOT_SOURCE) {
    try {
        if ($Command -eq 'status') {
            if ([string]::IsNullOrWhiteSpace($RequestId)) {
                throw 'CLI: status requires --request-id.'
            }

            $statusResult = Invoke-WowTestStatus -RequestId $RequestId
            ($statusResult | ConvertTo-Json -Depth 8) | Write-Output
            exit $script:ExitCodes.PASS
        }

        if ($Command -eq 'recover-owned-client') {
            if ([string]::IsNullOrWhiteSpace($RequestId)) {
                throw 'CLI: recover-owned-client requires --request-id.'
            }

            $recoverResult = Invoke-WowTestRecoverOwnedClient -RequestId $RequestId
            ($recoverResult | ConvertTo-Json -Depth 10) | Write-Output
            if ([string]$recoverResult.status -eq 'success') {
                exit $script:ExitCodes.PASS
            }

            exit $script:ExitCodes.FAIL
        }

        $run = Invoke-WowTestRun -JsonFile $JsonFile -Stdin:$Stdin -ServerOverride $Server -ClientOverride $Client -CleanupOverride $Cleanup -LoginOverride $Login
        $run.resultJson | Write-Output
        Write-OperatorStatus $run.statusText
        Write-OperatorStatus ('wow-test: result artifact {0}' -f $run.resultArtifactPath)
        exit ([int]$run.exitCode)
    }
    catch {
        [Console]::Error.WriteLine(('wow-test: ERROR {0}' -f $_.Exception.Message))
        exit $script:ExitCodes.FAIL
    }
}
