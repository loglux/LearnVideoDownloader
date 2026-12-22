<#
.SYNOPSIS
    Drives the real window through UI Automation against a local server; nothing goes to Microsoft.
.DESCRIPTION
    Starts the program in its test mode (settings and downloads in work\gui, window off the screen, so the mouse and
    keyboard stay yours) and goes through the four tabs, a failure, cancelling and closing. About 30 s.
    Exit code 1 when a check fails.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. (Join-Path $repo 'tests\LocalServer.ps1')
$work = Join-Path $repo 'work\gui'
if (Test-Path $work) { [IO.Directory]::Delete($work, $true) }
[void][IO.Directory]::CreateDirectory($work)
$script:failures = 0

function Write-Check([bool]$Ok, [string]$What) {
    if ($Ok) { Write-Host "  PASS $What" } else { $script:failures++; Write-Host "  FAIL $What" -ForegroundColor Red }
}
function Find-Element([string]$Id) {
    $condition = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)
    for ($i = 0; $i -lt 50; $i++) {
        $found = $script:form.FindFirst('Descendants', $condition)
        if ($found) { return $found }
        Start-Sleep -Milliseconds 100
    }
    throw "No control '$Id'"
}
function Get-Pattern($Element, $Pattern) { $Element.GetCurrentPattern($Pattern::Pattern) }
function Set-Text([string]$Id, [string]$Text) { (Get-Pattern (Find-Element $Id) ([System.Windows.Automation.ValuePattern])).SetValue($Text) }
function Get-Text([string]$Id) { (Get-Pattern (Find-Element $Id) ([System.Windows.Automation.ValuePattern])).Current.Value }
function Get-Label([string]$Id) { (Find-Element $Id).Current.Name }
function Invoke-Button([string]$Id) { (Get-Pattern (Find-Element $Id) ([System.Windows.Automation.InvokePattern])).Invoke() }
function Select-Tab([string]$Id) { (Get-Pattern (Find-Element $Id) ([System.Windows.Automation.SelectionItemPattern])).Select(); Start-Sleep -Milliseconds 300 }
function Wait-Status([string]$Pattern) {
    $end = (Get-Date).AddSeconds(30)
    do { $text = Get-Label 'Status'; if ($text -match $Pattern -and (Find-Element 'Start').Current.IsEnabled) { return $true }; Start-Sleep -Milliseconds 200 } while ((Get-Date) -lt $end)
    Write-Host "  status is: $text"
    $false
}

$routes = [hashtable]::Synchronized(@{})
$server = Start-TestServer $routes
$process = $null
try {
    $site = $server.Url
    foreach ($i in 1..2) { New-TestEpisode $routes "demo-$i" $site "bbbb-$i" -Title "Demo $i" }
    New-TestEpisode $routes 'slow' $site 'bbbb-9' -Title 'Slow'
    $routes['/files/slow-high.mp4'] = @{ Body = [byte[]]::new(300000); Slow = $true }
    $routes['/api/contentbrowser/search/shows/demo/episodes'] = @{ Body = (@{ count = 2; results = @(
                    @{ title = 'Episode_one'; url = '/shows/demo/e1/'; upload_date = '2025-01-02T00:00:00Z' }
                    @{ title = 'Episode two'; url = '/shows/demo/e2/'; upload_date = '2025-01-01T00:00:00Z' }) } | ConvertTo-Json -Depth 4) }
    $routes['/en-us/shows/demo/e1/'] = $routes['/shows/demo-1']

    $env:LEARNVIDEODOWNLOADER_TEST_DATA = $work
    $env:LEARNVIDEODOWNLOADER_TEST_SITE = $site
    $process = Start-Process powershell.exe -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$repo\PowerShell\LearnVideoDownloader.ps1`""
    $byProcess = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
    $script:form = $null
    for ($i = 0; $i -lt 100 -and -not $form; $i++) {
        Start-Sleep -Milliseconds 300
        $script:form = [System.Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $byProcess) |
            Where-Object { $_.Current.Name -like 'Learn Video Downloader*' } | Select-Object -First 1
    }
    if (-not $form) { throw 'The window did not open' }

    Write-Host 'URL list'
    Invoke-Button 'Start'
    Write-Check (Wait-Status 'No addresses') 'an empty list is refused'
    Set-Text 'Urls' "$site/shows/demo-1`r`n`r`n$site/shows/nothing"
    Invoke-Button 'Start'
    Write-Check (Wait-Status 'Finished: 3 saved, 0 skipped, 1 failed') 'one episode saved, the missing page reported'
    Write-Check ((Get-Text 'Log') -match 'HTTP 404') 'the log says why'
    Write-Check (Test-Path "$work\downloads\videos\Demo 1_high_quality.mp4") 'the video is in videos\'
    Write-Check (Test-Path "$work\downloads\subtitles\Demo 1_en-us.vtt") 'the subtitles are in subtitles\'

    Write-Host 'Sequence'
    Select-Tab 'TabSequence'
    Set-Text 'Sample1' "$site/shows/demo-4"
    Set-Text 'Sample2' "$site/shows/demo-5"
    Set-Text 'SequenceCount' '2'
    Invoke-Button 'Start'
    Write-Check (Wait-Status 'Finished: 3 saved, 3 skipped, 0 failed') 'demo-2 saved, demo-1 skipped as already there'

    Write-Host 'From file'
    Select-Tab 'TabFile'
    [IO.File]::WriteAllText("$work\links.txt", "$site/shows/demo-2`r`n")
    Set-Text 'FilePath' "$work\links.txt"
    Invoke-Button 'Start'
    Write-Check (Wait-Status 'Finished: 0 saved, 3 skipped, 0 failed') 'the episode from the file is already there'

    Write-Host 'Show episodes'
    Select-Tab 'TabShow'
    Set-Text 'ShowName' 'demo'
    Invoke-Button 'ListShow'
    Write-Check (Wait-Status 'Tick the episodes') 'the list arrived'
    $items = (Find-Element 'Episodes').FindAll('Descendants', [System.Windows.Automation.PropertyCondition]::new(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::CheckBox))
    Write-Check ($items.Count -eq 2) 'two episodes listed'
    Invoke-Button 'Start'
    Write-Check (Wait-Status 'No addresses') 'nothing ticked, nothing downloaded'
    Set-Text 'Find' 'TWO'
    Invoke-Button 'SelectAll'
    $states = @($items | ForEach-Object { (Get-Pattern $_ ([System.Windows.Automation.TogglePattern])).Current.ToggleState })
    Write-Check ("$states" -eq 'Off On') 'Find hides the rest, Select all ticks only what is shown'
    Invoke-Button 'SelectNone'
    Set-Text 'Find' ''
    (Get-Pattern $items[0] ([System.Windows.Automation.TogglePattern])).Toggle()
    Invoke-Button 'Start'
    Write-Check (Wait-Status 'Finished: 0 saved, 3 skipped, 0 failed') 'the ticked episode is already there'

    Write-Host 'Cancel and close'
    Select-Tab 'TabList'
    Set-Text 'Urls' "$site/shows/slow"
    Invoke-Button 'Start'
    Start-Sleep -Seconds 2
    Write-Check ((Get-Label 'Status') -match 'Slow_high_quality') 'the progress of the file is shown'
    Invoke-Button 'Cancel'
    Write-Check (Wait-Status 'Cancelled') 'cancelled'
    Write-Check (-not (Get-ChildItem "$work\downloads" -Recurse -Filter 'Slow*')) 'no part of the cancelled file is left'
    Invoke-Button 'Start'
    Start-Sleep -Seconds 1
    (Get-Pattern $form ([System.Windows.Automation.WindowPattern])).Close()
    Write-Check ($process.WaitForExit(20000)) 'closing during a download ends the program'
    Write-Check (Test-Path "$work\LearnVideoDownloader.settings.json") 'the settings are saved'
} finally {
    Remove-Item Env:LEARNVIDEODOWNLOADER_TEST_DATA, Env:LEARNVIDEODOWNLOADER_TEST_SITE -ErrorAction SilentlyContinue
    if ($process -and -not $process.HasExited) { $process.Kill() }
    Stop-TestServer $server
}
Write-Host "Failures: $failures"
if ($failures) { exit 1 }
