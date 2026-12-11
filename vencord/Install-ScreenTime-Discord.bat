@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Install Screen Time for Discord
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-ScreenTime-Discord.ps1" %*
set "SETUP_RESULT=%ERRORLEVEL%"
if /i not "%~1"=="-Check" if /i not "%~2"=="-Check" pause
exit /b %SETUP_RESULT%
