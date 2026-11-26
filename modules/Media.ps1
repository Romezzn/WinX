# =====================================================================
#  WinX - Medios de instalación
#  * ISO oficial de Windows (Media Creation Tool / página de Microsoft)
#  * Pendrive multiarranque con Ventoy (descarga verificada por SHA256)
#  * ventoy.json con opciones (saltar TPM/Secure Boot/RAM, cuenta local...)
#  * Generador de autounattend.xml para instalaciones desatendidas
# =====================================================================

$Global:WXToolsDir = Join-Path $Global:WXDataDir 'tools'

$Global:WXMediaLinks = @{
    'Win11Page' = 'https://www.microsoft.com/es-es/software-download/windows11'
    'Win10Page' = 'https://www.microsoft.com/es-es/software-download/windows10'
    'Win11MCT'  = 'https://go.microsoft.com/fwlink/?linkid=2156295'
    'Win10MCT'  = 'https://go.microsoft.com/fwlink/?LinkId=691209'
}

# Claves genéricas de instalación publicadas por Microsoft: solo eligen la edición, NO activan Windows
$Global:WXEditionKeys = [ordered]@{
    'Preguntar durante la instalación' = ''
    'Windows 11/10 Home'               = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7'
    'Windows 11/10 Pro'                = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T'
}
$Global:WXLanguages = [ordered]@{ 'Español (España)' = 'es-ES'; 'Español (México)' = 'es-MX'; 'English (United States)' = 'en-US' }
$Global:WXKeyboards = [ordered]@{ 'Español (España)' = '0c0a:0000040a'; 'Latinoamericano' = '080a:0000080a'; 'Inglés (EE. UU.)' = '0409:00000409' }
$Global:WXTimeZones = [ordered]@{
    'España peninsular (Madrid)' = 'Romance Standard Time'; 'Canarias / Reino Unido' = 'GMT Standard Time'
    'México (Ciudad de México)' = 'Central Standard Time (Mexico)'; 'Colombia / Perú / Ecuador' = 'SA Pacific Standard Time'
    'Argentina' = 'Argentina Standard Time'; 'Chile' = 'Pacific SA Standard Time'; 'Venezuela' = 'Venezuela Standard Time'
    'EE. UU. Este' = 'Eastern Standard Time'; 'UTC' = 'UTC'
}

# ---------------------------------------------------------------------
#  ISO de Windows
# ---------------------------------------------------------------------
function Start-WXMediaCreationTool {
    param([ValidateSet('11', '10')][string]$Version = '11')
    if (-not (Test-Path $Global:WXToolsDir)) { New-Item -ItemType Directory -Path $Global:WXToolsDir -Force | Out-Null }
    $dest = Join-Path $Global:WXToolsDir "MediaCreationTool_Win$Version.exe"
    Write-WXLog "Descargando la Herramienta de creación de medios de Windows $Version desde microsoft.com..." 'STEP'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $Global:WXMediaLinks["Win${Version}MCT"] -OutFile $dest -UseBasicParsing -ErrorAction Stop
    $sig = Get-AuthenticodeSignature -LiteralPath $dest
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        Remove-Item -LiteralPath $dest -Force
        throw "La descarga no está firmada por Microsoft ($($sig.Status)). Se ha borrado por seguridad."
    }
    Write-WXLog "Firma verificada: $($sig.SignerCertificate.Subject -replace '^CN=([^,]+).*','$1')" 'OK'
    Write-WXLog 'Se abre la herramienta: elige "Crear medios de instalación" > "Archivo ISO".'
    Start-Process -FilePath $dest
}

function Get-WXIsoInfo {
    # Monta la ISO en solo lectura para leer qué versión y ediciones contiene
    param([Parameter(Mandatory)][string]$Path)
    $img = Mount-DiskImage -ImagePath $Path -Access ReadOnly -StorageType ISO -PassThru -ErrorAction Stop
    try {
        $letter = ($img | Get-Volume).DriveLetter
        $wim = @("${letter}:\sources\install.wim", "${letter}:\sources\install.esd") | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $wim) { return [pscustomobject]@{ Windows = $false; Detail = 'No parece una ISO de instalación de Windows' } }
        $eds = @(Get-WindowsImage -ImagePath $wim -ErrorAction Stop)
        $first = Get-WindowsImage -ImagePath $wim -Index 1 -ErrorAction SilentlyContinue
        [pscustomobject]@{ Windows = $true; Build = "$($first.Version)"; Languages = (@($first.Languages) -join ', ')
                           Editions = (($eds | ForEach-Object { $_.ImageName }) -join ', '); Detail = '' }
    } finally { Dismount-DiskImage -ImagePath $Path -ErrorAction SilentlyContinue | Out-Null }
}

# ---------------------------------------------------------------------
#  Ventoy
# ---------------------------------------------------------------------
function Get-WXUsbDisks {
    @(Get-Disk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem } | ForEach-Object {
        $letters = (@(Get-Partition -DiskNumber $_.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object { "$($_.DriveLetter):" }) -join ' ')
        [pscustomobject]@{
            Number = $_.Number; Name = $_.FriendlyName; SizeGB = [math]::Round($_.Size / 1GB, 1); Style = "$($_.PartitionStyle)"; Letters = $letters
            Label = "Disco $($_.Number): $($_.FriendlyName)  ($([math]::Round($_.Size / 1GB, 1)) GB)  $letters"
        }
    })
}

function Get-WXVentoyDrive {
    $v = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.FileSystemLabel -eq 'Ventoy' -and $_.DriveLetter } | Select-Object -First 1
    if ($v) { "$($v.DriveLetter):" } else { $null }
}

function Install-WXVentoyTool {
    # Descarga la última versión oficial de Ventoy desde GitHub y comprueba su SHA256
    if (-not (Test-Path $Global:WXToolsDir)) { New-Item -ItemType Directory -Path $Global:WXToolsDir -Force | Out-Null }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/ventoy/Ventoy/releases/latest' -Headers @{ 'User-Agent' = 'WinX' } -ErrorAction Stop
    $ver = "$($rel.tag_name)".TrimStart('v')
    $existing = Get-ChildItem -LiteralPath $Global:WXToolsDir -Filter 'Ventoy2Disk.exe' -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like "*ventoy-$ver*" } | Select-Object -First 1
    if ($existing) { Write-WXLog "Ventoy $ver ya está descargado."; return $existing.FullName }
    $zipAsset = $rel.assets | Where-Object { $_.name -like 'ventoy-*-windows.zip' } | Select-Object -First 1
    $shaAsset = $rel.assets | Where-Object { $_.name -eq 'sha256.txt' } | Select-Object -First 1
    if (-not $zipAsset) { throw 'No se encontró el paquete de Windows en la última versión de Ventoy.' }
    $zip = Join-Path $Global:WXToolsDir $zipAsset.name
    Write-WXLog "Descargando $($zipAsset.name) ($([math]::Round($zipAsset.size / 1MB, 1)) MB) desde github.com/ventoy..." 'STEP'
    Invoke-WebRequest -Uri $zipAsset.browser_download_url -OutFile $zip -UseBasicParsing -ErrorAction Stop
    if ($shaAsset) {
        $shaTxt = (Invoke-WebRequest -Uri $shaAsset.browser_download_url -UseBasicParsing -ErrorAction Stop).Content
        if ($shaTxt -is [byte[]]) { $shaTxt = [Text.Encoding]::UTF8.GetString($shaTxt) }
        $expected = ([regex]::Match($shaTxt, '([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($zipAsset.name))).Groups[1].Value
        $real = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        if (-not $expected -or $real -ne $expected.ToUpper()) { Remove-Item -LiteralPath $zip -Force; throw "El SHA256 de Ventoy no coincide con el publicado. Descarga borrada." }
        Write-WXLog "SHA256 verificado: $real" 'OK'
    } else { Write-WXLog 'La versión no publica sha256.txt: no se pudo verificar el hash.' 'WARN' }
    Expand-Archive -LiteralPath $zip -DestinationPath $Global:WXToolsDir -Force
    Remove-Item -LiteralPath $zip -Force
    $exe = Get-ChildItem -LiteralPath $Global:WXToolsDir -Filter 'Ventoy2Disk.exe' -Recurse | Where-Object { $_.FullName -like "*ventoy-$ver*" -and $_.FullName -notmatch '\\altexe\\' } | Select-Object -First 1
    if (-not $exe) { throw 'No se encontró Ventoy2Disk.exe tras descomprimir.' }
    Write-WXLog "Ventoy $ver listo en $($exe.DirectoryName)" 'OK'
    $exe.FullName
}

function Invoke-WXVentoyCli {
    # Modo línea de comandos oficial de Ventoy: Ventoy2Disk.exe VTOYCLI /I (instalar) o /U (actualizar)
    param([Parameter(Mandatory)][int]$DiskNumber, [switch]$Update, [switch]$Gpt, [switch]$NoSecureBoot)
    $disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
    if ($disk.BusType -ne 'USB' -or $disk.IsBoot -or $disk.IsSystem) { throw "El disco $DiskNumber no es un USB extraíble seguro de usar." }
    $exe = Install-WXVentoyTool
    $dir = Split-Path $exe
    Remove-Item (Join-Path $dir 'cli_*.txt') -Force -ErrorAction SilentlyContinue
    $a = @('VTOYCLI', $(if ($Update) { '/U' } else { '/I' }), "/PhyDrive:$DiskNumber")
    if (-not $Update) { if ($Gpt) { $a += '/GPT' }; if ($NoSecureBoot) { $a += '/NOSB' } }
    Write-WXLog "Ejecutando: Ventoy2Disk.exe $($a -join ' ')" 'STEP'
    $p = Start-Process -FilePath $exe -ArgumentList $a -WorkingDirectory $dir -Wait -PassThru -WindowStyle Hidden
    $done = Join-Path $dir 'cli_done.txt'
    $log = Join-Path $dir 'cli_log.txt'
    if (Test-Path $log) { Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 15 | ForEach-Object { Write-WXLog "   $_" } }
    $ok = (Test-Path $done) -and ((Get-Content $done -Raw).Trim() -eq '0')
    if ($ok) { Write-WXLog "Ventoy $(if ($Update) { 'actualizado' } else { 'instalado' }) en el disco $DiskNumber." 'OK' }
    else { throw "Ventoy no terminó correctamente (código $($p.ExitCode)). Revisa el registro anterior." }
}

# ---------------------------------------------------------------------
#  ISO descargadas por WinX: se recuerdan para poder borrarlas del disco
#  duro una vez copiadas (y verificadas) en el pendrive
# ---------------------------------------------------------------------
$Global:WXIsoRecordFile = Join-Path $Global:WXDataDir 'isos.json'
function Get-WXIsoRecords {
    if (Test-Path -LiteralPath $Global:WXIsoRecordFile) { try { return @(Get-Content -LiteralPath $Global:WXIsoRecordFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {} }
    @()
}
function Set-WXIsoRecords([string[]]$Paths) {
    ConvertTo-Json -InputObject @($Paths | Where-Object { $_ } | Select-Object -Unique) | Set-Content -LiteralPath $Global:WXIsoRecordFile -Encoding UTF8
}
function Add-WXIsoRecord([string]$Path) { Set-WXIsoRecords (@(Get-WXIsoRecords) + $Path) }
function Remove-WXIsoRecord([string]$Path) { Set-WXIsoRecords @(Get-WXIsoRecords | Where-Object { $_ -ne $Path }) }
function Test-WXIsoDownloadedByWinX([string]$Path) { @(Get-WXIsoRecords) -contains $Path }

function Copy-WXIsoToVentoy {
    # -DeleteAfter: ISO que se borran del disco duro tras copiarlas y comprobar que la copia es idéntica
    param([Parameter(Mandatory)][string[]]$Isos, [string[]]$DeleteAfter = @())
    $drv = Get-WXVentoyDrive
    if (-not $drv) { throw 'No se encuentra ningún pendrive Ventoy conectado (volumen con etiqueta "Ventoy").' }
    $free = (Get-Volume -DriveLetter $drv.TrimEnd(':')).SizeRemaining
    $need = ($Isos | ForEach-Object { (Get-Item -LiteralPath $_).Length } | Measure-Object -Sum).Sum
    if ($need -gt $free) { throw ("No hay espacio: hacen falta {0:N1} GB y quedan {1:N1} GB." -f ($need / 1GB), ($free / 1GB)) }
    $freed = 0L
    foreach ($iso in $Isos) {
        $name = Split-Path $iso -Leaf
        Write-WXLog "Copiando $name a $drv (puede tardar varios minutos)..." 'STEP'
        & robocopy.exe (Split-Path $iso) "$drv\" $name /J /NP /R:1 /W:1 /NJH /NJS | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy falló al copiar $iso (código $LASTEXITCODE)." }
        $copy = Join-Path "$drv\" $name
        $src = Get-Item -LiteralPath $iso
        if (-not (Test-Path -LiteralPath $copy) -or (Get-Item -LiteralPath $copy).Length -ne $src.Length) { throw "La copia de $name en el pendrive no tiene el mismo tamaño que el original." }
        Write-WXLog "Copiada: $name" 'OK'
        if ($DeleteAfter -notcontains $iso) { continue }
        # Antes de borrar el original, la copia debe ser idéntica byte a byte
        Write-WXLog "   Verificando la copia (SHA-256 del original y del pendrive) antes de borrar el original..." 'STEP'
        $h1 = (Get-FileHash -LiteralPath $iso -Algorithm SHA256).Hash
        $h2 = (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash
        if ($h1 -ne $h2) { Write-WXLog "   La copia NO coincide con el original: $name se conserva en el disco duro. Vuelve a copiarla." 'ERROR'; continue }
        Write-WXLog "   Copia idéntica ($($h1.Substring(0, 16))...)." 'OK'
        try {
            Remove-Item -LiteralPath $iso -Force -ErrorAction Stop
            Remove-WXIsoRecord $iso
            $freed += $src.Length
            Write-WXLog ("   Original borrado del disco duro: {0} ({1} liberados)." -f $iso, (Format-WXSize $src.Length)) 'OK'
            # Carpeta de descargas de WinX vacía: también se quita
            $dir = Split-Path $iso
            if ((Split-Path $dir -Leaf) -eq 'WinX ISO' -and -not @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue).Count) { Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue }
        } catch { Write-WXLog "   No se pudo borrar $iso`: $($_.Exception.Message)" 'WARN' }
    }
    if ($freed) { Write-WXLog ("Espacio liberado en el disco duro: {0}." -f (Format-WXSize $freed)) 'OK' }
    [pscustomobject]@{ Deleted = @($DeleteAfter | Where-Object { -not (Test-Path -LiteralPath $_) }); IsoCopyResult = $true }
}

function Write-WXVentoyConfig {
    # Crea \ventoy\ventoy.json (y el autounattend.xml si se pasa) en el pendrive
    param([bool]$BypassChecks, [bool]$BypassNRO, [int]$MenuTimeout = 0, [string]$AutounattendXml)
    $drv = Get-WXVentoyDrive
    if (-not $drv) { throw 'No se encuentra ningún pendrive Ventoy conectado.' }
    $vdir = Join-Path $drv 'ventoy'
    New-Item -ItemType Directory -Path (Join-Path $vdir 'script') -Force | Out-Null
    $jsonPath = Join-Path $vdir 'ventoy.json'
    if (Test-Path $jsonPath) { Copy-Item $jsonPath "$jsonPath.$(Get-Date -Format yyyyMMdd_HHmmss).bak" -Force; Write-WXLog 'Copia del ventoy.json anterior guardada (.bak).' }
    $control = @()
    if ($BypassChecks) { $control += @{ VTOY_WIN11_BYPASS_CHECK = '1' } }
    if ($BypassNRO) { $control += @{ VTOY_WIN11_BYPASS_NRO = '1' } }
    if ($MenuTimeout -gt 0) { $control += @{ VTOY_MENU_TIMEOUT = "$MenuTimeout" } }
    $cfg = [ordered]@{}
    if ($control.Count) { $cfg.control = $control }
    if ($AutounattendXml) {
        $xmlPath = Join-Path $vdir 'script\autounattend.xml'
        [IO.File]::WriteAllText($xmlPath, $AutounattendXml, (New-Object Text.UTF8Encoding $false))
        $cfg.auto_install = @([ordered]@{ parent = '/'; template = @('/ventoy/script/autounattend.xml'); autosel = 1 })
        Write-WXLog "Instalación desatendida: $xmlPath" 'OK'
    }
    $json = $cfg | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($jsonPath, $json, (New-Object Text.UTF8Encoding $false))
    Write-WXLog "Configuración de Ventoy guardada en $jsonPath" 'OK'
    $json
}

# ---------------------------------------------------------------------
#  autounattend.xml
# ---------------------------------------------------------------------
function New-WXAutounattendXml {
    param(
        [string]$Language = 'es-ES', [string]$Keyboard = '0c0a:0000040a', [string]$TimeZone = 'Romance Standard Time',
        [string]$ProductKey = '', [string]$ComputerName = '', [string]$UserName = '', [string]$Password = '',
        [bool]$AutoLogon = $false, [bool]$BypassChecks = $true, [bool]$BypassNRO = $true, [bool]$SkipPrivacy = $true,
        [bool]$NoAutoBitLocker = $false, [bool]$WipeDisk0 = $false, [string]$FirstLogonCommand = ''
    )
    $e = { param($s) [Security.SecurityElement]::Escape("$s") }
    $arch = 'processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"'
    $intl = "<InputLocale>$(& $e $Keyboard)</InputLocale><SystemLocale>$(& $e $Language)</SystemLocale><UILanguage>$(& $e $Language)</UILanguage><UserLocale>$(& $e $Language)</UserLocale>"
    $n = 0
    $peCmds = ''
    if ($BypassChecks) {
        foreach ($v in 'BypassTPMCheck', 'BypassSecureBootCheck', 'BypassRAMCheck', 'BypassStorageCheck', 'BypassCPUCheck') {
            $n++; $peCmds += "<RunSynchronousCommand wcm:action=""add""><Order>$n</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v $v /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>"
        }
    }
    $disk = ''
    $imageInstall = ''
    if ($WipeDisk0) {
        $disk = @'
<DiskConfiguration><Disk wcm:action="add"><DiskID>0</DiskID><WillWipeDisk>true</WillWipeDisk><CreatePartitions>
<CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>300</Size></CreatePartition>
<CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>16</Size></CreatePartition>
<CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
</CreatePartitions><ModifyPartitions>
<ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
<ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>
<ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
</ModifyPartitions></Disk></DiskConfiguration>
'@
        $imageInstall = '<ImageInstall><OSImage><InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo></OSImage></ImageInstall>'
    }
    $key = if ($ProductKey) { "<ProductKey><Key>$(& $e $ProductKey)</Key><WillShowUI>OnError</WillShowUI></ProductKey>" } else { '' }
    $specCmds = ''; $m = 0
    if ($BypassNRO) { $m++; $specCmds += "<RunSynchronousCommand wcm:action=""add""><Order>$m</Order><Path>reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>" }
    if ($NoAutoBitLocker) { $m++; $specCmds += "<RunSynchronousCommand wcm:action=""add""><Order>$m</Order><Path>reg add HKLM\SYSTEM\CurrentControlSet\Control\BitLocker /v PreventDeviceEncryption /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>" }
    $cn = if ($ComputerName) { "<ComputerName>$(& $e $ComputerName)</ComputerName>" } else { '' }
    $oobe = if ($SkipPrivacy) { '<OOBE><HideEULAPage>true</HideEULAPage><HideOEMRegistrationScreen>true</HideOEMRegistrationScreen><HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>false</HideWirelessSetupInOOBE><ProtectYourPC>3</ProtectYourPC></OOBE>' } else { '<OOBE><HideEULAPage>true</HideEULAPage></OOBE>' }
    $accounts = ''; $autologon = ''
    if ($UserName) {
        $accounts = "<UserAccounts><LocalAccounts><LocalAccount wcm:action=""add""><Name>$(& $e $UserName)</Name><DisplayName>$(& $e $UserName)</DisplayName><Group>Administrators</Group><Password><Value>$(& $e $Password)</Value><PlainText>true</PlainText></Password></LocalAccount></LocalAccounts></UserAccounts>"
        if ($AutoLogon) { $autologon = "<AutoLogon><Username>$(& $e $UserName)</Username><Enabled>true</Enabled><LogonCount>1</LogonCount><Password><Value>$(& $e $Password)</Value><PlainText>true</PlainText></Password></AutoLogon>" }
    }
    $first = if ($FirstLogonCommand) { "<FirstLogonCommands><SynchronousCommand wcm:action=""add""><Order>1</Order><CommandLine>$(& $e $FirstLogonCommand)</CommandLine><Description>WinX</Description></SynchronousCommand></FirstLogonCommands>" } else { '' }
    @"
<?xml version="1.0" encoding="utf-8"?>
<!-- Generado por WinX el $(Get-Date -Format 'yyyy-MM-dd HH:mm') -->
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" $arch>
      <SetupUILanguage><UILanguage>$(& $e $Language)</UILanguage></SetupUILanguage>
      $intl
    </component>
    <component name="Microsoft-Windows-Setup" $arch>
      $(if ($peCmds) { "<RunSynchronous>$peCmds</RunSynchronous>" })
      $disk
      $imageInstall
      <UserData><AcceptEula>true</AcceptEula>$key</UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" $arch>
      $cn
      <TimeZone>$(& $e $TimeZone)</TimeZone>
    </component>
    $(if ($specCmds) { "<component name=""Microsoft-Windows-Deployment"" $arch><RunSynchronous>$specCmds</RunSynchronous></component>" })
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" $arch>
      $intl
    </component>
    <component name="Microsoft-Windows-Shell-Setup" $arch>
      $oobe
      $accounts
      $autologon
      $first
      <TimeZone>$(& $e $TimeZone)</TimeZone>
    </component>
  </settings>
</unattend>
"@
}

# ---------------------------------------------------------------------
#  Imágenes de Linux (servidores oficiales, siempre la última versión,
#  verificación SHA256 con el archivo de sumas que publica cada distro)
# ---------------------------------------------------------------------
$Global:WXLinuxDistros = [ordered]@{
    'Ubuntu Desktop (LTS más reciente)' = 'ubuntu-lts'
    'Ubuntu Desktop (última versión)'   = 'ubuntu-latest'
    'Ubuntu Server (LTS)'               = 'ubuntu-server'
    'Linux Mint Cinnamon'               = 'mint-cinnamon'
    'Linux Mint MATE'                   = 'mint-mate'
    'Linux Mint Xfce'                   = 'mint-xfce'
    'Debian (instalador netinst)'       = 'debian-netinst'
    'Debian Live GNOME'                 = 'debian-live'
    'Fedora Workstation'                = 'fedora'
    'Arch Linux'                        = 'arch'
    'Kali Linux (instalador)'           = 'kali'
    'openSUSE Tumbleweed'               = 'opensuse'
    'Rocky Linux (DVD)'                 = 'rocky'
    'AlmaLinux (DVD)'                   = 'alma'
}

function Get-WXWebText([string]$Url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
    if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { "$($r.Content)" }
}

function Get-WXIndexLinks([string]$Url) {
    @([regex]::Matches((Get-WXWebText $Url), 'href="([^"?#]+)"') | ForEach-Object { [uri]::UnescapeDataString($_.Groups[1].Value) } | Select-Object -Unique)
}

function ConvertTo-WXVersion([string]$Text) {
    $v = ([regex]::Match($Text, '\d+(\.\d+)*')).Value
    if (-not $v) { return [version]'0.0' }
    if ($v -notmatch '\.') { $v += '.0' }
    try { [version]$v } catch { [version]'0.0' }
}

function Get-WXMaxVersion([string[]]$Items, [string]$Pattern) {
    @($Items | Where-Object { $_ -match $Pattern }) | Sort-Object { ConvertTo-WXVersion $_ } -Descending | Select-Object -First 1
}

function Get-WXChecksumFor([string]$ChecksumUrl, [string]$File) {
    $t = Get-WXWebText $ChecksumUrl
    $f = [regex]::Escape($File)
    $m = [regex]::Match($t, "(?im)^([0-9a-f]{64})\s+\*?(\./)?$f\s*$")
    if (-not $m.Success) { $m = [regex]::Match($t, "(?im)^SHA256\s*\($f\)\s*=\s*([0-9a-f]{64})") }
    if ($m.Success) { $m.Groups[1].Value.ToUpper() } else { $null }
}

function Resolve-WXLinuxIso {
    param([Parameter(Mandatory)][string]$Id)
    $r = $null
    if ($Id -like 'ubuntu*') {
        $base = 'https://releases.ubuntu.com/'
        $dirs = @(Get-WXIndexLinks $base | Where-Object { $_ -match '^\d\d\.\d\d/$' })
        if ($Id -ne 'ubuntu-latest') { $dirs = @($dirs | Where-Object { $_ -match '^\d\d\.04/$' -and ([int]$_.Substring(0, 2)) % 2 -eq 0 }) }
        $kind = if ($Id -eq 'ubuntu-server') { 'live-server' } else { 'desktop' }
        foreach ($d in ($dirs | Sort-Object { ConvertTo-WXVersion $_ } -Descending)) {
            $file = Get-WXMaxVersion (Get-WXIndexLinks "$base$d") "^ubuntu-[\d\.]+-$kind-amd64\.iso$"
            if ($file) { $r = @{ Url = "$base$d$file"; File = $file; Sums = "$base${d}SHA256SUMS"; Version = ([regex]::Match($file, '\d+\.\d+(\.\d+)?')).Value }; break }
        }
    }
    elseif ($Id -like 'mint-*') {
        $ed = $Id.Substring(5); $base = 'https://mirrors.kernel.org/linuxmint/stable/'
        $d = Get-WXMaxVersion (Get-WXIndexLinks $base) '^\d+(\.\d+)?/$'
        $v = $d.TrimEnd('/'); $file = "linuxmint-$v-$ed-64bit.iso"
        $r = @{ Url = "$base$d$file"; File = $file; Sums = "$base${d}sha256sum.txt"; Version = $v }
    }
    elseif ($Id -like 'debian-*') {
        $live = $Id -eq 'debian-live'
        $base = if ($live) { 'https://cdimage.debian.org/debian-cd/current-live/amd64/iso-hybrid/' } else { 'https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/' }
        $pat = if ($live) { '^debian-live-[\d\.]+-amd64-gnome\.iso$' } else { '^debian-[\d\.]+-amd64-netinst\.iso$' }
        $file = Get-WXIndexLinks $base | Where-Object { $_ -match $pat } | Select-Object -First 1
        $r = @{ Url = "$base$file"; File = $file; Sums = "${base}SHA256SUMS"; Version = ([regex]::Match("$file", '\d+\.\d+\.\d+')).Value }
    }
    elseif ($Id -eq 'fedora') {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $j = Invoke-RestMethod -Uri 'https://fedoraproject.org/releases.json' -TimeoutSec 30 -ErrorAction Stop
        $e = $j | Where-Object { $_.variant -eq 'Workstation' -and $_.arch -eq 'x86_64' -and $_.link -like '*.iso' -and $_.version -match '^\d+$' } |
             Sort-Object { [int]$_.version } -Descending | Select-Object -First 1
        if ($e) { $r = @{ Url = $e.link; File = Split-Path $e.link -Leaf; Sha256 = "$($e.sha256)".ToUpper(); Version = $e.version } }
    }
    elseif ($Id -eq 'arch') {
        $base = 'https://geo.mirror.pkgbuild.com/iso/latest/'
        $file = Get-WXIndexLinks $base | Where-Object { $_ -match '^archlinux-\d{4}\.\d\d\.\d\d-x86_64\.iso$' } | Select-Object -First 1
        $r = @{ Url = "$base$file"; File = $file; Sums = "${base}sha256sums.txt"; Version = ([regex]::Match("$file", '\d{4}\.\d\d\.\d\d')).Value }
    }
    elseif ($Id -eq 'kali') {
        $base = 'https://cdimage.kali.org/current/'
        $file = Get-WXIndexLinks $base | Where-Object { $_ -match '^kali-linux-[\d\.]+-installer-amd64\.iso$' } | Select-Object -First 1
        $r = @{ Url = "$base$file"; File = $file; Sums = "${base}SHA256SUMS"; Version = ([regex]::Match("$file", '\d{4}\.\d+')).Value }
    }
    elseif ($Id -eq 'opensuse') {
        $file = 'openSUSE-Tumbleweed-DVD-x86_64-Current.iso'; $u = "https://download.opensuse.org/tumbleweed/iso/$file"
        # El .sha256 nombra la instantánea real (no "Current"): se toma el primer hash del archivo
        $sha = ([regex]::Match((Get-WXWebText "$u.sha256"), '(?i)\b([0-9a-f]{64})\b')).Groups[1].Value.ToUpper()
        $r = @{ Url = $u; File = $file; Sha256 = $sha; Version = 'Tumbleweed (continua)' }
    }
    elseif ($Id -in 'rocky', 'alma') {
        $base = if ($Id -eq 'rocky') { 'https://download.rockylinux.org/pub/rocky/' } else { 'https://repo.almalinux.org/almalinux/' }
        $major = Get-WXIndexLinks $base | Where-Object { $_ -match '^\d+/$' } | Sort-Object { [int]$_.TrimEnd('/') } -Descending | Select-Object -First 1
        $dir = "$base${major}isos/x86_64/"
        $links = Get-WXIndexLinks $dir
        $prefix = if ($Id -eq 'rocky') { 'Rocky' } else { 'AlmaLinux' }
        $file = Get-WXMaxVersion $links "^$prefix-\d+\.\d+-x86_64-dvd1?\.iso$"
        if (-not $file) { $file = $links | Where-Object { $_ -match "^$prefix-\d+-latest-x86_64-dvd\.iso$" } | Select-Object -First 1 }
        $r = @{ Url = "$dir$file"; File = $file; Sums = "${dir}CHECKSUM"; Version = ([regex]::Match("$file", '\d+(\.\d+)?')).Value }
    }
    else { throw "Distribución desconocida: $Id" }
    if (-not $r -or -not $r.File) { throw 'No se encontró la imagen en el servidor oficial (puede que haya cambiado su estructura).' }
    if (-not $r.Sha256 -and $r.Sums) { $r.Sha256 = Get-WXChecksumFor $r.Sums $r.File }
    [pscustomobject]$r
}

function Save-WXIsoDownload {
    # Descarga con BITS (reanudable, con progreso) y verifica el SHA256 si se conoce
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Folder, [string]$FileName, [string]$Sha256)
    if (-not (Test-Path -LiteralPath $Folder)) { New-Item -ItemType Directory -Path $Folder -Force | Out-Null }
    if (-not $FileName) { $FileName = [IO.Path]::GetFileName(([uri]$Url).AbsolutePath) }
    if (-not $FileName) { $FileName = 'descarga.iso' }
    $dest = Join-Path $Folder $FileName
    if ((Test-Path -LiteralPath $dest) -and $Sha256) {
        Write-WXLog "Ya existe ${FileName}: comprobando si está completo..." 'STEP'
        if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $Sha256.ToUpper()) { Write-WXLog 'El archivo ya estaba descargado y verificado.' 'OK'; Add-WXIsoRecord $dest; return $dest }
        Remove-Item -LiteralPath $dest -Force
    }
    Write-WXLog "Descargando $FileName" 'STEP'
    Write-WXLog "   desde $Url"
    Import-Module BitsTransfer -ErrorAction SilentlyContinue
    if ($Global:WXSync) { $Global:WXSync.CancelDl = $false }
    $ok = $false
    try {
        $job = Start-BitsTransfer -Source $Url -Destination $dest -Asynchronous -DisplayName "WinX ISO $FileName" -Priority Foreground -ErrorAction Stop
        $lastPct = -10; $checked = $false
        while ("$($job.JobState)" -in 'Connecting', 'Transferring', 'Queued', 'TransientError') {
            Start-Sleep -Seconds 2
            if ($job.BytesTotal -gt 0 -and $job.BytesTotal -ne [uint64]::MaxValue) {
                if (-not $checked) {
                    $checked = $true
                    $free = (Get-PSDrive -Name (Split-Path $dest -Qualifier).TrimEnd(':')).Free
                    if ($free -lt $job.BytesTotal) { Remove-BitsTransfer $job; throw ('No hay espacio suficiente: hacen falta {0:N1} GB.' -f ($job.BytesTotal / 1GB)) }
                }
                $pct = [math]::Floor(100 * $job.BytesTransferred / $job.BytesTotal)
                if ($pct -ge $lastPct + 10) { $lastPct = $pct - ($pct % 10); Write-WXLog ('   {0}%  ({1:N2} de {2:N2} GB)' -f $pct, ($job.BytesTransferred / 1GB), ($job.BytesTotal / 1GB)) }
            }
        }
        switch ("$($job.JobState)") {
            'Transferred' { Complete-BitsTransfer $job; $ok = $true }
            'Cancelled'   { throw 'Descarga cancelada.' }
            default       { $msg = "$($job.ErrorDescription)"; Remove-BitsTransfer $job -ErrorAction SilentlyContinue; throw "BITS: $($job.JobState) $msg" }
        }
    } catch {
        if ($_.Exception.Message -match 'cancelada|espacio' -or ($Global:WXSync -and $Global:WXSync.CancelDl)) {
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
            throw 'Descarga cancelada.'
        }
        Write-WXLog "BITS no pudo descargar ($($_.Exception.Message)); reintentando con descarga directa..." 'WARN'
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $Url -OutFile $dest -UseBasicParsing -ErrorAction Stop
        $ok = $true
    }
    if (-not $ok) { throw 'La descarga no se completó.' }
    if ($Sha256) {
        Write-WXLog 'Verificando SHA256...' 'STEP'
        $real = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
        if ($real -ne $Sha256.ToUpper()) {
            Remove-Item -LiteralPath $dest -Force
            throw "El SHA256 NO coincide (esperado $Sha256, obtenido $real). El archivo se ha borrado."
        }
        Write-WXLog "SHA256 verificado: $real" 'OK'
    } else {
        Write-WXLog "Sin hash de referencia. SHA256 del archivo: $((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash)" 'WARN'
    }
    Write-WXLog "Guardado en $dest" 'OK'
    Add-WXIsoRecord $dest   # descargada por WinX: se borrará del disco duro al pasarla al pendrive
    $dest
}

function Stop-WXIsoDownloads {
    Import-Module BitsTransfer -ErrorAction SilentlyContinue
    if ($Global:WXSync) { $Global:WXSync.CancelDl = $true }
    $j = @(Get-BitsTransfer -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'WinX ISO*' })
    $j | Remove-BitsTransfer -ErrorAction SilentlyContinue
    $j.Count
}

function Format-WXXml([string]$Text) {
    $doc = New-Object System.Xml.XmlDocument
    $doc.PreserveWhitespace = $false
    $doc.LoadXml($Text)
    $sw = New-Object System.IO.StringWriter
    $set = New-Object System.Xml.XmlWriterSettings
    $set.Indent = $true; $set.IndentChars = '  '
    $w = [System.Xml.XmlWriter]::Create($sw, $set)
    $doc.Save($w); $w.Close()
    $sw.ToString() -replace 'encoding="utf-16"', 'encoding="utf-8"'
}
