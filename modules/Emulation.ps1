# =====================================================================
#  WinX - Emulación: instalación y configuración automática
#  * RetroArch (winget) + núcleos OFICIALES del buildbot de libretro
#  * Recursos de RetroArch: perfiles de mando, info de núcleos, bases de datos
#  * retroarch.cfg listo para usar (carpetas, mandos, idioma, vídeo)
#  * Emuladores independientes (Dolphin, PCSX2, DuckStation, PPSSPP...)
#    con la carpeta de juegos y BIOS ya configuradas
#  * Estructura de carpetas compatible con ES-DE (y ES-DE configurado)
#  WinX NO descarga juegos ni BIOS: se indican los archivos que hacen
#  falta para que el usuario copie los suyos propios.
# =====================================================================

$Global:WXLibretroCores  = 'https://buildbot.libretro.com/nightly/windows/x86_64/latest'
$Global:WXLibretroAssets = 'https://buildbot.libretro.com/assets/frontend'

# Carpeta = nombre de sistema de ES-DE · Cores = núcleos de RetroArch · Standalone = emulador independiente (winget)
$Global:WXEmuSystems = @(
    @{ Key = 'nes';          Name = 'Nintendo NES / Famicom';      Cores = @('mesen', 'nestopia');            Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'snes';         Name = 'Super Nintendo';              Cores = @('snes9x');                       Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'n64';          Name = 'Nintendo 64';                 Cores = @('mupen64plus_next');             Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'gb';           Name = 'Game Boy';                    Cores = @('gambatte');                     Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'gbc';          Name = 'Game Boy Color';              Cores = @('gambatte');                     Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'gba';          Name = 'Game Boy Advance';            Cores = @('mgba');                         Standalone = '';                         Default = $true;  Bios = 'gba_bios.bin (opcional)' }
    @{ Key = 'nds';          Name = 'Nintendo DS';                 Cores = @('melondsds');                    Standalone = '';                         Default = $true;  Bios = 'bios7.bin, bios9.bin, firmware.bin (opcionales con melonDS DS)' }
    @{ Key = 'n3ds';         Name = 'Nintendo 3DS';                Cores = @();                               Standalone = 'AzaharEmu.Azahar';         Default = $false; Bios = '' }
    @{ Key = 'gc';           Name = 'GameCube';                    Cores = @('dolphin');                      Standalone = 'DolphinEmulator.Dolphin';  Default = $true;  Bios = '' }
    @{ Key = 'wii';          Name = 'Wii';                         Cores = @('dolphin');                      Standalone = 'DolphinEmulator.Dolphin';  Default = $true;  Bios = '' }
    @{ Key = 'wiiu';         Name = 'Wii U';                       Cores = @();                               Standalone = 'Cemu.Cemu';                Default = $false; Bios = 'keys.txt (claves de tu propia consola)' }
    @{ Key = 'mastersystem'; Name = 'Sega Master System';          Cores = @('genesis_plus_gx');              Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'megadrive';    Name = 'Sega Mega Drive / Genesis';   Cores = @('genesis_plus_gx');              Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'gamegear';     Name = 'Sega Game Gear';              Cores = @('genesis_plus_gx');              Standalone = '';                         Default = $true;  Bios = '' }
    @{ Key = 'segacd';       Name = 'Sega Mega-CD';                Cores = @('genesis_plus_gx');              Standalone = '';                         Default = $false; Bios = 'bios_CD_E.bin, bios_CD_U.bin, bios_CD_J.bin' }
    @{ Key = 'saturn';       Name = 'Sega Saturn';                 Cores = @('mednafen_saturn');              Standalone = '';                         Default = $false; Bios = 'sega_101.bin, mpr-17933.bin' }
    @{ Key = 'dreamcast';    Name = 'Sega Dreamcast';              Cores = @('flycast');                      Standalone = '';                         Default = $true;  Bios = 'dc\dc_boot.bin, dc\dc_flash.bin' }
    @{ Key = 'psx';          Name = 'PlayStation';                 Cores = @('swanstation', 'mednafen_psx_hw'); Standalone = 'Stenzek.DuckStation';    Default = $true;  Bios = 'scph5500.bin, scph5501.bin, scph5502.bin (o scph1001.bin)' }
    @{ Key = 'ps2';          Name = 'PlayStation 2';               Cores = @();                               Standalone = 'PCSX2Team.PCSX2';          Default = $true;  Bios = 'BIOS de PS2 volcada de tu consola (cualquier región, .bin)' }
    @{ Key = 'psp';          Name = 'PSP';                         Cores = @('ppsspp');                       Standalone = 'PPSSPPTeam.PPSSPP';        Default = $true;  Bios = '' }
    @{ Key = 'psvita';       Name = 'PS Vita';                     Cores = @();                               Standalone = 'Vita3K.Vita3K';            Default = $false; Bios = 'Firmware oficial de PS Vita (se instala desde Vita3K)' }
    @{ Key = 'xbox';         Name = 'Xbox';                        Cores = @();                               Standalone = 'xemu-project.xemu';        Default = $false; Bios = 'mcpx_1.0.bin, Complex_4627.bin, xbox_hdd.qcow2' }
    @{ Key = 'xbox360';      Name = 'Xbox 360';                    Cores = @();                               Standalone = 'Xenia.Xenia';              Default = $false; Bios = '' }
    @{ Key = 'arcade';       Name = 'Arcade (MAME / FinalBurn Neo)'; Cores = @('fbneo', 'mame2003_plus');     Standalone = '';                         Default = $true;  Bios = 'neogeo.zip y otros BIOS de arcade (en la carpeta de ROMs)' }
    @{ Key = 'neogeo';       Name = 'Neo Geo';                     Cores = @('fbneo');                        Standalone = '';                         Default = $false; Bios = 'neogeo.zip (en ROMs\neogeo)' }
    @{ Key = 'pcengine';     Name = 'PC Engine / TurboGrafx-16';   Cores = @('mednafen_pce_fast');            Standalone = '';                         Default = $false; Bios = 'syscard3.pce (solo para juegos en CD)' }
    @{ Key = 'atari2600';    Name = 'Atari 2600';                  Cores = @('stella');                       Standalone = '';                         Default = $false; Bios = '' }
    @{ Key = 'msx';          Name = 'MSX';                         Cores = @('bluemsx');                      Standalone = '';                         Default = $false; Bios = 'Carpetas Databases y Machines de blueMSX' }
    @{ Key = 'dos';          Name = 'MS-DOS';                      Cores = @('dosbox_pure');                  Standalone = '';                         Default = $false; Bios = '' }
    @{ Key = 'scummvm';      Name = 'ScummVM (aventuras gráficas)'; Cores = @('scummvm');                     Standalone = '';                         Default = $false; Bios = '' }
)

function Get-WXEmuDefaultRoot { Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Emulacion' }

function Set-WXIniValue {
    param([string]$Path, [string]$Section, [string]$Key, [string]$Value)
    $dir = Split-Path $Path -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) { foreach ($l in [IO.File]::ReadAllLines($Path)) { $lines.Add($l) } }
    $sec = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq "[$Section]") { $sec = $i; break } }
    if ($sec -lt 0) { if ($lines.Count -and $lines[$lines.Count - 1].Trim()) { $lines.Add('') }; $lines.Add("[$Section]"); $lines.Add("$Key = $Value") }
    else {
        $end = $lines.Count
        for ($i = $sec + 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -match '^\[.+\]$') { $end = $i; break } }
        $done = $false
        for ($i = $sec + 1; $i -lt $end; $i++) { if ($lines[$i] -match "^\s*$([regex]::Escape($Key))\s*=") { $lines[$i] = "$Key = $Value"; $done = $true; break } }
        if (-not $done) { $ins = $end; while ($ins -gt $sec + 1 -and -not $lines[$ins - 1].Trim()) { $ins-- }; $lines.Insert($ins, "$Key = $Value") }
    }
    [IO.File]::WriteAllLines($Path, $lines, (New-Object Text.UTF8Encoding $false))
    Write-WXLog "   $([IO.Path]::GetFileName($Path)) [$Section] $Key = $Value" 'REG'
}

function Get-WXRetroArchDir {
    $cands = @('C:\RetroArch-Win64', "$env:ProgramFiles\RetroArch", "$env:ProgramFiles\RetroArch-Win64", "$env:APPDATA\RetroArch", "${env:ProgramFiles(x86)}\RetroArch")
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        foreach ($e in @(Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -match '^RetroArch' })) {
            if ($e.InstallLocation) { $cands = @("$($e.InstallLocation)".Trim('"')) + $cands }
            if ($e.UninstallString) { $cands = @((Split-Path ("$($e.UninstallString)".Trim('"')) -Parent)) + $cands }
        }
    }
    $cands | Where-Object { $_ -and (Test-Path -LiteralPath (Join-Path $_ 'retroarch.exe')) } | Select-Object -First 1
}

function Save-WXLibretroZip([string]$Url, [string]$Dest) {
    $tmp = Join-Path $env:TEMP ("winx_{0}.zip" -f [guid]::NewGuid().ToString('N'))
    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 600 -ErrorAction Stop
        if (-not (Test-Path -LiteralPath $Dest)) { New-Item -ItemType Directory -Path $Dest -Force | Out-Null }
        Expand-Archive -LiteralPath $tmp -DestinationPath $Dest -Force
        $true
    } catch { Write-WXLog "   No se pudo descargar $([IO.Path]::GetFileName($Url)): $($_.Exception.Message)" 'WARN'; $false }
    finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

function Set-WXRetroArchConfig([string]$Dir, [string]$Root) {
    $cfg = Join-Path $Dir 'retroarch.cfg'
    $gpu = @(Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -match 'VEN_(10DE|1002)' }).Count -gt 0
    $set = [ordered]@{
        system_directory              = Join-Path $Root 'BIOS'
        savefile_directory            = Join-Path $Root 'Partidas'
        savestate_directory           = Join-Path $Root 'Estados'
        screenshot_directory          = Join-Path $Root 'Capturas'
        rgui_browser_directory        = Join-Path $Root 'ROMs'
        video_driver                  = $(if ($gpu) { 'vulkan' } else { 'd3d11' })
        driver_switch_enable          = 'true'       # cambia de driver de vídeo si un núcleo lo necesita
        video_fullscreen              = 'true'
        video_vsync                   = 'true'
        menu_driver                   = 'ozone'
        user_language                 = '3'          # español
        input_autodetect_enable       = 'true'       # mandos Xbox, PlayStation, Switch... configurados solos
        input_menu_toggle_gamepad_combo = '2'        # L3 + R3 abre el menú
        input_quit_gamepad_combo      = '4'          # Start + Select sale del juego
        pause_nonactive               = 'false'
        config_save_on_exit           = 'true'
        menu_show_core_updater        = 'true'
        sort_savefiles_enable         = 'true'
        sort_savestates_enable        = 'true'
        savestate_thumbnail_enable    = 'true'
    }
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $cfg) { foreach ($l in [IO.File]::ReadAllLines($cfg)) { $lines.Add($l) } }
    foreach ($k in $set.Keys) {
        $line = "$k = `"$($set[$k])`""
        $idx = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^\s*$([regex]::Escape($k))\s*=") { $idx = $i; break } }
        if ($idx -ge 0) { $lines[$idx] = $line } else { $lines.Add($line) }
        Write-WXLog "   retroarch.cfg  $line" 'REG'
    }
    [IO.File]::WriteAllLines($cfg, $lines, (New-Object Text.UTF8Encoding $false))
}

function New-WXEmuFolders([string]$Root, [object[]]$Systems) {
    foreach ($sub in 'ROMs', 'BIOS', 'BIOS\dc', 'Partidas', 'Estados', 'Capturas') {
        $p = Join-Path $Root $sub
        if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    foreach ($s in $Systems) { New-Item -ItemType Directory -Path (Join-Path $Root "ROMs\$($s.Key)") -Force | Out-Null }
    $txt = @("WinX · Emulación", "================", '',
        'Copia aquí los archivos de BIOS volcados de TUS propias consolas. WinX no los descarga.',
        'Los juegos van en ..\ROMs\<sistema> (una carpeta por sistema, nombres compatibles con ES-DE).', '',
        'BIOS necesarias por sistema:') + @($Systems | Where-Object { $_.Bios } | ForEach-Object { "  · $($_.Name): $($_.Bios)" })
    [IO.File]::WriteAllLines((Join-Path $Root 'BIOS\LEEME - BIOS.txt'), $txt, (New-Object Text.UTF8Encoding $true))
    Write-WXLog "Carpetas creadas en $Root (ROMs por sistema, BIOS, partidas, estados y capturas)." 'OK'
}

function Set-WXStandaloneConfig([string]$Id, [string]$Root) {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $roms = Join-Path $Root 'ROMs'; $bios = Join-Path $Root 'BIOS'
    switch ($Id) {
        'Stenzek.DuckStation' {
            # Si existe Documentos\DuckStation, DuckStation la usa como carpeta de usuario
            $ini = Join-Path $docs 'DuckStation\settings.ini'
            if (-not (Test-Path (Split-Path $ini)) -and (Test-Path "$env:LOCALAPPDATA\DuckStation")) { $ini = "$env:LOCALAPPDATA\DuckStation\settings.ini" }
            Set-WXIniValue $ini 'BIOS' 'SearchDirectory' $bios
            Set-WXIniValue $ini 'GameList' 'RecursivePaths' (Join-Path $roms 'psx')
        }
        'PCSX2Team.PCSX2' {
            $ini = Join-Path $docs 'PCSX2\inis\PCSX2.ini'
            Set-WXIniValue $ini 'Folders' 'Bios' $bios
            Set-WXIniValue $ini 'GameList' 'RecursivePaths' (Join-Path $roms 'ps2')
        }
        'DolphinEmulator.Dolphin' {
            # Dolphin usa Documentos\Dolphin Emulator si existe; si no, %APPDATA%\Dolphin Emulator
            $base = if (Test-Path "$env:APPDATA\Dolphin Emulator") { "$env:APPDATA\Dolphin Emulator" } else { Join-Path $docs 'Dolphin Emulator' }
            $ini = Join-Path $base 'Config\Dolphin.ini'
            Set-WXIniValue $ini 'General' 'ISOPaths' '2'
            Set-WXIniValue $ini 'General' 'ISOPath0' (Join-Path $roms 'gc')
            Set-WXIniValue $ini 'General' 'ISOPath1' (Join-Path $roms 'wii')
            Set-WXIniValue $ini 'General' 'RecursiveISOPaths' 'True'
        }
        'PPSSPPTeam.PPSSPP' {
            $ini = Join-Path $docs 'PPSSPP\PSP\SYSTEM\ppsspp.ini'
            Set-WXIniValue $ini 'General' 'CurrentDirectory' (Join-Path $roms 'psp')
            Set-WXIniValue $ini 'General' 'Language' 'es_ES'
        }
        default { Write-WXLog "   $Id instalado: indica la carpeta $roms la primera vez que lo abras." 'INFO' }
    }
}

function Set-WXEsdeConfig([string]$Root, [string]$RetroArchDir) {
    $userHome = [Environment]::GetFolderPath('UserProfile')
    $file = Join-Path $userHome 'ES-DE\settings\es_settings.xml'
    $dir = Split-Path $file
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $roms = Join-Path $Root 'ROMs'
    $line = "<string name=`"ROMDirectory`" value=`"$roms`" />"
    if (Test-Path -LiteralPath $file) {
        $x = [IO.File]::ReadAllText($file)
        if ($x -match '<string name="ROMDirectory"[^>]*/>') { $x = [regex]::Replace($x, '<string name="ROMDirectory"[^>]*/>', [System.Text.RegularExpressions.MatchEvaluator] { param($m) $line }) }
        else { $x = $x.TrimEnd() + "`r`n$line`r`n" }
    } else { $x = "<?xml version=`"1.0`"?>`r`n$line`r`n" }
    [IO.File]::WriteAllText($file, $x, (New-Object Text.UTF8Encoding $false))
    Write-WXLog "   ES-DE: carpeta de juegos = $roms" 'REG'
    # ES-DE localiza RetroArch también mediante "App Paths"
    if ($RetroArchDir) { Set-WXRegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\retroarch.exe' '(default)' (Join-Path $RetroArchDir 'retroarch.exe') 'String' }
}

function Install-WXEmulation {
    # $Systems: claves de $Global:WXEmuSystems
    param([string[]]$Systems, [string]$Root, [bool]$Standalone = $true, [bool]$Frontend = $true)
    if (-not $Root) { $Root = Get-WXEmuDefaultRoot }
    $sel = @($Global:WXEmuSystems | Where-Object { $Systems -contains $_.Key })
    if (-not $sel.Count) { Write-WXLog 'No hay sistemas seleccionados.' 'WARN'; return }
    Write-WXLog "Emulación: $($sel.Count) sistemas · carpeta $Root" 'STEP'

    # 1) RetroArch
    $cores = @($sel | ForEach-Object { $_.Cores } | Where-Object { $_ } | Select-Object -Unique)
    $ra = $null
    if ($cores.Count) {
        Write-WXLog '1/4 · RetroArch' 'STEP'
        $ra = Get-WXRetroArchDir
        if (-not $ra) { Install-WXApp 'Libretro.RetroArch'; $ra = Get-WXRetroArchDir }
        if (-not $ra) { Write-WXLog 'No se encontró RetroArch tras instalarlo: se omite su configuración.' 'ERROR' }
        else {
            Write-WXLog "   RetroArch en $ra"
            foreach ($a in @(@{ N = 'info'; D = 'info'; Check = 'info\snes9x_libretro.info' }, @{ N = 'autoconfig'; D = 'autoconfig'; Check = 'autoconfig\xinput' }, @{ N = 'database-rdb'; D = 'database\rdb'; Check = 'database\rdb\Nintendo - Nintendo Entertainment System.rdb' }, @{ N = 'assets'; D = 'assets'; Check = 'assets\ozone' })) {
                if (Test-Path -LiteralPath (Join-Path $ra $a.Check)) { Write-WXLog "   Recursos '$($a.N)': ya presentes." 'VERB'; continue }
                Write-WXLog "   Descargando recursos oficiales '$($a.N)' de libretro..."
                if (Save-WXLibretroZip "$Global:WXLibretroAssets/$($a.N).zip" (Join-Path $ra $a.D)) { Write-WXLog "   Recursos '$($a.N)' instalados." 'OK' }
            }
            Write-WXLog "2/4 · Núcleos ($($cores.Count)) desde el buildbot oficial de libretro" 'STEP'
            $n = 0
            foreach ($c in $cores) {
                $n++
                if (Test-Path -LiteralPath (Join-Path $ra "cores\${c}_libretro.dll")) { Write-WXLog "   [$n/$($cores.Count)] $c ya instalado (se actualiza)" 'VERB' }
                else { Write-WXLog "   [$n/$($cores.Count)] $c" }
                [void](Save-WXLibretroZip "$Global:WXLibretroCores/${c}_libretro.dll.zip" (Join-Path $ra 'cores'))
            }
            Set-WXRetroArchConfig $ra $Root
            Write-WXLog 'RetroArch configurado: idioma español, mandos automáticos, L3+R3 abre el menú, Start+Select sale del juego.' 'OK'
        }
    }

    # 2) Carpetas
    New-WXEmuFolders $Root $sel

    # 3) Emuladores independientes
    if ($Standalone) {
        $ids = @($sel | ForEach-Object { $_.Standalone } | Where-Object { $_ } | Select-Object -Unique)
        Write-WXLog "3/4 · Emuladores independientes ($($ids.Count))" 'STEP'
        foreach ($id in $ids) { Install-WXApp $id; Set-WXStandaloneConfig $id $Root }
    }

    # 4) Interfaz ES-DE
    if ($Frontend) {
        Write-WXLog '4/4 · ES-DE (interfaz tipo consola para todos los sistemas)' 'STEP'
        Install-WXApp 'ES-DE.EmulationStation-DE'
        Set-WXEsdeConfig $Root $ra
    }
    Write-WXLog "Emulación lista. Copia tus juegos en $Root\ROMs\<sistema> y tus BIOS en $Root\BIOS (ver 'LEEME - BIOS.txt')." 'OK'
}
