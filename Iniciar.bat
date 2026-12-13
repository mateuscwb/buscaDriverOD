@echo off
rem BuscaDriverOD - abre como administrador (necessario para instalar drivers)
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
rem Arquivos baixados da internet vem marcados pelo Windows; desmarca para nao pedir confirmacao a cada script
powershell -NoProfile -Command "Get-ChildItem -LiteralPath '%~dp0.' -Recurse -File | Unblock-File -ErrorAction SilentlyContinue" >nul 2>&1
start "" powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0BuscaDriverOD.ps1"
