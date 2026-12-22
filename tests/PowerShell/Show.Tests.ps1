BeforeAll {
    . (Join-Path $PSScriptRoot '..\..\PowerShell\Engine.ps1')
    . (Join-Path $PSScriptRoot '..\LocalServer.ps1')
    $script:routes = [hashtable]::Synchronized(@{})
    $script:server = Start-TestServer $routes

    function New-Page([int]$From, [int]$To, [int]$Count) {
        $results = @(for ($i = $From; $i -le $To; $i++) { @{ title = "Episode $i"; url = "/shows/demo/episode-$i/"; upload_date = '2025-05-29T16:00:00Z' } })
        @{ Body = (@{ results = $results; count = $Count } | ConvertTo-Json -Depth 4) }
    }
    $routes['/api/contentbrowser/search/shows/demo/episodes|0'] = New-Page 1 30 35
    $routes['/api/contentbrowser/search/shows/demo/episodes|30'] = New-Page 31 35 35
    $routes['/api/contentbrowser/search/shows/empty/episodes|0'] = @{ Body = '{"facets":{},"results":[],"count":0}' }
}
AfterAll { Stop-TestServer $server }

Describe 'Show address' {
    It 'takes the show and the locale from <Text>' -ForEach @(
        @{ Text = 'https://learn.microsoft.com/en-us/shows/data-exposed/'; Name = 'data-exposed'; Locale = 'en-us' }
        @{ Text = 'https://learn.microsoft.com/ru-ru/shows/data-exposed/some-episode/?x=1'; Name = 'data-exposed'; Locale = 'ru-ru' }
        @{ Text = 'https://learn.microsoft.com/shows/data-exposed'; Name = 'data-exposed'; Locale = 'en-us' }
        @{ Text = ' data-exposed '; Name = 'data-exposed'; Locale = 'en-us' }
    ) {
        $show = Get-LvdShowName $Text
        $show.Name | Should -Be $Name
        $show.Locale | Should -Be $Locale
    }
    It 'refuses <Text>' -ForEach @(@{ Text = 'https://learn.microsoft.com/en-us/training/' }, @{ Text = 'a b' }, @{ Text = '' }) {
        { Get-LvdShowName $Text } | Should -Throw '*show*'
    }
}

Describe 'Episode list' {
    It 'reads every page of 30 and makes full addresses' {
        $list = Get-LvdShowEpisodes -Show 'demo' -Count 100 -Site $server.Url
        $list.Total | Should -Be 35
        $list.Episodes.Count | Should -Be 35
        $list.Episodes[34].Url | Should -Be "$($server.Url)/en-us/shows/demo/episode-35/"
        $list.Episodes[0].Date | Should -Be '2025-05-29'
    }
    It 'stops at the number asked for' {
        (Get-LvdShowEpisodes -Show 'demo' -Count 10 -Site $server.Url).Episodes.Count | Should -Be 10
    }
    It 'says so when the show has no episodes' {
        { Get-LvdShowEpisodes -Show 'empty' -Count 10 -Site $server.Url } | Should -Throw '*No episodes*'
    }
}
