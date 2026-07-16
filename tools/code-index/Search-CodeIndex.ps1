param(
    [Parameter(Mandatory, Position = 0)]
    [string[]]$Query,

    [int]$Limit = 25,

    [int]$Snippets = 3,

    [int]$Context = 1,

    [switch]$History,

    [string[]]$Category,

    [string[]]$Extension
)

$ErrorActionPreference = 'Stop'

$projectRoot = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$outFile     = Join-Path $projectRoot 'out.txt'
$scriptPath  = Join-Path $projectRoot 'tools\code-index\search-index.py'

$arguments = @(
    '-3',
    $scriptPath
)

$arguments += $Query
$arguments += @(
    '--root',
    $projectRoot,
    '--limit',
    $Limit,
    '--snippets',
    $Snippets,
    '--context',
    $Context
)

if ($History) {
    $arguments += '--history'
}

foreach ($value in $Category) {
    $arguments += @('--category', $value)
}

foreach ($value in $Extension) {
    $arguments += @('--extension', $value)
}

$previousPythonIoEncoding = $env:PYTHONIOENCODING
$env:PYTHONIOENCODING = 'utf-8'

try {
    & py @arguments 2>&1 |
        Tee-Object -FilePath $outFile
}
finally {
    $env:PYTHONIOENCODING = $previousPythonIoEncoding
}

$exitCode = $LASTEXITCODE

Get-Content -LiteralPath $outFile -Raw |
    Set-Clipboard

exit $exitCode
