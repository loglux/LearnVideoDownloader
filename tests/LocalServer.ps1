# A small HTTP server on localhost for the tests; dot-source it. $Routes: path -> @{ Status; Body; Location; Cut; Slow }
#   Body: string or byte[]; Cut: announce the full length, send half and drop the connection; Slow: send in pieces.
function Start-TestServer([hashtable]$Routes) {
    $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $probe.Start(); $port = $probe.LocalEndpoint.Port; $probe.Stop()
    $listener = [System.Net.HttpListener]::new()
    $listener.Prefixes.Add("http://localhost:$port/")
    $listener.Start()
    $shell = [powershell]::Create()
    [void]$shell.AddScript({
            param($listener, $routes)
            while ($listener.IsListening) {
                try { $context = $listener.GetContext() } catch { break }
                try {
                    $response = $context.Response
                    $path = $context.Request.Url.AbsolutePath
                    $route = $routes["$path|$($context.Request.QueryString['$skip'])"]
                    if (-not $route) { $route = $routes[$path] }
                    if (-not $route) { $route = @{ Status = 404; Body = 'not found' } }
                    $response.StatusCode = if ($route.Status) { $route.Status } else { 200 }
                    if ($route.Location) { $response.Headers['Location'] = $route.Location }
                    $body = if ($route.Body -is [byte[]]) { $route.Body } else { [Text.Encoding]::UTF8.GetBytes([string]$route.Body) }
                    $response.ContentLength64 = $body.Length
                    if ($route.Cut) {
                        $response.OutputStream.Write($body, 0, [int]($body.Length / 2)); $response.OutputStream.Flush(); $response.Abort()
                        continue
                    }
                    if ($route.Slow) {
                        for ($i = 0; $i -lt $body.Length; $i += 1024) {
                            $response.OutputStream.Write($body, $i, [Math]::Min(1024, $body.Length - $i)); $response.OutputStream.Flush()
                            Start-Sleep -Milliseconds 100
                        }
                    } elseif ($body.Length) { $response.OutputStream.Write($body, 0, $body.Length) }
                    $response.Close()
                } catch { try { $context.Response.Abort() } catch { $null = $_ } }  # the client went away
            }
        }).AddArgument($listener).AddArgument($Routes)
    $handle = $shell.BeginInvoke()
    [pscustomobject]@{ Url = "http://localhost:$port"; Listener = $listener; Shell = $shell; Handle = $handle }
}

function Stop-TestServer($Server) {
    $Server.Listener.Stop(); $Server.Listener.Close()
    [void]$Server.Handle.AsyncWaitHandle.WaitOne(10000)
    $Server.Shell.Dispose()
}

# A made-up Learn site: one episode page and its API answer. -High/-Medium/-Low: 'ok', 'missing' or 'none'.
function New-TestEpisode([hashtable]$Routes, [string]$Name, [string]$Base, [string]$Id,
    [string]$High = 'ok', [string]$Medium = 'ok', [string]$Low = 'ok', [string]$Title = 'Module: &quot;one&quot;  &amp; two?', [string]$Api = "/api") {
    $video = [ordered]@{}
    foreach ($q in @(@('highQualityVideoUrl', $High, 'high'), @('mediumQualityVideoUrl', $Medium, 'mid'), @('lowQualityVideoUrl', $Low, 'low'))) {
        $video[$q[0]] = if ($q[1] -eq 'none') { '' } else { "$Base/files/$Name-$($q[2]).mp4" }
        if ($q[1] -eq 'ok') { $Routes["/files/$Name-$($q[2]).mp4"] = @{ Body = "video-$($q[2])" } }
    }
    $video.audioUrl = "$Base/files/$Name.mp3"
    $video.captions = @(@{ language = 'en-us'; url = "$Base/files/$Name-en.vtt" }, @{ language = 'ru-ru'; url = "$Base/files/$Name-ru.vtt" })
    $Routes["/files/$Name.mp3"] = @{ Body = 'audio' }
    $Routes["/files/$Name-en.vtt"] = @{ Body = 'WEBVTT en' }
    $Routes["/files/$Name-ru.vtt"] = @{ Body = 'WEBVTT ru' }
    $Routes["/shows/$Name"] = @{ Body = "<html><head><meta content=`"$Id`" name=`"entryId`" /><meta property=`"og:title`" content=`"$Title`" /></head></html>" }
    $Routes["$Api/$Id"] = @{ Body = (@{ publicVideo = $video } | ConvertTo-Json -Depth 5) }
}
