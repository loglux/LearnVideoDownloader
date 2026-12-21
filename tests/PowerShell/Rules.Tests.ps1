BeforeAll {
    . (Join-Path $PSScriptRoot '..\..\PowerShell\Engine.ps1')
}

Describe 'Page parsing' {
    It 'reads entryId and og:title whatever the attribute order, decoding and cleaning the title' {
        $info = Get-LvdPageInfo '<meta content="abc-123" name="entryId"/><meta property=''og:title'' content="A &amp; B: &quot;c&quot;?   d" />'
        $info.EntryId | Should -Be 'abc-123'
        $info.Title | Should -Be 'A & B c d'
    }
    It 'returns no entryId for a page without one' {
        (Get-LvdPageInfo '<meta property="og:title" content="x">').EntryId | Should -BeNullOrEmpty
    }
    It 'refuses an entryId that would change the API address' {
        (Get-LvdPageInfo '<meta name="entryId" content="../../x?a=1">').EntryId | Should -BeNullOrEmpty
    }
}

Describe 'File names' {
    It 'makes <Text> into <Expected>' -ForEach @(
        @{ Text = 'a\b/c*d?e:f"g<h>i|j'; Expected = 'abcdefghij' }
        @{ Text = "  tab`there.  . "; Expected = 'tab here' }
        @{ Text = 'CON'; Expected = '_CON' }
        @{ Text = '..'; Expected = 'video' }
    ) {
        ConvertTo-LvdFileName $Text | Should -Be $Expected
    }
    It 'limits the length' {
        (ConvertTo-LvdFileName ('x' * 400)).Length | Should -Be 150
    }
    It 'takes the extension from the path of the address, not from its query' {
        Get-LvdExtension 'https://h/a/b.mp4?sig=x.y' | Should -Be '.mp4'
        Get-LvdExtension 'https://h/a/b' | Should -Be ''
    }
}

Describe 'URL sequence' {
    It 'starts from 1 without leading zeros' {
        New-LvdUrlSequence 'https://h/az-104-module-4' 'https://h/az-104-module-6' 3 |
            Should -Be @('https://h/az-104-module-1', 'https://h/az-104-module-2', 'https://h/az-104-module-3')
    }
    It 'keeps leading zeros' {
        New-LvdUrlSequence 'https://h/ai-900-02-fy25' 'https://h/ai-900-04-fy25' 2 |
            Should -Be @('https://h/ai-900-01-fy25', 'https://h/ai-900-02-fy25')
    }
    It 'keeps them when only the second sample shows one' {
        New-LvdUrlSequence 'https://h/e-10' 'https://h/e-02' 1 | Should -Be 'https://h/e-01'
    }
    It 'fails when no number differs' {
        { New-LvdUrlSequence 'https://h/a-1' 'https://h/a-1' 3 } | Should -Throw '*differs*'
    }
}

Describe 'List from a file' {
    It 'skips empty lines and reads past a BOM' {
        $path = Join-Path $TestDrive 'links.txt'
        [IO.File]::WriteAllText($path, "https://h/1`r`n`r`n   `r`n  https://h/2  `n", [Text.UTF8Encoding]::new($true))
        Get-LvdUrlList $path | Should -Be @('https://h/1', 'https://h/2')
    }
    It 'says which file is missing' {
        { Get-LvdUrlList (Join-Path $TestDrive 'no.txt') } | Should -Throw '*no.txt*'
    }
}
