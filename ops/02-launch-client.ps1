$root = Split-Path -Parent $PSScriptRoot
$client = "C:\Games\WoW 10.2.7 - Firestorm"
$out = Join-Path $root "out.txt"

$config = Join-Path $client "WTF\Config.wtf"
$exe = Join-Path $client "WoW 10.2.7 - Firestorm.exe"

Remove-Item $out -Force -ErrorAction SilentlyContinue

"===== launch Firestorm client =====" | Set-Content $out -Encoding UTF8
"Generated: $(Get-Date)" | Add-Content $out

function Set-WtfValue {
    param(
        [string]$Path,
        [string]$Name,
        [string]$Value
    )

    $line = "SET $Name `"$Value`""

    $lines = if (Test-Path $Path) {
        @(Get-Content $Path -ErrorAction Stop)
    }
    else {
        @()
    }

    $pattern = "^\s*SET\s+$([regex]::Escape($Name))\s+"

    $found = $false
    $updated = foreach ($existing in $lines) {
        if ($existing -match $pattern) {
            if (-not $found) {
                $line
                $found = $true
            }
        }
        else {
            $existing
        }
    }

    if (-not $found) {
        $updated += $line
    }

    [System.IO.File]::WriteAllLines(
        $Path,
        [string[]]$updated,
        [System.Text.Encoding]::ASCII
    )
}

"===== preserve Config.wtf and ensure required settings =====" |
    Add-Content $out

New-Item -ItemType Directory -Force -Path (Split-Path $config) |
    Out-Null

Set-WtfValue -Path $config -Name "portal" -Value "127.0.0.1"
Set-WtfValue -Path $config -Name "realmlist" -Value "127.0.0.1"
Set-WtfValue -Path $config -Name "textLocale" -Value "enUS"
Set-WtfValue -Path $config -Name "audioLocale" -Value "enUS"

Get-Content $config | Add-Content $out

"===== launch client =====" | Add-Content $out

if (Test-Path $exe) {
    Start-Process -FilePath $exe -WorkingDirectory $client
    "Started: $exe" | Add-Content $out
}
else {
    "MISSING: $exe" | Add-Content $out
    throw "Firestorm client executable not found: $exe"
}

Start-Sleep -Seconds 5

"===== client process =====" | Add-Content $out

Get-Process -ErrorAction SilentlyContinue |
    Where-Object {
        $_.ProcessName -match "WoW|Firestorm|Battle|Agent|Launcher"
    } |
    Select-Object ProcessName, Id, Path, StartTime |
    Format-List |
    Out-String |
    Add-Content $out
