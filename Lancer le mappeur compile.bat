@echo off
if not exist "%~dp0build\GTA6Mapper.exe" (
    echo Lance d'abord "Compiler le mappeur.bat".
    pause
    exit /b 1
)
if not exist "%~dp0build\GTA6Mapper.pck" (
    echo Fichier GTA6Mapper.pck manquant. Relance la compilation.
    pause
    exit /b 1
)
if /I "%~1"=="--compatibilite" (
    start "" "%~dp0build\GTA6Mapper.exe" --rendering-method gl_compatibility --rendering-driver opengl3
) else (
    start "" "%~dp0build\GTA6Mapper.exe"
)
