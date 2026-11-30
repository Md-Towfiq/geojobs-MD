@echo off
title GeoDispatch — Publish to GitHub & GitHub Pages
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\publish-github.ps1"
pause
