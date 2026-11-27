# =====================================================================
#  WinX - Investigación del sistema (subpestañas de Auditoría)
#  Inicios de sesión, cuentas y sesiones, conexiones de red, servicios,
#  programas de inicio y persistencia, actividad y eventos, historial USB.
#  Todas las funciones devuelven filas con:
#    Color  -> color del indicador (#RRGGBB)
#    Sev    -> orden de importancia (0 = más grave)
#    Explicacion -> texto en lenguaje sencillo para el panel de detalle
#  Las propiedades que empiezan por X son internas (no se muestran).
# =====================================================================

$Global:WXC = @{ Ok = '#4ADE80'; Info = '#60A5FA'; Warn = '#FBBF24'; Alert = '#F87171'; Muted = '#4E6E86'; Normal = '#A9C4D6' }

function Format-WXDate($d) { if ($d) { ([datetime]$d).ToString('yyyy-MM-dd HH:mm:ss') } else { '' } }

function ConvertFrom-WXEventData($Event) {
    $d = @{}
    try {
        $x = [xml]$Event.ToXml()
        foreach ($n in $x.GetElementsByTagName('Data')) { $k = $n.GetAttribute('Name'); if ($k) { $d[$k] = $n.InnerText } }
    } catch {}
    $d
}

$Global:WXSigCache = @{}
function Get-WXSigner([string]$Path) {
    if (-not $Path) { return '' }
    if ($Global:WXSigCache.ContainsKey($Path)) { return $Global:WXSigCache[$Path] }
    $r = if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { 'ARCHIVO NO ENCONTRADO' } else {
        $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction SilentlyContinue
        if ($s -and $s.Status -eq 'Valid') { ($s.SignerCertificate.Subject -replace '^CN="?([^",]+).*$', '$1') }
        else { "SIN FIRMA VÁLIDA ($(if ($s) { $s.Status } else { 'desconocido' }))" }
    }
    $Global:WXSigCache[$Path] = $r
    $r
}

# Comprueba muchas firmas a la vez (cada comprobación tarda; en paralelo el total baja mucho)
function Initialize-WXSignerCache([string[]]$Paths) {
    $todo = @($Paths | Where-Object { $_ -and -not $Global:WXSigCache.ContainsKey($_) } | Select-Object -Unique)
    if ($todo.Count -lt 6) { return }
    $n = [Math]::Min(6, [Math]::Ceiling($todo.Count / 4))
    $chunks = New-Object System.Collections.ArrayList
    for ($c = 0; $c -lt $n; $c++) { [void]$chunks.Add(@(for ($i = $c; $i -lt $todo.Count; $i += $n) { $todo[$i] })) }
    $r = Invoke-WXParallel -Items $chunks.ToArray() -Throttle $n -Action { param($list) foreach ($p in $list) { [pscustomobject]@{ P = $p; S = Get-WXSigner $p } } }
    foreach ($k in $r.Keys) { foreach ($x in $r[$k]) { if ($x.P) { $Global:WXSigCache[$x.P] = $x.S } } }
}

function Get-WXExeFromCommand([string]$Cmd) {
    if (-not $Cmd) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($Cmd.Trim())
    if ($c.StartsWith('"')) { $e = $c.IndexOf('"', 1); if ($e -gt 0) { return $c.Substring(1, $e - 1) } }
    $m = [regex]::Match($c, '^(.+?\.(exe|com|bat|cmd|vbs|js|ps1|dll|scr))(\s|,|$)', 'IgnoreCase')
    if ($m.Success) { $p = $m.Groups[1].Value } else { $p = ($c -split '\s')[0] }
    if ($p -notmatch '\\') {
        $w = Get-Command $p -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($w) { $p = $w.Source }
    }
    $p
}

$Global:WXSuspiciousCmd = '(?i)(powershell|pwsh)(\.exe)?\s.*(-enc|-e\s|-ec\s|frombase64|downloadstring|downloadfile|invoke-webrequest|iwr\s|iex|-w(indowstyle)?\s+h)|mshta|wscript.*(http|\.js|\.vbs)|cscript.*(http|\.js)|rundll32.*(javascript|http|url\.dll)|regsvr32.*(/i:http|scrobj)|certutil.*(-urlcache|-decode)|bitsadmin.*transfer|cmd(\.exe)?\s+/c\s+.*(http|curl|powershell)'
$Global:WXUserPath = '(?i)\\AppData\\|\\Temp\\|\\Users\\Public\\|\\Downloads\\|\\Descargas\\|\\ProgramData\\[^\\]+\.(exe|dll|bat|cmd|ps1|vbs|js)$'

function Get-WXRiskFlags([string]$Cmd, [string]$Exe, [string]$Signer) {
    $f = @()
    if ($Cmd -match $Global:WXSuspiciousCmd) { $f += 'Comando sospechoso (script oculto/codificado o descarga)' }
    if ($Exe -and $Exe -match $Global:WXUserPath) { $f += 'Se ejecuta desde una carpeta de usuario o temporal' }
    if ($Signer -like 'SIN FIRMA*') { $f += 'Sin firma digital válida' }
    if ($Signer -eq 'ARCHIVO NO ENCONTRADO') { $f += 'El archivo no existe (entrada huérfana)' }
    $f
}

# =====================================================================
#  1. INICIOS DE SESIÓN
# =====================================================================
$Global:WXLogonTypes = @{ 2 = 'Interactivo (teclado)'; 3 = 'Red'; 4 = 'Por lotes (tarea)'; 5 = 'Servicio'; 7 = 'Desbloqueo'; 8 = 'Red (texto claro)'
    9 = 'Nuevas credenciales'; 10 = 'Escritorio remoto'; 11 = 'Interactivo (caché)'; 12 = 'Remoto (caché)'; 13 = 'Desbloqueo (caché)' }
$Global:WXLogonTypeHelp = @{
    2  = 'Alguien inició sesión sentado delante del equipo (teclado, PIN, huella o Windows Hello).'
    3  = 'Acceso por red: carpetas compartidas, impresoras o administración remota. Es normal ver muchos desde equipos de tu red; desconfía de IP desconocidas.'
    4  = 'Una tarea programada se ejecutó con una cuenta de usuario.'
    5  = 'Un servicio de Windows arrancó con su cuenta. Es normal.'
    7  = 'Se desbloqueó una sesión que estaba bloqueada.'
    8  = 'Inicio por red enviando la contraseña sin cifrar (por ejemplo autenticación básica de IIS). Poco habitual en un PC doméstico.'
    9  = 'Un programa usó otras credenciales solo para conexiones de red (runas /netonly).'
    10 = 'Conexión por Escritorio remoto. Si no la reconoces, investiga la IP de origen y desactiva RDP.'
    11 = 'Inicio de sesión con credenciales guardadas en caché (cuenta Microsoft o de dominio sin conexión).'
}
$Global:WXLogonFail = @{
    '0XC000006A' = 'Contraseña incorrecta'; '0XC0000064' = 'El usuario no existe'; '0XC000006D' = 'Usuario o contraseña incorrectos'
    '0XC000006F' = 'Fuera del horario permitido'; '0XC0000070' = 'Equipo no permitido para esta cuenta'; '0XC0000071' = 'Contraseña caducada'
    '0XC0000072' = 'Cuenta deshabilitada'; '0XC0000193' = 'Cuenta caducada'; '0XC0000133' = 'Reloj desincronizado'
    '0XC0000224' = 'Debe cambiar la contraseña'; '0XC0000234' = 'Cuenta bloqueada'; '0XC000015B' = 'Tipo de inicio de sesión no permitido'
    '0XC0000413' = 'Autenticación de firewall rechazada'; '0XC000005E' = 'No hay servidores de inicio de sesión disponibles'
}

function Test-WXSystemSid([string]$Sid, [string]$Name) {
    $Sid -in 'S-1-5-18', 'S-1-5-19', 'S-1-5-20', 'S-1-5-7', 'S-1-0-0' -or $Sid -like 'S-1-5-90-*' -or $Sid -like 'S-1-5-96-*' -or $Name -like '*$' -or $Name -in '-', ''
}

function Get-WXLogonEvents {
    param([int]$Days = 7, [int]$Max = 5000)
    $ids = 4624, 4625, 4647, 4648, 4672, 4740, 4778, 4779, 4800, 4801
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = $ids; StartTime = (Get-Date).AddDays(-$Days) } -MaxEvents $Max -ErrorAction SilentlyContinue)
    foreach ($e in $ev) {
        $d = ConvertFrom-WXEventData $e
        $user = "$($d.TargetDomainName)\$($d.TargetUserName)".Trim('\')
        $sid = $d.TargetUserSid
        $lt = 0; [void][int]::TryParse("$($d.LogonType)", [ref]$lt)
        $ip = "$($d.IpAddress)"; $ws = "$($d.WorkstationName)"
        $origin = if ($ip -and $ip -notin '-', '::1', '127.0.0.1') { $ip + $(if ($ws -and $ws -ne '-') { " ($ws)" }) } elseif ($ws -and $ws -ne '-') { $ws } else { 'Este equipo' }
        $r = [ordered]@{
            Fecha = Format-WXDate $e.TimeCreated; Evento = ''; Usuario = $user; Tipo = $(if ($lt) { $Global:WXLogonTypes[$lt] } else { '' })
            Origen = $origin; Proceso = "$($d.ProcessName)".Trim('-'); Detalle = ''; Color = $Global:WXC.Normal; Sev = 5
            Sistema = $false; Fallo = $false; Explicacion = ''; XId = $e.Id; XIp = $ip
        }
        switch ($e.Id) {
            4624 {
                $r.Evento = 'Inicio de sesión correcto'; $r.Color = $Global:WXC.Ok; $r.Sev = 4
                $r.Detalle = "Autenticación: $($d.AuthenticationPackageName)" + $(if ($d.ElevatedToken -eq '%%1842') { ' · con privilegios de administrador' })
                $r.Explicacion = "El usuario inició sesión correctamente. Tipo: $($r.Tipo). $($Global:WXLogonTypeHelp[$lt])"
                if ($lt -eq 10) { $r.Color = $Global:WXC.Warn; $r.Sev = 2 }
            }
            4625 {
                $code = "$($d.SubStatus)".ToUpper(); if (-not $code -or $code -eq '0X0') { $code = "$($d.Status)".ToUpper() }
                $reason = $Global:WXLogonFail[$code]; if (-not $reason) { $reason = "Código $code" }
                $r.Evento = 'Inicio de sesión FALLIDO'; $r.Detalle = $reason; $r.Fallo = $true
                $remote = $ip -and $ip -notin '-', '::1', '127.0.0.1'
                $r.Color = if ($remote) { $Global:WXC.Alert } else { $Global:WXC.Warn }; $r.Sev = if ($remote) { 0 } else { 1 }
                $r.Explicacion = "Alguien intentó iniciar sesión y no lo consiguió: $reason. Un fallo aislado suele ser una contraseña mal escrita; muchos seguidos, sobre todo desde una IP remota, indican un ataque de fuerza bruta. $($Global:WXLogonTypeHelp[$lt])"
            }
            4647 { $r.Evento = 'Cierre de sesión'; $r.Color = $Global:WXC.Muted; $r.Sev = 6; $r.Explicacion = 'El usuario cerró su sesión.' }
            4648 {
                $r.Evento = 'Uso de credenciales explícitas'; $r.Usuario = "$($d.SubjectDomainName)\$($d.SubjectUserName) → $($d.TargetDomainName)\$($d.TargetUserName)"
                $sid = $d.SubjectUserSid; $r.Detalle = "Destino: $($d.TargetServerName)"; $r.Color = $Global:WXC.Info; $r.Sev = 4
                $r.Explicacion = 'Un programa usó las credenciales de otra cuenta (por ejemplo "Ejecutar como", una tarea programada o una conexión a un recurso con otro usuario). Es habitual; revísalo si no reconoces la cuenta o el proceso.'
            }
            4672 {
                $r.Evento = 'Sesión con privilegios de administrador'; $r.Usuario = "$($d.SubjectDomainName)\$($d.SubjectUserName)"; $sid = $d.SubjectUserSid
                $r.Color = $Global:WXC.Info; $r.Sev = 5; $r.Explicacion = 'Se asignaron privilegios especiales (de administrador) a una sesión que acaba de iniciarse. Normal para cuentas de administrador y para el sistema.'
            }
            4740 { $r.Evento = 'Cuenta BLOQUEADA'; $r.Origen = "$($d.TargetDomainName)"; $r.Usuario = "$($d.TargetUserName)"; $r.Color = $Global:WXC.Alert; $r.Sev = 0
                   $r.Explicacion = 'La cuenta se bloqueó por superar el número de intentos fallidos. Si no fuiste tú, alguien está intentando adivinar la contraseña.' }
            4778 { $r.Evento = 'Sesión reconectada'; $r.Usuario = "$($d.AccountDomain)\$($d.AccountName)"; $r.Origen = "$($d.ClientAddress) ($($d.ClientName))"; $r.Color = $Global:WXC.Info
                   $r.Explicacion = 'Se reconectó a una sesión abierta (Escritorio remoto o cambio rápido de usuario).' }
            4779 { $r.Evento = 'Sesión desconectada'; $r.Usuario = "$($d.AccountDomain)\$($d.AccountName)"; $r.Origen = "$($d.ClientAddress) ($($d.ClientName))"; $r.Color = $Global:WXC.Muted; $r.Sev = 6
                   $r.Explicacion = 'Una sesión se desconectó sin cerrarse (Escritorio remoto o cambio de usuario).' }
            4800 { $r.Evento = 'Equipo bloqueado'; $r.Usuario = "$($d.TargetDomainName)\$($d.TargetUserName)"; $r.Color = $Global:WXC.Muted; $r.Sev = 6; $r.Explicacion = 'La sesión se bloqueó (Win+L o por inactividad).' }
            4801 { $r.Evento = 'Equipo desbloqueado'; $r.Usuario = "$($d.TargetDomainName)\$($d.TargetUserName)"; $r.Color = $Global:WXC.Ok; $r.Sev = 5; $r.Explicacion = 'Se desbloqueó la sesión.' }
        }
        $r.Sistema = Test-WXSystemSid $sid ($r.Usuario -split '\\')[-1]
        if ($lt -eq 5) { $r.Sistema = $true }
        [pscustomobject]$r
    }
}

# =====================================================================
#  2. CUENTAS Y SESIONES
# =====================================================================
function Get-WXAccountsInfo {
    $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue | ForEach-Object { "$($_.SID)" })
    $rdp = @(Get-LocalGroupMember -SID 'S-1-5-32-555' -ErrorAction SilentlyContinue | ForEach-Object { "$($_.SID)" })
    foreach ($u in Get-LocalUser) {
        $isAdmin = $admins -contains "$($u.SID)"
        $warn = @()
        if ($u.Enabled -and -not $u.PasswordRequired) { $warn += 'no requiere contraseña' }
        if ($u.SID.Value -like '*-500' -and $u.Enabled) { $warn += 'cuenta Administrador integrada habilitada' }
        if ($u.SID.Value -like '*-501' -and $u.Enabled) { $warn += 'cuenta Invitado habilitada' }
        if ($rdp -contains "$($u.SID)") { $warn += 'puede entrar por Escritorio remoto' }
        [pscustomobject][ordered]@{
            Categoria = 'Cuenta local'; Nombre = $u.Name; Estado = $(if ($u.Enabled) { 'Habilitada' } else { 'Deshabilitada' })
            Admin = $(if ($isAdmin) { 'Sí' } else { 'No' }); Tipo = $(if ("$($u.PrincipalSource)" -eq 'MicrosoftAccount') { 'Cuenta Microsoft' } else { 'Local' })
            UltimoInicio = Format-WXDate $u.LastLogon; PwdCambiada = Format-WXDate $u.PasswordLastSet
            Detalle = $(if ($warn) { 'AVISO: ' + ($warn -join ', ') } else { "$($u.Description)" })
            Color = $(if ($warn -and $u.Enabled) { $Global:WXC.Alert } elseif (-not $u.Enabled) { $Global:WXC.Muted } elseif ($isAdmin) { $Global:WXC.Warn } else { $Global:WXC.Ok })
            Sev = $(if ($warn -and $u.Enabled) { 0 } elseif ($isAdmin -and $u.Enabled) { 1 } elseif ($u.Enabled) { 2 } else { 5 })
            Explicacion = "Cuenta de usuario de este equipo. $(if ($isAdmin) { 'Es ADMINISTRADORA: puede instalar programas y cambiar cualquier configuración. ' })$(if (-not $u.Enabled) { 'Está deshabilitada, no puede usarse. ' })SID: $($u.SID)" + $(if ($warn) { "`n`nAvisos: " + ($warn -join '; ') + '.' } else { '' })
            XUser = $u.Name
        }
    }
    # Sesiones abiertas ahora mismo
    $seen = @{}
    foreach ($s in @(Get-CimInstance Win32_LogonSession -Filter 'LogonType=2 OR LogonType=10 OR LogonType=11' -ErrorAction SilentlyContinue)) {
        $acc = Get-CimAssociatedInstance -InputObject $s -ResultClassName Win32_Account -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $acc) { continue }
        $name = "$($acc.Domain)\$($acc.Name)"
        if ($name -like '*\DWM-*' -or $name -like '*\UMFD-*' -or $seen.ContainsKey("$name|$($s.LogonType)")) { continue }
        $seen["$name|$($s.LogonType)"] = $true
        [pscustomobject][ordered]@{
            Categoria = 'Sesión abierta ahora'; Nombre = $name; Estado = $Global:WXLogonTypes[[int]$s.LogonType]; Admin = ''; Tipo = ''
            UltimoInicio = Format-WXDate $s.StartTime; PwdCambiada = ''; Detalle = "Id de sesión $($s.LogonId)"
            Color = $(if ($s.LogonType -eq 10) { $Global:WXC.Warn } else { $Global:WXC.Info }); Sev = $(if ($s.LogonType -eq 10) { 1 } else { 3 })
            Explicacion = "Sesión de usuario activa en este momento. $($Global:WXLogonTypeHelp[[int]$s.LogonType])"; XUser = ''
        }
    }
}

# =====================================================================
#  3. CONEXIONES DE RED
# =====================================================================
$Global:WXTcpStates = @{ Established = 'Establecida'; Listen = 'Escuchando'; TimeWait = 'Cerrándose'; CloseWait = 'Esperando cierre'; SynSent = 'Conectando'
    SynReceived = 'Conexión entrante'; FinWait1 = 'Cerrándose'; FinWait2 = 'Cerrándose'; LastAck = 'Cerrándose'; Closing = 'Cerrándose'; Closed = 'Cerrada' }

function Get-WXAddressScope([string]$Ip) {
    if (-not $Ip -or $Ip -in '0.0.0.0', '::') { return 'Cualquiera' }
    if ($Ip -like '127.*' -or $Ip -eq '::1') { return 'Este equipo' }
    if ($Ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|fe80:|fd|fc)' ) { return 'Red local' }
    'Internet'
}

function Get-WXNetConnections {
    param([switch]$ResolveNames)
    $procs = @{}; foreach ($p in Get-Process -ErrorAction SilentlyContinue) { $procs[$p.Id] = $p }
    # Ruta de cada proceso, una sola vez (leerla en cada fila era lo que más tardaba)
    $pathByPid = @{}; foreach ($p in $procs.Values) { try { $pathByPid[$p.Id] = $p.Path } catch {} }
    Initialize-WXSignerCache @($pathByPid.Values)
    $svcByPid = @{}
    foreach ($s in @(Get-CimInstance Win32_Service -Filter 'ProcessId <> 0' -ErrorAction SilentlyContinue)) { $svcByPid[[int]$s.ProcessId] = @($svcByPid[[int]$s.ProcessId]) + $s.Name }
    $names = @{}
    $rows = New-Object System.Collections.ArrayList
    $mk = {
        param($proto, $state, $la, $lp, $ra, $rp, $procId)
        $p = $procs[[int]$procId]
        $path = $pathByPid[[int]$procId]
        $pname = if ($procId -eq 4) { 'System (núcleo)' } elseif ($p) { $p.ProcessName } else { "PID $procId" }
        $signer = if ($path) { Get-WXSigner $path } else { '' }
        $svcs = (@($svcByPid[[int]$procId]) | Where-Object { $_ }) -join ', '
        $scope = if ($state -eq 'Listen') { Get-WXAddressScope $la } else { Get-WXAddressScope $ra }
        $flags = Get-WXRiskFlags '' $path $signer
        $st = if ($Global:WXTcpStates.ContainsKey("$state")) { $Global:WXTcpStates["$state"] } else { "$state" }
        $expl = switch ("$state") {
            'Listen' {
                $exp = switch ($scope) { 'Cualquiera' { 'Acepta conexiones desde CUALQUIER equipo de la red (si el firewall lo permite).' } 'Este equipo' { 'Solo acepta conexiones desde este mismo equipo: no está expuesto.' } default { "Acepta conexiones solo en la interfaz $la." } }
                "Un programa está esperando conexiones entrantes en el puerto $lp. $exp"
            }
            'Established' { "Conexión activa entre este equipo y $ra en el puerto $rp ($scope). Es normal que navegadores, actualizaciones y apps en la nube tengan muchas." }
            default { "Conexión en estado '$st'." }
        }
        if ($flags) { $expl += "`n`nAvisos: " + ($flags -join '; ') + '. Un programa sin firma o ejecutándose desde una carpeta temporal y conectado a Internet merece revisarse (puedes analizarlo con Defender).' }
        $color = if ($flags -and $scope -eq 'Internet') { $Global:WXC.Alert } elseif ($state -eq 'Listen' -and $scope -eq 'Cualquiera') { $Global:WXC.Warn } elseif ($flags) { $Global:WXC.Warn } elseif ($scope -eq 'Este equipo') { $Global:WXC.Muted } elseif ($state -eq 'Established') { $Global:WXC.Ok } else { $Global:WXC.Normal }
        $sev = if ($color -eq $Global:WXC.Alert) { 0 } elseif ($color -eq $Global:WXC.Warn) { 1 } elseif ($state -eq 'Established') { 2 } elseif ($state -eq 'Listen') { 3 } else { 4 }
        [pscustomobject][ordered]@{
            Protocolo = $proto; Estado = $st; Local = "${la}:$lp"; Remoto = $(if ($ra) { "${ra}:$rp" } else { '' }); Destino = $scope; Nombre = ''
            Proceso = $pname; PID = [int]$procId; Servicios = $svcs; Firma = $signer; Ruta = "$path"; Avisos = ($flags -join '; ')
            Color = $color; Sev = $sev; Explicacion = $expl; XIp = $(if ($state -eq 'Listen') { '' } else { "$ra" }); XPath = "$path"; XState = "$state"
        }
    }
    foreach ($c in @(Get-NetTCPConnection -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Bound' })) {
        [void]$rows.Add((& $mk 'TCP' $c.State $c.LocalAddress $c.LocalPort $c.RemoteAddress $c.RemotePort $c.OwningProcess))
    }
    $seenUdp = @{}
    foreach ($u in @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue | Where-Object { $_.LocalAddress -notlike '127.*' -and $_.LocalAddress -ne '::1' })) {
        $k = "$($u.LocalAddress)|$($u.LocalPort)|$($u.OwningProcess)"
        if ($seenUdp.ContainsKey($k)) { continue }; $seenUdp[$k] = $true
        [void]$rows.Add((& $mk 'UDP' 'Listen' $u.LocalAddress $u.LocalPort '' '' $u.OwningProcess))
    }
    if ($ResolveNames) {
        $ips = @($rows | Where-Object { $_.Destino -eq 'Internet' -and $_.XIp } | ForEach-Object { $_.XIp } | Select-Object -Unique)
        foreach ($ip in $ips) {
            try { $t = [System.Net.Dns]::GetHostEntryAsync($ip); if ($t.Wait(1500)) { $names[$ip] = $t.Result.HostName } } catch {}
        }
        foreach ($r in $rows) { if ($r.XIp -and $names.ContainsKey($r.XIp)) { $r.Nombre = $names[$r.XIp] } }
    }
    $rows | Sort-Object Sev, Proceso
}

# =====================================================================
#  4. SERVICIOS
# =====================================================================
function Get-WXServicesInfo {
    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        $exe = Get-WXExeFromCommand $s.PathName
        $signer = Get-WXSigner $exe
        $ms = $signer -match 'Microsoft'
        $flags = @(Get-WXRiskFlags '' $exe $signer)
        $p = "$($s.PathName)".Trim()
        if ($p -and -not $p.StartsWith('"') -and $p -notmatch '^[A-Za-z]:\\Windows\\' -and $p -match '^[A-Za-z]:\\[^"]*\s[^"]*\.exe') { $flags += 'Ruta con espacios sin comillas (posible escalada de privilegios)' }
        $start = switch ($s.StartMode) { 'Auto' { if ($s.DelayedAutoStart) { 'Automático (retrasado)' } else { 'Automático' } } 'Manual' { 'Manual' } 'Disabled' { 'Deshabilitado' } 'Boot' { 'Arranque' } 'System' { 'Sistema' } default { "$($s.StartMode)" } }
        $acct = switch -Regex ("$($s.StartName)") { '^LocalSystem$' { 'SYSTEM' } 'LocalService$' { 'LOCAL SERVICE' } 'NetworkService$' { 'NETWORK SERVICE' } default { "$($s.StartName)" } }
        $running = $s.State -eq 'Running'
        $color = if ($flags -and $running) { $Global:WXC.Alert } elseif ($flags) { $Global:WXC.Warn } elseif (-not $ms -and $running) { $Global:WXC.Info } elseif ($running) { $Global:WXC.Ok } else { $Global:WXC.Muted }
        $acctHelp = switch ($acct) { 'SYSTEM' { 'Se ejecuta como SYSTEM, la cuenta con más privilegios de Windows.' } 'LOCAL SERVICE' { 'Se ejecuta con una cuenta de pocos privilegios (LOCAL SERVICE).' } 'NETWORK SERVICE' { 'Se ejecuta con una cuenta de pocos privilegios con acceso a red (NETWORK SERVICE).' } default { "Se ejecuta con la cuenta $acct." } }
        [pscustomobject][ordered]@{
            Nombre = $s.DisplayName; Servicio = $s.Name; Estado = $(if ($running) { 'En ejecución' } elseif ($s.State -eq 'Stopped') { 'Detenido' } else { "$($s.State)" })
            Inicio = $start; Cuenta = $acct; Editor = $signer; Origen = $(if ($ms) { 'Microsoft' } else { 'Terceros' }); Avisos = ($flags -join '; ')
            Ruta = $p; PID = [int]$s.ProcessId
            Color = $color; Sev = $(if ($flags -and $running) { 0 } elseif ($flags) { 1 } elseif (-not $ms) { 2 } elseif ($running) { 3 } else { 4 })
            Explicacion = "$(if ($s.Description) { $s.Description } else { 'Sin descripción.' })`n`n$acctHelp" + $(if (-not $ms) { "`nNo es un servicio de Microsoft: lo instaló un programa (editor: $signer)." } else { '' }) + $(if ($flags) { "`n`nAvisos: " + ($flags -join '; ') + '.' } else { '' })
            XName = $s.Name; XPath = "$exe"; XMs = $ms
        }
    }
}

# =====================================================================
#  5. INICIO AUTOMÁTICO Y PERSISTENCIA
# =====================================================================
function Get-WXApprovedState([string]$Key, [string]$Name) {
    $v = (Get-WXRegValueInfo $Key $Name).Value
    if ($v -is [byte[]] -and $v.Length) { if ($v[0] % 2 -eq 1) { return 'Deshabilitado' } }
    'Habilitado'
}

function Get-WXPersistence {
    $rows = New-Object System.Collections.ArrayList
    $add = {
        param($Tipo, $Nombre, $Cmd, $Estado, $Ubicacion, $Kind, $Extra, $ExplBase)
        $exe = Get-WXExeFromCommand $Cmd
        $signer = Get-WXSigner $exe
        $flags = @(Get-WXRiskFlags $Cmd $exe $signer)
        $ms = $signer -match 'Microsoft'
        $color = if ($flags -match 'sospechoso|carpeta de usuario' -and $flags -match 'firma') { $Global:WXC.Alert } elseif ($flags -match 'sospechoso') { $Global:WXC.Alert } elseif ($flags) { $Global:WXC.Warn } elseif ($Estado -like 'Deshabilitad*') { $Global:WXC.Muted } elseif ($ms) { $Global:WXC.Ok } else { $Global:WXC.Info }
        # Si ya está deshabilitado y no es un comando sospechoso, deja de ser prioritario
        if ($Estado -like 'Deshabilitad*' -and -not ($flags -match 'sospechoso')) { $color = $Global:WXC.Muted }
        $sev = if ($color -eq $Global:WXC.Alert) { 0 } elseif ($color -eq $Global:WXC.Warn) { 1 } elseif ($color -eq $Global:WXC.Info) { 2 } elseif ($color -eq $Global:WXC.Ok) { 3 } else { 4 }
        $o = [ordered]@{
            Ubicacion = $Tipo; Nombre = $Nombre; Estado = $Estado; Comando = $Cmd; Editor = $signer; Avisos = ($flags -join '; ')
            Color = $color; Sev = $sev
            Explicacion = $ExplBase + $(if ($flags) { "`n`nAvisos: " + ($flags -join '; ') + '. Si no reconoces este elemento, deshabilítalo y analiza el archivo con Defender.' } else { '' })
            XKind = $Kind; XPath = "$exe"; XLoc = $Ubicacion; XMs = $ms
        }
        foreach ($k in $Extra.Keys) { $o[$k] = $Extra[$k] }
        [void]$rows.Add([pscustomobject]$o)
    }
    $runHelp = 'Programa que Windows ejecuta automáticamente al iniciar sesión (clave Run del registro). Es el método más común tanto de programas legítimos (Steam, Discord, drivers) como de malware.'
    $locs = @(
        @{ T = 'Registro: Run (todos los usuarios)'; K = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; A = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
        @{ T = 'Registro: Run 32 bits (todos)'; K = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; A = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32' }
        @{ T = 'Registro: Run (usuario actual)'; K = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; A = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
        @{ T = 'Registro: RunOnce (todos)'; K = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'; A = $null }
        @{ T = 'Registro: RunOnce (usuario)'; K = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'; A = $null }
        @{ T = 'Registro: Run por directiva (todos)'; K = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'; A = $null }
        @{ T = 'Registro: Run por directiva (usuario)'; K = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'; A = $null }
    )
    foreach ($l in $locs) {
        if (-not (Test-Path -LiteralPath $l.K)) { continue }
        $key = Get-Item -LiteralPath $l.K
        foreach ($n in $key.GetValueNames()) {
            if (-not $n) { continue }
            $st = if ($l.A) { Get-WXApprovedState $l.A $n } else { 'Habilitado' }
            & $add $l.T $n "$($key.GetValue($n))" $st "$($l.K)\$n" 'Run' @{ XKey = $l.K; XApproved = $l.A; XValue = $n } $runHelp
        }
    }
    # Carpetas de Inicio
    $shell = New-Object -ComObject WScript.Shell
    foreach ($f in @(@{ D = [Environment]::GetFolderPath('Startup'); A = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; T = 'Carpeta Inicio (usuario)' },
                     @{ D = [Environment]::GetFolderPath('CommonStartup'); A = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; T = 'Carpeta Inicio (todos)' })) {
        foreach ($file in @(Get-ChildItem -LiteralPath $f.D -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            $cmd = $file.FullName
            if ($file.Extension -eq '.lnk') { try { $lnk = $shell.CreateShortcut($file.FullName); $cmd = ('"{0}" {1}' -f $lnk.TargetPath, $lnk.Arguments).Trim() } catch {} }
            & $add $f.T $file.Name $cmd (Get-WXApprovedState $f.A $file.Name) $file.FullName 'StartupFolder' @{ XApproved = $f.A; XValue = $file.Name } 'Acceso directo o programa en la carpeta Inicio: se abre al iniciar sesión.'
        }
    }
    # Tareas programadas (no Microsoft)
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })) {
        $act = @($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join ' && '
        $trg = @($t.Triggers | ForEach-Object { ($_.CimClass.CimClassName -replace '^MSFT_Task', '' -replace 'Trigger$', '') }) -join ', '
        $trg = $trg -replace 'Logon', 'al iniciar sesión' -replace 'Boot', 'al arrancar' -replace 'Daily', 'diaria' -replace 'Weekly', 'semanal' -replace 'Time', 'hora fija' -replace 'Idle', 'en inactividad' -replace 'SessionStateChange', 'cambio de sesión' -replace 'Event', 'por evento'
        $st = if ($t.State -eq 'Disabled') { 'Deshabilitada' } else { 'Habilitada' }
        & $add 'Tarea programada' "$($t.TaskPath)$($t.TaskName)" $act $st "$($t.TaskPath)$($t.TaskName)" 'Task' @{ XTaskPath = $t.TaskPath; XTaskName = $t.TaskName } "Tarea programada creada por un programa o por un usuario. Se ejecuta: $trg. Autor: $($t.Author)."
    }
    # Servicios automáticos de terceros
    foreach ($s in @(Get-CimInstance Win32_Service -Filter "StartMode='Auto'" -ErrorAction SilentlyContinue)) {
        $exe = Get-WXExeFromCommand $s.PathName
        if ((Get-WXSigner $exe) -match 'Microsoft') { continue }
        & $add 'Servicio automático' "$($s.DisplayName) ($($s.Name))" "$($s.PathName)" $(if ($s.State -eq 'Running') { 'En ejecución' } else { 'Detenido' }) "HKLM\SYSTEM\CurrentControlSet\Services\$($s.Name)" 'Service' @{ XName = $s.Name } "Servicio de terceros que arranca con Windows, antes de iniciar sesión. $($s.Description)"
    }
    # Winlogon (Shell / Userinit)
    $wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $shellV = "$((Get-WXRegValueInfo $wl 'Shell').Value)"; $ui = "$((Get-WXRegValueInfo $wl 'Userinit').Value)"
    $okShell = $shellV -match '^\s*explorer\.exe\s*$'; $okUi = $ui -match '^\s*C:\\Windows\\system32\\userinit\.exe,?\s*$'
    [void]$rows.Add([pscustomobject][ordered]@{ Ubicacion = 'Winlogon: Shell'; Nombre = 'Shell'; Estado = $(if ($okShell) { 'Correcto' } else { 'MODIFICADO' }); Comando = $shellV; Editor = ''
        Avisos = $(if ($okShell) { '' } else { 'Valor distinto de explorer.exe' }); Color = $(if ($okShell) { $Global:WXC.Ok } else { $Global:WXC.Alert }); Sev = $(if ($okShell) { 3 } else { 0 })
        Explicacion = 'Programa que Windows abre como escritorio al iniciar sesión. Debe ser exactamente "explorer.exe"; si hay algo añadido, es una técnica de persistencia de malware.'; XKind = 'Manual'; XPath = ''; XLoc = $wl; XMs = $true })
    [void]$rows.Add([pscustomobject][ordered]@{ Ubicacion = 'Winlogon: Userinit'; Nombre = 'Userinit'; Estado = $(if ($okUi) { 'Correcto' } else { 'MODIFICADO' }); Comando = $ui; Editor = ''
        Avisos = $(if ($okUi) { '' } else { 'Valor distinto del predeterminado' }); Color = $(if ($okUi) { $Global:WXC.Ok } else { $Global:WXC.Alert }); Sev = $(if ($okUi) { 3 } else { 0 })
        Explicacion = 'Programa que prepara la sesión del usuario. Debe ser "C:\Windows\system32\userinit.exe,". Cualquier programa añadido detrás de la coma se ejecutará en cada inicio de sesión.'; XKind = 'Manual'; XPath = ''; XLoc = $wl; XMs = $true })
    # IFEO Debugger (secuestro de programas)
    $ifeo = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
    foreach ($k in @(Get-ChildItem -LiteralPath $ifeo -ErrorAction SilentlyContinue)) {
        $dbg = (Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue).Debugger
        if ($dbg) {
            $isBlock = "$dbg" -match '(?i)taskkill|systray\.exe|^\s*"?[a-z]:\\windows\\system32\\(rundll32|svchost)\.exe"?\s*$'
            $expl = if ($isBlock) { "Cuando se intente abrir $($k.PSChildName), Windows ejecutará '$dbg' en su lugar, es decir, el programa queda BLOQUEADO. Lo suelen hacer las herramientas de debloat/privacidad para impedir que se ejecuten componentes de telemetría. Si no lo configuraste tú, revísalo." }
                    else { "Cuando se abra $($k.PSChildName), Windows ejecutará en su lugar el programa indicado. Lo usan depuradores, pero también el malware para suplantar programas (por ejemplo el Administrador de tareas o las teclas especiales en la pantalla de inicio). Revísalo." }
            & $add 'Secuestro de programa (IFEO)' $k.PSChildName "$dbg" $(if ($isBlock) { 'Bloqueo' } else { 'Habilitado' }) "$ifeo\$($k.PSChildName)" 'Manual' @{} $expl
            $last = $rows[$rows.Count - 1]
            if ($isBlock) { $last.Color = $Global:WXC.Warn; $last.Sev = 1; $last.Avisos = 'Programa bloqueado mediante IFEO' } else { $last.Color = $Global:WXC.Alert; $last.Sev = 0; $last.Avisos = 'Otro programa sustituye a este' }
        }
    }
    # AppInit_DLLs
    $win = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows'
    $ai = "$((Get-WXRegValueInfo $win 'AppInit_DLLs').Value)"
    if ($ai.Trim() -and (Get-WXRegValueInfo $win 'LoadAppInit_DLLs').Value -eq 1) {
        & $add 'AppInit_DLLs' 'AppInit_DLLs' $ai 'Habilitado' $win 'Manual' @{} 'DLL que se carga en todos los programas con interfaz gráfica. Técnica antigua usada por malware y por algún software legítimo antiguo.'
        $rows[$rows.Count - 1].Color = $Global:WXC.Alert; $rows[$rows.Count - 1].Sev = 0
    }
    # Suscripciones WMI
    foreach ($c in @(Get-CimInstance -Namespace root\subscription -ClassName __EventConsumer -ErrorAction SilentlyContinue)) {
        $cls = $c.CimClass.CimClassName
        if ($cls -notin 'CommandLineEventConsumer', 'ActiveScriptEventConsumer') { continue }
        $cmd = if ($cls -eq 'CommandLineEventConsumer') { "$($c.CommandLineTemplate)" } else { "Script $($c.ScriptingEngine): $("$($c.ScriptText)".Substring(0, [Math]::Min(300, "$($c.ScriptText)".Length)))" }
        [void]$rows.Add([pscustomobject][ordered]@{ Ubicacion = 'Suscripción WMI'; Nombre = $c.Name; Estado = 'Activa'; Comando = $cmd; Editor = ''; Avisos = 'Ejecuta comandos ante eventos del sistema'
            Color = $Global:WXC.Alert; Sev = 0; Explicacion = 'Las suscripciones de eventos WMI ejecutan comandos automáticamente cuando ocurre algo (arranque, inicio de sesión, cada X minutos). Son una técnica de persistencia avanzada y "sin archivos" muy usada por malware; los programas normales casi nunca las usan.'
            XKind = 'Manual'; XPath = ''; XLoc = "root\subscription: $($c.Name)"; XMs = $false })
    }
    $rows | Sort-Object Sev, Ubicacion, Nombre
}

function Set-WXPersistenceState {
    # Deshabilita/habilita como lo hace el Administrador de tareas (reversible)
    param($Row, [bool]$Enable)
    switch ($Row.XKind) {
        { $_ -in 'Run', 'StartupFolder' } {
            if (-not $Row.XApproved) { throw 'Este tipo de entrada (RunOnce o por directiva) no se puede deshabilitar sin borrarla. Usa "Abrir ubicación".' }
            if (-not (Test-Path -LiteralPath $Row.XApproved)) { New-Item -Path $Row.XApproved -Force | Out-Null }
            $b = New-Object byte[] 12; $b[0] = $(if ($Enable) { 2 } else { 3 })
            if (-not $Enable) { [BitConverter]::GetBytes([DateTime]::Now.ToFileTimeUtc()).CopyTo($b, 4) }
            New-ItemProperty -LiteralPath $Row.XApproved -Name $Row.XValue -Value $b -PropertyType Binary -Force | Out-Null
        }
        'Task' { if ($Enable) { Enable-ScheduledTask -TaskPath $Row.XTaskPath -TaskName $Row.XTaskName | Out-Null } else { Disable-ScheduledTask -TaskPath $Row.XTaskPath -TaskName $Row.XTaskName | Out-Null } }
        'Service' { Set-WXServiceStartup $Row.XName $(if ($Enable) { 'Automatic' } else { 'Disabled' }) }
        default { throw 'Este elemento debe revisarse a mano (Abrir ubicación).' }
    }
    Write-WXLog "$($Row.Nombre): $(if ($Enable) { 'habilitado' } else { 'deshabilitado' }) en el inicio." 'OK'
}

# =====================================================================
#  6. ACTIVIDAD Y EVENTOS DE SEGURIDAD
# =====================================================================
$Global:WXEventMap = @{
    'Security|4720' = @('Cuentas', 'Cuenta de usuario creada', 'Aviso', 'Se creó una cuenta nueva en este equipo. Si no la creaste tú, puede ser un atacante preparando un acceso.')
    'Security|4722' = @('Cuentas', 'Cuenta habilitada', 'Info', 'Se habilitó una cuenta que estaba deshabilitada.')
    'Security|4723' = @('Cuentas', 'Cambio de contraseña', 'Info', 'Un usuario intentó cambiar su propia contraseña.')
    'Security|4724' = @('Cuentas', 'Contraseña restablecida por otra cuenta', 'Aviso', 'Un administrador (u otra cuenta) cambió la contraseña de un usuario.')
    'Security|4725' = @('Cuentas', 'Cuenta deshabilitada', 'Info', 'Se deshabilitó una cuenta.')
    'Security|4726' = @('Cuentas', 'Cuenta eliminada', 'Aviso', 'Se eliminó una cuenta de usuario.')
    'Security|4732' = @('Cuentas', 'Miembro añadido a un grupo local', 'Aviso', 'Se añadió una cuenta a un grupo local. Si el grupo es Administradores, esa cuenta pasa a controlar el equipo.')
    'Security|4733' = @('Cuentas', 'Miembro quitado de un grupo local', 'Info', 'Se quitó una cuenta de un grupo local.')
    'Security|4740' = @('Cuentas', 'Cuenta bloqueada', 'Alerta', 'Demasiados intentos de contraseña fallidos.')
    'Security|4719' = @('Registros', 'Directiva de auditoría modificada', 'Aviso', 'Alguien cambió qué eventos se registran. Los atacantes desactivan la auditoría para no dejar rastro.')
    'Security|1102' = @('Registros', 'Registro de seguridad BORRADO', 'Alerta', 'Se borró el registro de seguridad. Si no fuiste tú, es una señal clara de que alguien intenta ocultar lo que hizo.')
    'Security|4697' = @('Servicios', 'Servicio instalado', 'Aviso', 'Se instaló un servicio nuevo (se ejecutará con privilegios elevados).')
    'Security|4698' = @('Tareas', 'Tarea programada creada', 'Aviso', 'Se creó una tarea programada. Es una técnica habitual de persistencia de malware, pero también la usan instaladores legítimos.')
    'Security|4699' = @('Tareas', 'Tarea programada eliminada', 'Info', 'Se eliminó una tarea programada.')
    'Security|4702' = @('Tareas', 'Tarea programada modificada', 'Info', 'Se modificó una tarea programada.')
    'System|7045'   = @('Servicios', 'Nuevo servicio instalado', 'Aviso', 'Se registró un servicio nuevo. Revisa que corresponda a un programa que hayas instalado: el malware y las herramientas de ataque instalan servicios para ejecutarse como SYSTEM.')
    'System|7040'   = @('Servicios', 'Cambio del tipo de inicio de un servicio', 'Info', 'Un servicio cambió de Automático/Manual/Deshabilitado.')
    'System|104'    = @('Registros', 'Registro de eventos borrado', 'Alerta', 'Se borró un registro de eventos del sistema.')
    'System|6005'   = @('Sistema', 'Equipo encendido', 'Info', 'Se inició el servicio de registro de eventos: el equipo arrancó.')
    'System|6006'   = @('Sistema', 'Equipo apagado correctamente', 'Info', 'Apagado normal.')
    'System|6008'   = @('Sistema', 'Apagado INESPERADO', 'Aviso', 'El equipo se apagó sin cerrar Windows (corte de luz, cuelgue o botón de encendido).')
    'System|1074'   = @('Sistema', 'Apagado o reinicio solicitado', 'Info', 'Un usuario o programa pidió apagar o reiniciar (el detalle indica quién y por qué).')
    'System|41'     = @('Sistema', 'Reinicio sin apagado correcto', 'Aviso', 'Windows se reinició sin cerrarse bien: pantallazo azul, cuelgue o pérdida de energía.')
    'System|19'     = @('Actualizaciones', 'Actualización instalada', 'Info', 'Windows Update instaló una actualización correctamente.')
    'System|20'     = @('Actualizaciones', 'Actualización FALLIDA', 'Aviso', 'Una actualización no se pudo instalar. Vuelve a intentarlo o usa Sistema > Reparar Windows Update.')
    'Defender|1116' = @('Defender', 'Malware detectado', 'Alerta', 'Microsoft Defender detectó una amenaza.')
    'Defender|1117' = @('Defender', 'Acción contra malware', 'Aviso', 'Defender actuó contra una amenaza (cuarentena, eliminación o bloqueo).')
    'Defender|5001' = @('Defender', 'Protección en tiempo real DESACTIVADA', 'Alerta', 'Se desactivó la protección en tiempo real. Si no fuiste tú, puede ser malware intentando desactivar el antivirus.')
    'Defender|5004' = @('Defender', 'Protección en tiempo real modificada', 'Aviso', 'Cambió la configuración de la protección en tiempo real.')
    'Defender|5007' = @('Defender', 'Configuración de Defender modificada', 'Info', 'Cambió algún ajuste de Defender (exclusiones, protecciones...). Revisa los cambios de exclusiones que no reconozcas.')
    'Defender|5010' = @('Defender', 'Análisis de spyware desactivado', 'Alerta', 'Se desactivó el análisis antispyware.')
    'Defender|5012' = @('Defender', 'Análisis antivirus desactivado', 'Alerta', 'Se desactivó el análisis antivirus.')
    'RDP|1149'      = @('Escritorio remoto', 'Conexión de Escritorio remoto autenticada', 'Aviso', 'Alguien se autenticó por Escritorio remoto (el detalle muestra usuario e IP). Si no lo reconoces, desactiva RDP y cambia la contraseña.')
    'PS|4104'       = @('PowerShell', 'Script de PowerShell sospechoso', 'Aviso', 'PowerShell marcó automáticamente este bloque de script como sospechoso por contener técnicas usadas en ataques (ofuscación, inyección, descargas). Puede ser legítimo en herramientas de administración.')
    'FW|2004'       = @('Firewall', 'Regla de firewall añadida', 'Info', 'Se añadió una regla al firewall (normalmente al instalar un programa).')
    'FW|2097'       = @('Firewall', 'Regla de firewall añadida', 'Info', 'Se añadió una regla al firewall (normalmente al instalar un programa).')
    'FW|2005'       = @('Firewall', 'Regla de firewall modificada', 'Info', 'Se modificó una regla del firewall.')
    'FW|2099'       = @('Firewall', 'Regla de firewall modificada', 'Info', 'Se modificó una regla del firewall.')
    'FW|2006'       = @('Firewall', 'Regla de firewall eliminada', 'Info', 'Se eliminó una regla del firewall.')
    'FW|2052'       = @('Firewall', 'Regla de firewall eliminada', 'Info', 'Se eliminó una regla del firewall.')
    'FW|2003'       = @('Firewall', 'Configuración de perfil del firewall cambiada', 'Aviso', 'Cambió un ajuste general del firewall (por ejemplo, activarlo o desactivarlo).')
    'Task|106'      = @('Tareas', 'Tarea programada registrada', 'Info', 'Se registró una tarea programada nueva.')
    'Task|141'      = @('Tareas', 'Tarea programada eliminada', 'Info', 'Se eliminó una tarea programada.')
    'MSI|11707'     = @('Software', 'Programa instalado', 'Info', 'Se instaló un programa con Windows Installer.')
    'MSI|11724'     = @('Software', 'Programa desinstalado', 'Info', 'Se desinstaló un programa.')
}

function Get-WXSecurityActivity {
    param([int]$Days = 7)
    $since = (Get-Date).AddDays(-$Days)
    $queries = @(
        @{ Src = 'Security'; F = @{ LogName = 'Security'; Id = 4720, 4722, 4723, 4724, 4725, 4726, 4732, 4733, 4740, 4719, 1102, 4697, 4698, 4699, 4702 } }
        @{ Src = 'System'; F = @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Id = 7045, 7040 } }
        @{ Src = 'System'; F = @{ LogName = 'System'; ProviderName = 'EventLog'; Id = 6005, 6006, 6008 } }
        @{ Src = 'System'; F = @{ LogName = 'System'; ProviderName = 'User32'; Id = 1074 } }
        @{ Src = 'System'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41 } }
        @{ Src = 'System'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Eventlog'; Id = 104 } }
        @{ Src = 'System'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 19, 20 } }
        @{ Src = 'Defender'; F = @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117, 5001, 5004, 5007, 5010, 5012 } }
        @{ Src = 'RDP'; F = @{ LogName = 'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational'; Id = 1149 } }
        @{ Src = 'PS'; F = @{ LogName = 'Microsoft-Windows-PowerShell/Operational'; Id = 4104; Level = 3 } }
        @{ Src = 'FW'; F = @{ LogName = 'Microsoft-Windows-Windows Firewall With Advanced Security/Firewall'; Id = 2003, 2004, 2005, 2006, 2052, 2097, 2099 } }
        @{ Src = 'Task'; F = @{ LogName = 'Microsoft-Windows-TaskScheduler/Operational'; Id = 106, 141 } }
        @{ Src = 'MSI'; F = @{ LogName = 'Application'; ProviderName = 'MsiInstaller'; Id = 11707, 11724 } }
    )
    $sevColor = @{ Info = $Global:WXC.Info; Aviso = $Global:WXC.Warn; Alerta = $Global:WXC.Alert }
    $sevNum = @{ Alerta = 0; Aviso = 1; Info = 3 }
    foreach ($q in $queries) {
        $f = $q.F.Clone(); $f.StartTime = $since
        foreach ($e in @(Get-WinEvent -FilterHashtable $f -MaxEvents 300 -ErrorAction SilentlyContinue)) {
            $m = $Global:WXEventMap["$($q.Src)|$($e.Id)"]
            if (-not $m) { continue }
            $d = ConvertFrom-WXEventData $e
            if ($q.Src -eq 'PS') {
                # Ruido: módulos del propio Windows, programas instalados y el propio WinX
                $sp = "$($d.Path)"; $sbt = "$($d.ScriptBlockText)"
                if (($sp -and ($sp -like "$env:SystemRoot\*" -or $sp -like "$env:ProgramFiles*" -or ($Global:WXRoot -and $sp -like "$Global:WXRoot\*"))) -or
                    $sbt -match 'cdxml|\$script:ClassName|Export-ModuleMember|WXBindable|Write-WXLog') { continue }
                if ([int]$d.MessageNumber -gt 1) { continue }   # solo la primera parte de scripts largos
            }
            $msg = "$($e.Message)"
            $detail = switch ("$($q.Src)|$($e.Id)") {
                'System|7045'   { "$($d.ServiceName)  →  $($d.ImagePath)  (cuenta: $($d.AccountName))" }
                'Security|4732' { "$($d.MemberName) $(if ($d.MemberSid) { "($($d.MemberSid))" })  →  grupo $($d.TargetUserName)" }
                'Security|4720' { "$($d.TargetDomainName)\$($d.TargetUserName)  (creada por $($d.SubjectUserName))" }
                'Security|4726' { "$($d.TargetDomainName)\$($d.TargetUserName)  (por $($d.SubjectUserName))" }
                'Security|4698' { "$($d.TaskName)  (por $($d.SubjectUserName))" }
                'Defender|1116' { "$($d.'Threat Name')  ·  $($d.Path)" }
                'Defender|1117' { "$($d.'Threat Name')  ·  acción: $($d.'Action Name')" }
                'PS|4104'       { ("$($d.ScriptBlockText)" -replace '\s+', ' ').Substring(0, [Math]::Min(250, ("$($d.ScriptBlockText)" -replace '\s+', ' ').Length)) }
                'MSI|11707'     { ($msg -replace '\s+', ' ') }
                'MSI|11724'     { ($msg -replace '\s+', ' ') }
                { $_ -like 'FW|*' } { "$($d.RuleName)  $(if ($d.ApplicationPath) { "· $($d.ApplicationPath)" })  $(if ($d.ModifyingApplication) { "· por $($d.ModifyingApplication)" })" }
                default {
                    $lines = @($msg -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    (($lines | Select-Object -Skip 1 -First 4) -join ' · ')
                }
            }
            $sev = $m[2]
            if ($q.Src -eq 'Security' -and $e.Id -eq 4732 -and $d.TargetSid -eq 'S-1-5-32-544') { $sev = 'Alerta'; $detail += '  (ADMINISTRADORES)' }
            [pscustomobject][ordered]@{
                Fecha = Format-WXDate $e.TimeCreated; Categoria = $m[0]; Evento = $m[1]; Detalle = ("$detail" -replace '\s+', ' ').Trim()
                Origen = "$($e.LogName) · Id $($e.Id)"; Gravedad = $sev
                Color = $sevColor[$sev]; Sev = $sevNum[$sev]; Explicacion = $m[3]; Mensaje = $msg; XTime = $e.TimeCreated
            }
        }
    }
}

# =====================================================================
#  7. DISPOSITIVOS USB
# =====================================================================
function Get-WXUsbHistory {
    $devs = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USBSTOR\*' -or $_.Class -eq 'WPD' })
    foreach ($d in $devs) {
        $p = @(Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_FirstInstallDate', 'DEVPKEY_Device_LastArrivalDate', 'DEVPKEY_Device_LastRemovalDate' -ErrorAction SilentlyContinue)
        $get = { param($k) ($p | Where-Object { $_.KeyName -eq $k } | Select-Object -First 1).Data }
        $now = $d.Status -eq 'OK'
        $serial = (($d.InstanceId -split '\\')[-1] -replace '&\d+$', '')
        $type = if ($d.InstanceId -like 'USBSTOR\*') { 'Almacenamiento USB' } else { 'Teléfono / dispositivo portátil' }
        [pscustomobject][ordered]@{
            Dispositivo = $d.FriendlyName; Tipo = $type; Conectado = $(if ($now) { 'Sí' } else { 'No' })
            Primera = Format-WXDate (& $get 'DEVPKEY_Device_FirstInstallDate'); Ultima = Format-WXDate (& $get 'DEVPKEY_Device_LastArrivalDate')
            Desconexion = Format-WXDate (& $get 'DEVPKEY_Device_LastRemovalDate'); Serie = $serial
            Color = $(if ($now) { $Global:WXC.Ok } else { $Global:WXC.Normal }); Sev = $(if ($now) { 0 } else { 1 })
            Explicacion = "Dispositivo de almacenamiento o portátil que se ha conectado alguna vez a este equipo. Sirve para saber qué memorias USB o móviles se han usado y cuándo (por ejemplo, para detectar copias de datos no autorizadas o el origen de una infección). Id: $($d.InstanceId)"
        }
    }
}
