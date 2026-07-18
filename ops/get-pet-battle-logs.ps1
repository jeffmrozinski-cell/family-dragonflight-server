$ErrorActionPreference = 'Stop'

$root      = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$tc        = Join-Path $root 'server\TrinityCore'
$build     = Join-Path $root 'server\build-vs2022-local'
$runtime   = Join-Path $root 'runtime\bin'
$out       = Join-Path $root 'out.txt'
$built     = Join-Path $build 'bin\RelWithDebInfo\worldserver.exe'
$live      = Join-Path $runtime 'worldserver.exe'
$serverLog = Join-Path $root 'runtime\logs\Server.log'

$sourceFiles = @(
    (Join-Path $tc 'src\server\game\Handlers\NPCHandler.cpp'),
    (Join-Path $tc 'src\server\game\Handlers\BattlePetHandler.cpp'),
    (Join-Path $tc 'src\server\game\Server\WorldSession.cpp'),
    (Join-Path $root 'knowledgebase\workflows\pet-battles.md')
)

$lines = [System.Collections.Generic.List[string]]::new()

function Add-Line {
    param([string]$Text = '')
    $lines.Add($Text)
}

function Add-Section {
    param([string]$Title)

    Add-Line
    Add-Line "===== $Title ====="
}

Add-Line '===== pet battle test collection ====='
Add-Line "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"

Add-Section 'experiment source markers'

$sourcePatterns = @(
    'PB-EXP-',
    'PB-EXP-CONTROL',
    'HandlePetBattleRequestWild',
    'BeginPetBattleTestState',
    'ClearPetBattleTestState',
    'Confirmed Facts From Entry-Flow Experiments',
    'Open Questions',
    'Experiment Protocol'
)

foreach ($sourceFile in $sourceFiles) {
    if (-not (Test-Path -LiteralPath $sourceFile)) {
        Add-Line "Missing: $sourceFile"
        continue
    }

    $matches = @(
        Select-String `
            -LiteralPath $sourceFile `
            -Pattern $sourcePatterns `
            -SimpleMatch `
            -ErrorAction SilentlyContinue
    )

    foreach ($match in $matches) {
        Add-Line "$($match.Path):$($match.LineNumber): $($match.Line.Trim())"
    }
}

Add-Section 'executable hashes'

foreach ($file in @($built, $live)) {
    if (Test-Path -LiteralPath $file) {
        $item = Get-Item -LiteralPath $file
        $hash = Get-FileHash -LiteralPath $file -Algorithm SHA256

        Add-Line "Path: $file"
        Add-Line "Length: $($item.Length)"
        Add-Line "LastWriteTime: $($item.LastWriteTime)"
        Add-Line "SHA256: $($hash.Hash)"
        Add-Line
    }
    else {
        Add-Line "Missing: $file"
    }
}

Add-Section 'experiment window selection'

$serverTail = @()
$experimentWindow = @()

if (Test-Path -LiteralPath $serverLog) {
    # Keep this bounded so collection remains fast even after long sessions.
    $serverTail = @(Get-Content -LiteralPath $serverLog -Tail 6000)

    $resetIndexes = @(
        for ($i = 0; $i -lt $serverTail.Count; $i++) {
            if ($serverTail[$i] -match 'PB-EXP-CONTROL reset:') {
                $i
            }
        }
    )

    $experimentIndexes = @(
        for ($i = 0; $i -lt $serverTail.Count; $i++) {
            if ($serverTail[$i] -match 'PB-EXP-[0-9]+ .*selected:') {
                $i
            }
        }
    )

    $startIndex = -1
    $startReason = $null

    if ($resetIndexes.Count -gt 0) {
        $startIndex = $resetIndexes[-1]
        $startReason = 'latest Audrey reset marker'
    }
    elseif ($experimentIndexes.Count -gt 0) {
        $startIndex = $experimentIndexes[-1]
        $startReason = 'latest numbered experiment marker'
    }

    if ($startIndex -ge 0) {
        $experimentWindow = @($serverTail[$startIndex..($serverTail.Count - 1)])
        Add-Line "Server log: $serverLog"
        Add-Line "Tail lines inspected: $($serverTail.Count)"
        Add-Line "Window begins at tail index: $startIndex"
        Add-Line "Window rule: $startReason"
        Add-Line "Window line count: $($experimentWindow.Count)"
    }
    else {
        Add-Line "Server log: $serverLog"
        Add-Line "Tail lines inspected: $($serverTail.Count)"
        Add-Line 'No Audrey reset or numbered experiment marker found.'
        Add-Line 'Raw experiment window will use the final 400 lines.'
        $fallbackStart = [Math]::Max(0, $serverTail.Count - 400)
        if ($serverTail.Count -gt 0) {
            $experimentWindow = @($serverTail[$fallbackStart..($serverTail.Count - 1)])
        }
    }
}
else {
    Add-Line "Server log not found: $serverLog"
}

Add-Section 'experiment markers and state transitions'

if ($experimentWindow.Count -gt 0) {
    $experimentWindow |
        Select-String -Pattern @(
            'PB-EXP-',
            'PB-EXP-CONTROL',
            'Pet battle test state',
            'Pet battle native',
            'Pet battle DB2',
            'Pet battle input',
            'Pet battle normal',
            'replacements-made',
            'final notify',
            'quit notify',
            'CMSG_PET_BATTLE',
            'SMSG_PET_BATTLE',
            'Prevented sending disabled opcode'
        ) -SimpleMatch |
        ForEach-Object {
            Add-Line $_.Line
        }
}
else {
    Add-Line 'No experiment window available.'
}

Add-Section 'warnings and errors within experiment window'

if ($experimentWindow.Count -gt 0) {
    $warningLines = @(
        $experimentWindow |
            Select-String -Pattern @(
                'ERROR',
                'WARN',
                'failed',
                'rejected',
                'premature',
                'not handled opcode',
                'Prevented sending disabled opcode',
                'assert',
                'exception'
            ) -SimpleMatch
    )

    if ($warningLines.Count -gt 0) {
        foreach ($warning in $warningLines) {
            Add-Line $warning.Line
        }
    }
    else {
        Add-Line 'No matching warnings or errors in the experiment window.'
    }
}
else {
    Add-Line 'No experiment window available.'
}

Add-Section 'raw server log experiment window'

if ($experimentWindow.Count -gt 0) {
    foreach ($line in $experimentWindow) {
        Add-Line $line
    }
}
else {
    Add-Line 'No experiment window available.'
}

Add-Section 'running worldserver'

$runningWorldservers = @(
    Get-CimInstance Win32_Process |
        Where-Object { $_.Name -eq 'worldserver.exe' }
)

if ($runningWorldservers.Count -eq 0) {
    Add-Line 'worldserver.exe is not running.'
}
else {
    foreach ($process in $runningWorldservers) {
        Add-Line "PID: $($process.ProcessId)"
        Add-Line "ExecutablePath: $($process.ExecutablePath)"
        Add-Line "CommandLine: $($process.CommandLine)"
    }
}

Add-Section 'repository state'

$oldPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$status = git -C $root status --short --branch 2>&1
$statusExit = $LASTEXITCODE
$ErrorActionPreference = $oldPreference

foreach ($line in $status) {
    Add-Line ([string]$line)
}

if ($statusExit -ne 0) {
    Add-Line "git status failed with exit code $statusExit"
}

Add-Section 'processes and ports'

Get-Process bnetserver, worldserver -ErrorAction SilentlyContinue |
    Select-Object ProcessName, Id, StartTime |
    Out-String |
    ForEach-Object {
        if (-not [string]::IsNullOrWhiteSpace($_)) {
            Add-Line $_.TrimEnd()
        }
    }

Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
    Where-Object { $_.LocalPort -in 1119, 8081, 8085, 8086 } |
    Sort-Object LocalPort |
    Select-Object LocalAddress, LocalPort, OwningProcess |
    Out-String |
    ForEach-Object {
        if (-not [string]::IsNullOrWhiteSpace($_)) {
            Add-Line $_.TrimEnd()
        }
    }

$lines | Set-Content -LiteralPath $out -Encoding UTF8
Get-Content -LiteralPath $out
Set-Clipboard -Value (Get-Content -LiteralPath $out -Raw)