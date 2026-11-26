<#
.SYNOPSIS
    Instalador de WinX con una sola linea (en una consola de PowerShell):
        irm romezzn.github.io/WinX | iex

    1. Descarga la ultima version de WinX de github.com/Romezzn/WinX (.zip de la rama main).
    2. La instala en tu carpeta de usuario (%LOCALAPPDATA%\WinX\app), sin necesitar
       permisos de administrador, sustituyendo la version anterior.
    3. Crea el acceso directo "WinX" en tu escritorio.
    4. Abre WinX.ps1 como archivo; WinX pide los permisos de administrador por si mismo.

    No lanza ningun proceso con "-Command irm ... | iex": todo se ejecuta dentro de la
    consola en la que pegaste la linea.
#>

$WinXRepo   = 'Romezzn/WinX'
$WinXBranch = 'main'

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

    $root = Join-Path $env:LOCALAPPDATA 'WinX'
    $app  = Join-Path $root 'app'
    $tmp  = Join-Path $env:TEMP ("winx_{0}" -f [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $zip = Join-Path $tmp 'winx.zip'
        Write-Host "Descargando WinX desde github.com/$WinXRepo ..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri "https://github.com/$WinXRepo/archive/refs/heads/$WinXBranch.zip" -OutFile $zip -UseBasicParsing
        Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
        $src = Get-ChildItem -LiteralPath $tmp -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'WinX.ps1') } | Select-Object -First 1
        if (-not $src) { throw 'El paquete descargado no contiene WinX.ps1.' }

        # Sustituir la version anterior (solo la carpeta app)
        if (Test-Path -LiteralPath $app) { Remove-Item -LiteralPath $app -Recurse -Force }
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Move-Item -LiteralPath $src.FullName -Destination $app
        Get-ChildItem -LiteralPath $app -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
        Write-Host "WinX instalado en $app" -ForegroundColor Green

        $ps1 = Join-Path $app 'WinX.ps1'
        $exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $arg = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$ps1`""

        # Acceso directo en el escritorio con el icono de WinX
        try {
            $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'WinX.lnk'))
            $lnk.TargetPath = $exe; $lnk.Arguments = $arg; $lnk.WorkingDirectory = $app
            $lnk.IconLocation = "$app\assets\winx.ico,0"; $lnk.WindowStyle = 7
            $lnk.Description = 'WinX - Control de sistema'; $lnk.Save()
            Write-Host 'Acceso directo "WinX" creado en el escritorio.' -ForegroundColor Green
        } catch {}

        Write-Host 'Abriendo WinX (Windows pedira permisos de administrador)...' -ForegroundColor Cyan
        Start-Process -FilePath $exe -ArgumentList $arg -WorkingDirectory $app -WindowStyle Minimized
    } catch {
        Write-Host "No se pudo instalar WinX: $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
