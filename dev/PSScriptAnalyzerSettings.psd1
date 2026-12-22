@{
    # PSScriptAnalyzer settings for dev\Test-Syntax.ps1. The excluded rules are noise for this code, not risk.
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSUseShouldProcessForStateChangingFunctions' # internal helpers, not exported cmdlets
        'PSUseSingularNouns'                          # plural names that read right
        'PSReviewUnusedParameter'                     # false positives: parameters used inside script blocks and handlers
    )
}
