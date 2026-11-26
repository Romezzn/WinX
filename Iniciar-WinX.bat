@echo off
rem Lanza WinX (Windows PowerShell 5.1, pide administrador). La salida se ve en la consola integrada del panel.
rem Para depurar con la ventana de PowerShell visible:  Iniciar-WinX.bat -Consola
cd /d "%~dp0"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0WinX.ps1" %*
