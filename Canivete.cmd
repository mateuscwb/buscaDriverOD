@echo off
title Canivete Suico Windows
cd /d "%~dp0"

:: Verifica se ja esta como Administrador; se nao, pede elevacao (UAC)
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Solicitando permissao de Administrador...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0CanivetePC.ps1"
