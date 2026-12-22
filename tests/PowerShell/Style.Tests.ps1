BeforeAll {
    $folder = Join-Path $PSScriptRoot '..\..\PowerShell'
    $script:xaml = [xml][IO.File]::ReadAllText((Join-Path $folder 'MainWindow.xaml'))
    $script:code = [IO.File]::ReadAllText((Join-Path $folder 'LearnVideoDownloader.ps1'))
}

Describe 'One set of styles for the window' {
    It 'sets no look on a single element: only in Window.Resources' {
        $look = 'Margin', 'Padding', 'Width', 'Height', 'MinHeight', 'Foreground', 'Background', 'FontFamily', 'FontSize', 'FontWeight',
            'VerticalAlignment', 'VerticalContentAlignment'
        $found = foreach ($element in $xaml.SelectNodes('//*')) {
            if ($element.LocalName -in 'Window', 'Setter', 'RowDefinition', 'ColumnDefinition') { continue }
            foreach ($attribute in $element.Attributes) {
                if ($attribute.Name -in $look) { "$($element.LocalName) $($attribute.Name)=$($attribute.Value)" }
            }
        }
        $found | Should -BeNullOrEmpty
    }
    It 'sets no look from the code either' {
        $code | Should -Not -Match '\.(Margin|Padding|Width|Height|Foreground|Background|FontFamily|FontSize)\s*='
    }
}
