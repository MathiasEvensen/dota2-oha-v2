@echo off
REM Open Hyper AI v2 - uninstall and restore the previous bot script
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0oha-v2.ps1" uninstall %*
pause
