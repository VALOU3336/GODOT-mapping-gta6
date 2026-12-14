@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\launch-prop-mapping.ps1" -DossierMapper "%~dp0." -MappingCourant -SansRayTracing %*
if errorlevel 1 pause
