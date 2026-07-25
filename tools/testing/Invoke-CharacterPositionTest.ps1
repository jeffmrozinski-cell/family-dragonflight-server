[CmdletBinding()]
param(
    [string]$ConfigPath = "tools/testing/harness.config.local.json",
    [switch]$PreflightOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ExitCodes = @{
    Success = 0
    ConfigPreconditionFailure = 10
    DatabaseInfrastructureFailure = 20
    DestinationAssertionFailure = 30
    RestorationFailure = 40
    UnexpectedFailure = 50
}

function Resolve-AbsolutePath {
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path)) {
        return [System.IO.Path]::GetFullPath($Path)
    }

    return [System.IO.Path]::GetFullPath((Join-Path -Path (Get-Location) -ChildPath $Path))
}

function ConvertTo-SqlString {
    param([Parameter(Mandatory = $true)][string]$Value)
    return $Value.Replace("'", "''")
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

function ConvertTo-FiniteInt {
    param(
        [Parameter(Mandatory = $true)]$Value,
        [Parameter(Mandatory = $true)][string]$FieldName
    )

    $parsed = ConvertTo-FiniteDouble -Value $Value -FieldName $FieldName
    if ($parsed -ne [math]::Truncate($parsed)) {
        throw "CONFIG: $FieldName must be an integer."
    }

    if ($parsed -lt [int]::MinValue -or $parsed -gt [int]::MaxValue) {
        throw "CONFIG: $FieldName is out of range for Int32."
    }

    return [int]$parsed
}

function Normalize-AngleRadians {
    param([double]$Value)

    $twoPi = 2.0 * [Math]::PI
    $normalized = $Value % $twoPi
    if ($normalized -lt 0) {
        $normalized += $twoPi
    }

    return $normalized
}

function Compare-WithinEpsilon {
    param(
        [double]$Expected,
        [double]$Actual,
        [double]$Epsilon
    )

    return [Math]::Abs($Expected - $Actual) -le $Epsilon
}

function Compare-OrientationWithinEpsilon {
    param(
        [double]$Expected,
        [double]$Actual,
        [double]$Epsilon
    )

    $expectedNorm = Normalize-AngleRadians -Value $Expected
    $actualNorm = Normalize-AngleRadians -Value $Actual
    $delta = [Math]::Abs($expectedNorm - $actualNorm)
    $twoPi = 2.0 * [Math]::PI

    if ($delta -gt [Math]::PI) {
        $delta = $twoPi - $delta
    }

    return $delta -le $Epsilon
}

function Initialize-PhaseResult {
    return [ordered]@{
        preflight = [ordered]@{ status = "not-started"; detail = $null }
        snapshot = [ordered]@{ status = "not-started"; detail = $null }
        mutation = [ordered]@{ status = "not-started"; detail = $null }
        destinationVerification = [ordered]@{ status = "not-started"; detail = $null }
        restoration = [ordered]@{ status = "not-started"; detail = $null }
    }
}

function Set-PhaseResult {
    param(
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Result,
        [Parameter(Mandatory = $true)][string]$Phase,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Detail
    )

    $Result.phases[$Phase] = [ordered]@{
        status = $Status
        detail = $Detail
    }
}

function Get-CharacterDbInfoFromWorldserverConf {
    param([Parameter(Mandatory = $true)][string]$WorldserverConfPath)

    if (-not (Test-Path -LiteralPath $WorldserverConfPath)) {
        throw "CONFIG: worldserver.conf not found at configured path."
    }

    $line = Get-Content -LiteralPath $WorldserverConfPath | Where-Object {
        ($_ -notmatch '^\s*#') -and ($_ -match '^\s*CharacterDatabaseInfo\s*=')
    } | Select-Object -First 1

    if (-not $line) {
        throw "CONFIG: CharacterDatabaseInfo was not found in worldserver.conf."
    }

    $match = [regex]::Match($line, '^\s*CharacterDatabaseInfo\s*=\s*"([^"]+)"')
    if (-not $match.Success) {
        throw "CONFIG: CharacterDatabaseInfo format is invalid."
    }

    $parts = $match.Groups[1].Value.Split(';')
    if ($parts.Count -lt 5) {
        throw "CONFIG: CharacterDatabaseInfo must have at least host;port;user;password;database."
    }

    return [pscustomobject]@{
        Host = $parts[0]
        Port = $parts[1]
        User = $parts[2]
        Password = $parts[3]
        Database = $parts[4]
    }
}

function Protect-FileForCurrentUser {
    param([Parameter(Mandatory = $true)][string]$FilePath)

    try {
        $acl = Get-Acl -LiteralPath $FilePath
        $acl.SetAccessRuleProtection($true, $false)

        foreach ($rule in @($acl.Access)) {
            [void]$acl.RemoveAccessRuleAll($rule)
        }

        $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $allow = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $user,
            [System.Security.AccessControl.FileSystemRights]::FullControl,
            [System.Security.AccessControl.AccessControlType]::Allow
        )
        [void]$acl.AddAccessRule($allow)
        Set-Acl -LiteralPath $FilePath -AclObject $acl

        $verify = Get-Acl -LiteralPath $FilePath
        $allowed = @($verify.Access | Where-Object {
            $_.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Allow
        })

        if (@($allowed).Count -ne 1) {
            throw "Defaults file ACL contains unexpected allow entries."
        }

        $entry = $allowed[0]
        if ($entry.IdentityReference.Value -ne $user) {
            throw "Defaults file ACL allow entry is not restricted to current user."
        }

        $canRead = ($entry.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::ReadData) -ne 0
        if (-not $canRead) {
            throw "Defaults file ACL does not grant read access to current user."
        }
    }
    catch {
        throw "DB: failed to restrict temporary defaults file ACL: $($_.Exception.Message)"
    }
}

function New-MySqlDefaultsFile {
    param([Parameter(Mandatory = $true)]$DbInfo)

    $tmp = New-TemporaryFile

    try {
        # Ensure file exists and is empty before any credential write.
        Set-Content -LiteralPath $tmp.FullName -Value "" -Encoding ASCII
        Protect-FileForCurrentUser -FilePath $tmp.FullName

        $content = @(
            "[client]",
            "host=$($DbInfo.Host)",
            "port=$($DbInfo.Port)",
            "user=$($DbInfo.User)",
            "password=$($DbInfo.Password)",
            "database=$($DbInfo.Database)"
        ) -join [Environment]::NewLine

        Set-Content -LiteralPath $tmp.FullName -Value $content -Encoding ASCII
        return $tmp.FullName
    }
    catch {
        if (Test-Path -LiteralPath $tmp.FullName) {
            Remove-Item -LiteralPath $tmp.FullName -Force
        }

        throw
    }
}

function Invoke-MySqlQuery {
    param(
        [Parameter(Mandatory = $true)][string]$MySqlExe,
        [Parameter(Mandatory = $true)][string]$DefaultsFile,
        [Parameter(Mandatory = $true)][string]$Sql
    )

    if (-not (Get-Command $MySqlExe -ErrorAction SilentlyContinue)) {
        throw "DB: mysql.exe was not found on PATH."
    }

    $args = @(
        "--defaults-extra-file=$DefaultsFile",
        "--batch",
        "--raw",
        "--skip-column-names",
        "--silent",
        "-e",
        $Sql
    )

    $raw = & $MySqlExe @args 2>&1
    if ($LASTEXITCODE -ne 0) {
        $message = ($raw | Out-String).Trim()
        if ([string]::IsNullOrWhiteSpace($message)) {
            $message = "mysql.exe returned a non-zero exit code."
        }

        throw "DB: query execution failed. $message"
    }

    if (-not $raw) {
        return @()
    }

    $lines = @($raw | ForEach-Object { $_.ToString() })
    return @($lines | Where-Object { $_ -ne "" })
}

function Get-CharacterRows {
    param(
        [Parameter(Mandatory = $true)][string]$MySqlExe,
        [Parameter(Mandatory = $true)][string]$DefaultsFile,
        [Parameter(Mandatory = $true)][string]$WhereClause
    )

    $sql = @"
SELECT
    guid,
    name,
    online,
    map,
    position_x,
    position_y,
    position_z,
    orientation,
    transguid,
    IFNULL(taxi_path, ''),
    IFNULL(instance_id, 0)
FROM characters
WHERE $WhereClause;
"@

    $lines = Invoke-MySqlQuery -MySqlExe $MySqlExe -DefaultsFile $DefaultsFile -Sql $sql
    $rows = @()

    foreach ($line in $lines) {
        $cols = $line -split "`t", -1
        if ($cols.Count -lt 11) {
            throw "DB: unexpected result shape while reading character data."
        }

        $rows += [pscustomobject]@{
            guid = [UInt64]$cols[0]
            name = $cols[1]
            online = [int]$cols[2]
            map = [int]$cols[3]
            position_x = [double]$cols[4]
            position_y = [double]$cols[5]
            position_z = [double]$cols[6]
            orientation = [double]$cols[7]
            transguid = [UInt64]$cols[8]
            taxi_path = $cols[9]
            instance_id = [UInt64]$cols[10]
        }
    }

    return @($rows)
}

function Assert-WorldserverStopped {
    $process = Get-Process -Name "worldserver" -ErrorAction SilentlyContinue
    if ($process) {
        throw "CONFIG: worldserver must be stopped before this test runs."
    }
}

function Assert-CharacterFixture {
    param([Parameter(Mandatory = $true)]$Character)

    if ($Character.online -ne 0) {
        throw "CONFIG: target character must be offline (online = 0)."
    }

    if ($Character.transguid -ne 0) {
        throw "CONFIG: fixture rejected because character is on a transport (transguid != 0)."
    }

    if (-not [string]::IsNullOrWhiteSpace($Character.taxi_path)) {
        throw "CONFIG: fixture rejected because character has an active taxi path."
    }

    if ($Character.instance_id -ne 0) {
        throw "CONFIG: fixture rejected because character is in an instance (instance_id != 0)."
    }
}

function Write-ResultArtifact {
    param(
        [Parameter(Mandatory = $true)][string]$ResultDir,
        [Parameter(Mandatory = $true)]$Result
    )

    if (-not (Test-Path -LiteralPath $ResultDir)) {
        New-Item -ItemType Directory -Path $ResultDir | Out-Null
    }

    $resultPath = Join-Path -Path $ResultDir -ChildPath ("result-{0}.json" -f $Result.runId)
    $json = $Result | ConvertTo-Json -Depth 10
    Set-Content -LiteralPath $resultPath -Value $json -Encoding UTF8
    return $resultPath
}

function Invoke-CharacterPositionTestHarness {
    param(
        [Parameter(Mandatory = $true)][string]$ConfigPath,
        [switch]$PreflightOnly
    )

    $startUtc = (Get-Date).ToUniversalTime()
    $runId = [Guid]::NewGuid().ToString("N")
    $exitCode = $ExitCodes.UnexpectedFailure
    $defaultsFilePath = $null
    $recoveryFilePath = $null
    $resultArtifactPath = $null
    $config = $null
    $mysqlExe = "mysql.exe"
    $mutationAttempted = $false
    $snapshotCaptured = $false
    $restorationVerified = $false
    $mutationConclusiveNoChange = $false

    $result = [ordered]@{
        testName = $null
        runId = $runId
        startedUtc = $startUtc.ToString("o")
        completedUtc = $null
        mode = if ($PreflightOnly) { "preflight-only" } else { "full" }
        category = $null
        success = $false
        message = $null
        character = $null
        destination = $null
        epsilon = $null
        snapshotFields = @("map", "position_x", "position_y", "position_z", "orientation")
        recoveryArtifactRetained = $false
        recoveryArtifactPath = $null
        phases = Initialize-PhaseResult
        primaryOutcome = $null
        artifactWrite = [ordered]@{ status = "not-started"; detail = $null; path = $null }
    }

    try {
        Set-PhaseResult -Result $result -Phase "preflight" -Status "running" -Detail "Starting config and fixture validation."

        $configAbsolutePath = Resolve-AbsolutePath -Path $ConfigPath
        if (-not (Test-Path -LiteralPath $configAbsolutePath)) {
            throw "CONFIG: config file not found at $configAbsolutePath"
        }

        $config = Get-Content -LiteralPath $configAbsolutePath -Raw | ConvertFrom-Json

        if (-not $config.worldserverConfPath) {
            throw "CONFIG: worldserverConfPath is required."
        }

        if (-not $config.testCharacter) {
            throw "CONFIG: testCharacter is required."
        }

        if (-not $config.destination) {
            throw "CONFIG: destination is required."
        }

        $guidProperty = $config.testCharacter.PSObject.Properties["guid"]
        $nameProperty = $config.testCharacter.PSObject.Properties["name"]
        $guidValue = if ($guidProperty) { $guidProperty.Value } else { $null }
        $nameValue = if ($nameProperty) { $nameProperty.Value } else { $null }

        $charByGuid = $null -ne $guidValue -and ($guidValue.ToString().Trim() -ne "")
        $charByName = $null -ne $nameValue -and ($nameValue.ToString().Trim() -ne "")

        if ($charByGuid -eq $charByName) {
            throw "CONFIG: configure exactly one of testCharacter.guid or testCharacter.name."
        }

        $destinationMap = ConvertTo-FiniteInt -Value $config.destination.map -FieldName "destination.map"
        $destinationX = ConvertTo-FiniteDouble -Value $config.destination.position_x -FieldName "destination.position_x"
        $destinationY = ConvertTo-FiniteDouble -Value $config.destination.position_y -FieldName "destination.position_y"
        $destinationZ = ConvertTo-FiniteDouble -Value $config.destination.position_z -FieldName "destination.position_z"
        $destinationOrientation = ConvertTo-FiniteDouble -Value $config.destination.orientation -FieldName "destination.orientation"

        $epsilon = if ($null -ne $config.epsilon) {
            ConvertTo-FiniteDouble -Value $config.epsilon -FieldName "epsilon"
        }
        else {
            0.0001
        }

        if ($epsilon -le 0) {
            throw "CONFIG: epsilon must be greater than zero."
        }

        $testNameProperty = $config.PSObject.Properties["testName"]
        $testNameValue = if ($testNameProperty) { $testNameProperty.Value } else { $null }

        if ($null -ne $testNameValue -and -not [string]::IsNullOrWhiteSpace($testNameValue.ToString())) {
            $result.testName = $testNameValue.ToString()
        }
        else {
            $result.testName = "character-position-lifecycle"
        }
        $result.epsilon = $epsilon
        $result.destination = [ordered]@{
            map = $destinationMap
            position_x = $destinationX
            position_y = $destinationY
            position_z = $destinationZ
            orientation = $destinationOrientation
        }

        Assert-WorldserverStopped

        $worldserverConfAbsolutePath = Resolve-AbsolutePath -Path $config.worldserverConfPath
        $dbInfo = Get-CharacterDbInfoFromWorldserverConf -WorldserverConfPath $worldserverConfAbsolutePath

        if ($config.mysqlPath -and -not [string]::IsNullOrWhiteSpace($config.mysqlPath.ToString())) {
            $mysqlExe = $config.mysqlPath.ToString()
        }

        $defaultsFilePath = New-MySqlDefaultsFile -DbInfo $dbInfo

        $whereClause = if ($charByGuid) {
            "guid = {0}" -f ([UInt64]$guidValue)
        }
        else {
            "name = '{0}'" -f (ConvertTo-SqlString -Value $nameValue)
        }

        $rows = Get-CharacterRows -MySqlExe $mysqlExe -DefaultsFile $defaultsFilePath -WhereClause $whereClause
        $rowCount = @($rows).Count
        if ($rowCount -ne 1) {
            throw "CONFIG: expected exactly one character match but found $rowCount."
        }

        $character = $rows[0]
        Assert-CharacterFixture -Character $character

        $result.character = [ordered]@{
            guid = $character.guid
            name = $character.name
        }

        Set-PhaseResult -Result $result -Phase "preflight" -Status "success" -Detail "Config and fixture validation succeeded."

        if ($PreflightOnly) {
            Set-PhaseResult -Result $result -Phase "snapshot" -Status "skipped" -Detail "Preflight-only mode."
            Set-PhaseResult -Result $result -Phase "mutation" -Status "skipped" -Detail "Preflight-only mode."
            Set-PhaseResult -Result $result -Phase "destinationVerification" -Status "skipped" -Detail "Preflight-only mode."
            Set-PhaseResult -Result $result -Phase "restoration" -Status "skipped" -Detail "Preflight-only mode."

            $result.category = "success"
            $result.success = $true
            $result.message = "Preflight checks succeeded. No mutation was performed."
            $exitCode = $ExitCodes.Success
        }
        else {
            Set-PhaseResult -Result $result -Phase "snapshot" -Status "running" -Detail "Capturing pre-mutation snapshot."

            $snapshot = [ordered]@{
                map = $character.map
                position_x = $character.position_x
                position_y = $character.position_y
                position_z = $character.position_z
                orientation = $character.orientation
            }

            $recoveryDir = if ($config.recoveryDirectory) { $config.recoveryDirectory } else { "tools/testing/recovery" }
            $recoveryDirAbsolutePath = Resolve-AbsolutePath -Path $recoveryDir
            if (-not (Test-Path -LiteralPath $recoveryDirAbsolutePath)) {
                New-Item -ItemType Directory -Path $recoveryDirAbsolutePath | Out-Null
            }

            $recoveryFilePath = Join-Path -Path $recoveryDirAbsolutePath -ChildPath ("snapshot-{0}.json" -f $runId)
            $snapshotJson = [ordered]@{
                runId = $runId
                character = $result.character
                fields = $snapshot
            } | ConvertTo-Json -Depth 6
            Set-Content -LiteralPath $recoveryFilePath -Value $snapshotJson -Encoding UTF8
            $snapshotCaptured = $true
            Set-PhaseResult -Result $result -Phase "snapshot" -Status "success" -Detail "Snapshot written."

            Set-PhaseResult -Result $result -Phase "mutation" -Status "running" -Detail "Updating target position fields."

            $dest = $result.destination
            $updateSql = @"
UPDATE characters
SET
    map = $($dest.map),
    position_x = $($dest.position_x.ToString([System.Globalization.CultureInfo]::InvariantCulture)),
    position_y = $($dest.position_y.ToString([System.Globalization.CultureInfo]::InvariantCulture)),
    position_z = $($dest.position_z.ToString([System.Globalization.CultureInfo]::InvariantCulture)),
    orientation = $($dest.orientation.ToString([System.Globalization.CultureInfo]::InvariantCulture))
WHERE guid = $($character.guid)
LIMIT 1;
"@

            $mutationAttempted = $true
            Invoke-MySqlQuery -MySqlExe $mysqlExe -DefaultsFile $defaultsFilePath -Sql $updateSql | Out-Null
            Set-PhaseResult -Result $result -Phase "mutation" -Status "success" -Detail "Mutation statement executed."

            Set-PhaseResult -Result $result -Phase "destinationVerification" -Status "running" -Detail "Verifying destination values."

            $postRows = Get-CharacterRows -MySqlExe $mysqlExe -DefaultsFile $defaultsFilePath -WhereClause ("guid = {0}" -f $character.guid)
            if (@($postRows).Count -ne 1) {
                throw "DB: failed to load character after mutation."
            }

            $post = $postRows[0]
            $mapMatches = ($post.map -eq $dest.map)
            $xMatches = Compare-WithinEpsilon -Expected $dest.position_x -Actual $post.position_x -Epsilon $epsilon
            $yMatches = Compare-WithinEpsilon -Expected $dest.position_y -Actual $post.position_y -Epsilon $epsilon
            $zMatches = Compare-WithinEpsilon -Expected $dest.position_z -Actual $post.position_z -Epsilon $epsilon
            $oMatches = Compare-OrientationWithinEpsilon -Expected $dest.orientation -Actual $post.orientation -Epsilon $epsilon

            if (-not ($mapMatches -and $xMatches -and $yMatches -and $zMatches -and $oMatches)) {
                throw "ASSERT: destination verification failed (map exact; x/y/z within epsilon; orientation wraparound-aware)."
            }

            Set-PhaseResult -Result $result -Phase "destinationVerification" -Status "success" -Detail "Destination verified."

            $result.category = "success"
            $result.success = $true
            $result.message = "Mutation and destination verification succeeded."
            $exitCode = $ExitCodes.Success
        }
    }
    catch {
        $text = $_.Exception.Message

        if ($result.phases.preflight.status -eq "running") {
            Set-PhaseResult -Result $result -Phase "preflight" -Status "failed" -Detail $text
        }
        elseif ($result.phases.snapshot.status -eq "running") {
            Set-PhaseResult -Result $result -Phase "snapshot" -Status "failed" -Detail $text
        }
        elseif ($result.phases.mutation.status -eq "running") {
            Set-PhaseResult -Result $result -Phase "mutation" -Status "failed" -Detail $text
        }
        elseif ($result.phases.destinationVerification.status -eq "running") {
            Set-PhaseResult -Result $result -Phase "destinationVerification" -Status "failed" -Detail $text
        }

        if ($text -like "CONFIG:*") {
            $result.category = "configuration-precondition-failure"
            $result.message = $text.Substring(7).Trim()
            $exitCode = $ExitCodes.ConfigPreconditionFailure
        }
        elseif ($text -like "DB:*") {
            $result.category = "database-infrastructure-failure"
            $result.message = $text.Substring(3).Trim()
            $exitCode = $ExitCodes.DatabaseInfrastructureFailure
        }
        elseif ($text -like "ASSERT:*") {
            $result.category = "destination-assertion-failure"
            $result.message = $text.Substring(7).Trim()
            $exitCode = $ExitCodes.DestinationAssertionFailure
        }
        else {
            $result.category = "unexpected-failure"
            $result.message = $text
            $exitCode = $ExitCodes.UnexpectedFailure
        }
    }
    finally {
        if ($snapshotCaptured -and $mutationAttempted -and $null -ne $recoveryFilePath) {
            Set-PhaseResult -Result $result -Phase "restoration" -Status "running" -Detail "Restoring original position fields."

            try {
                $recoveryPayload = Get-Content -LiteralPath $recoveryFilePath -Raw | ConvertFrom-Json
                $fields = $recoveryPayload.fields

                $restoreSql = @"
UPDATE characters
SET
    map = $([int]$fields.map),
    position_x = $(([double]$fields.position_x).ToString([System.Globalization.CultureInfo]::InvariantCulture)),
    position_y = $(([double]$fields.position_y).ToString([System.Globalization.CultureInfo]::InvariantCulture)),
    position_z = $(([double]$fields.position_z).ToString([System.Globalization.CultureInfo]::InvariantCulture)),
    orientation = $(([double]$fields.orientation).ToString([System.Globalization.CultureInfo]::InvariantCulture))
WHERE guid = $([UInt64]$recoveryPayload.character.guid)
LIMIT 1;
"@

                Invoke-MySqlQuery -MySqlExe $mysqlExe -DefaultsFile $defaultsFilePath -Sql $restoreSql | Out-Null

                $verifyRestore = Get-CharacterRows -MySqlExe $mysqlExe -DefaultsFile $defaultsFilePath -WhereClause ("guid = {0}" -f ([UInt64]$recoveryPayload.character.guid))
                if (@($verifyRestore).Count -ne 1) {
                    throw "DB: restore verification readback failed."
                }

                $row = $verifyRestore[0]
                $epsilonToUse = if ($null -ne $result.epsilon) { [double]$result.epsilon } else { 0.0001 }
                $mapRestored = ($row.map -eq [int]$fields.map)
                $xRestored = Compare-WithinEpsilon -Expected ([double]$fields.position_x) -Actual $row.position_x -Epsilon $epsilonToUse
                $yRestored = Compare-WithinEpsilon -Expected ([double]$fields.position_y) -Actual $row.position_y -Epsilon $epsilonToUse
                $zRestored = Compare-WithinEpsilon -Expected ([double]$fields.position_z) -Actual $row.position_z -Epsilon $epsilonToUse
                $oRestored = Compare-OrientationWithinEpsilon -Expected ([double]$fields.orientation) -Actual $row.orientation -Epsilon $epsilonToUse

                if (-not ($mapRestored -and $xRestored -and $yRestored -and $zRestored -and $oRestored)) {
                    throw "DB: restore verification mismatch."
                }

                $restorationVerified = $true
                Set-PhaseResult -Result $result -Phase "restoration" -Status "success" -Detail "Restoration verified."
            }
            catch {
                $detail = $_.Exception.Message
                Set-PhaseResult -Result $result -Phase "restoration" -Status "failed" -Detail $detail

                $result.category = "restoration-failure"
                $result.success = $false
                $result.message = "Restoration failed after mutation: $detail"
                $exitCode = $ExitCodes.RestorationFailure
                $result.recoveryArtifactRetained = $true
                $result.recoveryArtifactPath = $recoveryFilePath
            }
        }
        elseif ($snapshotCaptured -and -not $mutationAttempted) {
            $mutationConclusiveNoChange = $true
            Set-PhaseResult -Result $result -Phase "restoration" -Status "skipped" -Detail "Mutation not attempted; no database change possible."
        }
        elseif ($result.phases.restoration.status -eq "not-started") {
            Set-PhaseResult -Result $result -Phase "restoration" -Status "skipped" -Detail "No mutation applied."
        }

        if ($mutationAttempted -and $result.phases.destinationVerification.status -eq "not-started") {
            Set-PhaseResult -Result $result -Phase "destinationVerification" -Status "failed" -Detail "Destination verification did not complete."
        }

        if (($restorationVerified -or $mutationConclusiveNoChange) -and -not $result.recoveryArtifactRetained -and $null -ne $recoveryFilePath -and (Test-Path -LiteralPath $recoveryFilePath)) {
            Remove-Item -LiteralPath $recoveryFilePath -Force
        }

        if ($null -ne $defaultsFilePath -and (Test-Path -LiteralPath $defaultsFilePath)) {
            Remove-Item -LiteralPath $defaultsFilePath -Force
        }

        if ($exitCode -eq $ExitCodes.Success -and -not $result.success) {
            $result.success = $true
        }

        $result.completedUtc = (Get-Date).ToUniversalTime().ToString("o")
        $result.primaryOutcome = [ordered]@{
            category = $result.category
            success = $result.success
            message = $result.message
            exitCode = $exitCode
        }

        $resultDir = if ($config -and $config.resultDirectory) { $config.resultDirectory } else { "tools/testing/results" }

        try {
            $resultDirAbsolute = Resolve-AbsolutePath -Path $resultDir
            $plannedArtifactPath = Join-Path -Path $resultDirAbsolute -ChildPath ("result-{0}.json" -f $result.runId)
            $result.artifactWrite = [ordered]@{ status = "success"; detail = $null; path = $plannedArtifactPath }
            $resultArtifactPath = Write-ResultArtifact -ResultDir $resultDirAbsolute -Result $result
        }
        catch {
            $artifactError = $_.Exception.Message
            $result.artifactWrite = [ordered]@{ status = "failed"; detail = $artifactError; path = $null }

            if ($exitCode -eq $ExitCodes.Success) {
                $result.category = "database-infrastructure-failure"
                $result.success = $false
                $result.message = "Result artifact write failed: $artifactError"
                $exitCode = $ExitCodes.DatabaseInfrastructureFailure
            }
            else {
                $result.message = "{0} | Artifact write failed: {1}" -f $result.message, $artifactError
            }
        }

        Write-Host ("TestName: {0}" -f $result.testName)
        Write-Host ("Category: {0}" -f $result.category)
        Write-Host ("Success: {0}" -f $result.success)
        Write-Host ("Message: {0}" -f $result.message)

        if ($resultArtifactPath) {
            Write-Host ("Result artifact: {0}" -f $resultArtifactPath)
        }

        if ($result.recoveryArtifactRetained -and $result.recoveryArtifactPath) {
            Write-Host ("Recovery artifact retained: {0}" -f $result.recoveryArtifactPath)
        }
    }

    return [pscustomobject]@{
        ExitCode = $exitCode
        Result = $result
        ResultArtifactPath = $resultArtifactPath
    }
}

if ($MyInvocation.InvocationName -ne ".") {
    $outcome = Invoke-CharacterPositionTestHarness -ConfigPath $ConfigPath -PreflightOnly:$PreflightOnly
    exit $outcome.ExitCode
}
