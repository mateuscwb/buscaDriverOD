@echo off
rem BuscaDriverOD - so gera o relatorio HTML na Area de Trabalho, sem abrir a janela
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0BuscaDriverOD.ps1" -SemInterface
pause
