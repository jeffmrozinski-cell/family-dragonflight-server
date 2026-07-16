param(
    [switch]$Rebuild
)

$ErrorActionPreference = 'Stop'

$projectRoot = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$outFile     = Join-Path $projectRoot 'out.txt'
$scriptPath  = Join-Path $projectRoot 'tools\code-index\build-index.py'

$arguments = @(
    '-3',
    $scriptPath,
    '--root',
    $projectRoot
)

if ($Rebuild) {
    $arguments += '--rebuild'
}

# Windows PowerShell 5.1 converts native stderr into PowerShell error
# records. Temporarily allow those records through so Python warnings
# can be captured in out.txt without aborting the build.
$previousErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'

try {
    & py @arguments 2>&1 |
        ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) {
                $_.Exception.Message
            }
            else {
                [string]$_
            }
        } |
        Tee-Object -FilePath $outFile

    $exitCode = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $previousErrorActionPreference
}

Get-Content -LiteralPath $outFile -Raw |
    Set-Clipboard

if ($exitCode -ne 0) {
    Write-Error "Code-index build exited with code $exitCode. See $outFile."
}

exit $exitCode
