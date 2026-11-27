# =====================================================================
#  WinX - Controladores DISPOSITIVO A DISPOSITIVO (fabricante del chip)
#
#  Para cada componente (red, Wi-Fi, audio, Bluetooth, chipset, USB,
#  almacenamiento...) se identifica el fabricante REAL del chip (Intel,
#  Realtek, AMD, Broadcom, Qualcomm, MediaTek...) por su ID de hardware y se
#  busca su controlador más reciente en el Catálogo de Microsoft Update,
#  donde cada fabricante publica sus controladores certificados.
#
#  Solo se acepta un paquete si:
#   1. Viene del catálogo (.cab con firma válida de Microsoft y SHA-1 que
#      coincide con el de su URL).
#   2. El INF lo publica el fabricante del chip (Provider), no Microsoft.
#   3. Los binarios (.sys/.dll) están firmados por ese mismo fabricante.
#   4. El INF incluye el ID exacto de ESTE dispositivo.
#   5. Es más nuevo que el instalado (o el actual es genérico de Microsoft).
# =====================================================================

$Global:WXCatalogBase = 'https://www.catalog.update.microsoft.com'

# ID de fabricante (PCI VEN_ / USB VID_ / HDAUDIO VEN_) -> nombre y patrón de firma
$Global:WXChipVendors = @{
    '8086' = @('Intel', 'Intel');                 '8087' = @('Intel', 'Intel')
    '10EC' = @('Realtek', 'Realtek');             '0BDA' = @('Realtek', 'Realtek')
    '1022' = @('AMD', 'Advanced Micro Devices|\bAMD\b'); '1002' = @('AMD', 'Advanced Micro Devices|\bAMD\b')
    '14E4' = @('Broadcom', 'Broadcom');           '0A5C' = @('Broadcom', 'Broadcom')
    '168C' = @('Qualcomm', 'Qualcomm|Atheros');   '17CB' = @('Qualcomm', 'Qualcomm');   '0CF3' = @('Qualcomm', 'Qualcomm|Atheros'); '1969' = @('Qualcomm', 'Qualcomm|Atheros|Killer')
    '14C3' = @('MediaTek', 'MediaTek');           '0E8D' = @('MediaTek', 'MediaTek')
    '1B21' = @('ASMedia', 'ASMedia');             '1912' = @('Renesas', 'Renesas')
    '11AB' = @('Marvell', 'Marvell');             '1B4B' = @('Marvell', 'Marvell');     '1D6A' = @('Marvell/Aquantia', 'Aquantia|Marvell')
    '144D' = @('Samsung', 'Samsung');             '15B7' = @('Western Digital', 'Western Digital|SanDisk'); '1987' = @('Phison', 'Phison')
    '126F' = @('Silicon Motion', 'Silicon Motion'); '1E0F' = @('KIOXIA', 'KIOXIA|Toshiba'); '1179' = @('Toshiba', 'Toshiba|KIOXIA')
    '1106' = @('VIA', 'VIA');                     '1B73' = @('Fresco Logic', 'Fresco');  '14F1' = @('Synaptics/Conexant', 'Synaptics|Conexant')
    '06CB' = @('Synaptics', 'Synaptics');         '1217' = @('O2Micro', 'O2Micro');      '1524' = @('ENE', 'ENE')
}

$Global:WXDeviceClassLabels = @{
    NET = 'Red'; MEDIA = 'Audio'; BLUETOOTH = 'Bluetooth'; DISPLAY = 'Gráficos'; SYSTEM = 'Chipset / sistema'; HDC = 'Almacenamiento'; SCSIADAPTER = 'Almacenamiento'
    USB = 'USB'; CAMERA = 'Cámara'; IMAGE = 'Cámara / escáner'; BIOMETRIC = 'Huella / biometría'; SENSOR = 'Sensores'; MOUSE = 'Panel táctil'; HIDCLASS = 'Entrada'
    SDHOST = 'Lector de tarjetas'; SECURITYDEVICES = 'Seguridad (TPM)'; EXTENSION = 'Extensión'; SOFTWARECOMPONENT = 'Componente'; FIRMWARE = 'Firmware'
}
$Global:WXDeviceClasses = 'NET', 'MEDIA', 'BLUETOOTH', 'DISPLAY', 'SYSTEM', 'HDC', 'SCSIADAPTER', 'USB', 'CAMERA', 'IMAGE', 'BIOMETRIC', 'SENSOR', 'SDHOST', 'MOUSE'

# ---------------------------------------------------------------------
#  Inventario de dispositivos con su fabricante real
# ---------------------------------------------------------------------
function Get-WXDeviceKey([string]$Id) {
    # Forma corta para buscar en el catálogo (sin SUBSYS/REV)
    if ($Id -match '^(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})') { return $Matches[1] }
    if ($Id -match '^(HDAUDIO\\FUNC_\d\d&VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})') { return $Matches[1] }
    if ($Id -match '^(USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})') { return $Matches[1] }
    if ($Id -match '^(ACPI\\[0-9A-Z]{3,8})') { return $Matches[1] }
    $null
}

function Get-WXDeviceInventory {
    $drv = @{}
    foreach ($d in @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue)) { if ($d.DeviceID) { $drv["$($d.DeviceID)".ToUpper()] = $d } }
    foreach ($e in @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)) {
        $id = "$($e.PNPDeviceID)".ToUpper()
        if ($id -notmatch '^(PCI|HDAUDIO|USB|ACPI)\\') { continue }
        $cls = "$($e.PNPClass)".ToUpper()
        $missing = [int]$e.ConfigManagerErrorCode -eq 28
        if (-not $missing -and $cls -notin $Global:WXDeviceClasses) { continue }
        if ($id -like 'ACPI\*' -and -not $missing) { continue }          # ACPI: solo si le falta el controlador
        if ($id -match 'VEN_10DE|VID_0955') { continue }                  # NVIDIA: lo gestiona su API oficial
        if ($cls -eq 'USB' -and "$($e.Name)" -match 'Hub|Compuesto|Composite|Generic|genérico') { continue }
        $key = Get-WXDeviceKey $id
        if (-not $key) { continue }
        $vid = if ($key -match '(VEN|VID)_([0-9A-F]{4})') { $Matches[2] } else { '' }
        $d = $drv[$id]
        [pscustomobject]@{
            Id = $id; Key = $key; Name = "$($e.Name)"; Class = $cls; VendorId = $vid
            Vendor = $(if ($Global:WXChipVendors.ContainsKey($vid)) { $Global:WXChipVendors[$vid][0] } else { '' })
            Ids = @(@($e.HardwareID) + @($e.CompatibleID) | Where-Object { $_ } | ForEach-Object { "$_".ToUpper() })
            Version = $(if ($d) { "$($d.DriverVersion)" } else { '' }); Provider = $(if ($d) { "$($d.DriverProviderName)" } else { '' })
            Missing = $missing
        }
    }
}

# ---------------------------------------------------------------------
#  Catálogo de Microsoft Update
# ---------------------------------------------------------------------
function Get-WXBuildFromRelease([string]$Text) {
    $map = @{ '21H2' = 22000; '22H2' = 22621; '23H2' = 22631; '24H2' = 26100; '25H2' = 26200; '26H1' = 28000; '26H2' = 28000 }
    if ($Text -match 'Windows 11[^,]*version (\d\dH\d)') { if ($map.ContainsKey($Matches[1])) { return $map[$Matches[1]] } }
    if ($Text -match 'Windows 11') { return 22000 }
    if ($Text -match 'Windows 10') { return 10240 }
    99999
}

function Search-WXDriverCatalog([string]$Query) {
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $cacheDir = Join-Path $Global:WXDataDir 'cache\catalogo'
    if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force -ErrorAction SilentlyContinue | Out-Null }
    $cache = Join-Path $cacheDir (($Query -replace '[^\w&]', '_') + '.html')
    $html = $null
    if ((Test-Path -LiteralPath $cache) -and ((Get-Date) - (Get-Item -LiteralPath $cache).LastWriteTime).TotalHours -lt 2) { $html = [IO.File]::ReadAllText($cache) }
    for ($try = 1; -not $html -and $try -le 3; $try++) {
        $r = (Invoke-WebRequest "$Global:WXCatalogBase/Search.aspx?q=$([uri]::EscapeDataString($Query))" -UseBasicParsing -TimeoutSec 40 -ErrorAction Stop).Content
        # Página válida: tabla de resultados o el aviso "sin resultados". Cualquier otra cosa es un fallo del servidor.
        if ($r -match 'catalogBody_updateMatches|did not find any results') { $html = $r; try { [IO.File]::WriteAllText($cache, $r) } catch {} }   # sin caché también vale
        elseif ($try -lt 3) { Start-Sleep -Seconds (3 * $try) }
    }
    if (-not $html) { throw 'el catálogo de Microsoft no respondió correctamente (posible límite de consultas)' }
    $build = [int](Get-CimInstance Win32_OperatingSystem).BuildNumber
    foreach ($m in [regex]::Matches($html, '(?s)<tr id="([0-9a-f\-]{36})_R\d+".*?</tr>')) {
        $row = $m.Value; $guid = $m.Groups[1].Value
        $cell = { param($n) [System.Net.WebUtility]::HtmlDecode(([regex]::Match($row, "(?s)id=""${guid}_C${n}_R\d+""[^>]*>(.*?)</td>").Groups[1].Value -replace '<[^>]+>', ' ' -replace '\s+', ' ').Trim()) }
        $title = & $cell 1; $prod = & $cell 2; $class = & $cell 3; $date = & $cell 4; $ver = & $cell 5
        $size = [regex]::Match($row, "${guid}_originalSize"">(\d+)<").Groups[1].Value
        if ($title -match 'ARM64' -or $prod -match 'ARM64') { continue }
        if ($prod -notmatch 'Windows 1[01]') { continue }                    # solo cliente Windows 10/11 (no Server)
        $min = Get-WXBuildFromRelease $prod
        if ($min -gt $build) { continue }
        [pscustomobject]@{ UpdateId = $guid; Title = $title; Products = $prod; Classification = $class; Date = $date; Version = $ver; V = (ConvertTo-WXVer $ver); Size = [int64]("0$size") }
    }
}

function Get-WXCatalogDownloadUrls([string]$UpdateId) {
    $body = 'updateIDs=' + [uri]::EscapeDataString("[{`"size`":0,`"languages`":`"`",`"uidInfo`":`"$UpdateId`",`"updateID`":`"$UpdateId`"}]")
    $r = Invoke-WebRequest "$Global:WXCatalogBase/DownloadDialog.aspx" -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -UseBasicParsing -TimeoutSec 40 -ErrorAction Stop
    @([regex]::Matches($r.Content, "downloadInformation\[\d+\]\.files\[\d+\]\.url\s*=\s*'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
}

# ---------------------------------------------------------------------
#  Plan por dispositivo
# ---------------------------------------------------------------------
function Get-WXDeviceDriverItems {
    $devs = @(Get-WXDeviceInventory)
    $groups = $devs | Group-Object Key
    Write-WXLog "Dispositivos analizados: $($devs.Count) ($(@($groups).Count) modelos distintos de chip). Buscando el controlador del fabricante de cada uno..." 'STEP'
    $n = 0; $failed = 0
    $records = Get-WXDriverRecord
    # Consultas al catálogo en paralelo (4 a la vez: más provoca el límite de consultas del servidor)
    $groups = @($groups)
    $found = if ($groups.Count) {
        Invoke-WXParallel -Items @($groups | ForEach-Object { $_.Name }) -Throttle 4 -Action {
            param($q)
            try { Search-WXDriverCatalog $q } catch { [pscustomobject]@{ WXError = $_.Exception.Message } }
        }
    } else { @{} }
    $gi = -1
    foreach ($g in $groups) {
        $n++; $gi++
        $first = $g.Group[0]
        $vendor = $first.Vendor
        Write-WXLog ("   [{0}/{1}] {2} · {3}" -f $n, $groups.Count, $first.Name, $g.Name) 'VERB'
        $rows = @($found[$gi])
        $err = @($rows | Where-Object { $_.PSObject.Properties['WXError'] })[0]
        if ($err) { $failed++; Write-WXLog "   Catálogo ($($g.Name)): $($err.WXError)" 'WARN'; continue }
        # Controladores base del fabricante del chip (no extensiones/componentes de OEM, no "Microsoft")
        $rows = @($rows | Where-Object { $_.V -and $_.Title -notmatch 'Extension|SoftwareComponent|Software Component|^Microsoft' })
        if ($vendor) { $rx = $Global:WXChipVendors[$first.VendorId][1]; $rows = @($rows | Where-Object { $_.Title -match $rx }) }
        $installed = @($g.Group | ForEach-Object { ConvertTo-WXVer $_.Version } | Where-Object { $_ } | Sort-Object | Select-Object -First 1)[0]
        $generic = @($g.Group | Where-Object { $_.Provider -match '^Microsoft' -or $_.Missing -or -not $_.Version }).Count -gt 0
        $label = if ($Global:WXDeviceClassLabels.ContainsKey($first.Class)) { $Global:WXDeviceClassLabels[$first.Class] } else { $first.Class }
        if ($first.Class -eq 'NET' -and $first.Name -match 'Wi-?Fi|Wireless|WLAN|802\.11') { $label = 'Wi-Fi' }
        if (-not $rows.Count) {
            if (@($g.Group | Where-Object { $_.Missing }).Count) {
                [pscustomobject]@{ Id = "dev.$($g.Name)"; Vendor = $(if ($vendor) { $vendor } else { 'Desconocido' }); Category = $label; Name = "$($first.Name) (sin controlador)"; Installed = ''; Available = ''
                    Status = 'Manual'; Method = 'Web'; Url = "$Global:WXCatalogBase/Search.aspx?q=$([uri]::EscapeDataString($g.Name))"; Sha256 = ''; Size = ''
                    Note = "Ningún fabricante ha publicado un controlador para $($g.Name). Busca el modelo en la web de su fabricante."; Selected = $false; Reboot = $false; Devices = @($g.Group.Id) }
            }
            continue
        }
        $best = $rows | Sort-Object @{ E = { $_.V }; Descending = $true }, @{ E = { Get-WXBuildFromRelease $_.Products }; Descending = $true } | Select-Object -First 1
        $alts = @($rows | Sort-Object @{ E = { $_.V }; Descending = $true } | Select-Object -ExpandProperty UpdateId -Unique | Select-Object -First 4)
        $pubVendor = if ($vendor) { $vendor } else { ($best.Title -split ' - | Driver| Net| Update')[0].Trim() }
        $status = if ($generic) { 'Instalar' } elseif (-not $installed -or $best.V -gt $installed) { 'Actualizar' } else { 'Al día' }
        # Ya se comprobó que esta versión no incluye el ID exacto de este dispositivo: no aplicable
        $na = $records.PSObject.Properties["na.dev.$($g.Name)"]
        if ($status -ne 'Al día' -and $na -and "$($na.Value.Version)" -eq "$($best.Version)") { Write-WXLog "   $($first.Name): la versión $($best.Version) no aplica a este dispositivo o Windows prefiere la actual (comprobado); se omite." 'VERB'; continue }
        # Instalado por WinX pero el dispositivo aún usa el anterior hasta reiniciar
        $done = $records.PSObject.Properties["dev.$($g.Name)"]
        $pendingReboot = $status -ne 'Al día' -and $done -and (ConvertTo-WXVer "$($done.Value.Version)") -ge $best.V
        [pscustomobject]@{
            Id = "dev.$($g.Name)"; Vendor = $pubVendor; Category = $label; Name = $first.Name + $(if ($g.Count -gt 1) { " (x$($g.Count))" } else { '' })
            Installed = $(if ($installed) { "$installed" -replace '(\.0)+$', '' } else { '' }); Available = "$($best.Version)"; Status = $(if ($pendingReboot) { 'Al día' } else { $status })
            Method = 'Catalog'; Url = "$Global:WXCatalogBase/Search.aspx?q=$([uri]::EscapeDataString($g.Name))"; UpdateIds = $alts; Sha256 = ''
            Size = $(if ($best.Size) { Format-WXSize ([double]$best.Size) } else { '' }); Selected = ($status -ne 'Al día' -and -not $pendingReboot); Reboot = $true
            Note = ("Publicado por $pubVendor el $($best.Date) · $($best.Title)" + $(if ($pendingReboot) { " · YA INSTALADO ($($done.Value.Version)): se activa al reiniciar" } elseif ($generic) { ' · ahora usa un controlador genérico o no tiene' } else { '' }))
            Devices = @($g.Group.Id); HwIds = @($g.Group | ForEach-Object { $_.Ids } | Select-Object -Unique); VendorRx = $(if ($vendor) { $Global:WXChipVendors[$first.VendorId][1] } else { '' })
        }
    }
    if ($failed) { Write-WXLog "El catálogo no respondió para $failed de $(@($groups).Count) chips: esos NO se han podido comprobar (vuelve a analizar en unos minutos)." 'WARN' }
}

# ---------------------------------------------------------------------
#  Verificación e instalación de un paquete del catálogo
# ---------------------------------------------------------------------
function Get-WXInfProvider([string]$InfPath) {
    $t = [IO.File]::ReadAllText($InfPath)
    $p = [regex]::Match($t, '(?im)^\s*Provider\s*=\s*(.+?)\s*(;.*)?$').Groups[1].Value.Trim()
    if ($p -match '^%(.+)%$') {
        # El valor real está en la sección [Strings] (la no localizada)
        $k = [regex]::Escape($Matches[1])
        $strings = [regex]::Match($t, '(?is)^\s*\[Strings\]\s*$(.*?)(?=^\s*\[|\z)', 'Multiline').Groups[1].Value
        $v = [regex]::Match($strings, "(?im)^\s*$k\s*=\s*`"?([^`"\r\n;]+)").Groups[1].Value.Trim()
        if ($v) { $p = $v }
    }
    $p.Trim('"')
}

function Test-WXInfMatchesDevice([string]$InfPath, [string[]]$HwIds) {
    $t = [IO.File]::ReadAllText($InfPath).ToUpper()
    $ids = [regex]::Matches($t, '\b(PCI|HDAUDIO|USB|ACPI|BTH|BTHENUM|HID|INTELAUDIO)\\[^\s,;"]+') | ForEach-Object { $_.Value.TrimEnd('\') }
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($i in $ids) { [void]$set.Add($i) }
    foreach ($h in $HwIds) { if ($set.Contains($h)) { return $true } }
    $false
}

function Install-WXCatalogDriver($Item, [switch]$DryRun) {
    # Puede que otra fuente (ASUS, Dell...) ya lo haya actualizado en esta misma pasada
    $now = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue | Where-Object { @($Item.Devices) -contains "$($_.DeviceID)".ToUpper() })
    $cur = @($now | ForEach-Object { ConvertTo-WXVer $_.DriverVersion } | Sort-Object | Select-Object -First 1)[0]
    $isGeneric = @($now | Where-Object { "$($_.DriverProviderName)" -match '^Microsoft' }).Count -gt 0
    if ($cur -and -not $isGeneric -and $cur -ge (ConvertTo-WXVer $Item.Available)) { Write-WXLog "   Ya tiene la versión ${cur}: nada que hacer." 'OK'; return $false }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $anyMatch = $false
    foreach ($uid in @($Item.UpdateIds)) {
        $urls = @(Get-WXCatalogDownloadUrls $uid | Where-Object { $_ -match '\.cab$' -and $seen.Add($_) })
        if (-not $urls.Count) { continue }   # mismo paquete que uno ya probado
        if (-not $urls.Count) { Write-WXLog "   El catálogo no devolvió archivos para $uid." 'WARN'; continue }
        $dir = Join-Path $Global:WXDriverDir "catalogo\$uid"
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        foreach ($u in $urls) {
            $file = ([Uri]$u).Segments[-1]
            $sha1 = [regex]::Match($file, '_([0-9a-f]{40})\.cab$').Groups[1].Value
            $cached = Join-Path $Global:WXDriverDir $file
            if ($sha1 -and (Test-Path -LiteralPath $cached) -and (Get-FileHash -LiteralPath $cached -Algorithm SHA1).Hash -eq $sha1.ToUpper()) { $cab = $cached; Write-WXLog "   Ya descargado: $file" 'VERB' }
            else { $cab = Save-WXDriverFile -Url $u -FileName $file -AllowedHost '(^|\.)(windowsupdate\.com|download\.microsoft\.com|delivery\.mp\.microsoft\.com)$' }
            # 1) Integridad y origen: SHA-1 del nombre del archivo y firma de Microsoft en el .cab
            if ($sha1 -and (Get-FileHash -LiteralPath $cab -Algorithm SHA1).Hash -ne $sha1.ToUpper()) { Remove-Item -LiteralPath $cab -Force; throw 'El SHA-1 del paquete no coincide con el del catálogo.' }
            $sig = Get-AuthenticodeSignature -LiteralPath $cab
            if ($sig.Status -ne 'Valid' -or "$($sig.SignerCertificate.Subject)" -notmatch 'O=Microsoft Corporation') { throw 'El paquete no tiene la firma válida del catálogo de Microsoft.' }
            Write-WXLog '   Paquete del catálogo verificado (SHA-1 y firma de certificación de Microsoft).' 'OK'
            & "$env:SystemRoot\System32\expand.exe" -F:* $cab $dir | Out-Null
        }
        # 2) INF que incluya el ID exacto de este dispositivo
        $infs = @(Get-ChildItem -LiteralPath $dir -Filter *.inf -Recurse -File | Where-Object { Test-WXInfMatchesDevice $_.FullName @($Item.HwIds) })
        if (-not $infs.Count) { Write-WXLog '   Este paquete no incluye el ID exacto del dispositivo: se prueba el siguiente.' 'VERB'; continue }
        $anyMatch = $true
        foreach ($inf in $infs) {
            # 3) Publicado por el fabricante del chip (no por Microsoft)
            $prov = Get-WXInfProvider $inf.FullName
            if (-not $prov -or $prov -match '^Microsoft') { Write-WXLog "   $($inf.Name): proveedor '$prov' no es el fabricante del chip; descartado." 'WARN'; continue }
            if ($Item.VendorRx -and $prov -notmatch $Item.VendorRx) { Write-WXLog "   $($inf.Name): proveedor '$prov' no coincide con el fabricante del chip ($($Item.Vendor)); descartado." 'WARN'; continue }
            # 4) Binarios firmados por ese mismo fabricante
            # (con -LiteralPath, -Include se ignora: se filtra por extensión a mano para no confundir .cat/.inf con binarios)
            $bins = @(Get-ChildItem -LiteralPath $inf.DirectoryName -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.sys', '.dll' })
            if ($bins.Count) {
                $signers = @($bins | ForEach-Object { $s = Get-AuthenticodeSignature -LiteralPath $_.FullName; if ($s.Status -eq 'Valid') { [regex]::Match("$($s.SignerCertificate.Subject)", 'CN=([^,]+)').Groups[1].Value } } | Where-Object { $_ } | Select-Object -Unique)
                $rx = if ($Item.VendorRx) { $Item.VendorRx } else { [regex]::Escape(($prov -split '\s')[0]) }
                $own = @($signers | Where-Object { $_ -match $rx })
                if (-not $own.Count) { Write-WXLog "   $($inf.Name): los binarios no están firmados por $($Item.Vendor) (firmantes: $($signers -join ', ')); descartado." 'WARN'; continue }
                Write-WXLog "   Binarios firmados por: $($own -join ', ')" 'OK'
            } else { Write-WXLog "   $($inf.Name): paquete solo INF publicado por $prov." 'VERB' }
            $ver = [regex]::Match([IO.File]::ReadAllText($inf.FullName), '(?im)^\s*DriverVer\s*=\s*[^,]+,\s*([\d\.]+)').Groups[1].Value
            if ($DryRun) { Write-WXLog "   [SIMULACIÓN] Se instalaría $($inf.Name) · $prov $ver (verificaciones superadas)." 'OK'; return $true }
            Write-WXLog "   Instalando $($inf.Name) · $prov $ver" 'STEP'
            $code = Invoke-WXNative "$env:SystemRoot\System32\pnputil.exe" @('/add-driver', $inf.FullName, '/install')
            if ($code -in 0, 3010, 1641) { Write-WXLog "   $($Item.Name): controlador $prov $ver instalado." 'OK'; Save-WXDriverRecord $Item.Id $ver; return $true }
            if ($code -eq 259) {
                # Windows prefiere el controlador actual (igual o mejor clasificado): no tiene sentido volver a proponerlo
                Save-WXDriverRecord "na.$($Item.Id)" $Item.Available
                Write-WXLog '   Windows ya tenía este controlador o uno mejor para el dispositivo: no se volverá a proponer esta versión.' 'OK'; return $false
            }
            Write-WXLog "   pnputil terminó con código $code." 'WARN'
        }
    }
    if (-not $anyMatch) {
        # Ningún paquete del fabricante es para ESTE dispositivo exacto: se recuerda para no volver a proponerlo con esa versión
        Save-WXDriverRecord "na.$($Item.Id)" $Item.Available
        Write-WXLog "   Ningún paquete de $($Item.Vendor) incluye el ID exacto de $($Item.Name): no es aplicable a tu equipo (no se volverá a proponer hasta que haya una versión nueva)." 'OK'
        return $false
    }
    Write-WXLog "   No se encontró un paquete válido del fabricante para $($Item.Name)." 'WARN'
    $false
}
