# Procedures

Repeated operations of the PowerShell edition. The checks run in GitHub Actions on every pull request: push and look at the result (`gh pr checks`); the local commands are for working on a failure. Run from the repository root; a new repeated operation gets a script and a row here.

| Task | Command | Check after |
|---|---|---|
| Lint and tests | `.\tasks.ps1 check` | `Problems: 0`, `Failed: 0` |
| Lint only / tests only | `.\tasks.ps1 lint`, `.\tasks.ps1 test` | the same |
| Drive the real window (off the screen, local server, about 30 s) | `.\tasks.ps1 gui` | `Failures: 0` |
| Start the program | `.\tasks.ps1 run` | the window opens |
| Retake the README pictures | `powershell -STA -File .\dev\Update-Screenshots.ps1` | open `docs\powershell-*.png`: made-up data, no local paths |
| Release (zip of the Windows edition on GitHub) | checklist below | `Package check: OK`, `Download check: OK` |

The tests need Pester 5.5+ and the linter PSScriptAnalyzer, both installed for Windows PowerShell 5.1.
A bug that is found gets a test that fails without the fix.

## Release

1. Raise `$script:Version` in `PowerShell\LearnVideoDownloader.ps1`, merge into `master`.
2. Check out `origin/master`; its GitHub Actions run must be green.
3. `powershell -File .\dev\New-Release.ps1` builds the zip and starts the program from it (no publishing).
4. Write the notes to `work\notes.md`, then the same command with `-Publish -NotesFile work\notes.md`.
