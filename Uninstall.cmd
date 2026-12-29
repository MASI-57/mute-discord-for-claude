@echo off
title Mute Discord for Claude
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0MuteDiscordForClaude.ps1" -Uninstall
echo.
pause
