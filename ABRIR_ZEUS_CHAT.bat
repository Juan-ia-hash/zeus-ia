@echo off
cd /d "%~dp0"
pwsh -NoProfile -STA -File "%~dp0controller\ZEUS-Chat.ps1"
if errorlevel 1 pause
