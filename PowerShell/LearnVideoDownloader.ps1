<#
.SYNOPSIS
    Downloads video, audio and subtitles of Microsoft Learn episodes. Windows PowerShell 5.1, WPF.
.PARAMETER LoadOnly
    Builds the window without showing it (for dev\Update-Screenshots.ps1).
.NOTES
    Test mode, set only by the tests: LEARNVIDEODOWNLOADER_TEST_DATA=<folder> keeps the settings and downloads there and
    puts the window off the screen; LEARNVIDEODOWNLOADER_TEST_SITE=<http://localhost:port> replaces learn.microsoft.com.
#>
param([switch]$LoadOnly)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$script:Version = '1.1.0'
$script:EnginePath = Join-Path $PSScriptRoot 'Engine.ps1'
. $EnginePath

$script:TestData = $env:LEARNVIDEODOWNLOADER_TEST_DATA
$script:TestSite = $env:LEARNVIDEODOWNLOADER_TEST_SITE
$script:Root = Split-Path $PSScriptRoot -Parent
$script:SettingsPath = Join-Path $(if ($TestData) { $TestData } else { $PSScriptRoot }) 'LearnVideoDownloader.settings.json'
$script:Job = $null

$script:Window = [System.Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'MainWindow.xaml')))
$script:Ui = @{}
foreach ($node in ([xml][IO.File]::ReadAllText((Join-Path $PSScriptRoot 'MainWindow.xaml'))).SelectNodes('//*[@*[local-name()="Name"]]')) {
    $name = $node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    $Ui[$name] = $Window.FindName($name)
}
$Window.Title = "Learn Video Downloader $Version"

function Add-Log([string]$Text) {
    $Ui.Log.AppendText("$Text`r`n")
    $Ui.Log.ScrollToEnd()
}

$settings = @{ Folder = Join-Path $(if ($TestData) { $TestData } else { $Root }) 'downloads'
    Video = $true; Audio = $true; Subtitles = $true; SkipExisting = $true; Languages = @('en-us') }
if (Test-Path -LiteralPath $SettingsPath) {
    try {
        $saved = [IO.File]::ReadAllText($SettingsPath) | ConvertFrom-Json
        foreach ($p in $saved.PSObject.Properties) { $settings[$p.Name] = $p.Value }
    } catch { Add-Log "The settings file could not be read, using the defaults: $($_.Exception.Message)" }
}
$Ui.Folder.Text = $settings.Folder
foreach ($kind in 'Video', 'Audio', 'Subtitles', 'SkipExisting') { $Ui[$kind].IsChecked = [bool]$settings[$kind] }
foreach ($language in 'en-us', 'ru-ru', 'zh-cn', 'zh-tw', 'ko-kr', 'it-it', 'pt-pt', 'ja-jp', 'pl-pl', 'de-de', 'cs-cz', 'es-es', 'fr-fr') {
    $box = [System.Windows.Controls.CheckBox]@{ Content = $language; IsChecked = $language -in @($settings.Languages); Style = $Window.FindResource('Tick') }
    [System.Windows.Automation.AutomationProperties]::SetAutomationId($box, "Language-$language")
    [void]$Ui.Languages.Children.Add($box)
}

function Get-Language { @($Ui.Languages.Children | Where-Object IsChecked | ForEach-Object Content) }

function Save-Setting {
    $data = [ordered]@{ Folder = $Ui.Folder.Text; Video = [bool]$Ui.Video.IsChecked; Audio = [bool]$Ui.Audio.IsChecked
        Subtitles = [bool]$Ui.Subtitles.IsChecked
        SkipExisting = [bool]$Ui.SkipExisting.IsChecked; Languages = @(Get-Language) }
    try { [IO.File]::WriteAllText($SettingsPath, ($data | ConvertTo-Json)) }
    catch { Add-Log "The settings could not be saved: $($_.Exception.Message)" }
}

function Get-Number($Box) {
    $number = 0
    if (-not [int]::TryParse($Box.Text, [ref]$number) -or $number -lt 1 -or $number -gt 1000) { throw "Not a number from 1 to 1000: '$($Box.Text)'" }
    $number
}

function Get-SelectedUrl {
    switch ($Ui.Tabs.SelectedIndex) {
        0 { @($Ui.Urls.Text -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        1 { @(New-LvdUrlSequence $Ui.Sample1.Text.Trim() $Ui.Sample2.Text.Trim() (Get-Number $Ui.SequenceCount)) }
        2 { @(Get-LvdUrlList $Ui.FilePath.Text.Trim().Trim('"')) }
        3 { @($Ui.Episodes.Items | Where-Object IsChecked | ForEach-Object Tag) }
    }
}

# Shows only the episodes whose title has the text of the Find box.
function Select-ByTitle {
    $find = $Ui.Find.Text.Trim()
    foreach ($box in $Ui.Episodes.Items) {
        $match = -not $find -or "$($box.Content)".IndexOf($find, [StringComparison]::CurrentCultureIgnoreCase) -ge 0
        $box.Visibility = if ($match) { 'Visible' } else { 'Collapsed' }
    }
}

function Set-Busy([bool]$Busy) {
    foreach ($name in 'Start', 'ListShow') { $Ui[$name].IsEnabled = -not $Busy }
    $Ui.Cancel.IsEnabled = $Busy
}

# The work runs in its own runspace and only fills a queue; the timer below empties it on the window's thread.
function Start-Worker([hashtable]$Work) {
    $queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
    $cancel = [System.Threading.CancellationTokenSource]::new()
    $shell = [powershell]::Create()
    [void]$shell.AddScript({
            param($engine, $work, $queue, $token)
            $ErrorActionPreference = 'Stop'
            try {
                . $engine
                if ($work.Kind -eq 'list') {
                    $list = Get-LvdShowEpisodes -Show $work.Show -Count $work.Count -Site $work.Site -Token $token
                    $queue.Enqueue(@{ Type = 'episodes'; List = $list })
                } else {
                    $work.Options.Token = $token
                    $result = Invoke-LvdBatch -Url $work.Url -Options $work.Options -OnEvent { param($e) $queue.Enqueue($e) }
                    $word = if ($result.Cancelled) { 'Cancelled' } else { 'Finished' }
                    $queue.Enqueue(@{ Type = 'status'; Text = "$word`: $($result.Files) saved, $($result.Skipped) skipped, $($result.Failures) failed" })
                }
            } catch {
                $message = if ($token.IsCancellationRequested) { 'Cancelled' } else { "Error: $($_.Exception.GetBaseException().Message)" }
                $queue.Enqueue(@{ Type = 'log'; Text = $message })
                $queue.Enqueue(@{ Type = 'status'; Text = $message })
            }
        }).AddArgument($EnginePath).AddArgument($Work).AddArgument($queue).AddArgument($cancel.Token)
    $script:Job = @{ Shell = $shell; Handle = $shell.BeginInvoke(); Queue = $queue; Cancel = $cancel }
    Set-Busy $true
}

function Update-FromJob {
    if (-not $Job) { return }
    $finished = $Job.Handle.IsCompleted      # read before emptying: nothing is added after it completes
    $message = $null
    while ($Job.Queue.TryDequeue([ref]$message)) {
        switch ($message.Type) {
            'log' { Add-Log $message.Text }
            'status' { $Ui.Status.Text = $message.Text }
            'progress' {
                $Ui.FileProgress.Value = $message.Percent
                $Ui.OverallProgress.Value = $message.Overall
                if ($message.Name) { $Ui.Status.Text = "$($message.Name): $($message.Percent)%" }
            }
            'episodes' {
                $Ui.Episodes.Items.Clear()
                foreach ($episode in $message.List.Episodes) {
                    $box = [System.Windows.Controls.CheckBox]@{ Content = "$($episode.Date)  $($episode.Title -replace '_', '__')"; Tag = $episode.Url }
                    [void]$Ui.Episodes.Items.Add($box)
                }
                Select-ByTitle
                $Ui.ShowInfo.Text = "$($message.List.Episodes.Count) of $($message.List.Total) episodes, newest first"
                $Ui.Status.Text = 'Tick the episodes, then Download'
            }
        }
    }
    if ($finished) {
        $Job.Shell.Dispose()
        $Job.Cancel.Dispose()
        $script:Job = $null
        Set-Busy $false
    }
}

$Ui.Start.Add_Click({
        try {
            $urls = @(Get-SelectedUrl)
            if (-not $urls.Count) { throw 'No addresses to download' }
            if (-not ($Ui.Video.IsChecked -or $Ui.Audio.IsChecked -or $Ui.Subtitles.IsChecked)) { throw 'Nothing to download is ticked' }
            $folder = $Ui.Folder.Text.Trim()
            if (-not $folder) { throw 'Choose a folder to save to' }
            if (-not [IO.Path]::IsPathRooted($folder)) { $folder = Join-Path $Root $folder }
            $languages = @(Get-Language)
            if ($Ui.Subtitles.IsChecked -and -not $languages.Count) { throw 'Tick at least one subtitle language' }
            $options = @{ Folder = $folder; Video = [bool]$Ui.Video.IsChecked; Audio = [bool]$Ui.Audio.IsChecked
                Subtitles = [bool]$Ui.Subtitles.IsChecked; Languages = $languages; SkipExisting = [bool]$Ui.SkipExisting.IsChecked }
            if ($TestSite) { $options.ApiBase = "$TestSite/api" }
            Save-Setting
            $Ui.Log.Clear()
            $Ui.FileProgress.Value = 0
            $Ui.OverallProgress.Value = 0
            $Ui.Status.Text = 'Starting...'
            Start-Worker @{ Kind = 'download'; Url = $urls; Options = $options }
        } catch { $Ui.Status.Text = $_.Exception.Message; Add-Log $_.Exception.Message }
    })
$Ui.ListShow.Add_Click({
        try {
            $count = Get-Number $Ui.ShowCount
            [void](Get-LvdShowName $Ui.ShowName.Text)
            $Ui.Episodes.Items.Clear()
            $Ui.ShowInfo.Text = ''
            $Ui.Status.Text = 'Reading the episode list...'
            Start-Worker @{ Kind = 'list'; Show = $Ui.ShowName.Text; Count = $count; Site = $TestSite }
        } catch { $Ui.Status.Text = $_.Exception.Message; Add-Log $_.Exception.Message }
    })
$Ui.Cancel.Add_Click({ if ($Job) { $Job.Cancel.Cancel(); $Ui.Status.Text = 'Cancelling...' } })
$Ui.Find.Add_TextChanged({ Select-ByTitle })
$Ui.SelectAll.Add_Click({ foreach ($box in $Ui.Episodes.Items) { if ($box.Visibility -eq 'Visible') { $box.IsChecked = $true } } })
$Ui.SelectNone.Add_Click({ foreach ($box in $Ui.Episodes.Items) { $box.IsChecked = $false } })
$Ui.BrowseFile.Add_Click({
        $dialog = [Microsoft.Win32.OpenFileDialog]@{ Filter = 'Text files (*.txt)|*.txt|All files (*.*)|*.*' }
        if ($dialog.ShowDialog($Window)) { $Ui.FilePath.Text = $dialog.FileName }
    })
$Ui.BrowseFolder.Add_Click({
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = [System.Windows.Forms.FolderBrowserDialog]::new()
        $dialog.SelectedPath = $Ui.Folder.Text
        if ($dialog.ShowDialog() -eq 'OK') { $Ui.Folder.Text = $dialog.SelectedPath }
        $dialog.Dispose()
    })
$Ui.OpenFolder.Add_Click({
        $folder = $Ui.Folder.Text.Trim()
        if ($folder -and (Test-Path -LiteralPath $folder -PathType Container)) { Start-Process explorer.exe "`"$folder`"" }
        else { $Ui.Status.Text = 'The folder does not exist yet' }
    })

$timer = [System.Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(100)
$timer.Add_Tick({ Update-FromJob })

$Window.Add_Closing({
        $timer.Stop()
        if ($Job) {
            $Job.Cancel.Cancel()
            [void]$Job.Handle.AsyncWaitHandle.WaitOne(10000)
        }
        if (-not $LoadOnly) { Save-Setting }
    })

if ($TestData) {
    $Window.WindowStartupLocation = 'Manual'
    $Window.Left = -20000
    $Window.ShowActivated = $false
}
if ($LoadOnly) { return }
$timer.Start()
[void]$Window.ShowDialog()
