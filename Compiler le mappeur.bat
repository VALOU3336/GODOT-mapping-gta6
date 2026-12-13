@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Compiler.ps1" -Tester
set "mapper_exit=%errorlevel%"
pause
exit /b %mapper_exit%
