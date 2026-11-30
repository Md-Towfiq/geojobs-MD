@echo off
title GeoDispatch — Esri & Middle East Remote GIS Job Blog
cd /d "%~dp0"
echo Starting GeoDispatch local server & opening browser...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\start-server.ps1"
pause
