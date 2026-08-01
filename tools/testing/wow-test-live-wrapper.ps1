Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-ProcessArgument {
    param([Parameter(Mandatory = $true)][string]$Value)

    if ($Value -notmatch '[\s"]') {
        return $Value
    }

    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return ('"{0}"' -f $escaped)
}

function ConvertTo-ProcessArgumentString {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    return (@($Arguments | ForEach-Object { ConvertTo-ProcessArgument -Value ([string]$_) }) -join ' ')
}

function Get-DefaultWrapperWorkingDirectory {
    $candidate = [System.IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..'))
    if (Test-Path -LiteralPath $candidate) {
        return $candidate
    }

    return [System.IO.Path]::GetFullPath((Get-Location).Path)
}

function ConvertTo-RelativePathIfUnderRoot {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Root
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $fullRoot = [System.IO.Path]::GetFullPath($Root)
    $prefix = $fullRoot
    if (-not $prefix.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $prefix = $prefix + [System.IO.Path]::DirectorySeparatorChar
    }

    if ($fullPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($prefix.Length)
    }

    return $fullPath
}

function Get-BoundedTextLines {
    param(
        [string[]]$Lines,
        [int]$MaxLines = 200,
        [int]$MaxLineLength = 400
    )

    if ($MaxLines -le 0) {
        $MaxLines = 200
    }

    if ($MaxLineLength -le 0) {
        $MaxLineLength = 400
    }

    $safeLines = @($Lines | ForEach-Object {
        if ($null -eq $_) {
            return ''
        }

        $line = [string]$_
        if ($line.Length -gt $MaxLineLength) {
            return ($line.Substring(0, $MaxLineLength) + '...')
        }

        return $line
    })

    $truncated = $false
    if ($safeLines.Count -gt $MaxLines) {
        $safeLines = @($safeLines[0..($MaxLines - 1)])
        $truncated = $true
    }

    return [ordered]@{
        lines = $safeLines
        truncated = $truncated
    }
}

function Invoke-BoundedProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [object]$ArgumentList = @(),
        [string]$WorkingDirectory,
        [int]$MaxStdoutLines = 200,
        [int]$MaxStderrLines = 200,
        [int]$MaxLineLength = 400
    )

    if (-not (Test-Path -LiteralPath $FilePath)) {
        throw ('WRAPPER: process executable not found: {0}' -f $FilePath)
    }

    $stdoutPath = [System.IO.Path]::GetTempFileName()
    $stderrPath = [System.IO.Path]::GetTempFileName()
    try {
        $argumentString = ''
        if ($ArgumentList -is [string]) {
            $argumentString = [string]$ArgumentList
        }
        elseif ($null -ne $ArgumentList) {
            $argumentString = ConvertTo-ProcessArgumentString -Arguments @($ArgumentList)
        }

        $processArgs = @{
            FilePath = $FilePath
            ArgumentList = $argumentString
            RedirectStandardOutput = $stdoutPath
            RedirectStandardError = $stderrPath
            NoNewWindow = $true
            PassThru = $true
            Wait = $true
        }

        if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
            $processArgs.WorkingDirectory = $WorkingDirectory
        }

        $proc = Start-Process @processArgs

        $stdoutLines = @()
        $stderrLines = @()
        if (Test-Path -LiteralPath $stdoutPath) {
            $stdoutLines = @(Get-Content -LiteralPath $stdoutPath -ErrorAction SilentlyContinue)
        }

        if (Test-Path -LiteralPath $stderrPath) {
            $stderrLines = @(Get-Content -LiteralPath $stderrPath -ErrorAction SilentlyContinue)
        }

        $stdoutBounded = Get-BoundedTextLines -Lines $stdoutLines -MaxLines $MaxStdoutLines -MaxLineLength $MaxLineLength
        $stderrBounded = Get-BoundedTextLines -Lines $stderrLines -MaxLines $MaxStderrLines -MaxLineLength $MaxLineLength

        return [ordered]@{
            exitCode = [int]$proc.ExitCode
            stdout = $stdoutBounded.lines
            stderr = $stderrBounded.lines
            stdoutTruncated = [bool]$stdoutBounded.truncated
            stderrTruncated = [bool]$stderrBounded.truncated
        }
    }
    finally {
        Remove-Item -LiteralPath $stdoutPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
    }
}

function Find-WowTestResultArtifactByRequestId {
    param(
        [Parameter(Mandatory = $true)][string]$ResultDirectory,
        [Parameter(Mandatory = $true)][string]$RequestId
    )

    if (-not (Test-Path -LiteralPath $ResultDirectory)) {
        return $null
    }

    $pattern = ('wow-test-result-{0}-*.json' -f $RequestId)
    $match = Get-ChildItem -LiteralPath $ResultDirectory -Filter $pattern -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1

    if ($match) {
        return $match.FullName
    }

    return $null
}

function Invoke-WowTestWrappedRun {
    param(
        [Parameter(Mandatory = $true)][string]$RequestJsonPath,
        [Parameter(Mandatory = $true)][string]$RequestId,
        [string]$WowTestScriptPath = 'tools/testing/wow-test.ps1',
        [string]$ResultDirectory = 'tools/testing/results',
        [int]$MaxStdoutLines = 200,
        [int]$MaxStderrLines = 200,
        [int]$MaxLineLength = 400
    )

    $scriptPath = [System.IO.Path]::GetFullPath($WowTestScriptPath)
    $jsonPath = [System.IO.Path]::GetFullPath($RequestJsonPath)
    $resultsPath = [System.IO.Path]::GetFullPath($ResultDirectory)

    if (-not (Test-Path -LiteralPath $scriptPath)) {
        throw ('WRAPPER: wow-test script not found: {0}' -f $scriptPath)
    }

    if (-not (Test-Path -LiteralPath $jsonPath)) {
        throw ('WRAPPER: request json not found: {0}' -f $jsonPath)
    }

    if (-not (Test-Path -LiteralPath $resultsPath)) {
        New-Item -ItemType Directory -Path $resultsPath | Out-Null
    }

    $powershellPath = (Get-Command -Name 'powershell.exe' -ErrorAction Stop).Source
    $workingDirectory = Get-DefaultWrapperWorkingDirectory
    $scriptArgument = ConvertTo-RelativePathIfUnderRoot -Path $scriptPath -Root $workingDirectory
    $jsonArgument = ConvertTo-RelativePathIfUnderRoot -Path $jsonPath -Root $workingDirectory

    $args = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $scriptArgument,
        'run',
        '--json-file', $jsonArgument,
        '--login', 'keyboard-local'
    )

    $run = Invoke-BoundedProcess -FilePath $powershellPath -ArgumentList $args -WorkingDirectory $workingDirectory -MaxStdoutLines $MaxStdoutLines -MaxStderrLines $MaxStderrLines -MaxLineLength $MaxLineLength

    $artifactPath = Find-WowTestResultArtifactByRequestId -ResultDirectory $resultsPath -RequestId $RequestId
    if ([string]::IsNullOrWhiteSpace($artifactPath) -or -not (Test-Path -LiteralPath $artifactPath)) {
        throw ('WRAPPER: child exited with code {0} but no result artifact was found for requestId {1}.' -f $run.exitCode, $RequestId)
    }

    $artifactJsonText = Get-Content -LiteralPath $artifactPath -Raw
    $artifact = $artifactJsonText | ConvertFrom-Json

    return [ordered]@{
        requestId = $RequestId
        exitCode = [int]$run.exitCode
        stdout = @($run.stdout)
        stderr = @($run.stderr)
        stdoutTruncated = [bool]$run.stdoutTruncated
        stderrTruncated = [bool]$run.stderrTruncated
        artifactPath = $artifactPath
        artifact = $artifact
    }
}
