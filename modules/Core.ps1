# =====================================================================
#  WinX - Núcleo
#  Registro de eventos, helpers de registro/servicios/tareas/Appx,
#  motor de ajustes (aplicar / deshacer / detectar) y utilidades.
#  Se carga tanto en la interfaz como en cada tarea en segundo plano.
# =====================================================================

if (-not $Global:WXRoot) { $Global:WXRoot = Split-Path -Parent $PSScriptRoot }

$Global:WXDataDir   = Join-Path $env:ProgramData 'WinX'
$Global:WXBackupDir = Join-Path $Global:WXDataDir 'backups'
$Global:WXStateFile = Join-Path $Global:WXDataDir 'state.json'
foreach ($sub in @('logs', 'backups')) {
    $p = Join-Path $Global:WXDataDir $sub
    if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
}
$Global:WXLogFile = Join-Path $Global:WXDataDir ('logs\WinX_{0:yyyyMMdd}.log' -f (Get-Date))

# ---------------------------------------------------------------------
#  Registro de eventos
# ---------------------------------------------------------------------
function Write-WXLog {
    param(
        [Parameter(Position = 0)][AllowEmptyString()][AllowNull()][string]$Message,
        # INFO/OK/WARN/ERROR/STEP: mensajes normales · CMD: programas externos · REG: cambios del registro
        # UI: acciones de la interfaz · VERB: salida detallada de cmdlets · BG: tareas en segundo plano
        [Parameter(Position = 1)][ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'STEP', 'CMD', 'REG', 'UI', 'VERB', 'BG')][string]$Level = 'INFO'
    )
    $icon = switch ($Level) { 'OK' { '[OK]  ' } 'WARN' { '[!]   ' } 'ERROR' { '[X]   ' } 'STEP' { '>>    ' } 'CMD' { '$     ' } 'REG' { 'reg   ' } 'UI' { 'ui    ' } 'VERB' { '...   ' } 'BG' { 'bg    ' } default { '      ' } }
    $line = '{0:HH:mm:ss}  {1}{2}' -f (Get-Date), $icon, $Message
    try { [IO.File]::AppendAllText($Global:WXLogFile, $line + [Environment]::NewLine, [Text.Encoding]::UTF8) } catch {}
    if ($Global:WXSync -and $Global:WXSync.LogQueue) { $Global:WXSync.LogQueue.Enqueue("$Level|$line") } else { Write-Host $line }
}

# Todo programa que se lanza (en la interfaz o en tareas) queda en la consola
function Start-Process {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$FilePath, [Parameter(Position = 1)][string[]]$ArgumentList,
        [string]$WorkingDirectory, [string]$Verb, [System.Diagnostics.ProcessWindowStyle]$WindowStyle,
        [switch]$Wait, [switch]$PassThru, [switch]$NoNewWindow
    )
    Write-WXLog ("Ejecutando: {0} {1}" -f $FilePath, ($ArgumentList -join ' ')).TrimEnd() 'CMD'
    Microsoft.PowerShell.Management\Start-Process @PSBoundParameters
}

# ---------------------------------------------------------------------
#  Ejecutar programas de consola y volcar su salida al registro
# ---------------------------------------------------------------------
function Invoke-WXNative {
    param(
        [Parameter(Mandatory, Position = 0)][string]$FilePath,
        [Parameter(Position = 1)][string[]]$Arguments = @(),
        [switch]$Oem,          # salida en página de códigos OEM (net, netsh, cscript...)
        [string]$ProgressKey   # winget: progreso real (descarga e instalación) en la fila de ese programa
    )
    if ($ProgressKey) { return Invoke-WXNativeLive -FilePath $FilePath -Arguments $Arguments -ProgressKey $ProgressKey }
    $prev = $null
    if ($Oem) {
        try {
            $prev = [Console]::OutputEncoding
            [Console]::OutputEncoding = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
        } catch { $prev = $null }
    }
    Write-WXLog ("{0} {1}" -f (Split-Path $FilePath -Leaf), (($Arguments | ForEach-Object { if ("$_" -match '\s') { "`"$_`"" } else { "$_" } }) -join ' ')).TrimEnd() 'CMD'
    try {
        & $FilePath @Arguments 2>&1 | ForEach-Object {
            foreach ($part in ("$_" -split "`r")) {
                $l = $part.TrimEnd()
                if ($l.Trim() -and $l -notmatch '^\s*[-\\|/]\s*$' -and $l -notmatch '[█▒░]') { Write-WXLog "   $l" }
            }
        }
        $code = $LASTEXITCODE
        Write-WXLog "   (código de salida $code)" 'CMD'
    } finally {
        if ($prev) { try { [Console]::OutputEncoding = $prev } catch {} }
    }
    return $code
}

# ---------------------------------------------------------------------
#  Progreso por elemento (barra en la fila del programa que se instala o actualiza)
#  Pct -1 = fase sin porcentaje conocido (barra animada continua)
# ---------------------------------------------------------------------
function Set-WXProgress {
    param(
        [Parameter(Mandatory)][string]$Key, [int]$Pct = -1, [string]$Text = '',
        [ValidateSet('queued', 'run', 'ok', 'fail', 'clear')][string]$State = 'run'
    )
    if (-not $Global:WXSync -or -not $Global:WXSync.Progress) { return }
    $Global:WXSync.Progress[$Key] = [pscustomobject]@{ Pct = $Pct; Text = $Text; State = $State }
    $Global:WXSync.ProgressVer = [DateTime]::UtcNow.Ticks
}

# Igual que Invoke-WXNative, pero lee la salida carácter a carácter: winget redibuja su barra
# con retornos de carro, así se ve el porcentaje real de la descarga mientras ocurre.
function Invoke-WXNativeLive {
    param([string]$FilePath, [string[]]$Arguments, [string]$ProgressKey)
    $exe = (Get-Command $FilePath -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $exe) { $exe = $FilePath }
    $argLine = ($Arguments | ForEach-Object { if ("$_" -match '[\s"]') { '"' + ("$_" -replace '"', '\"') + '"' } else { "$_" } }) -join ' '
    Write-WXLog ("{0} {1}" -f (Split-Path $FilePath -Leaf), $argLine).TrimEnd() 'CMD'
    $psi = New-Object System.Diagnostics.ProcessStartInfo $exe, $argLine
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $units = @{ B = 1; KB = 1KB; MB = 1MB; GB = 1GB }
    $st = @{ Pct = -2; Text = '' }
    # Descarga: winget la delega en Optimización de distribución, que da el tamaño total pero no lo
    # descargado hasta el final; lo descargado se mide con los bytes recibidos por el adaptador de red
    # que más tráfico recibe desde que empezó (no se suman adaptadores: los virtuales duplican el tráfico).
    $dl = @{ On = $false; Url = ''; Total = 0; Rx0 = @{}; T0 = $null; NextSize = $null; Head = $false }
    $rxNow = {
        $h = @{}
        foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($n.OperationalStatus -eq 'Up' -and $n.NetworkInterfaceType -ne 'Loopback') { try { $h[$n.Id] = $n.GetIPStatistics().BytesReceived } catch {} }
        }
        $h
    }
    $poll = {
        if (-not $dl.On) { return }
        if (-not $dl.Total -and (Get-Date) -ge $dl.NextSize) {
            $dl.NextSize = (Get-Date).AddSeconds(1)
            try { $do = @(Get-DeliveryOptimizationStatus -ErrorAction Stop -WarningAction SilentlyContinue 3>$null | Where-Object { "$($_.SourceURL)" -eq $dl.Url -and $_.FileSize -gt 0 })[0]; if ($do) { $dl.Total = [double]$do.FileSize } } catch {}
            if (-not $dl.Total -and -not $dl.Head -and ((Get-Date) - $dl.T0).TotalSeconds -gt 2) {
                $dl.Head = $true
                try { $r = Invoke-WebRequest -Uri $dl.Url -Method Head -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop; $dl.Total = [double]"0$($r.Headers['Content-Length'])" } catch {}
            }
        }
        $now = & $rxNow
        $got = 0
        foreach ($k in $now.Keys) { if ($dl.Rx0.ContainsKey($k)) { $d = $now[$k] - $dl.Rx0[$k]; if ($d -gt $got) { $got = $d } } }
        if ($dl.Total -gt 0) {
            $pct = [int][Math]::Min(99, 100 * $got / $dl.Total)
            & $report $pct ('{0} % · {1:N0}/{2:N0} MB' -f $pct, ([Math]::Min($got, $dl.Total) / 1MB), ($dl.Total / 1MB))
        } elseif ($got -gt 0) { & $report -1 ('Descargando · {0:N0} MB' -f ($got / 1MB)) }
    }
    $report = {
        param([int]$Pct, [string]$Text)
        if ($Pct -eq $st.Pct -and $Text -eq $st.Text) { return }
        $st.Pct = $Pct; $st.Text = $Text
        Set-WXProgress -Key $ProgressKey -Pct $Pct -Text $Text
    }
    $handle = {
        param([string]$s)
        $l = $s.TrimEnd()
        if (-not $l.Trim()) { return }
        $m = [regex]::Match($l, '([\d.,]+)\s*(B|KB|MB|GB)\s*/\s*([\d.,]+)\s*(B|KB|MB|GB)')
        if ($m.Success) {
            $done = [double]($m.Groups[1].Value -replace ',', '.') * $units[$m.Groups[2].Value]
            $total = [double]($m.Groups[3].Value -replace ',', '.') * $units[$m.Groups[4].Value]
            if ($total -gt 0) { $pc = [int][Math]::Min(100, 100 * $done / $total); & $report $pc ("{0} % · {1}/{2} {3}" -f $pc, $m.Groups[1].Value, $m.Groups[3].Value, $m.Groups[4].Value) }
            return
        }
        if ($l -match '[█▒░]') { $p = [regex]::Match($l, '(\d{1,3})\s*%'); if ($p.Success) { & $report ([int]$p.Groups[1].Value) "$($p.Groups[1].Value) %" }; return }
        if ($l -match '^\s*[-\\|/]\s*$') { return }
        Write-WXLog "   $l"
        $u = [regex]::Match($l, '^\s*(?:Descargando|Downloading)\s+(https?://\S+)')
        if ($u.Success) {
            $dl.On = $true; $dl.Url = $u.Groups[1].Value; $dl.Total = 0; $dl.Head = $false; $dl.T0 = Get-Date; $dl.NextSize = Get-Date; $dl.Rx0 = & $rxNow
            & $report 0 'Descargando...'
            return
        }
        switch -Regex ($l) {
            'hash'                                { $dl.On = $false; & $report 100 'Descarga verificada' }
            'desinstal|uninstall'                 { $dl.On = $false; & $report -1 'Desinstalando...' }
            'Iniciando.*instal|Starting.*install' { $dl.On = $false; & $report -1 'Instalando...' }
        }
    }
    $code = -1
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        $errTask = $p.StandardError.ReadToEndAsync()
        $sb = New-Object System.Text.StringBuilder
        $buf = New-Object char[] 1024
        $rd = $p.StandardOutput
        $task = $rd.ReadAsync($buf, 0, $buf.Length)
        while ($true) {
            # Mientras winget no escribe nada (p. ej. durante la descarga) se mide el progreso
            if (-not $task.Wait(300)) { try { & $poll } catch {}; continue }
            $n = $task.Result
            if ($n -le 0) { break }
            for ($i = 0; $i -lt $n; $i++) {
                $c = $buf[$i]
                if ($c -eq "`r" -or $c -eq "`n") { if ($sb.Length) { & $handle $sb.ToString(); [void]$sb.Clear() } }
                else { [void]$sb.Append($c) }
            }
            try { & $poll } catch {}
            $task = $rd.ReadAsync($buf, 0, $buf.Length)
        }
        if ($sb.Length) { & $handle $sb.ToString() }
        $p.WaitForExit()
        foreach ($l in ("$($errTask.Result)" -split "`r?`n")) { if ($l.Trim()) { Write-WXLog "   $($l.TrimEnd())" } }
        $code = $p.ExitCode
        Write-WXLog "   (código de salida $code)" 'CMD'
    } catch { Write-WXLog "   No se pudo ejecutar $FilePath : $($_.Exception.Message)" 'ERROR' }
    return $code
}

# ---------------------------------------------------------------------
#  Trabajo en paralelo: cada elemento en su propio hilo, con los módulos de WinX cargados.
#  Para lo que es independiente y espera a la red o al sistema (consultas, comprobaciones).
#  Nunca para instaladores: Windows solo admite uno a la vez.
# ---------------------------------------------------------------------
$Global:WXParallelBoot = @'
param($__s, $__item, $__sync, $__root)
$Global:WXSync = $__sync; $Global:WXRoot = $__root
$ProgressPreference = 'SilentlyContinue'; $ErrorActionPreference = 'Continue'
if (-not (Get-Command Write-WXLog -ErrorAction SilentlyContinue)) {
    . (Join-Path $__root 'modules\Core.ps1')
    foreach ($m in Get-ChildItem -LiteralPath (Join-Path $__root 'modules') -Filter '*.ps1' | Where-Object { $_.Name -notin 'Core.ps1', 'Updater.ps1' }) { . $m.FullName }
}
& ([scriptblock]::Create($__s)) $__item
'@
function Start-WXParallel {
    param([Parameter(Mandatory)][object[]]$Items, [Parameter(Mandatory)][scriptblock]$Action, [int]$Throttle = 4)
    $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Max(1, [Math]::Min($Throttle, $Items.Count)))
    $pool.Open()
    $tasks = for ($i = 0; $i -lt $Items.Count; $i++) {
        $ps = [powershell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($Global:WXParallelBoot).AddArgument($Action.ToString()).AddArgument($Items[$i]).AddArgument($Global:WXSync).AddArgument($Global:WXRoot)
        @{ I = $i; PS = $ps; H = $ps.BeginInvoke() }
    }
    @{ Pool = $pool; Tasks = @($tasks) }
}
function Receive-WXParallel($Batch) {
    # Devuelve un diccionario índice -> salida (array) de cada elemento, en el orden de entrada
    $res = @{}
    foreach ($t in $Batch.Tasks) {
        try { $res[$t.I] = @($t.PS.EndInvoke($t.H)) } catch { $res[$t.I] = @(); Write-WXLog "Tarea paralela: $($_.Exception.Message)" 'WARN' }
        foreach ($e in @($t.PS.Streams.Error)) { Write-WXLog "   $($e.Exception.Message)" 'VERB' }
        $t.PS.Dispose()
    }
    $Batch.Pool.Close(); $Batch.Pool.Dispose()
    $res
}
function Invoke-WXParallel {
    param([Parameter(Mandatory)][object[]]$Items, [Parameter(Mandatory)][scriptblock]$Action, [int]$Throttle = 4)
    Receive-WXParallel (Start-WXParallel -Items $Items -Action $Action -Throttle $Throttle)
}

# ---------------------------------------------------------------------
#  Registro de Windows
# ---------------------------------------------------------------------
function Get-WXRegValueInfo {
    param([string]$Path, [string]$Name)
    $r = [ordered]@{ Path = $Path; Name = $Name; Exists = $false; Value = $null; Type = $null }
    try {
        if (Test-Path -LiteralPath $Path) {
            $key = Get-Item -LiteralPath $Path -ErrorAction Stop
            $vn = if ($Name -eq '(Default)') { '' } else { $Name }
            if ($key.GetValueNames() -contains $vn) {
                $r.Exists = $true
                $r.Value  = $key.GetValue($vn, $null, 'DoNotExpandEnvironmentNames')
                $r.Type   = $key.GetValueKind($vn).ToString()
            }
        }
    } catch {}
    [pscustomobject]$r
}

function Set-WXRegValue {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null; Write-WXLog "Clave creada: $Path" 'REG' }
    if ($Type -eq 'Binary' -and $Value -isnot [byte[]]) { $Value = [byte[]]@($Value) }
    if ($Type -eq 'MultiString') { $Value = [string[]]@($Value) }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
    Write-WXLog ("{0}\{1} = {2}  ({3})" -f $Path, $Name, $(if ($Value -is [array]) { $Value -join ',' } else { $Value }), $Type) 'REG'
}

function Remove-WXRegValue {
    param([string]$Path, [string]$Name)
    if (Test-Path -LiteralPath $Path) {
        if ((Get-Item -LiteralPath $Path).GetValueNames() -contains $Name) { Write-WXLog "Eliminado: $Path\$Name" 'REG' }
        Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction SilentlyContinue
    }
}

function Export-WXRegKey {
    # Copia de seguridad .reg de una clave antes de borrarla. Devuelve la ruta del archivo.
    param([string]$KeyName)   # formato HKEY_LOCAL_MACHINE\...
    $safe = ($KeyName -replace '[\\/:*?"<>| ]', '_')
    if ($safe.Length -gt 120) { $safe = $safe.Substring($safe.Length - 120) }
    $file = Join-Path $Global:WXBackupDir ('{0:yyyyMMdd_HHmmss}_{1}.reg' -f (Get-Date), $safe)
    Write-WXLog "reg export `"$KeyName`" `"$file`"" 'CMD'
    & reg.exe export $KeyName $file /y 2>&1 | Out-Null
    if (Test-Path $file) { Write-WXLog "Copia de seguridad: $file" 'REG'; return $file }
    return $null
}

# ---------------------------------------------------------------------
#  Servicios
# ---------------------------------------------------------------------
function Get-WXServiceStartup {
    param([string]$Name)
    $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
    if (-not (Test-Path -LiteralPath $k)) { return $null }
    $p = Get-ItemProperty -LiteralPath $k
    switch ($p.Start) {
        0 { 'Boot' } 1 { 'System' }
        2 { if ($p.DelayedAutostart -eq 1) { 'AutomaticDelayedStart' } else { 'Automatic' } }
        3 { 'Manual' } 4 { 'Disabled' } default { $null }
    }
}

function Set-WXServiceStartup {
    param([string]$Name, [string]$Startup)
    if (-not $Startup -or $Startup -in 'Boot', 'System') { return }
    if (-not (Get-Service -Name $Name -ErrorAction SilentlyContinue)) { Write-WXLog "Servicio $Name no existe en este equipo, omitido." 'WARN'; return }
    $map = @{ Automatic = 'auto'; AutomaticDelayedStart = 'delayed-auto'; Manual = 'demand'; Disabled = 'disabled' }
    Write-WXLog "sc.exe config $Name start= $($map[$Startup])" 'CMD'
    & sc.exe config $Name start= $map[$Startup] 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        try {
            $num = @{ Automatic = 2; AutomaticDelayedStart = 2; Manual = 3; Disabled = 4 }[$Startup]
            Set-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" -Name 'Start' -Value $num -ErrorAction Stop
        } catch { Write-WXLog "No se pudo cambiar el servicio ${Name}: $($_.Exception.Message)" 'ERROR'; return }
    }
    if ($Startup -eq 'Disabled') { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue }
    Write-WXLog "Servicio $Name -> $Startup"
}

# ---------------------------------------------------------------------
#  Tareas programadas
# ---------------------------------------------------------------------
function Set-WXScheduledTask {
    param([string]$Task, [bool]$Enable)
    $i = $Task.LastIndexOf('\')
    $path = $Task.Substring(0, $i + 1); $name = $Task.Substring($i + 1)
    $st = Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction SilentlyContinue
    if (-not $st) { Write-WXLog "Tarea no encontrada: $Task" 'WARN'; return }
    try {
        if ($Enable) { $st | Enable-ScheduledTask -ErrorAction Stop | Out-Null; Write-WXLog "Tarea habilitada: $name" }
        else { $st | Disable-ScheduledTask -ErrorAction Stop | Out-Null; Write-WXLog "Tarea deshabilitada: $name" }
    } catch { Write-WXLog "Tarea ${name}: $($_.Exception.Message)" 'ERROR' }
}

# ---------------------------------------------------------------------
#  Paquetes Appx (apps de la Tienda / preinstaladas)
# ---------------------------------------------------------------------
function Remove-WXAppx {
    param([string]$Pattern)
    $found = $false
    foreach ($p in @(Get-AppxPackage -AllUsers -Name $Pattern -ErrorAction SilentlyContinue)) {
        $found = $true
        try { Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop; Write-WXLog "Eliminado: $($p.Name)" 'OK' }
        catch {
            try { Remove-AppxPackage -Package $p.PackageFullName -ErrorAction Stop; Write-WXLog "Eliminado (usuario actual): $($p.Name)" 'OK' }
            catch { Write-WXLog "No se pudo eliminar $($p.Name): $($_.Exception.Message)" 'ERROR' }
        }
    }
    foreach ($p in @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $Pattern })) {
        $found = $true
        try { Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction Stop | Out-Null; Write-WXLog "Desaprovisionado (nuevos usuarios): $($p.DisplayName)" 'OK' }
        catch { Write-WXLog "No se pudo desaprovisionar $($p.DisplayName): $($_.Exception.Message)" 'WARN' }
    }
    if (-not $found) { Write-WXLog "$Pattern no está instalado." }
}

# ---------------------------------------------------------------------
#  Punto de restauración
# ---------------------------------------------------------------------
function New-WXRestorePoint {
    param([string]$Description = 'WinX')
    Write-WXLog 'Creando punto de restauración (puede tardar un minuto)...' 'STEP'
    try { Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop } catch {}
    try { Set-WXRegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'SystemRestorePointCreationFrequency' 0 'DWord' } catch {}
    try {
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop -WarningAction SilentlyContinue
        Write-WXLog 'Punto de restauración creado.' 'OK'
        return $true
    } catch {
        Write-WXLog "No se pudo crear el punto de restauración: $($_.Exception.Message)" 'WARN'
        return $false
    }
}

function Invoke-WXRestoreIfRequested {
    # Crea un único punto de restauración por sesión si la casilla de la cabecera está marcada
    param([bool]$Requested)
    if (-not $Requested) { return }
    if ($Global:WXSync -and $Global:WXSync.RestoreDone) { return }
    if (New-WXRestorePoint 'WinX - antes de cambios') { if ($Global:WXSync) { $Global:WXSync.RestoreDone = $true } }
}

# ---------------------------------------------------------------------
#  Motor de ajustes
# ---------------------------------------------------------------------
function Get-WXTweaks {
    if (-not $Global:WXTweaksCache) {
        $list = @(. (Join-Path $Global:WXRoot 'data\tweaks.ps1'))
        foreach ($t in $list) {
            if (-not $t.ContainsKey('Level')) { $t.Level = if ($Global:WXHardeningLevels -and $Global:WXHardeningLevels.ContainsKey($t.Id)) { $Global:WXHardeningLevels[$t.Id] } else { 0 } }
        }
        $Global:WXTweaksCache = $list
    }
    $Global:WXTweaksCache
}

function Get-WXState {
    if (Test-Path -LiteralPath $Global:WXStateFile) {
        try { return (Get-Content -LiteralPath $Global:WXStateFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {}
    }
    [pscustomobject]@{}
}

function Save-WXState($State) {
    $State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Global:WXStateFile -Encoding UTF8
    Write-WXLog "Valores originales guardados en $Global:WXStateFile" 'VERB'
}

function Invoke-WXTweak {
    param([Parameter(Mandatory)][string]$Id, [switch]$Undo)
    $t = Get-WXTweaks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $t) { Write-WXLog "Ajuste desconocido: $Id" 'ERROR'; return }
    $state = Get-WXState
    $saved = $state.PSObject.Properties[$Id]

    if (-not $Undo) {
        Write-WXLog "Aplicando: $($t.Name)" 'STEP'
        if (-not $saved) {
            # Guardar valores originales (y si ya estaba aplicado) para poder deshacer con exactitud
            $orig = [pscustomobject]@{
                Date       = (Get-Date).ToString('s')
                WasApplied = ((Test-WXTweak $t) -eq $true)
                Registry   = @(foreach ($r in $t.Registry) { Get-WXRegValueInfo $r.Path $r.Name })
                Services   = @(foreach ($s in $t.Services) { [pscustomobject]@{ Name = $s.Name; Startup = (Get-WXServiceStartup $s.Name) } })
            }
            $state | Add-Member -NotePropertyName $Id -NotePropertyValue $orig -Force
            Save-WXState $state
        }
        foreach ($r in $t.Registry) {
            try { Set-WXRegValue $r.Path $r.Name $r.Value $r.Type }
            catch { Write-WXLog "   Error en $($r.Path)\$($r.Name): $($_.Exception.Message)" 'ERROR' }
        }
        foreach ($s in $t.Services) { Set-WXServiceStartup $s.Name $s.Startup }
        foreach ($task in $t.Tasks) { Set-WXScheduledTask $task $false }
        if ($t.Script) { try { & $t.Script } catch { Write-WXLog "   Error: $($_.Exception.Message)" 'ERROR' } }
    }
    else {
        Write-WXLog "Deshaciendo: $($t.Name)" 'STEP'
        if (-not $t.Registry -and -not $t.Services -and -not $t.Tasks -and -not $t.UndoScript) {
            Write-WXLog '   Este ajuste no tiene forma automática de deshacerse.' 'WARN'; return
        }
        if ($saved) {
            foreach ($r in $saved.Value.Registry) {
                try {
                    if ($r.Exists) { Set-WXRegValue $r.Path $r.Name $r.Value $r.Type }
                    else { Remove-WXRegValue $r.Path $r.Name }
                } catch { Write-WXLog "   Error restaurando $($r.Name): $($_.Exception.Message)" 'ERROR' }
            }
            foreach ($s in $saved.Value.Services) { if ($s.Startup) { Set-WXServiceStartup $s.Name $s.Startup } }
        }
        else {
            foreach ($r in $t.Registry) {
                try {
                    if ($r.ContainsKey('Undo') -and $null -ne $r.Undo) { Set-WXRegValue $r.Path $r.Name $r.Undo $r.Type }
                    else { Remove-WXRegValue $r.Path $r.Name }
                } catch { Write-WXLog "   Error: $($_.Exception.Message)" 'ERROR' }
            }
            foreach ($s in $t.Services) { if ($s.Undo) { Set-WXServiceStartup $s.Name $s.Undo } }
        }
        foreach ($task in $t.Tasks) { Set-WXScheduledTask $task $true }
        if ($t.UndoScript) {
            if ($saved -and $saved.Value.WasApplied -eq $true -and -not $t.Registry) {
                Write-WXLog '   Ya estaba así antes de usar WinX: se deja como estaba.'
            } else {
                try { & $t.UndoScript } catch { Write-WXLog "   Error: $($_.Exception.Message)" 'ERROR' }
            }
        }
        if ($saved) { $state.PSObject.Properties.Remove($Id); Save-WXState $state }
    }
}

function Test-WXTweak {
    # $true = aplicado, $false = no aplicado, $null = no se puede detectar
    param($Tweak)
    if ($Tweak.Test) { try { return [bool](& $Tweak.Test) } catch { return $null } }
    if (-not $Tweak.Registry -and -not $Tweak.Services) { return $null }
    foreach ($r in $Tweak.Registry) {
        $i = Get-WXRegValueInfo $r.Path $r.Name
        if (-not $i.Exists -or "$($i.Value)" -ne "$($r.Value)") { return $false }
    }
    foreach ($s in $Tweak.Services) {
        $cur = Get-WXServiceStartup $s.Name
        if ($cur -and $cur -ne $s.Startup) { return $false }
    }
    return $true
}

# ---------------------------------------------------------------------
#  Utilidades varias
# ---------------------------------------------------------------------
# ---------- Explorador de Windows (escritorio y barra de tareas) ----------
if (-not ('WinX.Shell32' -as [type])) {
    Add-Type -Name Shell32 -Namespace WinX -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr FindWindow(string cls, string name);'
}
function Test-WXShellAlive { [WinX.Shell32]::FindWindow('Shell_TrayWnd', $null) -ne [IntPtr]::Zero }

function Start-WXExplorerAsUser {
    # WinX es administrador: un explorer lanzado desde aquí no siempre recupera el escritorio.
    # Se lanza con el usuario que ha iniciado sesión y SIN privilegios, mediante una tarea programada de un solo uso.
    $user = (Get-CimInstance Win32_ComputerSystem).UserName
    if (-not $user) { $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name }
    $name = 'WinX - Restaurar Explorador'
    try {
        $act = New-ScheduledTaskAction -Execute "$env:SystemRoot\explorer.exe"
        $prn = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
        Register-ScheduledTask -TaskName $name -TaskPath '\WinX\' -Action $act -Principal $prn -Force -ErrorAction Stop | Out-Null
        Start-ScheduledTask -TaskName $name -TaskPath '\WinX\'
        Start-Sleep -Seconds 3
        Unregister-ScheduledTask -TaskName $name -TaskPath '\WinX\' -Confirm:$false -ErrorAction SilentlyContinue
    } catch {
        Write-WXLog "No se pudo lanzar como usuario ($($_.Exception.Message)); se lanza directamente." 'WARN'
        Microsoft.PowerShell.Management\Start-Process "$env:SystemRoot\explorer.exe"
    }
}

function Repair-WXExplorer {
    # Algunos instaladores cierran el Explorador para sustituir archivos y no lo vuelven a abrir bien
    if (Test-WXShellAlive) { return }
    Start-Sleep -Seconds 4                     # puede que el propio instalador lo esté relanzando
    if (Test-WXShellAlive) { return }
    Write-WXLog 'El escritorio y la barra de tareas se han cerrado (lo hizo un instalador): restaurando el Explorador de Windows...' 'WARN'
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue   # procesos huérfanos sin escritorio
    Start-Sleep -Seconds 1
    Start-WXExplorerAsUser
    for ($i = 0; $i -lt 10 -and -not (Test-WXShellAlive); $i++) { Start-Sleep -Seconds 1 }
    if (Test-WXShellAlive) { Write-WXLog 'Explorador de Windows restaurado.' 'OK' }
    else { Write-WXLog 'No se pudo restaurar el Explorador. Pulsa Ctrl+Mayús+Esc > Ejecutar nueva tarea > explorer.' 'ERROR' }
}

function Restart-WXExplorer {
    Write-WXLog 'Reiniciando el Explorador de Windows...'
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    Start-WXExplorerAsUser
    Repair-WXExplorer
}

function Get-WXSystemSummary {
    $os  = Get-CimInstance Win32_OperatingSystem
    $cv  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim()
    $ram = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    '{0} {1} (compilación {2}.{3})  |  {4}  |  {5} GB RAM  |  {6}' -f $os.Caption.Replace('Microsoft ', ''), $cv.DisplayVersion, $cv.CurrentBuildNumber, $cv.UBR, $cpu, $ram, $env:COMPUTERNAME
}

function Clear-WXTempFiles {
    if (Get-Command Clear-WXInstallerLeftovers -ErrorAction SilentlyContinue) { Clear-WXInstallerLeftovers | Out-Null }
    $targets =@($env:TEMP, "$env:SystemRoot\Temp", "$env:SystemRoot\SoftwareDistribution\Download", "$env:LOCALAPPDATA\CrashDumps", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue")
    $total = 0L
    Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
    foreach ($t in $targets) {
        if (-not (Test-Path -LiteralPath $t)) { continue }
        $items = Get-ChildItem -LiteralPath $t -Force -ErrorAction SilentlyContinue
        foreach ($i in $items) {
            $size = 0L
            try {
                if ($i.PSIsContainer) { $size = (Get-ChildItem -LiteralPath $i.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
                else { $size = $i.Length }
                Remove-Item -LiteralPath $i.FullName -Recurse -Force -ErrorAction Stop
                $total += [long]$size
            } catch {}
        }
        Write-WXLog "Limpio: $t"
    }
    Start-Service -Name wuauserv -ErrorAction SilentlyContinue
    Write-WXLog ('Espacio liberado: {0:N1} MB (los archivos en uso se han omitido).' -f ($total / 1MB)) 'OK'
}
