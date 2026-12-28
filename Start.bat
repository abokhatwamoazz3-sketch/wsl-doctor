@echo off
rem Starts wsl-doctor as you (not as administrator): WSL belongs to your account.
rem Compacting a disk file asks for administrator rights when it starts.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0wsldoc.ps1"
pause
