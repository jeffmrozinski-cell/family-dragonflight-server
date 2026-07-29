Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$startScript = Join-Path -Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path -ChildPath 'ops\01-start-servers.ps1'
$stopScript = Join-Path -Path (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path -ChildPath 'ops\02-stop-servers.ps1'

. $startScript
. $stopScript

function New-Proc {
    param(
        [int]$Id,
        [string]$Path,
        [bool]$HasExited = $false
    )

    return [pscustomobject]@{
        Id = $Id
        Path = $Path
        HasExited = $HasExited
    }
}

Describe 'Start server lifecycle' {
    BeforeEach {
        Mock Resolve-ServerPath {
            param($BinDirectory, $FileName)
            return (Join-Path $BinDirectory $FileName)
        }

        Mock Start-Sleep {}
        Mock Set-Content {}
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'bnetserver' }
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'worldserver' }
        Mock Start-Process {
            return (New-Proc -Id 1101 -Path $FilePath)
        } -ParameterFilter { $FilePath -like '*bnetserver.exe' }
        Mock Start-Process {
            return (New-Proc -Id 2202 -Path $FilePath)
        } -ParameterFilter { $FilePath -like '*worldserver.exe' }
    }

    It 'default start does not invoke powershell or pwsh wrappers' {
        $null = Invoke-StartServers -StartBnet $true -StartWorld $true

        Assert-MockCalled Start-Process -Times 0 -Scope It -ParameterFilter { $FilePath -eq 'powershell.exe' -or $FilePath -eq 'pwsh.exe' }
    }

    It 'direct bnet launch uses correct executable and working directory' {
        $null = Invoke-StartServers -StartBnet $true -StartWorld $false

        Assert-MockCalled Start-Process -Times 1 -Scope It -ParameterFilter { $FilePath -like '*runtime\bin\bnetserver.exe' -and $WorkingDirectory -like '*runtime\bin' }
    }

    It 'direct world launch uses correct executable and working directory' {
        $null = Invoke-StartServers -StartBnet $false -StartWorld $true

        Assert-MockCalled Start-Process -Times 1 -Scope It -ParameterFilter { $FilePath -like '*runtime\bin\worldserver.exe' -and $WorkingDirectory -like '*runtime\bin' }
    }

    It 'captures PassThru server pids' {
        $result = Invoke-StartServers -StartBnet $true -StartWorld $true

        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).pid | Should Be 1101
        ($result.services | Where-Object { $_.name -eq 'worldserver' }).pid | Should Be 2202
    }

    It 'first start launches one missing bnetserver and one missing worldserver' {
        $result = Invoke-StartServers -StartBnet $true -StartWorld $true

        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).action | Should Be 'startedByRun'
        ($result.services | Where-Object { $_.name -eq 'worldserver' }).action | Should Be 'startedByRun'
        Assert-MockCalled Start-Process -Times 2 -Scope It
    }

    It 'second start launches neither when one process each already exists' {
        Mock Get-Process { @(New-Proc -Id 11 -Path 'runtime\bin\bnetserver.exe') } -ParameterFilter { $Name -eq 'bnetserver' }
        Mock Get-Process { @(New-Proc -Id 22 -Path 'runtime\bin\worldserver.exe') } -ParameterFilter { $Name -eq 'worldserver' }

        $result = Invoke-StartServers -StartBnet $true -StartWorld $true

        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).action | Should Be 'reused'
        ($result.services | Where-Object { $_.name -eq 'worldserver' }).action | Should Be 'reused'
        Assert-MockCalled Start-Process -Times 0 -Scope It
    }

    It 'duplicate bnetserver fails closed' {
        Mock Get-Process { @(New-Proc -Id 11 -Path 'x'), (New-Proc -Id 12 -Path 'y') } -ParameterFilter { $Name -eq 'bnetserver' }

        { Invoke-StartServers -StartBnet $true -StartWorld $true } | Should Throw
    }

    It 'duplicate worldserver fails closed' {
        Mock Get-Process { @(New-Proc -Id 21 -Path 'x'), (New-Proc -Id 22 -Path 'y') } -ParameterFilter { $Name -eq 'worldserver' }

        { Invoke-StartServers -StartBnet $true -StartWorld $true } | Should Throw
    }

    It 'partial start behavior remains correct' {
        Mock Get-Process { @(New-Proc -Id 22 -Path 'runtime\bin\worldserver.exe') } -ParameterFilter { $Name -eq 'worldserver' }

        $result = Invoke-StartServers -StartBnet $true -StartWorld $false

        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).action | Should Be 'startedByRun'
        ($result.services | Where-Object { $_.name -eq 'worldserver' }).action | Should Be 'skipped'
        Assert-MockCalled Start-Process -Times 1 -Scope It -ParameterFilter { $FilePath -like '*bnetserver.exe' }
    }

    It 'Visible mode is explicit and default is hidden' {
        $null = Invoke-StartServers -StartBnet $true -StartWorld $false
        Assert-MockCalled Start-Process -Times 1 -Scope It -ParameterFilter { $WindowStyle -eq 'Hidden' -and $FilePath -like '*bnetserver.exe' }

        $null = Invoke-StartServers -StartBnet $true -StartWorld $false -Visible
        Assert-MockCalled Start-Process -Times 1 -Scope It -ParameterFilter { $WindowStyle -eq 'Normal' -and $FilePath -like '*bnetserver.exe' }
    }
}

Describe 'Stop server lifecycle' {
    BeforeEach {
        Mock Set-Content {}
        Mock Start-Sleep {}
        Mock Stop-Process {}
        Mock Wait-ForServerExit { return $true }
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'bnetserver' }
        Mock Get-Process { @() } -ParameterFilter { $Name -eq 'worldserver' }
    }

    It 'stop targets only server executables' {
        Mock Get-Process { @(New-Proc -Id 1 -Path 'runtime\bin\bnetserver.exe') } -ParameterFilter { $Name -eq 'bnetserver' }
        Mock Get-Process { @(New-Proc -Id 2 -Path 'runtime\bin\worldserver.exe') } -ParameterFilter { $Name -eq 'worldserver' }

        $null = Invoke-StopServers -StopBnet $true -StopWorld $true

        Assert-MockCalled Get-Process -Scope It -Times 1 -ParameterFilter { $Name -eq 'bnetserver' }
        Assert-MockCalled Get-Process -Scope It -Times 1 -ParameterFilter { $Name -eq 'worldserver' }
        Assert-MockCalled Get-Process -Scope It -Times 0 -ParameterFilter { $Name -eq 'powershell' -or $Name -eq 'pwsh' }
    }

    It 'unrelated PowerShell processes are untouched' {
        Mock Get-Process { @(New-Proc -Id 1 -Path 'runtime\bin\bnetserver.exe') } -ParameterFilter { $Name -eq 'bnetserver' }

        $null = Invoke-StopServers -StopBnet $true -StopWorld $false

        Assert-MockCalled Stop-Process -Scope It -Times 0 -ParameterFilter { $Name -eq 'powershell' -or $Name -eq 'pwsh' }
    }

    It 'absent-process stop succeeds cleanly' {
        $result = Invoke-StopServers -StopBnet $true -StopWorld $true

        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).action | Should Be 'absent'
        ($result.services | Where-Object { $_.name -eq 'worldserver' }).action | Should Be 'absent'
    }

    It 'duplicate server processes are reported and stopped' {
        Mock Get-Process { @(New-Proc -Id 11 -Path 'x'), (New-Proc -Id 12 -Path 'y') } -ParameterFilter { $Name -eq 'bnetserver' }

        $result = Invoke-StopServers -StopBnet $true -StopWorld $false

        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).duplicateDetected | Should Be $true
        ($result.services | Where-Object { $_.name -eq 'bnetserver' }).action | Should Be 'stopped-duplicates'
    }
}
