<#
.SYNOPSIS
    Parses every PowerShell script and the XAML of the repository and runs PSScriptAnalyzer.
.DESCRIPTION
    Exit code 1 on a parse error, malformed XAML, a non-ASCII script without a BOM (Windows PowerShell 5.1
    would read it as ANSI) or an analyzer finding. Write-Host is allowed in dev\, tests\ and tasks.ps1.
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$files = @(Get-Item (Join-Path $root 'tasks.ps1')) +
    @(Get-ChildItem -Path (Join-Path $root 'PowerShell'), (Join-Path $root 'tests'), (Join-Path $root 'dev') -Recurse -Include *.ps1, *.psd1, *.xaml)
$problems = 0

foreach ($file in $files) {
    $name = $file.FullName.Substring($root.Length + 1)
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    if (-not $hasBom -and @($bytes | Where-Object { $_ -gt 127 }).Count) { $problems++; Write-Host "ENCODING $name`: non-ASCII without a BOM" }
    if ($file.Extension -eq '.xaml') {
        try { [void][xml][IO.File]::ReadAllText($file.FullName) } catch { $problems++; Write-Host "XAML $name`: $($_.Exception.Message)" }
        continue
    }
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors)
    foreach ($e in $errors) { $problems++; Write-Host "PARSE $name`:$($e.Extent.StartLineNumber): $($e.Message)" }
}

$settings = Join-Path $PSScriptRoot 'PSScriptAnalyzerSettings.psd1'
foreach ($file in $files | Where-Object { $_.Extension -ne '.xaml' }) {
    $console = $file.FullName -match '\\(dev|tests)\\' -or $file.Name -eq 'tasks.ps1'
    foreach ($f in Invoke-ScriptAnalyzer -Path $file.FullName -Settings $settings) {
        if ($console -and $f.RuleName -eq 'PSAvoidUsingWriteHost') { continue }
        $problems++
        Write-Host "$($f.RuleName) $($f.ScriptName):$($f.Line): $($f.Message)"
    }
}
Write-Host "Files: $($files.Count). Problems: $problems"
if ($problems) { exit 1 }
