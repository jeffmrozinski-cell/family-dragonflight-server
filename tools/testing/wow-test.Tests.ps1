Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path -Path $PSScriptRoot -ChildPath 'wow-test.ps1'
$env:WOW_TEST_DOT_SOURCE = '1'
. $scriptPath
Remove-Item Env:\WOW_TEST_DOT_SOURCE -ErrorAction SilentlyContinue

function Invoke-WowTestMoveRoundTrip {
    throw 'Test stub not mocked.'
}

function New-ScenarioRequest {
    return [ordered]@{
        schemaVersion = 1
        requestId = 'round-trip-1'
        scenario = 'character.move-round-trip'
        runtime = [ordered]@{
            server = 'ensure-ready'
            client = 'not-required'
            cleanup = 'none'
        }
        target = [ordered]@{ characterGuid = 8 }
        movement = [ordered]@{
            offset = [ordered]@{ x = 3.0; y = 0.0; z = 0.0; orientation = 0.25 }
            positionTolerance = 0.05
            orientationTolerance = 0.01
        }
        timeouts = [ordered]@{
            requestSeconds = 5
            readinessSeconds = 120
            sessionSeconds = 300
        }
    }
}

function New-RuntimeState {
    param(
        [string]$BnetState = 'ready',
        [string]$WorldState = 'ready',
        [string]$ClientState = 'absent'
    )

    return [ordered]@{
        bnetserver = [ordered]@{ name = 'bnetserver'; state = $BnetState; count = if ($BnetState -eq 'absent') { 0 } elseif ($BnetState -eq 'duplicated') { 2 } else { 1 }; pids = @(); paths = @(); readiness = [ordered]@{ portsReady = $true; wowTestReady = $true } }
        worldserver = [ordered]@{ name = 'worldserver'; state = $WorldState; count = if ($WorldState -eq 'absent') { 0 } elseif ($WorldState -eq 'duplicated') { 2 } else { 1 }; pids = @(); paths = @(); readiness = [ordered]@{ portsReady = $true; wowTestReady = $true } }
        client = [ordered]@{ name = 'WoW 10.2.7 - Firestorm'; state = $ClientState; count = if ($ClientState -eq 'absent') { 0 } elseif ($ClientState -eq 'duplicated') { 2 } else { 1 }; pids = @(); paths = @(); readiness = [ordered]@{ portsReady = $false; wowTestReady = $false } }
    }
}

function New-LegacyRun {
    param([int]$ExitCode = 0)

    $phases = [ordered]@{
        preflight = [ordered]@{ status = 'success'; elapsedMs = 1; detail = $null }
        snapshot = [ordered]@{ status = 'success'; elapsedMs = 1; detail = $null }
        execute = [ordered]@{ status = 'success'; elapsedMs = 1; detail = $null }
        destinationVerification = [ordered]@{ status = 'success'; elapsedMs = 1; detail = $null }
        restoration = [ordered]@{ status = 'success'; elapsedMs = 1; detail = $null }
        restorationVerification = [ordered]@{ status = 'success'; elapsedMs = 1; detail = $null }
    }

    return [pscustomobject]@{
        ExitCode = $ExitCode
        Result = [pscustomobject]@{
            runs = @(
                [pscustomobject]@{
                    phases = $phases
                    primaryOutcome = [ordered]@{ status = if ($ExitCode -eq 0) { 'success' } else { 'failed' }; category = if ($ExitCode -eq 0) { 'success' } else { 'movement-execution-failure' }; message = $null }
                    cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                }
            )
        }
    }
}

Describe 'wow-test schema and policy validation' {
    It 'rejects unknown top-level fields' {
        $json = '{"schemaVersion":1,"requestId":"x","scenario":"character.move-round-trip","runtime":{"server":"ensure-ready","client":"not-required","cleanup":"none"},"target":{"characterGuid":8},"movement":{"offset":{"x":1,"y":0,"z":0,"orientation":0},"positionTolerance":0.05,"orientationTolerance":0.01},"timeouts":{"requestSeconds":5,"readinessSeconds":120,"sessionSeconds":300},"extra":1}'
        { Parse-ScenarioRequest -Json $json } | Should Throw
    }

    It 'rejects token-bearing fields in request payload' {
        $json = '{"schemaVersion":1,"requestId":"x","scenario":"character.move-round-trip","runtime":{"server":"ensure-ready","client":"not-required","cleanup":"none"},"target":{"characterGuid":8},"movement":{"offset":{"x":1,"y":0,"z":0,"orientation":0},"positionTolerance":0.05,"orientationTolerance":0.01},"timeouts":{"requestSeconds":5,"readinessSeconds":120,"sessionSeconds":300},"token":"bad"}'
        { Parse-ScenarioRequest -Json $json } | Should Throw
    }

    It 'rejects invalid runtime policy values' {
        $json = '{"schemaVersion":1,"requestId":"x","scenario":"character.move-round-trip","runtime":{"server":"reboot","client":"not-required","cleanup":"none"},"target":{"characterGuid":8},"movement":{"offset":{"x":1,"y":0,"z":0,"orientation":0},"positionTolerance":0.05,"orientationTolerance":0.01},"timeouts":{"requestSeconds":5,"readinessSeconds":120,"sessionSeconds":300}}'
        { Parse-ScenarioRequest -Json $json } | Should Throw
    }

    It 'applies CLI override precedence over request values' {
        $request = New-ScenarioRequest
        $resolved = Resolve-RuntimePolicy -Request $request -ServerOverride 'reuse-if-running' -ClientOverride 'ensure-running' -CleanupOverride 'started-by-run'

        $resolved.server | Should Be 'reuse-if-running'
        $resolved.client | Should Be 'ensure-running'
        $resolved.cleanup | Should Be 'started-by-run'
    }
}

Describe 'wow-test runtime lifecycle behavior' {
    BeforeEach {
        $script:stopNames = @()
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Invoke-WowTestMoveRoundTrip {
            return New-LegacyRun -ExitCode 0
        }
        Mock Wait-ForReadiness { return $true }
        Mock Wait-ForCharacterOnline { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Invoke-ServerStartScript {}
        Mock Invoke-ClientStartScript {}
        Mock Stop-RequestedProcesses {
            param([string[]]$Names)
            $script:stopNames = $Names
            return $true
        }
    }

    It 'detects absent servers and starts missing on ensure-ready' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'absent' -WorldState 'absent' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        $result.runtime.startedByRun -contains 'bnetserver' | Should Be $true
        $result.runtime.startedByRun -contains 'worldserver' | Should Be $true
        Assert-MockCalled Invoke-ServerStartScript -Times 1 -Exactly
    }

    It 'reuses healthy servers without ownership transfer' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.runtime.startedByRun.Count | Should Be 0
        $result.runtime.reused -contains 'bnetserver' | Should Be $true
        $result.runtime.reused -contains 'worldserver' | Should Be $true
    }

    It 'rejects duplicate worldserver' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'duplicated' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'duplicated worldserver'
    }

    It 'rejects duplicate bnetserver' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'duplicated' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'duplicated bnetserver'
    }

    It 'fails when process exists but readiness is stale' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'unhealthy/stale' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride 'ensure-ready' -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'not ready'
    }

    It 'ensure-running launches absent client and waits bounded session' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        Assert-MockCalled Invoke-ClientStartScript -Times 1 -Exactly
        Assert-MockCalled Wait-ForCharacterOnline -Times 1 -Exactly
    }

    It 'reuse-if-running does not launch a second client' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'reuse-if-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        Assert-MockCalled Invoke-ClientStartScript -Times 0 -Scope It
    }

    It 'server-only policy does not require client presence' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'not-required'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
    }

    It 'started-by-run cleanup stops only owned processes' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'absent' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $request.runtime.cleanup = 'started-by-run'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        @($script:stopNames).Count | Should Be 1
        $script:stopNames[0] | Should Be 'bnetserver'
    }

    It 'all-requested-processes cleanup stops pre-existing requested processes' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }

        $request = New-ScenarioRequest
        $request.runtime.cleanup = 'all-requested-processes'
        $request.runtime.client = 'reuse-if-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        @($script:stopNames).Count | Should Be 3
        $script:stopNames -contains 'bnetserver' | Should Be $true
        $script:stopNames -contains 'worldserver' | Should Be $true
        $script:stopNames -contains 'WoW 10.2.7 - Firestorm' | Should Be $true
    }

    It 'teardown failure remains separate and fails overall' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Stop-RequestedProcesses { return $false }

        $request = New-ScenarioRequest
        $request.runtime.cleanup = 'all-requested-processes'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.phases.runtimeTeardown.status | Should Be 'failed'
    }

    It 'scenario execution precedes teardown when scenario fails' {
        $script:order = @()
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Invoke-WowTestMoveRoundTrip {
            $script:order += @('scenario')
            return New-LegacyRun -ExitCode 30
        }
        Mock Stop-RequestedProcesses {
            param([string[]]$Names)
            $script:order += @('teardown')
            return $true
        }

        $request = New-ScenarioRequest
        $request.runtime.cleanup = 'all-requested-processes'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        ($script:order -join ',') | Should Be 'scenario,teardown'
    }

    It 'result JSON does not serialize token value' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'super-secret-token' })

        (($result | ConvertTo-Json -Depth 14).Contains('super-secret-token')) | Should Be $false
    }
}
