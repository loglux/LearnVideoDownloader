<#
.SYNOPSIS
    Builds the zip of the Windows edition, checks that it starts, and with -Publish makes the GitHub release.
.DESCRIPTION
    The version is $script:Version in PowerShell\LearnVideoDownloader.ps1; the tag is v<version>.
    The zip holds only files that git tracks, so local settings and downloads cannot get into it:
      LearnVideoDownloader-<version>\LearnVideoDownloader.cmd, README.txt, PowerShell\...
    Package check: the zip is unpacked into work\release\check and started through its .cmd in the test mode
    (window off the screen), then closed. No network, except for publishing.
.PARAMETER Publish
    Also create the tag and the release from origin/master, which must be the commit checked out, with a clean tree.
.PARAMETER NotesFile
    Release notes (Markdown); required with -Publish.
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\dev\New-Release.ps1
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\dev\New-Release.ps1 -Publish -NotesFile work\notes.md
.NOTES
    Check after: "Package check: OK", with -Publish also "Download check: OK".
#>
param([switch]$Publish, [string]$NotesFile)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo
Add-Type -AssemblyName System.IO.Compression.FileSystem, UIAutomationClient, UIAutomationTypes

$source = [IO.File]::ReadAllText((Join-Path $repo 'PowerShell\LearnVideoDownloader.ps1'))
$version = [regex]::Match($source, "\`$script:Version = '(\d+\.\d+\.\d+)'").Groups[1].Value
if (-not $version) { throw 'No version in PowerShell\LearnVideoDownloader.ps1' }
$tag = "v$version"

if ($Publish) {
    if (-not $NotesFile -or -not (Test-Path -LiteralPath $NotesFile)) { throw '-Publish needs -NotesFile' }
    if (git status --porcelain) { throw 'The tree is not clean' }
    git fetch -q origin master
    if ($LASTEXITCODE) { throw 'git fetch failed' }
    $head = git rev-parse HEAD
    if ($head -ne (git rev-parse origin/master)) { throw 'Check out origin/master first: a release is made from it' }
    if (git ls-remote --tags origin "refs/tags/$tag") { throw "$tag already exists: raise the version" }
}

$work = Join-Path $repo 'work\release'
if (Test-Path $work) { [IO.Directory]::Delete($work, $true) }
$name = "LearnVideoDownloader-$version"
$stage = Join-Path $work "stage\$name"
[void][IO.Directory]::CreateDirectory((Join-Path $stage 'PowerShell'))

foreach ($file in git ls-files PowerShell) { Copy-Item -LiteralPath $file -Destination (Join-Path $stage $file) }
[IO.File]::WriteAllText((Join-Path $stage 'LearnVideoDownloader.cmd'),
    "@echo off`r`nstart `"`" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"%~dp0PowerShell\LearnVideoDownloader.ps1`"`r`n")
[IO.File]::WriteAllText((Join-Path $stage 'README.txt'), (@(
            "Learn Video Downloader $version"
            ''
            'Start: double-click LearnVideoDownloader.cmd. Needs only Windows PowerShell 5.1, which is part of Windows.'
            'Windows may warn about a file from the internet: check that you got the zip from the address below.'
            'Downloads go to the "downloads" folder here unless you choose another one.'
            ''
            'https://github.com/loglux/LearnVideoDownloader'
        ) -join "`r`n"))

$zip = Join-Path $work "$name.zip"
[IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $work 'stage'), $zip)

# Package check: what a user does - unpack, start the .cmd
$check = Join-Path $work 'check'
[IO.Compression.ZipFile]::ExtractToDirectory($zip, $check)
$unpacked = Join-Path $check $name
$env:LEARNVIDEODOWNLOADER_TEST_DATA = Join-Path $work 'data'
[void][IO.Directory]::CreateDirectory($env:LEARNVIDEODOWNLOADER_TEST_DATA)
# not -Wait: it also waits for what cmd starts, so for the window itself to be closed by someone
try { $launcher = Start-Process cmd.exe -PassThru -WindowStyle Hidden -ArgumentList '/c', "`"$unpacked\LearnVideoDownloader.cmd`"" }
finally { Remove-Item Env:LEARNVIDEODOWNLOADER_TEST_DATA }

$window = $null
$process = $null
try {
    if (-not $launcher.WaitForExit(15000)) { throw 'Package check failed: the .cmd did not return' }
    $deadline = (Get-Date).AddSeconds(30)
    while (-not $window -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        # only the copy started from this folder: the user may have the program open
        $process = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
            Where-Object { $_.CommandLine -like "*$unpacked*" } | Select-Object -First 1
        if (-not $process) { continue }
        $byProcess = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$process.ProcessId)
        $window = [System.Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $byProcess) |
            Where-Object { $_.Current.Name -eq "Learn Video Downloader $version" } | Select-Object -First 1
    }
    if (-not $window) { throw 'Package check failed: the window did not open from the .cmd' }
    $window.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern).Close()
    Wait-Process -Id $process.ProcessId -Timeout 20
} finally {
    if ($process) { Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue }
}
Write-Host "Package check: OK  $zip ($([int]((Get-Item $zip).Length / 1KB)) KB)"

if (-not $Publish) { return }
gh release create $tag $zip --target $head --title "Learn Video Downloader $version (Windows)" --notes-file $NotesFile
if ($LASTEXITCODE) { throw 'gh release create failed' }
$back = Join-Path $work 'back'
gh release download $tag --pattern "$name.zip" --dir $back
if ($LASTEXITCODE -or (Get-FileHash (Join-Path $back "$name.zip")).Hash -ne (Get-FileHash $zip).Hash) { throw 'Download check failed' }
Write-Host 'Download check: OK'
