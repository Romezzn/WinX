# =====================================================================
#  WinX - Asistente de configuración (equipos recién instalados)
#  Se carga desde WinX.ps1 (mismo ámbito: usa $Window, Start-WXJob...).
#
#  Orden: preparación -> controladores OFICIALES -> reinicio automático
#  (WinX vuelve a abrirse al iniciar sesión y continúa) -> Windows Update
#  -> aplicaciones -> emulación -> ajustes. El progreso se guarda en
#  %ProgramData%\WinX\wizard.json, así que sobrevive a reinicios y cierres.
# =====================================================================

$Global:WXWizardFile = Join-Path $Global:WXDataDir 'wizard.json'
$Script:WzTaskName = 'WinX - Continuar asistente'
$Script:WzPhases = @(
    @{ Key = 'prep';    Name = 'Preparación';                  Desc = 'Punto de restauración y protección de los controladores oficiales' }
    @{ Key = 'drivers'; Name = 'Controladores oficiales';      Desc = 'Descarga e instalación desde cada fabricante' }
    @{ Key = 'reboot';  Name = 'Reinicio';                     Desc = 'WinX continúa solo al iniciar sesión' }
    @{ Key = 'wu';      Name = 'Windows Update y Defender';    Desc = 'Solo sistema y firmas: nunca controladores' }
    @{ Key = 'apps';    Name = 'Aplicaciones';                 Desc = 'Lanzadores de juegos, navegadores, utilidades...' }
    @{ Key = 'emu';     Name = 'Emulación';                    Desc = 'RetroArch, núcleos, emuladores y carpetas' }
    @{ Key = 'tweaks';  Name = 'Privacidad y rendimiento';     Desc = 'Ajustes recomendados' }
)
$Script:WzPresets = @{
    Gaming     = @('Valve.Steam', 'EpicGames.EpicGamesLauncher', 'GOG.Galaxy', 'ElectronicArts.EADesktop', 'Ubisoft.Connect', 'Blizzard.BattleNet', 'msstore:9MV0B5HZVK9Z', 'Discord.Discord',
                    'Microsoft.VCRedist.2015+.x64', 'Microsoft.VCRedist.2015+.x86', 'Microsoft.DirectX', 'Microsoft.DotNet.DesktopRuntime.8')
    Esenciales = @('Google.Chrome', '7zip.7zip', 'VideoLAN.VLC', 'Notepad++.Notepad++', 'voidtools.Everything', 'Microsoft.PowerToys', 'Microsoft.VCRedist.2015+.x64', 'Microsoft.VCRedist.2015+.x86')
}

# ---------------------------------------------------------------------
#  Estado persistente y reanudación tras reinicio
# ---------------------------------------------------------------------
function Get-WXWizardState {
    if (Test-Path -LiteralPath $Global:WXWizardFile) { try { return (Get-Content -LiteralPath $Global:WXWizardFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {} }
    $null
}
function Save-WXWizardState($State) {
    $State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Global:WXWizardFile -Encoding UTF8
}
function Get-WXOsAgeHours {
    try { ((Get-Date) - (Get-CimInstance Win32_OperatingSystem).InstallDate).TotalHours } catch { 9999 }
}
function Test-WXWizardPending { $s = Get-WXWizardState; [bool]($s -and $s.Phase -and $s.Phase -ne 'done') }

function Register-WXWizardResume {
    try {
        $exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$(Join-Path $Global:WXRoot 'WinX.ps1')`" -Asistente"
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $act = New-ScheduledTaskAction -Execute $exe -Argument $arg -WorkingDirectory $Global:WXRoot
        $trg = New-ScheduledTaskTrigger -AtLogOn -User $user
        $prn = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $Script:WzTaskName -TaskPath '\WinX\' -Action $act -Trigger $trg -Principal $prn -Settings $set -Force -ErrorAction Stop | Out-Null
        Write-WXLog "Tarea programada \WinX\$Script:WzTaskName creada: el asistente continuará al iniciar sesión ($user)." 'REG'
    } catch { Write-WXLog "No se pudo crear la tarea de continuación: $($_.Exception.Message)" 'ERROR' }
}
function Unregister-WXWizardResume {
    try { Unregister-ScheduledTask -TaskName $Script:WzTaskName -TaskPath '\WinX\' -Confirm:$false -ErrorAction Stop; Write-WXLog "Tarea programada \WinX\$Script:WzTaskName eliminada." 'REG' } catch {}
}

# ---------------------------------------------------------------------
#  Panel de selección de emulación (se usa en el asistente y en Instalar)
# ---------------------------------------------------------------------
function New-WXEmuPanel {
    $root = New-Object System.Windows.Controls.StackPanel
    $pathRow = New-Object System.Windows.Controls.DockPanel; $pathRow.Margin = '0,0,0,10'
    $lbl = New-WXText 'Carpeta de emulación:'; $lbl.Margin = '0,0,10,0'; $lbl.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($lbl, 'Left'); [void]$pathRow.Children.Add($lbl)
    $txt = New-Object System.Windows.Controls.TextBox; $txt.Text = Get-WXEmuDefaultRoot; $txt.MinWidth = 380
    $browse = New-WXButton 'Examinar...' {
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        $fb.Description = 'Carpeta donde se crearán ROMs, BIOS, partidas y estados'
        if ($fb.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $this.Tag.Text = (Join-Path $fb.SelectedPath 'Emulacion') }
    } -Tag $txt
    $browse.Margin = '8,0,0,0'
    [System.Windows.Controls.DockPanel]::SetDock($browse, 'Right'); [void]$pathRow.Children.Add($browse)
    [void]$pathRow.Children.Add($txt)
    $chkSa = New-Object System.Windows.Controls.CheckBox; $chkSa.Content = 'Instalar los emuladores independientes recomendados (PCSX2, Dolphin, DuckStation, PPSSPP...) con la carpeta de juegos ya configurada'; $chkSa.IsChecked = $true
    $chkFe = New-Object System.Windows.Controls.CheckBox; $chkFe.Content = 'Instalar ES-DE: interfaz tipo consola que muestra todos tus juegos y los abre con el emulador adecuado'; $chkFe.IsChecked = $true; $chkFe.Margin = '0,4,0,10'
    $sysBox = New-WXGroup 'Sistemas'
    $wrap = New-Object System.Windows.Controls.WrapPanel
    $checks = @{}
    foreach ($s in $Global:WXEmuSystems) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = $s.Name; $cb.Width = 250; $cb.Margin = '0,2,0,2'; $cb.IsChecked = $s.Default
        $how = if ($s.Cores.Count) { "RetroArch: $($s.Cores -join ', ')" } else { '' }
        if ($s.Standalone) { $how = (@($how, "independiente: $($s.Standalone)") | Where-Object { $_ }) -join ' · ' }
        $cb.ToolTip = "$how$(if ($s.Bios) { "`nBIOS: $($s.Bios)" })"
        [void]$wrap.Children.Add($cb); $checks[$s.Key] = $cb
    }
    $btnRow = New-Object System.Windows.Controls.StackPanel; $btnRow.Orientation = 'Horizontal'; $btnRow.Margin = '0,0,0,6'
    Add-WXChildren $btnRow @(
        (New-WXButton 'Recomendados' { foreach ($s in $Global:WXEmuSystems) { $this.Tag[$s.Key].IsChecked = $s.Default } } -Tag $checks),
        (New-WXButton 'Todos' { foreach ($c in $this.Tag.Values) { $c.IsChecked = $true } } -Tag $checks),
        (New-WXButton 'Ninguno' { foreach ($c in $this.Tag.Values) { $c.IsChecked = $false } } -Tag $checks))
    $sp = New-Object System.Windows.Controls.StackPanel
    Add-WXChildren $sp @($btnRow, $wrap)
    $sysBox.Content = $sp
    $note = New-WXText 'WinX no descarga juegos ni BIOS. Al terminar encontrarás "LEEME - BIOS.txt" con los archivos que necesita cada sistema para que copies los volcados de tus propias consolas.' -Muted
    Add-WXChildren $root @($pathRow, $chkSa, $chkFe, $sysBox, $note)
    @{ Root = $root; Path = $txt; Standalone = $chkSa; Frontend = $chkFe; Checks = $checks }
}
function Get-WXEmuPanelSelection($P) {
    [pscustomobject]@{
        Systems    = @($P.Checks.Keys | Where-Object { $P.Checks[$_].IsChecked -eq $true })
        Root       = $P.Path.Text.Trim()
        Standalone = [bool]($P.Standalone.IsChecked -eq $true)
        Frontend   = [bool]($P.Frontend.IsChecked -eq $true)
    }
}

function Show-WXEmuDialog {
    # Desde Instalar: instalar y configurar la emulación sin pasar por el asistente
    $dlg = New-Object System.Windows.Window
    $dlg.Title = 'WinX · Configurar emulación'; $dlg.Width = 900; $dlg.Height = 700; $dlg.Owner = $Window; $dlg.WindowStartupLocation = 'CenterOwner'
    $dlg.Background = New-WXBrush '#050A12'; $dlg.Foreground = New-WXBrush '#CFE8F5'
    foreach ($k in $Window.Resources.Keys) { try { $dlg.Resources[$k] = $Window.Resources[$k] } catch {} }
    if ($Window.Icon) { $dlg.Icon = $Window.Icon }
    $p = New-WXEmuPanel
    $dp = New-Object System.Windows.Controls.DockPanel; $dp.Margin = '20'
    $head = New-WXText 'Instala RetroArch con los núcleos oficiales de libretro, los emuladores independientes y ES-DE, y lo deja todo configurado: idioma, mandos, carpetas de juegos, BIOS, partidas y estados.'
    [System.Windows.Controls.DockPanel]::SetDock($head, 'Top'); [void]$dp.Children.Add($head)
    $foot = New-Object System.Windows.Controls.StackPanel; $foot.Orientation = 'Horizontal'; $foot.HorizontalAlignment = 'Right'; $foot.Margin = '0,12,0,0'
    $ok = New-WXButton 'Instalar y configurar' { $this.Tag.DialogResult = $true } 'AccentButton' -Tag $dlg
    $cancel = New-WXButton 'Cancelar' { $this.Tag.DialogResult = $false } -Tag $dlg
    Add-WXChildren $foot @($cancel, $ok)
    [System.Windows.Controls.DockPanel]::SetDock($foot, 'Bottom'); [void]$dp.Children.Add($foot)
    $sv = New-Object System.Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Content = $p.Root
    [void]$dp.Children.Add($sv)
    $dlg.Content = $dp
    if ($dlg.ShowDialog() -ne $true) { return }
    $sel = Get-WXEmuPanelSelection $p
    if (-not $sel.Systems.Count) { Show-WXMsg 'Marca al menos un sistema.'; return }
    if (-not (Test-WXWingetOrOffer)) { return }
    Start-WXJob -Title 'Instalar y configurar emulación' -Arguments @{ S = $sel } -Context @{ Root = $sel.Root } -Action {
        param($A) Install-WXEmulation -Systems $A.S.Systems -Root $A.S.Root -Standalone $A.S.Standalone -Frontend $A.S.Frontend
    } -OnComplete { param($o, $c) if (Test-Path -LiteralPath $c.Root) { Start-Process explorer.exe "`"$($c.Root)`"" } }
}

# ---------------------------------------------------------------------
#  Ventana del asistente
# ---------------------------------------------------------------------
$Script:Wz = $null

function New-WXWizardWindow {
    $res = [regex]::Match($xamlText, '(?s)<Window\.Resources>.*?</Window\.Resources>').Value
    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinX · Asistente de configuración" Width="1120" Height="780" MinWidth="900" MinHeight="620"
        WindowStartupLocation="CenterOwner" Background="#050A12" Foreground="#CFE8F5" FontFamily="Segoe UI" FontSize="13.5"
        WindowStyle="None" ResizeMode="CanResize">
  $res
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="56" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0"/></WindowChrome.WindowChrome>
  <Border BorderBrush="#16405E" BorderThickness="1">
    <Grid>
      <Grid.RowDefinitions><RowDefinition Height="56"/><RowDefinition Height="*"/><RowDefinition Height="66"/></Grid.RowDefinitions>
      <Border Background="#07101C" BorderBrush="#12324A" BorderThickness="0,0,0,1">
        <DockPanel Margin="18,0,0,0">
          <Button x:Name="WzX" DockPanel.Dock="Right" Style="{StaticResource WinCloseButton}" Content="&#xE8BB;" ToolTip="Cerrar (se puede continuar después desde Estado del sistema)" WindowChrome.IsHitTestVisibleInChrome="True"/>
          <Viewbox x:Name="WzLogo" DockPanel.Dock="Left" Width="30" Height="30" VerticalAlignment="Center"/>
          <TextBlock Text="ASISTENTE DE CONFIGURACIÓN" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="19" Foreground="#FFFFFF" Margin="12,0,0,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="WzSub" Text="// equipo recién instalado" FontFamily="Bahnschrift" FontSize="12.5" Foreground="#22D3EE" Margin="12,4,0,0" VerticalAlignment="Center"/>
        </DockPanel>
      </Border>
      <Grid Grid.Row="1">
        <Grid.ColumnDefinitions><ColumnDefinition Width="250"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border Background="#060D18" BorderBrush="#12324A" BorderThickness="0,0,1,0">
          <StackPanel x:Name="WzSteps" Margin="0,18,0,0"/>
        </Border>
        <Grid x:Name="WzPages" Grid.Column="1"/>
      </Grid>
      <Border Grid.Row="2" Background="#07101C" BorderBrush="#12324A" BorderThickness="0,1,0,0">
        <DockPanel Margin="20,0">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="WzBack" Content="◂  Atrás" Padding="16,7"/>
            <Button x:Name="WzNext" Content="Siguiente  ▸" Padding="20,7" Style="{StaticResource AccentButton}"/>
          </StackPanel>
          <TextBlock x:Name="WzHint" VerticalAlignment="Center" Foreground="#6E8CA3" TextWrapping="Wrap"/>
        </DockPanel>
      </Border>
    </Grid>
  </Border>
</Window>
"@
    $w = [Windows.Markup.XamlReader]::Parse($xaml)
    $ui = @{ Win = $w }
    foreach ($n in 'WzX', 'WzLogo', 'WzSub', 'WzSteps', 'WzPages', 'WzBack', 'WzNext', 'WzHint') { $ui[$n] = $w.FindName($n) }
    $w.Owner = $Window
    if ($Window.Icon) { $w.Icon = $Window.Icon }
    try { $ui.WzLogo.Child = [Windows.Markup.XamlReader]::Parse((Get-Content -LiteralPath (Join-Path $WXRoot 'assets\logo.xaml') -Raw -Encoding UTF8)) } catch {}
    $ui
}

function New-WXWzPage([string]$Title, [string]$Intro) {
    $sv = New-Object System.Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Visibility = 'Collapsed'
    $sp = New-Object System.Windows.Controls.StackPanel; $sp.Margin = '30,24,30,24'
    $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $Title; $t.FontFamily = 'Bahnschrift'; $t.FontSize = 24; $t.Foreground = New-WXBrush '#FFFFFF'; $t.Margin = '0,0,0,8'
    [void]$sp.Children.Add($t)
    if ($Intro) { $i = New-WXText $Intro -Muted; $i.Margin = '0,0,0,16'; [void]$sp.Children.Add($i) }
    $sv.Content = $sp
    [void]$Script:Wz.WzPages.Children.Add($sv)
    @{ View = $sv; Body = $sp }
}

function New-WXWzCheck([string]$Text, [bool]$Checked = $true, [string]$Tip) {
    $c = New-Object System.Windows.Controls.CheckBox; $c.Content = $Text; $c.IsChecked = $Checked; $c.Margin = '0,4,0,4'
    if ($Tip) { $c.ToolTip = $Tip }
    $c
}

function Set-WXWzPage([int]$Index) {
    $Script:Wz.Page = $Index
    for ($i = 0; $i -lt $Script:Wz.Pages.Count; $i++) { $Script:Wz.Pages[$i].View.Visibility = if ($i -eq $Index) { 'Visible' } else { 'Collapsed' } }
    for ($i = 0; $i -lt $Script:Wz.StepLabels.Count; $i++) {
        $l = $Script:Wz.StepLabels[$i]
        $l.Foreground = New-WXBrush $(if ($i -eq $Index) { '#22D3EE' } elseif ($i -lt $Index) { '#9FC3D8' } else { '#3E6A86' })
        $l.Background = if ($i -eq $Index) { New-WXBrush '#0C2235' } else { $null }
    }
    $run = $Index -eq 6
    $Script:Wz.WzBack.Visibility = if ($Index -gt 0 -and -not $run) { 'Visible' } else { 'Collapsed' }
    $Script:Wz.WzNext.Content = switch ($Index) { 5 { '▶  Iniciar configuración' } 6 { 'Cerrar' } default { 'Siguiente  ▸' } }
    $Script:Wz.WzHint.Text = switch ($Index) {
        0 { 'Puedes cerrar el asistente y abrirlo más tarde desde Estado del sistema.' }
        1 { 'Solo se instalan controladores de los fabricantes (NVIDIA, ASUS, Dell...), nunca de Windows Update.' }
        5 { 'A partir de aquí todo es automático: no hace falta que estés delante.' }
        6 { 'El detalle de cada paso aparece en la consola de WinX.' }
        default { '' }
    }
    if ($Index -eq 1 -and -not $Script:Wz.DrvLoaded -and -not $Script:Wz.DrvLoading) { Start-WXWzDriverScan }
    if ($Index -eq 5) { Update-WXWzSummary }
}

# ---------- Página 2: controladores ----------
function Start-WXWzDriverScan {
    $Script:Wz.DrvLoading = $true
    $Script:Wz.DrvStatus.Text = 'Analizando el hardware y consultando a los fabricantes...'
    $Script:Wz.DrvList.Children.Clear()
    Start-WXJob -Background -Title 'Asistente: buscar controladores oficiales' -Action { param($A) Get-WXDriverPlan } -OnComplete {
        param($out)
        if (-not $Script:Wz) { return }
        $Script:Wz.DrvLoading = $false; $Script:Wz.DrvLoaded = $true
        $Script:Wz.DrvItems = @($out | Where-Object { $_.Method })
        Show-WXWzDrivers
    }
}
function Show-WXWzDrivers {
    $list = $Script:Wz.DrvList; $list.Children.Clear()
    $items = @($Script:Wz.DrvItems)
    $pend = @($items | Where-Object { $_.Status -in 'Instalar', 'Actualizar' }).Count
    $Script:Wz.DrvStatus.Text = if (-not $items.Count) { 'No se ha identificado ningún fabricante con controladores automatizables.' } else { "$pend por instalar o actualizar · $(@($items | Where-Object { $_.Status -eq 'Al día' }).Count) al día · $(@($items | Where-Object { $_.Status -in 'Manual', 'Herramienta' }).Count) desde la web o herramienta del fabricante" }
    foreach ($it in $items) {
        $b = New-Object System.Windows.Controls.Border
        $b.Background = New-WXBrush '#D9081422'; $b.BorderThickness = '3,1,1,1'; $b.Padding = '12,8'; $b.Margin = '0,0,0,6'
        $col = switch ($it.Status) { 'Al día' { '#4ADE80' } 'Actualizar' { '#FBBF24' } 'Instalar' { '#FB923C' } default { '#60A5FA' } }
        $b.BorderBrush = New-WXBrush $col
        $cb = New-Object System.Windows.Controls.CheckBox; $cb.IsChecked = [bool]$it.Selected; $cb.Tag = $it
        $cb.Add_Click({ $this.Tag.Selected = [bool]$this.IsChecked })
        $sp = New-Object System.Windows.Controls.StackPanel
        $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = "$($it.Vendor) · $($it.Category):  $($it.Name)"; $t1.Foreground = New-WXBrush '#FFFFFF'; $t1.TextWrapping = 'Wrap'
        $ver = if ($it.Installed -or $it.Available) { "instalado $(if ($it.Installed) { $it.Installed } else { '—' })  →  disponible $(if ($it.Available) { $it.Available } else { '—' })" } else { '' }
        $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = (@("[$($it.Status.ToUpper())]", $ver, $it.Note) | Where-Object { $_ }) -join '   '; $t2.Foreground = New-WXBrush $col; $t2.FontSize = 11.5; $t2.TextWrapping = 'Wrap'; $t2.FontFamily = 'Cascadia Mono, Consolas'
        Add-WXChildren $sp @($t1, $t2)
        $cb.Content = $sp
        $b.Child = $cb
        [void]$list.Children.Add($b)
    }
}

# ---------- Página 6: resumen ----------
function Get-WXWzSelection {
    $w = $Script:Wz
    $apps = @($w.AppChecks.Keys | Where-Object { $w.AppChecks[$_].IsChecked -eq $true })
    $tweaks = @()
    foreach ($k in $w.TweakChecks.Keys) { if ($w.TweakChecks[$k].IsChecked -eq $true) { $tweaks += @(Get-WXTweaks | Where-Object { $_.Category -eq $k -and $_.Recommended } | ForEach-Object { $_.Id }) } }
    [pscustomobject]@{
        AutoReboot = [bool]($w.ChkReboot.IsChecked -eq $true); Restore = [bool]($w.ChkRestore.IsChecked -eq $true)
        WU = [bool]($w.ChkWU.IsChecked -eq $true); BlockWU = [bool]($w.ChkBlockWU.IsChecked -eq $true)
        Drivers = $(if ($w.DrvLoaded) { @($w.DrvItems) } else { $null }); Apps = $apps; Tweaks = $tweaks
        Emu = $(if ($w.ChkEmu.IsChecked -eq $true) { Get-WXEmuPanelSelection $w.Emu } else { $null })
    }
}
function Update-WXWzSummary {
    $s = Get-WXWzSelection
    $lines = @()
    $lines += '1 · Preparación: ' + $(@(if ($s.Restore) { 'punto de restauración' }; if ($s.BlockWU) { 'bloquear controladores de Windows Update' }) -join ' y ')
    $lines += '2 · Controladores oficiales: ' + $(if ($null -eq $s.Drivers) { 'se detectarán e instalarán automáticamente todos los pendientes' } else { "$(@($s.Drivers | Where-Object { $_.Selected }).Count) seleccionados" })
    $lines += '3 · Reinicio: ' + $(if ($s.AutoReboot) { 'automático si hace falta; WinX continuará al iniciar sesión' } else { 'manual (te lo recordará al final)' })
    $lines += '4 · Windows Update y Defender: ' + $(if ($s.WU) { 'sí (solo sistema, sin controladores)' } else { 'no' })
    $lines += "5 · Aplicaciones: $($s.Apps.Count)" + $(if ($s.Apps.Count) { '  (' + (($s.Apps | Select-Object -First 12 | ForEach-Object { $Script:AppNames[$_] }) -join ', ') + $(if ($s.Apps.Count -gt 12) { '...' }) + ')' })
    $lines += '6 · Emulación: ' + $(if ($s.Emu) { "$($s.Emu.Systems.Count) sistemas en $($s.Emu.Root)$(if ($s.Emu.Frontend) { ' + ES-DE' })" } else { 'no' })
    $lines += "7 · Ajustes recomendados: $($s.Tweaks.Count)"
    $Script:Wz.Summary.Text = $lines -join "`n`n"
}

# ---------- Página 7: progreso ----------
function Update-WXWzProgress {
    $st = Get-WXWizardState
    if (-not $st -or -not $Script:Wz) { return }
    $done = @($st.Done)
    $Script:Wz.PhaseList.Children.Clear()
    foreach ($p in $Script:WzPhases) {
        $skip = @($st.Skipped) -contains $p.Key
        $isDone = $done -contains $p.Key
        $cur = $st.Phase -eq $p.Key -and -not $isDone
        $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = '0,0,0,10'
        $ico = New-Object System.Windows.Controls.TextBlock; $ico.Width = 30; $ico.FontSize = 18
        $ico.Text = if ($skip) { '–' } elseif ($isDone) { '✔' } elseif ($cur) { '▶' } else { '○' }
        $ico.Foreground = New-WXBrush $(if ($skip) { '#3E6A86' } elseif ($isDone) { '#4ADE80' } elseif ($cur) { '#22D3EE' } else { '#3E6A86' })
        [System.Windows.Controls.DockPanel]::SetDock($ico, 'Left'); [void]$row.Children.Add($ico)
        $sp = New-Object System.Windows.Controls.StackPanel
        $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = $p.Name; $t1.FontFamily = 'Bahnschrift'; $t1.FontSize = 15
        $t1.Foreground = New-WXBrush $(if ($cur) { '#FFFFFF' } elseif ($isDone) { '#9FC3D8' } else { '#5E8AA6' })
        $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = $(if ($skip) { 'Omitido' } else { $p.Desc }); $t2.FontSize = 11.5; $t2.Foreground = New-WXBrush '#6E8CA3'
        Add-WXChildren $sp @($t1, $t2); [void]$row.Children.Add($sp)
        [void]$Script:Wz.PhaseList.Children.Add($row)
    }
}

# ---------------------------------------------------------------------
#  Motor: ejecuta las fases una tras otra (cada una es una tarea de WinX)
# ---------------------------------------------------------------------
function Complete-WXWizardPhase([string]$Key, [switch]$Skipped) {
    $st = Get-WXWizardState
    $st.Done = @(@($st.Done) + $Key | Select-Object -Unique)
    if ($Skipped) { $st.Skipped = @(@($st.Skipped) + $Key | Select-Object -Unique) }
    Save-WXWizardState $st
    Update-WXWzProgress
    Step-WXWizard
}

function Step-WXWizard {
    $st = Get-WXWizardState
    if (-not $st) { return }
    $next = $Script:WzPhases | Where-Object { @($st.Done) -notcontains $_.Key } | Select-Object -First 1
    if (-not $next) { Complete-WXWizard; return }
    if (Get-WXForegroundJob) {
        # Hay otra tarea en marcha: se reintenta en unos segundos
        if ($Script:Wz) { $Script:Wz.Now.Text = 'Esperando a que termine la tarea en curso...' }
        $t = New-Object System.Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromSeconds(3)
        $t.Add_Tick({ $this.Stop(); Step-WXWizard }); $t.Start()
        return
    }
    $st.Phase = $next.Key; Save-WXWizardState $st
    Update-WXWzProgress
    if ($Script:Wz) { $Script:Wz.Now.Text = "$($next.Name): $($next.Desc)..."; $Script:Wz.Bar.IsIndeterminate = $true }
    Write-WXLog "==== Asistente · $($next.Name) ====" 'STEP'
    $o = $st.Options
    switch ($next.Key) {
        'prep' {
            Start-WXJob -Title 'Asistente: preparación' -Arguments @{ Restore = [bool]$o.Restore; Block = [bool]$o.BlockWU } -Action {
                param($A)
                Invoke-WXRestoreIfRequested $A.Restore
                if ($A.Block) { Invoke-WXTweak -Id 'gpo.wu.drivers' }
            } -OnComplete { Complete-WXWizardPhase 'prep' }
        }
        'drivers' {
            Start-WXJob -Title 'Asistente: controladores oficiales' -Arguments @{ Items = $st.Drivers } -Action {
                param($A)
                $items = if ($null -eq $A.Items) { @(Get-WXDriverPlan) } else { @($A.Items) }
                Invoke-WXOfficialDrivers -Items $items
            } -OnComplete {
                param($out)
                $res = @($out | Where-Object { $_.DriverResult })[0]
                $s = Get-WXWizardState
                $s.NeedReboot = [bool]$res.Reboot
                $s.Manual = @(@($s.Manual) + @($res.Manual | ForEach-Object { [pscustomobject]@{ Name = "$($_.Vendor): $($_.Name)"; Url = $_.Url } }) | Where-Object { $_ })
                Save-WXWizardState $s
                Complete-WXWizardPhase 'drivers'
            }
        }
        'reboot' {
            if (-not $st.NeedReboot) { Complete-WXWizardPhase 'reboot' -Skipped; return }
            if (-not $o.AutoReboot) { Write-WXLog 'Los controladores necesitan un reinicio: hazlo al terminar el asistente.' 'WARN'; Complete-WXWizardPhase 'reboot' -Skipped; return }
            # Se marca como hecho ANTES de reiniciar: al volver se continúa por Windows Update
            $st.Done = @(@($st.Done) + 'reboot' | Select-Object -Unique); $st.NeedReboot = $false; $st.Phase = 'wu'
            Save-WXWizardState $st
            Register-WXWizardResume
            Start-WXWzRebootCountdown 45 'Controladores instalados. El equipo se reiniciará y WinX continuará solo al iniciar sesión.'
        }
        'wu' {
            if (-not $o.WU) { Complete-WXWizardPhase 'wu' -Skipped; return }
            Start-WXJob -Title 'Asistente: Windows Update y Defender' -Action {
                param($A)
                try { Update-MpSignature -ErrorAction Stop; Write-WXLog 'Firmas de Defender actualizadas.' 'OK' } catch { Write-WXLog "Defender: $($_.Exception.Message)" 'WARN' }
                try { Install-WXWindowsUpdates } catch { Write-WXLog "Windows Update: $($_.Exception.Message)" 'ERROR' }
            } -OnComplete { Complete-WXWizardPhase 'wu' }
        }
        'apps' {
            if (-not @($st.Apps).Count) { Complete-WXWizardPhase 'apps' -Skipped; return }
            Start-WXJob -Title "Asistente: instalar $(@($st.Apps).Count) aplicaciones" -Arguments @{ Ids = @($st.Apps) } -Action {
                param($A)
                if (-not (Initialize-WXWinget)) { Write-WXLog 'winget no está disponible: no se pueden instalar aplicaciones.' 'ERROR'; return }
                $i = 0
                foreach ($id in $A.Ids) { $i++; Write-WXLog "[$i/$($A.Ids.Count)] Instalando $id" 'STEP'; Install-WXApp $id }
            } -OnComplete { Complete-WXWizardPhase 'apps' }
        }
        'emu' {
            if (-not $st.Emu -or -not @($st.Emu.Systems).Count) { Complete-WXWizardPhase 'emu' -Skipped; return }
            Start-WXJob -Title 'Asistente: emulación' -Arguments @{ E = $st.Emu } -Action {
                param($A)
                if (-not (Initialize-WXWinget)) { Write-WXLog 'winget no está disponible.' 'ERROR'; return }
                Install-WXEmulation -Systems @($A.E.Systems) -Root $A.E.Root -Standalone ([bool]$A.E.Standalone) -Frontend ([bool]$A.E.Frontend)
            } -OnComplete { Complete-WXWizardPhase 'emu' }
        }
        'tweaks' {
            if (-not @($st.Tweaks).Count) { Complete-WXWizardPhase 'tweaks' -Skipped; return }
            Start-WXJob -Title "Asistente: $(@($st.Tweaks).Count) ajustes recomendados" -Arguments @{ Ids = @($st.Tweaks) } -Action {
                param($A) foreach ($id in $A.Ids) { Invoke-WXTweak -Id $id }
            } -OnComplete { Complete-WXWizardPhase 'tweaks' }
        }
    }
}

function Start-WXWzRebootCountdown([int]$Seconds, [string]$Message) {
    if (-not $Script:Wz) { Restart-Computer -Force; return }
    $Script:Wz.RebootLeft = $Seconds
    $Script:Wz.RebootBox.Visibility = 'Visible'
    $Script:Wz.RebootMsg.Text = $Message
    $Script:Wz.Bar.IsIndeterminate = $false
    Write-WXLog "Reinicio automático en $Seconds s." 'WARN'
    $Script:Wz.RebootTimer = New-Object System.Windows.Threading.DispatcherTimer
    $Script:Wz.RebootTimer.Interval = [TimeSpan]::FromSeconds(1)
    $Script:Wz.RebootTimer.Add_Tick({
        $Script:Wz.RebootLeft--
        $Script:Wz.RebootCount.Text = "Reiniciando en $($Script:Wz.RebootLeft) s"
        if ($Script:Wz.RebootLeft -le 0) { $this.Stop(); Write-WXLog 'Reiniciando el equipo (el asistente continuará al iniciar sesión)...' 'STEP'; Restart-Computer -Force }
    })
    $Script:Wz.RebootCount.Text = "Reiniciando en $Seconds s"
    $Script:Wz.RebootTimer.Start()
}

function Complete-WXWizard {
    $st = Get-WXWizardState
    $st.Phase = 'done'; $st | Add-Member -NotePropertyName Finished -NotePropertyValue (Get-Date).ToString('s') -Force
    Save-WXWizardState $st
    Unregister-WXWizardResume
    Start-WXJob -Background -Title 'Limpiar instaladores usados' -Action { param($A) Clear-WXInstallerLeftovers | Out-Null }
    Write-WXLog '==== Asistente de configuración terminado ====' 'OK'
    $pendingReboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or [bool]$st.NeedReboot
    if ($Script:Wz) {
        Update-WXWzProgress
        $Script:Wz.Bar.IsIndeterminate = $false; $Script:Wz.Bar.Value = 100
        $Script:Wz.Now.Text = '✔  Configuración terminada.' + $(if ($pendingReboot) { ' Hay cambios que necesitan un reinicio.' } else { '' })
        $Script:Wz.Now.Foreground = New-WXBrush '#4ADE80'
        $Script:Wz.FinalBox.Visibility = 'Visible'
        $Script:Wz.BtnFinalReboot.Visibility = if ($pendingReboot) { 'Visible' } else { 'Collapsed' }
        $Script:Wz.BtnManual.Visibility = if (@($st.Manual).Count) { 'Visible' } else { 'Collapsed' }
        $Script:Wz.WzNext.IsEnabled = $true
    }
    Start-WXStateScore
}

function Start-WXWizardRun {
    $s = Get-WXWzSelection
    $state = [pscustomobject]@{
        Version = 1; Created = (Get-Date).ToString('s'); Phase = 'prep'; Done = @(); Skipped = @(); NeedReboot = $false; Manual = @()
        Options = [pscustomobject]@{ AutoReboot = $s.AutoReboot; Restore = $s.Restore; WU = $s.WU; BlockWU = $s.BlockWU }
        Drivers = $s.Drivers; Apps = $s.Apps; Emu = $s.Emu; Tweaks = $s.Tweaks
    }
    Save-WXWizardState $state
    Write-WXLog "Asistente iniciado: $(@($s.Apps).Count) apps · $(@($s.Tweaks).Count) ajustes · emulación $(if ($s.Emu) { 'sí' } else { 'no' }) · reinicio automático $(if ($s.AutoReboot) { 'sí' } else { 'no' })" 'STEP'
    # Si WinX se cierra o el equipo se reinicia a mitad, también continúa al iniciar sesión
    if ($s.AutoReboot) { Register-WXWizardResume }
    Set-WXWzPage 6
    $Script:Wz.WzNext.IsEnabled = $false
    Update-WXWzProgress
    Step-WXWizard
}

# ---------------------------------------------------------------------
#  Mostrar el asistente
#  -Resume: hay una configuración a medias (abre el progreso)
#  -AutoContinue: tras un reinicio, continúa sin preguntar
# ---------------------------------------------------------------------
function Show-WXWizard {
    param([switch]$Resume, [switch]$AutoContinue)
    if ($Script:Wz -and $Script:Wz.Win.IsVisible) { $Script:Wz.Win.Activate(); return }
    Write-WXLog 'Asistente de configuración abierto.' 'UI'
    $Script:Wz = New-WXWizardWindow
    $w = $Script:Wz
    $w.Pages = @(); $w.StepLabels = @(); $w.AppChecks = @{}; $w.TweakChecks = @{}; $w.DrvItems = @(); $w.DrvLoaded = $false; $w.DrvLoading = $false

    # Barra de pasos
    $names = 'Bienvenida', 'Controladores', 'Aplicaciones', 'Emulación', 'Ajustes', 'Resumen', 'Instalación'
    for ($i = 0; $i -lt $names.Count; $i++) {
        $l = New-Object System.Windows.Controls.TextBlock
        $l.Text = '{0:D2}  {1}' -f ($i + 1), $names[$i].ToUpper(); $l.FontFamily = 'Bahnschrift'; $l.FontSize = 14; $l.Padding = '22,10,10,10'
        [void]$w.WzSteps.Children.Add($l); $w.StepLabels += $l
    }

    # 1 · Bienvenida
    $age = Get-WXOsAgeHours
    $p = New-WXWzPage 'Configuremos este equipo' ("Windows se instaló hace $(if ($age -lt 48) { '{0:N0} horas' -f $age } else { '{0:N0} días' -f ($age / 24) }). " +
        'El asistente deja el equipo listo sin que tengas que estar delante: primero instala los controladores OFICIALES de cada fabricante, reinicia si hace falta y, al iniciar sesión, WinX se abre solo y continúa con Windows Update, las aplicaciones, la emulación y los ajustes.')
    $info = New-WXText "Equipo: $(try { Get-WXSystemSummary } catch { '' })"; $info.FontFamily = 'Cascadia Mono, Consolas'; $info.FontSize = 11.5; $info.Foreground = New-WXBrush '#22D3EE'
    $g = New-WXGroup 'Opciones'
    $sp = New-Object System.Windows.Controls.StackPanel
    $w.ChkReboot  = New-WXWzCheck 'Reiniciar automáticamente cuando haga falta y continuar al iniciar sesión' $true 'Crea una tarea programada temporal que vuelve a abrir WinX al iniciar sesión; se borra al terminar.'
    $w.ChkRestore = New-WXWzCheck 'Crear un punto de restauración antes de empezar' $true
    $w.ChkWU      = New-WXWzCheck 'Instalar actualizaciones de Windows y firmas de Defender (solo sistema, nunca controladores)' $true
    $w.ChkBlockWU = New-WXWzCheck 'Impedir que Windows Update sustituya los controladores oficiales' $true 'Directiva ExcludeWUDriversInQualityUpdate'
    Add-WXChildren $sp @($w.ChkReboot, $w.ChkRestore, $w.ChkWU, $w.ChkBlockWU); $g.Content = $sp
    Add-WXChildren $p.Body @($info, $g); $w.Pages += $p

    # 2 · Controladores
    $p = New-WXWzPage 'Controladores oficiales' 'WinX revisa los componentes uno a uno y busca el controlador del fabricante REAL de cada chip (Intel, Realtek, AMD, Broadcom, Qualcomm, MediaTek...), además de NVIDIA, la placa (ASUS) y las herramientas de Dell/Lenovo/HP. De todas las fuentes se queda con la versión más nueva y solo si supera a la instalada. Cada paquete se verifica (firma del fabricante, SHA y el ID exacto del dispositivo) antes de instalarse.'
    $w.DrvStatus = New-WXText 'Se analizará al entrar en este paso.'; $w.DrvStatus.Foreground = New-WXBrush '#22D3EE'
    $w.DrvList = New-Object System.Windows.Controls.StackPanel
    $rescan = New-WXButton '⟳  Volver a buscar' { Start-WXWzDriverScan }; $rescan.HorizontalAlignment = 'Left'; $rescan.Margin = '0,0,0,10'
    Add-WXChildren $p.Body @($w.DrvStatus, $rescan, $w.DrvList); $w.Pages += $p

    # 3 · Aplicaciones
    $p = New-WXWzPage 'Aplicaciones' 'Marca lo que quieras instalar. Todo se descarga de su fuente oficial con winget (o Microsoft Store) y se instala en silencio.'
    $pr = New-Object System.Windows.Controls.WrapPanel; $pr.Margin = '0,0,0,10'
    Add-WXChildren $pr @(
        (New-WXButton '🎮  Gaming (lanzadores + runtimes)' { foreach ($id in $Script:WzPresets.Gaming) { if ($Script:Wz.AppChecks.ContainsKey($id)) { $Script:Wz.AppChecks[$id].IsChecked = $true } } } 'AccentButton'),
        (New-WXButton 'Esenciales' { foreach ($id in $Script:WzPresets.Esenciales) { if ($Script:Wz.AppChecks.ContainsKey($id)) { $Script:Wz.AppChecks[$id].IsChecked = $true } } }),
        (New-WXButton 'Todos los lanzadores' { foreach ($c in ($Script:AppCatalog | Where-Object { $_.category -eq 'Juegos y lanzadores' }).apps) { $Script:Wz.AppChecks[$c.id].IsChecked = $true } }),
        (New-WXButton 'Ninguna' { foreach ($c in $Script:Wz.AppChecks.Values) { $c.IsChecked = $false } }))
    $wrap = New-Object System.Windows.Controls.WrapPanel
    foreach ($cat in $Script:AppCatalog) {
        if ($cat.category -eq 'Emulación') { continue }   # tiene su propio paso
        $gb = New-WXGroup $cat.category 255
        $csp = New-Object System.Windows.Controls.StackPanel
        foreach ($a in $cat.apps) {
            $cb = New-Object System.Windows.Controls.CheckBox; $cb.Content = $a.name; $cb.Tag = $a.id; $cb.Margin = '0,2,0,2'
            [void]$csp.Children.Add($cb); $w.AppChecks[$a.id] = $cb
        }
        $gb.Content = $csp; [void]$wrap.Children.Add($gb)
    }
    Add-WXChildren $p.Body @($pr, $wrap); $w.Pages += $p

    # 4 · Emulación
    $p = New-WXWzPage 'Emulación' 'RetroArch con los núcleos oficiales de libretro, emuladores independientes y ES-DE, todo configurado: idioma, mandos automáticos, carpetas de juegos, BIOS, partidas y estados.'
    $w.ChkEmu = New-WXWzCheck 'Instalar y configurar la emulación' $false
    $w.ChkEmu.FontSize = 15
    $w.Emu = New-WXEmuPanel
    $w.Emu.Root.IsEnabled = $false
    $w.ChkEmu.Tag = $w.Emu.Root
    $w.ChkEmu.Add_Click({ $this.Tag.IsEnabled = [bool]$this.IsChecked })
    Add-WXChildren $p.Body @($w.ChkEmu, $w.Emu.Root); $w.Pages += $p

    # 5 · Ajustes
    $p = New-WXWzPage 'Privacidad y rendimiento' 'Se aplican solo los ajustes marcados como RECOMENDADOS de cada categoría. Todos se pueden deshacer después desde Ajustes o Seguridad y privacidad.'
    $all = @(Get-WXTweaks)
    foreach ($c in @(@{ K = 'Privacidad'; T = 'Privacidad: telemetría, publicidad, seguimiento'; On = $true }, @{ K = 'Debloat'; T = 'Debloat: aplicaciones y componentes innecesarios'; On = $true },
                     @{ K = 'Rendimiento'; T = 'Rendimiento: modo juego, programación de GPU, energía'; On = $true }, @{ K = 'Seguridad'; T = 'Seguridad básica'; On = $true },
                     @{ K = 'Ajustes'; T = 'Ajustes de Windows (Explorador, menú Inicio...)'; On = $false })) {
        $n = @($all | Where-Object { $_.Category -eq $c.K -and $_.Recommended }).Count
        if (-not $n) { continue }
        $cb = New-WXWzCheck "$($c.T)  ($n ajustes)" $c.On ((@($all | Where-Object { $_.Category -eq $c.K -and $_.Recommended } | ForEach-Object { "• $($_.Name)" }) | Select-Object -First 25) -join "`n")
        [void]$p.Body.Children.Add($cb); $w.TweakChecks[$c.K] = $cb
    }
    $w.Pages += $p

    # 6 · Resumen
    $p = New-WXWzPage 'Resumen' 'Esto es lo que se va a hacer, en este orden:'
    $w.Summary = New-WXText ''; $w.Summary.FontSize = 14.5
    [void]$p.Body.Children.Add($w.Summary); $w.Pages += $p

    # 7 · Instalación (progreso)
    $p = New-WXWzPage 'Instalación' ''
    $w.Now = New-WXText 'Preparando...'; $w.Now.Foreground = New-WXBrush '#22D3EE'; $w.Now.FontSize = 15
    $w.Bar = New-Object System.Windows.Controls.ProgressBar; $w.Bar.Height = 4; $w.Bar.Margin = '0,0,0,18'; $w.Bar.IsIndeterminate = $true
    $w.PhaseList = New-Object System.Windows.Controls.StackPanel
    # Cuenta atrás de reinicio
    $w.RebootBox = New-Object System.Windows.Controls.Border; $w.RebootBox.Visibility = 'Collapsed'; $w.RebootBox.BorderBrush = New-WXBrush '#FBBF24'; $w.RebootBox.BorderThickness = '1'; $w.RebootBox.Padding = '14'; $w.RebootBox.Margin = '0,10,0,0'
    $rb = New-Object System.Windows.Controls.StackPanel
    $w.RebootMsg = New-WXText ''; $w.RebootCount = New-WXText '' -Size 20; $w.RebootCount.Foreground = New-WXBrush '#FBBF24'; $w.RebootCount.FontFamily = 'Bahnschrift'
    $rbb = New-Object System.Windows.Controls.StackPanel; $rbb.Orientation = 'Horizontal'
    Add-WXChildren $rbb @(
        (New-WXButton 'Reiniciar ahora' { $Script:Wz.RebootTimer.Stop(); Restart-Computer -Force } 'AccentButton'),
        (New-WXButton 'Posponer (reiniciaré yo)' { $Script:Wz.RebootTimer.Stop(); $Script:Wz.RebootBox.Visibility = 'Collapsed'; $Script:Wz.Now.Text = 'Reinicio pospuesto: el asistente continuará cuando reinicies e inicies sesión.'; Write-WXLog 'Reinicio pospuesto por el usuario.' 'UI'; $Script:Wz.WzNext.IsEnabled = $true }))
    Add-WXChildren $rb @($w.RebootMsg, $w.RebootCount, $rbb); $w.RebootBox.Child = $rb
    # Final
    $w.FinalBox = New-Object System.Windows.Controls.StackPanel; $w.FinalBox.Visibility = 'Collapsed'; $w.FinalBox.Orientation = 'Horizontal'; $w.FinalBox.Margin = '0,14,0,0'
    $w.BtnFinalReboot = New-WXButton 'Reiniciar ahora' { Restart-Computer -Force } 'AccentButton'
    $w.BtnManual = New-WXButton 'Abrir webs de controladores manuales' { foreach ($m in @((Get-WXWizardState).Manual)) { if ($m.Url) { Start-Process $m.Url } } }
    Add-WXChildren $w.FinalBox @($w.BtnFinalReboot, $w.BtnManual, (New-WXButton 'Ver puntuación del sistema' { $Script:Wz.Win.Close(); $UI.Tabs.SelectedItem = $tabState; $Script:StateInner.SelectedItem = $tabStSummary }))
    Add-WXChildren $p.Body @($w.Now, $w.Bar, $w.PhaseList, $w.RebootBox, $w.FinalBox); $w.Pages += $p

    # Navegación
    $w.WzBack.Add_Click({ if ($Script:Wz.Page -gt 0) { Set-WXWzPage ($Script:Wz.Page - 1) } })
    $w.WzNext.Add_Click({
        switch ($Script:Wz.Page) {
            5 {
                if ((Get-WXWzSelection).Apps.Count -or (Get-WXWzSelection).Emu) { if (-not (Test-WXWinget) -and -not (Confirm-WX 'winget aún no está disponible. WinX intentará activarlo durante la instalación. ¿Continuar?')) { return } }
                Start-WXWizardRun
            }
            6 {
                if ((Test-WXWizardPending) -and -not $Script:Wz.Running) { $Script:Wz.Running = $true; $Script:Wz.WzNext.IsEnabled = $false; $Script:Wz.WzNext.Content = 'Cerrar'; Step-WXWizard }
                else { $Script:Wz.Win.Close() }
            }
            default { Set-WXWzPage ($Script:Wz.Page + 1) }
        }
    })
    $w.WzX.Add_Click({ $Script:Wz.Win.Close() })
    $w.Win.Add_Closing({
        param($s, $e)
        if ((Get-WXForegroundJob) -and (Test-WXWizardPending)) {
            if (-not (Confirm-WX "El asistente sigue trabajando. Si cierras esta ventana, la tarea en curso terminará y el resto continuará la próxima vez que abras el asistente (o al reiniciar).`n`n¿Cerrar la ventana?")) { $e.Cancel = $true; return }
        }
        if ($Script:Wz.RebootTimer) { $Script:Wz.RebootTimer.Stop() }
        if (-not (Get-WXWizardState)) { Save-WXWizardState ([pscustomobject]@{ Version = 1; Phase = ''; Dismissed = (Get-Date).ToString('s') }) }
    })
    $w.Win.Add_Closed({ $Script:Wz = $null; Write-WXLog 'Asistente cerrado.' 'UI' })

    if ($Resume) {
        $st = Get-WXWizardState
        Set-WXWzPage 6
        $w.WzSub.Text = '// continuando la configuración'
        Update-WXWzProgress
        if ($AutoContinue) {
            $w.Running = $true; $w.WzNext.IsEnabled = $false
            $w.Now.Text = 'Continuando la configuración en 5 s...'
            $t = New-Object System.Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromSeconds(5)
            $t.Add_Tick({ $this.Stop(); if ($Script:Wz) { Step-WXWizard } }); $t.Start()
        } else {
            $w.Now.Text = "Hay una configuración a medias (fase: $($st.Phase)). Pulsa Continuar para seguir."
            $w.Bar.IsIndeterminate = $false
            $w.WzNext.Content = '▶  Continuar'
        }
    } else { Set-WXWzPage 0 }
    $w.Win.Show()
}

function Invoke-WXWizardStartup {
    # Al arrancar WinX: continuar una configuración pendiente o abrir el asistente en un Windows recién instalado
    param([switch]$AutoContinue)
    $st = Get-WXWizardState
    if ($st -and $st.Phase -and $st.Phase -ne 'done') { Show-WXWizard -Resume -AutoContinue:$AutoContinue; return }
    if ($AutoContinue) { Unregister-WXWizardResume; return }   # la tarea quedó huérfana
    if (-not $st -and (Get-WXOsAgeHours) -lt 24) {
        Write-WXLog 'Windows se instaló hace menos de un día: se abre el asistente de configuración.' 'STEP'
        Show-WXWizard
    }
}
