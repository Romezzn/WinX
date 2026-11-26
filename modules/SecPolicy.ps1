# =====================================================================
#  WinX - Directivas de seguridad local (equivalente a secpol.msc)
#  * Directivas de cuenta: contraseñas y bloqueo
#  * Asignación de derechos de usuario
#  * Opciones de seguridad
#  * Directiva de auditoría avanzada (auditpol)
#  Se aplica con secedit usando una base de datos temporal, de modo que
#  solo se tocan los valores modificados. Antes de cada cambio se exporta
#  una copia completa a %ProgramData%\WinX\backups.
# =====================================================================

$Global:WXSecSystemAccess = [ordered]@{
    MinimumPasswordLength        = @{ Section = 'Contraseñas'; Label = 'Longitud mínima de la contraseña'; Kind = 'Number'; Hint = '0-14 caracteres (recomendado 12-14)' }
    PasswordComplexity           = @{ Section = 'Contraseñas'; Label = 'La contraseña debe cumplir los requisitos de complejidad'; Kind = 'Bool'; Hint = '1 = Habilitada, 0 = Deshabilitada' }
    MaximumPasswordAge           = @{ Section = 'Contraseñas'; Label = 'Vigencia máxima de la contraseña (días)'; Kind = 'Number'; Hint = '0 = nunca caduca, 1-999' }
    MinimumPasswordAge           = @{ Section = 'Contraseñas'; Label = 'Vigencia mínima de la contraseña (días)'; Kind = 'Number'; Hint = '0-998' }
    PasswordHistorySize          = @{ Section = 'Contraseñas'; Label = 'Exigir historial de contraseñas'; Kind = 'Number'; Hint = '0-24 contraseñas recordadas' }
    ClearTextPassword            = @{ Section = 'Contraseñas'; Label = 'Almacenar contraseñas con cifrado reversible'; Kind = 'Bool'; Hint = '0 = Deshabilitada (seguro)' }
    LockoutBadCount              = @{ Section = 'Bloqueo de cuenta'; Label = 'Umbral de bloqueo (intentos fallidos)'; Kind = 'Number'; Hint = '0 = nunca bloquear, 1-999' }
    LockoutDuration              = @{ Section = 'Bloqueo de cuenta'; Label = 'Duración del bloqueo (minutos)'; Kind = 'Number'; Hint = '0 = hasta que un administrador desbloquee' }
    ResetLockoutCount            = @{ Section = 'Bloqueo de cuenta'; Label = 'Restablecer contador de bloqueo tras (minutos)'; Kind = 'Number'; Hint = 'Menor o igual que la duración' }
    EnableAdminAccount           = @{ Section = 'Cuentas'; Label = 'Estado de la cuenta Administrador integrada'; Kind = 'Bool'; Hint = '1 = Habilitada, 0 = Deshabilitada' }
    EnableGuestAccount           = @{ Section = 'Cuentas'; Label = 'Estado de la cuenta Invitado'; Kind = 'Bool'; Hint = '0 = Deshabilitada (seguro)' }
    NewAdministratorName         = @{ Section = 'Cuentas'; Label = 'Cambiar el nombre de la cuenta de administrador'; Kind = 'Text'; Hint = 'Nombre entre comillas, p. ej. "AdminLocal"' }
    NewGuestName                 = @{ Section = 'Cuentas'; Label = 'Cambiar el nombre de la cuenta de invitado'; Kind = 'Text'; Hint = 'Nombre entre comillas' }
    LSAAnonymousNameLookup       = @{ Section = 'Acceso de red'; Label = 'Permitir traducción SID/nombre anónima'; Kind = 'Bool'; Hint = '0 = Deshabilitada (seguro)' }
    ForceLogoffWhenHourExpire    = @{ Section = 'Seguridad de red'; Label = 'Forzar cierre de sesión cuando expire la hora de inicio'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    RequireLogonToChangePassword = @{ Section = 'Contraseñas'; Label = 'Requerir inicio de sesión para cambiar la contraseña'; Kind = 'Bool'; Hint = '1 = Habilitada' }
}

$Global:WXSecOptions = @(
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\LimitBlankPasswordUse'; Type = 4; Section = 'Cuentas'; Label = 'Limitar el uso de contraseñas en blanco solo al inicio de sesión en consola'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\DontDisplayLastUserName'; Type = 4; Section = 'Inicio de sesión interactivo'; Label = 'No mostrar el último usuario que inició sesión'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\DisableCAD'; Type = 4; Section = 'Inicio de sesión interactivo'; Label = 'No requerir Ctrl+Alt+Supr'; Kind = 'Bool'; Hint = '0 = se exige Ctrl+Alt+Supr (seguro)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\InactivityTimeoutSecs'; Type = 4; Section = 'Inicio de sesión interactivo'; Label = 'Límite de inactividad del equipo (segundos)'; Kind = 'Number'; Hint = '0 = sin límite, p. ej. 900' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\LegalNoticeCaption'; Type = 1; Section = 'Inicio de sesión interactivo'; Label = 'Título del mensaje para usuarios al iniciar sesión'; Kind = 'Text'; Hint = 'Texto' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\LegalNoticeText'; Type = 7; Section = 'Inicio de sesión interactivo'; Label = 'Texto del mensaje para usuarios al iniciar sesión'; Kind = 'Text'; Hint = 'Texto' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Winlogon\CachedLogonsCount'; Type = 1; Section = 'Inicio de sesión interactivo'; Label = 'Inicios de sesión previos en caché (sin controlador de dominio)'; Kind = 'Number'; Hint = '0-50 (recomendado 4 o menos)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\ShutdownWithoutLogon'; Type = 4; Section = 'Apagado'; Label = 'Permitir apagar el sistema sin iniciar sesión'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\NoLMHash'; Type = 4; Section = 'Seguridad de red'; Label = 'No almacenar el valor hash de LAN Manager'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\LmCompatibilityLevel'; Type = 4; Section = 'Seguridad de red'; Label = 'Nivel de autenticación de LAN Manager'; Kind = 'Enum'; Hint = '0-5 (5 = solo NTLMv2, rechazar LM y NTLM)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\MSV1_0\NTLMMinClientSec'; Type = 4; Section = 'Seguridad de red'; Label = 'Seguridad mínima de sesión NTLM (clientes)'; Kind = 'Number'; Hint = '537395200 = NTLMv2 + cifrado de 128 bits' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\MSV1_0\NTLMMinServerSec'; Type = 4; Section = 'Seguridad de red'; Label = 'Seguridad mínima de sesión NTLM (servidores)'; Kind = 'Number'; Hint = '537395200 = NTLMv2 + cifrado de 128 bits' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Services\LDAP\LDAPClientIntegrity'; Type = 4; Section = 'Seguridad de red'; Label = 'Requisitos de firma de cliente LDAP'; Kind = 'Enum'; Hint = '0 = ninguno, 1 = negociar, 2 = requerir' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\RestrictAnonymousSAM'; Type = 4; Section = 'Acceso de red'; Label = 'No permitir enumeración anónima de cuentas SAM'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\RestrictAnonymous'; Type = 4; Section = 'Acceso de red'; Label = 'No permitir enumeración anónima de cuentas y recursos compartidos SAM'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\EveryoneIncludesAnonymous'; Type = 4; Section = 'Acceso de red'; Label = 'Los permisos de Todos se aplican a usuarios anónimos'; Kind = 'Bool'; Hint = '0 = Deshabilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\DisableDomainCreds'; Type = 4; Section = 'Acceso de red'; Label = 'No almacenar contraseñas ni credenciales para autenticación de red'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\ForceGuest'; Type = 4; Section = 'Acceso de red'; Label = 'Modelo de seguridad y uso compartido para cuentas locales'; Kind = 'Enum'; Hint = '0 = Clásico, 1 = Solo invitado' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Services\LanManServer\Parameters\RestrictNullSessAccess'; Type = 4; Section = 'Acceso de red'; Label = 'Restringir acceso anónimo a canalizaciones y recursos compartidos'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Services\LanManServer\Parameters\RequireSecuritySignature'; Type = 4; Section = 'Servidor de red Microsoft'; Label = 'Firmar digitalmente las comunicaciones (siempre)'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Services\LanManServer\Parameters\EnableSecuritySignature'; Type = 4; Section = 'Servidor de red Microsoft'; Label = 'Firmar digitalmente las comunicaciones (si el cliente lo permite)'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Services\LanmanWorkstation\Parameters\RequireSecuritySignature'; Type = 4; Section = 'Cliente de redes de Microsoft'; Label = 'Firmar digitalmente las comunicaciones (siempre)'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Services\LanmanWorkstation\Parameters\EnablePlainTextPassword'; Type = 4; Section = 'Cliente de redes de Microsoft'; Label = 'Enviar contraseña sin cifrar a servidores SMB de terceros'; Kind = 'Bool'; Hint = '0 = Deshabilitada (seguro)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Lsa\SCENoApplyLegacyAuditPolicy'; Type = 4; Section = 'Auditoría'; Label = 'Forzar la configuración de subcategorías de auditoría'; Kind = 'Bool'; Hint = '1 = Habilitada (recomendado)' }
    @{ Key = 'MACHINE\System\CurrentControlSet\Control\Session Manager\ProtectionMode'; Type = 4; Section = 'Objetos de sistema'; Label = 'Reforzar permisos predeterminados de objetos internos del sistema'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableLUA'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Ejecutar todos los administradores en Modo de aprobación de administrador'; Kind = 'Bool'; Hint = '1 = Habilitada (NO desactivar)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\ConsentPromptBehaviorAdmin'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Comportamiento de la solicitud de elevación para administradores'; Kind = 'Enum'; Hint = '0 sin preguntar, 1 credenciales (seguro), 2 consentimiento (seguro), 5 consentimiento para no-Windows (predeterminado)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\ConsentPromptBehaviorUser'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Comportamiento de la solicitud de elevación para usuarios estándar'; Kind = 'Enum'; Hint = '0 denegar automáticamente, 1 credenciales en escritorio seguro, 3 credenciales' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\PromptOnSecureDesktop'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Cambiar al escritorio seguro cuando se pida elevación'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\FilterAdministratorToken'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Modo de aprobación para la cuenta Administrador integrada'; Kind = 'Bool'; Hint = '1 = Habilitada (seguro)' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableInstallerDetection'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Detectar instalaciones de aplicaciones y pedir elevación'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableSecureUIAPaths'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Elevar solo aplicaciones UIAccess instaladas en ubicaciones seguras'; Kind = 'Bool'; Hint = '1 = Habilitada' }
    @{ Key = 'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableVirtualization'; Type = 4; Section = 'Control de cuentas de usuario'; Label = 'Virtualizar errores de escritura de archivos y registro'; Kind = 'Bool'; Hint = '1 = Habilitada' }
)

$Global:WXPrivileges = [ordered]@{
    SeNetworkLogonRight                       = 'Tener acceso a este equipo desde la red'
    SeInteractiveLogonRight                   = 'Permitir el inicio de sesión local'
    SeRemoteInteractiveLogonRight             = 'Permitir inicio de sesión por Escritorio remoto'
    SeDenyNetworkLogonRight                   = 'Denegar el acceso a este equipo desde la red'
    SeDenyInteractiveLogonRight               = 'Denegar el inicio de sesión local'
    SeDenyRemoteInteractiveLogonRight         = 'Denegar inicio de sesión por Escritorio remoto'
    SeDenyBatchLogonRight                     = 'Denegar inicio de sesión como trabajo por lotes'
    SeDenyServiceLogonRight                   = 'Denegar inicio de sesión como servicio'
    SeBatchLogonRight                         = 'Iniciar sesión como proceso por lotes'
    SeServiceLogonRight                       = 'Iniciar sesión como servicio'
    SeShutdownPrivilege                       = 'Apagar el sistema'
    SeRemoteShutdownPrivilege                 = 'Forzar el apagado desde un sistema remoto'
    SeBackupPrivilege                         = 'Hacer copias de seguridad de archivos y directorios'
    SeRestorePrivilege                        = 'Restaurar archivos y directorios'
    SeTakeOwnershipPrivilege                  = 'Tomar posesión de archivos y otros objetos'
    SeDebugPrivilege                          = 'Depurar programas'
    SeLoadDriverPrivilege                     = 'Cargar y descargar controladores de dispositivo'
    SeSecurityPrivilege                       = 'Administrar registro de seguridad y auditoría'
    SeSystemEnvironmentPrivilege              = 'Modificar valores de entorno del firmware'
    SeSystemtimePrivilege                     = 'Cambiar la hora del sistema'
    SeTimeZonePrivilege                       = 'Cambiar la zona horaria'
    SeChangeNotifyPrivilege                   = 'Omitir la comprobación de recorrido'
    SeCreatePagefilePrivilege                 = 'Crear un archivo de paginación'
    SeCreateTokenPrivilege                    = 'Crear un objeto token'
    SeCreateGlobalPrivilege                   = 'Crear objetos globales'
    SeCreatePermanentPrivilege                = 'Crear objetos compartidos permanentes'
    SeCreateSymbolicLinkPrivilege             = 'Crear vínculos simbólicos'
    SeTcbPrivilege                            = 'Actuar como parte del sistema operativo'
    SeTrustedCredManAccessPrivilege           = 'Acceso al Administrador de credenciales como llamador de confianza'
    SeImpersonatePrivilege                    = 'Suplantar a un cliente tras la autenticación'
    SeDelegateSessionUserImpersonatePrivilege = 'Obtener token de suplantación de otro usuario de la misma sesión'
    SeAssignPrimaryTokenPrivilege             = 'Reemplazar un token de nivel de proceso'
    SeIncreaseQuotaPrivilege                  = 'Ajustar las cuotas de memoria de un proceso'
    SeIncreaseBasePriorityPrivilege           = 'Aumentar la prioridad de programación'
    SeIncreaseWorkingSetPrivilege             = 'Aumentar el espacio de trabajo de un proceso'
    SeLockMemoryPrivilege                     = 'Bloquear páginas en la memoria'
    SeManageVolumePrivilege                   = 'Realizar tareas de mantenimiento del volumen'
    SeProfileSingleProcessPrivilege           = 'Generar perfiles de un solo proceso'
    SeSystemProfilePrivilege                  = 'Generar perfiles del rendimiento del sistema'
    SeAuditPrivilege                          = 'Generar auditorías de seguridad'
    SeUndockPrivilege                         = 'Quitar el equipo de la estación de acoplamiento'
    SeRelabelPrivilege                        = 'Modificar la etiqueta de un objeto'
    SeMachineAccountPrivilege                 = 'Agregar estaciones de trabajo al dominio'
    SeEnableDelegationPrivilege               = 'Confiar en cuentas de equipo y usuario para delegación'
    SeSyncAgentPrivilege                      = 'Sincronizar datos del servicio de directorio'
}

# Valores endurecidos propuestos por "Proponer valores seguros" (Microsoft Security Baseline / CIS, adaptados a uso doméstico)
$Global:WXSecHardened = @{
    PasswordComplexity = '1'; ClearTextPassword = '0'; LockoutBadCount = '10'; LockoutDuration = '15'; ResetLockoutCount = '15'
    EnableGuestAccount = '0'; LSAAnonymousNameLookup = '0'; PasswordHistorySize = '24'
    'MACHINE\System\CurrentControlSet\Control\Lsa\LimitBlankPasswordUse' = '1'
    'MACHINE\System\CurrentControlSet\Control\Lsa\NoLMHash' = '1'
    'MACHINE\System\CurrentControlSet\Control\Lsa\LmCompatibilityLevel' = '5'
    'MACHINE\System\CurrentControlSet\Control\Lsa\MSV1_0\NTLMMinClientSec' = '537395200'
    'MACHINE\System\CurrentControlSet\Control\Lsa\MSV1_0\NTLMMinServerSec' = '537395200'
    'MACHINE\System\CurrentControlSet\Services\LDAP\LDAPClientIntegrity' = '1'
    'MACHINE\System\CurrentControlSet\Control\Lsa\RestrictAnonymousSAM' = '1'
    'MACHINE\System\CurrentControlSet\Control\Lsa\RestrictAnonymous' = '1'
    'MACHINE\System\CurrentControlSet\Control\Lsa\EveryoneIncludesAnonymous' = '0'
    'MACHINE\System\CurrentControlSet\Services\LanManServer\Parameters\RestrictNullSessAccess' = '1'
    'MACHINE\System\CurrentControlSet\Services\LanManServer\Parameters\RequireSecuritySignature' = '1'
    'MACHINE\System\CurrentControlSet\Services\LanManServer\Parameters\EnableSecuritySignature' = '1'
    'MACHINE\System\CurrentControlSet\Services\LanmanWorkstation\Parameters\RequireSecuritySignature' = '1'
    'MACHINE\System\CurrentControlSet\Services\LanmanWorkstation\Parameters\EnablePlainTextPassword' = '0'
    'MACHINE\System\CurrentControlSet\Control\Lsa\SCENoApplyLegacyAuditPolicy' = '1'
    'MACHINE\System\CurrentControlSet\Control\Session Manager\ProtectionMode' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableLUA' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\ConsentPromptBehaviorAdmin' = '2'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\PromptOnSecureDesktop' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\FilterAdministratorToken' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableInstallerDetection' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableSecureUIAPaths' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\EnableVirtualization' = '1'
    'MACHINE\Software\Microsoft\Windows\CurrentVersion\Policies\System\InactivityTimeoutSecs' = '900'
    SeDenyNetworkLogonRight = '*S-1-5-32-546'            # Invitados
    SeDenyRemoteInteractiveLogonRight = '*S-1-5-32-546'
    SeDebugPrivilege = '*S-1-5-32-544'                   # Solo Administradores
}

# Subcategorías de auditoría recomendadas (GUID independientes del idioma): Éxito, Error
$Global:WXAuditRecommended = @{
    '{0CCE923F-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Validación de credenciales
    '{0CCE9235-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Administración de cuentas de usuario
    '{0CCE9237-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Administración de grupos de seguridad
    '{0CCE922B-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Creación del proceso
    '{0CCE9215-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Inicio de sesión
    '{0CCE9216-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Cerrar sesión
    '{0CCE9217-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Bloqueo de cuenta
    '{0CCE921B-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Inicio de sesión especial
    '{0CCE922F-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Cambio de directiva de auditoría
    '{0CCE9230-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Cambio de directiva de autenticación
    '{0CCE9211-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Extensión del sistema de seguridad
    '{0CCE9212-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Integridad del sistema
    '{0CCE9210-69AE-11D9-BED3-505054503030}' = @($true, $false)   # Cambio de estado de seguridad
    '{0CCE9245-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Almacenamiento extraíble
    '{0CCE9228-69AE-11D9-BED3-505054503030}' = @($true, $true)    # Uso de privilegios confidenciales
}

# ---------------------------------------------------------------------
#  secedit
# ---------------------------------------------------------------------
function Export-WXSecPolicy {
    param([string]$Path)
    if (-not $Path) { $Path = Join-Path $env:TEMP ("winx_secpol_{0}.inf" -f [guid]::NewGuid()) }
    & secedit.exe /export /cfg $Path /areas SECURITYPOLICY USER_RIGHTS /quiet 2>&1 | Out-Null
    if (-not (Test-Path -LiteralPath $Path)) { throw 'secedit no pudo exportar la directiva de seguridad.' }
    $Path
}

function Read-WXInf([string]$Path) {
    $sections = @{}
    $cur = $null
    foreach ($line in Get-Content -LiteralPath $Path -Encoding Unicode) {
        if ($line -match '^\s*\[(.+)\]\s*$') { $cur = $Matches[1]; $sections[$cur] = [ordered]@{}; continue }
        if ($cur -and $line -match '^\s*([^=]+?)\s*=\s*(.*)$') { $sections[$cur][$Matches[1]] = $Matches[2].Trim() }
    }
    $sections
}

function ConvertFrom-WXSidList([string]$Raw) {
    if (-not $Raw) { return '' }
    (@($Raw -split ',' | ForEach-Object {
        $s = $_.Trim().TrimStart('*')
        if ($s -match '^S-1-') {
            try { ([Security.Principal.SecurityIdentifier]$s).Translate([Security.Principal.NTAccount]).Value } catch { $s }
        } else { $s }
    })) -join ', '
}

function ConvertTo-WXSidList([string]$Text) {
    if (-not $Text -or $Text.Trim() -in '(nadie)', '-', 'nadie') { return '' }
    (@($Text -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object {
        if ($_ -match '^\*?S-1-') { '*' + $_.TrimStart('*') }
        else {
            try { '*' + ([Security.Principal.NTAccount]$_).Translate([Security.Principal.SecurityIdentifier]).Value }
            catch { throw "No se encuentra la cuenta o grupo '$_'." }
        }
    })) -join ','
}

function Get-WXSecPolicyRows {
    $inf = Export-WXSecPolicy
    try { $s = Read-WXInf $inf } finally { Remove-Item -LiteralPath $inf -Force -ErrorAction SilentlyContinue }
    $rows = New-Object System.Collections.ArrayList
    $sa = $s['System Access']
    foreach ($k in $Global:WXSecSystemAccess.Keys) {
        $d = $Global:WXSecSystemAccess[$k]
        $raw = if ($sa -and $sa.Contains($k)) { $sa[$k] } else { $null }
        [void]$rows.Add([pscustomobject]@{ Section = $d.Section; Area = 'System Access'; Key = $k; Label = $d.Label; Raw = $raw
            Value = $(if ($null -eq $raw) { 'No definido' } else { $raw }); Kind = $d.Kind; Hint = $d.Hint; RegType = 0 })
    }
    $rv = $s['Registry Values']
    foreach ($o in $Global:WXSecOptions) {
        $raw = if ($rv -and $rv.Contains($o.Key)) { $rv[$o.Key] } else { $null }
        $val = if ($null -eq $raw) { 'No definido' } else { ($raw -split ',', 2)[1].Trim('"') }
        [void]$rows.Add([pscustomobject]@{ Section = "Opciones · $($o.Section)"; Area = 'Registry Values'; Key = $o.Key; Label = $o.Label; Raw = $raw
            Value = $val; Kind = $o.Kind; Hint = $o.Hint; RegType = $o.Type })
    }
    $pr = $s['Privilege Rights']
    foreach ($k in $Global:WXPrivileges.Keys) {
        $raw = if ($pr -and $pr.Contains($k)) { $pr[$k] } else { '' }
        [void]$rows.Add([pscustomobject]@{ Section = 'Derechos de usuario'; Area = 'Privilege Rights'; Key = $k; Label = $Global:WXPrivileges[$k]; Raw = $raw
            Value = $(if ($raw) { ConvertFrom-WXSidList $raw } else { '(nadie)' }); Kind = 'Accounts'; Hint = 'Cuentas o grupos separados por comas, o (nadie)'; RegType = 0 })
    }
    $rows.ToArray()
}

function Set-WXSecPolicy {
    # $Changes: @( @{ Area; Key; Kind; RegType; NewValue } )
    param([Parameter(Mandatory)]$Changes)
    $backup = Join-Path $Global:WXBackupDir ('secpol_{0:yyyyMMdd_HHmmss}.inf' -f (Get-Date))
    Export-WXSecPolicy $backup | Out-Null
    Write-WXLog "Copia de la directiva de seguridad: $backup"

    $sa = New-Object System.Collections.ArrayList; $rv = New-Object System.Collections.ArrayList; $pr = New-Object System.Collections.ArrayList
    foreach ($c in $Changes) {
        $v = "$($c.NewValue)".Trim()
        switch ($c.Area) {
            'System Access' {
                if ($c.Kind -eq 'Text') { if ($v -notmatch '^".*"$') { $v = '"' + $v + '"' } }
                elseif ($v -notmatch '^-?\d+$') { throw "'$($c.Key)' necesita un número." }
                [void]$sa.Add("$($c.Key) = $v")
            }
            'Registry Values' {
                if ($c.RegType -eq 4 -and $v -notmatch '^\d+$') { throw "'$($c.Key)' necesita un número." }
                if ($c.RegType -eq 1) { $v = '"' + $v.Trim('"') + '"' }
                [void]$rv.Add("$($c.Key)=$($c.RegType),$v")
            }
            'Privilege Rights' { [void]$pr.Add("$($c.Key) = $(ConvertTo-WXSidList $v)") }
        }
    }
    $lines = @('[Unicode]', 'Unicode=yes', '[Version]', 'signature="$CHICAGO$"', 'Revision=1')
    if ($sa.Count) { $lines += '[System Access]'; $lines += @($sa) }
    if ($rv.Count) { $lines += '[Registry Values]'; $lines += @($rv) }
    if ($pr.Count) { $lines += '[Privilege Rights]'; $lines += @($pr) }
    $inf = Join-Path $env:TEMP ("winx_apply_{0}.inf" -f [guid]::NewGuid())
    $db = Join-Path $env:TEMP ("winx_apply_{0}.sdb" -f [guid]::NewGuid())
    Set-Content -LiteralPath $inf -Value $lines -Encoding Unicode
    foreach ($l in (@($sa) + @($rv) + @($pr))) { Write-WXLog "   $l" }
    Invoke-WXNative secedit.exe @('/configure', '/db', $db, '/cfg', $inf, '/areas', 'SECURITYPOLICY', 'USER_RIGHTS', '/quiet') -Oem | Out-Null
    $code = $LASTEXITCODE
    Remove-Item -LiteralPath $inf, $db, ($db -replace '\.sdb$', '.jfm') -Force -ErrorAction SilentlyContinue
    if ($code -eq 0) { Write-WXLog "Directiva de seguridad aplicada ($($Changes.Count) cambios)." 'OK' }
    else { Write-WXLog "secedit terminó con código $code. Revisa %windir%\security\logs\scesrv.log" 'WARN' }
}

function Restore-WXSecPolicyBackup([string]$InfPath) {
    $db = Join-Path $env:TEMP ("winx_restore_{0}.sdb" -f [guid]::NewGuid())
    Invoke-WXNative secedit.exe @('/configure', '/db', $db, '/cfg', $InfPath, '/areas', 'SECURITYPOLICY', 'USER_RIGHTS', '/quiet') -Oem | Out-Null
    Remove-Item -LiteralPath $db -Force -ErrorAction SilentlyContinue
    Write-WXLog "Directiva de seguridad restaurada desde $InfPath" 'OK'
}

function Reset-WXSecPolicyDefaults {
    $base = Join-Path $env:SystemRoot 'inf\defltbase.inf'
    if (-not (Test-Path -LiteralPath $base)) { Write-WXLog "No existe $base en este sistema." 'ERROR'; return }
    $backup = Join-Path $Global:WXBackupDir ('secpol_{0:yyyyMMdd_HHmmss}_antes_de_restablecer.inf' -f (Get-Date))
    Export-WXSecPolicy $backup | Out-Null
    Write-WXLog "Copia previa: $backup"
    $db = Join-Path $env:TEMP 'winx_defltbase.sdb'
    Invoke-WXNative secedit.exe @('/configure', '/cfg', $base, '/db', $db, '/quiet') -Oem | Out-Null
    Remove-Item -LiteralPath $db -Force -ErrorAction SilentlyContinue
    Write-WXLog 'Directiva de seguridad restablecida a los valores predeterminados de Windows. Reinicia el equipo.' 'OK'
}

# ---------------------------------------------------------------------
#  Auditoría avanzada (auditpol)
# ---------------------------------------------------------------------
function Get-WXAuditPolicy {
    $tmp = Join-Path $env:TEMP ("winx_audit_{0}.csv" -f [guid]::NewGuid())
    & auditpol.exe /backup /file:$tmp 2>&1 | Out-Null
    if (-not (Test-Path -LiteralPath $tmp)) { throw 'auditpol no pudo leer la directiva de auditoría.' }
    try {
        $csv = Import-Csv -LiteralPath $tmp -Encoding Default
        @($csv | Where-Object { $_.'Subcategory GUID' -match '^\{[0-9A-Fa-f\-]{36}\}$' } | ForEach-Object {
            $v = [int]$_.'Setting Value'
            [pscustomobject]@{ Name = $_.Subcategory; Guid = $_.'Subcategory GUID'.ToUpper(); Success = [bool]($v -band 1); Failure = [bool]($v -band 2) }
        } | Sort-Object Name)
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

function Set-WXAuditPolicy {
    # $Items: @( @{ Guid; Name; Success; Failure } )
    param([Parameter(Mandatory)]$Items)
    $bak = Join-Path $Global:WXBackupDir ('auditpol_{0:yyyyMMdd_HHmmss}.csv' -f (Get-Date))
    & auditpol.exe /backup /file:$bak 2>&1 | Out-Null
    Write-WXLog "Copia de la auditoría: $bak"
    foreach ($i in $Items) {
        $s = if ($i.Success) { 'enable' } else { 'disable' }
        $f = if ($i.Failure) { 'enable' } else { 'disable' }
        & auditpol.exe /set "/subcategory:$($i.Guid)" "/success:$s" "/failure:$f" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { Write-WXLog "Auditoría '$($i.Name)': éxito=$s, error=$f" } else { Write-WXLog "No se pudo configurar '$($i.Name)'" 'ERROR' }
    }
    # Que las subcategorías prevalezcan sobre la auditoría heredada
    Set-WXRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'SCENoApplyLegacyAuditPolicy' 1 'DWord'
}

function Restore-WXAuditBackup([string]$CsvPath) {
    & auditpol.exe /restore /file:$CsvPath 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-WXLog "Auditoría restaurada desde $CsvPath" 'OK' } else { Write-WXLog 'auditpol no pudo restaurar la copia.' 'ERROR' }
}
