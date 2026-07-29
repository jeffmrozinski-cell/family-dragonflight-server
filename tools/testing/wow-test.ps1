[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(Position = 0)]
    [ValidateSet('run')]
    [string]$Command = 'run',

    [Parameter(ParameterSetName = 'Run')]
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
    [string]$Cleanup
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

    $actual = @($Object.PSObject.Properties.Name)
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
        $instances = @(Get-ProcessInstances -Name $entry.name)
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
        [Parameter(Mandatory = $true)][int]$SessionSeconds
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($SessionSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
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
        [Parameter(Mandatory = $true)]$TokenConfig
    )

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
        restartedByRun = @()
        stoppedByRun = @()
    }

    $diagnostics = New-Object System.Collections.Generic.List[object]
    $startedOwned = New-Object System.Collections.Generic.List[string]
    $requestedProcessNames = @('bnetserver', 'worldserver')
    if ($Policy.client -ne 'not-required') {
        $requestedProcessNames += @('WoW 10.2.7 - Firestorm')
    }

    $overallStatus = 'PASS'
    $primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
    $cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }

    $scenarioStart = [System.Diagnostics.Stopwatch]::StartNew()
    $legacyRun = $null

    try {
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
                Write-Host 'runtime: starting missing server processes via ops/01-start-servers.ps1'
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
                Write-Host 'runtime: launching canonical Firestorm client via ops/02-launch-client.ps1'
                Invoke-ClientStartScript | Out-Null
                $startedOwned.Add('WoW 10.2.7 - Firestorm') | Out-Null
            }
            elseif ($runtimeState.client.state -eq 'duplicated') {
                throw 'RUNTIME: duplicated client process detected.'
            }

            Write-Host 'action-required: complete manual login and character selection; waiting for online session within session timeout.'
            $onlineReady = Wait-ForCharacterOnline -Endpoint $TokenConfig.endpoint -Token $TokenConfig.token -RequestSeconds $Request.timeouts.requestSeconds -CharacterGuid $Request.target.characterGuid -SessionSeconds $Request.timeouts.sessionSeconds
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
        $runtime.startedByRun = @($startedOwned.ToArray())

        $phase.runtimeTeardown.status = 'running'
        $teardownWatch = [System.Diagnostics.Stopwatch]::StartNew()

        try {
            if ($Policy.cleanup -eq 'started-by-run') {
                if ($startedOwned.Count -gt 0) {
                    $stopped = Stop-RequestedProcesses -Names @($startedOwned.ToArray()) -TimeoutSeconds $Request.timeouts.readinessSeconds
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

    $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig $tokenConfig
    $json = $result | ConvertTo-Json -Depth 14
    $json | Write-Output

    if ($result.status -eq 'PASS') {
        Write-Output ('wow-test: PASS requestId={0} scenario={1}' -f $result.requestId, $result.scenario)
        return $script:ExitCodes.PASS
    }

    Write-Output ('wow-test: FAIL requestId={0} scenario={1}' -f $result.requestId, $result.scenario)
    return $script:ExitCodes.FAIL
}

if (-not $env:WOW_TEST_DOT_SOURCE) {
    $exitCode = Invoke-WowTestRun -JsonFile $JsonFile -Stdin:$Stdin -ServerOverride $Server -ClientOverride $Client -CleanupOverride $Cleanup
    exit $exitCode
}
