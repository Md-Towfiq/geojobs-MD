@echo off
title GeoDispatch — Live Job Refresh
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\fetch-jobs.ps1"
echo.
echo Refresh complete! Open Start-GeoJobsBlog.bat or index.html to view updated jobs.
pause
