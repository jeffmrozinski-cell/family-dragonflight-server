[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(Position = 0)]
    [ValidateSet('run', 'status')]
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

    [Parameter(ParameterSetName = 'Status')]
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
}

$script:ExitCodes = [ordered]@{
    PASS = 0
    FAIL = 1
}

$script:RuntimeLockTimeoutMilliseconds = 10000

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
        [string]$LockName,
        [bool]$RecoveredAbandonedMutex = $false
    )

    $payload = [ordered]@{
        requestId = $RequestId
        owningPid = $OwningPid
        state = $State
        startedUtc = $StartedUtc.ToString('o')
        lastUpdatedUtc = (Get-UtcNow).ToString('o')
        resultArtifactPath = $ResultArtifactPath
        lockName = $LockName
        recoveredAbandonedMutex = $RecoveredAbandonedMutex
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
        [string]$LockName,
        [bool]$RecoveredAbandonedMutex = $false
    )

    if ([string]::IsNullOrWhiteSpace($LockName) -or -not $RecoveredAbandonedMutex) {
        $existingPath = Get-RuntimeActiveRunPath
        if (Test-Path -LiteralPath $existingPath) {
            try {
                $existing = Get-Content -LiteralPath $existingPath -Raw | ConvertFrom-Json
                if ([string]::IsNullOrWhiteSpace($LockName)) {
                    $LockName = [string]$existing.lockName
                }
                if (-not $RecoveredAbandonedMutex) {
                    $RecoveredAbandonedMutex = [bool]$existing.recoveredAbandonedMutex
                }
            }
            catch {
                # Best-effort metadata enrichment only.
            }
        }
    }

    Write-RuntimeActiveRun -RequestId $RequestId -OwningPid $OwningPid -State $State -StartedUtc $StartedUtc -ResultArtifactPath $ResultArtifactPath -LockName $LockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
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
        [int]$OwnedClientPid,
        [string]$OwnedClientPath
    )

    $started = Get-UtcNow
    $deadline = $started.AddSeconds($SessionSeconds)
    Set-RuntimeActiveRunState -RequestId $RequestId -OwningPid $ProcessId -StartedUtc $ActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'waiting-for-login'

    # The durable marker proves an active process is waiting for manual login.
    Write-ActiveStatus -RequestId $RequestId -CharacterGuid $CharacterGuid -ProcessId $ProcessId -StartedUtc $started -DeadlineUtc $deadline -LastPollUtc $started -State 'waiting-for-character-session' -ActiveStatusPath $ActiveStatusPath -ResultArtifactPath $ResultArtifactPath

    while ((Get-UtcNow) -lt $deadline) {
        $now = Get-UtcNow
        Write-ActiveStatus -RequestId $RequestId -CharacterGuid $CharacterGuid -ProcessId $ProcessId -StartedUtc $started -DeadlineUtc $deadline -LastPollUtc $now -State 'waiting-for-character-session' -ActiveStatusPath $ActiveStatusPath -ResultArtifactPath $ResultArtifactPath
        Set-RuntimeActiveRunState -RequestId $RequestId -OwningPid $ProcessId -StartedUtc $ActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'waiting-for-login'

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

function Invoke-ServerStartScript {
    param(
        [Parameter(Mandatory = $true)][bool]$StartBnet,
        [Parameter(Mandatory = $true)][bool]$StartWorld
    )

    $scriptPath = Resolve-AbsolutePath -Path 'ops/01-start-servers.ps1'
    & $scriptPath -StartBnet:$StartBnet -StartWorld:$StartWorld
}

function Invoke-ClientStartScript {
    $scriptPath = Resolve-AbsolutePath -Path 'ops/02-launch-client.ps1'
    & $scriptPath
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

    Assert-ExactObjectKeys -Object $request.runtime -Expected @('server', 'client', 'cleanup') -Path '$.runtime'
    if ($request.runtime.server -notin @('ensure-ready', 'reuse-if-running', 'not-required')) {
        throw 'SCHEMA: runtime.server is invalid.'
    }
    if ($request.runtime.client -notin @('ensure-running', 'reuse-if-running', 'not-required')) {
        throw 'SCHEMA: runtime.client is invalid.'
    }
    if ($request.runtime.cleanup -notin @('none', 'started-by-run', 'all-requested-processes')) {
        throw 'SCHEMA: runtime.cleanup is invalid.'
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
        [string]$CleanupOverride
    )

    if ($ServerOverride -and $ServerOverride -eq 'not-required' -and $ClientOverride -and $ClientOverride -eq 'ensure-running') {
        throw 'POLICY: conflicting overrides for server not-required and client ensure-running are not allowed.'
    }

    return [ordered]@{
        server = if ($ServerOverride) { $ServerOverride } elseif ($Request.runtime.server) { $Request.runtime.server } else { $script:DefaultPolicy.server }
        client = if ($ClientOverride) { $ClientOverride } elseif ($Request.runtime.client) { $Request.runtime.client } else { $script:DefaultPolicy.client }
        cleanup = if ($CleanupOverride) { $CleanupOverride } elseif ($Request.runtime.cleanup) { $Request.runtime.cleanup } else { $script:DefaultPolicy.cleanup }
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

function Invoke-MoveRoundTripScenario {
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)]$Policy,
        [Parameter(Mandatory = $true)]$TokenConfig,
        [string]$ResultArtifactPath,
        [Nullable[DateTime]]$ActiveRunStartedUtc,
        [string]$RuntimeLockName,
        [bool]$RecoveredAbandonedMutex = $false
    )

    if ([string]::IsNullOrWhiteSpace($ResultArtifactPath)) {
        $ResultArtifactPath = New-ResultArtifactPath -RequestId $Request.requestId
    }

    $phase = [ordered]@{
        runtimeDetection = (New-Phase -Name 'runtimeDetection')
        runtimePreparation = (New-Phase -Name 'runtimePreparation')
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
    $effectiveActiveRunStartedUtc = if ($null -eq $ActiveRunStartedUtc -or ([DateTime]$ActiveRunStartedUtc -eq [DateTime]::MinValue) ) {
        Get-UtcNow
    }
    else {
        [DateTime]$ActiveRunStartedUtc
    }

    if ($RecoveredAbandonedMutex) {
        $diagnostics.Add([ordered]@{ category = 'runtime-lock'; state = 'recovered-abandoned'; detail = $RuntimeLockName }) | Out-Null
    }

    try {
        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'runtime-detection' -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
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
        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'runtime-preparation' -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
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
                Invoke-ServerStartScript -StartBnet:$needStartBnet -StartWorld:$needStartWorld | Out-Null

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
                    $selectedClientPid = [int]$preLaunchMatches[0].Id
                }
                else {
                    Write-OperatorStatus 'runtime: launching canonical Firestorm client via ops/02-launch-client.ps1'
                    Invoke-ClientStartScript | Out-Null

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
                    $startedOwned.Add('WoW 10.2.7 - Firestorm') | Out-Null
                    $startedOwnedPids.Add($selectedClientPid) | Out-Null
                }
            }
            elseif ($runtimeState.client.state -eq 'duplicated') {
                throw 'RUNTIME: duplicate-client-processes detected.'
            }
            elseif ($runtimeState.client.state -eq 'running') {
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

            Write-OperatorStatus 'Please log in character Test.'
            $onlineReady = Wait-ForCharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -SessionSeconds $Request.timeouts.sessionSeconds -RequestId $Request.requestId -ProcessId $currentProcessId -ActiveStatusPath $activeStatusPath -ResultArtifactPath $ResultArtifactPath -ActiveRunStartedUtc $effectiveActiveRunStartedUtc -OwnedClientPid $selectedClientPid -OwnedClientPath $selectedClientPath
            if (-not $onlineReady) {
                throw 'RUNTIME: session timeout waiting for character to become online.'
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

        $characterState = Test-CharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -RequestId ("session-check-{0}" -f [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        $diagnostics.Add([ordered]@{ category = 'character-session'; state = $characterState.state; detail = $characterState.detail }) | Out-Null
        if ($characterState.state -ne 'online') {
            throw 'PRECONDITION: character session is offline before scenario execution.'
        }

        if (-not (Get-Command -Name Invoke-WowTestMoveRoundTrip -ErrorAction SilentlyContinue)) {
            $runnerScript = Resolve-AbsolutePath -Path 'tools/testing/Invoke-WowTestMoveRoundTrip.ps1'
            . $runnerScript
        }

        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'scenario-execution' -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex

        $legacyConfig = Convert-ScenarioToLegacyRunnerConfig -Request $Request -TokenConfig $TokenConfig

        $tempConfigPath = [System.IO.Path]::GetTempFileName()
        try {
            ($legacyConfig | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $tempConfigPath -Encoding UTF8
            $legacyRun = Invoke-WowTestMoveRoundTrip -ConfigPath $tempConfigPath
        }
        finally {
            Remove-Item -LiteralPath $tempConfigPath -Force -ErrorAction SilentlyContinue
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
        $category = if ($message.StartsWith('PRECONDITION:')) { 'config-preflight-failure' } elseif ($message.StartsWith('RUNTIME:')) { 'infrastructure-failure' } else { 'runtime-or-scenario-failure' }
        $primaryOutcome = [ordered]@{ status = 'failed'; category = $category; message = $message }
        $cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }
    }
    finally {
        Remove-FileIfExists -Path $activeStatusPath
        $runtime.startedByRun = @($startedOwned.ToArray())

        $phase.runtimeTeardown.status = 'running'
        Set-RuntimeActiveRunState -RequestId $Request.requestId -OwningPid $currentProcessId -StartedUtc $effectiveActiveRunStartedUtc -ResultArtifactPath $ResultArtifactPath -State 'runtime-teardown' -LockName $RuntimeLockName -RecoveredAbandonedMutex:$RecoveredAbandonedMutex
        $teardownWatch = [System.Diagnostics.Stopwatch]::StartNew()

        try {
            if ($Policy.cleanup -eq 'started-by-run') {
                if ($startedOwned.Count -gt 0) {
                    $nonClientOwnedNames = @($startedOwned.ToArray() | Where-Object { $_ -ne 'WoW 10.2.7 - Firestorm' })
                    $stoppedNames = $true
                    if ($nonClientOwnedNames.Count -gt 0) {
                        $stoppedNames = Stop-RequestedProcesses -Names $nonClientOwnedNames -TimeoutSeconds $Request.timeouts.readinessSeconds
                    }

                    $stoppedPids = $true
                    if ($startedOwnedPids.Count -gt 0) {
                        $stoppedPids = Stop-RequestedProcessIds -ProcessIds @($startedOwnedPids.ToArray()) -TimeoutSeconds $Request.timeouts.readinessSeconds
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
        [string]$CleanupOverride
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
    $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $ServerOverride -ClientOverride $ClientOverride -CleanupOverride $CleanupOverride
    $tokenConfig = Read-TokenConfig -Path 'tools/testing/wowtest.config.local.json'
    $resultArtifactPath = New-ResultArtifactPath -RequestId $request.requestId

    $lockHandle = $null
    $lockStartedUtc = Get-UtcNow
    try {
        $lockHandle = Acquire-RuntimeLock -TimeoutMilliseconds $script:RuntimeLockTimeoutMilliseconds
        Set-RuntimeActiveRunState -RequestId $request.requestId -OwningPid (Get-CurrentProcessId) -StartedUtc $lockStartedUtc -ResultArtifactPath $resultArtifactPath -State 'runtime-detection' -LockName $lockHandle.name -RecoveredAbandonedMutex:$lockHandle.abandoned
        if ($lockHandle.abandoned) {
            Write-OperatorStatus ('runtime: recovered abandoned runtime lock {0}' -f $lockHandle.name)
        }

        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig $tokenConfig -ResultArtifactPath $resultArtifactPath -ActiveRunStartedUtc $lockStartedUtc -RuntimeLockName $lockHandle.name -RecoveredAbandonedMutex:$lockHandle.abandoned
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
    $runtimePath = Get-RuntimeActiveRunPath
    if (-not (Test-Path -LiteralPath $runtimePath)) {
        return $null
    }

    try {
        $active = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json
    }
    catch {
        Remove-FileIfExists -Path $runtimePath
        return $null
    }

    $ownerPid = 0
    try {
        $ownerPid = [int]$active.owningPid
    }
    catch {
        $ownerPid = 0
    }

    if ($ownerPid -le 0 -or -not (Test-ProcessIdAlive -ProcessId $ownerPid)) {
        Remove-FileIfExists -Path $runtimePath
        return $null
    }

    return $active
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

        $run = Invoke-WowTestRun -JsonFile $JsonFile -Stdin:$Stdin -ServerOverride $Server -ClientOverride $Client -CleanupOverride $Cleanup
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
