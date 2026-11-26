# =====================================================================
#  WinX - Catálogo de ajustes (tweaks)
#
#  Cada ajuste es una tabla hash con estos campos:
#    Id           Identificador único (no cambiar una vez publicado: se usa en state.json)
#    Category     Pestaña donde aparece: Debloat | Privacidad | Seguridad | Directivas | Ajustes
#    Group        Recuadro dentro de la pestaña
#    Name         Texto de la casilla
#    Description  Ayuda emergente
#    Recommended  $true si entra en el botón "Recomendados"
#    Warning      (opcional) Se pide confirmación antes de aplicarlo
#    Reboot       (opcional) Requiere reiniciar
#    Registry     (opcional) @( @{ Path; Name; Value; Type; Undo } )  -> si no hay Undo se borra el valor
#    Services     (opcional) @( @{ Name; Startup; Undo } )  Startup: Automatic | AutomaticDelayedStart | Manual | Disabled
#    Tasks        (opcional) @( '\Ruta\De\La\Tarea' )  -> se deshabilitan / rehabilitan
#    Script       (opcional) bloque que se ejecuta al aplicar
#    UndoScript   (opcional) bloque que se ejecuta al deshacer
#    Test         (opcional) bloque que devuelve $true si el ajuste ya está aplicado
#
#  Al aplicar, WinX guarda los valores originales en %ProgramData%\WinX\state.json
#  y al deshacer restaura exactamente esos valores.
# =====================================================================

$Global:WXAsrRules = @(
    '56a863a9-875e-4185-98a7-b882c64b5ce5' # Controladores firmados vulnerables
    '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2' # Robo de credenciales de LSASS
    'be9ba2d9-53ea-4cdc-84e5-9b1eeee46550' # Ejecutables desde correo/webmail
    'd4f940ab-401b-4efc-aadc-ad5f3c50688a' # Office creando procesos hijo
    '3b576869-a4ec-4529-8536-b80a7769e899' # Office creando contenido ejecutable
    '75668c1f-73b5-4cf0-bb93-3ecf5cb7cc84' # Office inyectando código
    'd3e037e1-3eb8-44c8-a917-57927947596d' # JS/VBS lanzando ejecutables descargados
    '5beb7efe-fd9a-4556-801d-275e5ffc04cc' # Scripts ofuscados
    '92e97fa1-2edf-4476-bdd6-9dd0b4dddc7b' # Llamadas Win32 desde macros
    'e6db77e5-3df2-4cf1-b95a-636979351e5b' # Persistencia por WMI
    'b2b3f03d-6a65-4f7b-a9c7-1c7ef74a9ba4' # Procesos sin firmar desde USB
    '7674ba52-37eb-4a4f-a9a1-f0f9a1619a2c' # Adobe Reader creando procesos hijo
)

$Global:WXMpPrefCache = $null
function Global:Get-WXMpPref {
    if (-not $Global:WXMpPrefCache) { $Global:WXMpPrefCache = Get-MpPreference -ErrorAction Stop }
    $Global:WXMpPrefCache
}

# Niveles de blindaje para ajustes de otras pestañas (1 = Básico, 2 = Recomendado, 3 = Máximo).
# Los ajustes de la categoría 'Blindaje' llevan su propio campo Level.
$Global:WXHardeningLevels = @{
    'sec.firewall' = 1; 'sec.smb1' = 1; 'sec.uac' = 1; 'sec.guest' = 1; 'sec.smartscreen' = 1; 'sec.pua' = 1
    'sec.autorun' = 1; 'sec.llmnr' = 1; 'sec.psv2' = 1
    'sec.lockout' = 2; 'sec.lsa' = 2; 'sec.asr' = 2; 'sec.rdp' = 2; 'sec.netbios' = 2; 'sec.inactivity' = 2
    'sec.cfa' = 3; 'sec.hvci' = 3; 'sec.wsh' = 3; 'sec.uacmax' = 3
    'priv.telemetry' = 2; 'priv.errorreporting' = 3
}

function Global:Get-WXAuditSetting([string]$Guid) {
    # Valor 0-3 (bit 1 = éxito, bit 2 = error) de una subcategoría de auditoría
    $tmp = Join-Path $env:TEMP ("winx_at_{0}.csv" -f [guid]::NewGuid())
    & auditpol.exe /backup /file:$tmp 2>&1 | Out-Null
    try {
        $row = Import-Csv -LiteralPath $tmp | Where-Object { $_.'Subcategory GUID' -eq $Guid } | Select-Object -First 1
        if ($row) { [int]$row.'Setting Value' } else { 0 }
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

@(
# ---------------------------------------------------------------------
#  PRIVACIDAD
# ---------------------------------------------------------------------
@{
    Id = 'priv.telemetry'; Category = 'Privacidad'; Group = 'Telemetría'; Recommended = $true
    Name = 'Desactivar telemetría de Windows'
    Description = 'Fija el nivel de datos de diagnóstico al mínimo, desactiva los servicios DiagTrack y dmwappushservice y las tareas de recopilación (CEIP, Compatibility Appraiser...).'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowTelemetry'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection'; Name = 'AllowTelemetry'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DoNotShowFeedbackNotifications'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DisableOneSettingsDownloads'; Value = 1; Type = 'DWord' }
    )
    Services = @(
        @{ Name = 'DiagTrack'; Startup = 'Disabled'; Undo = 'Automatic' }
        @{ Name = 'dmwappushservice'; Startup = 'Disabled'; Undo = 'Manual' }
    )
    Tasks = @(
        '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser'
        '\Microsoft\Windows\Application Experience\ProgramDataUpdater'
        '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator'
        '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip'
        '\Microsoft\Windows\Autochk\Proxy'
        '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector'
    )
}
@{
    Id = 'priv.errorreporting'; Category = 'Privacidad'; Group = 'Telemetría'; Recommended = $true
    Name = 'Desactivar Informe de errores de Windows'
    Description = 'Evita que se envíen volcados de errores a Microsoft.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'; Name = 'Disabled'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting'; Name = 'Disabled'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'priv.feedback'; Category = 'Privacidad'; Group = 'Telemetría'; Recommended = $true
    Name = 'No pedir comentarios (Feedback)'
    Description = 'Windows deja de mostrar encuestas de opinión.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Siuf\Rules'; Name = 'NumberOfSIUFInPeriod'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Siuf\Rules'; Name = 'PeriodInNanoSeconds'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'priv.officetelemetry'; Category = 'Privacidad'; Group = 'Telemetría'; Recommended = $false
    Name = 'Desactivar telemetría de Microsoft Office'
    Description = 'Desactiva la telemetría de cliente de Office 2016/2019/2021/365.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Office\Common\ClientTelemetry'; Name = 'DisableTelemetry'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Office\16.0\Common\ClientTelemetry'; Name = 'DisableTelemetry'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Office\16.0\Common\ClientTelemetry'; Name = 'SendTelemetry'; Value = 3; Type = 'DWord' }
    )
}
@{
    Id = 'priv.pwshtelemetry'; Category = 'Privacidad'; Group = 'Telemetría'; Recommended = $true
    Name = 'Desactivar telemetría de PowerShell 7 y .NET CLI'
    Description = 'Define POWERSHELL_TELEMETRY_OPTOUT y DOTNET_CLI_TELEMETRY_OPTOUT a nivel de sistema.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'; Name = 'POWERSHELL_TELEMETRY_OPTOUT'; Value = '1'; Type = 'String' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'; Name = 'DOTNET_CLI_TELEMETRY_OPTOUT'; Value = '1'; Type = 'String' }
    )
}
@{
    Id = 'priv.adid'; Category = 'Privacidad'; Group = 'Publicidad y sugerencias'; Recommended = $true
    Name = 'Desactivar ID de publicidad'
    Description = 'Las apps dejan de usar un identificador de publicidad para mostrarte anuncios personalizados.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Name = 'Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo'; Name = 'DisabledByGroupPolicy'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'priv.suggestions'; Category = 'Privacidad'; Group = 'Publicidad y sugerencias'; Recommended = $true
    Name = 'Quitar anuncios y sugerencias (Inicio, Configuración, Explorador)'
    Description = 'Desactiva contenido sugerido, apps instaladas en silencio, recomendaciones en Inicio y notificaciones del proveedor de sincronización.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SilentInstalledAppsEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SystemPaneSuggestionsEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SoftLandingEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SubscribedContent-338388Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SubscribedContent-338389Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SubscribedContent-338393Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SubscribedContent-353694Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'SubscribedContent-353696Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Start_IrisRecommendations'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowSyncProviderNotifications'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; Name = 'ScoobeSystemSettingEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
    )
}
@{
    Id = 'priv.tailored'; Category = 'Privacidad'; Group = 'Publicidad y sugerencias'; Recommended = $true
    Name = 'Desactivar experiencias personalizadas'
    Description = 'Microsoft no usará tus datos de diagnóstico para ofrecerte consejos y anuncios.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableTailoredExperiencesWithDiagnosticData'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy'; Name = 'TailoredExperiencesWithDiagnosticDataEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
    )
}
@{
    Id = 'priv.bingsearch'; Category = 'Privacidad'; Group = 'Búsqueda'; Recommended = $true
    Name = 'Quitar Bing y resultados web de la búsqueda'
    Description = 'La búsqueda de Inicio solo buscará en el equipo.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'BingSearchEnabled'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'; Name = 'DisableSearchBoxSuggestions'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'ConnectedSearchUseWeb'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'priv.cortana'; Category = 'Privacidad'; Group = 'Búsqueda'; Recommended = $true
    Name = 'Desactivar Cortana'
    Description = 'Bloquea Cortana mediante directiva.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortana'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'priv.activity'; Category = 'Privacidad'; Group = 'Historial y ubicación'; Recommended = $true
    Name = 'Desactivar historial de actividad'
    Description = 'Windows deja de recopilar y subir el historial de actividad (apps, documentos, webs).'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'EnableActivityFeed'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'PublishUserActivities'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'UploadUserActivities'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'priv.location'; Category = 'Privacidad'; Group = 'Historial y ubicación'; Recommended = $false
    Name = 'Desactivar servicios de ubicación'
    Description = 'Ninguna app podrá acceder a la ubicación. Afecta a Mapas, El Tiempo, Buscar mi dispositivo y zona horaria automática.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location'; Name = 'Value'; Value = 'Deny'; Type = 'String'; Undo = 'Allow' }
    )
}
@{
    Id = 'priv.inking'; Category = 'Privacidad'; Group = 'Historial y ubicación'; Recommended = $true
    Name = 'No recopilar escritura a mano ni tecleo'
    Description = 'Desactiva la personalización de entrada (diccionario de usuario enviado a Microsoft).'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\InputPersonalization'; Name = 'RestrictImplicitInkCollection'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\InputPersonalization'; Name = 'RestrictImplicitTextCollection'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\InputPersonalization\TrainedDataStore'; Name = 'HarvestContacts'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Personalization\Settings'; Name = 'AcceptedPrivacyPolicy'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'priv.bgapps'; Category = 'Privacidad'; Group = 'Historial y ubicación'; Recommended = $false
    Name = 'Impedir apps de la Tienda en segundo plano'
    Description = 'Las apps UWP no se ejecutarán en segundo plano (ahorra recursos; algunas notificaciones pueden retrasarse).'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'; Name = 'LetAppsRunInBackground'; Value = 2; Type = 'DWord' }
    )
}
@{
    Id = 'priv.edge'; Category = 'Privacidad'; Group = 'Microsoft Edge'; Recommended = $true
    Name = 'Reducir telemetría y extras de Edge'
    Description = 'Desactiva informes de personalización, recomendaciones, asistente de compras, barra lateral, Startup Boost y la experiencia de primer inicio.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'PersonalizationReportingEnabled'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'ShowRecommendationsEnabled'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'HideFirstRunExperience'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'UserFeedbackAllowed'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'EdgeShoppingAssistantEnabled'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'StartupBoostEnabled'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'HubsSidebarEnabled'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'DiagnosticData'; Value = 0; Type = 'DWord' }
    )
}

# ---------------------------------------------------------------------
#  DEBLOAT
# ---------------------------------------------------------------------
@{
    Id = 'debloat.consumer'; Category = 'Debloat'; Group = 'Componentes de Windows'; Recommended = $true
    Name = 'Bloquear instalación automática de apps patrocinadas'
    Description = 'Desactiva las "Experiencias del consumidor" (Candy Crush, TikTok... que aparecen solas en Inicio).'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableWindowsConsumerFeatures'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableConsumerAccountStateContent'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'debloat.widgets'; Category = 'Debloat'; Group = 'Componentes de Windows'; Recommended = $true
    Name = 'Desactivar Widgets / Noticias e intereses'
    Description = 'Quita el panel de Widgets y su botón de la barra de tareas.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; Name = 'AllowNewsAndInterests'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds'; Name = 'EnableFeeds'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'debloat.copilot'; Category = 'Debloat'; Group = 'IA de Windows'; Recommended = $true
    Name = 'Desactivar Copilot'
    Description = 'Desactiva Windows Copilot por directiva, oculta el botón y desinstala la app Copilot.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; Name = 'TurnOffWindowsCopilot'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'; Name = 'TurnOffWindowsCopilot'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowCopilotButton'; Value = 0; Type = 'DWord' }
    )
    Script = { Remove-WXAppx 'Microsoft.Copilot'; Remove-WXAppx 'Microsoft.Windows.Ai.Copilot.Provider' }
}
@{
    Id = 'debloat.recall'; Category = 'Debloat'; Group = 'IA de Windows'; Recommended = $true
    Name = 'Desactivar Recall (instantáneas con IA)'
    Description = 'Impide que Windows guarde instantáneas de la pantalla para analizarlas y deshabilita la característica Recall si existe.'
    Reboot = $true
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableAIDataAnalysis'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableAIDataAnalysis'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'AllowRecallEnablement'; Value = 0; Type = 'DWord' }
    )
    Script = {
        $f = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction SilentlyContinue
        if ($f -and $f.State -eq 'Enabled') { Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart -ErrorAction SilentlyContinue | Out-Null; Write-WXLog 'Característica Recall deshabilitada.' }
    }
}
@{
    Id = 'debloat.aiapps'; Category = 'Debloat'; Group = 'IA de Windows'; Recommended = $false
    Name = 'Quitar IA en Paint, Bloc de notas y Edge'
    Description = 'Desactiva Cocreator/Image Creator de Paint, la reescritura con IA del Bloc de notas y Copilot en Edge.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint'; Name = 'DisableCocreator'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint'; Name = 'DisableImageCreator'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint'; Name = 'DisableGenerativeFill'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\WindowsNotepad'; Name = 'DisableAIFeatures'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'CopilotCDPPageContext'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'Microsoft365CopilotChatIconEnabled'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'debloat.onedrive'; Category = 'Debloat'; Group = 'Componentes de Windows'; Recommended = $false
    Name = 'Desinstalar OneDrive'
    Description = 'Desinstala OneDrive y bloquea su reinstalación. Tus archivos locales de la carpeta OneDrive NO se borran.'
    Warning = 'OneDrive se desinstalará. Asegúrate de que tus archivos de OneDrive estén descargados en el equipo (no solo "disponibles en línea") antes de continuar.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive'; Name = 'DisableFileSyncNGSC'; Value = 1; Type = 'DWord' }
    )
    Script = {
        Stop-Process -Name 'OneDrive' -Force -ErrorAction SilentlyContinue
        $done = $false
        foreach ($s in @("$env:SystemRoot\System32\OneDriveSetup.exe", "$env:SystemRoot\SysWOW64\OneDriveSetup.exe")) {
            if (Test-Path $s) { Start-Process -FilePath $s -ArgumentList '/uninstall' -Wait; $done = $true }
        }
        if (Test-WXWinget) { Invoke-WXNative winget @('uninstall', '--id', 'Microsoft.OneDrive', '-e', '--silent', '--accept-source-agreements', '--disable-interactivity') | Out-Null; $done = $true }
        if ($done) { Write-WXLog 'OneDrive desinstalado.' 'OK' }
    }
    UndoScript = {
        if (Test-WXWinget) { Install-WXApp 'Microsoft.OneDrive' } else { Write-WXLog 'Instala OneDrive desde https://www.microsoft.com/microsoft-365/onedrive/download' 'WARN' }
    }
    Test = { -not (Test-Path "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe") -and -not (Test-Path "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe") }
}
@{
    Id = 'debloat.gamedvr'; Category = 'Debloat'; Group = 'Juegos y Xbox'; Recommended = $true
    Name = 'Desactivar Game DVR (grabación en segundo plano)'
    Description = 'Desactiva la captura en segundo plano de Xbox Game Bar, que consume rendimiento en juegos.'
    Registry = @(
        @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_Enabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR'; Name = 'AllowGameDVR'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'AppCaptureEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
    )
}
@{
    Id = 'debloat.xboxservices'; Category = 'Debloat'; Group = 'Juegos y Xbox'; Recommended = $false
    Name = 'Servicios de Xbox en manual'
    Description = 'Los servicios de Xbox Live solo arrancan cuando se necesitan. No marcar si juegas con Game Pass / Xbox app.'
    Services = @(
        @{ Name = 'XblAuthManager'; Startup = 'Manual'; Undo = 'Manual' }
        @{ Name = 'XblGameSave'; Startup = 'Manual'; Undo = 'Manual' }
        @{ Name = 'XboxNetApiSvc'; Startup = 'Manual'; Undo = 'Manual' }
        @{ Name = 'XboxGipSvc'; Startup = 'Manual'; Undo = 'Manual' }
    )
}
@{
    Id = 'debloat.services'; Category = 'Debloat'; Group = 'Servicios'; Recommended = $true
    Name = 'Servicios innecesarios en manual / deshabilitados'
    Description = 'Mapas descargados, modo demo de tienda, Fax, uso compartido de Windows Media y Registro remoto.'
    Services = @(
        @{ Name = 'MapsBroker'; Startup = 'Manual'; Undo = 'AutomaticDelayedStart' }
        @{ Name = 'RetailDemo'; Startup = 'Disabled'; Undo = 'Manual' }
        @{ Name = 'Fax'; Startup = 'Manual'; Undo = 'Manual' }
        @{ Name = 'WMPNetworkSvc'; Startup = 'Manual'; Undo = 'Manual' }
        @{ Name = 'RemoteRegistry'; Startup = 'Disabled'; Undo = 'Disabled' }
    )
}
@{
    Id = 'debloat.sysmain'; Category = 'Debloat'; Group = 'Servicios'; Recommended = $false
    Name = 'Desactivar SysMain (Superfetch)'
    Description = 'Útil en equipos con poca RAM o disco lento al 100 %. En SSD modernos el efecto es mínimo.'
    Services = @( @{ Name = 'SysMain'; Startup = 'Disabled'; Undo = 'Automatic' } )
}
@{
    Id = 'debloat.searchindex'; Category = 'Debloat'; Group = 'Servicios'; Recommended = $false
    Name = 'Desactivar indexación de búsqueda'
    Description = 'Reduce uso de disco/CPU. La búsqueda de archivos será más lenta.'
    Services = @( @{ Name = 'WSearch'; Startup = 'Disabled'; Undo = 'AutomaticDelayedStart' } )
}
@{
    Id = 'debloat.taskbarchat'; Category = 'Debloat'; Group = 'Barra de tareas'; Recommended = $true
    Name = 'Quitar botón de Chat / Teams'
    Description = 'Oculta el icono de Chat de la barra de tareas.'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarMn'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'debloat.taskview'; Category = 'Debloat'; Group = 'Barra de tareas'; Recommended = $false
    Name = 'Ocultar botón Vista de tareas'
    Description = 'Quita el botón de escritorios virtuales (Win+Tab sigue funcionando).'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowTaskViewButton'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'debloat.searchbox'; Category = 'Debloat'; Group = 'Barra de tareas'; Recommended = $false
    Name = 'Ocultar cuadro de búsqueda'
    Description = 'Oculta la búsqueda de la barra (pulsa Win y escribe para buscar).'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'SearchboxTaskbarMode'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'debloat.meetnow'; Category = 'Debloat'; Group = 'Barra de tareas'; Recommended = $true
    Name = 'Quitar "Reunirse ahora" y personas'
    Description = 'Oculta iconos heredados de Skype/Personas en Windows 10.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Name = 'HideSCAMeetNow'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\People'; Name = 'PeopleBand'; Value = 0; Type = 'DWord' }
    )
}

# ---------------------------------------------------------------------
#  SEGURIDAD
# ---------------------------------------------------------------------
@{
    Id = 'sec.firewall'; Category = 'Seguridad'; Group = 'Red'; Recommended = $true
    Name = 'Activar Firewall en todos los perfiles'
    Description = 'Activa el Firewall de Windows en los perfiles Dominio, Privado y Público.'
    Script = { Set-NetFirewallProfile -Profile Domain, Private, Public -Enabled True -ErrorAction Stop; Write-WXLog 'Firewall activado.' 'OK' }
    Test = { @(Get-NetFirewallProfile | Where-Object { "$($_.Enabled)" -ne 'True' }).Count -eq 0 }
}
@{
    Id = 'sec.smb1'; Category = 'Seguridad'; Group = 'Red'; Recommended = $true
    Name = 'Desactivar SMBv1'
    Description = 'Protocolo obsoleto explotado por WannaCry. Solo lo necesitan NAS o impresoras muy antiguas.'
    Reboot = $true
    Script = {
        Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction SilentlyContinue
        Disable-WindowsOptionalFeature -Online -FeatureName 'SMB1Protocol' -NoRestart -ErrorAction SilentlyContinue | Out-Null
    }
    UndoScript = {
        Enable-WindowsOptionalFeature -Online -FeatureName 'SMB1Protocol' -All -NoRestart -ErrorAction SilentlyContinue | Out-Null
        Set-SmbServerConfiguration -EnableSMB1Protocol $true -Force -ErrorAction SilentlyContinue
    }
    Test = { -not (Get-SmbServerConfiguration).EnableSMB1Protocol }
}
@{
    Id = 'sec.llmnr'; Category = 'Seguridad'; Group = 'Red'; Recommended = $true
    Name = 'Desactivar LLMNR'
    Description = 'Evita ataques de envenenamiento de nombres (Responder) en redes locales.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'; Name = 'EnableMulticast'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'sec.netbios'; Category = 'Seguridad'; Group = 'Red'; Recommended = $false
    Name = 'Desactivar NetBIOS sobre TCP/IP'
    Description = 'Reduce superficie de ataque. Puede afectar a redes con equipos muy antiguos.'
    Script = { Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces' | ForEach-Object { Set-ItemProperty -LiteralPath $_.PSPath -Name 'NetbiosOptions' -Value 2 } }
    UndoScript = { Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces' | ForEach-Object { Set-ItemProperty -LiteralPath $_.PSPath -Name 'NetbiosOptions' -Value 0 } }
    Test = {
        $v = @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces' | ForEach-Object { (Get-ItemProperty -LiteralPath $_.PSPath).NetbiosOptions })
        $v.Count -gt 0 -and @($v | Where-Object { $_ -ne 2 }).Count -eq 0
    }
}
@{
    Id = 'sec.rdp'; Category = 'Seguridad'; Group = 'Red'; Recommended = $false
    Name = 'Desactivar Escritorio remoto (entrante)'
    Description = 'Impide conexiones RDP entrantes a este equipo.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'; Name = 'fDenyTSConnections'; Value = 1; Type = 'DWord'; Undo = 0 } )
}
@{
    Id = 'sec.uac'; Category = 'Seguridad'; Group = 'Cuentas'; Recommended = $true
    Name = 'UAC en escritorio seguro (recomendado por Microsoft)'
    Description = 'Asegura que el Control de cuentas está activo y pide confirmación en el escritorio seguro.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'EnableLUA'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'ConsentPromptBehaviorAdmin'; Value = 5; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'PromptOnSecureDesktop'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'sec.uacmax'; Category = 'Seguridad'; Group = 'Cuentas'; Recommended = $false
    Name = 'UAC al máximo (pedir siempre)'
    Description = 'Pide confirmación para cualquier cambio, incluidos los de Windows.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'ConsentPromptBehaviorAdmin'; Value = 2; Type = 'DWord'; Undo = 5 } )
}
@{
    Id = 'sec.guest'; Category = 'Seguridad'; Group = 'Cuentas'; Recommended = $true
    Name = 'Deshabilitar cuenta Invitado'
    Description = 'Deshabilita la cuenta integrada de invitado.'
    Script = { Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' } | Disable-LocalUser }
    UndoScript = { Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' } | Enable-LocalUser }
    Test = { $g = Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' }; (-not $g) -or (-not $g.Enabled) }
}
@{
    Id = 'sec.lockout'; Category = 'Seguridad'; Group = 'Cuentas'; Recommended = $false
    Name = 'Bloquear cuenta tras 10 intentos fallidos (15 min)'
    Description = 'Protege contra ataques de fuerza bruta a cuentas locales.'
    Script = { Invoke-WXNative net.exe @('accounts', '/lockoutthreshold:10', '/lockoutduration:15', '/lockoutwindow:15') -Oem | Out-Null }
    UndoScript = { Invoke-WXNative net.exe @('accounts', '/lockoutthreshold:0') -Oem | Out-Null }
}
@{
    Id = 'sec.inactivity'; Category = 'Seguridad'; Group = 'Cuentas'; Recommended = $false
    Name = 'Bloquear sesión tras 15 min de inactividad'
    Description = 'Bloquea el equipo automáticamente si no hay actividad.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'InactivityTimeoutSecs'; Value = 900; Type = 'DWord' } )
}
@{
    Id = 'sec.smartscreen'; Category = 'Seguridad'; Group = 'Microsoft Defender'; Recommended = $true
    Name = 'Activar SmartScreen'
    Description = 'Avisa antes de ejecutar archivos descargados no reconocidos.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'EnableSmartScreen'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'ShellSmartScreenLevel'; Value = 'Warn'; Type = 'String' }
    )
}
@{
    Id = 'sec.pua'; Category = 'Seguridad'; Group = 'Microsoft Defender'; Recommended = $true
    Name = 'Bloquear aplicaciones potencialmente no deseadas (PUA)'
    Description = 'Defender bloquea adware, mineros y "ofertas" incluidas en instaladores.'
    Script = { Set-MpPreference -PUAProtection Enabled -ErrorAction Stop }
    UndoScript = { Set-MpPreference -PUAProtection Disabled -ErrorAction Stop }
    Test = { (Get-WXMpPref).PUAProtection -eq 1 }
}
@{
    Id = 'sec.cfa'; Category = 'Seguridad'; Group = 'Microsoft Defender'; Recommended = $false
    Name = 'Acceso controlado a carpetas (anti-ransomware)'
    Description = 'Protege Documentos, Imágenes, etc. Puede bloquear programas legítimos; revisa el historial de protección si algo deja de guardar.'
    Script = { Set-MpPreference -EnableControlledFolderAccess Enabled -ErrorAction Stop }
    UndoScript = { Set-MpPreference -EnableControlledFolderAccess Disabled -ErrorAction Stop }
    Test = { (Get-WXMpPref).EnableControlledFolderAccess -eq 1 }
}
@{
    Id = 'sec.asr'; Category = 'Seguridad'; Group = 'Microsoft Defender'; Recommended = $false
    Name = 'Reglas de reducción de superficie de ataque (ASR)'
    Description = 'Activa 12 reglas ASR en modo bloqueo (macros de Office, scripts ofuscados, LSASS, USB sin firmar...). Puede afectar a macros legítimas.'
    Script = { Add-MpPreference -AttackSurfaceReductionRules_Ids $Global:WXAsrRules -AttackSurfaceReductionRules_Actions (@('Enabled') * $Global:WXAsrRules.Count) -ErrorAction Stop }
    UndoScript = { Remove-MpPreference -AttackSurfaceReductionRules_Ids $Global:WXAsrRules -ErrorAction Stop }
    Test = { $ids = @((Get-WXMpPref).AttackSurfaceReductionRules_Ids); @($Global:WXAsrRules | Where-Object { $ids -notcontains $_ }).Count -eq 0 }
}
@{
    Id = 'sec.lsa'; Category = 'Seguridad'; Group = 'Sistema'; Recommended = $false
    Name = 'Protección LSA (RunAsPPL)'
    Description = 'Protege el proceso LSASS contra robo de credenciales. Algunos controladores/antivirus antiguos pueden ser incompatibles.'
    Reboot = $true
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'RunAsPPL'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'sec.hvci'; Category = 'Seguridad'; Group = 'Sistema'; Recommended = $false
    Name = 'Integridad de memoria (HVCI)'
    Description = 'Aislamiento del núcleo. Puede reducir algo el rendimiento en juegos y bloquear controladores antiguos.'
    Reboot = $true
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'; Name = 'Enabled'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'sec.autorun'; Category = 'Seguridad'; Group = 'Sistema'; Recommended = $true
    Name = 'Desactivar AutoRun / Reproducción automática'
    Description = 'Evita la ejecución automática desde USB, CD y unidades de red.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Name = 'NoDriveTypeAutoRun'; Value = 255; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Name = 'NoAutorun'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'sec.psv2'; Category = 'Seguridad'; Group = 'Sistema'; Recommended = $true
    Name = 'Quitar PowerShell 2.0'
    Description = 'La versión 2.0 permite eludir el registro y AMSI. Nada moderno la necesita.'
    Script = {
        Disable-WindowsOptionalFeature -Online -FeatureName 'MicrosoftWindowsPowerShellV2Root' -NoRestart -ErrorAction SilentlyContinue | Out-Null
        Disable-WindowsOptionalFeature -Online -FeatureName 'MicrosoftWindowsPowerShellV2' -NoRestart -ErrorAction SilentlyContinue | Out-Null
    }
    UndoScript = { Enable-WindowsOptionalFeature -Online -FeatureName 'MicrosoftWindowsPowerShellV2Root' -All -NoRestart -ErrorAction SilentlyContinue | Out-Null }
}
@{
    Id = 'sec.wsh'; Category = 'Seguridad'; Group = 'Sistema'; Recommended = $false
    Name = 'Desactivar Windows Script Host (.vbs/.js)'
    Description = 'Bloquea scripts VBScript/JScript, vector habitual de malware. Algunos instaladores antiguos los usan.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows Script Host\Settings'; Name = 'Enabled'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'sec.usbstor'; Category = 'Seguridad'; Group = 'Sistema'; Recommended = $false
    Name = 'Bloquear memorias USB'
    Description = 'Impide usar dispositivos de almacenamiento USB (teclados y ratones siguen funcionando).'
    Warning = 'Las memorias y discos USB dejarán de funcionar hasta que deshagas este ajuste.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR'; Name = 'Start'; Value = 4; Type = 'DWord'; Undo = 3 } )
}

# ---------------------------------------------------------------------
#  DIRECTIVAS (GPO basadas en registro)
# ---------------------------------------------------------------------
@{
    Id = 'gpo.wu.defer'; Category = 'Directivas'; Group = 'Windows Update'; Recommended = $false
    Name = 'Diferir actualizaciones (funciones 365 d, calidad 4 d)'
    Description = 'Recibes antes los parches de seguridad pero las versiones grandes se retrasan un año.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Name = 'DeferFeatureUpdates'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Name = 'DeferFeatureUpdatesPeriodInDays'; Value = 365; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Name = 'DeferQualityUpdates'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Name = 'DeferQualityUpdatesPeriodInDays'; Value = 4; Type = 'DWord' }
    )
}
@{
    Id = 'gpo.wu.lockversion'; Category = 'Directivas'; Group = 'Windows Update'; Recommended = $false
    Name = 'Fijar la versión actual de Windows'
    Description = 'Impide pasar a la siguiente versión (p. ej. 24H2 -> 25H2) pero sigue recibiendo parches.'
    Script = {
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $prod = if ([int]$cv.CurrentBuildNumber -ge 22000) { 'Windows 11' } else { 'Windows 10' }
        $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
        Set-WXRegValue $p 'TargetReleaseVersion' 1 'DWord'
        Set-WXRegValue $p 'ProductVersion' $prod 'String'
        Set-WXRegValue $p 'TargetReleaseVersionInfo' $cv.DisplayVersion 'String'
        Write-WXLog "Versión fijada en $prod $($cv.DisplayVersion)." 'OK'
    }
    UndoScript = { foreach ($n in 'TargetReleaseVersion', 'ProductVersion', 'TargetReleaseVersionInfo') { Remove-WXRegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' $n } }
    Test = { (Get-WXRegValueInfo 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'TargetReleaseVersion').Value -eq 1 }
}
@{
    Id = 'gpo.wu.drivers'; Category = 'Directivas'; Group = 'Windows Update'; Recommended = $false
    Name = 'No instalar controladores desde Windows Update'
    Description = 'Útil si Windows sustituye tus controladores de GPU u otros por versiones genéricas.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; Name = 'ExcludeWUDriversInQualityUpdate'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'gpo.wu.noreboot'; Category = 'Directivas'; Group = 'Windows Update'; Recommended = $true
    Name = 'No reiniciar solo con sesión iniciada'
    Description = 'Windows Update no reiniciará el equipo automáticamente mientras haya usuarios conectados.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; Name = 'NoAutoRebootWithLoggedOnUsers'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'gpo.wu.manual'; Category = 'Directivas'; Group = 'Windows Update'; Recommended = $false
    Name = 'Actualizaciones automáticas: solo notificar'
    Description = 'Windows avisa pero no descarga ni instala nada sin tu permiso. Recuerda actualizar manualmente.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'; Name = 'AUOptions'; Value = 2; Type = 'DWord' } )
}
@{
    Id = 'gpo.deliveryopt'; Category = 'Directivas'; Group = 'Windows Update'; Recommended = $true
    Name = 'Desactivar Optimización de distribución P2P'
    Description = 'Tu equipo no subirá actualizaciones a otros PCs de Internet.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'; Name = 'DODownloadMode'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'gpo.store.autoupdate'; Category = 'Directivas'; Group = 'Microsoft Store'; Recommended = $false
    Name = 'Desactivar actualización automática de apps de la Tienda'
    Description = 'Las apps de la Tienda solo se actualizarán cuando tú lo decidas.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore'; Name = 'AutoDownload'; Value = 2; Type = 'DWord' } )
}
@{
    Id = 'gpo.store.block'; Category = 'Directivas'; Group = 'Microsoft Store'; Recommended = $false
    Name = 'Bloquear Microsoft Store'
    Description = 'Impide abrir la Tienda (winget sigue funcionando). Solo efectivo en Pro/Enterprise/Education.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore'; Name = 'RemoveWindowsStore'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'gpo.lockscreen'; Category = 'Directivas'; Group = 'Inicio de sesión'; Recommended = $false
    Name = 'Desactivar pantalla de bloqueo'
    Description = 'Va directo a la pantalla de contraseña. Solo efectivo en Pro/Enterprise/Education.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'; Name = 'NoLockScreen'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'gpo.spotlight'; Category = 'Directivas'; Group = 'Inicio de sesión'; Recommended = $true
    Name = 'Desactivar Windows Spotlight y consejos'
    Description = 'Quita imágenes, "datos curiosos" y anuncios de la pantalla de bloqueo.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableWindowsSpotlightFeatures'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name = 'RotatingLockScreenOverlayEnabled'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableSoftLanding'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'gpo.firstlogon'; Category = 'Directivas'; Group = 'Inicio de sesión'; Recommended = $false
    Name = 'Quitar animación del primer inicio de sesión'
    Description = 'Los nuevos usuarios entran sin la animación "Hola / Preparando Windows".'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'EnableFirstLogonAnimation'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'gpo.verbose'; Category = 'Directivas'; Group = 'Inicio de sesión'; Recommended = $false
    Name = 'Mensajes de estado detallados'
    Description = 'Muestra qué está haciendo Windows al iniciar/apagar (útil para diagnosticar lentitud).'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'VerboseStatus'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'gpo.inkworkspace'; Category = 'Directivas'; Group = 'Varios'; Recommended = $false
    Name = 'Desactivar Windows Ink Workspace'
    Description = 'Quita el área de trabajo de lápiz.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsInkWorkspace'; Name = 'AllowWindowsInkWorkspace'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'gpo.edgeupdate.shortcut'; Category = 'Directivas'; Group = 'Varios'; Recommended = $true
    Name = 'No crear accesos directos de Edge al actualizar'
    Description = 'Evita que Edge vuelva a poner su icono en el escritorio tras cada actualización.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'; Name = 'CreateDesktopShortcutDefault'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'gpo.longpaths'; Category = 'Directivas'; Group = 'Varios'; Recommended = $true
    Name = 'Habilitar rutas largas (> 260 caracteres)'
    Description = 'Permite a las aplicaciones compatibles usar rutas de archivo largas.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'; Name = 'LongPathsEnabled'; Value = 1; Type = 'DWord' } )
}

# ---------------------------------------------------------------------
#  AJUSTES (interfaz y rendimiento)
# ---------------------------------------------------------------------
@{
    Id = 'ui.darkmode'; Category = 'Ajustes'; Group = 'Apariencia'; Recommended = $false
    Name = 'Modo oscuro'
    Description = 'Tema oscuro para Windows y aplicaciones.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'AppsUseLightTheme'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'SystemUsesLightTheme'; Value = 0; Type = 'DWord'; Undo = 1 }
    )
}
@{
    Id = 'ui.transparency'; Category = 'Ajustes'; Group = 'Apariencia'; Recommended = $false
    Name = 'Desactivar transparencias'
    Description = 'Quita el efecto de transparencia (mejora algo el rendimiento en equipos modestos).'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'EnableTransparency'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'ui.seconds'; Category = 'Ajustes'; Group = 'Apariencia'; Recommended = $false
    Name = 'Mostrar segundos en el reloj'
    Description = 'El reloj de la barra de tareas muestra los segundos.'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowSecondsInSystemClock'; Value = 1; Type = 'DWord'; Undo = 0 } )
}
@{
    Id = 'ui.taskbarleft'; Category = 'Ajustes'; Group = 'Barra de tareas'; Recommended = $false
    Name = 'Alinear barra de tareas a la izquierda (Win11)'
    Description = 'Coloca el botón Inicio en la esquina, como en Windows 10.'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarAl'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'ui.endtask'; Category = 'Ajustes'; Group = 'Barra de tareas'; Recommended = $true
    Name = 'Añadir "Finalizar tarea" al clic derecho'
    Description = 'Permite cerrar a la fuerza un programa desde su icono en la barra de tareas.'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings'; Name = 'TaskbarEndTask'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'ui.extensions'; Category = 'Ajustes'; Group = 'Explorador'; Recommended = $true
    Name = 'Mostrar extensiones de archivo'
    Description = 'Muestra .exe, .pdf, .docx... Ayuda a detectar archivos maliciosos tipo "factura.pdf.exe".'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideFileExt'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'ui.hidden'; Category = 'Ajustes'; Group = 'Explorador'; Recommended = $false
    Name = 'Mostrar archivos ocultos'
    Description = 'Muestra archivos y carpetas ocultos (no los del sistema protegido).'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Hidden'; Value = 1; Type = 'DWord'; Undo = 2 } )
}
@{
    Id = 'ui.thispc'; Category = 'Ajustes'; Group = 'Explorador'; Recommended = $false
    Name = 'Abrir el Explorador en "Este equipo"'
    Description = 'En lugar de "Inicio"/"Acceso rápido".'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'LaunchTo'; Value = 1; Type = 'DWord'; Undo = 2 } )
}
@{
    Id = 'ui.classicmenu'; Category = 'Ajustes'; Group = 'Explorador'; Recommended = $false
    Name = 'Menú contextual clásico (Win11)'
    Description = 'Recupera el menú del clic derecho completo sin "Mostrar más opciones".'
    Script = { [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32', '', '') }
    UndoScript = { Remove-Item -LiteralPath 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}' -Recurse -Force -ErrorAction SilentlyContinue }
    Test = { Test-Path -LiteralPath 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' }
}
@{
    Id = 'ui.mouseaccel'; Category = 'Ajustes'; Group = 'Entrada'; Recommended = $false
    Name = 'Desactivar aceleración del ratón'
    Description = 'Desactiva "Mejorar precisión del puntero" (preferido en juegos).'
    Registry = @(
        @{ Path = 'HKCU:\Control Panel\Mouse'; Name = 'MouseSpeed'; Value = '0'; Type = 'String'; Undo = '1' }
        @{ Path = 'HKCU:\Control Panel\Mouse'; Name = 'MouseThreshold1'; Value = '0'; Type = 'String'; Undo = '6' }
        @{ Path = 'HKCU:\Control Panel\Mouse'; Name = 'MouseThreshold2'; Value = '0'; Type = 'String'; Undo = '10' }
    )
}
@{
    Id = 'ui.stickykeys'; Category = 'Ajustes'; Group = 'Entrada'; Recommended = $true
    Name = 'Desactivar aviso de Teclas especiales (5x Mayús)'
    Description = 'Evita la ventana que aparece al pulsar Mayús 5 veces.'
    Registry = @( @{ Path = 'HKCU:\Control Panel\Accessibility\StickyKeys'; Name = 'Flags'; Value = '506'; Type = 'String'; Undo = '510' } )
}
@{
    Id = 'ui.numlock'; Category = 'Ajustes'; Group = 'Entrada'; Recommended = $false
    Name = 'Bloq Num activado al iniciar'
    Description = 'El teclado numérico estará activo en la pantalla de inicio de sesión.'
    Registry = @( @{ Path = 'Registry::HKEY_USERS\.DEFAULT\Control Panel\Keyboard'; Name = 'InitialKeyboardIndicators'; Value = '2'; Type = 'String'; Undo = '0' } )
}
@{
    Id = 'perf.ultimate'; Category = 'Rendimiento'; Group = 'Energía y arranque'; Recommended = $false
    Name = 'Plan de energía "Máximo rendimiento"'
    Description = 'Activa el plan oculto Ultimate Performance. En portátiles reduce la autonomía.'
    Script = {
        $out = powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61
        $g = [regex]::Match("$out", '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}').Value
        if ($g) { powercfg -setactive $g | Out-Null; Write-WXLog "Plan Máximo rendimiento activado ($g)." 'OK' }
    }
    UndoScript = { powercfg -setactive 381b4222-f694-41f0-9685-ff5bb260df2e | Out-Null; Write-WXLog 'Plan Equilibrado activado.' }
    Test = { "$(powercfg /getactivescheme)" -match 'Ultimate|ximo rendimiento|e9a42b02' }
}
@{
    Id = 'perf.hibernate'; Category = 'Rendimiento'; Group = 'Energía y arranque'; Recommended = $false
    Name = 'Desactivar hibernación'
    Description = 'Libera el espacio de hiberfil.sys (tantos GB como RAM). No usar en portátiles si hibernas.'
    Script = { powercfg /hibernate off }
    UndoScript = { powercfg /hibernate on }
    Test = { (Get-WXRegValueInfo 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled').Value -eq 0 }
}
@{
    Id = 'perf.fastboot'; Category = 'Rendimiento'; Group = 'Energía y arranque'; Recommended = $false
    Name = 'Desactivar Inicio rápido'
    Description = 'Apagado completo real. Recomendado en arranque dual y si tienes problemas de controladores tras apagar.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'; Name = 'HiberbootEnabled'; Value = 0; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'perf.startupdelay'; Category = 'Rendimiento'; Group = 'Energía y arranque'; Recommended = $true
    Name = 'Quitar retraso de programas de inicio'
    Description = 'Los programas de inicio arrancan sin la espera artificial de Windows.'
    Registry = @( @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize'; Name = 'StartupDelayInMSec'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'perf.menudelay'; Category = 'Rendimiento'; Group = 'Energía y arranque'; Recommended = $true
    Name = 'Menús más rápidos'
    Description = 'Reduce el retardo al abrir submenús (400 ms -> 100 ms).'
    Registry = @( @{ Path = 'HKCU:\Control Panel\Desktop'; Name = 'MenuShowDelay'; Value = '100'; Type = 'String'; Undo = '400' } )
}

# ---------------------------------------------------------------------
#  BLINDAJE (endurecimiento del sistema, basado en recomendaciones de
#  Microsoft Security Baseline y CIS). Level: 1 Básico, 2 Recomendado, 3 Máximo.
#  Level = 0 -> solo manual (no entra en ningún perfil por su impacto).
# ---------------------------------------------------------------------
@{
    Id = 'harden.wdigest'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 1; Recommended = $true
    Name = 'Desactivar WDigest (contraseñas en memoria)'
    Description = 'Impide que las contraseñas se guarden en texto claro en la memoria de LSASS (las roba Mimikatz).'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest'; Name = 'UseLogonCredential'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'harden.lmhash'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 1; Recommended = $true
    Name = 'No almacenar hash LAN Manager'
    Description = 'El hash LM es trivial de romper. Windows no lo guardará en el próximo cambio de contraseña.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'NoLMHash'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'harden.blankpw'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 1; Recommended = $true
    Name = 'Cuentas sin contraseña solo en consola local'
    Description = 'Las cuentas con contraseña en blanco no pueden usarse por red ni Escritorio remoto.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'LimitBlankPasswordUse'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'harden.ntlmv2'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 2; Recommended = $true
    Name = 'Solo NTLMv2 (rechazar LM y NTLMv1)'
    Description = 'Nivel de autenticación LAN Manager 5 y sesión NTLM con cifrado de 128 bits.'
    Warning = 'NAS, impresoras o equipos muy antiguos que solo usen NTLMv1 dejarán de conectar.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'LmCompatibilityLevel'; Value = 5; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0'; Name = 'NTLMMinClientSec'; Value = 537395200; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0'; Name = 'NTLMMinServerSec'; Value = 537395200; Type = 'DWord' }
    )
}
@{
    Id = 'harden.cachedlogons'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 2; Recommended = $false
    Name = 'Reducir credenciales de dominio en caché a 4'
    Description = 'Menos hashes de inicio de sesión almacenados localmente. Solo afecta a equipos unidos a un dominio.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'; Name = 'CachedLogonsCount'; Value = '4'; Type = 'String'; Undo = '10' } )
}
@{
    Id = 'harden.adminaccount'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 2; Recommended = $true
    Name = 'Deshabilitar la cuenta Administrador integrada'
    Description = 'La cuenta "Administrador" (RID 500) es objetivo de fuerza bruta. No se deshabilita si es la que estás usando.'
    Script = {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $a = Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' }
        if (-not $a) { return }
        if ($a.SID.Value -eq $me) { Write-WXLog 'Estás usando la cuenta Administrador integrada: no se deshabilita.' 'WARN'; return }
        $a | Disable-LocalUser; Write-WXLog "Cuenta $($a.Name) deshabilitada." 'OK'
    }
    UndoScript = { Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' } | Enable-LocalUser }
    Test = { $a = Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' }; (-not $a) -or (-not $a.Enabled) }
}
@{
    Id = 'harden.cad'; Category = 'Blindaje'; Group = 'Credenciales'; Level = 3; Recommended = $false
    Name = 'Exigir Ctrl+Alt+Supr para iniciar sesión'
    Description = 'Ruta segura de atención: una ventana falsa no puede capturar tu contraseña.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'DisableCAD'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'harden.anon'; Category = 'Blindaje'; Group = 'Red'; Level = 1; Recommended = $true
    Name = 'Bloquear enumeración anónima'
    Description = 'Usuarios anónimos no pueden listar cuentas, recursos compartidos ni canalizaciones.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'RestrictAnonymous'; Value = 1; Type = 'DWord'; Undo = 0 }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'RestrictAnonymousSAM'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'EveryoneIncludesAnonymous'; Value = 0; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanManServer\Parameters'; Name = 'RestrictNullSessAccess'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'harden.insecureguest'; Category = 'Blindaje'; Group = 'Red'; Level = 1; Recommended = $true
    Name = 'Bloquear inicios de sesión de invitado inseguros en SMB'
    Description = 'El equipo no se conectará a recursos compartidos que permiten acceso de invitado sin autenticar.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\LanmanWorkstation'; Name = 'AllowInsecureGuestAuth'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'harden.smbsigning'; Category = 'Blindaje'; Group = 'Red'; Level = 2; Recommended = $true
    Name = 'Exigir firma SMB (cliente y servidor)'
    Description = 'Evita ataques de retransmisión (relay) y manipulación del tráfico SMB.'
    Warning = 'La transferencia de archivos con NAS antiguos puede ser algo más lenta o fallar.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanManServer\Parameters'; Name = 'RequireSecuritySignature'; Value = 1; Type = 'DWord'; Undo = 0 }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanManServer\Parameters'; Name = 'EnableSecuritySignature'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters'; Name = 'RequireSecuritySignature'; Value = 1; Type = 'DWord'; Undo = 0 }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters'; Name = 'EnablePlainTextPassword'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'harden.wpad'; Category = 'Blindaje'; Group = 'Red'; Level = 2; Recommended = $true
    Name = 'Desactivar detección automática de proxy (WPAD)'
    Description = 'Evita que un equipo de la red local se haga pasar por proxy. No usar en empresas que dependan de WPAD.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\WinHttp'; Name = 'DisableWpad'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'harden.sourcerouting'; Category = 'Blindaje'; Group = 'Red'; Level = 2; Recommended = $true
    Name = 'Rechazar enrutamiento de origen y redirecciones ICMP'
    Description = 'Endurece la pila TCP/IP contra suplantación de rutas.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'; Name = 'DisableIPSourceRouting'; Value = 2; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters'; Name = 'DisableIPSourceRouting'; Value = 2; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'; Name = 'EnableICMPRedirect'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'harden.firewalllog'; Category = 'Blindaje'; Group = 'Red'; Level = 2; Recommended = $true
    Name = 'Registrar conexiones bloqueadas por el Firewall'
    Description = 'Guarda las conexiones bloqueadas en %windir%\System32\LogFiles\Firewall\pfirewall.log (16 MB).'
    Script = { Set-NetFirewallProfile -Profile Domain, Private, Public -LogBlocked True -LogMaxSizeKilobytes 16384 -ErrorAction Stop }
    UndoScript = { Set-NetFirewallProfile -Profile Domain, Private, Public -LogBlocked False -ErrorAction Stop }
    Test = { @(Get-NetFirewallProfile | Where-Object { "$($_.LogBlocked)" -ne 'True' }).Count -eq 0 }
}
@{
    Id = 'harden.publicshield'; Category = 'Blindaje'; Group = 'Red'; Level = 3; Recommended = $false
    Name = 'Modo escudo en redes públicas'
    Description = 'En redes públicas (Wi-Fi de cafeterías, hoteles...) se bloquean TODAS las conexiones entrantes, incluso las permitidas por reglas.'
    Warning = 'En redes marcadas como Públicas no podrás compartir archivos, usar escritorio remoto entrante ni juegos que necesiten conexiones entrantes.'
    Script = { Set-NetFirewallProfile -Profile Public -DefaultInboundAction Block -AllowInboundRules False -ErrorAction Stop }
    UndoScript = { Set-NetFirewallProfile -Profile Public -DefaultInboundAction NotConfigured -AllowInboundRules NotConfigured -ErrorAction Stop }
    Test = { $p = Get-NetFirewallProfile -Profile Public; "$($p.AllowInboundRules)" -eq 'False' }
}
@{
    Id = 'harden.remoteassist'; Category = 'Blindaje'; Group = 'Acceso remoto'; Level = 1; Recommended = $true
    Name = 'Desactivar Asistencia remota'
    Description = 'Nadie podrá solicitar controlar este equipo mediante invitaciones de Asistencia remota.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance'; Name = 'fAllowToGetHelp'; Value = 0; Type = 'DWord'; Undo = 1 }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'; Name = 'fAllowUnsolicited'; Value = 0; Type = 'DWord' }
    )
}
@{
    Id = 'harden.rdpnla'; Category = 'Blindaje'; Group = 'Acceso remoto'; Level = 1; Recommended = $true
    Name = 'Escritorio remoto: exigir NLA y cifrado TLS'
    Description = 'Si activas RDP, exige autenticación a nivel de red antes de mostrar la pantalla de inicio.'
    Registry = @(
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'; Name = 'UserAuthentication'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'; Name = 'SecurityLayer'; Value = 2; Type = 'DWord' }
    )
}
@{
    Id = 'harden.winrm'; Category = 'Blindaje'; Group = 'Acceso remoto'; Level = 2; Recommended = $true
    Name = 'Deshabilitar WinRM (administración remota de PowerShell)'
    Description = 'Cierra la puerta a la ejecución remota de comandos. Necesario solo si administras este equipo con Enter-PSSession.'
    Services = @( @{ Name = 'WinRM'; Startup = 'Disabled'; Undo = 'Manual' } )
}
@{
    Id = 'harden.remoteregistry'; Category = 'Blindaje'; Group = 'Acceso remoto'; Level = 1; Recommended = $true
    Name = 'Deshabilitar Registro remoto'
    Description = 'Nadie podrá leer o modificar el registro de este equipo por red.'
    Services = @( @{ Name = 'RemoteRegistry'; Startup = 'Disabled'; Undo = 'Manual' } )
}
@{
    Id = 'harden.defendercloud'; Category = 'Blindaje'; Group = 'Microsoft Defender'; Level = 1; Recommended = $true
    Name = 'Protección en la nube de Defender a nivel alto'
    Description = 'MAPS avanzado, envío de muestras seguras y bloqueo en la nube "Alto" con 50 s extra de análisis.'
    Script = { Set-MpPreference -MAPSReporting Advanced -SubmitSamplesConsent SendSafeSamples -CloudBlockLevel High -CloudExtendedTimeout 50 -ErrorAction Stop }
    UndoScript = { Set-MpPreference -CloudBlockLevel Default -CloudExtendedTimeout 0 -ErrorAction Stop }
    Test = { $p = Get-WXMpPref; $p.MAPSReporting -ge 1 -and $p.CloudBlockLevel -ge 2 }
}
@{
    Id = 'harden.netprotect'; Category = 'Blindaje'; Group = 'Microsoft Defender'; Level = 1; Recommended = $true
    Name = 'Protección de red de Defender'
    Description = 'Bloquea conexiones a dominios de phishing, malware y estafas desde cualquier aplicación (no solo Edge).'
    Script = { Set-MpPreference -EnableNetworkProtection Enabled -ErrorAction Stop }
    UndoScript = { Set-MpPreference -EnableNetworkProtection Disabled -ErrorAction Stop }
    Test = { (Get-WXMpPref).EnableNetworkProtection -eq 1 }
}
@{
    Id = 'harden.defenderscan'; Category = 'Blindaje'; Group = 'Microsoft Defender'; Level = 2; Recommended = $true
    Name = 'Analizar unidades extraíbles y correo'
    Description = 'Defender analiza USB y archivos de correo durante los análisis completos.'
    Script = { Set-MpPreference -DisableRemovableDriveScanning $false -DisableEmailScanning $false -ErrorAction Stop }
    UndoScript = { Set-MpPreference -DisableRemovableDriveScanning $true -DisableEmailScanning $true -ErrorAction Stop }
    Test = { $p = Get-WXMpPref; -not $p.DisableRemovableDriveScanning -and -not $p.DisableEmailScanning }
}
@{
    Id = 'harden.defsandbox'; Category = 'Blindaje'; Group = 'Microsoft Defender'; Level = 2; Recommended = $true
    Name = 'Ejecutar Defender en sandbox'
    Description = 'El motor antimalware se ejecuta aislado: si un archivo malicioso explota un fallo del antivirus, no compromete el sistema.'
    Reboot = $true
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'; Name = 'MP_FORCE_USE_SANDBOX'; Value = '1'; Type = 'String' } )
}
@{
    Id = 'harden.pslogging'; Category = 'Blindaje'; Group = 'Auditoría y registros'; Level = 2; Recommended = $true
    Name = 'Registrar bloques de script y módulos de PowerShell'
    Description = 'Todo el código PowerShell ejecutado queda en el Visor de eventos (Microsoft-Windows-PowerShell/Operational). Clave para detectar ataques "sin archivos".'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging'; Name = 'EnableScriptBlockLogging'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ModuleLogging'; Name = 'EnableModuleLogging'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ModuleLogging\ModuleNames'; Name = '*'; Value = '*'; Type = 'String' }
    )
}
@{
    Id = 'harden.cmdline'; Category = 'Blindaje'; Group = 'Auditoría y registros'; Level = 2; Recommended = $true
    Name = 'Incluir línea de comandos en eventos de creación de procesos'
    Description = 'El evento 4688 mostrará con qué argumentos se lanzó cada proceso.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit'; Name = 'ProcessCreationIncludeCmdLine_Enabled'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'harden.auditpol'; Category = 'Blindaje'; Group = 'Auditoría y registros'; Level = 2; Recommended = $true
    Name = 'Auditoría de seguridad recomendada'
    Description = 'Activa la auditoría de inicios de sesión, bloqueos, cambios de cuentas y grupos, creación de procesos, cambios de directiva, USB y uso de privilegios.'
    Script = { Set-WXAuditPolicy -Items @(Get-WXAuditPolicy | Where-Object { $Global:WXAuditRecommended.ContainsKey($_.Guid) } | ForEach-Object { $r = $Global:WXAuditRecommended[$_.Guid]; @{ Guid = $_.Guid; Name = $_.Name; Success = ($_.Success -or $r[0]); Failure = ($_.Failure -or $r[1]) } }) }
    UndoScript = {
        $b = Get-ChildItem -LiteralPath $Global:WXBackupDir -Filter 'auditpol_*.csv' -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
        if ($b) { Restore-WXAuditBackup $b.FullName } else { Write-WXLog 'No hay copia previa de la auditoría.' 'WARN' }
    }
    Test = { ((Get-WXAuditSetting '{0CCE9215-69AE-11D9-BED3-505054503030}') -eq 3) -and ((Get-WXAuditSetting '{0CCE922B-69AE-11D9-BED3-505054503030}') -band 1) }
}
@{
    Id = 'harden.eventlog'; Category = 'Blindaje'; Group = 'Auditoría y registros'; Level = 2; Recommended = $true
    Name = 'Ampliar el registro de seguridad a 192 MB'
    Description = 'Más historial de eventos de seguridad antes de sobrescribirse (por defecto 20 MB).'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\Security'; Name = 'MaxSize'; Value = 196608; Type = 'DWord' } )
}
@{
    Id = 'harden.officemacros'; Category = 'Blindaje'; Group = 'Aplicaciones'; Level = 2; Recommended = $true
    Name = 'Bloquear macros de Office descargadas de Internet'
    Description = 'Word, Excel y PowerPoint no ejecutarán macros de documentos que vienen de Internet o del correo.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Office\16.0\Word\Security'; Name = 'blockcontentexecutionfrominternet'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Office\16.0\Excel\Security'; Name = 'blockcontentexecutionfrominternet'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Office\16.0\PowerPoint\Security'; Name = 'blockcontentexecutionfrominternet'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'harden.strongcrypto'; Category = 'Blindaje'; Group = 'Aplicaciones'; Level = 2; Recommended = $true
    Name = '.NET: usar TLS moderno y criptografía fuerte'
    Description = 'Las aplicaciones .NET antiguas usarán TLS 1.2/1.3 del sistema en lugar de SSL3/TLS1.0.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319'; Name = 'SchUseStrongCrypto'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319'; Name = 'SystemDefaultTlsVersions'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319'; Name = 'SchUseStrongCrypto'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319'; Name = 'SystemDefaultTlsVersions'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'harden.tls'; Category = 'Blindaje'; Group = 'Aplicaciones'; Level = 3; Recommended = $false
    Name = 'Deshabilitar SSL 2.0/3.0 y TLS 1.0/1.1'
    Description = 'Solo se permiten TLS 1.2 y 1.3 en todo el sistema (SCHANNEL).'
    Warning = 'Webs, impresoras, routers o programas muy antiguos que solo hablen TLS 1.0/1.1 dejarán de conectar.'
    Reboot = $true
    Registry = @(foreach ($proto in 'SSL 2.0', 'SSL 3.0', 'TLS 1.0', 'TLS 1.1') {
        foreach ($side in 'Client', 'Server') {
            @{ Path = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$proto\$side"; Name = 'Enabled'; Value = 0; Type = 'DWord' }
            @{ Path = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$proto\$side"; Name = 'DisabledByDefault'; Value = 1; Type = 'DWord' }
        }
    })
}
@{
    Id = 'harden.sehop'; Category = 'Blindaje'; Group = 'Protección contra exploits'; Level = 2; Recommended = $true
    Name = 'Forzar SEHOP (protección de cadena de excepciones)'
    Description = 'Bloquea una técnica clásica de explotación de desbordamientos de búfer.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel'; Name = 'DisableExceptionChainValidation'; Value = 0; Type = 'DWord' } )
}
@{
    Id = 'harden.safedll'; Category = 'Blindaje'; Group = 'Protección contra exploits'; Level = 1; Recommended = $true
    Name = 'Búsqueda segura de DLL'
    Description = 'Windows busca las DLL en carpetas del sistema antes que en la carpeta actual (evita secuestro de DLL).'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'; Name = 'SafeDllSearchMode'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'harden.dep'; Category = 'Blindaje'; Group = 'Protección contra exploits'; Level = 3; Recommended = $false
    Name = 'DEP siempre activo para todos los programas'
    Description = 'Prevención de ejecución de datos sin excepciones (bcdedit nx AlwaysOn).'
    Warning = 'Algunos programas o juegos muy antiguos pueden dejar de arrancar.'
    Reboot = $true
    Script = { Invoke-WXNative bcdedit.exe @('/set', '{current}', 'nx', 'AlwaysOn') -Oem | Out-Null }
    UndoScript = { Invoke-WXNative bcdedit.exe @('/set', '{current}', 'nx', 'OptIn') -Oem | Out-Null }
    Test = { "$(& bcdedit.exe /enum '{current}' 2>$null)" -match 'nx\s+AlwaysOn' }
}
@{
    Id = 'harden.spooler'; Category = 'Blindaje'; Group = 'Servicios expuestos'; Level = 0; Recommended = $false
    Name = 'Deshabilitar Cola de impresión (Spooler)'
    Description = 'Elimina una superficie de ataque histórica (PrintNightmare). Solo si NO usas impresoras ni "Imprimir a PDF".'
    Warning = 'No podrás imprimir ni usar Microsoft Print to PDF hasta deshacerlo.'
    Services = @( @{ Name = 'Spooler'; Startup = 'Disabled'; Undo = 'Automatic' } )
}
@{
    Id = 'harden.lastuser'; Category = 'Blindaje'; Group = 'Servicios expuestos'; Level = 0; Recommended = $false
    Name = 'Ocultar el último usuario en la pantalla de inicio'
    Description = 'Un atacante con acceso físico no verá el nombre de la cuenta. Tendrás que escribir tu usuario cada vez.'
    Registry = @( @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'DontDisplayLastUserName'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'harden.lockcamera'; Category = 'Blindaje'; Group = 'Servicios expuestos'; Level = 3; Recommended = $false
    Name = 'Sin cámara ni presentación en la pantalla de bloqueo'
    Description = 'Desactiva el acceso a la cámara y la presentación de diapositivas sin iniciar sesión.'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'; Name = 'NoLockScreenCamera'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'; Name = 'NoLockScreenSlideshow'; Value = 1; Type = 'DWord' }
    )
}

# ---------------------------------------------------------------------
#  RENDIMIENTO (módulo Estado del sistema > Rendimiento)
# ---------------------------------------------------------------------
@{
    Id = 'perf.gamemode'; Category = 'Rendimiento'; Group = 'Juegos'; Recommended = $true
    Name = 'Modo de juego activado'
    Description = 'Windows da prioridad al juego en primer plano y evita que las actualizaciones o tareas de fondo lo interrumpan.'
    Registry = @(
        @{ Path = 'HKCU:\Software\Microsoft\GameBar'; Name = 'AutoGameModeEnabled'; Value = 1; Type = 'DWord' }
        @{ Path = 'HKCU:\Software\Microsoft\GameBar'; Name = 'AllowAutoGameMode'; Value = 1; Type = 'DWord' }
    )
}
@{
    Id = 'perf.hags'; Category = 'Rendimiento'; Group = 'Juegos'; Recommended = $false
    Name = 'Programación de GPU acelerada por hardware'
    Description = 'La tarjeta gráfica gestiona su propia memoria: menos latencia y algo más de rendimiento en GPU modernas (NVIDIA 10xx+, AMD RX 5000+). Necesario para la generación de fotogramas DLSS 3.'
    Reboot = $true
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'HwSchMode'; Value = 2; Type = 'DWord'; Undo = 1 } )
}
@{
    Id = 'perf.fso'; Category = 'Rendimiento'; Group = 'Juegos'; Recommended = $false
    Name = 'Desactivar optimizaciones de pantalla completa'
    Description = 'Algunos juegos antiguos (DirectX 9/11) ganan estabilidad o menos latencia en pantalla completa exclusiva. En juegos modernos no suele aportar.'
    Registry = @(
        @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_FSEBehaviorMode'; Value = 2; Type = 'DWord'; Undo = 0 }
        @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_HonorUserFSEBehaviorMode'; Value = 1; Type = 'DWord'; Undo = 0 }
        @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_DXGIHonorFSEWindowsCompatible'; Value = 1; Type = 'DWord'; Undo = 0 }
    )
}
@{
    Id = 'perf.responsiveness'; Category = 'Rendimiento'; Group = 'Procesador'; Recommended = $false
    Name = 'Priorizar el programa en primer plano'
    Description = 'Reserva menos CPU para tareas multimedia de fondo y da más ciclos a la ventana activa (SystemResponsiveness 10, impulso de primer plano).'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'; Name = 'SystemResponsiveness'; Value = 10; Type = 'DWord'; Undo = 20 }
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'; Name = 'Win32PrioritySeparation'; Value = 38; Type = 'DWord'; Undo = 2 }
    )
}
@{
    Id = 'perf.powerthrottling'; Category = 'Rendimiento'; Group = 'Procesador'; Recommended = $false
    Name = 'Desactivar la limitación de energía de procesos'
    Description = 'Windows deja de ralentizar los programas en segundo plano para ahorrar energía. En portátiles reduce la autonomía.'
    Registry = @( @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'; Name = 'PowerThrottlingOff'; Value = 1; Type = 'DWord' } )
}
@{
    Id = 'perf.animations'; Category = 'Rendimiento'; Group = 'Interfaz'; Recommended = $false
    Name = 'Reducir animaciones'
    Description = 'Desactiva las animaciones al minimizar/maximizar ventanas y de la barra de tareas: la interfaz responde de inmediato.'
    Registry = @(
        @{ Path = 'HKCU:\Control Panel\Desktop\WindowMetrics'; Name = 'MinAnimate'; Value = '0'; Type = 'String'; Undo = '1' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarAnimations'; Value = 0; Type = 'DWord'; Undo = 1 }
    )
}
@{
    Id = 'perf.trim'; Category = 'Rendimiento'; Group = 'Discos'; Recommended = $true
    Name = 'TRIM activado para SSD'
    Description = 'TRIM permite al SSD limpiar los bloques borrados y mantener su velocidad con el tiempo. Viene activado de fábrica; algunas herramientas lo desactivan.'
    Script = { Invoke-WXNative fsutil.exe @('behavior', 'set', 'DisableDeleteNotify', '0') -Oem | Out-Null }
    UndoScript = { Write-WXLog 'TRIM se deja activado: desactivarlo solo perjudica a los SSD.' 'WARN' }
    Test = { (Get-WXTrimEnabled) -eq $true }
}
@{
    Id = 'perf.lastaccess'; Category = 'Rendimiento'; Group = 'Discos'; Recommended = $false
    Name = 'No registrar la fecha de último acceso a archivos'
    Description = 'NTFS deja de escribir la fecha de último acceso cada vez que se lee un archivo: menos escrituras en disco. Algunas herramientas de copia de seguridad la usan.'
    Script = { Invoke-WXNative fsutil.exe @('behavior', 'set', 'disablelastaccess', '1') -Oem | Out-Null }
    UndoScript = { Invoke-WXNative fsutil.exe @('behavior', 'set', 'disablelastaccess', '2') -Oem | Out-Null }
    Test = { $v = (Get-WXRegValueInfo 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'NtfsDisableLastAccessUpdate').Value; $null -ne $v -and ($v -band 1) -eq 1 }
}
@{
    Id = 'perf.optimize'; Category = 'Rendimiento'; Group = 'Discos'; Recommended = $true
    Name = 'Optimización automática de unidades activada'
    Description = 'Windows optimiza semanalmente las unidades (TRIM en SSD, desfragmentación en HDD).'
    Script = { Get-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -TaskName 'ScheduledDefrag' -ErrorAction Stop | Enable-ScheduledTask | Out-Null }
    UndoScript = { Write-WXLog 'La optimización automática se deja activada.' 'WARN' }
    Test = { (Get-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -TaskName 'ScheduledDefrag' -ErrorAction Stop).State -ne 'Disabled' }
}
)
