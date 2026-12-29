@echo off
title Mute Discord for Claude
if not exist "%~dp0MuteDiscordForClaude.ps1" (
  echo.
  echo   Please unzip the folder first: right-click the zip, choose Extract All,
  echo   then run Install from the new folder.
  echo.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0MuteDiscordForClaude.ps1" -Setup
echo.
pause
