Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path -Path $PSScriptRoot -ChildPath 'Invoke-WowTestMoveRoundTrip.ps1'
. $scriptPath

function New-WowTestConfigFile {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [hashtable]$Overrides
    )

    $config = [ordered]@{
        endpoint = 'http://127.0.0.1:8787/wowtest/v1'
        token = 'redacted-test-token'
        characterGuid = 8
        offset = [ordered]@{
            x = 3.0
            y = 0.0
            z = 0.0
            orientation = 0.25
        }
        positionTolerance = 0.05
        orientationTolerance = 0.01
        requestTimeoutSeconds = 5
        resultDirectory = (Join-Path -Path $Directory -ChildPath 'results')
    }

    if ($Overrides) {
        foreach ($key in $Overrides.Keys) {
            $config[$key] = $Overrides[$key]
        }
    }

    $configPath = Join-Path -Path $Directory -ChildPath 'wowtest.config.local.json'
    ($config | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $configPath -Encoding UTF8
    return $configPath
}

Describe 'Invoke-WowTestMoveRoundTrip' {
    It 'validates config finite numeric inputs' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-WowTestConfigFile -Directory $temp -Overrides @{ offset = [ordered]@{ x = 'NaN'; y = 0.0; z = 0.0; orientation = 0.0 } }

        { Read-RunnerConfig -Path $configPath } | Should Throw

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'normalizes wraparound orientation' {
        $actual = (2.0 * [Math]::PI) - 0.005
        Compare-OrientationWithinTolerance -Expected 0.0 -Actual $actual -Tolerance 0.01 | Should Be $true
    }

    It 'calculates same-map destination from snapshot' {
        $snapshot = [pscustomobject]@{ MapId = 0; X = 10.0; Y = 20.0; Z = 30.0; Orientation = 0.5 }
        $offset = [pscustomobject]@{ x = 3.0; y = -1.0; z = 2.0; orientation = 0.25 }
        $destination = ConvertTo-DestinationFromState -State $snapshot -Offset $offset

        $destination.MapId | Should Be 0
        $destination.X | Should Be 13.0
        $destination.Y | Should Be 19.0
        $destination.Z | Should Be 32.0
        $destination.Orientation | Should Be 0.75
    }

    It 'maps cleanup precedence over primary failure' {
        Get-ExitCodeForCategory -Category 'restoration-failure' | Should Be 50
        Get-ExitCodeForCategory -Category 'destination-assertion-failure' | Should Be 40
    }

    It 'does not write token into result artifacts' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $artifactPath = Join-Path $temp 'result.json'
        $payload = [ordered]@{ scenario = 'character.move-round-trip'; overallStatus = 'success'; runs = @() }
        Write-RunnerArtifact -Path $artifactPath -Payload $payload
        (Get-Content -LiteralPath $artifactPath -Raw).Contains('redacted-test-token') | Should Be $false
        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'attempts restoration after ambiguous move execution failure' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-WowTestConfigFile -Directory $temp
        $config = Read-RunnerConfig -Path $configPath

        Mock Invoke-WowTestHttp {
            param($Config, $Body)
            if ($Body.operation -eq 'health') {
                return [pscustomobject]@{ TransportSucceeded = $true; StatusCode = 200; ElapsedMs = 1; Body = ([pscustomobject]@{ requestId = $Body.requestId; result = [pscustomobject]@{ worldserver = 'ready' } }) }
            }

            if ($Body.operation -eq 'character.get-state') {
                return [pscustomobject]@{ TransportSucceeded = $true; StatusCode = 200; ElapsedMs = 1; Body = ([pscustomobject]@{ status = 'success'; requestId = $Body.requestId; result = [pscustomobject]@{ character = [pscustomobject]@{ guid = 8; name = 'Test' }; state = [pscustomobject]@{ map = 0; instanceId = 0; x = 1.0; y = 2.0; z = 3.0; orientation = 0.0 } } }) }
            }
        }

        $script:moveCallCount = 0
        Mock Invoke-CharacterMove {
            $script:moveCallCount = $script:moveCallCount + 1
            if ($script:moveCallCount -eq 1) {
                return [pscustomobject]@{ TransportSucceeded = $false; StatusCode = 0; ElapsedMs = 5; Body = $null; MayHaveReachedServer = $true; ErrorMessage = 'ambiguous' }
            }
            return [pscustomobject]@{ TransportSucceeded = $true; StatusCode = 200; ElapsedMs = 2; Body = ([pscustomobject]@{ status = 'success'; result = [pscustomobject]@{ accepted = $true } }) }
        }

        $outcome = Invoke-MoveRoundTripRun -Config $config -RunNumber 1

        $script:moveCallCount | Should Be 2
        $outcome.cleanupOutcome.status | Should Be 'success'
        $outcome.primaryOutcome.category | Should Be 'infrastructure-failure'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'produces structured phase result shape' {
        $run = New-RunRecord -RunNumber 1
        $run.phases.Keys.Count | Should Be 6
        ($run.phases.Contains('restorationVerification')) | Should Be $true
    }
}
