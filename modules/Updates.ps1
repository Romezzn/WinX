# =====================================================================
#  WinX - Actualizaciones
#  REGLA: los controladores SIEMPRE se obtienen del fabricante oficial
#  (NVIDIA, AMD, Intel, ASUS, Dell, Lenovo, HP, MSI...), nunca de Windows
#  Update. Windows Update solo se usa para el sistema y Defender.
#  * Windows Update (Microsoft.Update.Session) -> solo Type='Software'
#  * Programas con winget y apps de Microsoft Store
#  * Auditoría de controladores: genéricos de Microsoft o antiguos
#  * Herramientas/páginas oficiales de cada fabricante detectado
# =====================================================================

# ---------------------------------------------------------------------
#  Fabricantes y su vía oficial de controladores
# ---------------------------------------------------------------------
$Global:WXDriverVendors = @(
    @{ Key = 'NVIDIA';   Match = 'NVIDIA';                 Name = 'NVIDIA';    Tool = 'NVIDIA App';                        Id = 'XP8CLZL93F5Z4P';                       Source = 'msstore'; Url = 'https://www.nvidia.com/es-es/drivers/' }
    @{ Key = 'AMD';      Match = 'AMD|Advanced Micro|Radeon|ATI '; Name = 'AMD';   Tool = 'AMD Software (Auto-Detect en la web)'; Id = '';                                   Source = '';        Url = 'https://www.amd.com/es/support/download/drivers.html' }
    @{ Key = 'Intel';    Match = 'Intel';                  Name = 'Intel';     Tool = 'Intel Driver & Support Assistant';  Id = 'Intel.IntelDriverAndSupportAssistant'; Source = 'winget';  Url = 'https://www.intel.es/content/www/es/es/support/detect.html' }
    @{ Key = 'Dell';     Match = 'Dell';                   Name = 'Dell';      Tool = 'Dell Command | Update';             Id = 'Dell.CommandUpdate';                   Source = 'winget';  Url = 'https://www.dell.com/support/home/es-es' }
    @{ Key = 'Lenovo';   Match = 'Lenovo';                 Name = 'Lenovo';    Tool = 'Lenovo System Update';              Id = 'Lenovo.SystemUpdate';                  Source = 'winget';  Url = 'https://pcsupport.lenovo.com/es/es' }
    @{ Key = 'HP';       Match = '^HP|Hewlett';            Name = 'HP';        Tool = 'HP Support Assistant';              Id = 'HP.SupportAssistant';                  Source = 'winget';  Url = 'https://support.hp.com/es-es/drivers' }
    @{ Key = 'ASUS';     Match = 'ASUS';                   Name = 'ASUS';      Tool = 'MyASUS (portátiles) / web de soporte (placas base)'; Id = '9N7R5S6B0ZZH'; Source = 'msstore'; Url = 'https://www.asus.com/es/support/download-center/' }
    @{ Key = 'MSI';      Match = 'Micro-Star|^MSI';        Name = 'MSI';       Tool = 'MSI Center';                        Id = 'MSI.MSICenter';                        Source = 'winget';  Url = 'https://es.msi.com/support/download' }
    @{ Key = 'Gigabyte'; Match = 'Gigabyte';               Name = 'Gigabyte';  Tool = 'Web de soporte de Gigabyte';        Id = '';                                     Source = '';        Url = 'https://www.gigabyte.com/es/Support' }
    @{ Key = 'ASRock';   Match = 'ASRock';                 Name = 'ASRock';    Tool = 'Web de soporte de ASRock';          Id = '';                                     Source = '';        Url = 'https://www.asrock.com/support/index.es.asp' }
    @{ Key = 'Acer';     Match = 'Acer';                   Name = 'Acer';      Tool = 'Web de soporte de Acer';            Id = '';                                     Source = '';        Url = 'https://www.acer.com/es-es/support/drivers-and-manuals' }
    @{ Key = 'Realtek';  Match = 'Realtek';                Name = 'Realtek';   Tool = 'Controladores Realtek (vía fabricante de la placa)'; Id = '';               Source = '';        Url = 'https://www.realtek.com/Download/Overview' }
)

function Get-WXVendorFor([string]$Text) {
    if (-not $Text) { return $null }
    $Global:WXDriverVendors | Where-Object { $Text -match $_.Match } | Select-Object -First 1
}

function Get-WXHardwareVendors {
    # Fabricantes cuyo software de controladores aplica a este equipo
    $cs = Get-CimInstance Win32_ComputerSystem; $bb = Get-CimInstance Win32_BaseBoard; $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $found = [ordered]@{}
    $note = { param($v, $why) if ($v -and -not $found.Contains($v.Key)) { $found[$v.Key] = @{ V = $v; Why = @($why) } } elseif ($v) { $found[$v.Key].Why += $why } }
    foreach ($g in @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Basic|Remote|Virtual|Parsec|Meta|Citrix' })) { & $note (Get-WXVendorFor "$($g.Name) $($g.AdapterCompatibility)") "gráficos: $($g.Name)" }
    & $note (Get-WXVendorFor "$($cpu.Manufacturer) $($cpu.Name)") "chipset/procesador: $("$($cpu.Name)".Trim())"
    & $note (Get-WXVendorFor "$($cs.Manufacturer)") "equipo: $($cs.Manufacturer) $($cs.Model)"
    & $note (Get-WXVendorFor "$($bb.Manufacturer)") "placa base: $($bb.Manufacturer) $($bb.Product)"
    foreach ($k in $found.Keys) {
        $v = $found[$k].V
        [pscustomobject]@{ Key = $k; Name = $v.Name; Tool = $v.Tool; Id = $v.Id; Source = $v.Source; Url = $v.Url; Why = ($found[$k].Why -join '; ')
            Board = "$($bb.Manufacturer) $($bb.Product)".Trim(); Model = "$($cs.Manufacturer) $($cs.Model)".Trim() }
    }
}

function Test-WXStoreAppInstalled([string]$Id, [string]$Source) {
    if (-not $Id) { return $false }
    if (-not (Test-WXWinget)) { return $false }
    $o = "$(& winget.exe list --id $Id --accept-source-agreements --disable-interactivity 2>$null)"
    $o -match [regex]::Escape($Id)
}

function Install-WXVendorTool($Vendor) {
    if (-not $Vendor.Id) { Write-WXLog "$($Vendor.Name): no tiene herramienta instalable; se usa su web oficial." 'WARN'; return }
    $src = if ($Vendor.Source -eq 'msstore') { 'msstore' } else { 'winget' }
    Write-WXLog "Instalando la herramienta oficial de $($Vendor.Name): $($Vendor.Tool)" 'STEP'
    $code = Invoke-WXNative winget.exe @('install', '--id', $Vendor.Id, '-e', '--source', $src, '--silent', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
    if ($code -in 0, -1978335189, -1978335135) { Write-WXLog "$($Vendor.Tool) instalada." 'OK' } else { Write-WXLog "$($Vendor.Tool) terminó con código $(Format-WXExitCode $code)." 'WARN' }
}

function Invoke-WXVendorDriverUpdate($Vendor) {
    # Fabricantes con actualización desatendida por línea de comandos oficial
    switch ($Vendor.Key) {
        'Dell' {
            $cli = @("$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($cli) { Write-WXLog 'Dell Command | Update: instalando controladores oficiales...' 'STEP'; Invoke-WXNative $cli @('/applyUpdates', '-reboot=disable') -Oem | Out-Null; return $true }
        }
        'Lenovo' {
            $cli = "${env:ProgramFiles(x86)}\Lenovo\System Update\Tvsu.exe"
            if (Test-Path $cli) { Write-WXLog 'Lenovo System Update: instalando controladores oficiales...' 'STEP'; Start-Process $cli -ArgumentList '/CM -search A -action INSTALL -includerebootpackages 3 -noicon -noreboot -nolicense' -Wait; return $true }
        }
    }
    $false
}

# ---------------------------------------------------------------------
#  Auditoría de controladores: ¿oficiales y al día?
# ---------------------------------------------------------------------
$Global:WXDriverClasses = @{ DISPLAY = 'Gráficos'; NET = 'Red'; MEDIA = 'Audio'; BLUETOOTH = 'Bluetooth'; SYSTEM = 'Chipset / sistema'; HDC = 'Almacenamiento'; SCSIADAPTER = 'Almacenamiento' }

function Get-WXDriverAudit {
    $filter = (($Global:WXDriverClasses.Keys | ForEach-Object { "DeviceClass='$_'" }) -join ' OR ')
    $drivers = @(Get-CimInstance Win32_PnPSignedDriver -Filter $filter -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceID -match '^(PCI|USB|HDAUDIO)\\' -and $_.DeviceName -and $_.DeviceName -notmatch 'Microsoft|Virtual|Remote|Hyper-V|WAN Miniport|Kernel Debug' })
    foreach ($d in $drivers) {
        $cls = "$($d.DeviceClass)"; $devId = "$($d.DeviceID)"
        if ($cls -eq 'SYSTEM' -and "$($d.Manufacturer)" -notmatch 'Intel|AMD|Advanced Micro|NVIDIA') { continue }
        # Intel (1968) y Windows (2006) usan fechas ficticias en controladores INF/integrados: no indican antigüedad real
        $date = if ($d.DriverDate -and ([datetime]$d.DriverDate).Year -ge 2008) { [datetime]$d.DriverDate } else { $null }
        $months = if ($date) { [math]::Floor(((Get-Date) - $date).TotalDays / 30) } else { 0 }
        $prov = "$($d.DriverProviderName)"
        # Solo cuenta como genérico el hardware principal: gráficos y red PCI, audio integrado y adaptador Bluetooth
        $keyHw = (($cls -in 'DISPLAY', 'NET') -and $devId -like 'PCI\*') -or ($cls -eq 'MEDIA' -and $devId -like 'HDAUDIO\*') -or ($cls -eq 'BLUETOOTH' -and $devId -match '^(USB|PCI)\\')
        $generic = $prov -match '^Microsoft' -and $keyHw
        $limit = if ($cls -eq 'DISPLAY') { 6 } elseif ($cls -eq 'SYSTEM') { 36 } else { 24 }
        $old = $date -and $months -ge $limit -and $prov -notmatch 'Microsoft|Xbox'
        if (-not $generic -and -not $old) { continue }
        $v = Get-WXVendorFor "$($d.Manufacturer) $($d.DeviceName)"
        $state = if ($generic) { 'Genérico de Microsoft' } else { "Antiguo ($months meses)" }
        [pscustomobject][ordered]@{
            Tipo = 'Controlador'; Nombre = "$($d.DeviceName)"; Actual = "$($d.DriverVersion) ($(if ($date) { $date.ToString('yyyy-MM-dd') }))"; Nueva = $(if ($v) { "Oficial de $($v.Name)" } else { 'Web del fabricante' })
            Tamano = ''; Detalle = "$($Global:WXDriverClasses[$cls]) · $state · proveedor: $prov"
            Color = $(if ($generic -and $cls -eq 'DISPLAY') { $Global:WXC.Alert } else { $Global:WXC.Warn }); Sev = $(if ($generic) { 0 } else { 1 })
            Explicacion = $(if ($generic) { "Este dispositivo usa un controlador GENÉRICO de Microsoft, no el oficial del fabricante ($($d.Manufacturer)). Los genéricos funcionan de forma básica, pero pierden rendimiento y funciones (en gráficos: aceleración completa, juegos, varias pantallas; en audio y red: estabilidad y opciones)." }
                           else { "El controlador oficial instalado tiene $months meses. Los fabricantes corrigen fallos, mejoran el rendimiento y cierran vulnerabilidades en las versiones nuevas." }) +
                           "`n`nWinX no instala controladores de Windows Update: descarga el oficial desde $(if ($v) { "la herramienta o web de $($v.Name)" } else { 'la web del fabricante' }) con 'Actualizar seleccionado'."
            XKind = 'Driver'; XId = $(if ($v) { $v.Id } else { '' }); XSource = $(if ($v) { $v.Source } else { '' }); XUrl = $(if ($v) { $v.Url } else { '' }); XVendor = $(if ($v) { $v.Key } else { '' })
        }
    }
}

function Get-WXVendorToolRows {
    foreach ($v in @(Get-WXHardwareVendors)) {
        $installed = if ($v.Id) { Test-WXStoreAppInstalled $v.Id $v.Source } else { $false }
        [pscustomobject][ordered]@{
            Tipo = 'Controladores oficiales'; Nombre = "$($v.Name): $($v.Tool)"; Actual = $(if (-not $v.Id) { 'Web oficial' } elseif ($installed) { 'Instalada' } else { 'No instalada' }); Nueva = ''
            Tamano = ''; Detalle = $v.Why
            Color = $(if ($v.Id -and -not $installed) { $Global:WXC.Info } else { $Global:WXC.Ok }); Sev = 2
            Explicacion = "Vía OFICIAL para los controladores de $($v.Name) en este equipo ($($v.Why)).`n`n" +
                $(if ($v.Id) { "$($v.Tool) detecta tu hardware y descarga los controladores directamente del fabricante. 'Actualizar seleccionado' la instala (si falta) y abre la web oficial." } else { "$($v.Name) no ofrece una herramienta instalable: 'Actualizar seleccionado' abre su página oficial de descargas." }) +
                $(if ($v.Key -eq 'ASUS') { "`n`nPara tu placa base ($($v.Board)) busca el modelo en la web de soporte de ASUS: allí están los controladores de chipset, audio, red y la BIOS." } else { '' })
            XKind = 'DriverTool'; XId = $v.Id; XSource = $v.Source; XUrl = $v.Url; XVendor = $v.Key
        }
    }
}

# ---------------------------------------------------------------------
#  Windows Update (solo sistema y Defender) y programas
# ---------------------------------------------------------------------
$Global:WXWUCriteria = "IsInstalled=0 and IsHidden=0 and Type='Software'"

function Get-WXWindowsUpdatesPending {
    $s = New-Object -ComObject Microsoft.Update.Session
    $s.ClientApplicationID = 'WinX'
    $res = $s.CreateUpdateSearcher().Search($Global:WXWUCriteria)
    foreach ($u in @($res.Updates)) {
        $isDef = "$($u.Title)" -match 'Defender|Security Intelligence|antimalware|inteligencia de seguridad'
        $kb = (@($u.KBArticleIDs) | ForEach-Object { "KB$_" }) -join ', '
        [pscustomobject][ordered]@{
            Tipo = $(if ($isDef) { 'Defender' } else { 'Windows' }); Nombre = "$($u.Title)"; Actual = ''; Nueva = $kb
            Tamano = $(if ($u.MaxDownloadSize) { Format-WXSize ([double]$u.MaxDownloadSize) } else { '' }); Detalle = $kb
            Color = $(if ($isDef) { $Global:WXC.Normal } else { $Global:WXC.Warn }); Sev = $(if ($isDef) { 2 } else { 0 })
            Explicacion = $(if ($isDef) { 'Firmas o motor de Microsoft Defender: necesarias para detectar las amenazas más recientes.' } else { "Actualización de Windows ($kb).`n`n$($u.Description)" })
            XKind = 'WU'; XId = "$($u.Identity.UpdateID)"; XSource = ''; XUrl = ''; XVendor = ''
        }
    }
}

function Get-WXOutdatedApps {
    if (-not (Test-WXWinget)) { return }
    $raw = & winget.exe upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null
    $lines = @($raw | ForEach-Object { ("$_" -split "`r")[-1].TrimEnd() })
    $sep = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{10,}') { $sep = $i; break } }
    if ($sep -lt 1) { return }
    $starts = @([regex]::Matches($lines[$sep - 1], '\S+') | ForEach-Object { $_.Index })
    if ($starts.Count -lt 4) { return }
    $field = { param($line, $n) $a = $starts[$n]; if ($a -ge $line.Length) { return '' }; $b = if ($n + 1 -lt $starts.Count) { [Math]::Min($starts[$n + 1], $line.Length) } else { $line.Length }; $line.Substring($a, $b - $a).Trim() }
    $marks = Get-WXWingetMarks
    for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if (-not $l.Trim()) { break }
        $name = & $field $l 0; $id = & $field $l 1; $cur = & $field $l 2; $new = & $field $l 3
        if (-not $id -or $id -match '\s' -or -not $new) { continue }
        # Ya actualizado con versión instalada desconocida, o la versión nueva no aplica a este equipo
        if ($marks.ContainsKey($id) -and "$($marks[$id].V)" -eq $new) { Write-WXLog "   $name ($new): $($marks[$id].R) desde el $($marks[$id].T); no se propone de nuevo." 'VERB'; continue }
        [pscustomobject][ordered]@{
            Tipo = 'Programa'; Nombre = $name; Actual = $cur; Nueva = $new; Tamano = ''; Detalle = "winget: $id"
            Color = $Global:WXC.Warn; Sev = 1
            Explicacion = "Hay una versión más nueva de $name ($cur → $new).`n`nLos programas desactualizados son una vía de entrada habitual de malware. winget descarga la actualización desde la fuente oficial del paquete."
            XKind = 'Winget'; XId = $id; XSource = 'winget'; XUrl = ''; XVendor = ''
        }
    }
}

# Una sola búsqueda a la vez: si el Resumen y la pestaña Actualizaciones la piden juntos (p. ej. tras
# actualizar algo), la segunda espera a la primera y usa su resultado en lugar de repetirla.
function Get-WXAllPendingUpdates {
    if (-not $Global:WXSync) { return Find-WXAllPendingUpdates }
    if (-not $Global:WXSync.UpdLock) { $Global:WXSync.UpdLock = New-Object object }
    $lock = $Global:WXSync.UpdLock
    if (-not [Threading.Monitor]::TryEnter($lock)) {
        Write-WXLog 'Ya hay una búsqueda de actualizaciones en curso: se espera a su resultado en lugar de repetirla.' 'VERB'
        [Threading.Monitor]::Enter($lock)
    }
    try {
        $s = $Global:WXSync.UpdSummary
        if ($s -and $s.Rows -and ((Get-Date) - $s.Time).TotalSeconds -lt 90) { return $s.Rows }
        Find-WXAllPendingUpdates
    } finally { [Threading.Monitor]::Exit($lock) }
}

function Find-WXAllPendingUpdates {
    # Las cuatro búsquedas son independientes: van en paralelo y el total es lo que tarde la más lenta
    Write-WXLog 'Buscando a la vez: Windows Update (sistema y Defender), programas desactualizados (winget) y controladores oficiales...' 'STEP'
    $t0 = Get-Date
    $r = Invoke-WXParallel -Items @('wu', 'apps', 'drv', 'plan') -Throttle 4 -Action {
        param($k)
        try {
            switch ($k) {
                'wu'   { Get-WXWindowsUpdatesPending }
                'apps' { Get-WXOutdatedApps }
                'drv'  { Get-WXDriverAudit }
                'plan' { Get-WXDriverPlan }
            }
        } catch { Write-WXLog "$(@{ wu = 'Windows Update'; apps = 'winget'; drv = 'Controladores'; plan = 'Controladores oficiales' }[$k]): $($_.Exception.Message)" 'WARN' }
    }
    $wu = @($r[0]); $apps = @($r[1]); $drv = @($r[2]); $plan = @($r[3])
    Write-WXLog ('Búsqueda completada en {0:N1} s.' -f ((Get-Date) - $t0).TotalSeconds) 'VERB'
    $tools = @()
    try {
        foreach ($it in $plan) {
            $pend = $it.Status -in 'Instalar', 'Actualizar' -and $it.Selected
            $tools += [pscustomobject][ordered]@{
                Tipo = 'Controlador oficial'; Nombre = "$($it.Vendor) · $($it.Category): $($it.Name)"; Actual = $it.Installed; Nueva = $(if ($it.Available) { $it.Available } else { $it.Status })
                Tamano = $it.Size; Detalle = "$($it.Status) · $($it.Note)"
                Color = $(if ($pend) { $Global:WXC.Warn } elseif ($it.Status -eq 'Al día') { $Global:WXC.Ok } else { $Global:WXC.Info }); Sev = $(if ($pend) { 1 } else { 2 })
                Explicacion = "Origen OFICIAL: $($it.Vendor).`n`n" + $(switch ($it.Method) {
                    'NvidiaExe' { 'WinX consulta la API oficial de NVIDIA, descarga el controlador de download.nvidia.com, comprueba la firma digital de NVIDIA y lo instala en silencio.' }
                    'AsusPkg'   { 'WinX obtiene el paquete de la API de soporte de ASUS (dlcdnets.asus.com), verifica su SHA-256 oficial y lo instala con pnputil o con su instalador silencioso. Solo se aplica al hardware compatible.' }
                    { $_ -in 'DellCli', 'LenovoCli', 'HpCli' } { 'WinX instala la herramienta oficial del fabricante y la ejecuta en modo desatendido para instalar todos los controladores del equipo.' }
                    'Catalog'   { "Controlador del fabricante del CHIP ($($it.Vendor)), publicado por él en el Catálogo de Microsoft Update. Antes de instalar, WinX comprueba: el SHA-1 y la firma del paquete, que el INF lo publica $($it.Vendor) (no Microsoft), que los .sys/.dll están firmados por $($it.Vendor) y que incluye el ID exacto de este dispositivo." }
                    'Tool'      { 'Este fabricante no permite descargas automatizadas: WinX instala su herramienta oficial y abre su web.' }
                    default     { 'Este fabricante no permite descargas automatizadas: se abre su web oficial.' } }) + $(if ($it.Note) { "`n`n$($it.Note)" } else { '' })
                XKind = 'OfficialDriver'; XId = $it.Id; XSource = ''; XUrl = $it.Url; XVendor = $it.Vendor; XItem = $it
            }
        }
    } catch { Write-WXLog "Controladores oficiales: $($_.Exception.Message)" 'WARN' }
    $sum = [pscustomobject]@{
        Time = Get-Date
        Windows = @($wu | Where-Object { $_.Tipo -eq 'Windows' }).Count
        Defender = @($wu | Where-Object { $_.Tipo -eq 'Defender' }).Count
        Apps = $apps.Count
        DriverGeneric = @($drv | Where-Object { $_.Sev -eq 0 }).Count
        DriverOld = @($drv | Where-Object { $_.Sev -eq 1 }).Count
        DriverNew = @($tools | Where-Object { $_.Sev -eq 1 }).Count
        DriversBlocked = ((Get-WXRegValueInfo 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'ExcludeWUDriversInQualityUpdate').Value -eq 1)
        Rows = @(@($wu) + @($apps) + @($drv) + @($tools))
    }
    if ($Global:WXSync) { $Global:WXSync.UpdSummary = $sum }
    Write-WXLog ("Pendiente: {0} de Windows · {1} de Defender · {2} programas · {3} controladores con versión nueva del fabricante · {4} genéricos · {5} antiguos" -f $sum.Windows, $sum.Defender, $sum.Apps, $sum.DriverNew, $sum.DriverGeneric, $sum.DriverOld) 'OK'
    if (-not $sum.DriversBlocked) { Write-WXLog 'Windows Update puede sustituir tus controladores oficiales por los suyos: usa "Bloquear controladores de Windows Update".' 'WARN' }
    $sum.Rows
}

function Get-WXUpdateSummary {
    if ($Global:WXSync -and $Global:WXSync.UpdSummary -and ((Get-Date) - $Global:WXSync.UpdSummary.Time).TotalMinutes -lt 20) { return $Global:WXSync.UpdSummary }
    Get-WXAllPendingUpdates | Out-Null
    if ($Global:WXSync) { $Global:WXSync.UpdSummary }
}

function Install-WXWindowsUpdates {
    param([string[]]$UpdateIds)
    $s = New-Object -ComObject Microsoft.Update.Session
    $s.ClientApplicationID = 'WinX'
    Write-WXLog 'Windows Update: buscando actualizaciones del sistema (sin controladores)...' 'STEP'
    $res = $s.CreateUpdateSearcher().Search($Global:WXWUCriteria)
    $todo = @(@($res.Updates) | Where-Object { [int]$_.Type -ne 2 -and (-not $UpdateIds -or $UpdateIds -contains "$($_.Identity.UpdateID)") })
    if (-not $todo.Count) { Write-WXLog 'Windows Update: no hay nada pendiente.' 'OK'; return }
    $reboot = $false; $ok = 0; $n = 0
    foreach ($u in $todo) { Set-WXProgress "WU|$($u.Identity.UpdateID)" -Text 'En cola' -State queued }
    foreach ($u in $todo) {
        $n++
        $key = "WU|$($u.Identity.UpdateID)"
        Write-WXLog "[$n/$($todo.Count)] $($u.Title)" 'STEP'
        try {
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            $coll = New-Object -ComObject Microsoft.Update.UpdateColl
            [void]$coll.Add($u)
            if (-not $u.IsDownloaded) {
                Write-WXLog '   Descargando...'
                Set-WXProgress $key -Text 'Descargando...'
                $dl = $s.CreateUpdateDownloader(); $dl.Updates = $coll
                $dr = $dl.Download()
                if ([int]$dr.ResultCode -notin 2, 3) { Write-WXLog "   No se pudo descargar (código $($dr.ResultCode))." 'WARN'; Set-WXProgress $key 100 'Error al descargar' -State fail; continue }
            }
            Write-WXLog '   Instalando...'
            Set-WXProgress $key -Text 'Instalando...'
            $in = $s.CreateUpdateInstaller(); $in.Updates = $coll
            $ir = $in.Install()
            if ([int]$ir.ResultCode -in 2, 3) { Write-WXLog '   Instalada.' 'OK'; $ok++; Set-WXProgress $key 100 $(if ($ir.RebootRequired) { 'Instalada · reiniciar' } else { 'Instalada' }) -State ok }
            else { Write-WXLog "   Falló (código $($ir.ResultCode), 0x$('{0:X8}' -f $ir.HResult))." 'WARN'; Set-WXProgress $key 100 'Error' -State fail }
            if ($ir.RebootRequired) { $reboot = $true }
        } catch { Write-WXLog "   Error: $($_.Exception.Message)" 'ERROR'; Set-WXProgress $key 100 'Error' -State fail }
    }
    Write-WXLog "Windows Update: $ok de $($todo.Count) instaladas." 'OK'
    if ($reboot) { Write-WXLog 'REINICIA el equipo para terminar de instalar las actualizaciones.' 'WARN' }
    if ($Global:WXSync) { $Global:WXSync.UpdSummary = $null }
}

function Update-WXStoreApps {
    Write-WXLog 'Microsoft Store: solicitando la actualización de las apps...' 'STEP'
    try {
        Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
            Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop | Out-Null
        Write-WXLog 'La Tienda está descargando las actualizaciones en segundo plano.' 'OK'
    } catch {
        Write-WXLog "No se pudo lanzar de forma automática ($($_.Exception.Message)); se abre la Tienda." 'WARN'
        Start-Process 'ms-windows-store://downloadsandupdates'
    }
}

function Update-WXEverything {
    # Devuelve las webs oficiales de controladores que conviene abrir al terminar
    param([bool]$Restore)
    Invoke-WXRestoreIfRequested $Restore
    Write-WXLog '==== 1/5 · Firmas de Microsoft Defender ====' 'STEP'
    try { Update-MpSignature -ErrorAction Stop; Write-WXLog 'Firmas actualizadas.' 'OK' } catch { Write-WXLog "Defender: $($_.Exception.Message)" 'WARN' }
    Write-WXLog '==== 2/5 · Windows Update (solo sistema, sin controladores) ====' 'STEP'
    try { Install-WXWindowsUpdates } catch { Write-WXLog "Windows Update: $($_.Exception.Message)" 'ERROR' }
    Write-WXLog '==== 3/5 · Programas (winget) ====' 'STEP'
    $appPages = @()
    if (Test-WXWinget) { $appPages = @(Update-WXAllApps | Where-Object { $_.ManualApp -and $_.Url } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Url = $_.Url; Tool = 'descarga manual desde su web' } }) } else { Write-WXLog 'winget no está disponible.' 'WARN' }
    Write-WXLog '==== 4/5 · Apps de Microsoft Store ====' 'STEP'
    Update-WXStoreApps
    Write-WXLog '==== 5/5 · Controladores OFICIALES de los fabricantes (instalación autónoma) ====' 'STEP'
    $res = Invoke-WXOfficialDrivers -Items @(Get-WXDriverPlan)
    $open = @($res.Manual | ForEach-Object { [pscustomobject]@{ Name = $_.Vendor; Url = $_.Url; Tool = $_.Name } })
    if ($res.Reboot) { Write-WXLog 'Se han instalado controladores: REINICIA el equipo para completarlos.' 'WARN' }
    if ($Global:WXSync) { $Global:WXSync.UpdSummary = $null }
    Write-WXLog 'Actualización completa terminada. Si se instalaron actualizaciones de Windows, reinicia.' 'OK'
    @($open) + @($appPages)
}
