BeforeAll {
    . (Join-Path $PSScriptRoot '..\..\PowerShell\Engine.ps1')
    . (Join-Path $PSScriptRoot '..\LocalServer.ps1')
    $script:routes = [hashtable]::Synchronized(@{})
    $script:server = Start-TestServer $routes
    $base = $server.Url
    New-TestEpisode $routes 'good' $base 'aaaa-1'
    New-TestEpisode $routes 'nohigh' $base 'aaaa-2' -High 'missing'
    New-TestEpisode $routes 'onlylow' $base 'aaaa-3' -High 'missing' -Medium 'missing'
    New-TestEpisode $routes 'novideo' $base 'aaaa-4' -High 'missing' -Medium 'missing' -Low 'missing'
    New-TestEpisode $routes 'cut' $base 'aaaa-5'
    $routes['/files/cut-high.mp4'] = @{ Body = [byte[]]::new(200000); Cut = $true }
    New-TestEpisode $routes 'slow' $base 'aaaa-6'
    $routes['/files/slow-high.mp4'] = @{ Body = [byte[]]::new(60000); Slow = $true }
    $routes['/shows/retired'] = @{ Status = 302; Location = "$base/elsewhere"; Body = '' }
    $routes['/elsewhere'] = @{ Body = '<html><title>Search</title></html>' }

    function Invoke-TestBatch([string[]]$Name, [hashtable]$Extra = @{}) {
        $folder = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $events = [System.Collections.Generic.List[object]]::new()
        $options = @{ Folder = $folder; Video = $true; Audio = $true; Subtitles = $true; Languages = @('en-us'); ApiBase = "$base/api" }
        foreach ($key in $Extra.Keys) { $options[$key] = $Extra[$key] }
        $result = Invoke-LvdBatch -Url @($Name | ForEach-Object { "$base/shows/$_" }) -Options $options -OnEvent { param($e) $events.Add($e) }
        [pscustomobject]@{ Result = $result; Folder = $folder; Events = $events
            Log = (@($events | Where-Object Type -EQ 'log' | ForEach-Object Text) -join "`n")
            Files = @(Get-ChildItem $folder -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object Name | Sort-Object) }
    }
}
AfterAll { Stop-TestServer $server }

Describe 'One episode' {
    It 'saves the best video, the audio and only the chosen subtitles, into their folders' {
        $run = Invoke-TestBatch 'good'
        $run.Files | Should -Be @('Module one & two_audio.mp3', 'Module one & two_en-us.vtt', 'Module one & two_high_quality.mp4')
        Get-Content (Join-Path $run.Folder 'videos\Module one & two_high_quality.mp4') -Raw | Should -Be 'video-high'
        $run.Result.Files | Should -Be 3
        $run.Result.Failures | Should -Be 0
    }
    It 'saves only what was asked for' {
        (Invoke-TestBatch 'good' @{ Video = $false; Subtitles = $false }).Files | Should -Be 'Module one & two_audio.mp3'
    }
}

Describe 'Regression: quality fallback (Python counted a failed download as a success)' {
    It 'goes to medium when high fails' {
        $run = Invoke-TestBatch 'nohigh'
        $run.Files | Should -Contain 'Module one & two_medium_quality.mp4'
        $run.Result.Failures | Should -Be 0
    }
    It 'goes to low when high and medium fail' {
        (Invoke-TestBatch 'onlylow').Files | Should -Contain 'Module one & two_low_quality.mp4'
    }
    It 'reports a failure when no quality works, and still saves the rest' {
        $run = Invoke-TestBatch 'novideo'
        $run.Result.Failures | Should -Be 1
        $run.Result.Files | Should -Be 2
        $run.Log | Should -Match 'No video could be downloaded'
    }
    It 'treats a dropped connection as a failure and leaves no partial file' {
        $run = Invoke-TestBatch 'cut'
        $run.Files | Should -Contain 'Module one & two_medium_quality.mp4'
        $run.Files | Where-Object { $_ -like '*high*' -or $_ -like '*.part' } | Should -BeNullOrEmpty
    }
}

Describe 'Regression: messages and percentages reach the caller (lost in the Gradio interface)' {
    It 'reports log lines, file progress up to 100 and overall progress up to 100' {
        $run = Invoke-TestBatch 'good', 'nohigh'
        $run.Log | Should -Match 'Processing 2/2'
        $run.Log | Should -Match 'Saved'
        $progress = @($run.Events | Where-Object Type -EQ 'progress')
        $progress.Percent | Should -Contain 100
        $progress[-1].Overall | Should -Be 100
    }
}

Describe 'Regression: a retired episode that redirects elsewhere' {
    It 'says where it went and goes on to the next one' {
        $run = Invoke-TestBatch 'retired', 'good'
        $run.Log | Should -Match 'redirected to .*/elsewhere'
        $run.Result.Failures | Should -Be 1
        $run.Result.Files | Should -Be 3
    }
}

Describe 'Already downloaded files' {
    BeforeAll {
        $script:first = Invoke-TestBatch 'good'
        $script:video = Join-Path $first.Folder 'videos\Module one & two_high_quality.mp4'
    }
    It 'leaves them alone and says so when asked to skip' {
        Set-Content -LiteralPath $video -Value 'kept' -NoNewline
        $again = Invoke-TestBatch 'good' @{ Folder = $first.Folder; SkipExisting = $true }
        Get-Content -LiteralPath $video -Raw | Should -Be 'kept'
        $again.Result.Files | Should -Be 0
        $again.Result.Skipped | Should -Be 3
        $again.Result.Failures | Should -Be 0
        $again.Log | Should -Match 'Already there'
    }
    It 'downloads them again otherwise' {
        Set-Content -LiteralPath $video -Value 'old' -NoNewline
        (Invoke-TestBatch 'good' @{ Folder = $first.Folder }).Result.Files | Should -Be 3
        Get-Content -LiteralPath $video -Raw | Should -Be 'video-high'
    }
}

Describe 'Errors and cancelling' {
    It 'refuses an address that is not http or https' {
        $events = [System.Collections.Generic.List[object]]::new()
        $result = Invoke-LvdBatch -Url 'file:///c:/windows/win.ini' -Options @{ Folder = "$TestDrive\x"; Video = $true } -OnEvent { param($e) $events.Add($e) }
        $result.Failures | Should -Be 1
        ($events.Text -join ' ') | Should -Match 'http'
    }
    It 'stops in the middle of a file, without falling back and without leaving the .part' {
        $cancel = [System.Threading.CancellationTokenSource]::new()
        $cancel.CancelAfter(1500)
        $run = Invoke-TestBatch 'slow', 'good' @{ Token = $cancel.Token }
        $run.Result.Cancelled | Should -BeTrue
        $run.Files | Should -BeNullOrEmpty
    }
}
