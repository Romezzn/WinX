# =====================================================================
#  WinX - Controladores OFICIALES, instalación autónoma
#  REGLA: nunca Windows Update. Cada controlador sale del fabricante:
#   * NVIDIA      -> API oficial de NVIDIA + download.nvidia.com (firma NVIDIA)
#   * ASUS        -> API de soporte de ASUS + dlcdnets.asus.com (sha256 oficial)
#                    solo para el hardware presente y si es más nuevo que el instalado
#   * Dell/Lenovo/HP -> sus herramientas oficiales por línea de comandos
#   * Resto (AMD, MSI, Gigabyte, ASRock...) -> su herramienta o web oficial
#                    (no ofrecen descarga automatizable)
# =====================================================================

$Global:WXDriverDir       = Join-Path $Global:WXDataDir 'downloads\drivers'
$Global:WXDriverStateFile = Join-Path $Global:WXDataDir 'drivers.json'

function ConvertTo-WXVer([string]$Text) {
    $m = [regex]::Match("$Text", '\d+(\.\d+){1,3}')
    if (-not $m.Success) { return $null }
    $p = @($m.Value.Split('.') | ForEach-Object { [int64]$_ })
    while ($p.Count -lt 4) { $p += 0 }
    try { New-Object Version ([int][math]::Min($p[0], 2147483647)), ([int][math]::Min($p[1], 2147483647)), ([int][math]::Min($p[2], 2147483647)), ([int][math]::Min($p[3], 2147483647)) } catch { $null }
}

function Get-WXDriverRecord {
    if (Test-Path -LiteralPath $Global:WXDriverStateFile) { try { return (Get-Content -LiteralPath $Global:WXDriverStateFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {} }
    [pscustomobject]@{}
}
function Save-WXDriverRecord([string]$Id, [string]$Version) {
    $r = Get-WXDriverRecord
    $r | Add-Member -NotePropertyName $Id -NotePropertyValue ([pscustomobject]@{ Version = $Version; Date = (Get-Date).ToString('s') }) -Force
    $r | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Global:WXDriverStateFile -Encoding UTF8
}

function Test-WXWin11 { [int](Get-CimInstance Win32_OperatingSystem).BuildNumber -ge 22000 }

# ---------------------------------------------------------------------
#  Descarga verificada (sha256 y/o firma del fabricante)
# ---------------------------------------------------------------------
function Save-WXDriverFile {
    param([string]$Url, [string]$FileName, [string]$Sha256, [string]$Signer, [string]$AllowedHost)
    $uri = [Uri]($Url -replace ' ', '%20')
    if ($AllowedHost -and $uri.Host -notmatch $AllowedHost) { throw "Origen no oficial: $($uri.Host)" }
    if (-not (Test-Path -LiteralPath $Global:WXDriverDir)) { New-Item -ItemType Directory -Path $Global:WXDriverDir -Force | Out-Null }
    $dest = Join-Path $Global:WXDriverDir $FileName
    if ((Test-Path -LiteralPath $dest) -and $Sha256 -and (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $Sha256.ToUpper()) {
        Write-WXLog "   Ya descargado y verificado: $FileName" 'OK'
        return $dest
    }
    Write-WXLog "   Descargando $FileName" 'STEP'
    Write-WXLog "   desde $($uri.AbsoluteUri)" 'VERB'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $ok = $false
    try {
        Import-Module BitsTransfer -ErrorAction Stop
        $job = Start-BitsTransfer -Source $uri.AbsoluteUri -Destination $dest -Asynchronous -DisplayName "WinX $FileName" -Priority Foreground -ErrorAction Stop
        $last = -25
        while ("$($job.JobState)" -in 'Connecting', 'Transferring', 'Queued', 'TransientError') {
            Start-Sleep -Seconds 2
            if ($job.BytesTotal -gt 0 -and $job.BytesTotal -ne [uint64]::MaxValue) {
                $pct = [math]::Floor(100 * $job.BytesTransferred / $job.BytesTotal)
                if ($pct -ge $last + 25) { $last = $pct - ($pct % 25); Write-WXLog ('   {0}%  ({1:N0} de {2:N0} MB)' -f $pct, ($job.BytesTransferred / 1MB), ($job.BytesTotal / 1MB)) }
            }
        }
        if ("$($job.JobState)" -eq 'Transferred') { Complete-BitsTransfer $job; $ok = $true }
        else { $e = "$($job.ErrorDescription)"; Remove-BitsTransfer $job -ErrorAction SilentlyContinue; throw "BITS: $($job.JobState) $e" }
    } catch {
        Write-WXLog "   BITS no disponible ($($_.Exception.Message)); se usa descarga directa." 'VERB'
    }
    if (-not $ok) {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $uri.AbsoluteUri -OutFile $dest -UseBasicParsing -ErrorAction Stop
    }
    if ($Sha256) {
        $h = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
        if ($h -ne $Sha256.ToUpper()) { Remove-Item -LiteralPath $dest -Force; throw "La suma SHA-256 no coincide con la publicada por el fabricante: archivo descartado." }
        Write-WXLog '   SHA-256 verificado con el valor oficial del fabricante.' 'OK'
    }
    if ($Signer -and $dest -match '\.exe$') {
        $sig = Get-AuthenticodeSignature -LiteralPath $dest
        if ($sig.Status -ne 'Valid' -or "$($sig.SignerCertificate.Subject)" -notmatch $Signer) { Remove-Item -LiteralPath $dest -Force; throw "Firma digital no válida o no es de $Signer`: archivo descartado." }
        Write-WXLog "   Firma digital válida: $(([regex]::Match($sig.SignerCertificate.Subject, 'CN=([^,]+)')).Groups[1].Value)" 'OK'
    }
    $dest
}

# ---------------------------------------------------------------------
#  NVIDIA (API oficial de búsqueda de controladores)
# ---------------------------------------------------------------------
function Get-WXNvidiaDriverItem($Gpu) {
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $name = ("$($Gpu.Name)" -replace '^NVIDIA\s+', '').Trim()
    $cur = $null
    $parts = "$($Gpu.DriverVersion)".Split('.')
    if ($parts.Count -ge 4) { $d = ($parts[2] + $parts[3].PadLeft(4, '0')); $d = $d.Substring([math]::Max(0, $d.Length - 5)); $cur = '{0}.{1}' -f [int]$d.Substring(0, 3), $d.Substring(3) }
    $item = [pscustomobject]@{ Id = 'nvidia.gpu'; Vendor = 'NVIDIA'; Category = 'Gráficos'; Name = "NVIDIA $name (Game Ready, DCH)"; Installed = "$cur"; Available = ''; Status = 'Manual'
        Method = 'Web'; Url = 'https://www.nvidia.com/es-es/drivers/'; Sha256 = ''; Size = ''; Note = ''; Selected = $false; Reboot = $true }
    try {
        $xml = (Invoke-WebRequest 'https://www.nvidia.com/Download/API/lookupValueSearch.aspx?TypeID=3' -UseBasicParsing -TimeoutSec 25).Content
        $found = $null
        foreach ($m in [regex]::Matches($xml, '<LookupValue ParentID="(\d+)">\s*<Name>([^<]+)</Name>\s*<Value>(\d+)</Value>')) {
            $n = ($m.Groups[2].Value -replace '^NVIDIA\s+', '').Trim()
            if ($n -eq $name) { $found = @{ Psid = $m.Groups[1].Value; Pfid = $m.Groups[3].Value }; break }
        }
        if (-not $found) { $item.Note = "Modelo '$name' no encontrado en la API de NVIDIA."; return $item }
        $os = if (Test-WXWin11) { 135 } else { 57 }
        $u = "https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&psid=$($found.Psid)&pfid=$($found.Pfid)&osID=$os&languageCode=1033&isWHQL=1&dch=1&upCRD=0&sort1=0&numberOfResults=1"
        $info = (Invoke-RestMethod $u -TimeoutSec 25).IDS[0].downloadInfo
        if (-not $info.DownloadURL) { $item.Note = 'La API de NVIDIA no devolvió ningún controlador.'; return $item }
        $item.Available = "$($info.Version)"; $item.Url = "$($info.DownloadURL)"; $item.Size = "$($info.DownloadURLFileSize)"; $item.Method = 'NvidiaExe'
        $newer = (ConvertTo-WXVer $item.Available) -gt (ConvertTo-WXVer $cur)
        $item.Status = if (-not $cur) { 'Instalar' } elseif ($newer) { 'Actualizar' } else { 'Al día' }
        $item.Selected = $item.Status -ne 'Al día'
        $item.Note = "Publicado $($info.ReleaseDateTime) · $($item.Size)"
    } catch { $item.Note = "No se pudo consultar NVIDIA: $($_.Exception.Message)" }
    $item
}

# ---------------------------------------------------------------------
#  ASUS (placas base y portátiles): API oficial de soporte
# ---------------------------------------------------------------------
# Reglas: qué paquete corresponde a qué dispositivo presente
$Global:WXAsusRules = @(
    @{ Key = 'lan';      Label = 'Red cableada';     Title = '\bLAN\b|Ethernet';                         Class = 'NET';       Dev = 'Ethernet|\bLAN\b|GbE|2\.5G|Killer E|Family Controller'; Not = 'Wi-?Fi|Wireless|WLAN|Bluetooth|Xbox|Virtual'; Vendor = $true; Core = $true }
    @{ Key = 'wifi';     Label = 'Wi-Fi';            Title = 'Wi-?Fi|Wireless|WLAN';                     Class = 'NET';       Dev = 'Wi-?Fi|Wireless|WLAN|802\.11';  Not = 'Xbox|Virtual|Bluetooth'; Vendor = $true; Core = $true }
    @{ Key = 'bt';       Label = 'Bluetooth';        Title = 'Bluetooth';                                Class = 'BLUETOOTH'; Dev = 'Bluetooth';                     Not = 'Enumerator|LE Generic|RFCOMM|Device \(';  Vendor = $true; Core = $true }
    @{ Key = 'audio';    Label = 'Audio';            Title = 'Audio';                                    Class = 'MEDIA';     Dev = 'Realtek|Audio';                 Not = 'NVIDIA|AMD High Definition|Display Audio|Xbox|Virtual|Steam'; Vendor = $true; Core = $true }
    @{ Key = 'igpu';     Label = 'Gráficos integrados'; Title = 'Graphics|VGA';                         Class = 'DISPLAY';   Dev = 'Intel|Radeon\(TM\) Graphics|AMD Radeon Graphics'; Not = 'Arc\b'; Vendor = $true; Core = $false }
    @{ Key = 'chipset';  Label = 'Chipset';          Title = 'Chipset (Driver|INF|Device)|Chipset Driver'; Class = '';       Dev = 'SMBus|\bLPC\b|eSPI|Chipset';    Not = '';  Vendor = $false; Core = $true }
    @{ Key = 'me';       Label = 'Intel ME';         Title = 'Management Engine|Consumer ME|\bMEI\b';    Class = '';          Dev = 'Management Engine';             Not = '';  Vendor = $false; Core = $true }
    @{ Key = 'serialio'; Label = 'Intel Serial IO';  Title = 'Serial ?IO';                               Class = '';          Dev = 'Serial IO';                     Not = '';  Vendor = $false; Core = $true }
    @{ Key = 'ipf';      Label = 'Intel IPF / DTT';  Title = 'Innovation Platform|Dynamic Tuning';       Class = '';          Dev = 'Innovation Platform|Dynamic Tuning'; Not = ''; Vendor = $false; Core = $false }
    @{ Key = 'gna';      Label = 'Intel GNA';        Title = 'Gaussian|\bGNA\b';                         Class = '';          Dev = 'Gaussian';                      Not = '';  Vendor = $false; Core = $false }
    @{ Key = 'rst';      Label = 'Almacenamiento RST/VMD'; Title = 'Rapid Storage|\bRST\b|\bVMD\b';      Class = '';          Dev = 'RST|VMD|RAID|Rapid Storage|Volume Management'; Not = ''; Vendor = $false; Core = $false }
    @{ Key = 'amdchip';  Label = 'Chipset AMD';      Title = 'AMD Chipset';                              Class = '';          Dev = 'AMD (SMBus|GPIO|PSP|PCI|I2C)';  Not = '';  Vendor = $false; Core = $true }
)

function Get-WXAsusDriverItems {
    param([string]$Model, [string]$Fallback)
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $os = if (Test-WXWin11) { 52 } else { 45 }
    $objs = @()
    foreach ($m in @($Model, $Fallback) | Where-Object { $_ -and $_ -notmatch 'System Product Name|To be filled|Default string' } | Select-Object -Unique) {
        try {
            $r = Invoke-RestMethod ("https://www.asus.com/support/api/product.asmx/GetPDDrivers?website=global&model={0}&pdhashedid=&osid={1}" -f [Uri]::EscapeDataString($m), $os) -TimeoutSec 30
            $objs = @($r.Result.Obj); if ($objs.Count) { $Model = $m; break }
        } catch { Write-WXLog "ASUS ($m): $($_.Exception.Message)" 'WARN' }
    }
    if (-not $objs.Count) {
        return [pscustomobject]@{ Id = 'asus.web'; Vendor = 'ASUS'; Category = 'Placa base'; Name = "ASUS $Model"; Installed = ''; Available = ''; Status = 'Manual'; Method = 'Web'
            Url = 'https://www.asus.com/es/support/download-center/'; Sha256 = ''; Size = ''; Note = 'Modelo no encontrado en la API de ASUS.'; Selected = $false; Reboot = $false }
    }
    Write-WXLog "ASUS: $($objs.Count) categorías de controladores para $Model" 'VERB'

    $devs = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue | Where-Object { $_.DeviceName })
    $missing = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode=28' -ErrorAction SilentlyContinue)
    $best = @{}
    foreach ($o in $objs) {
        if ("$($o.Name)" -match 'BIOS|Utilit|Software|Manual|Firmware') { continue }
        foreach ($f in @($o.Files)) {
            $title = "$($f.Title)"
            $rule = $Global:WXAsusRules | Where-Object { $title -match $_.Title } | Select-Object -First 1
            if (-not $rule) { continue }
            # ASUS mezcla versiones de "paquete" y de INF: el más reciente se elige por fecha y se compara con la versión del título
            $tv = [regex]::Match($title, '[vV]\s?(\d+(\.\d+){1,3})')
            $v = if ($tv.Success) { ConvertTo-WXVer $tv.Groups[1].Value } else { ConvertTo-WXVer "$($f.Version)" }
            $date = try { [datetime]::ParseExact("$($f.ReleaseDate)", 'yyyy/MM/dd', $null) } catch { [datetime]::MinValue }
            if (-not $best.ContainsKey($rule.Key) -or $date -gt $best[$rule.Key].D) { $best[$rule.Key] = @{ F = $f; V = $v; D = $date; Rule = $rule; Cat = "$($o.Name)" } }
        }
    }
    foreach ($k in $best.Keys) {
        $b = $best[$k]; $f = $b.F; $rule = $b.Rule
        $vendor = ([regex]::Match("$($f.Title)", 'Intel|Realtek|Killer|Marvell|AMD|MediaTek|Qualcomm|Broadcom|Aquantia|Nahimic')).Value
        $match = @($devs | Where-Object {
            $txt = "$($_.DeviceName) $($_.Manufacturer) $($_.DriverProviderName)"
            (-not $rule.Class -or $_.DeviceClass -eq $rule.Class) -and "$($_.DeviceName)" -match $rule.Dev -and
            (-not $rule.Not -or "$($_.DeviceName)" -notmatch $rule.Not) -and (-not $rule.Vendor -or -not $vendor -or $txt -match $vendor) })
        $inst = ($match | ForEach-Object { ConvertTo-WXVer $_.DriverVersion } | Sort-Object -Descending | Select-Object -First 1)
        $generic = @($match | Where-Object { "$($_.DriverProviderName)" -match '^Microsoft' }).Count -gt 0
        if (-not $match.Count) {
            # Sin dispositivo reconocible: solo se propone si hay hardware sin controlador y la categoría es básica
            if (-not ($missing.Count -and $rule.Core)) { continue }
            $status = 'Instalar'; $note = "Hay $($missing.Count) dispositivo(s) sin controlador: el paquete solo se aplica al hardware compatible."
        } elseif ($generic -or -not $inst -or $b.V -gt $inst) {
            $status = if ($generic) { 'Instalar' } else { 'Actualizar' }; $note = if ($generic) { 'Ahora usa un controlador genérico de Microsoft.' } else { '' }
        } else { $status = 'Al día'; $note = '' }
        $file = (("$($f.DownloadUrl.Global)" -split '\?')[0] -split '/')[-1]
        [pscustomobject]@{
            Id = "asus.$k"; Vendor = 'ASUS'; Category = $rule.Label; Name = ("$($f.Title)" -replace '\s+for\s+(windows|win).*$', '').Trim(); Installed = $(if ($inst) { "$inst" -replace '(\.0)+$', '' } else { '' })
            Available = $(if ($b.V) { "$($b.V)" -replace '(\.0)+$', '' } else { "$($f.Version)" }); Status = $status; Method = 'AsusPkg'; Url = "$($f.DownloadUrl.Global)"; Sha256 = "$($f.sha256)"; Size = "$($f.FileSize)"; File = $file
            Note = ("$note Publicado $($f.ReleaseDate).").Trim(); Selected = ($status -ne 'Al día'); Reboot = $true; Devices = @($match | ForEach-Object { "$($_.DeviceID)".ToUpper() })
        }
    }
}

# ---------------------------------------------------------------------
#  Plan completo de controladores oficiales para este equipo
# ---------------------------------------------------------------------
function Get-WXDriverPlan {
    Write-WXLog 'Analizando hardware y buscando controladores OFICIALES...' 'STEP'
    $cs = Get-CimInstance Win32_ComputerSystem; $bb = Get-CimInstance Win32_BaseBoard
    $items = New-Object System.Collections.ArrayList
    $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -like 'PCI\*' })
    foreach ($g in $gpus) {
        if ($g.PNPDeviceID -match 'VEN_10DE') { Write-WXLog "NVIDIA: consultando la API oficial para $($g.Name)" 'VERB'; [void]$items.Add((Get-WXNvidiaDriverItem $g)) }
        elseif ($g.PNPDeviceID -match 'VEN_1002' -and "$($g.Name)" -notmatch 'Radeon\(TM\) Graphics$|Radeon Graphics$') {
            [void]$items.Add([pscustomobject]@{ Id = 'amd.gpu'; Vendor = 'AMD'; Category = 'Gráficos'; Name = "$($g.Name) (AMD Software: Adrenalin)"; Installed = "$($g.DriverVersion)"; Available = ''; Status = 'Manual'; Method = 'Web'
                Url = 'https://www.amd.com/es/support/download/drivers.html'; Sha256 = ''; Size = ''; Note = 'AMD no permite descargas automatizadas: se abre su web oficial (Auto-Detect).'; Selected = $false; Reboot = $true })
        } elseif ($g.PNPDeviceID -match 'VEN_8086' -and "$($g.Name)" -match 'Arc') {
            [void]$items.Add([pscustomobject]@{ Id = 'intel.arc'; Vendor = 'Intel'; Category = 'Gráficos'; Name = "$($g.Name)"; Installed = "$($g.DriverVersion)"; Available = ''; Status = 'Herramienta'; Method = 'Tool'
                ToolId = 'Intel.IntelDriverAndSupportAssistant'; Url = 'https://www.intel.es/content/www/es/es/support/detect.html'; Sha256 = ''; Size = ''; Note = 'Se instala Intel Driver & Support Assistant (oficial).'; Selected = $true; Reboot = $true })
        }
    }
    $maker = "$($cs.Manufacturer)"; $board = "$($bb.Manufacturer)"
    if ($maker -match 'Dell') {
        [void]$items.Add([pscustomobject]@{ Id = 'dell.dcu'; Vendor = 'Dell'; Category = 'Equipo completo'; Name = "Dell Command | Update ($($cs.Model))"; Installed = ''; Available = ''; Status = 'Instalar'; Method = 'DellCli'; ToolId = 'Dell.CommandUpdate'
            Url = 'https://www.dell.com/support/home/es-es'; Sha256 = ''; Size = ''; Note = 'Instala todos los controladores oficiales de Dell de forma desatendida.'; Selected = $true; Reboot = $true })
    } elseif ($maker -match 'Lenovo') {
        [void]$items.Add([pscustomobject]@{ Id = 'lenovo.su'; Vendor = 'Lenovo'; Category = 'Equipo completo'; Name = "Lenovo System Update ($($cs.Model))"; Installed = ''; Available = ''; Status = 'Instalar'; Method = 'LenovoCli'; ToolId = 'Lenovo.SystemUpdate'
            Url = 'https://pcsupport.lenovo.com/es/es'; Sha256 = ''; Size = ''; Note = 'Instala todos los controladores oficiales de Lenovo de forma desatendida.'; Selected = $true; Reboot = $true })
    } elseif ($maker -match '^HP|Hewlett') {
        [void]$items.Add([pscustomobject]@{ Id = 'hp.hpia'; Vendor = 'HP'; Category = 'Equipo completo'; Name = "HP Image Assistant ($($cs.Model))"; Installed = ''; Available = ''; Status = 'Instalar'; Method = 'HpCli'; ToolId = 'HP.ImageAssistant'
            Url = 'https://support.hp.com/es-es/drivers'; Sha256 = ''; Size = ''; Note = 'Instala todos los controladores oficiales de HP de forma desatendida.'; Selected = $true; Reboot = $true })
    } elseif ($board -match 'ASUS' -or $maker -match 'ASUS') {
        foreach ($i in @(Get-WXAsusDriverItems -Model "$($cs.Model)" -Fallback "$($bb.Product)")) { [void]$items.Add($i) }
    } else {
        $v = Get-WXVendorFor $board
        if (-not $v) { $v = Get-WXVendorFor $maker }
        if ($v) {
            [void]$items.Add([pscustomobject]@{ Id = "web.$($v.Key)"; Vendor = $v.Name; Category = 'Placa base / equipo'; Name = "$board $($bb.Product)".Trim(); Installed = ''; Available = ''; Status = 'Manual'; Method = $(if ($v.Id) { 'Tool' } else { 'Web' }); ToolId = $v.Id; ToolSource = $v.Source
                Url = $v.Url; Sha256 = ''; Size = ''; Note = "$($v.Name) no ofrece descarga automatizable: $(if ($v.Id) { "se instala $($v.Tool)" } else { 'se abre su web oficial' })."; Selected = [bool]$v.Id; Reboot = $false })
        }
    }
    # Dispositivo a dispositivo: el controlador del fabricante de cada chip (Intel, Realtek, AMD, Broadcom...)
    try {
        foreach ($d in @(Get-WXDeviceDriverItems)) {
            # Si un paquete de la placa (ASUS) cubre el mismo dispositivo, gana la versión más alta
            $dup = @($items | Where-Object { $_.Method -eq 'AsusPkg' -and @(@($_.Devices) | Where-Object { @($d.Devices) -contains $_ }).Count })
            foreach ($a in $dup) {
                if ((ConvertTo-WXVer $d.Available) -gt (ConvertTo-WXVer $a.Available)) {
                    if ($a.Selected) { $a.Selected = $false; $a.Note = "$($a.Note) · El fabricante del chip tiene una versión más nueva ($($d.Available))." }
                } elseif ($d.Selected) { $d.Selected = $false; $d.Status = 'Al día'; $d.Note = "$($d.Note) · Lo cubre el paquete de la placa ($($a.Available))." }
            }
            [void]$items.Add($d)
        }
    } catch { Write-WXLog "Controladores por dispositivo: $($_.Exception.Message)" 'WARN' }
    $n = @($items | Where-Object { $_.Status -in 'Instalar', 'Actualizar' -and $_.Selected }).Count
    Write-WXLog ("Controladores oficiales: {0} por instalar/actualizar · {1} al día · {2} manuales" -f $n, @($items | Where-Object { $_.Status -eq 'Al día' }).Count, @($items | Where-Object { $_.Status -in 'Manual', 'Herramienta' }).Count) 'OK'
    $items
}

# ---------------------------------------------------------------------
#  Instalación
# ---------------------------------------------------------------------
function Install-WXWingetTool([string]$Id, [string]$Source = 'winget') {
    if (-not $Id) { return }
    $code = Invoke-WXNative winget.exe @('install', '--id', $Id, '-e', '--source', $(if ($Source -eq 'msstore') { 'msstore' } else { 'winget' }), '--silent', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
    $code -in 0, -1978335189, -1978335135
}

function Install-WXAsusPackage($Item) {
    $zip = Save-WXDriverFile -Url $Item.Url -FileName $Item.File -Sha256 $Item.Sha256 -AllowedHost '(^|\.)asus\.com$'
    $dir = Join-Path $Global:WXDriverDir ([IO.Path]::GetFileNameWithoutExtension($Item.File))
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    Write-WXLog "   Extrayendo en $dir" 'VERB'
    Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
    # Si el zip trae una sola carpeta, se trabaja dentro de ella
    $root = $dir
    $subs = @(Get-ChildItem -LiteralPath $dir -Force)
    if ($subs.Count -eq 1 -and $subs[0].PSIsContainer) { $root = $subs[0].FullName }
    $silent = Join-Path $root 'SilentInstall.cmd'
    $infs = @(Get-ChildItem -LiteralPath $root -Filter *.inf -Recurse -File -ErrorAction SilentlyContinue)
    $setup = @('AsusSetup.exe', 'Setup.exe', 'Install.exe') | ForEach-Object { Join-Path $root $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    $code = 0
    if ($infs.Count) {
        Write-WXLog "   Instalando $($infs.Count) INF oficiales con pnputil (solo se aplican al hardware compatible)" 'STEP'
        $code = Invoke-WXNative "$env:SystemRoot\System32\pnputil.exe" @('/add-driver', (Join-Path $root '*.inf'), '/subdirs', '/install')
        # 259 = ningún dispositivo necesitaba ese controlador (ya está el mismo o uno mejor)
    } elseif (Test-Path -LiteralPath $silent) {
        Write-WXLog '   Ejecutando el instalador silencioso del paquete (SilentInstall.cmd)' 'STEP'
        $p = Start-Process cmd.exe -ArgumentList "/c `"$silent`"" -WorkingDirectory $root -WindowStyle Hidden -Wait -PassThru
        $code = $p.ExitCode
    } elseif ($setup) {
        $sig = Get-AuthenticodeSignature -LiteralPath $setup
        if ($sig.Status -ne 'Valid') { throw "El instalador $([IO.Path]::GetFileName($setup)) no tiene una firma válida." }
        Write-WXLog "   Ejecutando $([IO.Path]::GetFileName($setup)) /s (firmado por $(([regex]::Match($sig.SignerCertificate.Subject, 'CN=([^,]+)')).Groups[1].Value))" 'STEP'
        $p = Start-Process $setup -ArgumentList '/s' -WorkingDirectory $root -WindowStyle Hidden -Wait -PassThru
        $code = $p.ExitCode
    } else { throw 'El paquete no contiene INF ni instalador reconocible.' }
    if ($code -in 0, 259, 3010, 1641) {
        Write-WXLog ("   {0}: {1}" -f $Item.Name, $(if ($code -eq 259) { 'ningún dispositivo lo necesitaba (ya tenía este o uno mejor).' } else { 'instalado.' })) 'OK'
        Save-WXDriverRecord $Item.Id $Item.Available
        return ($code -ne 259)
    }
    Write-WXLog "   $($Item.Name) terminó con código $code." 'WARN'
    $false
}

function Install-WXNvidiaDriver($Item) {
    $file = ([Uri]$Item.Url).Segments[-1]
    $exe = Save-WXDriverFile -Url $Item.Url -FileName $file -Signer 'NVIDIA Corporation' -AllowedHost '(^|\.)nvidia\.com$'
    Write-WXLog "   Instalando el controlador NVIDIA $($Item.Available) en modo silencioso (la pantalla parpadeará)..." 'STEP'
    $p = Start-Process $exe -ArgumentList '-s', '-noreboot', '-noeula' -Wait -PassThru
    if ($p.ExitCode -in 0, 1, 3010) { Write-WXLog "   Controlador NVIDIA $($Item.Available) instalado." 'OK'; Save-WXDriverRecord $Item.Id $Item.Available; return $true }
    Write-WXLog "   El instalador de NVIDIA terminó con código $($p.ExitCode)." 'WARN'
    $false
}

function Install-WXOemDrivers($Item) {
    switch ($Item.Method) {
        'DellCli' {
            Install-WXWingetTool $Item.ToolId | Out-Null
            $cli = @("$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
            if (-not $cli) { throw 'No se encontró dcu-cli.exe tras instalar Dell Command | Update.' }
            Invoke-WXNative $cli @('/applyUpdates', '-silent', '-reboot=disable', '-updateType=driver,firmware') -Oem | Out-Null
        }
        'LenovoCli' {
            Install-WXWingetTool $Item.ToolId | Out-Null
            $cli = "${env:ProgramFiles(x86)}\Lenovo\System Update\Tvsu.exe"
            if (-not (Test-Path $cli)) { throw 'No se encontró Tvsu.exe tras instalar Lenovo System Update.' }
            Start-Process $cli -ArgumentList '/CM -search A -action INSTALL -includerebootpackages 1,3,4 -noicon -noreboot -nolicense' -Wait
        }
        'HpCli' {
            Install-WXWingetTool $Item.ToolId | Out-Null
            $cli = @(Get-ChildItem -Path 'C:\SWSetup', "$env:ProgramFiles\HP", "${env:ProgramFiles(x86)}\HP", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Filter HPImageAssistant.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1)
            if (-not $cli) { throw 'No se encontró HPImageAssistant.exe tras instalarlo.' }
            $rep = Join-Path $Global:WXDriverDir 'HPIA'
            Invoke-WXNative $cli[0].FullName @('/Operation:Analyze', '/Action:Install', '/Selection:All', '/Category:Drivers', '/Silent', '/Noninteractive', "/ReportFolder:$rep\Informe", "/SoftpaqDownloadFolder:$rep\Paquetes") | Out-Null
        }
    }
    Save-WXDriverRecord $Item.Id (Get-Date -Format 'yyyy-MM-dd')
    $true
}

function Invoke-WXOfficialDrivers {
    # Instala los elementos del plan. Devuelve @{ Reboot; Manual = @(items que requieren la web) }
    param([object[]]$Items)
    $reboot = $false; $manual = @(); $i = 0
    $todo = @(@($Items | Where-Object { $_.Selected -and $_.Method -ne 'Catalog' }) + @($Items | Where-Object { $_.Selected -and $_.Method -eq 'Catalog' }))
    if (-not $todo.Count) { Write-WXLog 'No hay controladores seleccionados.' 'OK' }
    foreach ($it in $todo) {
        $i++
        Write-WXLog "[$i/$($todo.Count)] $($it.Vendor) · $($it.Category): $($it.Name) $(if ($it.Available) { "→ $($it.Available)" })" 'STEP'
        try {
            switch ($it.Method) {
                'NvidiaExe' { if (Install-WXNvidiaDriver $it) { $reboot = $true } }
                'AsusPkg'   { if (Install-WXAsusPackage $it) { $reboot = $true } }
                'Catalog'   { if (Install-WXCatalogDriver $it) { $reboot = $true } }
                { $_ -in 'DellCli', 'LenovoCli', 'HpCli' } { if (Install-WXOemDrivers $it) { $reboot = $true } }
                'Tool'      { if (Install-WXWingetTool $it.ToolId $it.ToolSource) { Write-WXLog "   $($it.Vendor): herramienta oficial instalada." 'OK' }; $manual += $it }
                default     { $manual += $it }
            }
        } catch { Write-WXLog "   $($it.Name): $($_.Exception.Message)" 'ERROR' }
        Repair-WXExplorer   # instaladores de controladores (NVIDIA, audio...) también pueden cerrarlo
    }
    if ($Global:WXSync) { $Global:WXSync.UpdSummary = $null }
    Write-WXLog "Controladores oficiales: terminado$(if ($reboot) { ' · hace falta REINICIAR' })." 'OK'
    if ($todo.Count) { Clear-WXInstallerLeftovers | Out-Null }
    [pscustomobject]@{ Reboot = $reboot; Manual = $manual; DriverResult = $true }
}

# ---------------------------------------------------------------------
#  Limpieza: tras instalar, los instaladores ya no sirven
#  (pnputil copia cada controlador al almacén de Windows y los programas
#  quedan instalados; las descargas solo ocupan espacio)
# ---------------------------------------------------------------------
function Clear-WXInstallerLeftovers {
    $targets = @(
        @{ Path = $Global:WXDriverDir; Name = 'controladores descargados y extraídos' }
        @{ Path = 'C:\NVIDIA'; Name = 'carpeta de extracción del instalador de NVIDIA' }
        @{ Path = 'C:\AMD'; Name = 'carpeta de extracción del instalador de AMD' }
        @{ Path = 'C:\SWSetup'; Name = 'paquetes descargados por HP Image Assistant' }
        @{ Path = (Join-Path $env:TEMP 'WinGet'); Name = 'instaladores temporales de winget' }
        @{ Path = (Join-Path $env:LOCALAPPDATA 'Temp\WinGet'); Name = 'instaladores temporales de winget' }
    )
    $total = 0L
    foreach ($tg in $targets) {
        $path = $tg.Path
        if (-not $path -or -not (Test-Path -LiteralPath $path)) { continue }
        $size = (Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        if (-not $size) { continue }
        # Solo el contenido: la carpeta de WinX se conserva vacía
        foreach ($i in @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $i.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        if ($path -match '^C:\\(NVIDIA|AMD)$') { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue }
        $left = (Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        $freed = [int64]$size - [int64]$left
        if ($freed -gt 0) { Write-WXLog ("   Eliminado: {0} ({1})" -f $tg.Name, (Format-WXSize $freed)) 'VERB'; $total += $freed }
    }
    if ($total) { Write-WXLog ("Instaladores y paquetes ya usados eliminados: {0} liberados." -f (Format-WXSize $total)) 'OK' }
    $stuck = (Get-ChildItem -LiteralPath $Global:WXDriverDir -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($stuck -gt 1MB) { Write-WXLog ("No se pudieron borrar {0} de instaladores (en uso o sin permisos): se reintentará en la próxima limpieza." -f (Format-WXSize $stuck)) 'WARN' }
    $total
}
