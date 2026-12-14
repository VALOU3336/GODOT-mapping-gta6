@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\launch-prop-mapping.ps1" -DossierMapper "%~dp0." -MappingCourant -AvecRayTracing %*
if errorlevel 1 pause
