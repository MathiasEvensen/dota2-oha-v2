@echo off
REM Open Hyper AI v2 - install (no admin needed)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0oha-v2.ps1" install %*
pause
