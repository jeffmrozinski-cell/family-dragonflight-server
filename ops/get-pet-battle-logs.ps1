$ErrorActionPreference = 'Stop'

$root      = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$tc        = Join-Path $root 'server\TrinityCore'
$build     = Join-Path $root 'server\build-vs2022-local'
$runtime   = Join-Path $root 'runtime\bin'
$out       = Join-Path $root 'out.txt'
$source    = Join-Path $tc 'src\server\game\Handlers\NPCHandler.cpp'
$built     = Join-Path $build 'bin\RelWithDebInfo\worldserver.exe'
$live      = Join-Path $runtime 'worldserver.exe'
$serverLog = Join-Path $root 'runtime\logs\Server.log'

$lines = [System.Collections.Generic.List[string]]::new()

function Add-Line {
    param([string]$Text = '')
    $lines.Add($Text)
}

Add-Line '===== pet battle test collection ====='
Add-Line "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Add-Line

Add-Line '===== source markers ====='

Select-String `
    -LiteralPath $source `
    -Pattern `
        'first-round ability updates', `
        'firstRound.MsgData.Abilities.push_back', `
        'opening packets with core states' `
    -Context 1, 2 |
    ForEach-Object {
        Add-Line "$($_.Path):$($_.LineNumber)"
        $_.Context.PreContext | ForEach-Object { Add-Line $_ }
        Add-Line $_.Line
        $_.Context.PostContext | ForEach-Object { Add-Line $_ }
        Add-Line
    }

Add-Line '===== executable hashes ====='

foreach ($file in @($built, $live)) {
    if (Test-Path $file) {
        $item = Get-Item -LiteralPath $file
        $hash = Get-FileHash -LiteralPath $file -Algorithm SHA256

        Add-Line "Path: $file"
        Add-Line "Length: $($item.Length)"
        Add-Line "LastWriteTime: $($item.LastWriteTime)"
        Add-Line "SHA256: $($hash.Hash)"
        Add-Line
    }
}

Add-Line '===== recent server pet-battle lines ====='

if (Test-Path $serverLog) {
    Get-Content -LiteralPath $serverLog -Tail 3000 |
        Select-String -Pattern `
            'Pet battle test', `
            'Pet battle input:', `
            'replace front pet', `
            'replacements-made', `
            'final notify', `
            'quit notify', `
            'CMSG_PET_BATTLE', `
            'SMSG_PET_BATTLE', `
            'Prevented sending disabled opcode' |
        ForEach-Object {
            Add-Line $_.Line
        }
}
else {
    Add-Line "Server log not found: $serverLog"
}

Add-Line
Add-Line '===== running worldserver ====='

Get-CimInstance Win32_Process |
    Where-Object { $_.Name -eq 'worldserver.exe' } |
    ForEach-Object {
        Add-Line "PID: $($_.ProcessId)"
        Add-Line "ExecutablePath: $($_.ExecutablePath)"
        Add-Line "CommandLine: $($_.CommandLine)"
    }

Add-Line
Add-Line '===== repository state ====='

git -C $root status --short --branch |
    ForEach-Object { Add-Line $_ }

Add-Line
Add-Line '===== processes and ports ====='

Get-Process bnetserver, worldserver -ErrorAction SilentlyContinue |
    Select-Object ProcessName, Id, StartTime |
    Out-String |
    ForEach-Object { Add-Line $_.TrimEnd() }

Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
    Where-Object { $_.LocalPort -in 1119, 8081, 8085, 8086 } |
    Sort-Object LocalPort |
    Select-Object LocalAddress, LocalPort, OwningProcess |
    Out-String |
    ForEach-Object { Add-Line $_.TrimEnd() }

$lines | Set-Content -LiteralPath $out -Encoding UTF8
Get-Content -LiteralPath $out
Set-Clipboard -Value (Get-Content -LiteralPath $out -Raw)