$root = "C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight"
$client = "C:\Games\WoW 10.2.7 - Firestorm"
$out = Join-Path $root "out.txt"

"===== launch Firestorm client =====" | Set-Content $out -Encoding UTF8
"Generated: $(Get-Date)" | Add-Content $out

$config = Join-Path $client "WTF\Config.wtf"
$exe = Join-Path $client "WoW 10.2.7 - Firestorm.exe"

"===== ensure Config.wtf localhost settings =====" | Add-Content $out
New-Item -ItemType Directory -Force -Path (Split-Path $config) | Out-Null

@(
    'SET portal "127.0.0.1"'
    'SET realmlist "127.0.0.1"'
) | Set-Content -Path $config -Encoding ASCII

Get-Content $config | Add-Content $out

"===== launch client =====" | Add-Content $out
if (Test-Path $exe) {
    Start-Process -FilePath $exe -WorkingDirectory $client
    "Started: $exe" | Add-Content $out
} else {
    "MISSING: $exe" | Add-Content $out
}

Start-Sleep -Seconds 5

"===== client process =====" | Add-Content $out
Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessName -match "WoW|Firestorm|Battle|Agent|Launcher" } |
    Select-Object ProcessName,Id,Path,StartTime |
    Format-List |
    Out-String |
    Add-Content $out

Get-Content $out
