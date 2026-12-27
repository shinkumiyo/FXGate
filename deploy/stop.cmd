@echo off
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0open.ps1" -Stop
if errorlevel 1 pause
