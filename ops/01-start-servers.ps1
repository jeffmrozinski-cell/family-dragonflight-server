[CmdletBinding()]
param(
    [bool]$StartBnet = $true,
    [bool]$StartWorld = $true
)

$root = Split-Path -Parent $PSScriptRoot
$bin = Join-Path $root "runtime\bin"
$out = Join-Path $root "out.txt"

"===== start bnetserver and worldserver =====" | Set-Content $out -Encoding UTF8
"Generated: $(Get-Date)" | Add-Content $out
"StartBnet: $StartBnet" | Add-Content $out
"StartWorld: $StartWorld" | Add-Content $out

"===== preflight paths =====" | Add-Content $out
$paths = @(
    (Join-Path $bin "bnetserver.exe"),
    (Join-Path $bin "worldserver.exe"),
    (Join-Path $bin "bnetserver.conf"),
    (Join-Path $bin "worldserver.conf"),
    (Join-Path $bin "bnetserver.cert.pem"),
    (Join-Path $bin "bnetserver.key.pem")
)

foreach ($p in $paths) {
    if (Test-Path $p) {
        Get-Item $p | Select-Object FullName,Length,LastWriteTime | Format-List | Out-String | Add-Content $out
    } else {
        "MISSING: $p" | Add-Content $out
    }
}

if ($StartBnet) {
    "===== starting bnetserver in its own window =====" | Add-Content $out
    Start-Process powershell.exe -WorkingDirectory $bin -ArgumentList @(
        "-NoExit",
        "-ExecutionPolicy", "Bypass",
        "-Command",
        "& '.\bnetserver.exe'"
    )

    Start-Sleep -Seconds 6
}
else {
    "===== bnetserver start skipped =====" | Add-Content $out
}

if ($StartWorld) {
    "===== starting worldserver in its own window =====" | Add-Content $out
    Start-Process powershell.exe -WorkingDirectory $bin -ArgumentList @(
        "-NoExit",
        "-ExecutionPolicy", "Bypass",
        "-Command",
        "& '.\worldserver.exe'"
    )

    Start-Sleep -Seconds 12
}
else {
    "===== worldserver start skipped =====" | Add-Content $out
}

"===== process check =====" | Add-Content $out
Get-Process bnetserver,worldserver -ErrorAction SilentlyContinue |
    Select-Object ProcessName,Id,Path,StartTime |
    Format-List |
    Out-String |
    Add-Content $out

"===== listener check =====" | Add-Content $out
Get-NetTCPConnection -LocalPort 1119,8081,8085,8086 -ErrorAction SilentlyContinue |
    Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess |
    Sort-Object LocalPort |
    Format-Table -AutoSize |
    Out-String |
    Add-Content $out

"===== bnet log tail =====" | Add-Content $out
$bnetLog = Join-Path $root "runtime\logs\Bnet.log"
if (Test-Path $bnetLog) {
    Get-Content $bnetLog -Tail 80 | Add-Content $out
} else {
    "Missing: $bnetLog" | Add-Content $out
}

"===== server log tail =====" | Add-Content $out
$serverLog = Join-Path $root "runtime\logs\Server.log"
if (Test-Path $serverLog) {
    Get-Content $serverLog -Tail 120 | Add-Content $out
} else {
    "Missing: $serverLog" | Add-Content $out
}

Get-Content $out


