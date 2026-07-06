$root = "C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight"
$out = Join-Path $root "out.txt"
$client = "C:\Games\WoW 10.2.7 - Firestorm"

$lines = New-Object System.Collections.Generic.List[string]
function L($s = "") { $script:lines.Add([string]$s) }
function Section($name) { L ""; L "===== $name =====" }

L "===== focused Firestorm auth endpoint hunt ====="
L "Generated: $(Get-Date)"
L "Client: $client"

Section "current WoW/Firestorm process command lines"
Get-CimInstance Win32_Process |
    Where-Object { $_.Name -match "WoW|Firestorm|Battle|Agent|Launcher" } |
    Select-Object Name,ProcessId,ExecutablePath,CommandLine |
    Format-List |
    Out-String |
    ForEach-Object { L $_ }

Section "current WoW/Firestorm network connections"
$wowPids = Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessName -match "WoW|Firestorm|Battle|Agent|Launcher" } |
    Select-Object -ExpandProperty Id

if ($wowPids) {
    Get-NetTCPConnection -ErrorAction SilentlyContinue |
        Where-Object { $_.OwningProcess -in $wowPids } |
        Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess |
        Sort-Object RemoteAddress,RemotePort |
        Format-Table -AutoSize |
        Out-String |
        ForEach-Object { L $_ }
} else {
    L "No WoW/Firestorm process found."
}

Section "Config.wtf"
$config = Join-Path $client "WTF\Config.wtf"
if (Test-Path $config) {
    Get-Content $config | ForEach-Object { L $_ }
} else {
    L "Missing: $config"
}

Section "small config-like files excluding extractor/log spam"
$patterns = "141.95.207.63|firestorm|bnet|battle|portal|realmlist|auth|logon|server|127.0.0.1"

$files = Get-ChildItem $client -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object {
        $_.FullName -notmatch "\\extract-out-" -and
        $_.Name -notmatch "mapextractor|vmap|mmaps|\.log$" -and
        $_.Length -lt 5MB -and
        (
            $_.Extension -match "\.(wtf|txt|ini|conf|config|json|xml|lua|url|bat|cmd|ps1|build|product|idx)$" -or
            $_.Name -match "config|launcher|portal|realmlist|firestorm|auth|bnet|cache|product"
        )
    } |
    Sort-Object FullName

foreach ($file in $files) {
    try {
        $hits = Select-String -Path $file.FullName -Pattern $patterns -CaseSensitive:$false -ErrorAction Stop
        if ($hits) {
            L "----- $($file.FullName) -----"
            foreach ($hit in $hits) {
                L "Line $($hit.LineNumber): $($hit.Line)"
            }
        }
    } catch {
    }
}

Section "top-level client files"
Get-ChildItem $client -File -ErrorAction SilentlyContinue |
    Select-Object Name,Length,LastWriteTime |
    Sort-Object Name |
    Format-Table -AutoSize |
    Out-String |
    ForEach-Object { L $_ }

Section "hosts file relevant lines"
Get-Content "$env:windir\System32\drivers\etc\hosts" |
    Select-String -Pattern "firestorm|battle|bnet|wow|141\.95|127\.0\.0\.1|localhost" -CaseSensitive:$false |
    ForEach-Object { L "Line $($_.LineNumber): $($_.Line)" }

Section "interpretation"
L "If the client still connects to 141.95.207.63:1119, Config.wtf is not controlling auth routing."
L "Then next likely fix is a proper TrinityCore-compatible 10.2.7 custom client launcher, not more server/account debugging."

$lines | Set-Content $out -Encoding UTF8
Get-Content $out
