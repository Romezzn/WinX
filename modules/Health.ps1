# =====================================================================
#  WinX - Estado del sistema
#  * Puntuación del sistema por hitos (0-100) y lista de problemas
#  * Salud de discos (SMART, temperatura, desgaste, errores) y volúmenes
#  * Hardware, controladores con errores, estabilidad y bloqueos
#  * Procesos que más consumen
#  Todo es de solo lectura.
# =====================================================================

function Test-WXIsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Format-WXSize([double]$Bytes) {
    if ($Bytes -ge 1TB) { '{0:N2} TB' -f ($Bytes / 1TB) } elseif ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } else { '{0:N0} MB' -f ($Bytes / 1MB) }
}

# ---------------------------------------------------------------------
#  Discos físicos y volúmenes
# ---------------------------------------------------------------------
function Get-WXTrimEnabled {
    # DisableDeleteNotify = 0 significa TRIM activado
    $o = "$(& fsutil.exe behavior query DisableDeleteNotify 2>$null)"
    $m = [regex]::Match($o, 'NTFS[^=]*=\s*(\d)')
    if (-not $m.Success) { $m = [regex]::Match($o, '=\s*(\d)') }
    if ($m.Success) { $m.Groups[1].Value -eq '0' } else { $null }
}

function Get-WXDiskHealth {
    # Predicción de fallo SMART (los discos que la informan; NVMe suele usar los contadores de fiabilidad)
    $predictAny = $false
    try { $predictAny = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop | Where-Object { $_.PredictFailure }).Count -gt 0 } catch {}
    $sysDisk = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue).DiskNumber
    foreach ($d in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Sort-Object DeviceId)) {
        $rc = $null
        try { $rc = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch {}
        $media = switch ("$($d.MediaType)") { 'SSD' { if ("$($d.BusType)" -eq 'NVMe') { 'SSD NVMe' } else { 'SSD' } } 'HDD' { 'HDD' } default { if ("$($d.BusType)" -eq 'NVMe') { 'SSD NVMe' } else { "$($d.MediaType)" } } }
        $health = "$($d.HealthStatus)"
        $fail = $predictAny -and "$($d.MediaType)" -eq 'HDD' -and $health -ne 'Healthy'
        $temp = if ($rc -and $rc.Temperature) { "$($rc.Temperature) °C" } else { '' }
        $wear = if ($rc -and $null -ne $rc.Wear) { "$($rc.Wear) %" } else { '' }
        $hours = if ($rc -and $rc.PowerOnHours) { '{0:N0} h' -f $rc.PowerOnHours } else { '' }
        $errs = if ($rc) { [int64]$rc.ReadErrorsUncorrected + [int64]$rc.WriteErrorsUncorrected } else { 0 }
        $warn = @()
        if ($health -ne 'Healthy') { $warn += "estado de salud: $health" }
        if ($fail) { $warn += 'SMART predice un fallo inminente' }
        if ($rc -and $rc.Wear -ge 80) { $warn += "desgaste alto ($($rc.Wear) %)" }
        if ($rc -and $rc.Temperature -ge 60) { $warn += "temperatura alta ($($rc.Temperature) °C)" }
        if ($errs -gt 0) { $warn += "$errs errores de lectura/escritura sin corregir" }
        $bad = $health -eq 'Unhealthy' -or $fail
        [pscustomobject][ordered]@{
            Categoria = 'Disco físico'; Nombre = "$($d.FriendlyName)".Trim(); Tipo = $media; Bus = "$($d.BusType)"
            Salud = $(switch ($health) { 'Healthy' { 'Correcto' } 'Warning' { 'Advertencia' } 'Unhealthy' { 'FALLANDO' } default { $health } })
            Capacidad = Format-WXSize $d.Size; Libre = Format-WXSize $d.Size; Temperatura = $temp; Desgaste = $wear; Horas = $hours; TempDesgaste = ((@($temp, $(if ($wear) { "desgaste $wear" })) | Where-Object { $_ }) -join ' · ')
            Detalle = $(if ($warn) { 'AVISO: ' + ($warn -join '; ') } elseif ($d.DeviceId -eq "$sysDisk") { 'Disco del sistema' } else { '' })
            Color = $(if ($bad) { $Global:WXC.Alert } elseif ($warn) { $Global:WXC.Warn } else { $Global:WXC.Ok }); Sev = $(if ($bad) { 0 } elseif ($warn) { 1 } else { 3 })
            Explicacion = "Disco físico $($d.DeviceId): $media conectado por $($d.BusType), $(Format-WXSize $d.Size).`n`n" +
                'Salud: lo informa el propio disco (SMART). "Correcto" es lo normal; "Advertencia" o "Fallando" significan que debes copiar tus datos cuanto antes y plantearte sustituirlo.' +
                "`nDesgaste (solo SSD): porcentaje de vida útil consumida. Temperatura normal: menos de 50-55 °C.`nHoras encendido: uso acumulado del disco." +
                $(if ($warn) { "`n`nAvisos: " + ($warn -join '; ') + '.' } else { '' }) + $(if (-not $rc) { "`n`n(Temperatura, desgaste y horas requieren ejecutar WinX como administrador y que el disco los informe.)" } else { '' })
            XLetter = ''; XDisk = $d.DeviceId; XMedia = $media
        }
    }
    foreach ($v in @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 0 } | Sort-Object DriveLetter)) {
        $pct = [math]::Round(100 * $v.SizeRemaining / $v.Size)
        $low = $pct -lt 10; $med = $pct -lt 15
        [pscustomobject][ordered]@{
            Categoria = 'Volumen'; Nombre = "$($v.DriveLetter):  $($v.FileSystemLabel)".Trim(); Tipo = "$($v.FileSystem)"; Bus = ''
            Salud = $(switch ("$($v.HealthStatus)") { 'Healthy' { 'Correcto' } 'Warning' { 'Advertencia' } 'Unhealthy' { 'DAÑADO' } default { "$($v.HealthStatus)" } })
            Capacidad = Format-WXSize $v.Size; Libre = ('{0} / {1} · {2} % libre' -f (Format-WXSize $v.SizeRemaining), (Format-WXSize $v.Size), $pct); Temperatura = ''; Desgaste = ''; Horas = ''; TempDesgaste = ''
            Detalle = $(if ($low) { 'POCO ESPACIO LIBRE' } elseif ($med) { 'Espacio libre justo' } else { '' })
            Color = $(if ("$($v.HealthStatus)" -ne 'Healthy' -or $low) { $Global:WXC.Alert } elseif ($med) { $Global:WXC.Warn } else { $Global:WXC.Ok }); Sev = $(if ($low) { 0 } elseif ($med) { 1 } else { 3 })
            Explicacion = "Unidad $($v.DriveLetter): con sistema de archivos $($v.FileSystem). Quedan $(Format-WXSize $v.SizeRemaining) libres ($pct %).`n`nConviene dejar al menos un 15 % libre: con menos, Windows no puede instalar actualizaciones con fiabilidad, los SSD pierden rendimiento y aumenta la fragmentación. Usa 'Liberar espacio' o la limpieza de temporales de la pestaña Sistema."
            XLetter = "$($v.DriveLetter)"; XDisk = ''; XMedia = ''
        }
    }
}

# ---------------------------------------------------------------------
#  Hardware, controladores, estabilidad y bloqueos
# ---------------------------------------------------------------------
$Global:WXPnpErrors = @{ 1 = 'No configurado correctamente'; 3 = 'El controlador puede estar dañado'; 10 = 'No se puede iniciar'; 12 = 'No hay recursos libres'
    14 = 'Necesita reiniciar'; 18 = 'Hay que reinstalar el controlador'; 19 = 'Configuración del registro dañada'; 21 = 'Se está quitando'; 22 = 'Deshabilitado'
    24 = 'No está presente o falta el controlador'; 28 = 'Controlador no instalado'; 31 = 'No funciona correctamente'; 39 = 'Controlador dañado o ausente'
    43 = 'Windows lo detuvo porque informó de problemas'; 45 = 'No está conectado'; 52 = 'Firma del controlador no válida' }

function Get-WXHardwareInfo {
    $row = { param($cat, $name, $val, $state = 'ok', $expl = '') [pscustomobject][ordered]@{
        Categoria = $cat; Elemento = $name; Valor = "$val"; Estado = $(switch ($state) { 'ok' { 'Correcto' } 'warn' { 'Aviso' } 'bad' { 'Problema' } default { 'Info' } })
        Color = $(switch ($state) { 'ok' { $Global:WXC.Ok } 'warn' { $Global:WXC.Warn } 'bad' { $Global:WXC.Alert } default { $Global:WXC.Info } })
        Sev = $(switch ($state) { 'bad' { 0 } 'warn' { 1 } 'ok' { 3 } default { 4 } }); Explicacion = $expl } }
    $cs = Get-CimInstance Win32_ComputerSystem; $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    & $row 'Procesador' 'Modelo' "$($cpu.Name)".Trim() 'info' 'El procesador (CPU) ejecuta todos los programas.'
    & $row 'Procesador' 'Núcleos / hilos' "$($cpu.NumberOfCores) núcleos / $($cpu.NumberOfLogicalProcessors) hilos" 'info'
    & $row 'Procesador' 'Velocidad máxima' "$($cpu.MaxClockSpeed) MHz" 'info'
    foreach ($g in @(Get-CimInstance Win32_VideoController)) {
        $drvDate = if ($g.DriverDate) { ([datetime]$g.DriverDate).ToString('yyyy-MM-dd') } else { '' }
        $old = $g.DriverDate -and ([datetime]$g.DriverDate) -lt (Get-Date).AddYears(-1) -and $g.Name -notmatch 'Basic|Remote|Virtual|Parsec|Meta'
        & $row 'Gráficos' "$($g.Name)" "Controlador $($g.DriverVersion) ($drvDate) · $($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution)" $(if ($old) { 'warn' } else { 'info' }) $(if ($old) { 'El controlador gráfico tiene más de un año. Actualizarlo (desde la web de NVIDIA, AMD o Intel) mejora el rendimiento en juegos y corrige errores.' } else { 'Tarjeta gráfica y versión de su controlador.' })
    }
    $ramGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    & $row 'Memoria' 'RAM total' "$ramGB GB" $(if ($ramGB -lt 7.5) { 'warn' } else { 'ok' }) $(if ($ramGB -lt 7.5) { 'Menos de 8 GB se queda corto para Windows 11 con navegador y aplicaciones modernas.' } else { 'Cantidad de memoria RAM instalada.' })
    foreach ($m in @(Get-CimInstance Win32_PhysicalMemory)) {
        & $row 'Memoria' "Módulo $($m.DeviceLocator)" ('{0} GB · {1} MHz · {2} {3}' -f [math]::Round($m.Capacity / 1GB), $(if ($m.ConfiguredClockSpeed) { $m.ConfiguredClockSpeed } else { $m.Speed }), "$($m.Manufacturer)".Trim(), "$($m.PartNumber)".Trim()) 'info'
    }
    $bb = Get-CimInstance Win32_BaseBoard; $bios = Get-CimInstance Win32_BIOS
    & $row 'Placa base' 'Modelo' "$($bb.Manufacturer) $($bb.Product)".Trim() 'info'
    $biosDate = if ($bios.ReleaseDate) { ([datetime]$bios.ReleaseDate) } else { $null }
    $biosOld = $biosDate -and $biosDate -lt (Get-Date).AddYears(-3)
    & $row 'Placa base' 'BIOS / UEFI' "$($bios.SMBIOSBIOSVersion) ($(if ($biosDate) { $biosDate.ToString('yyyy-MM-dd') }))" $(if ($biosOld) { 'warn' } else { 'info' }) $(if ($biosOld) { 'La BIOS tiene más de 3 años. Las actualizaciones de BIOS corrigen fallos de seguridad del procesador y de estabilidad: consulta la web del fabricante de la placa.' } else { 'Versión del firmware de la placa base.' })
    $inst = $os.InstallDate; $boot = $os.LastBootUpTime
    & $row 'Sistema' 'Windows instalado' "$(if ($inst) { ([datetime]$inst).ToString('yyyy-MM-dd') })" 'info'
    $up = (Get-Date) - [datetime]$boot
    & $row 'Sistema' 'Tiempo encendido' ('{0} días {1} h' -f $up.Days, $up.Hours) $(if ($up.TotalDays -gt 14) { 'warn' } else { 'info' }) $(if ($up.TotalDays -gt 14) { 'Más de dos semanas sin reiniciar: algunas actualizaciones no se aplican hasta reiniciar y la memoria puede fragmentarse. (El inicio rápido de Windows hace que "Apagar" no reinicie el contador.)' } else { 'Tiempo desde el último arranque completo.' })
    # Batería
    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bat) {
        $design = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue | Select-Object -First 1).DesignedCapacity
        $full = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue | Select-Object -First 1).FullChargedCapacity
        if ($design -and $full) {
            $h = [math]::Round(100 * $full / $design)
            & $row 'Batería' 'Salud de la batería' "$h % de la capacidad original" $(if ($h -lt 60) { 'bad' } elseif ($h -lt 80) { 'warn' } else { 'ok' }) 'Capacidad actual frente a la de fábrica. Por debajo del 80 % la autonomía se reduce notablemente; por debajo del 60 % conviene sustituirla.'
        }
        & $row 'Batería' 'Carga actual' "$($bat.EstimatedChargeRemaining) %" 'info'
    }
    # Dispositivos con errores
    $bad = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -notin 0, 22, 45 })
    if ($bad.Count) {
        foreach ($b in $bad) {
            $code = [int]$b.ConfigManagerErrorCode
            & $row 'Dispositivos' "$($b.Name)" "Código $code · $($Global:WXPnpErrors[$code])" 'bad' "Este dispositivo no funciona correctamente. Abre el Administrador de dispositivos, haz doble clic sobre él y actualiza o reinstala su controlador desde la web del fabricante. Id: $($b.PNPDeviceID)"
        }
    } else { & $row 'Dispositivos' 'Controladores' 'Ningún dispositivo con errores' 'ok' 'Todos los dispositivos funcionan con su controlador.' }
    # Estabilidad
    $si = Get-CimInstance Win32_ReliabilityStabilityMetrics -ErrorAction SilentlyContinue | Sort-Object TimeGenerated -Descending | Select-Object -First 1
    if ($si) { & $row 'Estabilidad' 'Índice de estabilidad' ('{0:N1} / 10' -f $si.SystemStabilityIndex) $(if ($si.SystemStabilityIndex -lt 5) { 'bad' } elseif ($si.SystemStabilityIndex -lt 7) { 'warn' } else { 'ok' }) 'Nota de Windows (Monitor de confiabilidad) según los fallos de aplicaciones, controladores y sistema de las últimas semanas. 10 = sin incidencias.' }
    $since = (Get-Date).AddDays(-30)
    $bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue)
    $kp = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue)
    & $row 'Estabilidad' 'Pantallazos azules (30 días)' "$($bsod.Count)" $(if ($bsod.Count) { 'bad' } else { 'ok' }) 'Errores graves del sistema (BSOD). Suelen deberse a controladores, memoria RAM defectuosa o sobrecalentamiento.'
    & $row 'Estabilidad' 'Reinicios inesperados (30 días)' "$($kp.Count)" $(if ($kp.Count -gt 2) { 'warn' } else { 'ok' }) 'El equipo se apagó sin cerrar Windows: cuelgues, cortes de luz o fuente de alimentación inestable.'
    $apps = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } -MaxEvents 300 -ErrorAction SilentlyContinue)
    $top = ($apps | ForEach-Object { ($_.Properties[0].Value) } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', '
    & $row 'Estabilidad' 'Bloqueos de aplicaciones (30 días)' "$($apps.Count)$(if ($top) { " · más frecuentes: $top" })" $(if ($apps.Count -gt 20) { 'warn' } else { 'info' }) 'Programas que se cerraron por un error. Si uno se repite mucho, actualízalo o reinstálalo.'
}

# ---------------------------------------------------------------------
#  Procesos y métricas en vivo
# ---------------------------------------------------------------------
function Get-WXPerfNow {
    $cpu = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction SilentlyContinue).PercentProcessorTime
    $os = Get-CimInstance Win32_OperatingSystem
    $ramUsed = 100 - [math]::Round(100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize)
    $idle = (Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction SilentlyContinue).PercentIdleTime
    [pscustomobject]@{
        Cpu = [int]$cpu; Ram = [int]$ramUsed; Disk = $(if ($null -ne $idle) { [int][math]::Max(0, 100 - $idle) } else { 0 })
        RamText = ('{0:N1} de {1:N1} GB' -f (($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB), ($os.TotalVisibleMemorySize / 1MB))
        Procs = $os.NumberOfProcesses
    }
}

function Get-WXTopProcesses {
    $cores = [Environment]::ProcessorCount
    $perf = @{}
    foreach ($p in @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin '_Total', 'Idle' })) { $perf[[int]$p.IDProcess] = $p }
    $paths = @{}; foreach ($p in Get-Process -ErrorAction SilentlyContinue) { try { $paths[$p.Id] = $p.Path } catch {} }
    $rows = foreach ($k in $perf.Keys) {
        $p = $perf[$k]
        $cpu = [math]::Round($p.PercentProcessorTime / $cores, 1)
        $mem = [math]::Round($p.WorkingSetPrivate / 1MB)
        if ($cpu -lt 0.1 -and $mem -lt 40) { continue }
        $name = ($p.Name -replace '#\d+$', '')
        [pscustomobject][ordered]@{
            Proceso = $name; PID = $k; CPU = $cpu; MemoriaMB = $mem; Hilos = [int]$p.ThreadCount; Ruta = "$($paths[$k])"
            Color = $(if ($cpu -ge 50 -or $mem -ge 3000) { $Global:WXC.Alert } elseif ($cpu -ge 15 -or $mem -ge 1000) { $Global:WXC.Warn } else { $Global:WXC.Normal })
            Sev = $(if ($cpu -ge 50 -or $mem -ge 3000) { 0 } elseif ($cpu -ge 15 -or $mem -ge 1000) { 1 } else { 3 })
            Explicacion = "Proceso $name (PID $k): usa $cpu % de la CPU total y $mem MB de memoria privada.`n`nSi un proceso que no reconoces consume mucho de forma constante, comprueba su ubicación y analízalo con Defender. Terminar un proceso cierra el programa sin guardar."
            XPath = "$($paths[$k])"
        }
    }
    $rows | Sort-Object @{ Expression = 'Sev'; Ascending = $true }, @{ Expression = 'MemoriaMB'; Descending = $true }
}

# ---------------------------------------------------------------------
#  Puntuación del sistema por hitos
# ---------------------------------------------------------------------
function Get-WXSystemScore {
    $ms = New-Object System.Collections.ArrayList
    $msUpd = New-Object System.Collections.ArrayList
    $target = $ms
    $add = { param($id, $name, $pts, [bool]$ok, $detail, $fix, $help) [void]$target.Add([pscustomobject]@{ Id = $id; Name = $name; Points = $pts; Ok = $ok; Detail = "$detail"; Fix = $fix; Help = $help }) }

    # Lo más lento (Windows Update, winget y controladores) se busca en otro hilo mientras se comprueba todo lo demás
    $usBatch = Start-WXParallel -Items @('us') -Throttle 1 -Action { param($k) Get-WXUpdateSummary }

    # 1. Actualizaciones (los hitos que dependen de la búsqueda se añaden al final, delante de todo)
    $hf = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    $days = if ($hf) { ((Get-Date) - $hf.InstalledOn).Days } else { 999 }
    $reboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    & $add 'reboot' 'Sin reinicio pendiente' 4 (-not $reboot) $(if ($reboot) { 'Hay actualizaciones esperando a que reinicies' } else { 'Nada pendiente' }) '' 'Las actualizaciones no protegen hasta reiniciar.'
    # 2. Protección
    $av = $false; $avName = ''
    try {
        foreach ($a in @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop)) {
            $s = [int]$a.productState
            if (((($s -shr 12) -band 0xF) -eq 1) -and ((($s -shr 4) -band 0xF) -eq 0)) { $av = $true; $avName = $a.displayName }
        }
    } catch {}
    & $add 'av' 'Antivirus activo y actualizado' 14 $av $(if ($av) { $avName } else { 'Ningún antivirus activo y al día' }) 'Defender' 'Protección básica contra malware.'
    $fw = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue | Where-Object { "$($_.Enabled)" -ne 'True' })
    & $add 'firewall' 'Firewall activo' 8 ($fw.Count -eq 0) $(if ($fw.Count) { "Desactivado en: $(($fw | ForEach-Object Name) -join ', ')" } else { 'Activo en todos los perfiles' }) 'Firewall' 'Bloquea conexiones entrantes no deseadas.'
    # 3. Discos
    $disks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
    $badDisks = @($disks | Where-Object { "$($_.HealthStatus)" -ne 'Healthy' })
    & $add 'disks' 'Discos sanos' 14 ($disks.Count -gt 0 -and $badDisks.Count -eq 0) $(if ($badDisks.Count) { "Con problemas: $(($badDisks | ForEach-Object FriendlyName) -join ', ')" } else { "$($disks.Count) disco(s) en buen estado" }) 'Disks' 'Un disco que falla puede hacerte perder todos tus datos.'
    $sys = Get-Volume -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
    $freePct = if ($sys) { [math]::Round(100 * $sys.SizeRemaining / $sys.Size) } else { 0 }
    # En discos grandes el porcentaje engaña: cuenta sobre todo el espacio real en GB
    $freeGB = if ($sys) { $sys.SizeRemaining / 1GB } else { 0 }
    $spaceOk = $sys -and $freeGB -ge 30 -and -not ($freePct -lt 10 -and $freeGB -lt 100)
    & $add 'space' 'Espacio libre en el disco del sistema' 10 $spaceOk "$(Format-WXSize $sys.SizeRemaining) libres en $env:SystemDrive ($freePct %)" 'CleanTemp' 'Windows necesita al menos 30 GB libres para actualizarse, crear puntos de restauración y usar el archivo de paginación; por debajo del 10 % y de 100 GB el disco también empieza a ir más lento.'
    $sysDiskNum = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue).DiskNumber
    $sysDisk = $disks | Where-Object { "$($_.DeviceId)" -eq "$sysDiskNum" } | Select-Object -First 1
    $isSsd = "$($sysDisk.MediaType)" -eq 'SSD' -or "$($sysDisk.BusType)" -eq 'NVMe'
    $trim = Get-WXTrimEnabled
    & $add 'ssd' 'Sistema en SSD con TRIM' 6 ($isSsd -and $trim -ne $false) $(if (-not $isSsd) { 'Windows está instalado en un disco duro mecánico (HDD)' } elseif ($trim -eq $false) { 'TRIM desactivado' } else { 'SSD con TRIM activo' }) $(if ($isSsd) { 'Trim' } else { '' }) 'Un SSD multiplica la velocidad de arranque y de carga; TRIM mantiene su rendimiento con el tiempo.'
    # 4. Estabilidad y dispositivos
    $devErr = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -notin 0, 22, 45 })
    & $add 'devices' 'Todos los dispositivos funcionan' 6 ($devErr.Count -eq 0) $(if ($devErr.Count) { "$($devErr.Count) dispositivo(s) con errores" } else { 'Sin errores de controladores' }) 'Devices' 'Un controlador con errores puede causar cuelgues o que un componente no funcione.'
    $bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 20 -ErrorAction SilentlyContinue).Count
    $kp = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 20 -ErrorAction SilentlyContinue).Count
    $si = (Get-CimInstance Win32_ReliabilityStabilityMetrics -ErrorAction SilentlyContinue | Sort-Object TimeGenerated -Descending | Select-Object -First 1).SystemStabilityIndex
    # Solo cuentan los fallos del SISTEMA; el índice de Windows baja sobre todo por cierres de aplicaciones
    & $add 'stability' 'Sistema estable' 10 ($bsod -eq 0 -and $kp -eq 0) ("$bsod pantallazo(s) azul(es) y $kp apagado(s) inesperado(s) en 30 días") 'Reliability' 'Sin pantallazos azules ni apagados o reinicios inesperados en los últimos 30 días.'
    # 5. Rendimiento
    $os = Get-CimInstance Win32_OperatingSystem
    $ramGB = [math]::Round($os.TotalVisibleMemorySize / 1MB)
    $ramUse = 100 - [math]::Round(100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize)
    & $add 'ram' 'Memoria suficiente' 6 ($ramGB -ge 8 -and $ramUse -lt 85) "$ramGB GB · $ramUse % en uso ahora" 'Processes' 'Con poca RAM libre Windows usa el disco como memoria y todo se vuelve lento.'
    $startup = 0
    $runKeys = @(
        @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run')
        @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32')
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run')
    )
    foreach ($pair in $runKeys) {
        if (-not (Test-Path $pair[0])) { continue }
        foreach ($n in (Get-Item $pair[0]).GetValueNames()) { if ($n -and (Get-WXApprovedState $pair[1] $n) -ne 'Deshabilitado') { $startup++ } }
    }
    $startup += @(Get-ChildItem ([Environment]::GetFolderPath('Startup')), ([Environment]::GetFolderPath('CommonStartup')) -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }).Count
    & $add 'startup' 'Arranque ligero' 6 ($startup -le 10) "$startup programa(s) se abren al iniciar sesión" 'Startup' 'Cada programa de inicio retrasa el arranque y consume memoria en segundo plano.'
    $active = "$(powercfg /getactivescheme)"
    $isLaptop = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
    $saver = $active -match 'a1841308|ahorro|saver'
    & $add 'power' 'Plan de energía adecuado' 4 (-not $saver -or $isLaptop) $(if ($saver) { 'Plan de ahorro de energía en un equipo de sobremesa' } else { 'Plan activo: ' + ([regex]::Match($active, '\(([^)]+)\)')).Groups[1].Value }) 'Power' 'El plan de ahorro limita la velocidad del procesador.'
    # 6. Recuperación
    $rpOk = $false
    try { $rp = @(Get-ComputerRestorePoint -ErrorAction Stop); if ($rp.Count) { $last = [Management.ManagementDateTimeConverter]::ToDateTime(($rp | Sort-Object SequenceNumber -Descending | Select-Object -First 1).CreationTime); $rpOk = ((Get-Date) - $last).Days -le 30 } } catch {}
    & $add 'restore' 'Punto de restauración reciente' 4 $rpOk $(if ($rpOk) { 'Hay un punto de restauración de los últimos 30 días' } else { 'Ninguno reciente' }) 'RestorePoint' 'Permite deshacer cambios del sistema si algo sale mal.'

    # Resultado de la búsqueda de actualizaciones (normalmente ya ha terminado)
    $us = $null; try { $us = @((Receive-WXParallel $usBatch)[0] | Where-Object { $_ -and $_.PSObject.Properties['Apps'] })[0] } catch {}
    $target = $msUpd
    $winPending = if ($us) { [int]$us.Windows } else { 0 }
    & $add 'updates' 'Windows al día' 12 ($days -le 40 -and $winPending -eq 0) ($(if ($hf) { "Última actualización hace $days días" } else { 'Sin datos' }) + $(if ($winPending) { " · $winPending pendiente(s)" } else { '' })) 'Updates' 'Las actualizaciones mensuales corrigen fallos de seguridad y de estabilidad.'
    if ($us) {
        & $add 'apps' 'Programas actualizados' 8 ($us.Apps -le 2) $(if ($us.Apps) { "$($us.Apps) programa(s) con una versión más nueva" } else { 'Todos los programas al día' }) 'Updates' 'Los programas desactualizados (navegadores, lectores PDF, lanzadores de juegos...) son una vía de entrada habitual de malware.'
        $drvBad = [int]$us.DriverGeneric + [int]$us.DriverOld + [int]$us.DriverNew
        $drvTxt = @(if ([int]$us.DriverNew) { "$($us.DriverNew) con versión nueva del fabricante" }; if ([int]$us.DriverGeneric) { "$($us.DriverGeneric) genérico(s) de Microsoft" }; if ([int]$us.DriverOld) { "$($us.DriverOld) antiguo(s)" }) -join ' · '
        & $add 'drivers' 'Controladores oficiales y al día' 8 ($drvBad -eq 0) $(if ($drvBad) { $drvTxt } else { 'Todos los componentes con el controlador más reciente de su fabricante' }) 'Updates' 'Cada componente (red, Wi-Fi, audio, chipset, gráficos...) debe tener el controlador más reciente de su fabricante, no el genérico de Windows.'
    }
    $ms.InsertRange(0, $msUpd)
    $target = $ms

    $problemNames = @{
        updates = 'Windows sin actualizar'; apps = 'Programas desactualizados'; drivers = 'Controladores por instalar o actualizar'; reboot = 'Reinicio pendiente'
        av = 'Antivirus inactivo o desactualizado'; firewall = 'Firewall desactivado'; disks = 'Discos con problemas'; space = 'Poco espacio libre en el disco del sistema'
        ssd = 'Sistema en disco lento o sin TRIM'; devices = 'Dispositivos con errores'; stability = 'Pantallazos azules o apagados inesperados'; ram = 'Memoria insuficiente o saturada'
        startup = 'Demasiados programas al iniciar sesión'; power = 'Plan de ahorro de energía en un sobremesa'; restore = 'Sin punto de restauración reciente'
    }
    foreach ($m in $ms) { $m | Add-Member -NotePropertyName Problem -NotePropertyValue $(if ($problemNames.ContainsKey($m.Id)) { $problemNames[$m.Id] } else { $m.Name }) -Force }
    $total = ($ms | Measure-Object Points -Sum).Sum
    $got = ($ms | Where-Object Ok | Measure-Object Points -Sum).Sum
    $score = [math]::Round(100 * $got / $total)
    $levels = @(@{ Min = 90; N = 5; T = 'Óptimo' }, @{ Min = 75; N = 4; T = 'Sólido' }, @{ Min = 60; N = 3; T = 'Estable' }, @{ Min = 40; N = 2; T = 'Mejorable' }, @{ Min = 0; N = 1; T = 'Crítico' })
    $lv = $levels | Where-Object { $score -ge $_.Min } | Select-Object -First 1
    # Problemas adicionales que no restan puntos pero conviene revisar
    $extra = @(foreach ($v in @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 0 -and "$($_.DriveLetter):" -ne $env:SystemDrive })) {
        $p = [math]::Round(100 * $v.SizeRemaining / $v.Size)
        $gb = $v.SizeRemaining / 1GB
        if ($gb -lt 30 -or ($p -lt 10 -and $gb -lt 100)) { [pscustomobject]@{ Name = "Poco espacio en $($v.DriveLetter): $($v.FileSystemLabel)".Trim(); Detail = "$p % libre ($(Format-WXSize $v.SizeRemaining) de $(Format-WXSize $v.Size))"; Fix = 'Disks'; Help = 'Una unidad casi llena se fragmenta, se vuelve más lenta y no deja espacio para copias o descargas.' } }
    })
    if ($si -and $si -lt 5) {
        $crashes = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 500 -ErrorAction SilentlyContinue)
        $top = @($crashes | ForEach-Object { "$($_.Properties[0].Value)" } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count))" })
        $extra += [pscustomobject]@{ Name = 'Aplicaciones que se cierran solas'; Detail = ('Índice de fiabilidad de Windows {0:N1}/10 · {1} cierres inesperados de apps en 30 días{2}' -f $si, $crashes.Count, $(if ($top.Count) { ': ' + ($top -join ', ') } else { '' })); Fix = 'Reliability'; Help = 'No es un fallo del sistema (no resta puntos), pero indica programas inestables. Actualízalos o reinstálalos; el Monitor de confiabilidad muestra el detalle.' }
    }
    if ($us -and -not $us.DriversBlocked) {
        $extra += [pscustomobject]@{ Name = 'Windows Update puede sustituir tus controladores oficiales'; Detail = 'La directiva "No instalar controladores desde Windows Update" está desactivada'; Fix = 'BlockWUDrivers'; Help = 'Windows puede reemplazar los controladores oficiales del fabricante por versiones genéricas o antiguas de Windows Update. Bloquearlo mantiene siempre los oficiales.' }
    }
    if ($os.LastBootUpTime -and ((Get-Date) - [datetime]$os.LastBootUpTime).TotalDays -gt 14) {
        $extra += [pscustomobject]@{ Name = 'Muchos días sin reiniciar'; Detail = ('Encendido desde hace {0:N0} días' -f ((Get-Date) - [datetime]$os.LastBootUpTime).TotalDays); Fix = ''; Help = 'Reiniciar de vez en cuando libera memoria y aplica actualizaciones pendientes. "Apagar" con el inicio rápido activo no cuenta como reinicio.' }
    }
    [pscustomobject]@{ Score = $score; Level = $lv.N; LevelName = $lv.T; Achieved = @($ms | Where-Object Ok).Count; Total = $ms.Count; Milestones = $ms.ToArray(); Extra = $extra }
}
