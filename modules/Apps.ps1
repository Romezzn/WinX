# =====================================================================
#  WinX - Instalación de aplicaciones con winget
# =====================================================================

function Test-WXWinget { [bool](Get-Command winget.exe -ErrorAction SilentlyContinue) }

function Format-WXExitCode([int]$Code) { '0x{0:X8}' -f $Code }

function Initialize-WXWinget {
    # En un Windows recién instalado "Instalador de aplicación" (winget) puede no estar registrado aún
    if (Test-WXWinget) { return $true }
    Write-WXLog 'winget no está listo: registrando el Instalador de aplicación de Microsoft...' 'STEP'
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop } catch { Write-WXLog "No se pudo registrar: $($_.Exception.Message)" 'WARN' }
    for ($i = 0; $i -lt 10 -and -not (Test-WXWinget); $i++) { Start-Sleep -Seconds 3; Update-WXEnvPath }
    if (Test-WXWinget) { Invoke-WXNative winget.exe @('source', 'update', '--disable-interactivity') | Out-Null; Write-WXLog 'winget listo.' 'OK'; return $true }
    Write-WXLog 'winget sigue sin estar disponible. Actualiza "Instalador de aplicación" desde Microsoft Store.' 'ERROR'
    $false
}

function Update-WXEnvPath {
    # Recarga PATH tras instalar algo (por ejemplo Node.js) sin reiniciar WinX
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Invoke-WXNpm {
    # Paquetes globales de npm (Id con formato "npm:paquete"). Instala Node.js LTS si falta.
    param([string]$Package, [ValidateSet('install', 'uninstall')][string]$Action = 'install')
    if (-not (Get-Command npm.cmd -ErrorAction SilentlyContinue)) {
        if ($Action -eq 'uninstall') { Write-WXLog 'npm no está instalado.' 'WARN'; return }
        Write-WXLog 'npm no está disponible: instalando Node.js LTS primero...' 'STEP'
        Install-WXApp 'OpenJS.NodeJS.LTS'
        Update-WXEnvPath
        if (-not (Get-Command npm.cmd -ErrorAction SilentlyContinue)) { Write-WXLog 'No se encontró npm tras instalar Node.js. Reinicia WinX e inténtalo de nuevo.' 'ERROR'; return }
    }
    $code = Invoke-WXNative npm.cmd @($Action, '-g', $Package)
    if ($code -eq 0) { Write-WXLog "${Package}: $(if ($Action -eq 'install') { 'instalado' } else { 'desinstalado' }) con npm." 'OK' }
    else { Write-WXLog "npm terminó con código $code." 'WARN' }
}

function Install-WXApp {
    param([Parameter(Mandatory)][string]$Id)
    $key = "App|$Id"   # barra de progreso de esta app en la pestaña Instalar
    if ($Id -like 'npm:*') { Set-WXProgress $key -Text 'Instalando con npm...'; Invoke-WXNpm $Id.Substring(4) 'install'; Set-WXProgress $key 100 'Hecho' -State ok; return }
    # "msstore:ID" -> Microsoft Store a través de winget
    $src = 'winget'
    if ($Id -like 'msstore:*') { $src = 'msstore'; $Id = $Id.Substring(8) }
    $code = Invoke-WXNative winget.exe @('install', '--id', $Id, '-e', '--source', $src, '--silent',
        '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity') -ProgressKey $key
    $okCodes = 0, -1978335189, -1978335135
    Set-WXProgress $key 100 $(if ($code -in $okCodes) { 'Instalado' } else { "Error $(Format-WXExitCode $code)" }) -State $(if ($code -in $okCodes) { 'ok' } else { 'fail' })
    switch ($code) {
        0           { Write-WXLog "$Id instalado." 'OK' }
        -1978335189 { Write-WXLog "$Id ya está instalado y actualizado." 'OK' }   # 0x8A15002B
        -1978335135 { Write-WXLog "$Id ya está instalado." 'OK' }                 # 0x8A150061
        default     { Write-WXLog "$Id terminó con código $(Format-WXExitCode $code)." 'WARN' }
    }
    Repair-WXExplorer
}

function Uninstall-WXWingetApp {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -like 'npm:*') { Invoke-WXNpm $Id.Substring(4) 'uninstall'; return }
    if ($Id -like 'msstore:*') { $Id = $Id.Substring(8) }
    $code = Invoke-WXNative winget.exe @('uninstall', '--id', $Id, '-e', '--silent', '--accept-source-agreements', '--disable-interactivity')
    if ($code -eq 0) { Write-WXLog "$Id desinstalado." 'OK' } else { Write-WXLog "$Id terminó con código $(Format-WXExitCode $code)." 'WARN' }
    Repair-WXExplorer
}

function Get-WXInstallLocation([string]$Name) {
    # Carpeta actual de un programa (para los instaladores que exigen --location al actualizar)
    $n = ($Name -replace '….*$', '' -replace '\s+v?\d[\d\.]*.*$', '').Trim()
    if (-not $n) { return $null }
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        foreach ($e in @(Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -like "$n*" })) {
            $loc = "$($e.InstallLocation)".Trim('"', ' ')
            if ($loc -and (Test-Path -LiteralPath $loc)) { return $loc }
        }
    }
    $null
}

function Update-WXAllApps {
    # Uno a uno: con "winget upgrade --all" un solo paquete problemático cancela todos los demás
    param([string[]]$Ids)
    Write-WXLog 'Buscando programas con versión nueva (winget)...' 'STEP'
    $list = @(Get-WXOutdatedApps)
    if ($Ids) { $list = @($list | Where-Object { $Ids -contains $_.XId }) }
    if (-not $list.Count) { Write-WXLog 'Todos los programas están al día.' 'OK'; return }
    Write-WXLog "$($list.Count) programa(s) por actualizar. Se actualizan uno a uno: si alguno falla, el resto sigue." 'STEP'
    $ok = @(); $fail = @(); $manual = @(); $i = 0
    foreach ($p in $list) { Set-WXProgress "Winget|$($p.XId)" -Text 'En cola' -State queued }
    foreach ($p in $list) {
        $i++
        $key = "Winget|$($p.XId)"
        Set-WXProgress $key -Text 'Preparando...'
        Write-WXLog ("[{0}/{1}] {2}  {3} → {4}" -f $i, $list.Count, $p.Nombre, $p.Actual, $p.Nueva) 'STEP'
        $opts = @('--silent', '--include-unknown', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
        # Cómo se localiza el programa instalado; si hace falta buscarlo de otra forma, los pasos siguientes
        # (carpeta, todos los usuarios, desinstalar y reinstalar) usan esa misma forma
        $sel = @('--id', $p.XId, '-e')
        $base = @('upgrade') + $sel + $opts
        $code = Invoke-WXNative winget.exe $base -ProgressKey $key
        if ($code -eq -1978335137) {
            # 0x8A15005F: el instalador exige indicar la carpeta -> se usa la actual
            $loc = Get-WXInstallLocation $p.Nombre
            if ($loc) { Write-WXLog "   El instalador pide la carpeta de instalación: se usa la actual ($loc)." 'INFO'; $code = Invoke-WXNative winget.exe ($base + @('--location', $loc)) -ProgressKey $key }
        }
        if ($code -eq -1978335212) {
            # 0x8A150014: aparece en "winget upgrade" pero no se encuentra por Id exacto (el programa instalado
            # está asociado al paquete por otra vía) -> sin coincidencia exacta y, si no, por su nombre
            Write-WXLog '   winget no lo localiza por su Id exacto: se reintenta sin coincidencia exacta.' 'INFO'
            $sel = @('--id', $p.XId, '--source', 'winget'); $base = @('upgrade') + $sel + $opts
            $code = Invoke-WXNative winget.exe $base -ProgressKey $key
            if ($code -eq -1978335212) {
                Write-WXLog "   Se reintenta buscándolo por su nombre ($($p.Nombre))." 'INFO'
                $sel = @('--name', $p.Nombre, '-e', '--source', 'winget'); $base = @('upgrade') + $sel + $opts
                $code = Invoke-WXNative winget.exe $base -ProgressKey $key
            }
        }
        if ($code -eq -1978335159) {
            # 0x8A150049: el instalador falló. Se mira su registro: si el programa está instalado para todos
            # los usuarios y el MSI se empeña en instalarse solo para el actual, se le indica ALLUSERS=1
            $log = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\DiagOutputDir" -Filter "$($p.XId).*.log" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            $txt = if ($log) { try { $t = [IO.File]::ReadAllText($log.FullName, [Text.Encoding]::Unicode); if ($t -notmatch 'MSI|Product') { $t = [IO.File]::ReadAllText($log.FullName) }; $t } catch { '' } } else { '' }
            if ($txt -match 'installed for everyone|ALLUSERS=1|already installed for all users') {
                Write-WXLog '   El programa está instalado para todos los usuarios y su instalador intenta hacerlo solo para el actual: se reintenta con ALLUSERS=1.' 'INFO'
                $code = Invoke-WXNative winget.exe ($base + @('--scope', 'machine', '--custom', 'ALLUSERS=1 MSIINSTALLPERUSER=""')) -ProgressKey $key
            } else {
                Write-WXLog '   El instalador falló: se reintenta instalándolo para todos los usuarios (--scope machine).' 'INFO'
                $code = Invoke-WXNative winget.exe ($base + @('--scope', 'machine')) -ProgressKey $key
            }
        }
        if ($code -eq -2145844845) {
            # 0x80190193 (HTTP 403): el servidor del fabricante no permite descargas automatizadas
            $web = Get-WXWingetHomepage $p.XId
            Write-WXLog "   El servidor de $($p.Nombre) bloquea las descargas automáticas (403). Descárgalo desde su web oficial$(if ($web) { ": $web" } else { '.' })" 'WARN'
            $manual += [pscustomobject]@{ Name = $p.Nombre; Url = $web }
        }
        if ($code -eq -1978335090) {
            # 0x8A15008E: la versión nueva usa otra tecnología de instalación -> desinstalar e instalar la nueva
            Write-WXLog "   La versión nueva usa otro tipo de instalador: se desinstala la actual y se instala la $($p.Nueva)." 'INFO'
            $u = Invoke-WXNative winget.exe (@('uninstall') + $sel + @('--silent', '--accept-source-agreements', '--disable-interactivity')) -ProgressKey $key
            if ($u -eq 0) { $code = Invoke-WXNative winget.exe @('install', '--id', $p.XId, '-e', '--source', 'winget', '--silent', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity') -ProgressKey $key }
            else { Write-WXLog "   No se pudo desinstalar la versión actual (código $(Format-WXExitCode $u)): se deja como estaba." 'WARN' }
        }
        Repair-WXExplorer
        if ($code -in 0, -1978335189) { Set-WXProgress $key 100 'Actualizado' -State ok } else { Set-WXProgress $key 100 "Error $(Format-WXExitCode $code)" -State fail }
        # Recordar los casos que winget seguiría listando aunque no haya nada que hacer:
        # versión instalada desconocida ya actualizada, o versión nueva que no aplica a este equipo
        if ($code -eq 0 -and $p.Actual -match '^(Unknown|Desconocid)') { Set-WXWingetMark $p.XId $p.Nueva 'hecho' }
        if ($code -eq -1978335189) { Set-WXWingetMark $p.XId $p.Nueva 'no aplica' }
        switch ($code) {
            0           { Write-WXLog "   $($p.Nombre) actualizado a $($p.Nueva)." 'OK'; $ok += $p.Nombre }
            -1978335189 { Write-WXLog "   $($p.Nombre): no hay una actualización aplicable a esta instalación (no se volverá a proponer hasta que salga otra versión)." 'OK'; $ok += $p.Nombre }
            default     { Write-WXLog "   $($p.Nombre): no se pudo actualizar (código $(Format-WXExitCode $code)); el motivo aparece justo encima." 'WARN'; $fail += "$($p.Nombre) ($(Format-WXExitCode $code))" }
        }
    }
    if ($Global:WXSync) { $Global:WXSync.UpdSummary = $null }
    Clear-WXInstallerLeftovers | Out-Null
    Write-WXLog "Programas: $($ok.Count) actualizados · $($fail.Count) con problemas." $(if ($fail.Count) { 'WARN' } else { 'OK' })
    if ($fail.Count) { Write-WXLog ("Sin actualizar: " + ($fail -join ', ') + '. El motivo de cada uno aparece en su apartado.') 'WARN' }
    foreach ($m in $manual) { [pscustomobject]@{ ManualApp = $true; Name = $m.Name; Url = $m.Url } }
}

# ---------------------------------------------------------------------
#  Marcas de winget: paquetes que "winget upgrade" lista siempre aunque no haya nada que hacer
#  (versión instalada desconocida ya actualizada, o versión nueva que no aplica a este equipo).
#  Se ignoran hasta que salga una versión distinta.
# ---------------------------------------------------------------------
function Get-WXWingetMarks {
    $f = Join-Path $Global:WXDataDir 'winget-marcas.json'
    $h = @{}
    if (Test-Path -LiteralPath $f) { try { (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value } } catch {} }
    $h
}
function Set-WXWingetMark([string]$Id, [string]$Version, [string]$Reason) {
    $h = Get-WXWingetMarks
    $h[$Id] = [pscustomobject]@{ V = $Version; R = $Reason; T = (Get-Date).ToString('yyyy-MM-dd') }
    try { [pscustomobject]$h | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $Global:WXDataDir 'winget-marcas.json') -Encoding UTF8 } catch {}
}
function Get-WXWingetHomepage([string]$Id) {
    # Web oficial del paquete según su manifiesto de winget
    # (página del programa o del editor; si el manifiesto no las tiene, el instalador en el servidor oficial,
    # que desde el navegador suele descargarse aunque bloquee a winget)
    $out = @(& winget.exe show --id $Id -e --accept-source-agreements --disable-interactivity 2>$null | ForEach-Object { "$_" })
    foreach ($rx in '^\s*(Página principal|Homepage|Dirección URL del paquete|Package Url)\s*:\s*(https?://\S+)',
                    '^\s*(Dirección URL del editor|Publisher Url)\s*:\s*(https?://\S+)',
                    '^\s*(Dirección URL del instalador|Installer Url)\s*:\s*(https?://\S+)') {
        foreach ($l in $out) { if ($l -match $rx) { return $matches[2] } }
    }
    ''
}

function Show-WXAvailableUpgrades {
    Invoke-WXNative winget.exe @('upgrade', '--include-unknown', '--accept-source-agreements', '--disable-interactivity') | Out-Null
}

# ---------------------------------------------------------------------
#  Iconos oficiales del catálogo
#  Se obtiene el icono del sitio web oficial de cada app (solo se envía el
#  dominio al servicio de favicons) y se guarda en %ProgramData%\WinX\icons.
#  Tras la primera descarga funciona sin conexión.
# ---------------------------------------------------------------------
$Global:WXIconDir = Join-Path $Global:WXDataDir 'icons'

function Get-WXAppIconFile([string]$Id) {
    $safe = $Id -replace '[^\w\.\-]', '_'
    foreach ($ext in 'png', 'ico') {
        $f = Join-Path $Global:WXIconDir "$safe.$ext"
        if ((Test-Path -LiteralPath $f) -and (Get-Item -LiteralPath $f).Length -gt 100) { return $f }
    }
    $null
}

function Save-WXAppIcons {
    # $Apps: @( @{ Id; Domain } ). Devuelve los Id cuyo icono se ha descargado.
    param($Apps)
    if (-not (Test-Path -LiteralPath $Global:WXIconDir)) { New-Item -ItemType Directory -Path $Global:WXIconDir -Force | Out-Null }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    foreach ($a in $Apps) {
        if (-not $a.Domain -or (Get-WXAppIconFile $a.Id)) { continue }
        $safe = $a.Id -replace '[^\w\.\-]', '_'
        $sources = @(
            @{ Url = "https://www.google.com/s2/favicons?domain_url=https://$($a.Domain)&sz=64"; Ext = 'png' }
            @{ Url = "https://icons.duckduckgo.com/ip3/$(($a.Domain -split '/')[0]).ico"; Ext = 'ico' }
        )
        foreach ($s in $sources) {
            $dest = Join-Path $Global:WXIconDir "$safe.$($s.Ext)"
            try {
                $r = Invoke-WebRequest -Uri $s.Url -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
                if ($r.StatusCode -eq 200 -and "$($r.Headers['Content-Type'])" -like 'image/*' -and $r.RawContentLength -gt 100) {
                    [IO.File]::WriteAllBytes($dest, $r.Content)
                    $a.Id
                    break
                }
            } catch {}
        }
    }
}

function Get-WXWingetInstalledIds {
    # Usa "winget export" para obtener los Id instalados sin tener que interpretar tablas de texto.
    $tmp = Join-Path $env:TEMP ("winx_export_{0}.json" -f [guid]::NewGuid())
    & winget.exe export -o $tmp --accept-source-agreements --disable-interactivity 2>&1 | Out-Null
    $ids = @()
    if (Test-Path $tmp) {
        try {
            $j = Get-Content $tmp -Raw -Encoding UTF8 | ConvertFrom-Json
            $ids = @($j.Sources | ForEach-Object { $_.Packages } | ForEach-Object { $_.PackageIdentifier })
        } catch {}
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }
    $ids
}
