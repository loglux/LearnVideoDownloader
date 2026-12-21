# Procedures

Repeated operations of the PowerShell edition. Run from the repository root; a new repeated operation gets a script and a row here.

| Task | Command | Check after |
|---|---|---|
| Lint and tests (after every change, before a push) | `.\tasks.ps1 check` | `Problems: 0`, `Failed: 0` |
| Lint only / tests only | `.\tasks.ps1 lint`, `.\tasks.ps1 test` | the same |
| Drive the real window (off the screen, local server, about 30 s) | `.\tasks.ps1 gui` | `Failures: 0` |
| Start the program | `.\tasks.ps1 run` | the window opens |
| Run the checks before every push | `.\tasks.ps1 hooks`, once per clone | |
| Retake the README pictures | `powershell -STA -File .\dev\Update-Screenshots.ps1` | open `docs\powershell-*.png`: made-up data, no local paths |

The tests need Pester 5.5+ and the linter PSScriptAnalyzer, both installed for Windows PowerShell 5.1.
A bug that is found gets a test that fails without the fix.
