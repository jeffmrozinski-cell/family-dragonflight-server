Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Enter-WowTestSuiteTestMode {
    $state = [ordered]@{
        existed = Test-Path Env:\WOW_TEST_TEST_MODE
        value = $env:WOW_TEST_TEST_MODE
    }

    $env:WOW_TEST_TEST_MODE = '1'
    return $state
}

function Exit-WowTestSuiteTestMode {
    param([Parameter(Mandatory = $true)]$State)

    if ($State.existed) {
        $env:WOW_TEST_TEST_MODE = [string]$State.value
    }
    else {
        Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
    }
}

$scriptPath = Join-Path -Path $PSScriptRoot -ChildPath 'wow-test.ps1'
$wrapperPath = Join-Path -Path $PSScriptRoot -ChildPath 'wow-test-live-wrapper.ps1'
$env:WOW_TEST_DOT_SOURCE = '1'
$script:WowTestModeSuiteState = Enter-WowTestSuiteTestMode
. $scriptPath
Remove-Item Env:\WOW_TEST_DOT_SOURCE -ErrorAction SilentlyContinue
. $wrapperPath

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
            loginPolicy = 'manual'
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

function New-FakeRuntimeAdapter {
    param(
        [scriptblock]$StartServer = { param([bool]$StartBnet, [bool]$StartWorld) },
        [scriptblock]$StartClient = {}
    )

    return [ordered]@{
        startServer = $StartServer
        startClient = $StartClient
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
        $resolved = Resolve-RuntimePolicy -Request $request -ServerOverride 'reuse-if-running' -ClientOverride 'ensure-running' -CleanupOverride 'started-by-run' -LoginOverride 'keyboard-local'

        $resolved.server | Should Be 'reuse-if-running'
        $resolved.client | Should Be 'ensure-running'
        $resolved.cleanup | Should Be 'started-by-run'
        $resolved.login | Should Be 'keyboard-local'
    }

    It 'defaults login policy to manual when omitted from runtime payload' {
        $json = '{"schemaVersion":1,"requestId":"x","scenario":"character.move-round-trip","runtime":{"server":"ensure-ready","client":"not-required","cleanup":"none"},"target":{"characterGuid":8},"movement":{"offset":{"x":1,"y":0,"z":0,"orientation":0},"positionTolerance":0.05,"orientationTolerance":0.01},"timeouts":{"requestSeconds":5,"readinessSeconds":120,"sessionSeconds":300}}'

        $parsed = Parse-ScenarioRequest -Json $json

        $parsed.runtime.loginPolicy | Should Be 'manual'
    }
}

Describe 'wow-test keyboard-local config handling' {
    It 'fails when local keyboard config is missing' {
        { Read-KeyboardLocalConfig -Path 'tools/testing/does-not-exist.keyboard.local.json' } | Should Throw
    }

    It 'fails when keyboard-local password is missing without echoing secrets' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
        @'
{
  "accountNameExpected": "Test",
  "password": "",
  "characterGuid": 8,
  "characterName": "Test",
  "loginSubmitDelayMilliseconds": 500,
  "characterSelectDelaySeconds": 10,
  "sessionTimeoutSeconds": 60,
  "automationEnabled": true
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

        $message = $null
        try {
            Read-KeyboardLocalConfig -Path $temp | Out-Null
        }
        catch {
            $message = $_.Exception.Message
        }

        $message | Should Match 'password is required'
        $message | Should Not Match 'testpass|password\s*:'
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }

    It 'returns only non-secret fields from keyboard-local config' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
        @'
{
  "accountNameExpected": "Test",
  "password": "testpass",
  "characterGuid": 8,
  "characterName": "Test",
  "loginSubmitDelayMilliseconds": 500,
  "characterSelectDelaySeconds": 10,
  "sessionTimeoutSeconds": 60,
  "automationEnabled": true
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

        $config = Read-KeyboardLocalConfig -Path $temp

        ($config.PSObject.Properties.Name -contains 'password') | Should Be $false
        $script:KeyboardLocalPassword | Should Be 'testpass'
        Clear-KeyboardLocalPassword
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }

        It 'accepts boolean true for automationEnabled' {
                $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": true
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

                $config = Read-KeyboardLocalConfig -Path $temp

                $config.automationEnabled | Should Be $true
                Clear-KeyboardLocalPassword
                Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }

        It 'accepts boolean false for automationEnabled' {
                $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": false
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

                $config = Read-KeyboardLocalConfig -Path $temp

                $config.automationEnabled | Should Be $false
                Clear-KeyboardLocalPassword
                Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }

        It 'rejects string false for automationEnabled' {
                $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": "false"
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

                { Read-KeyboardLocalConfig -Path $temp } | Should Throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
                Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }

        It 'rejects string true for automationEnabled' {
                $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": "true"
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

                { Read-KeyboardLocalConfig -Path $temp } | Should Throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
                Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }

        It 'rejects numeric values for automationEnabled' {
                $tempZero = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": 0
}
'@ | Set-Content -LiteralPath $tempZero -Encoding UTF8

                { Read-KeyboardLocalConfig -Path $tempZero } | Should Throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
                Remove-Item -LiteralPath $tempZero -Force -ErrorAction SilentlyContinue

                $tempOne = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": 1
}
'@ | Set-Content -LiteralPath $tempOne -Encoding UTF8

                { Read-KeyboardLocalConfig -Path $tempOne } | Should Throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
                Remove-Item -LiteralPath $tempOne -Force -ErrorAction SilentlyContinue
        }

        It 'rejects null for automationEnabled' {
                $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": null
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

                { Read-KeyboardLocalConfig -Path $temp } | Should Throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
                Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }

        It 'malformed automationEnabled type cannot reach keyboard submission' {
                $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N') + '.json')
                @'
{
    "accountNameExpected": "Test",
    "password": "testpass",
    "characterGuid": 8,
    "characterName": "Test",
    "loginSubmitDelayMilliseconds": 500,
    "characterSelectDelaySeconds": 10,
    "sessionTimeoutSeconds": 60,
    "automationEnabled": "false"
}
'@ | Set-Content -LiteralPath $temp -Encoding UTF8

                Mock Invoke-KeyboardTransport {}

                { Read-KeyboardLocalConfig -Path $temp } | Should Throw 'CONFIG: keyboard-local automationEnabled must be a JSON boolean true or false.'
                Assert-MockCalled Invoke-KeyboardTransport -Times 0 -Exactly -Scope It
                Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }
}

Describe 'wow-test test-safety barrier' {
    It 'fails with TEST-SAFETY when a real client launch path is used in test mode without a fake adapter' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-ClientProcessMatchesByPath { return @() }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'TEST-SAFETY: real process launch forbidden'
    }

    It 'dot-sourcing wow-test.ps1 in a fresh PowerShell process does not launch Firestorm' {
        $before = @(Get-Process -Name 'WoW 10.2.7 - Firestorm' -ErrorAction SilentlyContinue).Count
        $cmd = '$env:WOW_TEST_DOT_SOURCE="1"; $env:WOW_TEST_TEST_MODE="1"; . "{0}"; Remove-Item Env:\WOW_TEST_DOT_SOURCE -ErrorAction SilentlyContinue; Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue' -f $scriptPath
        $null = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd) -PassThru -Wait
        $after = @(Get-Process -Name 'WoW 10.2.7 - Firestorm' -ErrorAction SilentlyContinue).Count

        $after | Should Be $before
    }
}

Describe 'wow-test smoke real-launch guard' {
    It 'blocks real client launch in test mode' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-ClientProcessMatchesByPath { return @() }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'TEST-SAFETY: real process launch forbidden'
    }
}

Describe 'wow-test smoke dot-source import' {
    It 'does not change Firestorm process count' {
        $before = @(Get-Process -Name 'WoW 10.2.7 - Firestorm' -ErrorAction SilentlyContinue).Count
        $cmd = '$env:WOW_TEST_DOT_SOURCE="1"; $env:WOW_TEST_TEST_MODE="1"; . "{0}"; Remove-Item Env:\WOW_TEST_DOT_SOURCE -ErrorAction SilentlyContinue; Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue' -f $scriptPath
        $null = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd) -PassThru -Wait
        $after = @(Get-Process -Name 'WoW 10.2.7 - Firestorm' -ErrorAction SilentlyContinue).Count

        $after | Should Be $before
    }
}

Describe 'wow-test smoke manual ensure-running fake adapter' {
    It 'uses a fake adapter without changing Firestorm process count' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Wait-ForCharacterOnline { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Invoke-WowTestMoveRoundTrip { return New-LegacyRun -ExitCode 0 }
        Mock Get-ClientProcessMatchesByPath {
            return @([pscustomobject]@{ Id = 9701; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'PASS'
    }
}

Describe 'wow-test smoke keyboard-local timeout fake adapter' {
    It 'fails closed without changing Firestorm process count' {
        $calls = 0
        $script:kltQueue = @()
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Get-ClientProcessMatchesByPath {
            if ($script:kltQueue.Count -eq 0) {
                $script:kltQueue = @(
                    @(),
                    @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
                    @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
                )
            }

            $next = @($script:kltQueue[0])
            if ($script:kltQueue.Count -gt 1) {
                $script:kltQueue = @($script:kltQueue[1..($script:kltQueue.Count - 1)])
            }
            else {
                $script:kltQueue = @()
            }

            return $next
        }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Read-KeyboardLocalConfig {
            $script:KeyboardLocalPassword = 'redacted-password'
            return [ordered]@{ accountNameExpected = 'Test'; characterGuid = 8; characterName = 'Test'; loginSubmitDelayMilliseconds = 1; characterSelectDelaySeconds = 1; sessionTimeoutSeconds = 5; automationEnabled = $true; configPath = 'ignored' }
        }
        Mock Invoke-KeyboardLocalLogin { return $false }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'started-by-run'
        $request.runtime.loginPolicy = 'keyboard-local'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'keyboard-local'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Be 'RUNTIME: unattended-login-failed.'
    }
}

Describe 'wow-test runtime lifecycle behavior' {
    BeforeEach {
        $script:stopNames = @()
        $script:stopPids = @()
        $script:clientMatchesQueue = @()
        $script:serverLaunches = @()
        $script:clientLaunchCount = 0
        $script:TestRuntimeAdapter = New-FakeRuntimeAdapter -StartServer {
            param([bool]$StartBnet, [bool]$StartWorld)
            $script:serverLaunches += @([ordered]@{ startBnet = $StartBnet; startWorld = $StartWorld })
        } -StartClient {
            $script:clientLaunchCount++
        }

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'PASS'
        $result.runtime.startedByRun -contains 'bnetserver' | Should Be $true
        $result.runtime.startedByRun -contains 'worldserver' | Should Be $true
        @($script:serverLaunches).Count | Should Be 1
    }

    It 'reuses healthy servers without ownership transfer' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'duplicated worldserver'
    }

    It 'rejects duplicate bnetserver' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'duplicated' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'duplicated bnetserver'
    }

    It 'fails when process exists but readiness is stale' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'unhealthy/stale' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride 'ensure-ready' -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'PASS'
        $script:clientLaunchCount | Should Be 1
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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'session timeout'
        $script:clientLaunchCount | Should Be 1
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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'PASS'
        $script:clientLaunchCount | Should Be 0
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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'PASS'
        $script:clientLaunchCount | Should Be 0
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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'duplicate-client-processes'
        $script:clientLaunchCount | Should Be 0
    }

    It 'server-only policy does not require client presence' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'not-required'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        $result.runtime.startedByRun -contains 'bnetserver' | Should Be $true
        $result.runtime.startedByRun -contains 'worldserver' | Should Be $true
    }

    It 'precondition failure marks failing phase and leaves no running phase entries' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        $script:clientMatchesQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9511; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9511; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )
        Mock Read-KeyboardLocalConfig {
            $script:KeyboardLocalPassword = 'redacted-password'
            return [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test'; loginSubmitDelayMilliseconds = 1; characterSelectDelaySeconds = 1; sessionTimeoutSeconds = 5; automationEnabled = $true; configPath = 'ignored' }
        }
        Mock Invoke-KeyboardLocalLogin {
            throw 'PRECONDITION: last-played-character-mismatch'
        }

        $request = New-ScenarioRequest
        $request.requestId = 'keyboard-precondition-phase-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'started-by-run'
        $request.runtime.loginPolicy = 'keyboard-local'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'keyboard-local'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Be 'PRECONDITION: last-played-character-mismatch'
        $result.phases.loginPreparation.status | Should Be 'success'
        $result.phases.credentialSubmission.status | Should Be 'failed'
        $result.phases.characterEntrySubmission.status | Should Be 'not-started'
        $result.phases.sessionVerification.status | Should Be 'not-started'
        $result.cleanupOutcome.status | Should Be 'not-run'
        $result.phases.runtimeTeardown.status | Should Be 'success'
        @($result.phases.GetEnumerator() | Where-Object { $_.Value.status -eq 'running' }).Count | Should Be 0
        @($script:stopPids).Count | Should Be 1
        $script:stopPids[0] | Should Be 9511
    }

    It 'teardown failure remains separate and fails overall' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Stop-RequestedProcesses { return $false }

        $request = New-ScenarioRequest
        $request.runtime.cleanup = 'all-requested-processes'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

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
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'FAIL'
        ($script:order -join ',') | Should Be 'scenario,teardown'
    }

    It 'result JSON does not serialize token value' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'super-secret-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        (($result | ConvertTo-Json -Depth 14).Contains('super-secret-token')) | Should Be $false
    }
}

Describe 'wow-test keyboard-local flow' {
    BeforeEach {
        $script:sentKeys = @()
        Mock Get-KeyboardLocalCharacterSafety {
            return [ordered]@{
                accountNameExpected = 'Test'
                characterGuid = 8
                characterName = 'Test'
                selectionPolicy = 'authoritative-last-played-current-subregion'
                subregion = [ordered]@{ region = 2; battlegroup = 1; realmId = 1 }
            }
        }
        Mock Get-ProcessMainWindowHandle { return [IntPtr]1234 }
        Mock Set-ClientWindowForeground {}
        Mock Get-ForegroundWindowProcessId { return 9001 }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'offline'; detail = 'character-session-unavailable' } }
        Mock Wait-ForCharacterOnline { return $true }
        Mock Invoke-KeyboardTransport {
            param([string]$Payload)
            $script:sentKeys += @($Payload)
        }
        $script:KeyboardLocalPassword = 'redacted-password'
    }

    It 'submits password once and final enter once' {
        $request = New-ScenarioRequest
        $config = [ordered]@{
            accountNameExpected = 'Test'
            characterGuid = 8
            characterName = 'Test'
            loginSubmitDelayMilliseconds = 1
            characterSelectDelaySeconds = 1
            sessionTimeoutSeconds = 5
            automationEnabled = $true
        }

        $loginResult = Invoke-KeyboardLocalLogin -KeyboardConfig $config -Request $request -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -OwnedClientPid 9001 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' -ProcessId 4000 -RequestId 'keyboard-1' -ActiveStatusPath (Join-Path $env:TEMP 'keyboard-1-active.json') -ResultArtifactPath (Join-Path $env:TEMP 'keyboard-1-result.json') -ActiveRunStartedUtc ([DateTime]::UtcNow)

        $loginResult.onlineReady | Should Be $true
        $loginResult.passwordSubmissionCount | Should Be 1
        $loginResult.loginEnterCount | Should Be 1
        $loginResult.characterEnterCount | Should Be 1
        @($script:sentKeys).Count | Should Be 3
        $script:sentKeys[1] | Should Be '{ENTER}'
        $script:sentKeys[2] | Should Be '{ENTER}'
        $script:KeyboardLocalPassword | Should Be $null
    }

    It 'sends no keyboard input when last-played precondition is unavailable' {
        Mock Get-KeyboardLocalCharacterSafety {
            throw 'PRECONDITION: last-played-character-unavailable'
        }

        $request = New-ScenarioRequest
        $config = [ordered]@{
            accountNameExpected = 'test@test.com'
            characterGuid = 8
            characterName = 'Test'
            loginSubmitDelayMilliseconds = 1
            characterSelectDelaySeconds = 1
            sessionTimeoutSeconds = 5
            automationEnabled = $true
        }

        $message = $null
        try {
            Invoke-KeyboardLocalLogin -KeyboardConfig $config -Request $request -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -OwnedClientPid 9001 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' -ProcessId 4000 -RequestId 'keyboard-pre-1' -ActiveStatusPath (Join-Path $env:TEMP 'keyboard-pre-1-active.json') -ResultArtifactPath (Join-Path $env:TEMP 'keyboard-pre-1-result.json') -ActiveRunStartedUtc ([DateTime]::UtcNow) | Out-Null
        }
        catch {
            $message = $_.Exception.Message
        }

        $message | Should Be 'PRECONDITION: last-played-character-unavailable'
        @($script:sentKeys).Count | Should Be 0
        Assert-MockCalled Wait-ForCharacterOnline -Times 0 -Exactly -Scope It
    }

    It 'sends no keyboard input when last-played precondition mismatches and errors remain secret-safe' {
        Mock Get-KeyboardLocalCharacterSafety {
            throw 'PRECONDITION: last-played-character-mismatch'
        }

        $request = New-ScenarioRequest
        $config = [ordered]@{
            accountNameExpected = 'test@test.com'
            characterGuid = 8
            characterName = 'Test'
            loginSubmitDelayMilliseconds = 1
            characterSelectDelaySeconds = 1
            sessionTimeoutSeconds = 5
            automationEnabled = $true
        }

        $script:KeyboardLocalPassword = 'super-secret-password'
        $message = $null
        try {
            Invoke-KeyboardLocalLogin -KeyboardConfig $config -Request $request -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -OwnedClientPid 9001 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' -ProcessId 4000 -RequestId 'keyboard-pre-2' -ActiveStatusPath (Join-Path $env:TEMP 'keyboard-pre-2-active.json') -ResultArtifactPath (Join-Path $env:TEMP 'keyboard-pre-2-result.json') -ActiveRunStartedUtc ([DateTime]::UtcNow) | Out-Null
        }
        catch {
            $message = $_.Exception.Message
        }

        $message | Should Be 'PRECONDITION: last-played-character-mismatch'
        $message | Should Not Match 'super-secret-password|password\s*:'
        @($script:sentKeys).Count | Should Be 0
        Assert-MockCalled Wait-ForCharacterOnline -Times 0 -Exactly -Scope It
    }

    It 'sends no keyboard input when last-played precondition is inconsistent' {
        Mock Get-KeyboardLocalCharacterSafety {
            throw 'PRECONDITION: last-played-character-inconsistent'
        }

        $request = New-ScenarioRequest
        $config = [ordered]@{
            accountNameExpected = 'test@test.com'
            characterGuid = 8
            characterName = 'Test'
            loginSubmitDelayMilliseconds = 1
            characterSelectDelaySeconds = 1
            sessionTimeoutSeconds = 5
            automationEnabled = $true
        }

        { Invoke-KeyboardLocalLogin -KeyboardConfig $config -Request $request -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -OwnedClientPid 9001 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' -ProcessId 4000 -RequestId 'keyboard-pre-3' -ActiveStatusPath (Join-Path $env:TEMP 'keyboard-pre-3-active.json') -ResultArtifactPath (Join-Path $env:TEMP 'keyboard-pre-3-result.json') -ActiveRunStartedUtc ([DateTime]::UtcNow) } | Should Throw
        @($script:sentKeys).Count | Should Be 0
        Assert-MockCalled Wait-ForCharacterOnline -Times 0 -Exactly -Scope It
    }

    It 'sends no final enter when owned-window targeting fails before credential submission' {
        Mock Set-ClientWindowForeground {
            throw 'RUNTIME: foreground verification failed before credential submission.'
        }

        $request = New-ScenarioRequest
        $config = [ordered]@{
            accountNameExpected = 'Test'
            characterGuid = 8
            characterName = 'Test'
            loginSubmitDelayMilliseconds = 1
            characterSelectDelaySeconds = 1
            sessionTimeoutSeconds = 5
            automationEnabled = $true
        }

        { Invoke-KeyboardLocalLogin -KeyboardConfig $config -Request $request -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -OwnedClientPid 9001 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' -ProcessId 4000 -RequestId 'keyboard-2' -ActiveStatusPath (Join-Path $env:TEMP 'keyboard-2-active.json') -ResultArtifactPath (Join-Path $env:TEMP 'keyboard-2-result.json') -ActiveRunStartedUtc ([DateTime]::UtcNow) } | Should Throw
        @($script:sentKeys).Count | Should Be 0
        Assert-MockCalled Wait-ForCharacterOnline -Times 0 -Exactly -Scope It
    }

    It 'fails closed when keyboard-local automation is disabled' {
        $request = New-ScenarioRequest
        $config = [ordered]@{
            accountNameExpected = 'Test'
            characterGuid = 8
            characterName = 'Test'
            loginSubmitDelayMilliseconds = 1
            characterSelectDelaySeconds = 1
            sessionTimeoutSeconds = 5
            automationEnabled = $false
        }

        { Invoke-KeyboardLocalLogin -KeyboardConfig $config -Request $request -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -OwnedClientPid 9001 -OwnedClientPath 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' -ProcessId 4000 -RequestId 'keyboard-3' -ActiveStatusPath (Join-Path $env:TEMP 'keyboard-3-active.json') -ResultArtifactPath (Join-Path $env:TEMP 'keyboard-3-result.json') -ActiveRunStartedUtc ([DateTime]::UtcNow) } | Should Throw
    }

    It 'manual login policy remains available without keyboard-local config' {
        $calls = 0
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Wait-ForCharacterOnline { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Invoke-WowTestMoveRoundTrip { return New-LegacyRun -ExitCode 0 }
        Mock Get-ClientProcessMatchesByPath {
            return @([pscustomobject]@{ Id = 9701; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        }
        Mock Read-KeyboardLocalConfig { throw 'should not be called' }

        $request = New-ScenarioRequest
        $request.requestId = 'manual-remains-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.loginPolicy = 'manual'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'PASS'
        Assert-MockCalled Read-KeyboardLocalConfig -Times 0 -Exactly
        Assert-MockCalled Wait-ForCharacterOnline -Times 1 -Exactly -Scope It
    }

    It 'keyboard-local requires client ownership by current invocation' {
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Get-ClientProcessMatchesByPath {
            return @([pscustomobject]@{ Id = 9701; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        }

        $request = New-ScenarioRequest
        $request.requestId = 'keyboard-owned-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.loginPolicy = 'keyboard-local'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'keyboard-local'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'keyboard-local requires the client to be launched by the current invocation'
    }

    It 'keyboard-local timeout reports unattended-login-failed and excludes password from result' {
        $calls = 0
        $script:kltQueue = @()
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Get-ClientProcessMatchesByPath {
            if ($script:kltQueue.Count -eq 0) {
                $script:kltQueue = @(
                    @(),
                    @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
                    @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
                )
            }

            $next = @($script:kltQueue[0])
            if ($script:kltQueue.Count -gt 1) {
                $script:kltQueue = @($script:kltQueue[1..($script:kltQueue.Count - 1)])
            }
            else {
                $script:kltQueue = @()
            }

            return $next
        }
        Mock Read-KeyboardLocalConfig {
            $script:KeyboardLocalPassword = 'redacted-password'
            return [ordered]@{ accountNameExpected = 'Test'; characterGuid = 8; characterName = 'Test'; loginSubmitDelayMilliseconds = 1; characterSelectDelaySeconds = 1; sessionTimeoutSeconds = 5; automationEnabled = $true; configPath = 'ignored' }
        }
        Mock Invoke-KeyboardLocalLogin { return $false }

        $request = New-ScenarioRequest
        $request.requestId = 'keyboard-timeout-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'started-by-run'
        $request.runtime.loginPolicy = 'keyboard-local'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'keyboard-local'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Be 'RUNTIME: unattended-login-failed.'
        (($result | ConvertTo-Json -Depth 14).Contains('redacted-password')) | Should Be $false
    }
}

Describe 'wow-test keyboard-local authoritative last-played safety' {
    BeforeEach {
        Mock Get-CanonicalClientPath { return 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }
        Mock Get-WtfSettingValue {
            param([string]$Path, [string]$SettingName)

            if ($SettingName -eq 'accountName') {
                return 'test@test.com'
            }

            if ($SettingName -eq 'accountList') {
                return '!WoW1|'
            }

            return $null
        }
        Mock Get-KeyboardLocalDatabaseContext {
            return [ordered]@{
                mysqlExecutable = 'mysql.exe'
                loginDatabase = [ordered]@{ database = 'acore_auth' }
                characterDatabase = [ordered]@{ database = 'acore_characters' }
            }
        }
        $script:dbQueryQueue = @()
        $script:seenQueries = @()
        Mock Invoke-KeyboardLocalMySqlQuery {
            param($DatabaseContext, [string]$Query)

            $script:seenQueries += @($Query)

            if ($script:dbQueryQueue.Count -eq 0) {
                return @()
            }

            $next = @($script:dbQueryQueue[0])
            if ($script:dbQueryQueue.Count -gt 1) {
                $script:dbQueryQueue = @($script:dbQueryQueue[1..($script:dbQueryQueue.Count - 1)])
            }
            else {
                $script:dbQueryQueue = @()
            }

            return $next
        }
    }

    It 'passes for multi-character account when current-subregion authoritative last-played matches target' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @("2`t1`t1`tTest`t8`t1785460432")
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        $safety = Get-KeyboardLocalCharacterSafety -KeyboardConfig $config

        $safety.selectionPolicy | Should Be 'authoritative-last-played-current-subregion'
        $safety.characterGuid | Should Be 8
        $safety.characterName | Should Be 'Test'
        $safety.subregion.region | Should Be 2
        $safety.subregion.battlegroup | Should Be 1
        $safety.subregion.realmId | Should Be 1
    }

    It 'fails when current-subregion last-played GUID mismatches target' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @("2`t1`t1`tDad`t7`t1785460432")
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        { Get-KeyboardLocalCharacterSafety -KeyboardConfig $config } | Should Throw 'PRECONDITION: last-played-character-mismatch'
    }

    It 'fails when current-subregion last-played name mismatches target' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @("2`t1`t1`tTEST`t8`t1785460432")
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        { Get-KeyboardLocalCharacterSafety -KeyboardConfig $config } | Should Throw 'PRECONDITION: last-played-character-mismatch'
    }

    It 'fails when current-subregion last-played row is missing' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @()
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        { Get-KeyboardLocalCharacterSafety -KeyboardConfig $config } | Should Throw 'PRECONDITION: last-played-character-unavailable'
    }

    It 'does not satisfy check with stale matching row in another subregion' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @()
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        { Get-KeyboardLocalCharacterSafety -KeyboardConfig $config } | Should Throw 'PRECONDITION: last-played-character-unavailable'
        $script:seenQueries[$script:seenQueries.Count - 1] | Should Match 'lpc\.region\s*=\s*2'
        $script:seenQueries[$script:seenQueries.Count - 1] | Should Match 'lpc\.battlegroup\s*=\s*1'
        $script:seenQueries[$script:seenQueries.Count - 1] | Should Match 'lpc\.realmId\s*=\s*1'
    }

    It 'fails closed when current-subregion last-played rows are ambiguous' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @(
                "2`t1`t1`tTest`t8`t1785460432",
                "2`t1`t1`tTest`t8`t1785460400"
            )
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        { Get-KeyboardLocalCharacterSafety -KeyboardConfig $config } | Should Throw 'PRECONDITION: last-played-character-inconsistent'
    }

    It 'still passes for single-character account when authoritative last-played matches' {
        $script:dbQueryQueue = @(
            @("1`t1"),
            @("8`tTest`t1"),
            @("2`t1`t1"),
            @("2`t1`t1`tTest`t8`t1785460432")
        )

        $config = [ordered]@{ accountNameExpected = 'test@test.com'; characterGuid = 8; characterName = 'Test' }
        $safety = Get-KeyboardLocalCharacterSafety -KeyboardConfig $config

        $safety.characterGuid | Should Be 8
        $safety.characterName | Should Be 'Test'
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

        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)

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
        $null = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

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

        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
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

        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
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

        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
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

        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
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

        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
        $run.exitCode | Should Be 1
        $run.result.primaryOutcome.message | Should Be 'RUNTIME: runtime-lock-unavailable'
        Assert-MockCalled Invoke-MoveRoundTripScenario -Scope It -Times 0

        Wait-Process -Id $holder.Id -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'only one client launch and one server startup occur when second invocation is lock-blocked' {
        Mock Invoke-MoveRoundTripScenario {
            param($Request)
            $script:serverStarts++
            $script:clientStarts++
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
        $run1 = Invoke-WowTestRun -JsonFile $scenarioPath1 -RuntimeAdapter (New-FakeRuntimeAdapter)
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

        $run2 = Invoke-WowTestRun -JsonFile $scenarioPath2 -RuntimeAdapter (New-FakeRuntimeAdapter)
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
        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
        $run.exitCode | Should Be 0
        $h1 = Acquire-RuntimeLock -TimeoutMilliseconds 200
        Release-RuntimeLock -LockHandle $h1

        Mock Invoke-MoveRoundTripScenario {
            throw 'forced-exception-path'
        }
        { Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter) } | Should Throw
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
        $runTimeout = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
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

Describe 'wow-test suite environment cleanup' {
    It 'restores WOW_TEST_TEST_MODE when helper receives prior existing state' {
        $prior = [ordered]@{ existed = $true; value = 'prior-value' }
        $saved = $env:WOW_TEST_TEST_MODE

        try {
            $env:WOW_TEST_TEST_MODE = '1'
            Exit-WowTestSuiteTestMode -State $prior
            $env:WOW_TEST_TEST_MODE | Should Be 'prior-value'
        }
        finally {
            if ($null -eq $saved) {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
            else {
                $env:WOW_TEST_TEST_MODE = $saved
            }
        }
    }

    It 'removes WOW_TEST_TEST_MODE when helper receives prior missing state' {
        $prior = [ordered]@{ existed = $false; value = $null }
        $savedExists = Test-Path Env:\WOW_TEST_TEST_MODE
        $saved = $env:WOW_TEST_TEST_MODE

        try {
            $env:WOW_TEST_TEST_MODE = '1'
            Exit-WowTestSuiteTestMode -State $prior
            (Test-Path Env:\WOW_TEST_TEST_MODE) | Should Be $false
        }
        finally {
            if ($savedExists) {
                $env:WOW_TEST_TEST_MODE = $saved
            }
            else {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
        }
    }

    AfterAll {
        Exit-WowTestSuiteTestMode -State $script:WowTestModeSuiteState
    }
}

Describe 'wow-test live wrapper boundary' {
    function New-WrapperTestRequestJson {
        param(
            [Parameter(Mandatory = $true)][string]$Directory,
            [Parameter(Mandatory = $true)][string]$RequestId
        )

        $path = Join-Path -Path $Directory -ChildPath ($RequestId + '.json')
        ([ordered]@{
            schemaVersion = 1
            requestId = $RequestId
            scenario = 'character.move-round-trip'
            runtime = [ordered]@{
                server = 'ensure-ready'
                client = 'ensure-running'
                cleanup = 'started-by-run'
                loginPolicy = 'keyboard-local'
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
        } | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath $path -Encoding UTF8

        return $path
    }

    function New-WrapperStubScript {
        param(
            [Parameter(Mandatory = $true)][string]$Directory,
            [Parameter(Mandatory = $true)][string]$Body
        )

        $path = Join-Path -Path $Directory -ChildPath ('stub-' + [Guid]::NewGuid().ToString('N') + '.ps1')
        $Body | Set-Content -LiteralPath $path -Encoding UTF8
        return $path
    }

    It 'stderr output plus exit code 0 does not abort wrapper and artifact is collected' {
        $temp = Join-Path $env:TEMP ('wow wrapper boundary ' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $requestId = 'wrapper-ok-1'
        $requestPath = New-WrapperTestRequestJson -Directory $temp -RequestId $requestId
        $resultDir = Join-Path -Path $temp -ChildPath 'results'
        New-Item -ItemType Directory -Path $resultDir | Out-Null

        $stub = New-WrapperStubScript -Directory $temp -Body @"
    param([Parameter(ValueFromRemainingArguments = `$true)][string[]]`$Args)
    Write-Output ('ARGC=' + `$Args.Count)
    for (`$i = 0; `$i -lt `$Args.Count; `$i++) { Write-Output ('ARG[' + `$i + ']=' + `$Args[`$i]) }
    `$jsonIndex = [Array]::IndexOf(`$Args, '--json-file')
    if (`$jsonIndex -lt 0 -or (`$jsonIndex + 1) -ge `$Args.Count) { throw 'missing --json-file' }
    `$jsonFile = `$Args[`$jsonIndex + 1]
    `$request = Get-Content -LiteralPath `$jsonFile -Raw | ConvertFrom-Json
[Console]::Error.WriteLine('runtime: status line')
Write-Output 'wrapper-stdout-ok'
`$artifactPath = Join-Path -Path '$resultDir' -ChildPath ('wow-test-result-' + `$request.requestId + '-20260731T000000000Z.json')
([ordered]@{ requestId = `$request.requestId; status = 'PASS'; phases = [ordered]@{}; diagnostics = @() } | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath `$artifactPath -Encoding UTF8
exit 0
"@

        $run = Invoke-WowTestWrappedRun -RequestJsonPath $requestPath -RequestId $requestId -WowTestScriptPath $stub -ResultDirectory $resultDir -MaxStdoutLines 20 -MaxStderrLines 20

        $run.exitCode | Should Be 0
        ($run.stderr -join "`n") | Should Match 'runtime: status line'
        ($run.stdout -join "`n") | Should Match 'wrapper-stdout-ok'
        ($run.stdout -join "`n") | Should Match 'ARGC=5'
        ($run.stdout -join "`n") | Should Match 'ARG\[0\]=run'
        ($run.stdout -join "`n") | Should Match 'ARG\[1\]=--json-file'
        ($run.stdout -join "`n") | Should Match ('ARG\[2\]=' + [regex]::Escape($requestPath))
        ($run.stdout -join "`n") | Should Match 'ARG\[3\]=--login'
        ($run.stdout -join "`n") | Should Match 'ARG\[4\]=keyboard-local'
        $run.artifact.requestId | Should Be $requestId

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'stderr output plus exit code 1 returns failure and still collects artifact' {
        $temp = Join-Path $env:TEMP ('wow wrapper boundary ' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $requestId = 'wrapper-fail-1'
        $requestPath = New-WrapperTestRequestJson -Directory $temp -RequestId $requestId
        $resultDir = Join-Path -Path $temp -ChildPath 'results'
        New-Item -ItemType Directory -Path $resultDir | Out-Null

        $stub = New-WrapperStubScript -Directory $temp -Body @"
    param([Parameter(ValueFromRemainingArguments = `$true)][string[]]`$Args)
    Write-Output ('ARGC=' + `$Args.Count)
    for (`$i = 0; `$i -lt `$Args.Count; `$i++) { Write-Output ('ARG[' + `$i + ']=' + `$Args[`$i]) }
    `$jsonIndex = [Array]::IndexOf(`$Args, '--json-file')
    if (`$jsonIndex -lt 0 -or (`$jsonIndex + 1) -ge `$Args.Count) { throw 'missing --json-file' }
    `$jsonFile = `$Args[`$jsonIndex + 1]
    `$request = Get-Content -LiteralPath `$jsonFile -Raw | ConvertFrom-Json
[Console]::Error.WriteLine('runtime: failed status line')
Write-Output 'wrapper-stdout-fail'
`$artifactPath = Join-Path -Path '$resultDir' -ChildPath ('wow-test-result-' + `$request.requestId + '-20260731T000000001Z.json')
([ordered]@{ requestId = `$request.requestId; status = 'FAIL'; phases = [ordered]@{}; diagnostics = @() } | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath `$artifactPath -Encoding UTF8
exit 1
"@

        $run = Invoke-WowTestWrappedRun -RequestJsonPath $requestPath -RequestId $requestId -WowTestScriptPath $stub -ResultDirectory $resultDir -MaxStdoutLines 20 -MaxStderrLines 20

        $run.exitCode | Should Be 1
        $run.artifact.requestId | Should Be $requestId
        ($run.stderr -join "`n") | Should Match 'failed status line'
        ($run.stdout -join "`n") | Should Match 'ARGC=5'
        ($run.stdout -join "`n") | Should Match ('ARG\[2\]=' + [regex]::Escape($requestPath))

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'stdout and stderr are bounded and captured' {
        $temp = Join-Path $env:TEMP ('wow wrapper boundary ' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $stub = New-WrapperStubScript -Directory $temp -Body @"
for (`$i = 0; `$i -lt 10; `$i++) {
    Write-Output ('OUT-' + `$i)
    [Console]::Error.WriteLine('ERR-' + `$i)
}
exit 0
"@

        $powershellExe = (Get-Command -Name 'powershell.exe' -ErrorAction Stop).Source
        $captured = Invoke-BoundedProcess -FilePath $powershellExe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',$stub) -MaxStdoutLines 3 -MaxStderrLines 4 -MaxLineLength 200

        $captured.exitCode | Should Be 0
        @($captured.stdout).Count | Should Be 3
        @($captured.stderr).Count | Should Be 4
        $captured.stdoutTruncated | Should Be $true
        $captured.stderrTruncated | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'missing artifact after completed child exit is reported clearly' {
        $temp = Join-Path $env:TEMP ('wow wrapper boundary ' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $requestId = 'wrapper-missing-artifact-1'
        $requestPath = New-WrapperTestRequestJson -Directory $temp -RequestId $requestId
        $resultDir = Join-Path -Path $temp -ChildPath 'results'
        New-Item -ItemType Directory -Path $resultDir | Out-Null

        $stub = New-WrapperStubScript -Directory $temp -Body @"
    param([Parameter(ValueFromRemainingArguments = `$true)][string[]]`$Args)
[Console]::Error.WriteLine('runtime: no artifact case')
exit 1
"@

        { Invoke-WowTestWrappedRun -RequestJsonPath $requestPath -RequestId $requestId -WowTestScriptPath $stub -ResultDirectory $resultDir -MaxStdoutLines 20 -MaxStderrLines 20 } | Should Throw 'no result artifact was found for requestId'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}

Describe 'wow-test runtime process evidence' {
    It 'serializes owned client PID and reused server PIDs with classifications' {
        $initial = New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        $initial.bnetserver.pids = @(17972)
        $initial.worldserver.pids = @(10140)

        $records = New-RuntimeProcessEvidence -RuntimeInitial $initial -ReusedNames @('bnetserver','worldserver') -StartedByRunNames @('WoW 10.2.7 - Firestorm') -StartedByRunPids @(9001) -StoppedByRunNames @('WoW 10.2.7 - Firestorm') -StoppedByRunPids @(9001)

        @($records | Where-Object { $_.ownership -eq 'started-by-run' -and $_.role -eq 'client' -and $_.pid -eq 9001 -and $_.pidStatus -eq 'available' }).Count | Should Be 1
        @($records | Where-Object { $_.ownership -eq 'stopped-by-run' -and $_.role -eq 'client' -and $_.pid -eq 9001 -and $_.pidStatus -eq 'available' }).Count | Should Be 1
        @($records | Where-Object { $_.ownership -eq 'reused' -and $_.role -eq 'bnetserver' -and $_.pid -eq 17972 -and $_.pidStatus -eq 'available' }).Count | Should Be 1
        @($records | Where-Object { $_.ownership -eq 'reused' -and $_.role -eq 'worldserver' -and $_.pid -eq 10140 -and $_.pidStatus -eq 'available' }).Count | Should Be 1
    }

    It 'reports unavailable pid explicitly when started-by-run pid data is missing' {
        $initial = New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        $records = New-RuntimeProcessEvidence -RuntimeInitial $initial -ReusedNames @() -StartedByRunNames @('WoW 10.2.7 - Firestorm') -StartedByRunPids @() -StoppedByRunNames @() -StoppedByRunPids @()

        @($records | Where-Object { $_.ownership -eq 'started-by-run' -and $_.role -eq 'client' -and $_.pidStatus -eq 'unavailable' -and $null -eq $_.pid }).Count | Should Be 1
    }

    It 'runtime process evidence serialization excludes command-line secret fields' {
        $initial = New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        $initial.bnetserver.pids = @(17972)
        $records = New-RuntimeProcessEvidence -RuntimeInitial $initial -ReusedNames @('bnetserver') -StartedByRunNames @('WoW 10.2.7 - Firestorm') -StartedByRunPids @(9901) -StoppedByRunNames @('WoW 10.2.7 - Firestorm') -StoppedByRunPids @(9901)

        $json = $records | ConvertTo-Json -Depth 10
        $json.Contains('commandLine') | Should Be $false
        $json.Contains('token') | Should Be $false
        $json.Contains('password') | Should Be $false
    }
}
