$root = "C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight"
$bin = "C:\TCDF\runtime\bin"
$out = Join-Path $root "out.txt"

"===== stop all WoW/TCDF processes =====" | Set-Content $out -Encoding UTF8
"Generated: $(Get-Date)" | Add-Content $out

$names = @(
    "bnetserver",
    "worldserver",
    "WoW 10.2.7 - Firestorm"
)

foreach ($name in $names) {
    "----- stopping $name -----" | Add-Content $out
    Get-Process -Name $name -ErrorAction SilentlyContinue |
        Select-Object ProcessName,Id,Path |
        Format-Table -AutoSize |
        Out-String |
        Add-Content $out

    Get-Process -Name $name -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
}

Start-Sleep -Seconds 2

"===== remaining relevant processes =====" | Add-Content $out
Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessName -match "bnet|world|Firestorm|WoW" } |
    Select-Object ProcessName,Id,Path |
    Format-Table -AutoSize |
    Out-String |
    Add-Content $out

Get-Content $out
