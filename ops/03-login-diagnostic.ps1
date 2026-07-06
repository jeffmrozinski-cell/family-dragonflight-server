$root = "C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight"
$out = Join-Path $root "out.txt"
$logs = Join-Path $root "runtime\logs"
$client = "C:\Games\WoW 10.2.7 - Firestorm"

"===== login/network diagnostic =====" | Set-Content $out -Encoding UTF8
"Generated: $(Get-Date)" | Add-Content $out

function Section($name) {
    "" | Add-Content $out
    "===== $name =====" | Add-Content $out
}

Section "server processes"
Get-Process bnetserver,worldserver -ErrorAction SilentlyContinue |
    Select-Object ProcessName,Id,Path,StartTime |
    Format-List |
    Out-String |
    Add-Content $out

Section "client processes"
Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessName -match "WoW|Firestorm|Battle|Agent|Launcher" } |
    Select-Object ProcessName,Id,Path,StartTime |
    Format-List |
    Out-String |
    Add-Content $out

Section "server listeners"
Get-NetTCPConnection -LocalPort 1119,8081,8085,8086 -ErrorAction SilentlyContinue |
    Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess |
    Sort-Object LocalPort |
    Format-Table -AutoSize |
    Out-String |
    Add-Content $out

Section "client-owned TCP connections"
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
        Add-Content $out
} else {
    "No WoW/Firestorm process found." | Add-Content $out
}

Section "localhost bnet/world connection check"
Get-NetTCPConnection -ErrorAction SilentlyContinue |
    Where-Object {
        $_.LocalPort -in @(1119,8081,8085,8086) -or
        $_.RemotePort -in @(1119,8081,8085,8086)
    } |
    Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess |
    Sort-Object LocalPort,RemotePort |
    Format-Table -AutoSize |
    Out-String |
    Add-Content $out

Section "Config.wtf"
$config = Join-Path $client "WTF\Config.wtf"
if (Test-Path $config) {
    Get-Content $config | Add-Content $out
} else {
    "Missing: $config" | Add-Content $out
}

Section "Bnet.log tail"
$bnetLog = Join-Path $logs "Bnet.log"
if (Test-Path $bnetLog) {
    Get-Content $bnetLog -Tail 200 | Add-Content $out
} else {
    "Missing: $bnetLog" | Add-Content $out
}

Section "Server.log tail"
$serverLog = Join-Path $logs "Server.log"
if (Test-Path $serverLog) {
    Get-Content $serverLog -Tail 120 | Add-Content $out
} else {
    "Missing: $serverLog" | Add-Content $out
}

Section "interpretation hints"
@"
If client-owned TCP connections show remote 141.95.207.63:1119 again, Firestorm is bypassing Config.wtf and calling Firestorm auth.
If client-owned TCP connections show 127.0.0.1:1119, then the client is reaching local bnetserver.
If Bnet.log shows SSL handshake failure, then local bnet is reached but TLS/client compatibility is failing.
If Bnet.log shows /bnetserver/login or /bnetserver/login/srp, then auth progressed past TLS and we debug account/session next.
"@ | Add-Content $out

Get-Content $out
