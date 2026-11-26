<#
.SYNOPSIS
    Arranque de WinX con una sola linea:
        irm https://raw.githubusercontent.com/Romezzn/WinX/main/install.ps1 | iex

    1. Pide permisos de administrador (si no los tiene, se relanza elevado con la misma linea).
    2. Descarga la ultima version de WinX del repositorio (archivo .zip de la rama).
    3. La instala en %ProgramData%\WinX\app, sustituyendo la version anterior
       (los logs, el estado de los ajustes y las copias de seguridad se conservan).
    4. Abre WinX sin ventana de consola.
#>

# ---------- Configuracion: repositorio donde esta publicado WinX ----------
$WinXRepo   = 'Romezzn/WinX'     # <- usuario/repositorio de GitHub
$WinXBranch = 'main'
# -------------------------------------------------------------------------

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$self = "https://raw.githubusercontent.com/$WinXRepo/$WinXBranch/install.ps1"
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'WinX necesita permisos de administrador: acepta la ventana de Windows que aparecera.' -ForegroundColor Cyan
    try {
        Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "irm '$self' | iex")
    } catch { Write-Host 'Sin permisos de administrador no se puede usar WinX.' -ForegroundColor Red }
    return
}

$root = Join-Path $env:ProgramData 'WinX'
$app  = Join-Path $root 'app'
$tmp  = Join-Path $env:TEMP ("winx_{0}" -f [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    $zip = Join-Path $tmp 'winx.zip'
    $url = "https://github.com/$WinXRepo/archive/refs/heads/$WinXBranch.zip"
    Write-Host "Descargando WinX desde github.com/$WinXRepo ..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
    $src = Get-ChildItem -LiteralPath $tmp -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'WinX.ps1') } | Select-Object -First 1
    if (-not $src) { throw 'El paquete descargado no contiene WinX.ps1.' }

    # Sustituir la version anterior (solo la carpeta app; datos y registros se conservan)
    if (Test-Path -LiteralPath $app) { Remove-Item -LiteralPath $app -Recurse -Force }
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    Move-Item -LiteralPath $src.FullName -Destination $app
    Get-ChildItem -LiteralPath $app -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
    Write-Host "WinX instalado en $app" -ForegroundColor Green

    # Acceso directo en el escritorio (con el icono de WinX) para abrirlo sin volver a descargar
    try {
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'WinX.lnk'))
        $lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$app\WinX.ps1`""
        $lnk.WorkingDirectory = $app; $lnk.IconLocation = "$app\assets\winx.ico,0"; $lnk.WindowStyle = 7
        $lnk.Description = 'WinX - Control de sistema'; $lnk.Save()
    } catch {}

    Write-Host 'Abriendo WinX...' -ForegroundColor Cyan
    Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$app\WinX.ps1`"")
} catch {
    Write-Host "No se pudo instalar WinX: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
