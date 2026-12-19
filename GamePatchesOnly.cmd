@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" -PatchOnly
set "rc=%errorlevel%"
echo Exit code %rc%
pause
exit /b %rc%
