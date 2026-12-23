@echo off
rem SMB Share Manager | Start SMB Share Manager.cmd
rem Author: Najam Khalil
rem Launch the desktop application with Windows PowerShell.

setlocal
cd /d "%~dp0"
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0SmbShareManager.ps1"
if errorlevel 1 pause
