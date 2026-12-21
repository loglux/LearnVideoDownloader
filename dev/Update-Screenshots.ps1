<#
.SYNOPSIS
    Retakes docs\powershell-list.png and docs\powershell-show.png: the window draws itself, on made-up data.
.DESCRIPTION
    The window stays off the screen, so nothing else can get into the picture. No network. Run with Windows PowerShell 5.1.
#>
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$data = Join-Path $repo 'work\shots'
[void][IO.Directory]::CreateDirectory($data)
[void][IO.Directory]::CreateDirectory((Join-Path $repo 'docs'))
$settings = Join-Path $data 'LearnVideoDownloader.settings.json'
[IO.File]::WriteAllText($settings, (@{ Folder = 'D:\Courses'; Languages = @('en-us', 'ru-ru') } | ConvertTo-Json))
$env:LEARNVIDEODOWNLOADER_TEST_DATA = $data
try { . (Join-Path $repo 'PowerShell\LearnVideoDownloader.ps1') -LoadOnly }
finally { Remove-Item Env:LEARNVIDEODOWNLOADER_TEST_DATA }

function Save-Picture([string]$Name) {
    $Window.UpdateLayout()
    [void]$Window.Dispatcher.Invoke([action] { }, [System.Windows.Threading.DispatcherPriority]::ApplicationIdle)
    $view = $Ui.Root
    $bitmap = [System.Windows.Media.Imaging.RenderTargetBitmap]::new([int]$view.ActualWidth, [int]$view.ActualHeight, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($view)
    $encoder = [System.Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create((Join-Path $repo "docs\$Name.png"))
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
    Write-Host "docs\$Name.png"
}

$Window.Show()
$page = 'https://learn.microsoft.com/en-us/shows/example-show'
$Ui.Urls.Text = "$page/getting-started`r`n$page/going-further"
Add-Log "Processing 1/2: $page/getting-started"
Add-Log '  Downloading Getting started_high_quality.mp4'
Add-Log '  Saved D:\Courses\videos\Getting started_high_quality.mp4'
Add-Log '  Downloading Getting started_audio.mp3'
$Ui.Status.Text = 'Getting started_audio.mp3: 62%'
$Ui.FileProgress.Value = 62
$Ui.Cancel.IsEnabled = $true
$Ui.Start.IsEnabled = $false
Save-Picture 'powershell-list'

$Ui.Tabs.SelectedIndex = 3
$Ui.ShowName.Text = "$page/"
$titles = 'Getting started', 'Going further', 'Working with data', 'Security basics', 'Deploying', 'Questions and answers'
for ($i = 0; $i -lt $titles.Count; $i++) {
    [void]$Ui.Episodes.Items.Add([System.Windows.Controls.CheckBox]@{ Content = "2025-0$(6 - $i)-12  $($titles[$i])"; IsChecked = $i -lt 2 })
}
$Ui.ShowInfo.Text = '6 of 6 episodes, newest first'
$Ui.Log.Clear()
$Ui.Status.Text = 'Tick the episodes, then Download'
$Ui.FileProgress.Value = 0
$Ui.Cancel.IsEnabled = $false
$Ui.Start.IsEnabled = $true
Save-Picture 'powershell-show'
$Window.Close()
