@echo off
rem SMB Share Manager | Install.cmd
rem Author: Najam Khalil
rem Start the Windows setup script.

setlocal
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Setup.ps1"
if errorlevel 1 pause
