@echo off
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0open-vm.ps1" %*
exit /b %errorlevel%
