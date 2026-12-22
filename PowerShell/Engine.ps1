# The download engine of the PowerShell edition: no window here. Dot-sourced by LearnVideoDownloader.ps1 and the tests.
# Invoke-LvdBatch is the entry point; it reports through -OnEvent:
#   @{ Type = 'log'; Text }   and   @{ Type = 'progress'; Name; Percent (file); Overall (batch) }
Add-Type -AssemblyName System.Net.Http

$script:LvdApiBase = 'https://learn.microsoft.com/api/video/public/v1/entries'
$script:LvdSite = 'https://learn.microsoft.com'
$script:LvdClient = $null

function Get-LvdClient {
    if (-not $script:LvdClient) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $script:LvdClient = [System.Net.Http.HttpClient]::new()
        $script:LvdClient.Timeout = [TimeSpan]::FromSeconds(60)
    }
    $script:LvdClient
}

# Waits for a .NET task so that cancelling and a silent server both end the wait.
function Wait-LvdTask($Task, [System.Threading.CancellationToken]$Token) {
    if (-not $Task.Wait(60000, $Token)) { throw 'The server stopped answering' }
    $Task.Result
}

function Get-LvdResponse([string]$Url, [System.Threading.CancellationToken]$Token) {
    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -notin 'http', 'https') {
        throw "Not an http or https address: $Url"
    }
    $task = (Get-LvdClient).GetAsync($uri, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead, $Token)
    Wait-LvdTask $task $Token
}

function Get-LvdPageInfo([string]$Html) {
    $entryId = $null
    $title = $null
    foreach ($tag in [regex]::Matches($Html, '(?is)<meta\b[^>]*>')) {
        $attributes = @{}
        foreach ($a in [regex]::Matches($tag.Value, '(?s)([\w:-]+)\s*=\s*(?:"([^"]*)"|''([^'']*)'')')) {
            $attributes[$a.Groups[1].Value] = [System.Net.WebUtility]::HtmlDecode($a.Groups[2].Value + $a.Groups[3].Value)
        }
        if (-not $entryId -and $attributes['name'] -eq 'entryId') { $entryId = $attributes['content'] }
        if (-not $title -and $attributes['property'] -eq 'og:title') { $title = $attributes['content'] }
    }
    if ($entryId -notmatch '^[0-9A-Za-z-]+$') { $entryId = $null }
    [pscustomobject]@{ EntryId = $entryId; Title = ConvertTo-LvdFileName $title }
}

function ConvertTo-LvdFileName([string]$Text) {
    $name = ($Text -replace '\s+', ' ') -replace '[\\/*?:"<>|\x00-\x1F]', ''
    $name = ($name -replace ' {2,}', ' ').Trim()
    if ($name.Length -gt 150) { $name = $name.Substring(0, 150) }
    $name = $name.TrimEnd(' ', '.')
    if (-not $name) { return 'video' }
    if ($name -match '^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)') { $name = "_$name" }
    $name
}

function Get-LvdExtension([string]$Url) {
    $extension = [regex]::Match(([Uri]$Url).AbsolutePath, '\.[0-9A-Za-z]{1,5}$')
    $extension.Value
}

# The first number that differs between the two samples is counted from 1.
function New-LvdUrlSequence([string]$First, [string]$Second, [int]$Count) {
    $a = [regex]::Matches($First, '[0-9]+')
    $b = [regex]::Matches($Second, '[0-9]+')
    for ($i = 0; $i -lt [Math]::Min($a.Count, $b.Count); $i++) {
        if ($a[$i].Value -eq $b[$i].Value) { continue }
        $width = 1
        foreach ($sample in $a[$i].Value, $b[$i].Value) {
            if ($sample.StartsWith('0')) { $width = $sample.Length }
        }
        for ($n = 1; $n -le $Count; $n++) {
            $First.Substring(0, $a[$i].Index) + $n.ToString().PadLeft($width, '0') + $First.Substring($a[$i].Index + $a[$i].Length)
        }
        return
    }
    throw 'No number differs between the two sample addresses'
}

function Get-LvdUrlList([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "File not found: $Path" }
    @([IO.File]::ReadAllLines((Convert-Path -LiteralPath $Path)) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Writes to <Path>.part and renames at the end: a file under its own name is always complete. Throws on any failure.
function Save-LvdFile([string]$Url, [string]$Path, [System.Threading.CancellationToken]$Token, [scriptblock]$OnPercent) {
    $response = Get-LvdResponse $Url $Token
    $part = "$Path.part"
    try {
        if (-not $response.IsSuccessStatusCode) { throw "HTTP $([int]$response.StatusCode)" }
        $total = $response.Content.Headers.ContentLength
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
        $source = Wait-LvdTask ($response.Content.ReadAsStreamAsync()) $Token
        $target = [IO.File]::Create($part)
        try {
            $buffer = [byte[]]::new(65536)
            $done = 0L
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while ($true) {
                $Token.ThrowIfCancellationRequested()
                $read = Wait-LvdTask ($source.ReadAsync($buffer, 0, $buffer.Length, $Token)) $Token
                if ($read -le 0) { break }
                $target.Write($buffer, 0, $read)
                $done += $read
                if ($total -and $clock.ElapsedMilliseconds -ge 200) {
                    & $OnPercent ([int][Math]::Floor($done * 100 / $total))
                    $clock.Restart()
                }
            }
            if ($total -and $done -ne $total) { throw "Incomplete: $done of $total bytes" }
        } finally { $target.Dispose(); $source.Dispose() }
        if (Test-Path -LiteralPath $Path) { [IO.File]::Delete($Path) }
        [IO.File]::Move($part, $Path)
        & $OnPercent 100
    } finally {
        $response.Dispose()
        if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) }
    }
}

function Get-LvdVideoData([string]$Url, [string]$ApiBase, [System.Threading.CancellationToken]$Token) {
    $response = Get-LvdResponse $Url $Token
    try {
        $final = $response.RequestMessage.RequestUri.AbsoluteUri
        if (-not $response.IsSuccessStatusCode) { throw "The page answered HTTP $([int]$response.StatusCode)" }
        $page = Get-LvdPageInfo (Wait-LvdTask ($response.Content.ReadAsStringAsync()) $Token)
    } finally { $response.Dispose() }
    if (-not $page.EntryId) {
        if ($final -ne ([Uri]$Url).AbsoluteUri) { throw "No video here: the address redirected to $final (the episode may have been removed)" }
        throw 'No video on this page (no entryId)'
    }
    $response = Get-LvdResponse "$ApiBase/$($page.EntryId)?isAMS=false" $Token
    try {
        if (-not $response.IsSuccessStatusCode) { throw "The video service answered HTTP $([int]$response.StatusCode)" }
        $data = (Wait-LvdTask ($response.Content.ReadAsStringAsync()) $Token) | ConvertFrom-Json
    } finally { $response.Dispose() }
    if (-not $data.publicVideo) { throw 'The video service has no public video for this page' }
    [pscustomobject]@{ Title = $page.Title; Video = $data.publicVideo }
}

# Options: Folder, Video, Audio, Subtitles, Languages (empty = all), and optionally SkipExisting, ApiBase, Token.
function Invoke-LvdBatch {
    param([string[]]$Url, [hashtable]$Options, [scriptblock]$OnEvent)
    $token = if ($Options.Token) { $Options.Token } else { [System.Threading.CancellationToken]::None }
    $apiBase = if ($Options.ApiBase) { $Options.ApiBase } else { $script:LvdApiBase }
    $state = @{ Files = 0; Skipped = 0; Failures = 0; Index = 0 }
    $total = @($Url).Count

    function Write-LvdLog([string]$Text) { & $OnEvent @{ Type = 'log'; Text = $Text } }

    # true when saved; a cancel goes up, any other failure is reported and counted by the caller
    function Save-LvdItem([string]$Source, [string]$Kind, [string]$FileName) {
        $path = Join-Path (Join-Path $Options.Folder $Kind) $FileName
        # a file has its own name only when it arrived completely (see Save-LvdFile)
        if ($Options.SkipExisting -and [IO.File]::Exists($path)) {
            $state.Skipped++
            Write-LvdLog "  Already there: $FileName"
            return $true
        }
        Write-LvdLog "  Downloading $FileName"
        try {
            Save-LvdFile $Source $path $token {
                param($percent)
                $overall = [int][Math]::Floor($state.Index * 100 / $total)
                & $OnEvent @{ Type = 'progress'; Name = $FileName; Percent = $percent; Overall = $overall }
            }
        } catch {
            if ($token.IsCancellationRequested) { throw }
            Write-LvdLog "  Failed: $($_.Exception.GetBaseException().Message)"
            return $false
        }
        $state.Files++
        Write-LvdLog "  Saved $path"
        $true
    }

    $cancelled = $false
    foreach ($address in $Url) {
        if ($token.IsCancellationRequested) { $cancelled = $true; break }
        Write-LvdLog "Processing $($state.Index + 1)/$total`: $address"
        try {
            $data = Get-LvdVideoData $address $apiBase $token
            $title = $data.Title
            $video = $data.Video
            if ($Options.Video) {
                $saved = $false
                foreach ($quality in 'high', 'medium', 'low') {
                    $source = $video."${quality}QualityVideoUrl"
                    if (-not $source) { continue }
                    $saved = Save-LvdItem $source 'videos' "${title}_${quality}_quality$(Get-LvdExtension $source)"
                    if ($saved) { break }
                }
                if (-not $saved) { $state.Failures++; Write-LvdLog '  No video could be downloaded' }
            }
            if ($Options.Audio) {
                if (-not $video.audioUrl) { Write-LvdLog '  No audio for this video' }
                elseif (-not (Save-LvdItem $video.audioUrl 'audios' "${title}_audio$(Get-LvdExtension $video.audioUrl)")) { $state.Failures++ }
            }
            if ($Options.Subtitles) {
                $captions = @($video.captions | Where-Object { $_ -and (-not $Options.Languages -or $_.language -in $Options.Languages) })
                if (-not $captions) { Write-LvdLog '  No subtitles in the chosen languages' }
                foreach ($caption in $captions) {
                    $language = ConvertTo-LvdFileName $caption.language
                    if (-not (Save-LvdItem $caption.url 'subtitles' "${title}_$language$(Get-LvdExtension $caption.url)")) { $state.Failures++ }
                }
            }
        } catch {
            if ($token.IsCancellationRequested) { $cancelled = $true; break }
            $state.Failures++
            Write-LvdLog "  Error: $($_.Exception.GetBaseException().Message)"
        }
        $state.Index++
        & $OnEvent @{ Type = 'progress'; Name = ''; Percent = 100; Overall = [int][Math]::Floor($state.Index * 100 / $total) }
    }
    $word = if ($cancelled) { 'Cancelled' } else { 'Finished' }
    Write-LvdLog "$word. Files saved: $($state.Files). Skipped: $($state.Skipped). Failures: $($state.Failures)."
    [pscustomobject]@{ Files = $state.Files; Skipped = $state.Skipped; Failures = $state.Failures; Cancelled = $cancelled }
}

# A show's address, one of its episodes' addresses, or just its name.
function Get-LvdShowName([string]$Text) {
    $text = $Text.Trim()
    if ($text -match '^https?://[^/]+/(?:([a-z]{2,3}-[a-z]{2,4})/)?shows/([A-Za-z0-9-]+)') {
        return [pscustomobject]@{ Name = $Matches[2]; Locale = $(if ($Matches[1]) { $Matches[1] } else { 'en-us' }) }
    }
    if ($text -match '^[A-Za-z0-9-]+$') { return [pscustomobject]@{ Name = $text; Locale = 'en-us' } }
    throw "Not a show address or name: '$text'"
}

# Newest first. The catalog gives at most 30 at a time.
function Get-LvdShowEpisodes {
    param([string]$Show, [int]$Count = 30, [string]$Site, [System.Threading.CancellationToken]$Token = [System.Threading.CancellationToken]::None)
    if (-not $Site) { $Site = $script:LvdSite }
    $name = Get-LvdShowName $Show
    $episodes = [System.Collections.Generic.List[object]]::new()
    $total = 0
    do {
        $url = "$Site/api/contentbrowser/search/shows/$($name.Name)/episodes?locale=$($name.Locale)" +
            "&%24orderBy=upload_date%20desc&%24top=30&%24skip=$($episodes.Count)"
        $response = Get-LvdResponse $url $Token
        try {
            if (-not $response.IsSuccessStatusCode) { throw "The catalog answered HTTP $([int]$response.StatusCode)" }
            $page = (Wait-LvdTask ($response.Content.ReadAsStringAsync()) $Token) | ConvertFrom-Json
        } finally { $response.Dispose() }
        $total = [int]$page.count
        $results = @($page.results | Where-Object { $_ -and $_.url -like '/shows/*' })
        foreach ($r in $results) {
            if ($episodes.Count -ge $Count) { break }
            # 5.1 leaves an ISO date as text, pwsh turns it into a DateTime
            $date = if ($r.upload_date -is [datetime]) { $r.upload_date.ToString('yyyy-MM-dd') } else { "$($r.upload_date)" -replace 'T.*$', '' }
            $episodes.Add([pscustomobject]@{ Title = $r.title; Date = $date; Url = "$Site/$($name.Locale)$($r.url)" })
        }
    } while ($results.Count -and $episodes.Count -lt $Count -and $episodes.Count -lt $total)
    if (-not $episodes.Count) { throw "No episodes found for the show '$($name.Name)'" }
    [pscustomobject]@{ Total = $total; Episodes = $episodes.ToArray() }
}
