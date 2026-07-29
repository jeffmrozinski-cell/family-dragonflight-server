[CmdletBinding()]
param(
    [string]$ConfigPath = "tools/testing/wowtest.config.local.json"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ExitCodes = @{
    Success = 0
    ConfigPreflightFailure = 10
    InfrastructureFailure = 20
    MovementExecutionFailure = 30
    DestinationAssertionFailure = 40
    RestorationFailure = 50
    RestorationAssertionFailure = 60
    UnexpectedFailure = 70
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
        throw "CONFIG: $FieldName must be numeric."
    }

    if ([double]::IsNaN($parsed) -or [double]::IsInfinity($parsed)) {
        throw "CONFIG: $FieldName must be a finite numeric value."
    }

    return $parsed
}

function ConvertTo-PositiveInt {
    param(
        [Parameter(Mandatory = $true)]$Value,
        [Parameter(Mandatory = $true)][string]$FieldName
    )

    $parsed = ConvertTo-FiniteDouble -Value $Value -FieldName $FieldName
    if ($parsed -ne [math]::Truncate($parsed) -or $parsed -le 0) {
        throw "CONFIG: $FieldName must be a positive integer."
    }

    return [int]$parsed
}

function Normalize-OrientationRadians {
    param([double]$Value)

    $twoPi = 2.0 * [Math]::PI
    $normalized = $Value % $twoPi
    if ($normalized -lt 0.0) {
        $normalized += $twoPi
    }

    return $normalized
}

function Get-OrientationDelta {
    param(
        [double]$Expected,
        [double]$Actual
    )

    $expectedNorm = Normalize-OrientationRadians -Value $Expected
    $actualNorm = Normalize-OrientationRadians -Value $Actual
    $delta = [Math]::Abs($expectedNorm - $actualNorm)
    $twoPi = 2.0 * [Math]::PI
    if ($delta -gt [Math]::PI) {
        $delta = $twoPi - $delta
    }

    return $delta
}

function Compare-PositionWithinTolerance {
    param(
        [double]$Expected,
        [double]$Actual,
        [double]$Tolerance
    )

    return [Math]::Abs($Expected - $Actual) -le $Tolerance
}

function Compare-OrientationWithinTolerance {
    param(
        [double]$Expected,
        [double]$Actual,
        [double]$Tolerance
    )

    return (Get-OrientationDelta -Expected $Expected -Actual $Actual) -le $Tolerance
}

function New-PhaseRecord {
    param([string]$Name)
    return [ordered]@{ name = $Name; status = 'not-started'; detail = $null; requestIds = @(); elapsedMs = $null }
}

function New-RunRecord {
    param([int]$RunNumber)

    return [ordered]@{
        runNumber = $RunNumber
        status = 'not-started'
        primaryOutcome = [ordered]@{ status = 'not-started'; category = $null; message = $null }
        cleanupOutcome = [ordered]@{ status = 'not-started'; category = $null; message = $null }
        phases = [ordered]@{
            preflight = (New-PhaseRecord -Name 'preflight')
            snapshot = (New-PhaseRecord -Name 'snapshot')
            execute = (New-PhaseRecord -Name 'execute')
            destinationVerification = (New-PhaseRecord -Name 'destinationVerification')
            restoration = (New-PhaseRecord -Name 'restoration')
            restorationVerification = (New-PhaseRecord -Name 'restorationVerification')
        }
        timings = [ordered]@{}
        baseline = $null
        destination = $null
        movedState = $null
        restoredState = $null
    }
}

function Invoke-WowTestHttp {
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Config,
        [Parameter(Mandatory = $true)][hashtable]$Body,
        [switch]$AllowHttpError
    )

    $json = $Body | ConvertTo-Json -Compress -Depth 10
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $response = Invoke-WebRequest -Uri $Config.endpoint -Method Post -Headers @{ Authorization = "Bearer $($Config.token)" } -ContentType 'application/json' -Body $json -TimeoutSec $Config.requestTimeoutSeconds -UseBasicParsing
        $stopwatch.Stop()
        return [pscustomobject]@{
            TransportSucceeded = $true
            StatusCode = [int]$response.StatusCode
            ElapsedMs = $stopwatch.ElapsedMilliseconds
            Body = ($response.Content | ConvertFrom-Json)
            MayHaveReachedServer = $true
        }
    }
    catch {
        $stopwatch.Stop()
        $response = $_.Exception.Response
        if ($response -and $response.GetResponseStream()) {
            $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
            $payload = $reader.ReadToEnd()
            return [pscustomobject]@{
                TransportSucceeded = $true
                StatusCode = [int]$response.StatusCode
                ElapsedMs = $stopwatch.ElapsedMilliseconds
                Body = ($payload | ConvertFrom-Json)
                MayHaveReachedServer = $true
            }
        }

        if ($AllowHttpError) {
            return [pscustomobject]@{
                TransportSucceeded = $false
                StatusCode = 0
                ElapsedMs = $stopwatch.ElapsedMilliseconds
                Body = $null
                MayHaveReachedServer = $true
                ErrorMessage = $_.Exception.Message
            }
        }

        throw
    }
}

function Get-NextRequestId {
    param([string]$Prefix)
    return '{0}-{1}' -f $Prefix, [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
}

function Get-CharacterState {
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Config,
        [Parameter(Mandatory = $true)][string]$RequestId,
        [switch]$AllowOffline
    )

    $response = Invoke-WowTestHttp -Config $Config -Body @{
        schemaVersion = 1
        requestId = $RequestId
        operation = 'character.get-state'
        target = @{ characterGuid = $Config.characterGuid }
    }

    if ($response.StatusCode -eq 200 -and $response.Body.status -eq 'success') {
        return [pscustomobject]@{
            Kind = 'success'
            Response = $response
            State = [pscustomobject]@{
                CharacterGuid = [int64]$response.Body.result.character.guid
                CharacterName = [string]$response.Body.result.character.name
                MapId = [int]$response.Body.result.state.map
                InstanceId = [int]$response.Body.result.state.instanceId
                X = [double]$response.Body.result.state.x
                Y = [double]$response.Body.result.state.y
                Z = [double]$response.Body.result.state.z
                Orientation = [double]$response.Body.result.state.orientation
            }
        }
    }

    if ($AllowOffline -and $response.Body -and $response.Body.error.code -eq 'character-session-unavailable') {
        return [pscustomobject]@{ Kind = 'offline'; Response = $response }
    }

    throw "INFRA: character.get-state failed with status $($response.StatusCode) and code $($response.Body.error.code)."
}

function Invoke-CharacterMove {
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Config,
        [Parameter(Mandatory = $true)][pscustomobject]$Destination,
        [Parameter(Mandatory = $true)][string]$RequestId,
        [switch]$AllowAmbiguousFailure
    )

    $response = Invoke-WowTestHttp -Config $Config -AllowHttpError:$AllowAmbiguousFailure -Body @{
        schemaVersion = 1
        requestId = $RequestId
        operation = 'character.move'
        target = @{ characterGuid = $Config.characterGuid }
        destination = @{
            map = [int]$Destination.MapId
            x = [double]$Destination.X
            y = [double]$Destination.Y
            z = [double]$Destination.Z
            orientation = [double]$Destination.Orientation
        }
    }

    return $response
}

function Wait-ForState {
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Config,
        [Parameter(Mandatory = $true)][scriptblock]$Predicate,
        [Parameter(Mandatory = $true)][string]$RequestPrefix,
        [int]$Attempts = 10
    )

    for ($i = 1; $i -le $Attempts; $i++) {
        $requestId = Get-NextRequestId -Prefix $RequestPrefix
        $result = Get-CharacterState -Config $Config -RequestId $requestId
        if (& $Predicate $result.State) {
            return [pscustomobject]@{ RequestId = $requestId; State = $result.State; ElapsedMs = $result.Response.ElapsedMs }
        }
    }

    return $null
}

function ConvertTo-DestinationFromState {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)]$Offset
    )

    return [pscustomobject]@{
        MapId = [int]$State.MapId
        X = [double]$State.X + [double]$Offset.x
        Y = [double]$State.Y + [double]$Offset.y
        Z = [double]$State.Z + [double]$Offset.z
        Orientation = Normalize-OrientationRadians -Value ([double]$State.Orientation + [double]$Offset.orientation)
    }
}

function Test-StateMatchesDestination {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)]$Destination,
        [Parameter(Mandatory = $true)][double]$PositionTolerance,
        [Parameter(Mandatory = $true)][double]$OrientationTolerance
    )

    return $State.MapId -eq $Destination.MapId -and
        (Compare-PositionWithinTolerance -Expected $Destination.X -Actual $State.X -Tolerance $PositionTolerance) -and
        (Compare-PositionWithinTolerance -Expected $Destination.Y -Actual $State.Y -Tolerance $PositionTolerance) -and
        (Compare-PositionWithinTolerance -Expected $Destination.Z -Actual $State.Z -Tolerance $PositionTolerance) -and
        (Compare-OrientationWithinTolerance -Expected $Destination.Orientation -Actual $State.Orientation -Tolerance $OrientationTolerance)
}

function Get-ResultArtifactPath {
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Config,
        [Parameter(Mandatory = $true)][string]$RunId
    )

    $resultDirectory = Resolve-AbsolutePath -Path $Config.resultDirectory
    if (-not (Test-Path -LiteralPath $resultDirectory)) {
        New-Item -ItemType Directory -Path $resultDirectory | Out-Null
    }

    return Join-Path $resultDirectory ("wowtest-move-round-trip-{0}.json" -f $RunId)
}

function Write-RunnerArtifact {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Payload
    )

    ($Payload | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Get-ExitCodeForCategory {
    param([string]$Category)

    switch ($Category) {
        'config-preflight-failure' { return $ExitCodes.ConfigPreflightFailure }
        'infrastructure-failure' { return $ExitCodes.InfrastructureFailure }
        'movement-execution-failure' { return $ExitCodes.MovementExecutionFailure }
        'destination-assertion-failure' { return $ExitCodes.DestinationAssertionFailure }
        'restoration-failure' { return $ExitCodes.RestorationFailure }
        'restoration-assertion-failure' { return $ExitCodes.RestorationAssertionFailure }
        default { return $ExitCodes.UnexpectedFailure }
    }
}

function Select-OutcomeCategory {
    param(
        [Parameter(Mandatory = $true)]$PrimaryOutcome,
        [Parameter(Mandatory = $true)]$CleanupOutcome
    )

    if ($CleanupOutcome -and $CleanupOutcome.category -and $CleanupOutcome.category -ne 'success') {
        return [string]$CleanupOutcome.category
    }

    if ($PrimaryOutcome -and $PrimaryOutcome.category) {
        return [string]$PrimaryOutcome.category
    }

    return 'unexpected-failure'
}

function Read-RunnerConfig {
    param([Parameter(Mandatory = $true)][string]$Path)

    $absolutePath = Resolve-AbsolutePath -Path $Path
    if (-not (Test-Path -LiteralPath $absolutePath)) {
        throw "CONFIG: config file not found."
    }

    $config = Get-Content -LiteralPath $absolutePath -Raw | ConvertFrom-Json
    if ([string]::IsNullOrWhiteSpace($config.endpoint)) { throw 'CONFIG: endpoint is required.' }
    if ([string]::IsNullOrWhiteSpace($config.token)) { throw 'CONFIG: token is required.' }

    $config.characterGuid = ConvertTo-PositiveInt -Value $config.characterGuid -FieldName 'characterGuid'
    $config.requestTimeoutSeconds = ConvertTo-PositiveInt -Value $config.requestTimeoutSeconds -FieldName 'requestTimeoutSeconds'
    $config.positionTolerance = ConvertTo-FiniteDouble -Value $config.positionTolerance -FieldName 'positionTolerance'
    $config.orientationTolerance = ConvertTo-FiniteDouble -Value $config.orientationTolerance -FieldName 'orientationTolerance'
    if ($config.positionTolerance -le 0.0) { throw 'CONFIG: positionTolerance must be positive.' }
    if ($config.orientationTolerance -le 0.0) { throw 'CONFIG: orientationTolerance must be positive.' }

    $config.offset.x = ConvertTo-FiniteDouble -Value $config.offset.x -FieldName 'offset.x'
    $config.offset.y = ConvertTo-FiniteDouble -Value $config.offset.y -FieldName 'offset.y'
    $config.offset.z = ConvertTo-FiniteDouble -Value $config.offset.z -FieldName 'offset.z'
    $config.offset.orientation = ConvertTo-FiniteDouble -Value $config.offset.orientation -FieldName 'offset.orientation'

    return $config
}

function Invoke-MoveRoundTripRun {
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Config,
        [Parameter(Mandatory = $true)][int]$RunNumber
    )

    $run = New-RunRecord -RunNumber $RunNumber
    $moveAttempted = $false
    $baseline = $null
    $destination = $null

    try {
        $run.phases.preflight.status = 'running'
        $health = Invoke-WowTestHttp -Config $Config -Body @{ schemaVersion = 1; requestId = (Get-NextRequestId -Prefix 'health'); operation = 'health' }
        if ($health.StatusCode -ne 200 -or $health.Body.result.worldserver -ne 'ready') {
            throw 'INFRA: health check failed.'
        }
        $preflightState = Get-CharacterState -Config $Config -RequestId (Get-NextRequestId -Prefix 'preflight-state')
        if ($preflightState.Kind -ne 'success') {
            throw 'PRECONDITION: character session is unavailable.'
        }
        $run.phases.preflight.status = 'success'
        $run.phases.preflight.requestIds += @($health.Body.requestId, $preflightState.Response.Body.requestId)
        $run.phases.preflight.elapsedMs = $health.ElapsedMs + $preflightState.Response.ElapsedMs

        $run.phases.snapshot.status = 'running'
        $baseline = $preflightState.State
        $destination = ConvertTo-DestinationFromState -State $baseline -Offset $Config.offset
        $run.baseline = $baseline
        $run.destination = $destination
        $run.phases.snapshot.status = 'success'

        $run.phases.execute.status = 'running'
        $moveRequestId = Get-NextRequestId -Prefix 'move'
        $moveResponse = Invoke-CharacterMove -Config $Config -Destination $destination -RequestId $moveRequestId -AllowAmbiguousFailure
        $run.phases.execute.requestIds += $moveRequestId
        $moveAttempted = $true

        if (-not $moveResponse.TransportSucceeded) {
            throw 'INFRA: character.move transport failed after request dispatch ambiguity.'
        }

        if ($moveResponse.StatusCode -ne 200 -or $moveResponse.Body.status -ne 'success' -or -not $moveResponse.Body.result.accepted) {
            throw ('MOVE: character.move failed with status {0} and code {1}.' -f $moveResponse.StatusCode, $moveResponse.Body.error.code)
        }
        $run.phases.execute.status = 'success'
        $run.phases.execute.elapsedMs = $moveResponse.ElapsedMs

        $run.phases.destinationVerification.status = 'running'
        $verifiedDestination = Wait-ForState -Config $Config -RequestPrefix 'verify-destination' -Predicate {
            param($state)
            Test-StateMatchesDestination -State $state -Destination $destination -PositionTolerance $Config.positionTolerance -OrientationTolerance $Config.orientationTolerance
        }
        if (-not $verifiedDestination) {
            throw 'ASSERT: destination verification timed out.'
        }
        $run.movedState = $verifiedDestination.State
        $run.phases.destinationVerification.status = 'success'
        $run.phases.destinationVerification.requestIds += $verifiedDestination.RequestId
        $run.phases.destinationVerification.elapsedMs = $verifiedDestination.ElapsedMs

        $run.primaryOutcome.status = 'success'
        $run.primaryOutcome.category = 'success'
        $run.status = 'success'
    }
    catch {
        $message = $_.Exception.Message
        if ($message.StartsWith('PRECONDITION:') -or $message.StartsWith('CONFIG:')) {
            $run.primaryOutcome.category = 'config-preflight-failure'
        }
        elseif ($message.StartsWith('INFRA:')) {
            $run.primaryOutcome.category = 'infrastructure-failure'
        }
        elseif ($message.StartsWith('MOVE:')) {
            $run.primaryOutcome.category = 'movement-execution-failure'
        }
        elseif ($message.StartsWith('ASSERT:')) {
            $run.primaryOutcome.category = 'destination-assertion-failure'
        }
        else {
            $run.primaryOutcome.category = 'unexpected-failure'
        }
        $run.primaryOutcome.status = 'failed'
        $run.primaryOutcome.message = $message
        $run.status = 'failed'
    }
    finally {
        if ($moveAttempted -and $baseline) {
            try {
                $run.phases.restoration.status = 'running'
                $restoreDestination = [pscustomobject]@{
                    MapId = [int]$baseline.MapId
                    X = [double]$baseline.X
                    Y = [double]$baseline.Y
                    Z = [double]$baseline.Z
                    Orientation = [double]$baseline.Orientation
                }
                $restoreRequestId = Get-NextRequestId -Prefix 'restore'
                $restoreResponse = Invoke-CharacterMove -Config $Config -Destination $restoreDestination -RequestId $restoreRequestId -AllowAmbiguousFailure
                $run.phases.restoration.requestIds += $restoreRequestId

                if (-not $restoreResponse.TransportSucceeded) {
                    throw 'INFRA: restoration move transport failed after request dispatch ambiguity.'
                }

                if ($restoreResponse.StatusCode -ne 200 -or $restoreResponse.Body.status -ne 'success' -or -not $restoreResponse.Body.result.accepted) {
                    throw ('RESTORE: restoration move failed with status {0} and code {1}.' -f $restoreResponse.StatusCode, $restoreResponse.Body.error.code)
                }

                $run.phases.restoration.status = 'success'
                $run.phases.restoration.elapsedMs = $restoreResponse.ElapsedMs

                $run.phases.restorationVerification.status = 'running'
                $verifiedRestoration = Wait-ForState -Config $Config -RequestPrefix 'verify-restoration' -Predicate {
                    param($state)
                    Test-StateMatchesDestination -State $state -Destination $restoreDestination -PositionTolerance $Config.positionTolerance -OrientationTolerance $Config.orientationTolerance
                }
                if (-not $verifiedRestoration) {
                    throw 'RESTORE_ASSERT: restoration verification timed out.'
                }
                $run.restoredState = $verifiedRestoration.State
                $run.phases.restorationVerification.status = 'success'
                $run.phases.restorationVerification.requestIds += $verifiedRestoration.RequestId
                $run.phases.restorationVerification.elapsedMs = $verifiedRestoration.ElapsedMs
                $run.cleanupOutcome.status = 'success'
                $run.cleanupOutcome.category = 'success'
            }
            catch {
                $cleanupMessage = $_.Exception.Message
                $run.cleanupOutcome.status = 'failed'
                $run.cleanupOutcome.message = $cleanupMessage
                if ($cleanupMessage.StartsWith('RESTORE_ASSERT:')) {
                    $run.cleanupOutcome.category = 'restoration-assertion-failure'
                    $run.status = 'failed'
                }
                else {
                    $run.cleanupOutcome.category = 'restoration-failure'
                    $run.status = 'failed'
                }
            }
        }
    }

    return $run
}

function Invoke-WowTestMoveRoundTrip {
    param([Parameter(Mandatory = $true)][string]$ConfigPath)

    $config = Read-RunnerConfig -Path $ConfigPath
    $result = [ordered]@{
        scenario = 'character.move-round-trip'
        runId = [Guid]::NewGuid().ToString('N')
        generatedAtUtc = [DateTime]::UtcNow.ToString('o')
        overallStatus = 'not-started'
        primaryOutcome = $null
        cleanupOutcome = $null
        runs = @()
    }

    try {
        $run1 = Invoke-MoveRoundTripRun -Config $config -RunNumber 1
        $result.runs += $run1
        if ($run1.status -ne 'success') {
            $result.overallStatus = 'failed'
            $result.primaryOutcome = $run1.primaryOutcome
            $result.cleanupOutcome = $run1.cleanupOutcome
            $category = Select-OutcomeCategory -PrimaryOutcome $run1.primaryOutcome -CleanupOutcome $run1.cleanupOutcome
            return [pscustomobject]@{ ExitCode = (Get-ExitCodeForCategory -Category $category); Result = $result }
        }

        $run2 = Invoke-MoveRoundTripRun -Config $config -RunNumber 2
        $result.runs += $run2
        $result.primaryOutcome = $run2.primaryOutcome
        $result.cleanupOutcome = $run2.cleanupOutcome

        if ($run2.status -ne 'success') {
            $result.overallStatus = 'failed'
            $category = Select-OutcomeCategory -PrimaryOutcome $run2.primaryOutcome -CleanupOutcome $run2.cleanupOutcome
            return [pscustomobject]@{ ExitCode = (Get-ExitCodeForCategory -Category $category); Result = $result }
        }

        $result.overallStatus = 'success'
        return [pscustomobject]@{ ExitCode = $ExitCodes.Success; Result = $result }
    }
    catch {
        $result.overallStatus = 'failed'
        $result.primaryOutcome = [ordered]@{ status = 'failed'; category = 'unexpected-failure'; message = $_.Exception.Message }
        $result.cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null }
        return [pscustomobject]@{ ExitCode = $ExitCodes.UnexpectedFailure; Result = $result }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $invocationResult = Invoke-WowTestMoveRoundTrip -ConfigPath $ConfigPath
    $artifactPath = Get-ResultArtifactPath -Config (Read-RunnerConfig -Path $ConfigPath) -RunId $invocationResult.Result.runId
    Write-RunnerArtifact -Path $artifactPath -Payload $invocationResult.Result
    exit $invocationResult.ExitCode
}
