@echo off
setlocal
title Theme Park - Mega-CD RU Plus 1.1
powershell.exe -NoProfile -STA -File "%~dp0Install.ps1" "%~1"
set "result=%errorlevel%"
pause
exit /b %result%
