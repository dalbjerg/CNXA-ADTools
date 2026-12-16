@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -File "%~dp0AVDManager.ps1" %*
if errorlevel 1 (
    echo.
    echo AVD Manager could not start or returned an error.
    echo If PowerShell says the downloaded script is not digitally signed, see README.md.
    echo Check Get-ExecutionPolicy -List and follow your organization's signing policy.
    pause
)
