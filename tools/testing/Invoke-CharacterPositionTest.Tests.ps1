Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptPath = Join-Path -Path $PSScriptRoot -ChildPath "Invoke-CharacterPositionTest.ps1"
. $scriptPath

function New-TestHarnessConfigFile {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [hashtable]$Overrides
    )

    $worldserverPath = Join-Path -Path $Directory -ChildPath "worldserver.conf"
    Set-Content -LiteralPath $worldserverPath -Value 'CharacterDatabaseInfo = "127.0.0.1;3306;u;p;characters"' -Encoding ASCII

    $config = [ordered]@{
        testName = "test-harness"
        worldserverConfPath = $worldserverPath
        mysqlPath = "mysql.exe"
        testCharacter = [ordered]@{ name = "UnitCharacter" }
        destination = [ordered]@{
            map = 0
            position_x = 1.0
            position_y = 2.0
            position_z = 3.0
            orientation = 0.0
        }
        epsilon = 0.001
        resultDirectory = (Join-Path -Path $Directory -ChildPath "results")
        recoveryDirectory = (Join-Path -Path $Directory -ChildPath "recovery")
    }

    if ($Overrides) {
        foreach ($k in $Overrides.Keys) {
            $config[$k] = $Overrides[$k]
        }
    }

    $configPath = Join-Path -Path $Directory -ChildPath "harness.config.local.json"
    ($config | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $configPath -Encoding UTF8
    return $configPath
}

Describe "Invoke-CharacterPositionTest harness" {
    It "secures defaults helper file ACL for current Windows user" {
        $dbInfo = [pscustomobject]@{
            Host = '127.0.0.1'
            Port = '3306'
            User = 'fake_user'
            Password = 'fake_password'
            Database = 'fake_db'
        }

        $path = New-MySqlDefaultsFile -DbInfo $dbInfo

        Test-Path -LiteralPath $path | Should Be $true

        $acl = Get-Acl -LiteralPath $path
        $acl.AreAccessRulesProtected | Should Be $true

        $allowed = @($acl.Access | Where-Object {
            $_.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Allow
        })
        @($allowed).Count | Should Be 1

        $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $allowed[0].IdentityReference.Value | Should Be $currentUser

        Remove-Item -LiteralPath $path -Force
    }

    It "uses ordinary epsilon comparison for coordinates" {
        Compare-WithinEpsilon -Expected 100.0 -Actual 100.0005 -Epsilon 0.001 | Should Be $true
        Compare-WithinEpsilon -Expected 100.0 -Actual 100.0020 -Epsilon 0.001 | Should Be $false
    }

    It "uses wraparound-aware orientation comparison" {
        $actual = (2.0 * [Math]::PI) - 0.0005
        Compare-OrientationWithinEpsilon -Expected 0.0 -Actual $actual -Epsilon 0.001 | Should Be $true
    }

    It "preflight-only does not execute mutation SQL" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-TestHarnessConfigFile -Directory $temp

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows {
            @([pscustomobject]@{
                guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 0;
                position_x = 1.0; position_y = 2.0; position_z = 3.0; orientation = 0.0;
                transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
            })
        }
        Mock Invoke-MySqlQuery { throw "Should not be called in preflight-only mode" }
        Mock Write-ResultArtifact { Join-Path $temp "result.json" }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath -PreflightOnly

        $outcome.ExitCode | Should Be 0
        $outcome.Result.phases.mutation.status | Should Be "skipped"
        Assert-MockCalled Invoke-MySqlQuery -Times 0 -Exactly

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "categorizes invalid finite numeric config as configuration failure" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $configPath = New-TestHarnessConfigFile -Directory $temp -Overrides @{
            destination = [ordered]@{
                map = 0
                position_x = "NaN"
                position_y = 2.0
                position_z = 3.0
                orientation = 0.0
            }
        }

        Mock Write-ResultArtifact { Join-Path $temp "result.json" }
        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath -PreflightOnly

        $outcome.ExitCode | Should Be 10
        $outcome.Result.category | Should Be "configuration-precondition-failure"

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "defaults testName when config omits it" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null

        $configPath = New-TestHarnessConfigFile -Directory $temp
        $configObj = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        $configObj.PSObject.Properties.Remove('testName')
        ($configObj | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $configPath -Encoding UTF8

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows {
            @([pscustomobject]@{
                guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 0;
                position_x = 1.0; position_y = 2.0; position_z = 3.0; orientation = 0.0;
                transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
            })
        }
        Mock Write-ResultArtifact { Join-Path $temp "result.json" }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath -PreflightOnly

        $outcome.ExitCode | Should Be 0
        $outcome.Result.testName | Should Be "character-position-lifecycle"

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "serializes artifactWrite as success on successful artifact write" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-TestHarnessConfigFile -Directory $temp

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows {
            @([pscustomobject]@{
                guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 0;
                position_x = 1.0; position_y = 2.0; position_z = 3.0; orientation = 0.0;
                transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
            })
        }
        Mock Write-ResultArtifact {
            param([string]$ResultDir, $Result)
            if (-not (Test-Path -LiteralPath $ResultDir)) {
                New-Item -ItemType Directory -Path $ResultDir | Out-Null
            }

            $path = Join-Path -Path $ResultDir -ChildPath ("result-{0}.json" -f $Result.runId)
            ($Result | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $path -Encoding UTF8
            $path
        }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath -PreflightOnly
        $artifact = Get-Content -LiteralPath $outcome.ResultArtifactPath -Raw | ConvertFrom-Json

        $outcome.ExitCode | Should Be 0
        $artifact.artifactWrite.status | Should Be "success"
        [string]::IsNullOrWhiteSpace($artifact.artifactWrite.path) | Should Be $false

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "keeps restoration failure precedence over earlier destination failure" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-TestHarnessConfigFile -Directory $temp

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        Set-Variable -Name readCount -Value 0 -Scope Script
        Set-Variable -Name sqlCount -Value 0 -Scope Script

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows {
            $script:readCount = $script:readCount + 1
            if ($script:readCount -eq 1) {
                return @([pscustomobject]@{
                    guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 0;
                    position_x = 1.0; position_y = 2.0; position_z = 3.0; orientation = 0.0;
                    transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
                })
            }

            return @([pscustomobject]@{
                guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 999;
                position_x = 123.0; position_y = 456.0; position_z = 789.0; orientation = 3.14;
                transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
            })
        }
        Mock Invoke-MySqlQuery {
            $script:sqlCount = $script:sqlCount + 1
            if ($script:sqlCount -eq 2) {
                throw "DB: query execution failed. restore boom"
            }
            @()
        }
        Mock Write-ResultArtifact { Join-Path $temp "result.json" }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath

        $outcome.ExitCode | Should Be 40
        $outcome.Result.category | Should Be "restoration-failure"
        $outcome.Result.phases.destinationVerification.status | Should Be "failed"
        $outcome.Result.phases.restoration.status | Should Be "failed"

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "attempts restoration after ambiguous mutation failure and removes snapshot only after verification" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-TestHarnessConfigFile -Directory $temp -Overrides @{
            destination = [ordered]@{
                map = 1
                position_x = 101.25
                position_y = 202.5
                position_z = 303.75
                orientation = 1.57
            }
        }

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        $recoveryDir = Join-Path $temp "recovery"
        Set-Variable -Name readCount -Value 0 -Scope Script
        Set-Variable -Name sqlCount -Value 0 -Scope Script
        Set-Variable -Name snapshotSeenDuringRestoreVerify -Value $false -Scope Script

        $original = [pscustomobject]@{
            guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 0;
            position_x = 1.0; position_y = 2.0; position_z = 3.0; orientation = 0.0;
            transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
        }
        $destination = [pscustomobject]@{
            guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 1;
            position_x = 101.25; position_y = 202.5; position_z = 303.75; orientation = 1.57;
            transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
        }

        Set-Variable -Name currentRow -Value $original -Scope Script

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows {
            $script:readCount = $script:readCount + 1

            if ($script:readCount -eq 1) {
                return @($original)
            }

            $snapshotFiles = @(Get-ChildItem -Path $recoveryDir -Filter 'snapshot-*.json' -ErrorAction SilentlyContinue)
            if (@($snapshotFiles).Count -eq 1 -and (Test-Path -LiteralPath $snapshotFiles[0].FullName)) {
                $script:snapshotSeenDuringRestoreVerify = $true
            }

            return @($script:currentRow)
        }
        Mock Invoke-MySqlQuery {
            $script:sqlCount = $script:sqlCount + 1
            if ($script:sqlCount -eq 1) {
                $script:currentRow = $destination
                throw "DB: query execution failed. ambiguous mutation failure"
            }

            if ($script:sqlCount -eq 2) {
                $script:currentRow = $original
            }

            @()
        }
        Mock Write-ResultArtifact { Join-Path $temp "result.json" }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath

        $outcome.ExitCode | Should Be 20
        $outcome.Result.category | Should Be "database-infrastructure-failure"
        $outcome.Result.phases.snapshot.status | Should Be "success"
        $outcome.Result.phases.mutation.status | Should Be "failed"
        $outcome.Result.phases.restoration.status | Should Be "success"
        $script:snapshotSeenDuringRestoreVerify | Should Be $true
        @(Get-ChildItem -Path $recoveryDir -Filter 'snapshot-*.json' -ErrorAction SilentlyContinue).Count | Should Be 0

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "deletes defaults file in finally" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-TestHarnessConfigFile -Directory $temp

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows { @() }
        Mock Write-ResultArtifact { Join-Path $temp "result.json" }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath -PreflightOnly

        $outcome.ExitCode | Should Be 10
        (Test-Path -LiteralPath $defaultsPath) | Should Be $false

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }

    It "maps result-artifact write failures to infrastructure when lifecycle otherwise succeeded" {
        $temp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $temp | Out-Null
        $configPath = New-TestHarnessConfigFile -Directory $temp

        $defaultsPath = Join-Path $temp "defaults.cnf"
        Set-Content -LiteralPath $defaultsPath -Value "[client]" -Encoding ASCII

        Mock Assert-WorldserverStopped { }
        Mock Get-CharacterDbInfoFromWorldserverConf { [pscustomobject]@{ Host='h'; Port='3306'; User='u'; Password='p'; Database='d' } }
        Mock New-MySqlDefaultsFile { $defaultsPath }
        Mock Get-CharacterRows {
            @([pscustomobject]@{
                guid = [UInt64]1; name = 'UnitCharacter'; online = 0; map = 0;
                position_x = 1.0; position_y = 2.0; position_z = 3.0; orientation = 0.0;
                transguid = [UInt64]0; taxi_path = ''; instance_id = [UInt64]0
            })
        }
        Mock Write-ResultArtifact { throw "Cannot write artifact" }

        $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $configPath -PreflightOnly

        $outcome.ExitCode | Should Be 20
        $outcome.Result.category | Should Be "database-infrastructure-failure"
        $outcome.Result.primaryOutcome.category | Should Be "success"

        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    }
}
