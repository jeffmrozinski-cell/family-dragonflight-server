$ErrorActionPreference = "Continue"

$root = "C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight"
$out = Join-Path $root "out.txt"
$client = "C:\Games\WoW 10.2.7 - Firestorm"
$project = $root

$report = New-Object System.Collections.Generic.List[string]
function L($s = "") { $report.Add([string]$s) }
function Section($name) { L ""; L "===== $name =====" }

$needles = @(
    "141.95.207.63",
    "US.sl.logon.firestorm-servers.com",
    "logon.firestorm-servers.com",
    "firestorm-servers.com",
    "51.210.255.148",
    "137.221.104.171",
    "137.221.105.136",
    "loginPortal",
    "launcherPortal",
    "Command_RealmListRequest",
    "bnetserver/login",
    "portal",
    "realmlist"
)

$roots = @(
    @{ Name = "Firestorm client"; Path = $client },
    @{ Name = "TCDF project"; Path = $project }
)

$excludeDirNames = @(
    ".git",
    ".vs",
    "node_modules",
    "bin",
    "obj",
    "build",
    "Build",
    "out",
    "extract-out",
    "mmaps",
    "vmaps",
    "maps"
)

$textExtensions = @(
    ".txt",".wtf",".lua",".json",".xml",".ini",".conf",".cfg",".log",
    ".build",".info",".toc",".md",".sql",".bat",".cmd",".ps1",
    ".cpp",".h",".hpp",".c",".cs",".py",".cmake",".in",".yml",".yaml"
)

function IsExcludedPath($path) {
    foreach ($d in $excludeDirNames) {
        if ($path -match "\\$([regex]::Escape($d))(\\|$)") {
            return $true
        }
    }
    return $false
}

function Find-BytesInFile {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][byte[]]$Needle
    )

    if ($Needle.Length -eq 0) { return $false }

    try {
        $bufferSize = 1024 * 1024
        $overlapSize = [Math]::Max($Needle.Length - 1, 0)
        $buffer = New-Object byte[] $bufferSize
        $overlap = New-Object byte[] $overlapSize

        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $overlapLen = 0
            while (($read = $fs.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $combined = New-Object byte[] ($overlapLen + $read)
                if ($overlapLen -gt 0) {
                    [Array]::Copy($overlap, 0, $combined, 0, $overlapLen)
                }
                [Array]::Copy($buffer, 0, $combined, $overlapLen, $read)

                for ($i = 0; $i -le $combined.Length - $Needle.Length; $i++) {
                    $match = $true
                    for ($j = 0; $j -lt $Needle.Length; $j++) {
                        if ($combined[$i + $j] -ne $Needle[$j]) {
                            $match = $false
                            break
                        }
                    }
                    if ($match) { return $true }
                }

                if ($overlapSize -gt 0) {
                    $overlapLen = [Math]::Min($overlapSize, $combined.Length)
                    [Array]::Copy($combined, $combined.Length - $overlapLen, $overlap, 0, $overlapLen)
                }
            }
        }
        finally {
            $fs.Close()
        }
    }
    catch {
        return $false
    }

    return $false
}

L "===== deep Firestorm endpoint hunt ====="
L "Generated: $(Get-Date)"
L "This searches text files plus raw binary bytes for known Firestorm/auth endpoint strings."
L "Output copied to clipboard. Backup: $out"

Section "current hosts override"
try {
    Get-Content "$env:windir\System32\drivers\etc\hosts" |
        Select-String -Pattern "firestorm|logon|127.0.0.1" -CaseSensitive:$false |
        ForEach-Object { L "Line $($_.LineNumber): $($_.Line)" }
} catch {
    L "Could not read hosts: $($_.Exception.Message)"
}

Section "current Firestorm command line and network"
try {
    Get-CimInstance Win32_Process |
        Where-Object { $_.Name -match "WoW|Firestorm|Battle|Agent" -or $_.CommandLine -match "WoW|Firestorm|Battle|Agent" } |
        Select-Object Name,ProcessId,ExecutablePath,CommandLine |
        Format-List |
        Out-String |
        ForEach-Object { L $_ }
} catch {
    L "Process query failed: $($_.Exception.Message)"
}

try {
    $pids = @(Get-Process | Where-Object { $_.ProcessName -match "WoW|Firestorm" } | Select-Object -ExpandProperty Id)
    if ($pids.Count -gt 0) {
        Get-NetTCPConnection -ErrorAction SilentlyContinue |
            Where-Object { $pids -contains $_.OwningProcess } |
            Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess |
            Sort-Object RemoteAddress,RemotePort |
            Format-Table -AutoSize |
            Out-String |
            ForEach-Object { L $_ }
    } else {
        L "No current Firestorm/WoW process found."
    }
} catch {
    L "Network query failed: $($_.Exception.Message)"
}

foreach ($r in $roots) {
    Section "root: $($r.Name) -- $($r.Path)"

    if (!(Test-Path $r.Path)) {
        L "Missing root."
        continue
    }

    $files = Get-ChildItem $r.Path -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { !(IsExcludedPath $_.FullName) }

    L "Files considered: $($files.Count)"

    Section "text scan: $($r.Name)"
    $textFiles = $files | Where-Object {
        $textExtensions -contains $_.Extension.ToLowerInvariant() -or $_.Name -in @(".build.info", "Config.wtf")
    }

    foreach ($needle in $needles) {
        L ""
        L "----- text needle: $needle -----"
        $hits = 0
        foreach ($f in $textFiles) {
            try {
                $matches = Select-String -Path $f.FullName -Pattern ([regex]::Escape($needle)) -CaseSensitive:$false -ErrorAction SilentlyContinue
                foreach ($m in $matches) {
                    $hits++
                    L "$($f.FullName):$($m.LineNumber): $($m.Line.Trim())"
                    if ($hits -ge 80) {
                        L "Hit cap reached for this needle."
                        break
                    }
                }
                if ($hits -ge 80) { break }
            } catch {}
        }
        if ($hits -eq 0) { L "No text hits." }
    }

    Section "raw binary/string scan: $($r.Name)"
    $binaryNeedles = @(
        "141.95.207.63",
        "US.sl.logon.firestorm-servers.com",
        "logon.firestorm-servers.com",
        "firestorm-servers.com",
        "51.210.255.148",
        "137.221.104.171",
        "137.221.105.136"
    )

    foreach ($needle in $binaryNeedles) {
        L ""
        L "----- raw needle: $needle -----"

        $ascii = [System.Text.Encoding]::ASCII.GetBytes($needle)
        $utf16 = [System.Text.Encoding]::Unicode.GetBytes($needle)
        $hits = 0

        foreach ($f in $files) {
            try {
                if ($f.Length -gt 750MB) {
                    L "Skipped >750MB: $($f.FullName)"
                    continue
                }

                $asciiHit = Find-BytesInFile -Path $f.FullName -Needle $ascii
                $utf16Hit = Find-BytesInFile -Path $f.FullName -Needle $utf16

                if ($asciiHit -or $utf16Hit) {
                    $hits++
                    $kind = @()
                    if ($asciiHit) { $kind += "ASCII" }
                    if ($utf16Hit) { $kind += "UTF16LE" }
                    L "HIT [$($kind -join ',')]: $($f.FullName) [$($f.Length) bytes]"
                }

                if ($hits -ge 80) {
                    L "Hit cap reached for this needle."
                    break
                }
            } catch {
                L "Could not scan: $($f.FullName) -- $($_.Exception.Message)"
            }
        }

        if ($hits -eq 0) { L "No raw hits." }
    }
}

Section "suggested interpretation"
L "If the endpoint appears only in WTF\\SavedVariables\\Blizzard_Console.lua, it may be a log of the baked runtime choice, not the config source."
L "If the endpoint appears in an exe/dll, then the Firestorm client likely has it embedded."
L "If it appears in a small config/cache file, we can try editing/deleting/overriding that file instead of using system hosts."
L "If no file contains it except logs, the client may derive it from build/region/portal logic or packed CASC data."

$text = $report -join "`r`n"
$text | Set-Clipboard
$text | Set-Content $out -Encoding UTF8

"Copied deep endpoint hunt output to clipboard. Backup written to $out"
