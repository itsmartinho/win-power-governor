# Contributing

1. Keep tests strictly read-only so CI and local runs never mutate the host power plan or process priorities.
2. Maintain compatibility with Windows PowerShell 5.1 (.NET Framework 4.x) and PowerShell 7+.
3. Run `powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-WinPowerGovernor.ps1` before opening a pull request.
