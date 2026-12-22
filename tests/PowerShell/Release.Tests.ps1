Describe 'Release script' {
    It 'never waits with Start-Process -Wait: that waits for the window it opens, until a person closes it' {
        $script = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\..\dev\New-Release.ps1'))
        $script | Should -Not -Match '(?m)^[^#\r\n]*Start-Process[^\r\n]*\s-Wait\b'
    }
}
