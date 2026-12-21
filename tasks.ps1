<#
.SYNOPSIS
    The repeated operations of the PowerShell edition:  .\tasks.ps1 <check|lint|test|gui|run|hooks|help>
.DESCRIPTION
    check  lint and the tests; before every push
    lint   parse, XAML, encoding, PSScriptAnalyzer
    test   the Pester tests (local HTTP server only, nothing goes to Microsoft)
    gui    drives the real window; it appears on the screen, do not use mouse or keyboard meanwhile
    run    starts the program
    hooks  turns on .githooks\pre-push for this clone
    Runs in Windows PowerShell 5.1, the version the program targets; started from pwsh it restarts itself there.
#>
param([ValidateSet('check', 'lint', 'test', 'gui', 'run', 'hooks', 'help')][string]$Task = 'help')
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSEdition -eq 'Core') {
    # a 5.1 child of pwsh inherits pwsh's module path and loses cmdlets: without the variable it builds its own
    Remove-Item Env:PSModulePath -ErrorAction SilentlyContinue
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath $Task
    exit $LASTEXITCODE
}

function Invoke-Script([string]$Path) {
    powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File (Join-Path $PSScriptRoot $Path)
    if ($LASTEXITCODE) { Write-Host "$Path failed" -ForegroundColor Red; exit 1 }
}

function Invoke-Tests {
    Import-Module Pester -MinimumVersion 5.5
    $config = New-PesterConfiguration
    $config.Run.Path = Join-Path $PSScriptRoot 'tests\PowerShell'
    $config.Run.PassThru = $true
    $result = Invoke-Pester -Configuration $config
    if ($result.Result -ne 'Passed') { Write-Host 'tests failed' -ForegroundColor Red; exit 1 }
}

switch ($Task) {
    'check' { Invoke-Script 'dev\Test-Syntax.ps1'; Invoke-Tests }
    'lint' { Invoke-Script 'dev\Test-Syntax.ps1' }
    'test' { Invoke-Tests }
    'gui' { Invoke-Script 'tests\Gui\Window.Tests.ps1' }
    'run' { Invoke-Script 'PowerShell\LearnVideoDownloader.ps1' }
    'hooks' { git -C $PSScriptRoot config core.hooksPath .githooks; Write-Host 'pre-push hook is on' }
    'help' { Get-Help $PSCommandPath -Full }
}
