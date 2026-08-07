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

function Invoke-InWowTestSuiteTestMode {
    param([Parameter(Mandatory = $true)][scriptblock]$ScriptBlock)

    $state = Enter-WowTestSuiteTestMode
    try {
        return (& $ScriptBlock)
    }
    finally {
        Exit-WowTestSuiteTestMode -State $state
    }
}

$scriptPath = Join-Path -Path $PSScriptRoot -ChildPath 'wow-test.ps1'
$wrapperPath = Join-Path -Path $PSScriptRoot -ChildPath 'wow-test-live-wrapper.ps1'
$env:WOW_TEST_DOT_SOURCE = '1'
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

Describe 'wow-test pet-battle state diagnostics' {
    function New-FakeHttpResponse {
        param(
            [Parameter(Mandatory = $true)][int]$StatusCode,
            [string]$RawBody
        )

        $bytes = if ($null -eq $RawBody) { [byte[]]::new(0) } else { [System.Text.Encoding]::UTF8.GetBytes($RawBody) }
        $response = [pscustomobject]@{
            StatusCode = $StatusCode
            _bytes = $bytes
        }
        $response | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value {
            return New-Object System.IO.MemoryStream(,$this._bytes)
        }
        return $response
    }

    function New-WebExceptionWithResponse {
        param([Parameter(Mandatory = $true)]$Response)

        $ex = [System.Exception]::new('http failure')
        $ex | Add-Member -MemberType NoteProperty -Name Response -Value $Response -Force
        return $ex
    }

    It 'parses not-in-battle success response' {
        $body = [pscustomobject]@{
            status = 'success'
            result = [pscustomobject]@{
                battle = [pscustomobject]@{ state = 'not-in-battle' }
            }
        }

        $parsed = ConvertFrom-PetBattleStateResponse -StatusCode 200 -Body $body

        $parsed.kind | Should Be 'success'
        $parsed.state | Should Be 'not-in-battle'
        $parsed.status | Should Be $null
        $parsed.round | Should Be $null
    }

    It 'parses active success response with round and status' {
        $body = [pscustomobject]@{
            status = 'success'
            result = [pscustomobject]@{
                battle = [pscustomobject]@{ state = 'active'; status = 'awaiting-input'; round = 4 }
            }
        }

        $parsed = ConvertFrom-PetBattleStateResponse -StatusCode 200 -Body $body

        $parsed.kind | Should Be 'success'
        $parsed.state | Should Be 'active'
        $parsed.status | Should Be 'awaiting-input'
        $parsed.round | Should Be 4
    }

    It 'distinguishes character session unavailable and inconsistent responses' {
        $offlineBody = [pscustomobject]@{ error = [pscustomobject]@{ code = 'character-session-unavailable' } }
        $inconsistentBody = [pscustomobject]@{ error = [pscustomobject]@{ code = 'pet-battle-state-inconsistent' } }

        $offline = ConvertFrom-PetBattleStateResponse -StatusCode 404 -Body $offlineBody
        $inconsistent = ConvertFrom-PetBattleStateResponse -StatusCode 409 -Body $inconsistentBody

        $offline.kind | Should Be 'offline'
        $offline.detail | Should Be 'character-session-unavailable'
        $inconsistent.kind | Should Be 'inconsistent'
        $inconsistent.detail | Should Be 'pet-battle-state-inconsistent'
    }

    It 'treats malformed success payload as bounded error' {
        $body = [pscustomobject]@{
            status = 'success'
            result = [pscustomobject]@{
                battle = [pscustomobject]@{ state = 'unexpected-value' }
            }
        }

        $parsed = ConvertFrom-PetBattleStateResponse -StatusCode 200 -Body $body

        $parsed.kind | Should Be 'error'
        $parsed.detail | Should Be 'pet-battle-get-state-invalid-success-payload'
    }

    It 'requests pet-battle.get-state and preserves structured success response' {
        Mock Invoke-WebRequest {
            return [pscustomobject]@{
                StatusCode = 200
                Content = '{"status":"success","result":{"character":{"guid":8,"name":"Test"},"battle":{"state":"active","status":"opening","round":0}}}'
            }
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-transport-1'

        $result.kind | Should Be 'success'
        $result.state | Should Be 'active'
        $result.status | Should Be 'opening'
        $result.round | Should Be 0
        $result.response.result.character.guid | Should Be 8
        Assert-MockCalled Invoke-WebRequest -Times 1 -Exactly -Scope It
    }

    It 'distinguishes transport failure without response' {
        Mock Invoke-WebRequest {
            throw [System.Exception]::new('socket failure')
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-transport-2'

        $result.kind | Should Be 'error'
        $result.detail | Should Be 'pet-battle-get-state-transport-error'
    }

    It 'returns bounded error for status 200 with null body' {
        $parsed = ConvertFrom-PetBattleStateResponse -StatusCode 200 -Body $null

        $parsed.kind | Should Be 'error'
        $parsed.detail | Should Be 'pet-battle-get-state-empty-response-body'
        $parsed.httpStatusCode | Should Be 200
    }

    It 'returns bounded error for non-200 status with null body' {
        $parsed = ConvertFrom-PetBattleStateResponse -StatusCode 500 -Body $null

        $parsed.kind | Should Be 'error'
        $parsed.detail | Should Be 'pet-battle-get-state-empty-response-body'
        $parsed.httpStatusCode | Should Be 500
    }

    It 'handles empty response content as bounded non-success' {
        Mock Invoke-WebRequest {
            return [pscustomobject]@{ StatusCode = 200; Content = '' }
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-empty-1'

        $result.kind | Should Be 'error'
        $result.detail | Should Be 'pet-battle-get-state-empty-response-body'
        $result.httpStatusCode | Should Be 200
    }

    It 'handles malformed JSON response content as bounded non-success' {
        Mock Invoke-WebRequest {
            return [pscustomobject]@{ StatusCode = 200; Content = '{"status":' }
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-malformed-1'

        $result.kind | Should Be 'error'
        $result.detail | Should Be 'pet-battle-get-state-unparseable-response-body'
        $result.httpStatusCode | Should Be 200
    }

    It 'maps structured 404 response from exception channel' {
        Mock Invoke-WebRequest {
            $response = New-FakeHttpResponse -StatusCode 404 -RawBody '{"error":{"code":"character-session-unavailable"}}'
            throw (New-WebExceptionWithResponse -Response $response)
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-404-1'

        $result.kind | Should Be 'offline'
        $result.detail | Should Be 'character-session-unavailable'
        $result.httpStatusCode | Should Be 404
    }

    It 'maps structured 404 response from exception channel when response stream is already advanced' {
        Mock Invoke-WebRequest {
            $response = [pscustomobject]@{ StatusCode = 404; _stream = [System.IO.MemoryStream]::new([System.Text.Encoding]::UTF8.GetBytes('{"error":{"code":"character-session-unavailable"}}')) }
            $response | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value {
                $this._stream.Position = $this._stream.Length
                return $this._stream
            }
            throw (New-WebExceptionWithResponse -Response $response)
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-404-seek-1'

        $result.kind | Should Be 'offline'
        $result.detail | Should Be 'character-session-unavailable'
        $result.httpStatusCode | Should Be 404
    }

    It 'maps structured 409 response from exception channel' {
        Mock Invoke-WebRequest {
            $response = New-FakeHttpResponse -StatusCode 409 -RawBody '{"error":{"code":"pet-battle-state-inconsistent"}}'
            throw (New-WebExceptionWithResponse -Response $response)
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-409-1'

        $result.kind | Should Be 'inconsistent'
        $result.detail | Should Be 'pet-battle-state-inconsistent'
        $result.httpStatusCode | Should Be 409
    }

    It 'handles exception response with empty body as bounded non-success' {
        Mock Invoke-WebRequest {
            $response = New-FakeHttpResponse -StatusCode 502 -RawBody ''
            throw (New-WebExceptionWithResponse -Response $response)
        }

        $result = Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-empty-2'

        $result.kind | Should Be 'error'
        $result.detail | Should Be 'pet-battle-get-state-empty-response-body'
        $result.httpStatusCode | Should Be 502
    }

    It 'null and invalid body paths do not throw and return bounded results' {
        {
            ConvertFrom-PetBattleStateResponse -StatusCode 500 -Body $null | Out-Null
            ConvertFrom-PetBattleStateResponse -StatusCode 500 -Body $null -BodyParseFailed:$true | Out-Null

            Mock Invoke-WebRequest { throw [System.Exception]::new('socket failure') }
            Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-nothrow-1' | Out-Null

            Mock Invoke-WebRequest { return [pscustomobject]@{ StatusCode = 200; Content = '' } }
            Get-PetBattleState -Endpoint 'http://127.0.0.1:8787/wowtest/v1' -Token 'redacted-token' -RequestSeconds 5 -CharacterGuid 8 -RequestId 'pb-nothrow-2' | Out-Null
        } | Should Not Throw
    }
}

Describe 'wow-test pet-battle proof seam' {
    It 'routes through Invoke-WowTestRun using dedicated pet-battle proof flags' {
        $script:captured = $null
        Mock Invoke-WowTestRun {
            $script:captured = [ordered]@{
                jsonFile = $JsonFile
                server = $ServerOverride
                client = $ClientOverride
                cleanup = $CleanupOverride
                login = $LoginOverride
                petBattleProof = [bool]$PetBattleProof
                expectedCharacterName = $ExpectedCharacterName
            }

            return [ordered]@{ status = 'PASS'; exitCode = 0; artifact = 'mock-artifact' }
        }

        $run = Invoke-WowTestPetBattleStateProof -RequestId 'pb-proof-route-1' -RuntimeAdapter (New-FakeRuntimeAdapter)

        $run.status | Should Be 'PASS'
        $script:captured.server | Should Be 'ensure-ready'
        $script:captured.client | Should Be 'ensure-running'
        $script:captured.cleanup | Should Be 'started-by-run'
        $script:captured.login | Should Be 'keyboard-local'
        $script:captured.petBattleProof | Should Be $true
        $script:captured.expectedCharacterName | Should Be 'Test'
        Test-Path -LiteralPath $script:captured.jsonFile | Should Be $false
        Assert-MockCalled Invoke-WowTestRun -Times 1 -Exactly -Scope It
    }

    It 'calls Get-PetBattleState exactly once and succeeds when status and round are absent' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'not-in-battle' }
                    }
                }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 0
        $run.Result.runs[0].primaryOutcome.status | Should Be 'success'
        $run.proofDiagnostic.helperCallCount | Should Be 1
        $run.proofDiagnostic.operation | Should Be 'pet-battle.get-state'
        $run.proofDiagnostic.battleHasStatusProperty | Should Be $false
        $run.proofDiagnostic.battleHasRoundProperty | Should Be $false
        Assert-MockCalled Get-PetBattleState -Times 1 -Exactly -Scope It
    }

    It 'fails when battle status property is present even when null' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'not-in-battle'; status = $null }
                    }
                }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.Result.runs[0].primaryOutcome.status | Should Be 'failed'
        $run.proofDiagnostic.detail | Should Be 'battle-status-property-present'
        Assert-MockCalled Get-PetBattleState -Times 1 -Exactly -Scope It
    }

    It 'fails when battle round property is present even when null' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'not-in-battle'; round = $null }
                    }
                }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.Result.runs[0].primaryOutcome.status | Should Be 'failed'
        $run.proofDiagnostic.detail | Should Be 'battle-round-property-present'
        Assert-MockCalled Get-PetBattleState -Times 1 -Exactly -Scope It
    }

    It 'fails when response character guid mismatches request target' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 9; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'not-in-battle' }
                    }
                }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.proofDiagnostic.detail | Should Be 'character-guid-mismatch'
    }

    It 'fails when response character name mismatches expected name' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'WrongName' }
                        battle = [pscustomobject]@{ state = 'not-in-battle' }
                    }
                }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.proofDiagnostic.detail | Should Be 'character-name-mismatch'
    }

    It 'fails when battle state is not not-in-battle' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'active'; status = 'awaiting-input'; round = 1 }
                    }
                }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.proofDiagnostic.detail | Should Be 'battle-state-not-not-in-battle'
    }

    It 'fails when parsed helper result is non-success' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{ kind = 'offline'; detail = 'character-session-unavailable'; response = $null }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.proofDiagnostic.detail | Should Be 'kind-not-success'
    }

    It 'fails when success response is missing nested result nodes' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{ status = 'success' }
            }
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.proofDiagnostic.detail | Should Be 'character-guid-mismatch'
    }

    It 'records bounded diagnostics when helper throws' {
        $request = New-ScenarioRequest
        $tokenConfig = [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }

        Mock Get-PetBattleState {
            throw 'simulated-helper-fault'
        }

        $run = Invoke-PetBattleStateProofExecution -Request $request -TokenConfig $tokenConfig -ExpectedCharacterName 'Test'

        $run.ExitCode | Should Be 1
        $run.proofDiagnostic.operation | Should Be 'pet-battle.get-state'
        $run.proofDiagnostic.helperCallCount | Should Be 1
        (($run | ConvertTo-Json -Depth 12).Contains('redacted-token')) | Should Be $false
    }
}

Describe 'wow-test test-safety barrier' {
    It 'fails with TEST-SAFETY when a real client launch path is used in test mode without a fake adapter' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-ClientProcessMatchesByPath { return @() }

        $result = Invoke-InWowTestSuiteTestMode {
            $request = New-ScenarioRequest
            $request.runtime.client = 'ensure-running'
            $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
            Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })
        }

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

        $result = Invoke-InWowTestSuiteTestMode {
            $request = New-ScenarioRequest
            $request.runtime.client = 'ensure-running'
            $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
            Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' })
        }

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
        Mock Test-ProcessIdMatchesPath { return $true }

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
        $script:runtimeLifecycleTemp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:runtimeLifecycleTemp | Out-Null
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
        Mock Get-WowTestResultsDirectory { return $script:runtimeLifecycleTemp }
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

    AfterEach {
        Remove-Item -LiteralPath $script:runtimeLifecycleTemp -Recurse -Force -ErrorAction SilentlyContinue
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
        Mock Test-ProcessIdAlive { return $true }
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
        Mock Test-ProcessIdAlive { return $true }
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

    It 'pet-battle proof executes only after authoritative online preflight' {
        $script:order = @()
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Test-CharacterOnline {
            $script:order += @('preflight')
            return [ordered]@{ state = 'online'; detail = 'ok' }
        }
        Mock Get-PetBattleState {
            $script:order += @('proof')
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'not-in-battle' }
                    }
                }
            }
        }
        Mock Stop-RequestedProcesses {
            $script:order += @('teardown')
            return $true
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'not-required'
        $request.runtime.cleanup = 'all-requested-processes'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter -PetBattleProof -ExpectedCharacterName 'Test'

        $result.status | Should Be 'PASS'
        ($script:order -join ',') | Should Be 'preflight,proof,teardown'
        Assert-MockCalled Get-PetBattleState -Times 1 -Exactly -Scope It
    }

    It 'pet-battle proof validation failure still runs normal cleanup' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-PetBattleState {
            return [ordered]@{
                kind = 'success'
                detail = 'pet-battle-get-state-success'
                response = [pscustomobject]@{
                    status = 'success'
                    result = [pscustomobject]@{
                        character = [pscustomobject]@{ guid = 8; name = 'Test' }
                        battle = [pscustomobject]@{ state = 'not-in-battle'; status = $null }
                    }
                }
            }
        }
        Mock Stop-RequestedProcesses {
            param([string[]]$Names)
            $script:stopNames = @($Names)
            return $true
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'not-required'
        $request.runtime.cleanup = 'all-requested-processes'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter -PetBattleProof -ExpectedCharacterName 'Test'

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'PET-BATTLE: battle-status-property-present'
        $result.phases.runtimeTeardown.status | Should Be 'success'
        @($script:stopNames).Count | Should Be 2
        $script:stopNames -contains 'bnetserver' | Should Be $true
        $script:stopNames -contains 'worldserver' | Should Be $true
    }

    It 'pet-battle proof helper failure still runs normal cleanup' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }
        Mock Get-PetBattleState {
            throw 'simulated-proof-helper-throw'
        }
        Mock Stop-RequestedProcesses {
            param([string[]]$Names)
            $script:stopNames = @($Names)
            return $true
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'not-required'
        $request.runtime.cleanup = 'all-requested-processes'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter -PetBattleProof -ExpectedCharacterName 'Test'

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'PET-BATTLE: helper-threw:'
        $result.phases.runtimeTeardown.status | Should Be 'success'
        @($script:stopNames).Count | Should Be 2
    }

    It 'pet-battle bounded failure preserves marker ownership through teardown cleanup' {
        $script:clientMatchesQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9601; Path = (Get-CanonicalClientPath) }),
            @([pscustomobject]@{ Id = 9601; Path = (Get-CanonicalClientPath) })
        )

        Mock Get-RuntimeState {
            if ($script:clientMatchesQueue.Count -eq 3) {
                return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
            }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Wait-ForReadiness { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds {
            param([int[]]$ProcessIds)
            if (-not $script:snapshotBeforeCleanup) {
                $marker = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
                $script:snapshotBeforeCleanup = [ordered]@{
                    requestId = [string]$marker.requestId
                    runInstanceId = [string]$marker.runInstanceId
                    ownedClientPid = [int]$marker.ownedClientPid
                    ownedClientPath = [string]$marker.ownedClientPath
                }
            }
            $script:stoppedPids = @($ProcessIds)
            return $true
        }
        Mock Get-PetBattleState {
            if (-not $script:snapshotBeforeProof) {
                $marker = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
                $script:snapshotBeforeProof = [ordered]@{
                    requestId = [string]$marker.requestId
                    runInstanceId = [string]$marker.runInstanceId
                    ownedClientPid = [int]$marker.ownedClientPid
                    ownedClientPath = [string]$marker.ownedClientPath
                }

                if (-not $script:snapshotAfterOwnership) {
                    $script:snapshotAfterOwnership = [ordered]@{
                        requestId = [string]$script:snapshotBeforeProof.requestId
                        runInstanceId = [string]$script:snapshotBeforeProof.runInstanceId
                        ownedClientPid = [int]$script:snapshotBeforeProof.ownedClientPid
                        ownedClientPath = [string]$script:snapshotBeforeProof.ownedClientPath
                    }
                }
            }
            return [ordered]@{ kind = 'error'; detail = 'pet-battle-get-state-empty-response-body'; response = $null }
        }

        $script:snapshotAfterOwnership = $null
        $script:snapshotBeforeProof = $null
        $script:snapshotBeforeCleanup = $null

        $request = New-ScenarioRequest
        $request.requestId = 'proof-marker-preserve-bounded-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'started-by-run'
        $request.runtime.loginPolicy = 'manual'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter -PetBattleProof -ExpectedCharacterName 'Test'

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'PET-BATTLE: kind-not-success'
        $result.cleanupOutcome.status | Should Be 'success'
        $result.phases.runtimeTeardown.status | Should Be 'success'
        @($script:stoppedPids).Count | Should Be 1
        $script:stoppedPids[0] | Should Be 9601
        (Test-Path -LiteralPath (Get-RuntimeActiveRunPath)) | Should Be $true

        [string]($script:snapshotAfterOwnership.requestId) | Should Be 'proof-marker-preserve-bounded-1'
        [string]($script:snapshotBeforeProof.requestId) | Should Be 'proof-marker-preserve-bounded-1'
        [string]($script:snapshotBeforeCleanup.requestId) | Should Be 'proof-marker-preserve-bounded-1'
        $expectedRunInstanceId = [string]($script:snapshotAfterOwnership.runInstanceId)
        [string]::IsNullOrWhiteSpace([string]($script:snapshotAfterOwnership.runInstanceId)) | Should Be $false
        [string]($script:snapshotBeforeProof.runInstanceId) | Should Be $expectedRunInstanceId
        [string]($script:snapshotBeforeCleanup.runInstanceId) | Should Be $expectedRunInstanceId
        [int]($script:snapshotAfterOwnership.ownedClientPid) | Should Be 9601
        [int]($script:snapshotBeforeProof.ownedClientPid) | Should Be 9601
        [int]($script:snapshotBeforeCleanup.ownedClientPid) | Should Be 9601
        [string]($script:snapshotAfterOwnership.ownedClientPath) | Should Be (Get-CanonicalClientPath)
        [string]($script:snapshotBeforeProof.ownedClientPath) | Should Be (Get-CanonicalClientPath)
        [string]($script:snapshotBeforeCleanup.ownedClientPath) | Should Be (Get-CanonicalClientPath)

        Remove-RuntimeActiveRunIfExists
        Remove-FileIfExists -Path (Get-ActiveStatusPath -RequestId $request.requestId)
    }

    It 'pet-battle helper throw preserves marker ownership through teardown cleanup' {
        $script:clientMatchesQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9602; Path = (Get-CanonicalClientPath) }),
            @([pscustomobject]@{ Id = 9602; Path = (Get-CanonicalClientPath) })
        )

        Mock Get-RuntimeState {
            if ($script:clientMatchesQueue.Count -eq 3) {
                return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
            }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        Mock Wait-ForReadiness { return $true }
        Mock Test-CharacterOnline {
            if (-not $script:snapshotAfterOwnership) {
                $marker = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
                $script:snapshotAfterOwnership = [ordered]@{
                    requestId = [string]$marker.requestId
                    runInstanceId = [string]$marker.runInstanceId
                    ownedClientPid = [int]$marker.ownedClientPid
                    ownedClientPath = [string]$marker.ownedClientPath
                }
            }

            return [ordered]@{ state = 'online'; detail = 'ok' }
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds {
            param([int[]]$ProcessIds)
            if (-not $script:snapshotBeforeCleanup) {
                $marker = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
                $script:snapshotBeforeCleanup = [ordered]@{
                    requestId = [string]$marker.requestId
                    runInstanceId = [string]$marker.runInstanceId
                    ownedClientPid = [int]$marker.ownedClientPid
                    ownedClientPath = [string]$marker.ownedClientPath
                }
            }
            $script:stoppedPids = @($ProcessIds)
            return $true
        }
        Mock Get-PetBattleState {
            if (-not $script:snapshotBeforeProof) {
                $marker = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
                $script:snapshotBeforeProof = [ordered]@{
                    requestId = [string]$marker.requestId
                    runInstanceId = [string]$marker.runInstanceId
                    ownedClientPid = [int]$marker.ownedClientPid
                    ownedClientPath = [string]$marker.ownedClientPath
                }

                if (-not $script:snapshotAfterOwnership) {
                    $script:snapshotAfterOwnership = [ordered]@{
                        requestId = [string]$script:snapshotBeforeProof.requestId
                        runInstanceId = [string]$script:snapshotBeforeProof.runInstanceId
                        ownedClientPid = [int]$script:snapshotBeforeProof.ownedClientPid
                        ownedClientPath = [string]$script:snapshotBeforeProof.ownedClientPath
                    }
                }
            }
            throw 'simulated-proof-helper-throw'
        }

        $script:snapshotAfterOwnership = $null
        $script:snapshotBeforeProof = $null
        $script:snapshotBeforeCleanup = $null

        $request = New-ScenarioRequest
        $request.requestId = 'proof-marker-preserve-throw-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'started-by-run'
        $request.runtime.loginPolicy = 'manual'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'manual'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter -PetBattleProof -ExpectedCharacterName 'Test'

        $result.status | Should Be 'FAIL'
        $result.primaryOutcome.message | Should Match 'PET-BATTLE: helper-threw:'
        $result.cleanupOutcome.status | Should Be 'not-run'
        $result.phases.runtimeTeardown.status | Should Be 'success'
        @($script:stoppedPids).Count | Should Be 1
        $script:stoppedPids[0] | Should Be 9602
        (Test-Path -LiteralPath (Get-RuntimeActiveRunPath)) | Should Be $true

        [string]($script:snapshotAfterOwnership.requestId) | Should Be 'proof-marker-preserve-throw-1'
        [string]($script:snapshotBeforeProof.requestId) | Should Be 'proof-marker-preserve-throw-1'
        [string]($script:snapshotBeforeCleanup.requestId) | Should Be 'proof-marker-preserve-throw-1'
        $expectedRunInstanceId = [string]($script:snapshotAfterOwnership.runInstanceId)
        [string]::IsNullOrWhiteSpace([string]($script:snapshotAfterOwnership.runInstanceId)) | Should Be $false
        [string]($script:snapshotBeforeProof.runInstanceId) | Should Be $expectedRunInstanceId
        [string]($script:snapshotBeforeCleanup.runInstanceId) | Should Be $expectedRunInstanceId
        [int]($script:snapshotAfterOwnership.ownedClientPid) | Should Be 9602
        [int]($script:snapshotBeforeProof.ownedClientPid) | Should Be 9602
        [int]($script:snapshotBeforeCleanup.ownedClientPid) | Should Be 9602
        [string]($script:snapshotAfterOwnership.ownedClientPath) | Should Be (Get-CanonicalClientPath)
        [string]($script:snapshotBeforeProof.ownedClientPath) | Should Be (Get-CanonicalClientPath)
        [string]($script:snapshotBeforeCleanup.ownedClientPath) | Should Be (Get-CanonicalClientPath)

        Remove-RuntimeActiveRunIfExists
        Remove-FileIfExists -Path (Get-ActiveStatusPath -RequestId $request.requestId)
    }

    It 'default path still calls Invoke-WowTestMoveRoundTrip when no proof mode is supplied' {
        Mock Get-RuntimeState {
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent'
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'not-required'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter $script:TestRuntimeAdapter

        $result.status | Should Be 'PASS'
        Assert-MockCalled Invoke-WowTestMoveRoundTrip -Times 1 -Exactly -Scope It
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

Describe 'wow-test foreground verification diagnostics' {
    BeforeEach {
        Clear-LastForegroundVerificationDiagnostics
        Mock Start-Sleep {}
        Mock Get-UtcNow { return [DateTime]::Parse('2026-08-04T00:00:00Z').ToUniversalTime() }

        $script:fgHandles = @([IntPtr]5678, [IntPtr]5678, [IntPtr]5678)
        Mock Get-ForegroundWindowHandle {
            $next = $script:fgHandles[0]
            if ($script:fgHandles.Count -gt 1) {
                $script:fgHandles = @($script:fgHandles[1..($script:fgHandles.Count - 1)])
            }

            return $next
        }

        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            return 9001
        }
        Mock Get-WindowThreadIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 30 }
            return 20
        }
        Mock Get-CurrentInputThreadId { return 10 }
        Mock Invoke-ShowWindowAsync { return $true }
        Mock Invoke-AppActivateByProcessId { return $true }
        Mock Invoke-SetForegroundWindow { return $true }
        Mock Invoke-AttachThreadInput { return $true }
        Mock Invoke-BringWindowToTop { return $true }
        Mock Invoke-SetActiveWindow { return [IntPtr]1234 }
        Mock Invoke-SetFocus { return [IntPtr]1234 }
        Mock Get-WindowTitleSafe { return $null }
        Mock Get-WindowClassSafe { return $null }
    }

    It 'simple activation succeeds and fallback is not attempted' {
        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Not Throw
        (Get-LastForegroundVerificationDiagnostics) | Should Be $null
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 0
        Assert-MockCalled Invoke-BringWindowToTop -Scope It -Times 0
    }

    It 'simple activation fails then fallback succeeds with final owned foreground pid' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            if ([Int64]$WindowHandle.ToInt64() -eq 1111) { return 7000 }
            if ([Int64]$WindowHandle.ToInt64() -eq 2222) { return 7000 }
            if ([Int64]$WindowHandle.ToInt64() -eq 3333) { return 9001 }
            return 7000
        }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Not Throw
        (Get-LastForegroundVerificationDiagnostics) | Should Be $null

        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 4
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 2 -ParameterFilter { $Attach -eq $true }
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 2 -ParameterFilter { $Attach -eq $false }
        Assert-MockCalled Invoke-BringWindowToTop -Scope It -Times 1
        Assert-MockCalled Invoke-SetActiveWindow -Scope It -Times 1
        Assert-MockCalled Invoke-SetFocus -Scope It -Times 1
    }

    It 'simple activation and fallback fail with unchanged error and diagnostic fallback flags' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            return 7000
        }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        $diag = Get-LastForegroundVerificationDiagnostics
        [bool]$diag.fallbackAttempted | Should Be $true
        [bool]$diag.fallbackSucceeded | Should Be $false
        [int]$diag.finalForegroundProcessId | Should Be 7000
        [bool]$diag.ownedPidEqualsForegroundPid | Should Be $false
    }

    It 'owned window bound to another pid fails closed before attachment' {
        $script:fgHandles = @([IntPtr]4444, [IntPtr]4444)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 8001 }
            return 8001
        }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        $diag = Get-LastForegroundVerificationDiagnostics
        [bool]$diag.ownedPidEqualsOwnedWindowPid | Should Be $false
        [bool]$diag.fallbackAttempted | Should Be $false
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 0
        Assert-MockCalled Invoke-BringWindowToTop -Scope It -Times 0
    }

    It 'zero or invalid thread ids fail closed without attachment' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            return 7000
        }
        Mock Get-CurrentInputThreadId { return 0 }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        $diag = Get-LastForegroundVerificationDiagnostics
        [bool]$diag.fallbackAttempted | Should Be $true
        [int]$diag.currentThreadId | Should Be 0
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 0
        Assert-MockCalled Invoke-BringWindowToTop -Scope It -Times 0
    }

    It 'detaches each successful attachment in finally' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            if ([Int64]$WindowHandle.ToInt64() -eq 3333) { return 9001 }
            return 7000
        }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Not Throw

        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 2 -ParameterFilter { $Attach -eq $true }
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 2 -ParameterFilter { $Attach -eq $false }
    }

    It 'avoids duplicate attachment when foreground and owned window threads are identical' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            if ([Int64]$WindowHandle.ToInt64() -eq 3333) { return 9001 }
            return 7000
        }
        Mock Get-WindowThreadIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 20 }
            return 20
        }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Not Throw

        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 1 -ParameterFilter { $Attach -eq $true -and $AttachToThreadId -eq 20 }
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 1 -ParameterFilter { $Attach -eq $false -and $AttachToThreadId -eq 20 }
    }

    It 'cleans up partial attachment when later fallback call throws' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            return 7000
        }
        Mock Invoke-AttachThreadInput {
            param([int]$AttachThreadId, [int]$AttachToThreadId, [bool]$Attach)
            if ($Attach -and $AttachToThreadId -eq 20) { return $true }
            if ($Attach -and $AttachToThreadId -eq 30) { throw 'attach-owned-failure' }
            return $true
        }
        Mock Invoke-BringWindowToTop { throw 'bring-failure' }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 1 -ParameterFilter { $Attach -eq $false -and $AttachToThreadId -eq 20 }
        Assert-MockCalled Invoke-AttachThreadInput -Scope It -Times 0 -ParameterFilter { $Attach -eq $false -and $AttachToThreadId -eq 30 }
    }

    It 'api return values remain diagnostic only and cannot override final pid verification' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            return 7000
        }
        Mock Invoke-ShowWindowAsync { return $true }
        Mock Invoke-AppActivateByProcessId { return $true }
        Mock Invoke-SetForegroundWindow { return $true }
        Mock Invoke-AttachThreadInput { return $true }
        Mock Invoke-BringWindowToTop { return $true }
        Mock Invoke-SetActiveWindow { return [IntPtr]1234 }
        Mock Invoke-SetFocus { return [IntPtr]1234 }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        $diag = Get-LastForegroundVerificationDiagnostics
        [bool]$diag.showWindowAsyncResult | Should Be $true
        [bool]$diag.appActivateResult | Should Be $true
        [bool]$diag.setForegroundWindowResult | Should Be $true
        [bool]$diag.bringWindowToTopResult | Should Be $true
        $diag.setActiveWindowResult | Should Be '1234'
        $diag.setFocusResult | Should Be '1234'
        [bool]$diag.fallbackSetForegroundWindowResult | Should Be $true
        [bool]$diag.ownedPidEqualsForegroundPid | Should Be $false
    }

    It 'captures telemetry and remains fail-closed when thread-resolution wrapper throws' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            return 7000
        }
        Mock Get-CurrentInputThreadId { throw 'thread-id-failure' }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        $diag = Get-LastForegroundVerificationDiagnostics
        [bool]$diag.fallbackAttempted | Should Be $true
        [int]$diag.currentThreadId | Should Be 0
        $diag.finalForegroundWindowHandle | Should Be '3333'
    }

    It 'records initial and final foreground identity in persisted diagnostics' {
        $script:fgHandles = @([IntPtr]1111, [IntPtr]2222, [IntPtr]3333)
        Mock Get-WindowProcessIdFromHandle {
            param($WindowHandle)
            if ([Int64]$WindowHandle.ToInt64() -eq 1234) { return 9001 }
            if ([Int64]$WindowHandle.ToInt64() -eq 1111) { return 7000 }
            if ([Int64]$WindowHandle.ToInt64() -eq 3333) { return 7000 }
            return 7000
        }

        { Set-ClientWindowForeground -ProcessId 9001 -WindowHandle ([IntPtr]1234) } | Should Throw 'RUNTIME: foreground verification failed for owned client window.'

        $diag = Get-LastForegroundVerificationDiagnostics
        $diag.initialForegroundWindowHandle | Should Be '1111'
        [int]$diag.initialForegroundProcessId | Should Be 7000
        $diag.finalForegroundWindowHandle | Should Be '3333'
        [int]$diag.finalForegroundProcessId | Should Be 7000
        [bool]$diag.fallbackAttempted | Should Be $true
        [bool]$diag.fallbackSucceeded | Should Be $false
    }

    It 'persists mismatch diagnostics into scenario failure artifact payload' {
        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        $script:fgQueue = @(
            @(),
            @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' }),
            @([pscustomobject]@{ Id = 9801; Path = 'C:\Games\WoW 10.2.7 - Firestorm\WoW 10.2.7 - Firestorm.exe' })
        )
        Mock Get-ClientProcessMatchesByPath {
            $next = @($script:fgQueue[0])
            if ($script:fgQueue.Count -gt 1) {
                $script:fgQueue = @($script:fgQueue[1..($script:fgQueue.Count - 1)])
            }
            else {
                $script:fgQueue = @()
            }

            return $next
        }
        Mock Wait-ForReadiness { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Read-KeyboardLocalConfig {
            $script:KeyboardLocalPassword = 'redacted-password'
            return [ordered]@{ accountNameExpected = 'Test'; characterGuid = 8; characterName = 'Test'; loginSubmitDelayMilliseconds = 1; characterSelectDelaySeconds = 1; sessionTimeoutSeconds = 5; automationEnabled = $true; configPath = 'ignored' }
        }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'offline'; detail = 'offline' } }
        Mock Invoke-WowTestMoveRoundTrip { return New-LegacyRun -ExitCode 0 }
        Mock Invoke-KeyboardLocalLogin {
            Set-LastForegroundVerificationDiagnostics -Diagnostics ([ordered]@{
                ownedClientPid = 9801
                ownedWindowHandle = '1234'
                ownedWindowProcessId = 9801
                foregroundWindowHandle = '9999'
                foregroundProcessId = 4444
                ownedPidEqualsOwnedWindowPid = $true
                ownedPidEqualsForegroundPid = $false
                showWindowAsyncResult = $true
                appActivateResult = $false
                setForegroundWindowResult = $true
                initialForegroundWindowHandle = '8888'
                initialForegroundProcessId = 3333
                finalForegroundWindowHandle = '9999'
                finalForegroundProcessId = 4444
                fallbackAttempted = $true
                fallbackSucceeded = $false
                timestampUtc = '2026-08-04T00:00:00.0000000Z'
                elapsedMilliseconds = 201
            })

            throw 'RUNTIME: foreground verification failed for owned client window.'
        }

        $request = New-ScenarioRequest
        $request.requestId = 'foreground-diag-1'
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'none'
        $request.runtime.loginPolicy = 'keyboard-local'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'keyboard-local'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'FAIL'
        $diagEntry = @($result.diagnostics | Where-Object { $_.category -eq 'foreground-verification' })
        @($diagEntry).Count | Should Be 1
        $diagEntry[0].state | Should Be 'failed'
        $diagEntry[0].detail | Should Be 'owned-client-foreground-mismatch'
        [int]$diagEntry[0].data.ownedClientPid | Should Be 9801
        $diagEntry[0].data.ownedWindowHandle | Should Be '1234'
        $diagEntry[0].data.foregroundWindowHandle | Should Be '9999'
        [int]$diagEntry[0].data.foregroundProcessId | Should Be 4444
        $diagEntry[0].data.initialForegroundWindowHandle | Should Be '8888'
        [int]$diagEntry[0].data.finalForegroundProcessId | Should Be 4444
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
        Mock Test-ProcessIdMatchesPath { return $true }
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
        Mock Test-ProcessIdMatchesPath { return $true }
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
        Mock Test-ProcessIdMatchesPath { return $true }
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
        Mock Test-ProcessIdMatchesPath { return $true }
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
    function Ensure-WowTestRuntimeLockTestTypes {
        if ('WowTest.RuntimeLockTestFixture' -as [type]) {
            return
        }

        Add-Type -TypeDefinition @"
using System;
using System.Threading;

namespace WowTest
{
    public sealed class RuntimeLockTestFixture : IDisposable
    {
        private Mutex _survivor;

        public bool OwnerAcquired { get; private set; }
        public bool OwnerThreadTerminated { get; private set; }
        public int OwnerManagedThreadId { get; private set; }

        public static RuntimeLockTestFixture CreateAbandonedNamedMutex(string mutexName, int timeoutMilliseconds)
        {
            if (string.IsNullOrWhiteSpace(mutexName))
                throw new ArgumentException("mutexName is required.", "mutexName");
            if (timeoutMilliseconds <= 0)
                throw new ArgumentOutOfRangeException("timeoutMilliseconds");

            var fixture = new RuntimeLockTestFixture();
            fixture._survivor = new Mutex(false, mutexName);

            var ownerAcquiredSignal = new ManualResetEventSlim(false);
            var allowOwnerExitSignal = new ManualResetEventSlim(false);
            Exception ownerError = null;
            int ownerManagedThreadId = 0;

            var ownerThread = new Thread(() =>
            {
                try
                {
                    using (var ownerHandle = new Mutex(false, mutexName))
                    {
                        if (!ownerHandle.WaitOne(timeoutMilliseconds))
                            return;

                        ownerManagedThreadId = Thread.CurrentThread.ManagedThreadId;
                        ownerAcquiredSignal.Set();

                        allowOwnerExitSignal.Wait(timeoutMilliseconds);
                        // Thread exits while still owning the mutex. No ReleaseMutex call.
                    }
                }
                catch (Exception ex)
                {
                    ownerError = ex;
                    ownerAcquiredSignal.Set();
                }
            });

            ownerThread.IsBackground = true;
            ownerThread.Start();

            if (!ownerAcquiredSignal.Wait(timeoutMilliseconds))
            {
                allowOwnerExitSignal.Set();
                ownerThread.Join(timeoutMilliseconds);
                ownerAcquiredSignal.Dispose();
                allowOwnerExitSignal.Dispose();
                fixture.Dispose();
                throw new InvalidOperationException("Owner thread did not acquire the named mutex within timeout.");
            }

            fixture.OwnerAcquired = ownerManagedThreadId > 0;
            fixture.OwnerManagedThreadId = ownerManagedThreadId;

            allowOwnerExitSignal.Set();
            fixture.OwnerThreadTerminated = ownerThread.Join(timeoutMilliseconds);

            ownerAcquiredSignal.Dispose();
            allowOwnerExitSignal.Dispose();

            if (ownerError != null)
            {
                fixture.Dispose();
                throw new InvalidOperationException("Owner thread failed while constructing abandoned mutex.", ownerError);
            }

            if (!fixture.OwnerThreadTerminated)
            {
                fixture.Dispose();
                throw new InvalidOperationException("Owner thread did not terminate within timeout.");
            }

            return fixture;
        }

        public void Dispose()
        {
            if (_survivor != null)
            {
                _survivor.Dispose();
                _survivor = null;
            }
        }
    }
}
"@
    }

    function New-AbandonedNamedMutexFixture {
        param(
            [Parameter(Mandatory = $true)][string]$MutexName,
            [int]$TimeoutMilliseconds = 2000
        )

        Ensure-WowTestRuntimeLockTestTypes
        return [WowTest.RuntimeLockTestFixture]::CreateAbandonedNamedMutex($MutexName, $TimeoutMilliseconds)
    }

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
        $lockName = Get-RuntimeLockName
        $fixture = $null
        $lock = $null
        try {
            $fixture = New-AbandonedNamedMutexFixture -MutexName $lockName -TimeoutMilliseconds 2000
            $fixture.OwnerAcquired | Should Be $true
            $fixture.OwnerThreadTerminated | Should Be $true
            $fixture.OwnerManagedThreadId | Should BeGreaterThan 0

            $lock = Acquire-RuntimeLock -TimeoutMilliseconds 1000
            ($null -ne $lock) | Should Be $true
            $lock.abandoned | Should Be $true
        }
        finally {
            if ($lock) {
                Release-RuntimeLock -LockHandle $lock
            }
            if ($fixture) {
                $fixture.Dispose()
            }
        }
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
        (Test-Path -LiteralPath $runtimeActivePath) | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'status does not delete malformed runtime marker' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $runtimeActivePath = Get-RuntimeActiveRunPath
        Set-Content -LiteralPath $runtimeActivePath -Value '{ malformed-json' -Encoding UTF8

        $status = Invoke-WowTestStatus -RequestId 'malformed-runtime-owner-1'
        $status.status | Should Be 'not-found'
        (Test-Path -LiteralPath $runtimeActivePath) | Should Be $true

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

Describe 'wow-test owned client recovery boundaries' {
    function New-RecoveryRuntimeMarker {
        param(
            [Parameter(Mandatory = $true)][string]$RequestId,
            [string]$RunInstanceId = 'run-default-1',
            [int]$OwningPid = 1234,
            [int]$OwnedClientPid = 4321,
            [string]$OwnedClientPath = $null,
            [string]$State = 'runtime-teardown',
            [string]$ResultArtifactPath = $null,
            [bool]$RecoveredAbandonedMutex = $false
        )

        if ([string]::IsNullOrWhiteSpace($OwnedClientPath)) {
            $OwnedClientPath = Get-CanonicalClientPath
        }

        if ([string]::IsNullOrWhiteSpace($ResultArtifactPath)) {
            $ResultArtifactPath = Join-Path $env:TEMP ('result-' + [Guid]::NewGuid().ToString('N') + '.json')
        }

        return [ordered]@{
            requestId = $RequestId
            owningPid = $OwningPid
            state = $State
            startedUtc = [DateTime]::UtcNow.ToString('o')
            lastUpdatedUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = $ResultArtifactPath
            runInstanceId = $RunInstanceId
            lockName = (Get-RuntimeLockName)
            recoveredAbandonedMutex = $RecoveredAbandonedMutex
            ownedClientPid = $OwnedClientPid
            ownedClientPath = $OwnedClientPath
            ownedClientRecordedUtc = [DateTime]::UtcNow.ToString('o')
        }
    }

    function New-RecoveryScenarioFile {
        param(
            [Parameter(Mandatory = $true)][string]$Directory,
            [Parameter(Mandatory = $true)][string]$RequestId
        )

        $request = New-ScenarioRequest
        $request.requestId = $RequestId
        $request.runtime.server = 'not-required'
        $request.runtime.client = 'not-required'
        $request.runtime.cleanup = 'none'
        $request.runtime.loginPolicy = 'manual'

        return Write-TempScenarioRequest -Directory $Directory -Request $request
    }

    It 'persists owned client identity before keyboard-local login begins' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $calls = 0
        Mock Get-RuntimeState {
            $calls++
            if ($calls -eq 1) { return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'absent' }
            return New-RuntimeState -BnetState 'ready' -WorldState 'ready' -ClientState 'running'
        }
        $script:recoveryQueue = @(
            @(),
            @([pscustomobject]@{ Id = 10001; Path = (Get-CanonicalClientPath) }),
            @([pscustomobject]@{ Id = 10001; Path = (Get-CanonicalClientPath) })
        )
        Mock Get-ClientProcessMatchesByPath {
            $next = @($script:recoveryQueue[0])
            if ($script:recoveryQueue.Count -gt 1) {
                $script:recoveryQueue = @($script:recoveryQueue[1..($script:recoveryQueue.Count - 1)])
            }
            else {
                $script:recoveryQueue = @()
            }
            return $next
        }
        Mock Wait-ForReadiness { return $true }
        Mock Test-CharacterOnline { return [ordered]@{ state = 'online'; detail = 'ok' } }
        Mock Read-KeyboardLocalConfig {
            $script:KeyboardLocalPassword = 'redacted-password'
            return [ordered]@{ accountNameExpected = 'Test'; characterGuid = 8; characterName = 'Test'; loginSubmitDelayMilliseconds = 1; characterSelectDelaySeconds = 1; sessionTimeoutSeconds = 5; automationEnabled = $true; configPath = 'ignored' }
        }
        Mock Test-ProcessIdMatchesPath { return $true }

        $script:markerStateAtLoginStart = $null
        Mock Invoke-KeyboardLocalLogin {
            param($OwnedClientPid)
            $marker = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
            $script:markerStateAtLoginStart = [ordered]@{
                ownedClientPid = [int]$marker.ownedClientPid
                ownedClientPath = [string]$marker.ownedClientPath
                runInstanceId = [string]$marker.runInstanceId
                ownedClientRecordedUtc = [string]$marker.ownedClientRecordedUtc
                calledOwnedPid = [int]$OwnedClientPid
            }
            return $false
        }

        $request = New-ScenarioRequest
        $request.runtime.client = 'ensure-running'
        $request.runtime.cleanup = 'none'
        $request.runtime.loginPolicy = 'keyboard-local'
        $policy = Resolve-RuntimePolicy -Request $request -ServerOverride $null -ClientOverride $null -CleanupOverride $null -LoginOverride 'keyboard-local'
        $result = Invoke-MoveRoundTripScenario -Request $request -Policy $policy -TokenConfig ([ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }) -RuntimeAdapter (New-FakeRuntimeAdapter)

        $result.status | Should Be 'FAIL'
        [int]$script:markerStateAtLoginStart.ownedClientPid | Should Be 10001
        [int]$script:markerStateAtLoginStart.calledOwnedPid | Should Be 10001
        [string]$script:markerStateAtLoginStart.ownedClientPath | Should Be (Get-CanonicalClientPath)
        [string]::IsNullOrWhiteSpace([string]$script:markerStateAtLoginStart.runInstanceId) | Should Be $false
        [string]::IsNullOrWhiteSpace([string]$script:markerStateAtLoginStart.ownedClientRecordedUtc) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'persists owned client identity into runtime marker at ownership boundary' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $requestId = 'owned-boundary-1'
        $runInstanceId = 'run-boundary-1'
        $startedUtc = [DateTime]::UtcNow
        $resultArtifactPath = Join-Path $temp 'result.json'
        $clientPath = Get-CanonicalClientPath

        Write-RuntimeActiveRun -RequestId $requestId -OwningPid 9999 -State 'runtime-preparation' -StartedUtc $startedUtc -ResultArtifactPath $resultArtifactPath -RunInstanceId $runInstanceId -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $persistResult = Set-RuntimeOwnedClientIdentity -RequestId $requestId -OwningPid 9999 -ResultArtifactPath $resultArtifactPath -StartedUtc $startedUtc -RunInstanceId $runInstanceId -OwnedClientPid 4567 -OwnedClientPath $clientPath

        $persistResult.persisted | Should Be $true
        $active = Get-Content -LiteralPath (Get-RuntimeActiveRunPath) -Raw | ConvertFrom-Json
        [int]$active.ownedClientPid | Should Be 4567
        [string]$active.ownedClientPath | Should Be $clientPath
        [string]$active.ownedClientRecordedUtc | Should Not BeNullOrEmpty

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'ownership persistence fails closed when supplied run id is empty' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $requestId = 'owned-boundary-empty-run-1'
        $startedUtc = [DateTime]::UtcNow
        $resultArtifactPath = Join-Path $temp 'result.json'
        $clientPath = Get-CanonicalClientPath

        Write-RuntimeActiveRun -RequestId $requestId -OwningPid 9999 -State 'runtime-preparation' -StartedUtc $startedUtc -ResultArtifactPath $resultArtifactPath -RunInstanceId 'run-existing-1' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $persistResult = Set-RuntimeOwnedClientIdentity -RequestId $requestId -OwningPid 9999 -ResultArtifactPath $resultArtifactPath -StartedUtc $startedUtc -RunInstanceId '' -OwnedClientPid 4567 -OwnedClientPath $clientPath

        $persistResult.persisted | Should Be $false
        $persistResult.reason | Should Be 'runtime-marker-run-instance-missing'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'ownership persistence fails closed when marker run id is missing' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $requestId = 'owned-boundary-missing-marker-run-1'
        $startedUtc = [DateTime]::UtcNow
        $resultArtifactPath = Join-Path $temp 'result.json'
        $clientPath = Get-CanonicalClientPath
        $runtimePath = Get-RuntimeActiveRunPath

        Write-JsonFile -Path $runtimePath -Payload ([ordered]@{
            requestId = $requestId
            owningPid = 9999
            state = 'runtime-preparation'
            startedUtc = $startedUtc.ToString('o')
            lastUpdatedUtc = $startedUtc.ToString('o')
            resultArtifactPath = $resultArtifactPath
            runInstanceId = $null
            lockName = (Get-RuntimeLockName)
            recoveredAbandonedMutex = $false
        }) -Depth 10

        $persistResult = Set-RuntimeOwnedClientIdentity -RequestId $requestId -OwningPid 9999 -ResultArtifactPath $resultArtifactPath -StartedUtc $startedUtc -RunInstanceId 'run-required-1' -OwnedClientPid 4567 -OwnedClientPath $clientPath

        $persistResult.persisted | Should Be $false
        $persistResult.reason | Should Be 'runtime-marker-run-instance-missing'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'ownership persistence fails closed when marker run id mismatches supplied run id' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $requestId = 'owned-boundary-run-mismatch-1'
        $startedUtc = [DateTime]::UtcNow
        $resultArtifactPath = Join-Path $temp 'result.json'
        $clientPath = Get-CanonicalClientPath

        Write-RuntimeActiveRun -RequestId $requestId -OwningPid 9999 -State 'runtime-preparation' -StartedUtc $startedUtc -ResultArtifactPath $resultArtifactPath -RunInstanceId 'run-existing-2' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $persistResult = Set-RuntimeOwnedClientIdentity -RequestId $requestId -OwningPid 9999 -ResultArtifactPath $resultArtifactPath -StartedUtc $startedUtc -RunInstanceId 'run-required-2' -OwnedClientPid 4567 -OwnedClientPath $clientPath

        $persistResult.persisted | Should Be $false
        $persistResult.reason | Should Be 'runtime-marker-run-instance-mismatch'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'cleanup helper stops only path-verified persisted owned pid' {
        $script:ownedCleanupPids = @()
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds {
            param([int[]]$ProcessIds)
            $script:ownedCleanupPids = @($ProcessIds)
            return $true
        }

        $marker = [ordered]@{
            requestId = 'recover-stop-1'
            runInstanceId = 'run-stop-1'
            ownedClientPid = 7777
            ownedClientPath = (Get-CanonicalClientPath)
        }

        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-stop-1' -RunInstanceId 'run-stop-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $true
        $cleanup.stopped | Should Be $true
        $cleanup.reason | Should Be 'owned-client-stopped'
        $script:ownedCleanupPids | Should Be @(7777)
    }

    It 'cleanup helper accepts exact persisted pid and path for recovery evidence' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-proof-1' -RunInstanceId 'run-proof-1' -OwnedClientPid 9123 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-proof-1' -RunInstanceId 'run-proof-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $true
        $cleanup.stopped | Should Be $true
        [int]$cleanup.ownedClientPid | Should Be 9123
        [string]$cleanup.ownedClientPath | Should Be (Get-CanonicalClientPath)
    }

    It 'cleanup helper refuses stop when pid path verification fails' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $false }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = [ordered]@{
            requestId = 'recover-stop-2'
            runInstanceId = 'run-stop-2'
            ownedClientPid = 8888
            ownedClientPath = (Get-CanonicalClientPath)
        }

        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-stop-2' -RunInstanceId 'run-stop-2' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'owned-client-path-mismatch'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper stops nothing when runtime marker is missing' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-missing-marker-1' -RunInstanceId 'run-missing-marker-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $null
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-missing-or-malformed'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'cleanup helper stops nothing when request identity is missing from marker' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'placeholder-request-1' -RunInstanceId 'run-request-missing-1' -OwnedClientPid 9010 -OwnedClientPath (Get-CanonicalClientPath)
        $marker.requestId = $null
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-request-missing-1' -RunInstanceId 'run-request-missing-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-request-mismatch'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper stops nothing when request identity mismatches' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'other-request-1' -RunInstanceId 'run-request-mismatch-1' -OwnedClientPid 9011 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-request-mismatch-1' -RunInstanceId 'run-request-mismatch-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-request-mismatch'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper stops nothing when run identity is missing' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-run-missing-1' -RunInstanceId '' -OwnedClientPid 9012 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-run-missing-1' -RunInstanceId 'run-required-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-run-instance-mismatch'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper stops nothing when run identity mismatches' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-run-mismatch-1' -RunInstanceId 'run-other-1' -OwnedClientPid 9013 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-run-mismatch-1' -RunInstanceId 'run-required-2' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-run-instance-mismatch'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper does not stop any process when exact persisted pid cannot be path-verified' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $false }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-singleton-no-proof-1' -RunInstanceId 'run-singleton-no-proof-1' -OwnedClientPid 9014 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-singleton-no-proof-1' -RunInstanceId 'run-singleton-no-proof-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $false
        $cleanup.reason | Should Be 'owned-client-path-mismatch'
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper fails closed with bounded reason for malformed owned client path' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-path-invalid-1' -RunInstanceId 'run-path-invalid-1' -OwnedClientPid 9016 -OwnedClientPath 'C:\invalid|path\WoW.exe'
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-path-invalid-1' -RunInstanceId 'run-path-invalid-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker

        $cleanup.cleaned | Should Be $false
        $cleanup.stopped | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-owned-client-path-invalid'
        [int]$cleanup.ownedClientPid | Should Be 9016
        [string]$cleanup.ownedClientPath | Should Be 'C:\invalid|path\WoW.exe'
        Assert-MockCalled Test-ProcessIdMatchesPath -Scope It -Times 0
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper fails closed with bounded reason for malformed canonical client path' {
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-canonical-invalid-1' -RunInstanceId 'run-canonical-invalid-1' -OwnedClientPid 9017 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-canonical-invalid-1' -RunInstanceId 'run-canonical-invalid-1' -CanonicalClientPath 'C:\invalid<canonical>\WoW.exe' -TimeoutSeconds 10 -RuntimeMarker $marker

        $cleanup.cleaned | Should Be $false
        $cleanup.stopped | Should Be $false
        $cleanup.reason | Should Be 'runtime-marker-owned-client-path-invalid'
        [int]$cleanup.ownedClientPid | Should Be 9017
        [string]$cleanup.ownedClientPath | Should Be (Get-CanonicalClientPath)
        Assert-MockCalled Test-ProcessIdMatchesPath -Scope It -Times 0
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
    }

    It 'cleanup helper always targets only the exact persisted owned pid even with additional Firestorm processes present' {
        $script:cleanupPids = @()
        Mock Test-ProcessIdAlive { return $true }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds {
            param([int[]]$ProcessIds)
            $script:cleanupPids = @($ProcessIds)
            return $true
        }
        Mock Stop-RequestedProcesses { return $true }

        $marker = New-RecoveryRuntimeMarker -RequestId 'recover-multi-client-1' -RunInstanceId 'run-multi-client-1' -OwnedClientPid 9015 -OwnedClientPath (Get-CanonicalClientPath)
        $cleanup = Invoke-OwnedClientCleanupFromRuntimeMarker -RequestId 'recover-multi-client-1' -RunInstanceId 'run-multi-client-1' -CanonicalClientPath (Get-CanonicalClientPath) -TimeoutSeconds 10 -RuntimeMarker $marker
        $cleanup.cleaned | Should Be $true
        $script:cleanupPids | Should Be @(9015)
        Assert-MockCalled Stop-RequestedProcesses -Scope It -Times 0
    }

    It 'recover command clears markers only after verified cleanup success' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 4321) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $requestId = 'recover-success-1'
        $clientPath = Get-CanonicalClientPath
        $runtimePath = Get-RuntimeActiveRunPath
        $activePath = Get-ActiveStatusPath -RequestId $requestId

        Write-JsonFile -Path $runtimePath -Payload ([ordered]@{
            requestId = $requestId
            owningPid = 1234
            state = 'runtime-teardown'
            startedUtc = [DateTime]::UtcNow.ToString('o')
            lastUpdatedUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = (Join-Path $temp 'result.json')
            runInstanceId = 'run-recover-1'
            lockName = (Get-RuntimeLockName)
            recoveredAbandonedMutex = $false
            ownedClientPid = 4321
            ownedClientPath = $clientPath
            ownedClientRecordedUtc = [DateTime]::UtcNow.ToString('o')
        }) -Depth 10

        Write-JsonFile -Path $activePath -Payload ([ordered]@{
            requestId = $requestId
            processId = 1234
            state = 'waiting-for-character-session'
            characterGuid = 8
            startedUtc = [DateTime]::UtcNow.ToString('o')
            deadlineUtc = [DateTime]::UtcNow.AddMinutes(5).ToString('o')
            lastPollUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = (Join-Path $temp 'result.json')
        }) -Depth 8

        $recover = Invoke-WowTestRecoverOwnedClient -RequestId $requestId
        $recover.status | Should Be 'success'
        $recover.stopped | Should Be $true
        $recover.markersCleared | Should Be $true
        [int]$recover.ownedClientPid | Should Be 4321
        [string]$recover.ownedClientPath | Should Be $clientPath
        (Test-Path -LiteralPath $runtimePath) | Should Be $false
        (Test-Path -LiteralPath $activePath) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command leaves markers unchanged when ownership proof is uncertain' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 5678) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $false }
        Mock Stop-RequestedProcessIds { return $true }

        $requestId = 'recover-uncertain-1'
        $runtimePath = Get-RuntimeActiveRunPath

        Write-JsonFile -Path $runtimePath -Payload ([ordered]@{
            requestId = $requestId
            owningPid = 7654
            state = 'runtime-teardown'
            startedUtc = [DateTime]::UtcNow.ToString('o')
            lastUpdatedUtc = [DateTime]::UtcNow.ToString('o')
            resultArtifactPath = (Join-Path $temp 'result.json')
            runInstanceId = 'run-recover-2'
            lockName = (Get-RuntimeLockName)
            recoveredAbandonedMutex = $false
            ownedClientPid = 5678
            ownedClientPath = (Get-CanonicalClientPath)
            ownedClientRecordedUtc = [DateTime]::UtcNow.ToString('o')
        }) -Depth 10

        $recover = Invoke-WowTestRecoverOwnedClient -RequestId $requestId
        $recover.status | Should Be 'uncertain'
        $recover.markersCleared | Should Be $false
        (Test-Path -LiteralPath $runtimePath) | Should Be $true
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command returns uncertain and non-destructive result when marker is missing' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Stop-RequestedProcessIds { return $true }

        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-missing-1'
        $recover.status | Should Be 'uncertain'
        $recover.detail | Should Be 'runtime-marker-missing-or-malformed'
        $recover.stopped | Should Be $false
        $recover.markersCleared | Should Be $false
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command returns uncertain and non-destructive result when marker is malformed' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Stop-RequestedProcessIds { return $true }

        Set-Content -LiteralPath (Get-RuntimeActiveRunPath) -Value '{ not-json' -Encoding UTF8
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-malformed-1'
        $recover.status | Should Be 'uncertain'
        $recover.detail | Should Be 'runtime-marker-missing-or-malformed'
        $recover.stopped | Should Be $false
        $recover.markersCleared | Should Be $false
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command returns uncertain and non-destructive result when request identity mismatches' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Stop-RequestedProcessIds { return $true }

        Write-JsonFile -Path (Get-RuntimeActiveRunPath) -Payload (New-RecoveryRuntimeMarker -RequestId 'other-request-2' -RunInstanceId 'run-other-request-2') -Depth 10
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-request-mismatch-2'
        $recover.status | Should Be 'uncertain'
        $recover.detail | Should Be 'runtime-marker-request-mismatch'
        $recover.stopped | Should Be $false
        $recover.markersCleared | Should Be $false
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command returns uncertain when owner process is still alive and stops nothing' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 2468) { return $true }
            return $false
        }
        Mock Stop-RequestedProcessIds { return $true }

        Write-JsonFile -Path (Get-RuntimeActiveRunPath) -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-owner-alive-1' -RunInstanceId 'run-owner-alive-1' -OwningPid 2468) -Depth 10
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-owner-alive-1'
        $recover.status | Should Be 'uncertain'
        $recover.detail | Should Be 'runtime-owner-still-alive'
        $recover.markersCleared | Should Be $false
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command reports no owned client remains when persisted pid is already gone' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive { return $false }
        Mock Stop-RequestedProcessIds { return $true }

        Write-JsonFile -Path (Get-RuntimeActiveRunPath) -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-no-owned-left-1' -RunInstanceId 'run-no-owned-left-1' -OwningPid 1111 -OwnedClientPid 3333) -Depth 10
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-no-owned-left-1'
        $recover.status | Should Be 'success'
        $recover.detail | Should Be 'owned-client-already-stopped'
        $recover.stopped | Should Be $false
        $recover.markersCleared | Should Be $true
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0
        (Test-Path -LiteralPath (Get-RuntimeActiveRunPath)) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command returns uncertain and preserves marker when stop verification fails' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 8765) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $false }

        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-stop-fail-1' -RunInstanceId 'run-stop-fail-1' -OwningPid 5555 -OwnedClientPid 8765) -Depth 10
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-stop-fail-1'
        $recover.status | Should Be 'uncertain'
        $recover.detail | Should Be 'owned-client-stop-verification-failed'
        $recover.markersCleared | Should Be $false
        (Test-Path -LiteralPath $runtimePath) | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command returns uncertain and preserves marker when marker path is malformed' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 8766) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-path-invalid-2' -RunInstanceId 'run-path-invalid-2' -OwningPid 5556 -OwnedClientPid 8766 -OwnedClientPath 'C:\invalid|path\WoW.exe') -Depth 10
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-path-invalid-2'
        $recover.status | Should Be 'uncertain'
        $recover.detail | Should Be 'runtime-marker-owned-client-path-invalid'
        $recover.markersCleared | Should Be $false
        (Test-Path -LiteralPath $runtimePath) | Should Be $true
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'recover command is idempotent after successful cleanup' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 7001) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }

        Write-JsonFile -Path (Get-RuntimeActiveRunPath) -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-idempotent-1' -RunInstanceId 'run-idempotent-1' -OwningPid 3333 -OwnedClientPid 7001) -Depth 10
        $first = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-idempotent-1'
        $second = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-idempotent-1'

        $first.status | Should Be 'success'
        $first.markersCleared | Should Be $true
        $second.status | Should Be 'uncertain'
        $second.detail | Should Be 'runtime-marker-missing-or-malformed'
        $second.markersCleared | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'repeated uncertain recovery remains non-destructive and marker intact' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 7002) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $false }
        Mock Stop-RequestedProcessIds { return $true }

        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-repeat-uncertain-1' -RunInstanceId 'run-repeat-uncertain-1' -OwningPid 4444 -OwnedClientPid 7002) -Depth 10
        $first = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-repeat-uncertain-1'
        $second = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-repeat-uncertain-1'

        $first.status | Should Be 'uncertain'
        $second.status | Should Be 'uncertain'
        (Test-Path -LiteralPath $runtimePath) | Should Be $true
        Assert-MockCalled Stop-RequestedProcessIds -Scope It -Times 0

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'runtime marker state transitions preserve run and owned-client identity fields' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-preserve-1' -RunInstanceId 'run-preserve-1' -OwningPid 2222 -OwnedClientPid 6001 -OwnedClientPath (Get-CanonicalClientPath)) -Depth 10

        Set-RuntimeActiveRunState -RequestId 'recover-preserve-1' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result2.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-1' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $updated = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json

        [string]$updated.runInstanceId | Should Be 'run-preserve-1'
        [int]$updated.ownedClientPid | Should Be 6001
        [string]$updated.ownedClientPath | Should Be (Get-CanonicalClientPath)
        [string]::IsNullOrWhiteSpace([string]$updated.ownedClientRecordedUtc) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'abandoned-mutex transition preserves same-run owned-client identity fields' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-preserve-abandoned-1' -RunInstanceId 'run-preserve-abandoned-1' -OwningPid 2222 -OwnedClientPid 6002 -OwnedClientPath (Get-CanonicalClientPath) -RecoveredAbandonedMutex $true) -Depth 10

        Set-RuntimeActiveRunState -RequestId 'recover-preserve-abandoned-1' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result3.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-abandoned-1' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$true
        $updated = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json

        [int]$updated.ownedClientPid | Should Be 6002
        [string]$updated.ownedClientPath | Should Be (Get-CanonicalClientPath)
        [string]::IsNullOrWhiteSpace([string]$updated.ownedClientRecordedUtc) | Should Be $false

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'supplied lock and run values still preserve same-run ownership evidence' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        $lockName = Get-RuntimeLockName
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-preserve-supplied-1' -RunInstanceId 'run-preserve-supplied-1' -OwningPid 2222 -OwnedClientPid 6003 -OwnedClientPath (Get-CanonicalClientPath)) -Depth 10

        Set-RuntimeActiveRunState -RequestId 'recover-preserve-supplied-1' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result4.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-supplied-1' -LockName $lockName -RecoveredAbandonedMutex:$false
        $updated = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json

        [int]$updated.ownedClientPid | Should Be 6003
        [string]$updated.ownedClientPath | Should Be (Get-CanonicalClientPath)

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'marker transition does not import ownership from mismatched request id' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'other-request-preserve-1' -RunInstanceId 'run-preserve-target-1' -OwningPid 2222 -OwnedClientPid 6004 -OwnedClientPath (Get-CanonicalClientPath)) -Depth 10

        Set-RuntimeActiveRunState -RequestId 'recover-preserve-target-1' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result5.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-target-1' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $updated = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json

        $updated.requestId | Should Be 'recover-preserve-target-1'
        $updated.ownedClientPid | Should Be $null
        $updated.ownedClientPath | Should Be $null
        $updated.ownedClientRecordedUtc | Should Be $null

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'marker transition does not import ownership from mismatched run id' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-preserve-target-2' -RunInstanceId 'run-preserve-other-2' -OwningPid 2222 -OwnedClientPid 6005 -OwnedClientPath (Get-CanonicalClientPath)) -Depth 10

        Set-RuntimeActiveRunState -RequestId 'recover-preserve-target-2' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result6.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-target-2' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $updated = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json

        $updated.requestId | Should Be 'recover-preserve-target-2'
        $updated.ownedClientPid | Should Be $null
        $updated.ownedClientPath | Should Be $null
        $updated.ownedClientRecordedUtc | Should Be $null

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'marker transition does not import ownership from malformed existing marker' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        Set-Content -LiteralPath $runtimePath -Value '{ malformed-json' -Encoding UTF8

        Set-RuntimeActiveRunState -RequestId 'recover-preserve-target-3' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result7.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-target-3' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false
        $updated = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json

        $updated.requestId | Should Be 'recover-preserve-target-3'
        $updated.ownedClientPid | Should Be $null
        $updated.ownedClientPath | Should Be $null
        $updated.ownedClientRecordedUtc | Should Be $null

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'marker transition fails closed rather than erasing same-run ownership evidence' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }

        $startedUtc = [DateTime]::UtcNow
        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload ([ordered]@{
            requestId = 'recover-preserve-target-4'
            owningPid = 2222
            state = 'runtime-preparation'
            startedUtc = $startedUtc.ToString('o')
            lastUpdatedUtc = $startedUtc.ToString('o')
            resultArtifactPath = (Join-Path $temp 'result8.json')
            runInstanceId = 'run-preserve-target-4'
            lockName = (Get-RuntimeLockName)
            recoveredAbandonedMutex = $false
            ownedClientPid = 'not-an-int'
            ownedClientPath = (Get-CanonicalClientPath)
            ownedClientRecordedUtc = [DateTime]::UtcNow.ToString('o')
        }) -Depth 10

        { Set-RuntimeActiveRunState -RequestId 'recover-preserve-target-4' -OwningPid 2222 -StartedUtc $startedUtc -ResultArtifactPath (Join-Path $temp 'result8b.json') -State 'runtime-teardown' -RunInstanceId 'run-preserve-target-4' -LockName (Get-RuntimeLockName) -RecoveredAbandonedMutex:$false } | Should Throw 'RUNTIME: same-run ownership evidence overwrite blocked.'

        $stillThere = Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json
        [string]$stillThere.ownedClientPid | Should Be 'not-an-int'

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'ordinary run remains blocked by unresolved stale runtime marker' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Test-ProcessIdAlive { return $false }
        Mock Invoke-MoveRoundTripScenario {
            throw 'should-not-execute-with-stale-marker'
        }

        $runtimePath = Get-RuntimeActiveRunPath
        Write-JsonFile -Path $runtimePath -Payload (New-RecoveryRuntimeMarker -RequestId 'stale-blocker-1' -RunInstanceId 'run-stale-blocker-1' -OwningPid 9090 -OwnedClientPid 6060) -Depth 10

        $scenarioPath = New-RecoveryScenarioFile -Directory $temp -RequestId 'stale-blocked-run-1'
        { Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter) } | Should Throw 'RUNTIME: unresolved-stale-runtime-marker'
        Assert-MockCalled Invoke-MoveRoundTripScenario -Scope It -Times 0
        (Test-Path -LiteralPath $runtimePath) | Should Be $true

        Remove-Item -LiteralPath $temp -Recurse -Force
    }

    It 'ordinary run can proceed after verified recovery clears stale marker' {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp | Out-Null
        Mock Get-WowTestResultsDirectory { return $temp }
        Mock Read-TokenConfig {
            return [ordered]@{ endpoint = 'http://127.0.0.1:8787/wowtest/v1'; token = 'redacted-token' }
        }
        Mock Test-ProcessIdAlive {
            param([int]$ProcessId)
            if ($ProcessId -eq 8080) { return $true }
            return $false
        }
        Mock Test-ProcessIdMatchesPath { return $true }
        Mock Stop-RequestedProcessIds { return $true }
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

        Write-JsonFile -Path (Get-RuntimeActiveRunPath) -Payload (New-RecoveryRuntimeMarker -RequestId 'recover-then-run-1' -RunInstanceId 'run-recover-then-run-1' -OwningPid 4040 -OwnedClientPid 8080) -Depth 10
        $recover = Invoke-WowTestRecoverOwnedClient -RequestId 'recover-then-run-1'
        $recover.status | Should Be 'success'
        (Test-Path -LiteralPath (Get-RuntimeActiveRunPath)) | Should Be $false

        $scenarioPath = New-RecoveryScenarioFile -Directory $temp -RequestId 'run-after-recover-1'
        $run = Invoke-WowTestRun -JsonFile $scenarioPath -RuntimeAdapter (New-FakeRuntimeAdapter)
        $run.exitCode | Should Be 0
        Assert-MockCalled Invoke-MoveRoundTripScenario -Scope It -Times 1

        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}

Describe 'wow-test suite environment cleanup' {
    It 'restores prior existing WOW_TEST_TEST_MODE value after lifecycle completes' {
        $savedExists = Test-Path Env:\WOW_TEST_TEST_MODE
        $savedValue = $env:WOW_TEST_TEST_MODE

        try {
            $env:WOW_TEST_TEST_MODE = 'prior-value'
            $state = Enter-WowTestSuiteTestMode
            $env:WOW_TEST_TEST_MODE | Should Be '1'

            Exit-WowTestSuiteTestMode -State $state
            $env:WOW_TEST_TEST_MODE | Should Be 'prior-value'
        }
        finally {
            if ($savedExists) {
                $env:WOW_TEST_TEST_MODE = $savedValue
            }
            else {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
        }
    }

    It 'removes WOW_TEST_TEST_MODE after lifecycle when variable was absent before entry' {
        $savedExists = Test-Path Env:\WOW_TEST_TEST_MODE
        $savedValue = $env:WOW_TEST_TEST_MODE

        try {
            Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            $state = Enter-WowTestSuiteTestMode
            $env:WOW_TEST_TEST_MODE | Should Be '1'

            Exit-WowTestSuiteTestMode -State $state
            (Test-Path Env:\WOW_TEST_TEST_MODE) | Should Be $false
        }
        finally {
            if ($savedExists) {
                $env:WOW_TEST_TEST_MODE = $savedValue
            }
            else {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
        }
    }

    It 'cleanup helper is idempotent for existing prior value' {
        $savedExists = Test-Path Env:\WOW_TEST_TEST_MODE
        $savedValue = $env:WOW_TEST_TEST_MODE

        try {
            $env:WOW_TEST_TEST_MODE = 'original'
            $state = Enter-WowTestSuiteTestMode
            Exit-WowTestSuiteTestMode -State $state
            Exit-WowTestSuiteTestMode -State $state

            $env:WOW_TEST_TEST_MODE | Should Be 'original'
        }
        finally {
            if ($savedExists) {
                $env:WOW_TEST_TEST_MODE = $savedValue
            }
            else {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
        }
    }

    It 'cleanup helper is idempotent for previously absent value' {
        $savedExists = Test-Path Env:\WOW_TEST_TEST_MODE
        $savedValue = $env:WOW_TEST_TEST_MODE

        try {
            Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            $state = Enter-WowTestSuiteTestMode
            Exit-WowTestSuiteTestMode -State $state
            Exit-WowTestSuiteTestMode -State $state

            (Test-Path Env:\WOW_TEST_TEST_MODE) | Should Be $false
        }
        finally {
            if ($savedExists) {
                $env:WOW_TEST_TEST_MODE = $savedValue
            }
            else {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
        }
    }

    It 'Invoke-InWowTestSuiteTestMode restores state after scriptblock throws' {
        $savedExists = Test-Path Env:\WOW_TEST_TEST_MODE
        $savedValue = $env:WOW_TEST_TEST_MODE

        try {
            $env:WOW_TEST_TEST_MODE = 'baseline'

            { Invoke-InWowTestSuiteTestMode { throw 'boom' } } | Should Throw
            $env:WOW_TEST_TEST_MODE | Should Be 'baseline'
        }
        finally {
            if ($savedExists) {
                $env:WOW_TEST_TEST_MODE = $savedValue
            }
            else {
                Remove-Item Env:\WOW_TEST_TEST_MODE -ErrorAction SilentlyContinue
            }
        }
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
