# =====================================================================
#  WinX - Auditoría de seguridad todo en uno
#  Cada comprobación incluye:
#    Description  qué es y por qué importa (en lenguaje sencillo)
#    Remediation  cómo corregirlo a mano
#    Fix          corrección automática: Id de ajuste de WinX o 'action:Nombre'
#    Severity     gravedad si falla: Crítico | Alto | Medio | Bajo
#    Check        devuelve el resultado con Pass / Fail / Info / NA
#  Todo es de solo lectura: la auditoría no cambia nada del sistema.
# =====================================================================

$Global:WXSeverityWeight = @{ 'Crítico' = 10; 'Alto' = 6; 'Medio' = 3; 'Bajo' = 1 }

# ---------- Resultados ----------
function Pass([string]$Value, [string]$Detail = '') { [pscustomobject]@{ Status = 'Pass'; Value = $Value; Detail = $Detail } }
function Fail([string]$Value, [string]$Detail = '') { [pscustomobject]@{ Status = 'Fail'; Value = $Value; Detail = $Detail } }
function Info([string]$Value, [string]$Detail = '') { [pscustomobject]@{ Status = 'Info'; Value = $Value; Detail = $Detail } }
function NA([string]$Value = 'No aplica', [string]$Detail = '') { [pscustomobject]@{ Status = 'NA'; Value = $Value; Detail = $Detail } }

# ---------- Datos compartidos (se leen una vez por auditoría) ----------
$Global:WXAuditCache = @{}
function Get-AC([string]$Name, [scriptblock]$Loader) {
    if (-not $Global:WXAuditCache.ContainsKey($Name)) {
        try { $Global:WXAuditCache[$Name] = & $Loader } catch { $Global:WXAuditCache[$Name] = $null }
    }
    $Global:WXAuditCache[$Name]
}
function Get-WXRV([string]$Path, [string]$Name) { (Get-WXRegValueInfo $Path $Name).Value }
function Get-MpS { Get-AC 'MpStatus' { Get-MpComputerStatus -ErrorAction Stop } }
function Get-MpP { Get-AC 'MpPref' { Get-MpPreference -ErrorAction Stop } }
function Test-DefenderActive {
    $s = Get-MpS
    $s -and "$($s.AMRunningMode)" -notin 'Passive Mode', 'Passive', 'SxS Passive Mode', 'EDR Block Mode', 'Not running'
}
function Get-SecPolSection([string]$Section) {
    $all = Get-AC 'SecPol' { $f = Export-WXSecPolicy; try { Read-WXInf $f } finally { Remove-Item $f -Force -ErrorAction SilentlyContinue } }
    if ($all) { $all[$Section] } else { $null }
}
function Get-AuditSetting([string]$Guid) {
    $list = Get-AC 'AuditPol' { Get-WXAuditPolicy }
    $r = $list | Where-Object { $_.Guid -eq $Guid } | Select-Object -First 1
    if ($r) { [int]$r.Success + 2 * [int]$r.Failure } else { $null }
}
function Get-Services { Get-AC 'Services' { @(Get-CimInstance Win32_Service -ErrorAction Stop) } }
function Get-SvcExe([string]$PathName) {
    if (-not $PathName) { return $null }
    $p = [Environment]::ExpandEnvironmentVariables($PathName.Trim())
    if ($p.StartsWith('"')) { return $p.Substring(1, $p.IndexOf('"', 1) - 1) }
    $m = [regex]::Match($p, '^(.+?\.(exe|com|bat|cmd))(\s|$)', 'IgnoreCase')
    if ($m.Success) { $m.Groups[1].Value } else { ($p -split ' ')[0] }
}
$Global:WXUserWritable = '\\AppData\\|\\Temp\\|\\Users\\Public\\|\\Downloads\\|\\Descargas\\|^C:\\ProgramData\\[^\\]+\.(exe|dll|bat|cmd|ps1|vbs|js)$'

function Get-WXAuditChecks {
@(
# =====================================================================
#  SISTEMA Y ACTUALIZACIONES
# =====================================================================
@{ Id = 'sys.os'; Category = 'Sistema y actualizaciones'; Severity = 'Alto'; Name = 'Versión de Windows con soporte'
   Description = 'Microsoft solo publica parches de seguridad para versiones con soporte. Un sistema sin soporte acumula vulnerabilidades conocidas que nunca se corregirán. Windows 10 dejó de recibir actualizaciones gratuitas el 14 de octubre de 2025.'
   Remediation = 'Actualiza a Windows 11 (si tu equipo es compatible) o contrata las Actualizaciones de Seguridad Extendidas (ESU) de Windows 10.'
   Check = {
       $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
       $os = (Get-CimInstance Win32_OperatingSystem).Caption
       $v = "$os $($cv.DisplayVersion) (compilación $($cv.CurrentBuildNumber).$($cv.UBR))"
       if ([int]$cv.CurrentBuildNumber -lt 22000) { Fail $v 'Windows 10 está fuera de soporte salvo con ESU.' } else { Pass $v }
   } }
@{ Id = 'sys.updates'; Category = 'Sistema y actualizaciones'; Severity = 'Alto'; Name = 'Actualizaciones de seguridad recientes'; Fix = 'action:OpenWU'
   Description = 'Cada mes Microsoft corrige decenas de vulnerabilidades, algunas explotadas activamente. Si la última actualización es antigua, el equipo es vulnerable a ataques ya conocidos y documentados.'
   Remediation = 'Configuración > Windows Update > Buscar actualizaciones. Instala todas las acumulativas y reinicia.'
   Check = {
       $hf = Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
       if (-not $hf) { return Info 'No se pudo determinar' }
       $d = ((Get-Date) - $hf.InstalledOn).Days
       $v = "$($hf.HotFixID), hace $d días ($($hf.InstalledOn.ToString('yyyy-MM-dd')))"
       if ($d -le 40) { Pass $v } else { Fail $v 'Lleva más de 40 días sin actualizaciones: probablemente falta al menos un parche mensual.' }
   } }
@{ Id = 'sys.wuservice'; Category = 'Sistema y actualizaciones'; Severity = 'Alto'; Name = 'Windows Update no está desactivado'
   Description = 'Algunas guías de "optimización" desactivan Windows Update. Sin él el equipo deja de recibir parches de seguridad y de Defender.'
   Remediation = 'Pon el servicio "Windows Update" en Manual y elimina la directiva "Configurar Actualizaciones automáticas" si está deshabilitada.'
   Check = {
       $st = Get-WXServiceStartup 'wuauserv'
       $no = Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate'
       if ($st -eq 'Disabled') { Fail 'Servicio deshabilitado' }
       elseif ($no -eq 1) { Fail 'Actualizaciones automáticas desactivadas por directiva' }
       else { Pass "Servicio: $st" }
   } }
@{ Id = 'sys.reboot'; Category = 'Sistema y actualizaciones'; Severity = 'Medio'; Name = 'Sin reinicio pendiente'
   Description = 'Muchas actualizaciones no protegen el equipo hasta que se reinicia. Un reinicio pendiente durante días deja los parches a medio aplicar.'
   Remediation = 'Guarda tu trabajo y reinicia el equipo.'
   Check = {
       $p = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
            (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
       if ($p) { Fail 'Reinicio pendiente' } else { Pass 'No' }
   } }
@{ Id = 'sys.appupdates'; Category = 'Sistema y actualizaciones'; Severity = 'Bajo'; Name = 'Aplicaciones actualizadas'; Fix = 'action:UpgradeApps'
   Description = 'Navegadores, lectores de PDF, compresores o reproductores desactualizados son una de las vías de entrada más comunes de malware.'
   Remediation = 'Pestaña Instalar > Actualizar todo (winget), o actualiza cada programa desde su menú de ayuda.'
   Check = {
       if (-not (Test-WXWinget)) { return NA 'winget no disponible' }
       $out = & winget.exe upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null
       $lines = @($out | ForEach-Object { "$_" })
       $sep = [Array]::FindIndex([string[]]$lines, [Predicate[string]] { param($x) $x -match '^-{10,}' })
       if ($sep -lt 0) { return Pass 'Todo actualizado' }
       $apps = @($lines[($sep + 1)..($lines.Count - 1)] | Where-Object { $_ -match '\S{2,}\s+\S+\.\S+' -and $_ -notmatch '^\d+ ' })
       if ($apps.Count) { Fail "$($apps.Count) aplicación(es) con actualización" (($apps | Select-Object -First 25) -join "`n") } else { Pass 'Todo actualizado' }
   } }
@{ Id = 'sys.secureboot'; Category = 'Sistema y actualizaciones'; Severity = 'Alto'; Name = 'Arranque seguro (Secure Boot)'
   Description = 'Secure Boot impide que se carguen cargadores de arranque o controladores no firmados antes que Windows, que es como funcionan los bootkits y rootkits más peligrosos.'
   Remediation = 'Actívalo en la configuración UEFI/BIOS del equipo (sección Seguridad o Arranque). Requiere que el disco esté en GPT y el modo UEFI.'
   Check = {
       try { if (Confirm-SecureBootUEFI -ErrorAction Stop) { Pass 'Activado' } else { Fail 'Desactivado (UEFI)' } }
       catch { Fail 'No compatible: el equipo arranca en modo BIOS heredado' }
   } }
@{ Id = 'sys.tpm'; Category = 'Sistema y actualizaciones'; Severity = 'Medio'; Name = 'Chip TPM 2.0'
   Description = 'El TPM guarda claves de cifrado (BitLocker, Windows Hello) en hardware para que no puedan robarse copiando el disco.'
   Remediation = 'Activa el TPM/fTPM/PTT en la BIOS/UEFI (a menudo llamado "Intel PTT" o "AMD fTPM").'
   Check = {
       $t = Get-Tpm -ErrorAction Stop
       if (-not $t.TpmPresent) { return Fail 'No presente o desactivado' }
       $ver = (Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm -ErrorAction SilentlyContinue).SpecVersion
       $v = "Presente, listo: $($t.TpmReady), versión: $(($ver -split ',')[0])"
       if ($t.TpmReady -and "$ver" -like '2.0*') { Pass $v } else { Fail $v }
   } }
@{ Id = 'sys.bitlocker'; Category = 'Sistema y actualizaciones'; Severity = 'Alto'; Name = 'Disco del sistema cifrado (BitLocker)'; Fix = 'action:BitLocker'
   Description = 'Sin cifrado, cualquiera que robe o acceda físicamente al portátil o al disco puede leer todos tus archivos y contraseñas guardadas, aunque tengas contraseña de Windows.'
   Remediation = 'Panel de control > Cifrado de unidad BitLocker > Activar. Guarda la clave de recuperación en tu cuenta Microsoft o en papel. En Windows Home usa "Cifrado de dispositivo" o VeraCrypt.'
   Check = {
       try { $b = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop }
       catch { return Fail 'BitLocker no disponible en esta edición' 'Usa Cifrado de dispositivo (Configuración > Privacidad y seguridad) o VeraCrypt.' }
       $v = "$($b.ProtectionStatus), $($b.VolumeStatus), $($b.EncryptionPercentage)%"
       if ("$($b.ProtectionStatus)" -eq 'On') { Pass $v } else { Fail $v }
   } }
@{ Id = 'sys.vbs'; Category = 'Sistema y actualizaciones'; Severity = 'Medio'; Name = 'Seguridad basada en virtualización (VBS)'
   Description = 'VBS crea una zona aislada de memoria protegida por el hipervisor donde Windows guarda secretos y valida el código del núcleo. Bloquea muchas técnicas de robo de credenciales y rootkits.'
   Remediation = 'Activa la virtualización (VT-x/AMD-V) en la BIOS y la Integridad de memoria en Seguridad de Windows > Seguridad del dispositivo > Aislamiento del núcleo.'
   Check = {
       $dg = Get-AC 'DeviceGuard' { Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop }
       if (-not $dg) { return NA 'No disponible' }
       switch ([int]$dg.VirtualizationBasedSecurityStatus) { 2 { Pass 'En ejecución' } 1 { Fail 'Habilitada pero no en ejecución' } default { Fail 'Desactivada' } }
   } }
@{ Id = 'sys.hvci'; Category = 'Sistema y actualizaciones'; Severity = 'Medio'; Name = 'Integridad de memoria (HVCI)'; Fix = 'sec.hvci'
   Description = 'Impide que se ejecute código malicioso en el núcleo de Windows y bloquea controladores vulnerables o no firmados.'
   Remediation = 'Seguridad de Windows > Seguridad del dispositivo > Aislamiento del núcleo > Integridad de memoria: activar. Si no deja, revisa los controladores incompatibles que indica.'
   Check = {
       $dg = Get-AC 'DeviceGuard' { Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop }
       if (-not $dg) { return NA 'No disponible' }
       if (@($dg.SecurityServicesRunning) -contains 2) { Pass 'En ejecución' } else { Fail 'Desactivada' }
   } }
@{ Id = 'sys.credguard'; Category = 'Sistema y actualizaciones'; Severity = 'Bajo'; Name = 'Credential Guard'
   Description = 'Aísla los hashes de contraseñas y tickets de Kerberos con virtualización para que herramientas como Mimikatz no puedan robarlos. Disponible en Enterprise/Education (y Pro en algunas versiones).'
   Remediation = 'Directivas > Editor completo: "Activar la seguridad basada en virtualización" con Credential Guard habilitado.'
   Check = {
       $dg = Get-AC 'DeviceGuard' { Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop }
       if (-not $dg) { return NA 'No disponible' }
       if (@($dg.SecurityServicesRunning) -contains 1) { Pass 'En ejecución' } else { Fail 'No activo' }
   } }
@{ Id = 'sys.driverblock'; Category = 'Sistema y actualizaciones'; Severity = 'Medio'; Name = 'Lista de bloqueo de controladores vulnerables'
   Description = 'Microsoft mantiene una lista de controladores legítimos pero vulnerables que los atacantes usan para desactivar antivirus ("Bring Your Own Vulnerable Driver"). Esta opción los bloquea.'
   Remediation = 'Seguridad de Windows > Seguridad del dispositivo > Aislamiento del núcleo > Lista de bloqueo de controladores vulnerables de Microsoft: activar.'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' 'VulnerableDriverBlocklistEnable') -eq 0) { Fail 'Desactivada' } else { Pass 'Activada' } } }
@{ Id = 'sys.restore'; Category = 'Sistema y actualizaciones'; Severity = 'Medio'; Name = 'Puntos de restauración recientes'; Fix = 'action:RestorePoint'
   Description = 'Un punto de restauración permite deshacer cambios del sistema (controladores, programas, configuraciones) si algo sale mal o tras una infección. No sustituye a una copia de seguridad de tus archivos.'
   Remediation = 'Sistema > Crear punto de restauración. Además, haz copias de tus archivos en un disco externo o en la nube (regla 3-2-1).'
   Check = {
       $rp = @(Get-ComputerRestorePoint -ErrorAction Stop)
       if (-not $rp.Count) { return Fail 'No hay puntos de restauración' 'Puede que Protección del sistema esté desactivada.' }
       $last = $rp | Sort-Object SequenceNumber -Descending | Select-Object -First 1
       $date = [Management.ManagementDateTimeConverter]::ToDateTime($last.CreationTime)
       $d = ((Get-Date) - $date).Days
       $v = "$($rp.Count) puntos; el último hace $d días"
       if ($d -le 30) { Pass $v } else { Fail $v }
   } }

# =====================================================================
#  ANTIVIRUS Y MICROSOFT DEFENDER
# =====================================================================
@{ Id = 'av.product'; Category = 'Antivirus y Defender'; Severity = 'Crítico'; Name = 'Antivirus activo y actualizado'
   Description = 'Un antivirus activo con firmas al día es la defensa básica contra malware conocido. Windows incluye Microsoft Defender, que es suficiente para la mayoría de usuarios.'
   Remediation = 'Abre Seguridad de Windows > Protección antivirus y contra amenazas y activa la protección en tiempo real, o revisa tu antivirus de terceros.'
   Check = {
       $av = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop)
       if (-not $av.Count) { return Fail 'Ningún antivirus registrado' }
       $ok = @(); $all = @()
       foreach ($a in $av) {
           $s = [int]$a.productState
           $on = (($s -shr 12) -band 0xF) -eq 1
           $upd = (($s -shr 4) -band 0xF) -eq 0
           $all += "$($a.displayName): $(if ($on) { 'activo' } else { 'inactivo' }), $(if ($upd) { 'actualizado' } else { 'DESACTUALIZADO' })"
           if ($on -and $upd) { $ok += $a.displayName }
       }
       if ($ok.Count) { Pass ($ok -join ', ') ($all -join "`n") } else { Fail 'Ningún antivirus activo y actualizado' ($all -join "`n") }
   } }
@{ Id = 'av.rtp'; Category = 'Antivirus y Defender'; Severity = 'Crítico'; Name = 'Defender: protección en tiempo real'
   Description = 'Analiza cada archivo en el momento en que se abre, descarga o ejecuta. Sin ella, Defender solo detecta amenazas en análisis manuales, cuando ya es tarde.'
   Remediation = 'Seguridad de Windows > Protección antivirus y contra amenazas > Administrar la configuración > Protección en tiempo real: activar.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $s = Get-MpS
       if ($s.RealTimeProtectionEnabled) { Pass 'Activada' } else { Fail 'DESACTIVADA' }
   } }
@{ Id = 'av.components'; Category = 'Antivirus y Defender'; Severity = 'Alto'; Name = 'Defender: supervisión de comportamiento y descargas'
   Description = 'La supervisión de comportamiento detecta programas que actúan como malware (cifrar archivos en masa, inyectarse en procesos) aunque sean desconocidos. La protección IOAV analiza lo descargado de Internet.'
   Remediation = 'Estas protecciones solo se desactivan con directivas o con herramientas de terceros: revisa la pestaña Directivas o restablece Defender.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $s = Get-MpS
       $off = @()
       if (-not $s.BehaviorMonitorEnabled) { $off += 'Supervisión de comportamiento' }
       if (-not $s.IoavProtectionEnabled) { $off += 'Análisis de descargas (IOAV)' }
       if (-not $s.OnAccessProtectionEnabled) { $off += 'Protección al acceder' }
       if ($off.Count) { Fail "Desactivado: $($off -join ', ')" } else { Pass 'Todo activado' }
   } }
@{ Id = 'av.signatures'; Category = 'Antivirus y Defender'; Severity = 'Alto'; Name = 'Defender: firmas actualizadas'; Fix = 'action:UpdateSignatures'
   Description = 'Las firmas permiten reconocer el malware conocido. Aparecen miles de variantes nuevas al día; con firmas de hace varios días la detección baja mucho.'
   Remediation = 'Seguridad de Windows > Protección antivirus > Actualizaciones de protección > Buscar actualizaciones.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $s = Get-MpS
       $v = "Versión $($s.AntivirusSignatureVersion), antigüedad $($s.AntivirusSignatureAge) día(s)"
       if ($s.AntivirusSignatureAge -le 2) { Pass $v } else { Fail $v }
   } }
@{ Id = 'av.tamper'; Category = 'Antivirus y Defender'; Severity = 'Alto'; Name = 'Defender: protección contra alteraciones'; Fix = 'action:TamperSettings'
   Description = 'Impide que un malware (o un script) desactive Defender cambiando su configuración. Es lo primero que intentan los ransomware.'
   Remediation = 'Seguridad de Windows > Protección antivirus > Administrar la configuración > Protección contra alteraciones: activar (solo se puede hacer a mano, a propósito).'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       if ((Get-MpS).IsTamperProtected) { Pass 'Activada' } else { Fail 'Desactivada' }
   } }
@{ Id = 'av.cloud'; Category = 'Antivirus y Defender'; Severity = 'Medio'; Name = 'Defender: protección en la nube'; Fix = 'harden.defendercloud'
   Description = 'Consulta en segundos la inteligencia de Microsoft sobre archivos sospechosos nunca vistos, bloqueando malware nuevo (de "día cero") que aún no tiene firma.'
   Remediation = 'Seguridad de Windows > Protección antivirus > Protección basada en la nube y Envío automático de muestras: activar.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $p = Get-MpP
       $lvl = @{ 0 = 'Predeterminado'; 2 = 'Alto'; 4 = 'Alto+'; 6 = 'Tolerancia cero' }[[int]$p.CloudBlockLevel]
       $v = "MAPS: $($p.MAPSReporting), nivel de bloqueo: $lvl"
       if ($p.MAPSReporting -ge 1) { Pass $v } else { Fail $v }
   } }
@{ Id = 'av.pua'; Category = 'Antivirus y Defender'; Severity = 'Medio'; Name = 'Defender: bloqueo de aplicaciones no deseadas (PUA)'; Fix = 'sec.pua'
   Description = 'Bloquea adware, barras de herramientas, mineros de criptomonedas y "ofertas" que se cuelan en instaladores gratuitos.'
   Remediation = 'Seguridad de Windows > Control de aplicaciones y navegador > Protección basada en reputación > Bloqueo de aplicaciones potencialmente no deseadas.'
   Check = { if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }; if ((Get-MpP).PUAProtection -eq 1) { Pass 'Activado' } else { Fail 'Desactivado' } } }
@{ Id = 'av.netprotect'; Category = 'Antivirus y Defender'; Severity = 'Medio'; Name = 'Defender: protección de red'; Fix = 'harden.netprotect'
   Description = 'Bloquea conexiones a dominios de phishing, malware y estafas desde cualquier programa, no solo desde Microsoft Edge.'
   Remediation = 'Aplica el ajuste de Blindaje "Protección de red de Defender".'
   Check = { if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }; if ((Get-MpP).EnableNetworkProtection -eq 1) { Pass 'Activada' } else { Fail 'Desactivada' } } }
@{ Id = 'av.asr'; Category = 'Antivirus y Defender'; Severity = 'Medio'; Name = 'Defender: reglas de reducción de superficie de ataque (ASR)'; Fix = 'sec.asr'
   Description = 'Las reglas ASR bloquean comportamientos típicos de ataques: macros de Office que lanzan programas, scripts ofuscados, robo de credenciales de LSASS, ejecutables desde el correo...'
   Remediation = 'Aplica "Reglas de reducción de superficie de ataque (ASR)" en la pestaña Seguridad.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $p = Get-MpP
       $ids = @($p.AttackSurfaceReductionRules_Ids); $act = @($p.AttackSurfaceReductionRules_Actions)
       $on = 0; for ($i = 0; $i -lt $ids.Count; $i++) { if ($act[$i] -eq 1) { $on++ } }
       if ($on -ge 5) { Pass "$on reglas en modo bloqueo" } else { Fail "$on reglas en modo bloqueo" }
   } }
@{ Id = 'av.cfa'; Category = 'Antivirus y Defender'; Severity = 'Bajo'; Name = 'Defender: acceso controlado a carpetas'; Fix = 'sec.cfa'
   Description = 'Protección anti-ransomware: solo las aplicaciones de confianza pueden modificar Documentos, Imágenes, Escritorio... Puede requerir permitir manualmente algún programa.'
   Remediation = 'Seguridad de Windows > Protección antivirus > Protección contra ransomware > Acceso controlado a carpetas.'
   Check = { if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }; if ((Get-MpP).EnableControlledFolderAccess -eq 1) { Pass 'Activado' } else { Fail 'Desactivado' } } }
@{ Id = 'av.exclusions'; Category = 'Antivirus y Defender'; Severity = 'Alto'; Name = 'Defender: exclusiones'
   Description = 'Las exclusiones hacen que Defender no analice ciertas carpetas, procesos o extensiones. El malware añade exclusiones para esconderse, y a veces quedan exclusiones olvidadas de programas antiguos.'
   Remediation = 'Revisa la lista en Seguridad de Windows > Protección antivirus > Administrar la configuración > Exclusiones y elimina las que no reconozcas.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $p = Get-MpP
       $ex = @(@($p.ExclusionPath) + @($p.ExclusionProcess) + @($p.ExclusionExtension) | Where-Object { $_ -and $_ -notlike 'N/A*' })
       if ($ex.Count) { Fail "$($ex.Count) exclusión(es)" ($ex -join "`n") } else { Pass 'Ninguna' }
   } }
@{ Id = 'av.threats'; Category = 'Antivirus y Defender'; Severity = 'Crítico'; Name = 'Amenazas detectadas sin resolver'; Fix = 'action:QuickScan'
   Description = 'Comprueba si Defender ha encontrado malware que no ha podido eliminar o que sigue activo. Cualquier amenaza sin resolver debe investigarse de inmediato.'
   Remediation = 'Seguridad de Windows > Protección antivirus > Historial de protección: revisa cada amenaza y elige Quitar/Poner en cuarentena. Ejecuta después un Análisis completo o un "Análisis sin conexión de Microsoft Defender".'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $det = @(Get-MpThreatDetection -ErrorAction SilentlyContinue)
       $bad = @($det | Where-Object { -not $_.ActionSuccess })
       $recent = @($det | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-30) })
       $names = @{}; foreach ($t in @(Get-MpThreat -ErrorAction SilentlyContinue)) { $names["$($t.ThreatID)"] = $t.ThreatName }
       $txt = ($recent | ForEach-Object { "{0:yyyy-MM-dd}  {1}  {2}" -f $_.InitialDetectionTime, $names["$($_.ThreatID)"], (@($_.Resources) -join ', ') }) -join "`n"
       if ($bad.Count) { Fail "$($bad.Count) amenaza(s) sin resolver" $txt }
       elseif ($recent.Count) { Pass "$($recent.Count) detección(es) en 30 días, todas resueltas" $txt }
       else { Pass 'Ninguna' }
   } }
@{ Id = 'av.scan'; Category = 'Antivirus y Defender'; Severity = 'Bajo'; Name = 'Defender: análisis reciente'; Fix = 'action:QuickScan'
   Description = 'Los análisis periódicos encuentran malware latente que no se ha ejecutado aún. Windows los programa automáticamente cuando el equipo está inactivo.'
   Remediation = 'Ejecuta un Análisis rápido (pestaña Seguridad) y deja el equipo encendido e inactivo de vez en cuando para el mantenimiento automático.'
   Check = {
       if (-not (Test-DefenderActive)) { return NA 'Defender no es el antivirus principal' }
       $a = (Get-MpS).QuickScanAge
       if ($a -le 7) { Pass "Hace $a día(s)" } else { Fail "Hace $a día(s)" }
   } }
@{ Id = 'av.smartscreen'; Category = 'Antivirus y Defender'; Severity = 'Medio'; Name = 'SmartScreen'; Fix = 'sec.smartscreen'
   Description = 'Avisa antes de ejecutar programas descargados poco conocidos y bloquea webs de phishing. Detiene una gran parte de las infecciones por descargas engañosas.'
   Remediation = 'Seguridad de Windows > Control de aplicaciones y navegador > Protección basada en reputación: activa todas las opciones.'
   Check = {
       $pol = Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen'
       $ex = Get-WXRV 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' 'SmartScreenEnabled'
       if ($pol -eq 0 -or "$ex" -eq 'Off') { Fail 'Desactivado' } else { Pass 'Activado' }
   } }
@{ Id = 'av.sandbox'; Category = 'Antivirus y Defender'; Severity = 'Bajo'; Name = 'Defender ejecutándose en sandbox'; Fix = 'harden.defsandbox'
   Description = 'El motor antivirus analiza archivos peligrosos por naturaleza. En sandbox, si un archivo explota un fallo del motor, el atacante queda encerrado y no controla el sistema.'
   Remediation = 'Aplica "Ejecutar Defender en sandbox" en la pestaña Blindaje y reinicia.'
   Check = { if ([Environment]::GetEnvironmentVariable('MP_FORCE_USE_SANDBOX', 'Machine') -eq '1') { Pass 'Activado' } else { Fail 'Desactivado' } } }

# =====================================================================
#  FIREWALL Y RED
# =====================================================================
@{ Id = 'net.firewall'; Category = 'Firewall y red'; Severity = 'Crítico'; Name = 'Firewall activo en todos los perfiles'; Fix = 'sec.firewall'
   Description = 'El firewall bloquea conexiones entrantes no solicitadas. Sin él, cualquier servicio que escuche en el equipo queda expuesto a la red (por ejemplo en una Wi-Fi pública).'
   Remediation = 'Seguridad de Windows > Firewall y protección de red: activa los tres perfiles (dominio, privado y público).'
   Check = {
       $fp = @(Get-NetFirewallProfile -ErrorAction Stop)
       $off = @($fp | Where-Object { "$($_.Enabled)" -ne 'True' } | ForEach-Object { $_.Name })
       if ($off.Count) { Fail "Desactivado en: $($off -join ', ')" } else { Pass 'Activado en todos' }
   } }
@{ Id = 'net.fwdefault'; Category = 'Firewall y red'; Severity = 'Alto'; Name = 'Firewall: bloquear entrantes por defecto'
   Description = 'La política correcta es "bloquear todo lo entrante salvo lo permitido". Si la acción predeterminada es Permitir, el firewall apenas protege.'
   Remediation = 'Firewall de Windows con seguridad avanzada (wf.msc) > Propiedades > en cada perfil: Conexiones entrantes = Bloquear.'
   Check = {
       $bad = @(Get-NetFirewallProfile | Where-Object { "$($_.DefaultInboundAction)" -eq 'Allow' } | ForEach-Object { $_.Name })
       if ($bad.Count) { Fail "Permitir por defecto en: $($bad -join ', ')" } else { Pass 'Bloquear (predeterminado)' }
   } }
@{ Id = 'net.profile'; Category = 'Firewall y red'; Severity = 'Bajo'; Name = 'Tipo de red actual'
   Description = 'En redes "Públicas" Windows aplica reglas más estrictas y oculta el equipo. Usa "Privada" solo en redes de confianza como la de tu casa.'
   Remediation = 'Configuración > Red e Internet > (tu conexión) > Tipo de perfil de red.'
   Check = {
       $p = @(Get-NetConnectionProfile -ErrorAction Stop)
       Info (($p | ForEach-Object { "$($_.Name): $($_.NetworkCategory)" }) -join '; ')
   } }
@{ Id = 'net.ports'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Servicios peligrosos escuchando en la red'
   Description = 'Busca servicios de administración remota o bases de datos abiertos a la red (Telnet, FTP, RDP, VNC, WinRM, SSH, SQL...). Son objetivos habituales de ataques de fuerza bruta y exploits.'
   Remediation = 'Desinstala o detén los servicios que no uses. Si los necesitas, restringe sus reglas de firewall a direcciones concretas y usa contraseñas fuertes.'
   Check = {
       $risky = @{ 21 = 'FTP'; 23 = 'Telnet'; 22 = 'SSH'; 3389 = 'Escritorio remoto'; 5900 = 'VNC'; 5985 = 'WinRM HTTP'; 5986 = 'WinRM HTTPS'
                   1433 = 'SQL Server'; 3306 = 'MySQL'; 5432 = 'PostgreSQL'; 6379 = 'Redis'; 27017 = 'MongoDB'; 9200 = 'Elasticsearch'; 11211 = 'Memcached' }
       $procs = @{}; Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }
       $l = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { $_.LocalAddress -in '0.0.0.0', '::' })
       $found = @($l | Where-Object { $risky.ContainsKey([int]$_.LocalPort) } | Sort-Object LocalPort -Unique | ForEach-Object { "$($_.LocalPort) $($risky[[int]$_.LocalPort]) ($($procs[[int]$_.OwningProcess]))" })
       $all = ($l | Sort-Object LocalPort -Unique | ForEach-Object { "TCP {0,-6} {1}" -f $_.LocalPort, $procs[[int]$_.OwningProcess] }) -join "`n"
       if ($found.Count) { Fail ($found -join ', ') ("Todos los puertos abiertos a la red:`n" + $all) } else { Pass "$(@($l | Sort-Object LocalPort -Unique).Count) puertos, ninguno de riesgo" ("Puertos abiertos a la red:`n" + $all) }
   } }
@{ Id = 'net.smb1'; Category = 'Firewall y red'; Severity = 'Alto'; Name = 'SMBv1 desactivado'; Fix = 'sec.smb1'
   Description = 'SMBv1 es un protocolo de compartición de archivos de 1983 sin cifrado ni protecciones modernas. Lo usaron WannaCry y NotPetya para propagarse por redes enteras.'
   Remediation = 'Aplica "Desactivar SMBv1" (pestaña Seguridad). Solo lo necesitan NAS o impresoras muy antiguas.'
   Check = {
       $s = Get-SmbServerConfiguration -ErrorAction Stop
       $client = (Get-WXServiceStartup 'mrxsmb10')
       $v = "Servidor: $(if ($s.EnableSMB1Protocol) { 'ACTIVADO' } else { 'desactivado' }), cliente: $(if ($client -and $client -ne 'Disabled') { 'ACTIVADO' } else { 'desactivado' })"
       if ($s.EnableSMB1Protocol -or ($client -and $client -ne 'Disabled')) { Fail $v } else { Pass $v }
   } }
@{ Id = 'net.smbsign'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Firma SMB obligatoria'; Fix = 'harden.smbsigning'
   Description = 'La firma SMB garantiza que el tráfico de archivos compartidos no ha sido manipulado y evita ataques de retransmisión (NTLM relay) en la red local.'
   Remediation = 'Aplica "Exigir firma SMB" en la pestaña Blindaje.'
   Check = {
       $s = (Get-SmbServerConfiguration).RequireSecuritySignature; $c = (Get-SmbClientConfiguration).RequireSecuritySignature
       $v = "Servidor: $s, cliente: $c"
       if ($s -and $c) { Pass $v } else { Fail $v }
   } }
@{ Id = 'net.guestsmb'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'SMB: inicios de sesión de invitado inseguros'; Fix = 'harden.insecureguest'
   Description = 'Permite conectarse a carpetas compartidas sin usuario ni contraseña. Un atacante en la red puede suplantar un servidor y hacer que tu equipo se conecte a él.'
   Remediation = 'Aplica "Bloquear inicios de sesión de invitado inseguros en SMB" (pestaña Blindaje).'
   Check = { if ((Get-SmbClientConfiguration).EnableInsecureGuestLogons) { Fail 'Permitidos' } else { Pass 'Bloqueados' } } }
@{ Id = 'net.llmnr'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'LLMNR desactivado'; Fix = 'sec.llmnr'
   Description = 'LLMNR resuelve nombres preguntando a toda la red local. Herramientas como Responder contestan haciéndose pasar por el equipo buscado y capturan el hash de tu contraseña.'
   Remediation = 'Aplica "Desactivar LLMNR" (pestaña Seguridad).'
   Check = { if ((Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast') -eq 0) { Pass 'Desactivado' } else { Fail 'Activado' } } }
@{ Id = 'net.netbios'; Category = 'Firewall y red'; Severity = 'Bajo'; Name = 'NetBIOS sobre TCP/IP'; Fix = 'sec.netbios'
   Description = 'Protocolo antiguo de nombres en red local, con el mismo problema de suplantación que LLMNR. Las redes modernas no lo necesitan.'
   Remediation = 'Aplica "Desactivar NetBIOS sobre TCP/IP" (pestaña Seguridad).'
   Check = {
       $v = @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces' | ForEach-Object { (Get-ItemProperty -LiteralPath $_.PSPath).NetbiosOptions })
       if ($v.Count -and -not @($v | Where-Object { $_ -ne 2 }).Count) { Pass 'Desactivado' } else { Fail 'Activado en algún adaptador' }
   } }
@{ Id = 'net.wpad'; Category = 'Firewall y red'; Severity = 'Bajo'; Name = 'Detección automática de proxy (WPAD)'; Fix = 'harden.wpad'
   Description = 'Windows busca automáticamente un proxy en la red. Un atacante en tu misma red puede anunciar uno falso y desviar tu tráfico web a través de él.'
   Remediation = 'Aplica "Desactivar detección automática de proxy" (pestaña Blindaje) si no estás en una empresa que use WPAD.'
   Check = { if ((Get-WXRV 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\WinHttp' 'DisableWpad') -eq 1) { Pass 'Desactivado' } else { Fail 'Activado' } } }
@{ Id = 'net.rdp'; Category = 'Firewall y red'; Severity = 'Alto'; Name = 'Escritorio remoto entrante'; Fix = 'sec.rdp'
   Description = 'Escritorio remoto (RDP) permite controlar el equipo por red. Es uno de los vectores de entrada favoritos del ransomware mediante fuerza bruta de contraseñas.'
   Remediation = 'Si no lo usas: Configuración > Sistema > Escritorio remoto: desactivado. Si lo usas, nunca lo expongas a Internet: usa una VPN.'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections') -eq 0) { Fail 'ACTIVADO' } else { Pass 'Desactivado' } } }
@{ Id = 'net.rdpnla'; Category = 'Firewall y red'; Severity = 'Alto'; Name = 'Escritorio remoto: autenticación a nivel de red (NLA)'; Fix = 'harden.rdpnla'
   Description = 'NLA exige identificarse antes de abrir la sesión remota, lo que protege contra vulnerabilidades graves del servicio RDP (como BlueKeep) y reduce la fuerza bruta.'
   Remediation = 'Aplica "Escritorio remoto: exigir NLA" (pestaña Blindaje).'
   Check = {
       if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections') -ne 0) { return Pass 'RDP desactivado' }
       if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication') -eq 1) { Pass 'NLA exigido' } else { Fail 'RDP activo SIN NLA' }
   } }
@{ Id = 'net.remoteassist'; Category = 'Firewall y red'; Severity = 'Bajo'; Name = 'Asistencia remota'; Fix = 'harden.remoteassist'
   Description = 'Permite que otra persona vea o controle tu equipo mediante una invitación. Lo explotan estafas de "soporte técnico" falso.'
   Remediation = 'Sistema > Propiedades del sistema > Acceso remoto: desmarca "Permitir conexiones de Asistencia remota".'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance' 'fAllowToGetHelp') -eq 1) { Fail 'Permitida' } else { Pass 'Desactivada' } } }
@{ Id = 'net.winrm'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Administración remota (WinRM)'; Fix = 'harden.winrm'
   Description = 'WinRM permite ejecutar comandos PowerShell en este equipo desde otro. Es muy útil en empresas y muy usado por atacantes para moverse lateralmente.'
   Remediation = 'Si no administras este equipo a distancia, deshabilita el servicio WinRM (pestaña Blindaje).'
   Check = { $s = Get-Service WinRM -ErrorAction SilentlyContinue; if ($s -and $s.Status -eq 'Running') { Fail 'En ejecución' } else { Pass 'Detenido' } } }
@{ Id = 'net.remotereg'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Registro remoto'; Fix = 'harden.remoteregistry'
   Description = 'Permite leer y modificar el registro de Windows de este equipo desde la red. Rara vez es necesario en un PC personal.'
   Remediation = 'Deshabilita el servicio "Registro remoto" (pestaña Blindaje).'
   Check = { $st = Get-WXServiceStartup 'RemoteRegistry'; $s = Get-Service RemoteRegistry -ErrorAction SilentlyContinue
             if ($st -eq 'Disabled') { Pass 'Deshabilitado' } elseif ($s.Status -eq 'Running') { Fail 'En ejecución' } else { Pass "Detenido ($st)" } } }
@{ Id = 'net.shares'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Carpetas compartidas'
   Description = 'Revisa qué carpetas compartes en la red y si alguna da acceso a "Todos". Una carpeta compartida con permisos amplios puede filtrar datos o propagar ransomware.'
   Remediation = 'Quita los recursos compartidos que no uses (Administración de equipos > Carpetas compartidas) y da permisos solo a usuarios concretos.'
   Check = {
       $everyone = ([Security.Principal.SecurityIdentifier]'S-1-1-0').Translate([Security.Principal.NTAccount]).Value
       $sh = @(Get-SmbShare -ErrorAction Stop | Where-Object { -not $_.Name.EndsWith('$') })
       if (-not $sh.Count) { return Pass 'Ninguna' }
       $open = @(); $lines = @()
       foreach ($s in $sh) {
           $acc = @(Get-SmbShareAccess -Name $s.Name -ErrorAction SilentlyContinue)
           $lines += "$($s.Name) -> $($s.Path)  [" + (($acc | ForEach-Object { "$($_.AccountName): $($_.AccessRight)" }) -join '; ') + ']'
           if ($acc | Where-Object { $_.AccountName -eq $everyone -and "$($_.AccessControlType)" -eq 'Allow' }) { $open += $s.Name }
       }
       if ($open.Count) { Fail "Compartidas con Todos: $($open -join ', ')" ($lines -join "`n") } else { Info "$($sh.Count) carpeta(s) compartida(s)" ($lines -join "`n") }
   } }
@{ Id = 'net.hosts'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Archivo hosts sin redirecciones'
   Description = 'El archivo hosts puede redirigir webs a otras direcciones. Algunos malware lo usan para llevarte a bancos falsos o bloquear las actualizaciones del antivirus. (Los bloqueadores de anuncios también lo usan de forma legítima.)'
   Remediation = 'Abre C:\Windows\System32\drivers\etc\hosts con el Bloc de notas como administrador y revisa las líneas. Las que apuntan a 0.0.0.0 suelen ser bloqueos de anuncios.'
   Check = {
       $f = "$env:SystemRoot\System32\drivers\etc\hosts"
       $l = @(Get-Content $f -ErrorAction Stop | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') -and $_ -notmatch '^(127\.0\.0\.1|::1)\s+localhost$' })
       $redirect = @($l | Where-Object { $_ -notmatch '^(0\.0\.0\.0|127\.0\.0\.1|::1?)\s' })
       if ($redirect.Count) { Fail "$($redirect.Count) redirección(es) a otras IP" (($redirect | Select-Object -First 30) -join "`n") }
       elseif ($l.Count) { Info "$($l.Count) bloqueo(s) (0.0.0.0/127.0.0.1)" (($l | Select-Object -First 15) -join "`n") }
       else { Pass 'Sin entradas' }
   } }
@{ Id = 'net.proxy'; Category = 'Firewall y red'; Severity = 'Medio'; Name = 'Proxy del sistema'
   Description = 'Un proxy configurado hace pasar tu tráfico web por otro servidor. Es normal en empresas, pero algunos adware y troyanos bancarios lo configuran para espiarte.'
   Remediation = 'Configuración > Red e Internet > Proxy. Si no reconoces la configuración, desactívala y analiza el equipo.'
   Check = {
       $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
       $en = Get-WXRV $k 'ProxyEnable'; $srv = Get-WXRV $k 'ProxyServer'; $pac = Get-WXRV $k 'AutoConfigURL'
       if ($en -eq 1 -or $pac) { Fail "Proxy: $srv $pac".Trim() } else { Pass 'Sin proxy' }
   } }
@{ Id = 'net.dns'; Category = 'Firewall y red'; Severity = 'Bajo'; Name = 'Servidores DNS'
   Description = 'Los DNS traducen nombres de webs a direcciones. Un DNS manipulado puede enviarte a sitios falsos. Proveedores como Quad9 o Cloudflare además bloquean dominios maliciosos.'
   Remediation = 'Pestaña Sistema > Red y DNS: elige Quad9 (antimalware) o Cloudflare si no reconoces los actuales.'
   Check = {
       $d = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.ServerAddresses } | ForEach-Object { "$($_.InterfaceAlias): $($_.ServerAddresses -join ', ')" })
       Info (($d | Select-Object -First 3) -join '; ') ($d -join "`n")
   } }
@{ Id = 'net.sourcerouting'; Category = 'Firewall y red'; Severity = 'Bajo'; Name = 'Enrutamiento de origen IP'; Fix = 'harden.sourcerouting'
   Description = 'Permite que un paquete indique por dónde debe viajar, lo que facilita la suplantación de direcciones. No tiene usos legítimos hoy en día.'
   Remediation = 'Aplica "Rechazar enrutamiento de origen" (pestaña Blindaje).'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' 'DisableIPSourceRouting') -eq 2) { Pass 'Rechazado' } else { Fail 'Permitido parcialmente (predeterminado)' } } }

# =====================================================================
#  CUENTAS Y CONTRASEÑAS
# =====================================================================
@{ Id = 'acc.uac'; Category = 'Cuentas y contraseñas'; Severity = 'Crítico'; Name = 'Control de cuentas de usuario (UAC)'; Fix = 'sec.uac'
   Description = 'UAC hace que los programas se ejecuten sin privilegios de administrador hasta que tú lo autorizas. Desactivarlo permite a cualquier malware tomar el control total sin preguntar.'
   Remediation = 'Panel de control > Cuentas de usuario > Cambiar configuración de Control de cuentas: al menos el nivel predeterminado (tercero desde abajo o superior).'
   Check = {
       $k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
       $lua = Get-WXRV $k 'EnableLUA'; $c = Get-WXRV $k 'ConsentPromptBehaviorAdmin'; $sd = Get-WXRV $k 'PromptOnSecureDesktop'
       if ($lua -eq 0) { return Fail 'DESACTIVADO' }
       if ($c -eq 0) { return Fail 'Eleva sin preguntar' }
       if ($sd -eq 0) { return Fail 'Activo, pero sin escritorio seguro (nivel bajo)' }
       Pass "Activo (comportamiento $c)"
   } }
@{ Id = 'acc.admins'; Category = 'Cuentas y contraseñas'; Severity = 'Medio'; Name = 'Número de administradores'
   Description = 'Cada cuenta de administrador es una llave maestra del equipo. Cuantas menos haya, menos posibilidades de que una contraseña débil comprometa todo.'
   Remediation = 'Configuración > Cuentas > Otros usuarios: cambia a "Usuario estándar" las cuentas que no necesiten administrar el equipo.'
   Check = {
       $m = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | Where-Object { $_.ObjectClass -eq 'Usuario' -or $_.ObjectClass -eq 'User' })
       $users = @(Get-LocalUser)
       $active = @($m | Where-Object { $n = ($_.Name -split '\\')[-1]; $u = $users | Where-Object { $_.Name -eq $n }; (-not $u) -or $u.Enabled })
       $v = "$($active.Count) administrador(es) activos"
       $d = ($active | ForEach-Object { $_.Name }) -join "`n"
       if ($active.Count -le 2) { Pass $v $d } else { Fail $v $d }
   } }
@{ Id = 'acc.daily'; Category = 'Cuentas y contraseñas'; Severity = 'Bajo'; Name = 'Uso diario con cuenta de administrador'
   Description = 'Usar a diario una cuenta estándar y otra de administrador solo para instalar o configurar reduce mucho el daño que puede hacer un malware o un descuido.'
   Remediation = 'Crea una cuenta de administrador separada y convierte tu cuenta habitual en estándar (opcional pero recomendable).'
   Check = {
       $id = [Security.Principal.WindowsIdentity]::GetCurrent()
       Info "Sesión actual: $($id.Name) (administrador)" 'WinX necesita administrador, así que esta comprobación solo es informativa.'
   } }
@{ Id = 'acc.builtinadmin'; Category = 'Cuentas y contraseñas'; Severity = 'Medio'; Name = 'Cuenta "Administrador" integrada'; Fix = 'harden.adminaccount'
   Description = 'Todos los Windows tienen una cuenta "Administrador" con el mismo identificador. Los atacantes la prueban primero porque saben que existe y no tiene UAC.'
   Remediation = 'Debe estar deshabilitada (lo está por defecto). Usa tu propia cuenta de administrador.'
   Check = { $a = Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' }; if ($a.Enabled) { Fail "Habilitada ($($a.Name))" } else { Pass 'Deshabilitada' } } }
@{ Id = 'acc.guest'; Category = 'Cuentas y contraseñas'; Severity = 'Alto'; Name = 'Cuenta Invitado'; Fix = 'sec.guest'
   Description = 'La cuenta Invitado permite usar el equipo y acceder a recursos de red sin contraseña.'
   Remediation = 'Debe estar deshabilitada.'
   Check = { $g = Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' }; if ($g.Enabled) { Fail 'Habilitada' } else { Pass 'Deshabilitada' } } }
@{ Id = 'acc.nopwd'; Category = 'Cuentas y contraseñas'; Severity = 'Alto'; Name = 'Cuentas sin contraseña obligatoria'
   Description = 'Una cuenta local activa sin contraseña permite entrar al equipo (o desde la red, si se cambian otras opciones) sin ninguna credencial.'
   Remediation = 'Asigna contraseña a esas cuentas (Ctrl+Alt+Supr > Cambiar contraseña, o "net user NOMBRE *" en una consola de administrador) o deshabilítalas.'
   Check = {
       $u = @(Get-LocalUser | Where-Object { $_.Enabled -and -not $_.PasswordRequired })
       if ($u.Count) { Fail ($u.Name -join ', ') } else { Pass 'Todas requieren contraseña' }
   } }
@{ Id = 'acc.blankpw'; Category = 'Cuentas y contraseñas'; Severity = 'Alto'; Name = 'Contraseñas en blanco solo en consola local'; Fix = 'harden.blankpw'
   Description = 'Impide que una cuenta con contraseña vacía se use desde la red o por Escritorio remoto.'
   Remediation = 'Aplica "Cuentas sin contraseña solo en consola local" (pestaña Blindaje).'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'LimitBlankPasswordUse') -eq 0) { Fail 'Desactivado' } else { Pass 'Activado' } } }
@{ Id = 'acc.autologon'; Category = 'Cuentas y contraseñas'; Severity = 'Crítico'; Name = 'Inicio de sesión automático'; Fix = 'action:RemoveAutologon'
   Description = 'Con el inicio de sesión automático cualquiera que encienda el equipo entra en tu cuenta. Si además la contraseña está en el registro (DefaultPassword), se guarda en texto claro y puede leerse.'
   Remediation = 'Ejecuta netplwiz y marca "Los usuarios deben escribir su nombre y contraseña", o usa la corrección automática.'
   Check = {
       $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
       $auto = "$(Get-WXRV $k 'AutoAdminLogon')"; $pw = (Get-WXRegValueInfo $k 'DefaultPassword').Exists
       if ($pw) { Fail 'Contraseña guardada en TEXTO CLARO en el registro' }
       elseif ($auto -eq '1') { Fail 'Activado' }
       else { Pass 'Desactivado' }
   } }
@{ Id = 'acc.lockout'; Category = 'Cuentas y contraseñas'; Severity = 'Medio'; Name = 'Bloqueo de cuenta tras intentos fallidos'; Fix = 'sec.lockout'
   Description = 'Bloquear la cuenta unos minutos tras varios intentos fallidos frena los ataques de fuerza bruta que prueban miles de contraseñas.'
   Remediation = 'Directivas > Directiva de seguridad local: Umbral de bloqueo entre 5 y 10 intentos, duración 15 minutos.'
   Check = {
       $sa = Get-SecPolSection 'System Access'
       if (-not $sa) { return NA 'No se pudo leer (requiere administrador)' }
       $n = [int]$sa['LockoutBadCount']
       if ($n -ge 1 -and $n -le 10) { Pass "Tras $n intentos" } elseif ($n -eq 0) { Fail 'Nunca se bloquea' } else { Fail "Tras $n intentos (demasiados)" }
   } }
@{ Id = 'acc.minlen'; Category = 'Cuentas y contraseñas'; Severity = 'Bajo'; Name = 'Longitud mínima de contraseña (cuentas locales)'
   Description = 'Obliga a que las contraseñas de las cuentas locales tengan una longitud mínima. No afecta a cuentas Microsoft ni al PIN de Windows Hello.'
   Remediation = 'Directivas > Directiva de seguridad local: Longitud mínima de la contraseña = 12 o más.'
   Check = {
       $sa = Get-SecPolSection 'System Access'
       if (-not $sa) { return NA 'No se pudo leer (requiere administrador)' }
       $n = [int]$sa['MinimumPasswordLength']
       if ($n -ge 8) { Pass "$n caracteres" } else { Fail "$n caracteres" }
   } }
@{ Id = 'acc.inactivity'; Category = 'Cuentas y contraseñas'; Severity = 'Bajo'; Name = 'Bloqueo automático por inactividad'; Fix = 'sec.inactivity'
   Description = 'Si te alejas del equipo sin bloquearlo (Win+L), cualquiera puede usar tu sesión. El bloqueo automático lo evita.'
   Remediation = 'Aplica "Bloquear sesión tras 15 min de inactividad" (pestaña Seguridad) o configura el protector de pantalla con contraseña.'
   Check = {
       $t = Get-WXRV 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'InactivityTimeoutSecs'
       $ss = Get-WXRV 'HKCU:\Control Panel\Desktop' 'ScreenSaverIsSecure'
       if ($t -gt 0 -and $t -le 900) { Pass "Tras $([int]($t/60)) min" } elseif ("$ss" -eq '1') { Pass 'Protector de pantalla con contraseña' } else { Fail 'No configurado' }
   } }

# =====================================================================
#  CREDENCIALES Y AUTENTICACIÓN
# =====================================================================
@{ Id = 'cred.wdigest'; Category = 'Credenciales'; Severity = 'Alto'; Name = 'WDigest (contraseñas en memoria)'; Fix = 'harden.wdigest'
   Description = 'Si WDigest está activo, Windows guarda tu contraseña en texto claro en la memoria del proceso LSASS, y herramientas como Mimikatz la leen directamente.'
   Remediation = 'Aplica "Desactivar WDigest" (pestaña Blindaje).'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential') -eq 1) { Fail 'ACTIVADO' } else { Pass 'Desactivado' } } }
@{ Id = 'cred.lsa'; Category = 'Credenciales'; Severity = 'Alto'; Name = 'Protección LSA (RunAsPPL)'; Fix = 'sec.lsa'
   Description = 'Convierte el proceso que guarda las credenciales (LSASS) en un proceso protegido: ni siquiera un programa con permisos de administrador puede leer su memoria.'
   Remediation = 'Seguridad de Windows > Seguridad del dispositivo > Aislamiento del núcleo > Protección de la autoridad de seguridad local, o aplica el ajuste de la pestaña Seguridad.'
   Check = {
       $v = Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'RunAsPPL'; $b = Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'RunAsPPLBoot'
       if ($v -ge 1 -or $b -ge 1) { Pass 'Activada' } else { Fail 'Desactivada' }
   } }
@{ Id = 'cred.lmhash'; Category = 'Credenciales'; Severity = 'Medio'; Name = 'No guardar hashes LAN Manager'; Fix = 'harden.lmhash'
   Description = 'El hash LM es un formato de 1987 que se rompe en segundos. Windows no debe guardarlo.'
   Remediation = 'Aplica "No almacenar hash LAN Manager" (pestaña Blindaje).'
   Check = { if ((Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'NoLMHash') -eq 0) { Fail 'Se guardan' } else { Pass 'No se guardan' } } }
@{ Id = 'cred.ntlm'; Category = 'Credenciales'; Severity = 'Medio'; Name = 'Nivel de autenticación NTLM'; Fix = 'harden.ntlmv2'
   Description = 'Las versiones antiguas LM y NTLMv1 se pueden descifrar fácilmente si alguien captura el tráfico. Lo seguro es usar solo NTLMv2 (nivel 5).'
   Remediation = 'Aplica "Solo NTLMv2" (pestaña Blindaje).'
   Check = {
       $l = Get-WXRV 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'LmCompatibilityLevel'
       if ($null -eq $l) { Info 'Predeterminado (3: envía solo NTLMv2)' 'Recomendado: 5 (rechazar también LM y NTLMv1 entrantes).' }
       elseif ($l -ge 5) { Pass "Nivel $l" } elseif ($l -ge 3) { Info "Nivel $l" 'Recomendado: 5.' } else { Fail "Nivel $l (permite LM/NTLMv1)" }
   } }
@{ Id = 'cred.anon'; Category = 'Credenciales'; Severity = 'Medio'; Name = 'Acceso anónimo restringido'; Fix = 'harden.anon'
   Description = 'Sin estas restricciones, alguien en la red puede listar sin autenticarse los usuarios y recursos compartidos del equipo, información útil para un ataque.'
   Remediation = 'Aplica "Bloquear enumeración anónima" (pestaña Blindaje).'
   Check = {
       $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
       if ((Get-WXRV $k 'RestrictAnonymousSAM') -eq 0 -or (Get-WXRV $k 'EveryoneIncludesAnonymous') -eq 1) { Fail 'Permitido' }
       elseif ((Get-WXRV $k 'RestrictAnonymous') -eq 1) { Pass 'Restringido' } else { Info 'Restricción básica (predeterminada)' 'Recomendado: activar también RestrictAnonymous.' }
   } }

# =====================================================================
#  SUPERFICIE DE ATAQUE Y PERSISTENCIA
# =====================================================================
@{ Id = 'atk.alwayselevated'; Category = 'Superficie de ataque'; Severity = 'Crítico'; Name = 'AlwaysInstallElevated'; Fix = 'action:AlwaysElevated'
   Description = 'Si está activo, cualquier usuario puede instalar un paquete .msi con permisos de SYSTEM: es una forma trivial y muy conocida de escalar privilegios.'
   Remediation = 'Elimina el valor AlwaysInstallElevated de HKLM y HKCU\Software\Policies\Microsoft\Windows\Installer (corrección automática disponible).'
   Check = {
       $m = Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer' 'AlwaysInstallElevated'; $u = Get-WXRV 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\Installer' 'AlwaysInstallElevated'
       if ($m -eq 1 -and $u -eq 1) { Fail 'ACTIVADO' } elseif ($m -eq 1 -or $u -eq 1) { Fail 'Activado parcialmente' } else { Pass 'Desactivado' }
   } }
@{ Id = 'atk.unquoted'; Category = 'Superficie de ataque'; Severity = 'Alto'; Name = 'Servicios con ruta sin comillas'; Fix = 'action:QuoteServicePaths'
   Description = 'Si la ruta de un servicio tiene espacios y no va entre comillas (C:\Program Files\Mi App\svc.exe), Windows puede ejecutar por error C:\Program.exe. Un atacante que pueda crear ese archivo obtiene privilegios de SYSTEM.'
   Remediation = 'Corrige la ruta del servicio (valor ImagePath del registro) poniéndola entre comillas. La corrección automática hace una copia del registro antes.'
   Check = {
       $bad = @(Get-Services | Where-Object {
           $p = "$($_.PathName)".Trim()
           $p -and -not $p.StartsWith('"') -and $p -notmatch '^[A-Za-z]:\\Windows\\' -and $p -match '^[A-Za-z]:\\[^"]*\s[^"]*\.exe'
       } | ForEach-Object { "$($_.Name): $($_.PathName)" })
       if ($bad.Count) { Fail "$($bad.Count) servicio(s)" ($bad -join "`n") } else { Pass 'Ninguno' }
   } }
@{ Id = 'atk.svcwritable'; Category = 'Superficie de ataque'; Severity = 'Alto'; Name = 'Servicios ejecutados desde carpetas de usuario'
   Description = 'Un servicio (que se ejecuta como SYSTEM) cuyo programa está en AppData, Temp, Descargas o Público puede ser sustituido por cualquier programa del usuario. Además es típico del malware persistente.'
   Remediation = 'Investiga cada servicio listado: si no reconoces el programa, analízalo con Defender o VirusTotal y deshabilita el servicio.'
   Check = {
       $bad = @(Get-Services | ForEach-Object { $e = Get-SvcExe $_.PathName; if ($e -and $e -match $Global:WXUserWritable) { "$($_.Name) ($($_.State)): $e" } })
       if ($bad.Count) { Fail "$($bad.Count) servicio(s)" ($bad -join "`n") } else { Pass 'Ninguno' }
   } }
@{ Id = 'atk.startup'; Category = 'Superficie de ataque'; Severity = 'Medio'; Name = 'Programas de inicio sospechosos'
   Description = 'Revisa lo que se ejecuta al iniciar sesión (claves Run del registro y carpeta Inicio). Se marcan como sospechosos los programas sin firma digital situados en carpetas temporales o de usuario, la técnica de persistencia más común del malware.'
   Remediation = 'Desactiva lo que no reconozcas en Administrador de tareas > Aplicaciones de arranque, o con Autoruns (pestaña Instalar). Analiza los archivos dudosos con Defender.'
   Check = {
       $entries = @()
       foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
                      'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce') {
           if (-not (Test-Path $k)) { continue }
           $p = Get-ItemProperty $k
           foreach ($n in $p.PSObject.Properties.Name | Where-Object { $_ -notlike 'PS*' }) { $entries += [pscustomobject]@{ Name = $n; Cmd = "$($p.$n)" } }
       }
       foreach ($d in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) {
           Get-ChildItem $d -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object { $entries += [pscustomobject]@{ Name = $_.Name; Cmd = $_.FullName } }
       }
       $sus = @(); $lines = @()
       foreach ($e in $entries) {
           $exe = Get-SvcExe $e.Cmd
           $sig = if ($exe -and (Test-Path -LiteralPath $exe)) { (Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction SilentlyContinue).Status } else { 'NoEncontrado' }
           $lines += "[$sig] $($e.Name): $($e.Cmd)"
           if ("$sig" -ne 'Valid' -and ($exe -match '\\Temp\\|\\AppData\\Local\\Temp|\\Users\\Public\\|\\Downloads\\|\\Descargas\\' -or $e.Cmd -match '(?i)(powershell|pwsh).*(-enc|-e\s|frombase64|downloadstring|iex)|mshta|wscript.*http|rundll32.*http')) { $sus += $e.Name }
       }
       if ($sus.Count) { Fail "Sospechosos: $($sus -join ', ')" ($lines -join "`n") }
       else { Info "$($entries.Count) programa(s) de inicio, ninguno sospechoso" ($lines -join "`n") }
   } }
@{ Id = 'atk.tasks'; Category = 'Superficie de ataque'; Severity = 'Medio'; Name = 'Tareas programadas sospechosas'
   Description = 'Las tareas programadas son otra vía de persistencia muy usada por el malware: ejecutan scripts ocultos o programas desde carpetas temporales cada cierto tiempo.'
   Remediation = 'Abre el Programador de tareas, localiza la tarea listada, revisa su acción y deshabilítala o elimínala si no la reconoces.'
   Check = {
       $sus = @()
       foreach ($t in @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' })) {
           foreach ($a in @($t.Actions)) {
               $cmd = "$($a.Execute) $($a.Arguments)"
               if ($cmd -match '\\Temp\\|\\AppData\\Local\\Temp|\\Users\\Public\\|\\Downloads\\|\\Descargas\\' -or
                   $cmd -match '(?i)(powershell|pwsh).*(-enc|-e\s|frombase64|downloadstring|iex|hidden)|mshta|wscript.*http|cscript.*http|rundll32.*http|certutil.*-urlcache|bitsadmin') {
                   $sus += "$($t.TaskPath)$($t.TaskName): $cmd"
               }
           }
       }
       if ($sus.Count) { Fail "$($sus.Count) tarea(s)" ($sus -join "`n") } else { Pass 'Ninguna' }
   } }
@{ Id = 'atk.psv2'; Category = 'Superficie de ataque'; Severity = 'Medio'; Name = 'PowerShell 2.0'; Fix = 'sec.psv2'
   Description = 'PowerShell 2.0 no tiene registro de scripts ni AMSI (la interfaz que permite al antivirus inspeccionar scripts). Los atacantes lo invocan con "powershell -version 2" para pasar inadvertidos.'
   Remediation = 'Aplica "Quitar PowerShell 2.0" (pestaña Seguridad).'
   Check = {
       $f = Get-WindowsOptionalFeature -Online -FeatureName 'MicrosoftWindowsPowerShellV2Root' -ErrorAction SilentlyContinue
       if (-not $f) { Pass 'No existe en esta versión de Windows' } elseif ($f.State -eq 'Enabled') { Fail 'Instalado' } else { Pass 'No instalado' }
   } }
@{ Id = 'atk.execpolicy'; Category = 'Superficie de ataque'; Severity = 'Bajo'; Name = 'Directiva de ejecución de PowerShell'; Fix = 'action:ExecPolicy'
   Description = 'Unrestricted o Bypass a nivel de equipo permite ejecutar cualquier script descargado sin aviso. RemoteSigned exige que los scripts de Internet estén firmados. (No es una barrera de seguridad completa, pero evita ejecuciones accidentales.)'
   Remediation = 'Ejecuta como administrador: Set-ExecutionPolicy RemoteSigned -Scope LocalMachine'
   Check = { $p = Get-ExecutionPolicy -Scope LocalMachine; if ("$p" -in 'Unrestricted', 'Bypass') { Fail "$p" } else { Pass "$p" } } }
@{ Id = 'atk.pslog'; Category = 'Superficie de ataque'; Severity = 'Bajo'; Name = 'Registro de scripts de PowerShell'; Fix = 'harden.pslogging'
   Description = 'Guarda en el Visor de eventos el código PowerShell ejecutado, aunque venga ofuscado. Es clave para descubrir qué hizo un ataque "sin archivos".'
   Remediation = 'Aplica "Registrar bloques de script y módulos de PowerShell" (pestaña Blindaje).'
   Check = { if ((Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' 'EnableScriptBlockLogging') -eq 1) { Pass 'Activado' } else { Fail 'Desactivado' } } }
@{ Id = 'atk.autorun'; Category = 'Superficie de ataque'; Severity = 'Medio'; Name = 'Ejecución automática (AutoRun) de unidades'; Fix = 'sec.autorun'
   Description = 'AutoRun ejecutaba programas automáticamente al insertar un USB o CD; así se propagaron gusanos como Conficker. Debe estar desactivado para todo tipo de unidades.'
   Remediation = 'Aplica "Desactivar AutoRun / Reproducción automática" (pestaña Seguridad).'
   Check = { if ((Get-WXRV 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun') -eq 255) { Pass 'Desactivado en todas las unidades' } else { Fail 'Activo en algunas unidades' } } }
@{ Id = 'atk.wsh'; Category = 'Superficie de ataque'; Severity = 'Bajo'; Name = 'Windows Script Host (.vbs, .js)'; Fix = 'sec.wsh'
   Description = 'Permite ejecutar archivos .vbs y .js con doble clic. Muchos adjuntos maliciosos de correo son scripts de este tipo. Pocos usuarios lo necesitan.'
   Remediation = 'Aplica "Desactivar Windows Script Host" (pestaña Seguridad) si no lo usas.'
   Check = { if ((Get-WXRV 'HKLM:\SOFTWARE\Microsoft\Windows Script Host\Settings' 'Enabled') -eq 0) { Pass 'Desactivado' } else { Fail 'Activado (predeterminado)' } } }
@{ Id = 'atk.macros'; Category = 'Superficie de ataque'; Severity = 'Medio'; Name = 'Macros de Office desde Internet'; Fix = 'harden.officemacros'
   Description = 'Las macros de documentos de Word/Excel recibidos por correo o descargados son una de las vías de infección más usadas. Office las bloquea por defecto desde 2022; comprueba que nadie lo ha cambiado.'
   Remediation = 'Aplica "Bloquear macros de Office descargadas de Internet" (pestaña Blindaje). Nunca habilites contenido en documentos que no esperabas.'
   Check = {
       if (-not (Test-Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun') -and -not (Test-Path 'HKLM:\SOFTWARE\Microsoft\Office\16.0')) { return NA 'Office no instalado' }
       $bad = @()
       foreach ($app in 'Word', 'Excel', 'PowerPoint') {
           foreach ($root in 'HKCU:\Software\Policies\Microsoft\Office\16.0', 'HKCU:\Software\Microsoft\Office\16.0') {
               if ((Get-WXRV "$root\$app\Security" 'blockcontentexecutionfrominternet') -eq 0) { $bad += "$app (bloqueo desactivado)" }
               if ((Get-WXRV "$root\$app\Security" 'VBAWarnings') -eq 1) { $bad += "$app (TODAS las macros habilitadas)" }
           }
       }
       if ($bad.Count) { Fail (($bad | Select-Object -Unique) -join ', ') } else { Pass 'Bloqueadas (predeterminado)' }
   } }
@{ Id = 'atk.tls'; Category = 'Superficie de ataque'; Severity = 'Bajo'; Name = 'Protocolos SSL/TLS antiguos'; Fix = 'harden.tls'
   Description = 'SSL 3.0, TLS 1.0 y 1.1 tienen debilidades conocidas. Las webs modernas usan TLS 1.2/1.3; desactivar los antiguos evita que una conexión se degrade a un protocolo inseguro.'
   Remediation = 'Aplica "Deshabilitar SSL 2.0/3.0 y TLS 1.0/1.1" (pestaña Blindaje, nivel Máximo).'
   Check = {
       $p = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols'
       $on = @(foreach ($pr in 'SSL 3.0', 'TLS 1.0', 'TLS 1.1') { if ((Get-WXRV "$p\$pr\Client" 'Enabled') -eq 1 -or (Get-WXRV "$p\$pr\Server" 'Enabled') -eq 1) { $pr } })
       $off = @(foreach ($pr in 'TLS 1.0', 'TLS 1.1') { if ((Get-WXRV "$p\$pr\Client" 'Enabled') -eq 0) { $pr } })
       if ($on.Count) { Fail "Forzados a activado: $($on -join ', ')" } elseif ($off.Count -eq 2) { Pass 'TLS 1.0/1.1 desactivados' } else { Info 'Valores predeterminados de Windows' 'Recomendado: desactivar TLS 1.0/1.1 si no usas dispositivos antiguos.' }
   } }
@{ Id = 'atk.dep'; Category = 'Superficie de ataque'; Severity = 'Alto'; Name = 'Prevención de ejecución de datos (DEP)'; Fix = 'harden.dep'
   Description = 'DEP impide ejecutar código desde zonas de memoria de datos, bloqueando una gran familia de exploits. Nunca debe estar en AlwaysOff.'
   Remediation = 'En una consola de administrador: bcdedit /set {current} nx OptIn (o AlwaysOn) y reinicia.'
   Check = {
       $m = [regex]::Match("$(& bcdedit.exe /enum '{current}' 2>$null)", 'nx\s+(\w+)')
       if (-not $m.Success) { return Info 'No se pudo leer' }
       $v = $m.Groups[1].Value
       if ($v -eq 'AlwaysOff') { Fail $v } else { Pass $v }
   } }
@{ Id = 'atk.recall'; Category = 'Superficie de ataque'; Severity = 'Medio'; Name = 'Windows Recall'; Fix = 'debloat.recall'
   Description = 'Recall guarda capturas de todo lo que haces en pantalla para poder buscarlo. Si alguien accede a tu cuenta o a tu equipo, tendría un historial visual completo (contraseñas visibles, chats, documentos).'
   Remediation = 'Si no lo usas, desactívalo (pestaña Debloat > Desactivar Recall).'
   Check = {
       if ((Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis') -eq 1) { return Pass 'Desactivado por directiva' }
       $f = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction SilentlyContinue
       if (-not $f) { NA 'No disponible en este equipo' } elseif ($f.State -eq 'Enabled') { Fail 'Disponible/activado' } else { Pass 'Desactivado' }
   } }

# =====================================================================
#  REGISTRO DE EVENTOS E INDICIOS DE ATAQUE
# =====================================================================
@{ Id = 'log.audit'; Category = 'Registros e indicios'; Severity = 'Medio'; Name = 'Auditoría de inicios de sesión'; Fix = 'harden.auditpol'
   Description = 'Sin auditoría, Windows no registra los inicios de sesión correctos ni fallidos, así que no podrás saber si alguien ha intentado entrar o ha entrado.'
   Remediation = 'Aplica "Auditoría de seguridad recomendada" (pestaña Blindaje) o configúrala en Directivas > Directiva de seguridad local > Auditoría avanzada.'
   Check = {
       $v = Get-AuditSetting '{0CCE9215-69AE-11D9-BED3-505054503030}'
       if ($null -eq $v) { return NA 'No se pudo leer (requiere administrador)' }
       switch ($v) { 3 { Pass 'Éxito y error' } 2 { Fail 'Solo errores' } 1 { Fail 'Solo éxitos' } default { Fail 'Sin auditoría' } }
   } }
@{ Id = 'log.process'; Category = 'Registros e indicios'; Severity = 'Bajo'; Name = 'Auditoría de creación de procesos'; Fix = 'harden.auditpol'
   Description = 'Registra cada programa que se ejecuta (evento 4688). Junto con la línea de comandos, permite reconstruir lo que hizo un atacante.'
   Remediation = 'Aplica "Auditoría de seguridad recomendada" e "Incluir línea de comandos" (pestaña Blindaje).'
   Check = {
       $v = Get-AuditSetting '{0CCE922B-69AE-11D9-BED3-505054503030}'
       if ($null -eq $v) { return NA 'No se pudo leer (requiere administrador)' }
       $cmd = (Get-WXRV 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit' 'ProcessCreationIncludeCmdLine_Enabled') -eq 1
       if ($v -band 1) { if ($cmd) { Pass 'Activada con línea de comandos' } else { Pass 'Activada (sin línea de comandos)' } } else { Fail 'Desactivada' }
   } }
@{ Id = 'log.size'; Category = 'Registros e indicios'; Severity = 'Bajo'; Name = 'Tamaño del registro de seguridad'; Fix = 'harden.eventlog'
   Description = 'Con el tamaño predeterminado (20 MB) los eventos de seguridad se sobrescriben en pocos días si la auditoría está activa, borrando las pruebas de un incidente.'
   Remediation = 'Aplica "Ampliar el registro de seguridad a 192 MB" (pestaña Blindaje).'
   Check = { $l = Get-WinEvent -ListLog Security -ErrorAction Stop; $mb = [math]::Round($l.MaximumSizeInBytes / 1MB); if ($mb -ge 100) { Pass "$mb MB" } else { Fail "$mb MB" } } }
@{ Id = 'log.cleared'; Category = 'Registros e indicios'; Severity = 'Alto'; Name = 'Registro de seguridad borrado recientemente'
   Description = 'Borrar el registro de seguridad (evento 1102) es algo que hacen los atacantes para eliminar sus huellas. Si no lo has hecho tú, es una señal de alarma.'
   Remediation = 'Si no reconoces el borrado, analiza el equipo a fondo (Análisis sin conexión de Defender), cambia tus contraseñas y revisa programas de inicio y tareas.'
   Check = {
       $e = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 1102; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 10 -ErrorAction SilentlyContinue)
       if ($e.Count) { Fail "$($e.Count) borrado(s) en 30 días" (($e | ForEach-Object { $_.TimeCreated.ToString('yyyy-MM-dd HH:mm') }) -join "`n") } else { Pass 'Ninguno en 30 días' }
   } }
@{ Id = 'log.failedlogons'; Category = 'Registros e indicios'; Severity = 'Medio'; Name = 'Intentos de inicio de sesión fallidos'
   Description = 'Muchos inicios de sesión fallidos (evento 4625) indican que alguien está probando contraseñas, localmente o por red (por ejemplo contra Escritorio remoto).'
   Remediation = 'Revisa en el Visor de eventos (Seguridad, evento 4625) la cuenta y la dirección de origen. Desactiva RDP si está expuesto y activa el bloqueo de cuenta.'
   Check = {
       $e = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 500 -ErrorAction SilentlyContinue)
       $src = ($e | ForEach-Object { $x = [xml]$_.ToXml(); $d = @{}; foreach ($n in $x.Event.EventData.Data) { $d[$n.Name] = $n.'#text' }; "$($d.TargetUserName) desde $($d.IpAddress)" } | Group-Object | Sort-Object Count -Descending | Select-Object -First 10 | ForEach-Object { "$($_.Count) x $($_.Name)" }) -join "`n"
       if ($e.Count -ge 20) { Fail "$($e.Count) en 7 días" $src } elseif ($e.Count) { Info "$($e.Count) en 7 días" $src } else { Pass 'Ninguno en 7 días' }
   } }
@{ Id = 'log.newusers'; Category = 'Registros e indicios'; Severity = 'Medio'; Name = 'Cuentas creadas o añadidas a Administradores'
   Description = 'Un atacante suele crear una cuenta nueva o añadir una existente al grupo Administradores para mantener el acceso (eventos 4720 y 4732).'
   Remediation = 'Si no reconoces alguna, deshabilítala en Configuración > Cuentas y cambia tus contraseñas.'
   Check = {
       $e = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4720, 4732; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 50 -ErrorAction SilentlyContinue)
       if (-not $e.Count) { return Pass 'Ninguna en 30 días' }
       Info "$($e.Count) evento(s) en 30 días" (($e | ForEach-Object { "{0:yyyy-MM-dd HH:mm}  {1}" -f $_.TimeCreated, ($_.Message -split "`n")[0] }) -join "`n")
   } }

# =====================================================================
#  PRIVACIDAD
# =====================================================================
@{ Id = 'priv.telemetry'; Category = 'Privacidad'; Severity = 'Bajo'; Name = 'Nivel de telemetría'; Fix = 'priv.telemetry'
   Description = 'Controla cuántos datos de diagnóstico envía Windows a Microsoft. El nivel "opcional" incluye información sobre webs visitadas y uso de aplicaciones.'
   Remediation = 'Aplica "Desactivar telemetría de Windows" (pestaña Privacidad).'
   Check = { $v = Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry'; if ($null -ne $v -and $v -le 1) { Pass "Nivel $v" } else { Fail $(if ($null -eq $v) { 'Predeterminado (opcional)' } else { "Nivel $v" }) } } }
@{ Id = 'priv.adid'; Category = 'Privacidad'; Severity = 'Bajo'; Name = 'ID de publicidad'; Fix = 'priv.adid'
   Description = 'Un identificador único que las aplicaciones usan para seguirte y mostrarte publicidad personalizada.'
   Remediation = 'Aplica "Desactivar ID de publicidad" (pestaña Privacidad).'
   Check = { if ((Get-WXRV 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled') -eq 0) { Pass 'Desactivado' } else { Fail 'Activado' } } }
@{ Id = 'priv.activity'; Category = 'Privacidad'; Severity = 'Bajo'; Name = 'Historial de actividad'; Fix = 'priv.activity'
   Description = 'Windows registra qué aplicaciones, documentos y webs usas y puede sincronizarlo con tu cuenta.'
   Remediation = 'Aplica "Desactivar historial de actividad" (pestaña Privacidad).'
   Check = { if ((Get-WXRV 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities') -eq 0) { Pass 'Desactivado' } else { Fail 'Activado' } } }
)
}

# ---------------------------------------------------------------------
#  Ejecutar la auditoría
# ---------------------------------------------------------------------
function Invoke-WXSecurityAudit {
    param([string[]]$Ids)   # sin Ids = auditoría completa; con Ids = repetir solo esas comprobaciones
    $Global:WXAuditCache = @{}
    $all = Get-WXAuditChecks
    if (-not $Ids) {
        # Auditoría completa: las comprobaciones son de solo lectura e independientes -> 3 hilos en paralelo
        $groups = New-Object System.Collections.ArrayList
        for ($g = 0; $g -lt 3; $g++) { [void]$groups.Add([string[]]@(for ($n = $g; $n -lt $all.Count; $n += 3) { $all[$n].Id })) }
        if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            Write-WXLog 'Sin permisos de administrador: algunas comprobaciones se marcarán como "No aplica".' 'WARN'
        }
        $r = Invoke-WXParallel -Items $groups.ToArray() -Throttle 3 -Action { param($ids) $Global:WXAuditInner = $true; Invoke-WXSecurityAudit -Ids $ids }
        return @($r.Keys | Sort-Object | ForEach-Object { $r[$_] } | Sort-Object Order)
    }
    $checks = if ($Ids) { @($all | Where-Object { $Ids -contains $_.Id }) } else { $all }
    $order = @{}; for ($n = 0; $n -lt $all.Count; $n++) { $order[$all[$n].Id] = $n + 1 }
    # Comprobaciones que solo dan un resultado fiable con permisos de administrador
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $adminOnly = @('sys.secureboot', 'sys.tpm', 'sys.bitlocker', 'sys.restore', 'atk.psv2', 'atk.recall', 'atk.dep', 'acc.lockout', 'acc.minlen',
                   'log.audit', 'log.process', 'log.size', 'log.cleared', 'log.failedlogons', 'log.newusers', 'av.exclusions')
    if (-not $isAdmin -and -not $Global:WXAuditInner) { Write-WXLog 'Sin permisos de administrador: algunas comprobaciones se marcarán como "No aplica".' 'WARN' }
    $cat = ''
    $i = 0
    foreach ($c in $checks) {
        $i++
        if ($c.Category -ne $cat) { $cat = $c.Category; Write-WXLog "Auditando: $cat ..." }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try {
            if (-not $isAdmin -and $adminOnly -contains $c.Id) { $r = NA 'Requiere ejecutar WinX como administrador' }
            else { $r = & $c.Check; if (-not $r) { $r = Info 'Sin datos' } }
        }
        catch { $r = [pscustomobject]@{ Status = 'Error'; Value = 'No se pudo comprobar'; Detail = $_.Exception.Message } }
        [pscustomobject]@{
            Id = $c.Id; Category = $c.Category; Name = $c.Name; Severity = $c.Severity
            Status = $r.Status; Value = "$($r.Value)"; Detail = "$($r.Detail)"
            Description = $c.Description; Remediation = $c.Remediation; Fix = "$($c.Fix)"; Order = $order[$c.Id]
            Ms = $sw.ElapsedMilliseconds
        }
    }
}

function Get-WXAuditScore($Results) {
    $eval = @($Results | Where-Object { $_.Status -in 'Pass', 'Fail' })
    $total = 0; $got = 0
    foreach ($r in $eval) { $w = $Global:WXSeverityWeight[$r.Severity]; $total += $w; if ($r.Status -eq 'Pass') { $got += $w } }
    $pct = if ($total) { [math]::Round(100 * $got / $total) } else { 0 }
    $crit = @($Results | Where-Object { $_.Status -eq 'Fail' -and $_.Severity -eq 'Crítico' }).Count
    $grade = if ($pct -ge 90) { 'A' } elseif ($pct -ge 80) { 'B' } elseif ($pct -ge 65) { 'C' } elseif ($pct -ge 50) { 'D' } else { 'F' }
    if ($crit -and $grade -in 'A', 'B') { $grade = 'C' }   # un fallo crítico impide nota alta
    [pscustomobject]@{ Percent = $pct; Grade = $grade; Critical = $crit }
}

# ---------------------------------------------------------------------
#  Correcciones automáticas que no son ajustes de WinX
#  (siempre con copia .reg previa cuando tocan el registro)
# ---------------------------------------------------------------------
function Invoke-WXAuditAction {
    param([Parameter(Mandatory)][string]$Name)
    switch ($Name) {
        'UpdateSignatures' { Update-MpSignature -ErrorAction Stop; Write-WXLog 'Firmas de Defender actualizadas.' 'OK' }
        'QuickScan'        { Write-WXLog 'Análisis rápido en curso (unos minutos)...'; Start-MpScan -ScanType QuickScan -ErrorAction Stop; Write-WXLog 'Análisis rápido terminado.' 'OK' }
        'RestorePoint'     { New-WXRestorePoint 'WinX - auditoría' | Out-Null }
        'UpgradeApps'      { Update-WXAllApps }
        'ExecPolicy'       { Set-ExecutionPolicy RemoteSigned -Scope LocalMachine -Force -ErrorAction Stop; Write-WXLog 'Directiva de ejecución: RemoteSigned.' 'OK' }
        'AlwaysElevated' {
            foreach ($h in 'HKEY_LOCAL_MACHINE', 'HKEY_CURRENT_USER') {
                $k = "$h\SOFTWARE\Policies\Microsoft\Windows\Installer"
                if (Test-Path "Registry::$k") {
                    $bak = Export-WXRegKey $k
                    Remove-ItemProperty -LiteralPath "Registry::$k" -Name 'AlwaysInstallElevated' -ErrorAction SilentlyContinue
                    Write-WXLog "AlwaysInstallElevated eliminado de $h (copia: $bak)" 'OK'
                }
            }
        }
        'RemoveAutologon' {
            $k = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
            $bak = Export-WXRegKey $k
            Set-ItemProperty -LiteralPath "Registry::$k" -Name 'AutoAdminLogon' -Value '0'
            Remove-ItemProperty -LiteralPath "Registry::$k" -Name 'DefaultPassword' -ErrorAction SilentlyContinue
            Write-WXLog "Inicio de sesión automático desactivado y contraseña guardada eliminada (copia: $bak)" 'OK'
        }
        'QuoteServicePaths' {
            foreach ($s in @(Get-CimInstance Win32_Service)) {
                $p = "$($s.PathName)".Trim()
                if (-not $p -or $p.StartsWith('"') -or $p -match '^[A-Za-z]:\Windows\' -or $p -notmatch '^[A-Za-z]:\[^"]*\s[^"]*\.exe') { continue }
                $m = [regex]::Match($p, '^(.+?\.exe)(.*)$', 'IgnoreCase')
                if (-not $m.Success) { continue }
                $new = '"' + $m.Groups[1].Value + '"' + $m.Groups[2].Value
                $key = "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$($s.Name)"
                $bak = Export-WXRegKey $key
                Set-ItemProperty -LiteralPath "Registry::$key" -Name 'ImagePath' -Value $new
                Write-WXLog "Servicio $($s.Name): $new  (copia: $bak)" 'OK'
            }
        }
        default { Write-WXLog "Acción desconocida: $Name" 'ERROR' }
    }
}

# ---------------------------------------------------------------------
#  Informe HTML autocontenido (se puede imprimir o guardar como PDF)
# ---------------------------------------------------------------------
function Export-WXAuditHtml {
    param([Parameter(Mandatory)]$Results, [Parameter(Mandatory)][string]$Path)
    $h = { param($s) [System.Net.WebUtility]::HtmlEncode("$s") }
    $score = Get-WXAuditScore $Results
    $os = Get-CimInstance Win32_OperatingSystem
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $count = { param($st, $sev) @($Results | Where-Object { $_.Status -eq $st -and (-not $sev -or $_.Severity -eq $sev) }).Count }
    $gradeColor = @{ A = '#16a34a'; B = '#65a30d'; C = '#ca8a04'; D = '#ea580c'; F = '#dc2626' }[$score.Grade]
    $badge = {
        param($r)
        switch ($r.Status) {
            'Pass'  { '<span class="b ok">✔ Correcto</span>' }
            'Fail'  { '<span class="b s-' + @{ 'Crítico' = 'crit'; 'Alto' = 'high'; 'Medio' = 'med'; 'Bajo' = 'low' }[$r.Severity] + '">✖ ' + $r.Severity + '</span>' }
            'Info'  { '<span class="b info">ℹ Info</span>' }
            'NA'    { '<span class="b na">– No aplica</span>' }
            default { '<span class="b na">! Error</span>' }
        }
    }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><title>Auditoría de seguridad - $(& $h $env:COMPUTERNAME)</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;margin:0;background:#f4f5f7;color:#1f2328}
.wrap{max-width:1100px;margin:0 auto;padding:28px}
header{display:flex;gap:28px;align-items:center;background:#fff;border-radius:12px;padding:24px;box-shadow:0 1px 3px #0002}
.grade{font-size:64px;font-weight:800;color:#fff;background:$gradeColor;border-radius:14px;width:110px;height:110px;display:flex;align-items:center;justify-content:center}
h1{margin:0 0 6px;font-size:24px} .muted{color:#6b7280;font-size:13px}
.bar{height:10px;background:#e5e7eb;border-radius:6px;margin:10px 0;width:420px}.bar div{height:100%;border-radius:6px;background:$gradeColor;width:$($score.Percent)%}
.counts span{display:inline-block;margin-right:12px;font-size:13px}
h2{margin:30px 0 10px;font-size:18px;border-bottom:2px solid #d1d5db;padding-bottom:6px}
.c{background:#fff;border-radius:10px;padding:14px 18px;margin:10px 0;box-shadow:0 1px 2px #0001;border-left:5px solid #d1d5db}
.c.Fail{border-left-color:#dc2626}.c.Pass{border-left-color:#16a34a}.c.Info{border-left-color:#2563eb}
.c h3{margin:0 0 6px;font-size:15px;display:flex;justify-content:space-between;gap:10px}
.v{font-weight:600;font-size:13px;margin:4px 0}
.d{font-size:13px;margin:6px 0;color:#374151}.r{font-size:13px;margin:6px 0;background:#eff6ff;border-radius:6px;padding:8px}
pre{background:#f3f4f6;border-radius:6px;padding:8px;font-size:12px;white-space:pre-wrap;max-height:240px;overflow:auto}
.b{font-size:12px;font-weight:700;border-radius:20px;padding:2px 10px;white-space:nowrap}
.ok{background:#dcfce7;color:#166534}.info{background:#dbeafe;color:#1e40af}.na{background:#e5e7eb;color:#4b5563}
.s-crit{background:#fee2e2;color:#991b1b}.s-high{background:#ffedd5;color:#9a3412}.s-med{background:#fef9c3;color:#854d0e}.s-low{background:#ede9fe;color:#5b21b6}
table{border-collapse:collapse;width:100%;background:#fff;border-radius:10px;overflow:hidden;font-size:13px}td,th{padding:7px 10px;border-bottom:1px solid #eee;text-align:left}
@media print{body{background:#fff}.c,header{box-shadow:none;border:1px solid #ddd}pre{max-height:none}}
</style></head><body><div class="wrap">
<header><div class="grade">$($score.Grade)</div><div>
<h1>Auditoría de seguridad de Windows</h1>
<div class="muted">Equipo: <b>$(& $h $env:COMPUTERNAME)</b> · $(& $h $os.Caption) $(& $h $cv.DisplayVersion) (compilación $($cv.CurrentBuildNumber).$($cv.UBR)) · $(Get-Date -Format 'dd/MM/yyyy HH:mm')</div>
<div class="bar"><div></div></div>
<div><b>Puntuación: $($score.Percent) / 100</b></div>
<div class="counts muted">
<span>✖ Críticos: $(& $count 'Fail' 'Crítico')</span><span>✖ Altos: $(& $count 'Fail' 'Alto')</span><span>✖ Medios: $(& $count 'Fail' 'Medio')</span>
<span>✖ Bajos: $(& $count 'Fail' 'Bajo')</span><span>✔ Correctos: $(& $count 'Pass')</span><span>ℹ Informativos: $(& $count 'Info')</span></div>
</div></header>
"@)
    $fails = @($Results | Where-Object { $_.Status -eq 'Fail' } | Sort-Object { $Global:WXSeverityWeight[$_.Severity] } -Descending)
    if ($fails.Count) {
        [void]$sb.Append('<h2>Resumen: problemas por orden de prioridad</h2><table><tr><th>Gravedad</th><th>Comprobación</th><th>Resultado</th></tr>')
        foreach ($r in $fails) { [void]$sb.Append("<tr><td>$(& $badge $r)</td><td>$(& $h $r.Name)</td><td>$(& $h $r.Value)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    foreach ($g in ($Results | Sort-Object Order | Group-Object Category)) {
        [void]$sb.Append("<h2>$(& $h $g.Name)</h2>")
        foreach ($r in $g.Group) {
            [void]$sb.Append("<div class=""c $($r.Status)""><h3><span>$(& $h $r.Name)</span>$(& $badge $r)</h3>")
            [void]$sb.Append("<div class=""v"">Resultado: $(& $h $r.Value)</div>")
            [void]$sb.Append("<div class=""d""><b>Qué es y por qué importa:</b> $(& $h $r.Description)</div>")
            if ($r.Detail) { [void]$sb.Append("<pre>$(& $h $r.Detail)</pre>") }
            if ($r.Status -eq 'Fail') { [void]$sb.Append("<div class=""r""><b>Cómo corregirlo:</b> $(& $h $r.Remediation)</div>") }
            [void]$sb.Append('</div>')
        }
    }
    [void]$sb.Append('<p class="muted">Informe generado por WinX. La auditoría es de solo lectura y no modifica el sistema.</p></div></body></html>')
    [IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding $true))
    $Path
}
