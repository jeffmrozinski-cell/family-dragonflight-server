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

function Write-TempScenarioRequest {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)]$Request
    )

    $path = Join-Path -Path $Directory -ChildPath 'scenario.json'
    ($Request | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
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
        $script:stopPids = @()
        $script:clientMatchesQueue = @()

        function New-ClientProc {
            param([int]$Id)
            return [pscustomobject]@{ Id = $Id; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }
        }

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
        Mock Stop-RequestedProcessIds {
            param([int[]]$ProcessIds)
            $script:stopPids = @($ProcessIds)
            return $true
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Get-ClientProcessMatchesByPath {
            if ($script:clientMatchesQueue.Count -gt 0) {
                $next = @($script:clientMatchesQueue[0])
                if ($script:clientMatchesQueue.Count -gt 1) {
                    $script:clientMatchesQueue = @($script:clientMatchesQueue[1..($script:clientMatchesQueue.Count - 1)])
                }
                else {
                    $script:clientMatchesQueue = @()
                }

                return $next
            }

            return @()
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
        $script:clientMatchesQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9001; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9001; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        Assert-MockCalled Invoke-ClientStartScript -Times 1 -Exactly
        Assert-MockCalled Wait-ForCharacterOnline -Times 1 -Exactly
        $result.runtime.startedByRun -contains 'WoW 10.2.7 - Firestorm' | Should Be $true
    }

    It 'fails with bounded session-timeout when ensure-running never reaches online' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Wait-ForCharacterOnline { return $false }
        $script:clientMatchesQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9101; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9101; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $request.timeouts.sessionSeconds = 3
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'session timeout'
        Assert-MockCalled Invoke-ClientStartScript -Scope It -Times 1 -Exactly
        Assert-MockCalled Wait-ForCharacterOnline -Scope It -Times 1 -Exactly
    }

    It 'reuse-if-running does not launch a second client' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        $script:clientMatchesQueue = @(
            @([pscustomobject]@{ Id = 9201; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )

        $request = New-ScenarioRequest
        $request.runtime.client = 'reuse-if-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        Assert-MockCalled Invoke-ClientStartScript -Times 0 -Scope It
    }

    It 'stale process snapshot cannot trigger another launch' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        $script:clientMatchesQueue = @(
            @([pscustomobject]@{ Id = 9301; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9301; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9301; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        Assert-MockCalled Invoke-ClientStartScript -Times 0 -Scope It
    }

    It 'duplicate clients fail closed' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-ClientProcessMatchesByPath {
            return @(
                [pscustomobject]@{ Id = 9401; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' },
                [pscustomobject]@{ Id = 9402; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }
            )
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'duplicate-client-processes'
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
        ($script:stopNames -contains 'powershell') | Should Be $false
        ($script:stopNames -contains 'pwsh') | Should Be $false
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
        ($script:stopNames -contains 'powershell') | Should Be $false
        ($script:stopNames -contains 'pwsh') | Should Be $false
    }

    It 'started-by-run cleanup stops only owned client pid' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        $script:clientMatchesQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9501; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9501; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'started-by-run'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'PASS'
        @($script:stopPids).Count | Should Be 1
        $script:stopPids[0] | Should Be 9501
        ($script:stopNames -contains 'WoW 10.2.7 - Firestorm') | Should Be $false
    }

    It 'startedByRun ownership remains visible on failure paths' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'absent' -WorldState 'absent' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'offline'; detail = 'offline' } }

        $request = New-ScenarioRequest
        $request.runtime.cleanup = 'none'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.runtime.startedByRun -contains 'bnetserver' | Should Be $true
        $result.runtime.startedByRun -contains 'worldserver' | Should Be $true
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

Describe 'wow-test direct invocation and output contract' {
    It 'accepts --json-file in direct -File invocation and fails with concise runtime error (not parameter binding)' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $scenarioPath = Join-Path -Path $temp -ChildPath 'invalid.json'
        '{}' | Set-Content -LiteralPath $scenarioPath -Encoding UTF8

        $cmdLine = 'powershell -NoProfile -ExecutionPolicy Bypass -File "{0}" run --json-file "{1}" 2>&1' -f $scriptPath, $scenarioPath
        $outputText = (& cmd.exe /c $cmdLine | Out-String)

        $LASTEXITCODE | Should Be 1
        $outputText | Should Match 'wow-test: ERROR'
        $outputText | Should Not Match 'parameter cannot be found'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'returns structured json result and separate operator status metadata from Invoke-WowTestRun' {
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Invoke-MoveRoundTripScenario {
            return [ordered]@{
                schemaVersion = 1
                requestId = 'round-trip-1'
                scenario = 'character.move-round-trip'
                status = 'PASS'
                runtime = [ordered]@{ initial = [ordered]@{}; resolvedPolicy = [ordered]@{}; reused = @(); startedByRun = @(); stoppedByRun = @() }
                phases = [ordered]@{}
                primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                diagnostics = @()
                timingMs = 1
            }
        }

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request (New-ScenarioRequest)

        $run = Invoke-WowTestRun -JsonFile $scenarioPath

        $run.exitCode | Should Be 0
        $run.statusText | Should Match 'wow-test: PASS'
        ($run.resultJson | ConvertFrom-Json).status | Should Be 'PASS'
        ($run.resultJson.Contains('wow-test: PASS')) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}

Describe 'wow-test wait-state contract and status' {
    It 'prompt is emitted before entering wait loop' {
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $script:events = @()
        Mock Write-OperatorStatus {
            param([string]$Message)
            $script:events += @("status:$Message")
        }
        Mock Wait-ForCharacterOnline {
            $script:events += @('wait-entered')
            return $false
        }
        Mock Get-ClientProcessMatchesByPath {
            return @([pscustomobject]@{ Id = 9601; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        }

        $request = New-ScenarioRequest
        $request.requestId = 'wait-order-1'
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $null = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        ($script:events -join '|') | Should Match 'status:Please log in character Test\.\|wait-entered'
    }

    It 'active marker writer records request and process metadata without secrets' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $activePath = Join-Path $temp 'wow-test-active-waiting.json'
        $resultPath = Join-Path $temp 'wow-test-result.json'

        $started = [DateTime]::UtcNow
        $deadline = $started.AddMinutes(5)
        $lastPoll = $started.AddSeconds(2)

        Write-ActiveStatus -RequestId 'wait-marker-1' -CharacterGuid 8 -ProcessId 12345 -StartedUtc $started -DeadlineUtc $deadline -LastPollUtc $lastPoll -State 'waiting-for-character-session' -ActiveStatusPath $activePath -ResultArtifactPath $resultPath

        (Test-Path -LiteralPath $activePath) | Should Be $true
        $marker = Get-Content -LiteralPath $activePath -Raw | ConvertFrom-Json
        $marker.requestId | Should Be 'wait-marker-1'
        [int]$marker.processId | Should Be 12345
        $marker.state | Should Be 'waiting-for-character-session'
        [int64]$marker.characterGuid | Should Be 8
        $marker.resultArtifactPath | Should Be $resultPath
        ((Get-Content -LiteralPath $activePath -Raw).Contains('redacted-token')) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'status does not report waiting when marker pid is stale/dead' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive { return $false }

        $activePath = Get-ActiveStatusPath -RequestId 'stale-1'
        Write-JsonFile -Path $activePath -Payload ([ordered]@{
            requestId = 'stale-1'
            processId = 77777
            state = 'waiting-for-character-session'
            characterGuid = 8
            startedUtc = [DateTime]::UtcNow.ToString('o')
            deadlineUtc = [DateTime]::UtcNow.AddMinutes(5).ToString('o')
            lastPollUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = $null
        }) -Depth 8

        $status = Invoke-WowTestStatus -RequestId 'stale-1'
        $status.status | Should Be 'not-found'
        (Test-Path -LiteralPath $activePath) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'successful login path clears active marker and records result artifact path' {
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Wait-ForCharacterOnline { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Invoke-WowTestMoveRoundTrip { return New-LegacyRun -ExitCode 0 }
        $script:clientQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9701; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9701; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )
        Mock Get-ClientProcessMatchesByPath {
            if ($script:clientQueue.Count -gt 0) {
                $next = @($script:clientQueue[0])
                if ($script:clientQueue.Count -gt 1) {
                    $script:clientQueue = @($script:clientQueue[1..($script:clientQueue.Count - 1)])
                }
                else {
                    $script:clientQueue = @()
                }

                return $next
            }

            return @()
        }

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $req = New-ScenarioRequest
        $req.requestId = 'cleanup-success-1'
        $req.runtime.client = 'ensure-running'
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request $req

        $run = Invoke-WowTestRun -JsonFile $scenarioPath
        $run.exitCode | Should Be 0

        $activePath = Get-ActiveStatusPath -RequestId 'cleanup-success-1'
        (Test-Path -LiteralPath $activePath) | Should Be $false
        (Test-Path -LiteralPath $run.resultArtifactPath) | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'timeout clears marker and returns nonzero' {
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Wait-ForCharacterOnline { return $false }
        Mock Get-ClientProcessMatchesByPath {
            return @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        }

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $req = New-ScenarioRequest
        $req.requestId = 'timeout-clean-1'
        $req.runtime.client = 'ensure-running'
        $req.timeouts.sessionSeconds = 1
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request $req

        $run = Invoke-WowTestRun -JsonFile $scenarioPath
        $run.exitCode | Should Be 1
        $run.result.status | Should Be 'FAIL'

        $activePath = Get-ActiveStatusPath -RequestId 'timeout-clean-1'
        (Test-Path -LiteralPath $activePath) | Should Be $false
        (Test-Path -LiteralPath $run.resultArtifactPath) | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'cancellation-like failure clears marker and writes final result' {
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Wait-ForCharacterOnline { throw 'RUNTIME: wait cancelled.' }
        Mock Get-ClientProcessMatchesByPath {
            return @([pscustomobject]@{ Id = 9901; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        }

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $req = New-ScenarioRequest
        $req.requestId = 'cancel-clean-1'
        $req.runtime.client = 'ensure-running'
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request $req

        $run = Invoke-WowTestRun -JsonFile $scenarioPath
        $run.exitCode | Should Be 1

        $activePath = Get-ActiveStatusPath -RequestId 'cancel-clean-1'
        (Test-Path -LiteralPath $activePath) | Should Be $false
        (Test-Path -LiteralPath $run.resultArtifactPath) | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'status reports waiting-for-login when marker pid is alive' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive { return $true }

        $activePath = Get-ActiveStatusPath -RequestId 'alive-1'
        Write-JsonFile -Path $activePath -Payload ([ordered]@{
            requestId = 'alive-1'
            processId = 24680
            state = 'waiting-for-character-session'
            characterGuid = 8
            startedUtc = [DateTime]::UtcNow.ToString('o')
            deadlineUtc = [DateTime]::UtcNow.AddMinutes(5).ToString('o')
            lastPollUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = (Join-Path $temp 'wow-test-result-alive.json')
        }) -Depth 8

        $status = Invoke-WowTestStatus -RequestId 'alive-1'
        $status.status | Should Be 'waiting-for-login'
        [int]$status.processId | Should Be 24680

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'owned client exit fails without replacement launch' {
        Mock Test-ProcessIdMatchesPath { return $false }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'offline'; detail = 'offline' } }
        Mock Start-Sleep {}

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $activePath = Join-Path $temp 'wow-test-active-owned-exit.json'
        $resultPath = Join-Path $temp 'wow-test-result-owned-exit.json'

        { Wait-ForCharacterOnline -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -SessionSeconds 5 -RequestId 'owned-exit-1' -ProcessId 2222 -ActiveStatusPath $activePath -ResultArtifactPath $resultPath -ActiveRunStartedUtc ([DateTime]::UtcNow) -OwnedClientPid 3333 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' } | Should Throw
    }
}

Describe 'wow-test runtime lock behavior' {
    BeforeEach {
        $script:RuntimeLockTimeoutMilliseconds = 1000
        $script:serverStarts = 0
        $script:clientStarts = 0
        $script:defaultResultsDir = Resolve-AbsolutePath -Path 'tools/testing/results'

        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-WowTestResultsDirectory { return $script:defaultResultsDir }
        Mock Wait-ForReadiness { return $true }
        Mock Wait-ForCharacterOnline { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcesses { return $true }
        Mock Stop-RequestedProcessIds { return $true }
        Mock Invoke-WowTestMoveRoundTrip { return New-LegacyRun -ExitCode 0 }
        Mock Invoke-MoveRoundTripScenario {
            param($Request)
            return [ordered]@{
                schemaVersion = 1
                requestId = $Request.requestId
                scenario = $Request.scenario
                status = 'PASS'
                runtime = [ordered]@{ initial = [ordered]@{}; resolvedPolicy = [ordered]@{}; reused = @(); startedByRun = @(); stoppedByRun = @() }
                phases = [ordered]@{}
                primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                diagnostics = @()
                timingMs = 1
            }
        }
        Mock Invoke-ServerStartScript {
            $script:serverStarts++
        }
        Mock Invoke-ClientStartScript {
            $script:clientStarts++
        }
    }

    AfterEach {
        $script:RuntimeLockTimeoutMilliseconds = 10000
        Remove-Item -LiteralPath (Join-Path $script:defaultResultsDir 'wow-test-runtime-active.json') -Force -ErrorAction SilentlyContinue
    }

    It 'first run acquires lock and writes active metadata' {
        $script:observedActiveRequestId = $null
        $script:observedActiveOwnerPid = 0

        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-ClientProcessMatchesByPath {
            return @()
        }
        Mock Invoke-MoveRoundTripScenario {
            param($Request)
            $activePath = Get-RuntimeActiveRunPath
            if (Test-Path -LiteralPath $activePath) {
                $active = Get-Content -LiteralPath $activePath -Raw | ConvertFrom-Json
                $script:observedActiveRequestId = [string]$active.requestId
                $script:observedActiveOwnerPid = [int]$active.owningPid
            }
            return [ordered]@{
                schemaVersion = 1
                requestId = $Request.requestId
                scenario = $Request.scenario
                status = 'PASS'
                runtime = [ordered]@{ initial = [ordered]@{}; resolvedPolicy = [ordered]@{}; reused = @(); startedByRun = @(); stoppedByRun = @() }
                phases = [ordered]@{}
                primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                diagnostics = @()
                timingMs = 1
            }
        }

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $req = New-ScenarioRequest
        $req.requestId = 'lock-first-run-1'
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request $req

        $run = Invoke-WowTestRun -JsonFile $scenarioPath
        $run.exitCode | Should Be 0
    $script:observedActiveRequestId | Should Be 'lock-first-run-1'
    $script:observedActiveOwnerPid | Should BeGreaterThan 0
        (Test-Path -LiteralPath (Get-RuntimeActiveRunPath)) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'second run returns runtime-lock-unavailable while external owner holds mutex' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $signalPath = Join-Path $temp 'mutex-held.signal'
        $lockName = Get-RuntimeLockName

        $holderScript = @"
`$m = New-Object System.Threading.Mutex(`$false, '$lockName')
`$null = `$m.WaitOne()
Set-Content -LiteralPath '$signalPath' -Value 'held' -Encoding UTF8
Start-Sleep -Seconds 6
`$m.ReleaseMutex()
`$m.Dispose()
"@
        $holderScriptPath = Join-Path $temp 'hold-lock.ps1'
        Set-Content -LiteralPath $holderScriptPath -Value $holderScript -Encoding UTF8
        $holder = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $holderScriptPath) -PassThru

        $ready = $false
        foreach ($i in 1..30) {
            if (Test-Path -LiteralPath $signalPath) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 100
        }
        $ready | Should Be $true

        $req = New-ScenarioRequest
        $req.requestId = 'lock-unavailable-1'
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request $req

        $run = Invoke-WowTestRun -JsonFile $scenarioPath
        $run.exitCode | Should Be 1
        $run.result.primaryOutcome.message | Should Be 'RUNTIME: runtime-lock-unavailable'
        Assert-MockCalled Invoke-MoveRoundTripScenario -Scope It -Times 0

        Wait-Process -Id $holder.Id -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'only one client launch and one server startup occur when second invocation is lock-blocked' {
        Mock Invoke-MoveRoundTripScenario {
            param($Request)
            Invoke-ServerStartScript -StartBnet:$true -StartWorld:$true
            Invoke-ClientStartScript
            return [ordered]@{
                schemaVersion = 1
                requestId = $Request.requestId
                scenario = $Request.scenario
                status = 'PASS'
                runtime = [ordered]@{ initial = [ordered]@{}; resolvedPolicy = [ordered]@{}; reused = @(); startedByRun = @('bnetserver', 'worldserver', 'WoW 10.2.7 - Firestorm'); stoppedByRun = @() }
                phases = [ordered]@{}
                primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null }
                diagnostics = @()
                timingMs = 1
            }
        }

        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $req1 = New-ScenarioRequest
        $req1.requestId = 'lock-single-launch-1'
        $req1.runtime.client = 'ensure-running'
        $scenarioPath1 = Write-TempScenarioRequest -Directory $temp -Request $req1
        $run1 = Invoke-WowTestRun -JsonFile $scenarioPath1
        $run1.exitCode | Should Be 0

        $signalPath = Join-Path $temp 'mutex-held.signal'
        $lockName = Get-RuntimeLockName
        $holderScript = @"
`$m = New-Object System.Threading.Mutex(`$false, '$lockName')
`$null = `$m.WaitOne()
Set-Content -LiteralPath '$signalPath' -Value 'held' -Encoding UTF8
Start-Sleep -Seconds 6
`$m.ReleaseMutex()
`$m.Dispose()
"@
        $holderScriptPath = Join-Path $temp 'hold-lock-2.ps1'
        Set-Content -LiteralPath $holderScriptPath -Value $holderScript -Encoding UTF8
        $holder = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $holderScriptPath) -PassThru

        $ready = $false
        foreach ($i in 1..30) {
            if (Test-Path -LiteralPath $signalPath) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 100
        }
        $ready | Should Be $true

        $req2 = New-ScenarioRequest
        $req2.requestId = 'lock-single-launch-2'
        $req2.runtime.client = 'ensure-running'
        $scenarioPath2 = Join-Path $temp 'scenario-2.json'
        ($req2 | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $scenarioPath2 -Encoding UTF8

        $run2 = Invoke-WowTestRun -JsonFile $scenarioPath2
        $run2.exitCode | Should Be 1
        $run2.result.primaryOutcome.message | Should Be 'RUNTIME: runtime-lock-unavailable'

        $script:serverStarts | Should Be 1
        $script:clientStarts | Should Be 1

        Wait-Process -Id $holder.Id -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'lock releases after success exception and timeout outcomes' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $req = New-ScenarioRequest
        $req.requestId = 'lock-release-success-1'
        $scenarioPath = Write-TempScenarioRequest -Directory $temp -Request $req

        Mock Invoke-MoveRoundTripScenario {
            return [ordered]@{
                schemaVersion = 1; requestId = 'lock-release-success-1'; scenario = 'character.move-round-trip'; status = 'PASS';
                runtime = [ordered]@{ initial = [ordered]@{}; resolvedPolicy = [ordered]@{}; reused = @(); startedByRun = @(); stoppedByRun = @() };
                phases = [ordered]@{};
                primaryOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null };
                cleanupOutcome = [ordered]@{ status = 'success'; category = 'success'; message = $null };
                diagnostics = @(); timingMs = 1
            }
        }
        $run = Invoke-WowTestRun -JsonFile $scenarioPath
        $run.exitCode | Should Be 0
        $h1 = Acquire-RuntimeLock -TimeoutMilliseconds 200
        Release-RuntimeLock -LockHandle $h1

        Mock Invoke-MoveRoundTripScenario {
            throw 'forced-exception-path'
        }
        { Invoke-WowTestRun -JsonFile $scenarioPath } | Should Throw
        $h2 = Acquire-RuntimeLock -TimeoutMilliseconds 200
        Release-RuntimeLock -LockHandle $h2

        Mock Invoke-MoveRoundTripScenario {
            return [ordered]@{
                schemaVersion = 1; requestId = 'lock-release-success-1'; scenario = 'character.move-round-trip'; status = 'FAIL';
                runtime = [ordered]@{ initial = [ordered]@{}; resolvedPolicy = [ordered]@{}; reused = @(); startedByRun = @(); stoppedByRun = @() };
                phases = [ordered]@{};
                primaryOutcome = [ordered]@{ status = 'failed'; category = 'infrastructure-failure'; message = 'RUNTIME: session timeout waiting for character to become online.' };
                cleanupOutcome = [ordered]@{ status = 'not-run'; category = $null; message = $null };
                diagnostics = @(); timingMs = 1
            }
        }
        $runTimeout = Invoke-WowTestRun -JsonFile $scenarioPath
        $runTimeout.exitCode | Should Be 1
        $h3 = Acquire-RuntimeLock -TimeoutMilliseconds 200
        Release-RuntimeLock -LockHandle $h3

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'abandoned lock is recoverable and reported by lock acquisition' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $signalPath = Join-Path $temp 'abandon-held.signal'
        $lockName = Get-RuntimeLockName

        $abandonScript = @"
`$m = New-Object System.Threading.Mutex(`$false, '$lockName')
`$null = `$m.WaitOne()
Set-Content -LiteralPath '$signalPath' -Value 'held' -Encoding UTF8
    Start-Sleep -Seconds 30
"@
        $abandonPath = Join-Path $temp 'abandon-lock.ps1'
        Set-Content -LiteralPath $abandonPath -Value $abandonScript -Encoding UTF8
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $abandonPath) -PassThru

        $ready = $false
        foreach ($i in 1..20) {
            if (Test-Path -LiteralPath $signalPath) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 100
        }
        $ready | Should Be $true
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        Wait-Process -Id $proc.Id -ErrorAction SilentlyContinue

        $lock = Acquire-RuntimeLock -TimeoutMilliseconds 1000
        $lock.abandoned | Should Be $true
        Release-RuntimeLock -LockHandle $lock

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'cross-process lock excludes parallel owner in separate PowerShell process' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $lockName = Get-RuntimeLockName
        $signalPath = Join-Path $temp 'holder-ready.signal'
        $resultPath = Join-Path $temp 'contender-result.txt'

        $holderScript = @"
`$m = New-Object System.Threading.Mutex(`$false, '$lockName')
`$null = `$m.WaitOne()
Set-Content -LiteralPath '$signalPath' -Value 'ready' -Encoding UTF8
Start-Sleep -Seconds 5
`$m.ReleaseMutex()
`$m.Dispose()
"@
        $holderPath = Join-Path $temp 'holder.ps1'
        Set-Content -LiteralPath $holderPath -Value $holderScript -Encoding UTF8
        $holder = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $holderPath) -PassThru

        foreach ($i in 1..30) {
            if (Test-Path -LiteralPath $signalPath) {
                break
            }
            Start-Sleep -Milliseconds 100
        }
        (Test-Path -LiteralPath $signalPath) | Should Be $true

        $contenderScript = @"
`$m = New-Object System.Threading.Mutex(`$false, '$lockName')
try {
    `$ok = `$m.WaitOne(200)
    if (`$ok) {
        Set-Content -LiteralPath '$resultPath' -Value 'acquired' -Encoding UTF8
        `$m.ReleaseMutex()
    }
    else {
        Set-Content -LiteralPath '$resultPath' -Value 'unavailable' -Encoding UTF8
    }
}
finally {
    `$m.Dispose()
}
"@
        $contenderPath = Join-Path $temp 'contender.ps1'
        Set-Content -LiteralPath $contenderPath -Value $contenderScript -Encoding UTF8
        $null = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $contenderPath) -PassThru -Wait

        $resultText = Get-Content -LiteralPath $resultPath -Raw
        $resultText.Trim() | Should Be 'unavailable'

        Wait-Process -Id $holder.Id -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'status does not claim dead runtime active owner pid as active' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive { return $false }

        $runtimeActivePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimeActivePath -Payload ([ordered]@{
            requestId = 'dead-runtime-owner-1'
            owningPid = 55555
            state = 'runtime-preparation'
            startedUtc = [DateTime]::UtcNow.ToString('o')
            lastUpdatedUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = (Join-Path $temp 'wow-test-result-dead-owner.json')
            lockName = 'Local\\wow-test-runtime-test'
            recoveredAbandonedMutex = $false
        }) -Depth 8

        $status = Invoke-WowTestStatus -RequestId 'dead-runtime-owner-1'
        $status.status | Should Be 'not-found'
        (Test-Path -LiteralPath $runtimeActivePath) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'active-run metadata never contains secret token material' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        Write-RuntimeActiveRun -RequestId 'secret-check-1' -OwningPid 1234 -State 'runtime-detection' -StartedUtc ([DateTime]::UtcNow) -ResultArtifactPath (Join-Path $temp 'result.json') -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $text = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw
        $text.Contains('super-secret-token') | Should Be $false
        $text.Contains('token') | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}
