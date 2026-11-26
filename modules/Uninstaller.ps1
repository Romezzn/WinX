# =====================================================================
#  WinX - Desinstalador avanzado (estilo Revo / IObit)
#  1. Lista programas Win32 (registro) y apps de la Tienda
#  2. Ejecuta el desinstalador oficial (normal o silencioso)
#  3. Busca restos: carpetas, accesos directos, claves de registro,
#     servicios y tareas programadas
#  4. Elimina los restos marcados: carpetas a la Papelera y copia .reg
#     de cada clave antes de borrarla
# =====================================================================

$Global:WXProtectedNames = @(
    'Microsoft', 'Windows', 'Common Files', 'Microsoft Shared', 'Internet Explorer', 'Windows Defender', 'Windows NT',
    'WindowsApps', 'WindowsPowerShell', 'Packages', 'Temp', 'Programs', 'Microsoft.NET', 'dotnet', 'Package Cache',
    'Reference Assemblies', 'MSBuild', 'Windows Kits', 'Uninstall Information', 'Application Data', 'Start Menu',
    'Desktop', 'Documents', 'Intel', 'AMD', 'NVIDIA', 'NVIDIA Corporation', 'Realtek', 'Google', 'Mozilla', 'Adobe',
    'Classes', 'Policies', 'WOW6432Node', 'RegisteredApplications', 'Clients', 'ODBC', 'Wow6432Node', 'Software',
    'Default', 'Public', 'All Users', 'Users', 'ProgramData', 'System32', 'SysWOW64', 'Startup', 'Accessories',
    'Administrative Tools', 'Maintenance', 'System Tools', 'Windows Tools', 'Accessibility', 'Steam', 'steamapps'
)

function Get-WXInstalledPrograms {
    param([switch]$IncludeStore)
    $roots = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Scope = 'Equipo (64 bits)' }
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Scope = 'Equipo (32 bits)' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'; Scope = 'Usuario' }
    )
    $seen = @{}
    $list = @(foreach ($root in $roots) {
        foreach ($key in @(Get-ChildItem -LiteralPath $root.Path -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            if (-not $p -or -not $p.DisplayName) { continue }
            if ($p.SystemComponent -eq 1 -or $p.ParentKeyName -or $p.ReleaseType -match 'Update|Hotfix|Security') { continue }
            if (-not $p.UninstallString -and -not $p.QuietUninstallString) { continue }
            $dedupe = "$($p.DisplayName)|$($p.DisplayVersion)"
            if ($seen.ContainsKey($dedupe)) { continue }
            $seen[$dedupe] = $true
            $date = ''
            if ("$($p.InstallDate)" -match '^(\d{4})(\d{2})(\d{2})$') { $date = "$($Matches[1])-$($Matches[2])-$($Matches[3])" }
            $size = 0.0
            if ($p.EstimatedSize) { try { $size = [math]::Round([double]$p.EstimatedSize / 1024, 1) } catch {} }
            [pscustomobject]@{
                Name                 = "$($p.DisplayName)".Trim()
                Version              = "$($p.DisplayVersion)"
                Publisher            = "$($p.Publisher)".Trim()
                SizeMB               = $size
                InstallDate          = $date
                Kind                 = 'Win32'
                Scope                = $root.Scope
                UninstallString      = "$($p.UninstallString)"
                QuietUninstallString = "$($p.QuietUninstallString)"
                InstallLocation      = "$($p.InstallLocation)".Trim().Trim('"').TrimEnd('\')
                RegKey               = $key.Name
                PackageFullName      = ''
                IconPath             = (Get-WXProgramIconPath $p $key.PSChildName)
            }
        }
    })
    if ($IncludeStore) {
        $list += foreach ($a in @(Get-AppxPackage -ErrorAction SilentlyContinue)) {
            if ($a.IsFramework -or $a.NonRemovable -or $a.SignatureKind -eq 'System' -or $a.IsResourcePackage) { continue }
            $pub = if ($a.Publisher -match 'CN=([^,]+)') { $Matches[1] } else { $a.Publisher }
            [pscustomobject]@{
                Name = $a.Name; Version = "$($a.Version)"; Publisher = $pub; SizeMB = 0.0; InstallDate = ''
                Kind = 'Tienda'; Scope = 'Usuario'; UninstallString = ''; QuietUninstallString = ''
                InstallLocation = "$($a.InstallLocation)"; RegKey = ''; PackageFullName = $a.PackageFullName
                IconPath = (Get-WXAppxLogo $a.InstallLocation)
            }
        }
    }
    $list | Sort-Object Name
}

function Get-WXProgramIconPath {
    # Orden: DisplayIcon -> icono del producto MSI -> ejecutable del desinstalador
    param($Props, [string]$KeyName)
    if ($Props.DisplayIcon) { return "$($Props.DisplayIcon)" }
    if ($KeyName -match '^\{([0-9A-Fa-f]{8})-([0-9A-Fa-f]{4})-([0-9A-Fa-f]{4})-([0-9A-Fa-f]{4})-([0-9A-Fa-f]{12})\}$') {
        # GUID "empaquetado" que usa Windows Installer en Classes\Installer\Products
        $swap = { param($s) -join (0..($s.Length / 2 - 1) | ForEach-Object { $s.Substring($_ * 2 + 1, 1) + $s.Substring($_ * 2, 1) }) }
        $packed = (-join $Matches[1][7..0]) + (-join $Matches[2][3..0]) + (-join $Matches[3][3..0]) + (& $swap $Matches[4]) + (& $swap $Matches[5])
        $pi = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Classes\Installer\Products\$packed" -ErrorAction SilentlyContinue).ProductIcon
        if ($pi) { return "$pi" }
    }
    $u = "$($Props.UninstallString)"
    if ($u -and $u -notmatch 'msiexec') { return (Split-WXCommandLine $u)[0] }
    ''
}

function Get-WXAppxLogo {
    # Devuelve la ruta del logotipo PNG de una app de la Tienda (elige la variante de escala más pequeña)
    param([string]$InstallLocation)
    try {
        $manifest = Join-Path $InstallLocation 'AppxManifest.xml'
        if (-not (Test-Path -LiteralPath $manifest)) { return '' }
        $m = [regex]::Match([IO.File]::ReadAllText($manifest), '<(?:\w+:)?Logo>([^<]+)</(?:\w+:)?Logo>')
        if (-not $m.Success) { return '' }
        $rel = $m.Groups[1].Value
        $full = Join-Path $InstallLocation $rel
        if (Test-Path -LiteralPath $full) { return $full }
        $dir = Split-Path $full -Parent
        $base = [IO.Path]::GetFileNameWithoutExtension($full)
        $cand = Get-ChildItem -LiteralPath $dir -Filter "$base*.png" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch 'contrast' } | Sort-Object Length | Select-Object -First 1
        if ($cand) { return $cand.FullName }
    } catch {}
    ''
}

function Split-WXCommandLine {
    param([string]$Command)
    $c = [Environment]::ExpandEnvironmentVariables($Command.Trim())
    if ($c.StartsWith('"')) {
        $end = $c.IndexOf('"', 1)
        if ($end -gt 0) { return @($c.Substring(1, $end - 1), $c.Substring($end + 1).Trim()) }
    }
    $m = [regex]::Match($c, '^(.+?\.(exe|cmd|bat))(\s+.*)?$', 'IgnoreCase')
    if ($m.Success) { return @($m.Groups[1].Value, $m.Groups[3].Value.Trim()) }
    return @($c, '')
}

function Invoke-WXProgramUninstall {
    param([Parameter(Mandatory)]$Program, [switch]$Silent)
    Write-WXLog "Desinstalando $($Program.Name) $($Program.Version)" 'STEP'

    if ($Program.Kind -eq 'Tienda') {
        try { Remove-AppxPackage -Package $Program.PackageFullName -ErrorAction Stop; Write-WXLog 'App de la Tienda eliminada.' 'OK' }
        catch { Write-WXLog "No se pudo eliminar: $($_.Exception.Message)" 'ERROR' }
        return
    }

    $cmd = if ($Silent -and $Program.QuietUninstallString) { $Program.QuietUninstallString } else { $Program.UninstallString }
    if (-not $cmd) { $cmd = $Program.QuietUninstallString }
    if (-not $cmd) { Write-WXLog 'El programa no tiene desinstalador registrado. Usa "Forzar eliminación".' 'WARN'; return }

    $guid = [regex]::Match($cmd, '\{[0-9A-Fa-f\-]{36}\}').Value
    if ($cmd -match 'msiexec' -and $guid) {
        $exe = "$env:SystemRoot\System32\msiexec.exe"
        $argLine = "/X$guid" + $(if ($Silent) { ' /qn /norestart' } else { '' })
    } else {
        $exe, $argLine = Split-WXCommandLine $cmd
    }
    Write-WXLog "   $exe $argLine"
    try {
        $sp = @{ FilePath = $exe; Wait = $true; PassThru = $true; ErrorAction = 'Stop' }
        if ($argLine) { $sp.ArgumentList = $argLine }
        $proc = Start-Process @sp
        # Desinstaladores NSIS/Inno se copian a %TEMP% y siguen ejecutándose: esperar a que terminen
        $deadline = (Get-Date).AddMinutes(30)
        while ((Get-Date) -lt $deadline -and (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^(Au_|Un_A|Un_|unins\d{3}|_iu\d+)' })) { Start-Sleep -Seconds 1 }
        $code = $proc.ExitCode
        if ($code -in 0, 3010, 1641) { Write-WXLog "Desinstalador finalizado (código $code)." 'OK' }
        elseif ($code -eq 1605) { Write-WXLog 'El producto ya no estaba instalado (1605).' 'WARN' }
        elseif ($code -eq 1602) { Write-WXLog 'Desinstalación cancelada por el usuario.' 'WARN' }
        else { Write-WXLog "El desinstalador terminó con código $code." 'WARN' }
    } catch {
        Write-WXLog "No se pudo ejecutar el desinstalador: $($_.Exception.Message)" 'ERROR'
    }
}

function Test-WXProgramStillInstalled {
    param($Program)
    if ($Program.RegKey) { return (Test-Path -LiteralPath "Registry::$($Program.RegKey)") }
    return $false
}

function Get-WXCleanName([string]$s) {
    if (-not $s) { return $null }
    $s = $s -replace '\s*\((x64|x86|64-bit|32-bit|64 bits|32 bits|amd64|arm64)[^)]*\)', ''
    $s = $s -replace '\s+(x64|x86|64-bit|32-bit|amd64|arm64)\b', ''
    $s = $s -replace '\s+(version|versión|ver\.?)\s*\d.*$', ''
    $s = $s -replace '\s+[vV]?\d+([\.\-]\d+)+.*$', ''
    $s = $s -replace '\s*[\(\[].*?[\)\]]\s*$', ''
    $s.Trim(' ', '-', '_', ',', '.')
}

function Get-WXCleanPublisher([string]$s) {
    if (-not $s) { return $null }
    ($s -replace ',?\s*\b(Inc|Ltd|LLC|GmbH|Corp|Corporation|Co|S\.A|S\.L|SA|SL|Limited|Pty|AG|BV|s\.r\.o)\b\.?', '').Trim(' ', ',', '.')
}

function Test-WXSafePath {
    param([string]$Path, [string[]]$Roots)
    if (-not $Path) { return $false }
    $full = $Path.TrimEnd('\')
    if ($full.Length -lt 4) { return $false }
    if ($Roots -contains $full) { return $false }
    foreach ($bad in @($env:SystemRoot, "$env:SystemDrive\Users", $env:USERPROFILE, "$env:ProgramFiles\WindowsApps", "$env:ProgramFiles\Common Files", "${env:ProgramFiles(x86)}\Common Files")) {
        if ($bad -and ($full -eq $bad.TrimEnd('\') -or $full.StartsWith($env:SystemRoot, 'OrdinalIgnoreCase'))) { return $false }
    }
    $leaf = Split-Path $full -Leaf
    if ($Global:WXProtectedNames -contains $leaf) { return $false }
    return $true
}

function Find-WXLeftovers {
    param([Parameter(Mandatory)]$Program, [switch]$Force)
    Write-WXLog "Buscando restos de $($Program.Name)..." 'STEP'
    $results = New-Object System.Collections.ArrayList
    $seen = @{}
    function Add-Item($Kind, $Path, $Detail, $Size = 0.0) {
        if ($seen.ContainsKey("$Kind|$Path")) { return }
        $seen["$Kind|$Path"] = $true
        [void]$results.Add([pscustomobject]@{ Kind = $Kind; Path = $Path; Detail = $Detail; SizeMB = [math]::Round($Size, 1) })
    }

    $name = Get-WXCleanName $Program.Name
    $pub  = Get-WXCleanPublisher $Program.Publisher
    $names = @($name)
    if ($pub -and $name -match "^$([regex]::Escape($pub))\s+(.+)$") { $names += $Matches[1] }
    $names = @($names | Where-Object { $_ -and $_.Length -ge 3 -and $Global:WXProtectedNames -notcontains $_ } | Select-Object -Unique)
    if (-not $names) { Write-WXLog 'Nombre demasiado genérico para buscar restos con seguridad.' 'WARN'; return @() }

    $fsRoots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA,
        (Join-Path $env:LOCALAPPDATA 'Programs'), (Join-Path $env:USERPROFILE 'Documents'), $env:PUBLIC) |
        Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique

    $folderSize = {
        param($p)
        try { ((Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1MB } catch { 0 }
    }

    # --- Carpeta de instalación
    if ($Program.InstallLocation -and (Test-Path -LiteralPath $Program.InstallLocation) -and (Test-WXSafePath $Program.InstallLocation $fsRoots)) {
        Add-Item 'Carpeta' $Program.InstallLocation 'Carpeta de instalación' (& $folderSize $Program.InstallLocation)
    }

    # --- Carpetas por nombre / editor
    foreach ($root in $fsRoots) {
        foreach ($n in $names) {
            $candidates = @((Join-Path $root $n))
            if ($pub) { $candidates += (Join-Path (Join-Path $root $pub) $n) }
            foreach ($c in $candidates) {
                if ((Test-Path -LiteralPath $c -PathType Container) -and (Test-WXSafePath $c $fsRoots)) { Add-Item 'Carpeta' $c 'Datos/configuración' (& $folderSize $c) }
            }
            if ($n.Length -ge 4) {
                $pattern = [Management.Automation.WildcardPattern]::Escape($n) + '*'
                foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $pattern })) {
                    if (Test-WXSafePath $d.FullName $fsRoots) { Add-Item 'Carpeta' $d.FullName 'Coincidencia por nombre' (& $folderSize $d.FullName) }
                }
            }
        }
    }

    # --- Accesos directos (Menú Inicio y escritorios)
    $linkRoots = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs",
        [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory')) | Where-Object { $_ -and (Test-Path $_) }
    foreach ($lr in $linkRoots) {
        foreach ($n in $names) {
            $pattern = '*' + [Management.Automation.WildcardPattern]::Escape($n) + '*'
            foreach ($d in @(Get-ChildItem -LiteralPath $lr -Directory -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $pattern })) {
                if (Test-WXSafePath $d.FullName $linkRoots) { Add-Item 'Carpeta' $d.FullName 'Carpeta del Menú Inicio' }
            }
            foreach ($f in @(Get-ChildItem -LiteralPath $lr -Filter '*.lnk' -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -like $pattern })) {
                Add-Item 'Acceso directo' $f.FullName 'Acceso directo'
            }
        }
    }

    # --- Registro
    $hives = @('HKCU:\Software', 'HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node')
    foreach ($h in $hives) {
        foreach ($n in $names) {
            $keys = @("$h\$n")
            if ($pub) { $keys += "$h\$pub\$n" }
            foreach ($k in $keys) {
                if (Test-Path -LiteralPath $k) {
                    $leaf = Split-Path $k -Leaf
                    if ($Global:WXProtectedNames -notcontains $leaf) { Add-Item 'Registro' ((Get-Item -LiteralPath $k).Name) 'Configuración del programa' }
                }
            }
        }
    }
    if ($Program.RegKey -and (Test-Path -LiteralPath "Registry::$($Program.RegKey)")) {
        Add-Item 'Registro' $Program.RegKey 'Entrada de "Programas instalados"'
    }

    # --- Servicios que apuntan a la carpeta de instalación
    if ($Program.InstallLocation -and $Program.InstallLocation.Length -gt 10) {
        $loc = $Program.InstallLocation
        foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.PathName -and $_.PathName.IndexOf($loc, [StringComparison]::OrdinalIgnoreCase) -ge 0 })) {
            Add-Item 'Servicio' $s.Name "$($s.DisplayName) - $($s.PathName)"
        }
    }

    # --- Tareas programadas
    foreach ($n in $names | Where-Object { $_.Length -ge 4 }) {
        $pattern = '*' + [Management.Automation.WildcardPattern]::Escape($n) + '*'
        foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and ($_.TaskName -like $pattern -or $_.TaskPath -like $pattern) })) {
            Add-Item 'Tarea' "$($t.TaskPath)$($t.TaskName)" 'Tarea programada'
        }
    }

    # Quitar carpetas contenidas dentro de otras ya listadas
    $folders = @($results | Where-Object { $_.Kind -eq 'Carpeta' } | ForEach-Object { $_.Path.TrimEnd('\') + '\' })
    $final = @($results | Where-Object {
        $item = $_
        if ($item.Kind -notin 'Carpeta', 'Acceso directo') { return $true }
        -not ($folders | Where-Object { $item.Path.StartsWith($_, 'OrdinalIgnoreCase') -and ($item.Path.TrimEnd('\') + '\') -ne $_ })
    })
    Write-WXLog "Restos encontrados: $($final.Count)" $(if ($final.Count) { 'OK' } else { 'INFO' })
    foreach ($f in $final) { $f | Add-Member -NotePropertyName Program -NotePropertyValue $Program.Name -Force }
    $final
}

function Remove-WXLeftovers {
    param([Parameter(Mandatory)]$Items)
    Add-Type -AssemblyName Microsoft.VisualBasic
    $ui = [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs
    $bin = [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
    $order = @{ 'Servicio' = 0; 'Tarea' = 1; 'Acceso directo' = 2; 'Carpeta' = 3; 'Registro' = 4 }
    foreach ($i in ($Items | Sort-Object { $order[$_.Kind] })) {
        try {
            switch ($i.Kind) {
                'Servicio' {
                    Stop-Service -Name $i.Path -Force -ErrorAction SilentlyContinue
                    & sc.exe delete $i.Path 2>&1 | Out-Null
                    Write-WXLog "Servicio eliminado: $($i.Path)" 'OK'
                }
                'Tarea' {
                    $idx = $i.Path.LastIndexOf('\')
                    Unregister-ScheduledTask -TaskPath $i.Path.Substring(0, $idx + 1) -TaskName $i.Path.Substring($idx + 1) -Confirm:$false -ErrorAction Stop
                    Write-WXLog "Tarea eliminada: $($i.Path)" 'OK'
                }
                'Acceso directo' {
                    if (Test-Path -LiteralPath $i.Path) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($i.Path, $ui, $bin) }
                    Write-WXLog "Acceso directo a la Papelera: $($i.Path)" 'OK'
                }
                'Carpeta' {
                    if (Test-Path -LiteralPath $i.Path) {
                        $parent = Split-Path $i.Path -Parent
                        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($i.Path, $ui, $bin)
                        Write-WXLog "Carpeta a la Papelera: $($i.Path)" 'OK'
                        # Borrar carpeta del editor si ha quedado vacía
                        if ($parent -and (Test-Path -LiteralPath $parent) -and -not (Get-ChildItem -LiteralPath $parent -Force -ErrorAction SilentlyContinue) -and
                            $Global:WXProtectedNames -notcontains (Split-Path $parent -Leaf) -and
                            @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA) -notcontains $parent) {
                            Remove-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
                            Write-WXLog "Carpeta vacía eliminada: $parent"
                        }
                    }
                }
                'Registro' {
                    $psPath = "Registry::$($i.Path)"
                    if (Test-Path -LiteralPath $psPath) {
                        $bak = Export-WXRegKey $i.Path
                        if (-not $bak) { Write-WXLog "No se pudo respaldar $($i.Path); no se borra." 'ERROR'; continue }
                        $parentKey = Split-Path $psPath -Parent
                        Remove-Item -LiteralPath $psPath -Recurse -Force -ErrorAction Stop
                        Write-WXLog "Clave eliminada: $($i.Path)  (copia: $bak)" 'OK'
                        $pk = Get-Item -LiteralPath $parentKey -ErrorAction SilentlyContinue
                        if ($pk -and $pk.SubKeyCount -eq 0 -and $pk.ValueCount -eq 0 -and $Global:WXProtectedNames -notcontains $pk.PSChildName) {
                            $bak2 = Export-WXRegKey $pk.Name
                            if ($bak2) { Remove-Item -LiteralPath $parentKey -Force -ErrorAction SilentlyContinue; Write-WXLog "Clave vacía eliminada: $($pk.Name)" }
                        }
                    }
                }
            }
        } catch {
            Write-WXLog "No se pudo eliminar $($i.Path): $($_.Exception.Message) (si está en uso, reinicia y repite)" 'ERROR'
        }
    }
}
