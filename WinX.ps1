<#
.SYNOPSIS
    WinX - Herramienta de administración de Windows (instalar/desinstalar apps, debloat,
    privacidad, seguridad, directivas, ajustes, mantenimiento y licencia).
.NOTES
    Ejecutar con Iniciar-WinX.bat o:  powershell -ExecutionPolicy Bypass -File .\WinX.ps1
    Requiere Windows 10/11 y permisos de administrador (se solicitan automáticamente).
#>
[CmdletBinding()]
param(
    # Mantiene visible la ventana de PowerShell (solo para depurar); por defecto se oculta
    [switch]$Consola,
    # Lo usa la tarea programada tras un reinicio: continúa el asistente sin preguntar
    [switch]$Asistente,
    # No buscar ni instalar versiones nuevas al arrancar
    [switch]$SinActualizar
)
$Script:LaunchArgs = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`"" +
    $(if ($Consola) { ' -Consola' } else { '' }) + $(if ($Asistente) { ' -Asistente' } else { '' }) + $(if ($SinActualizar) { ' -SinActualizar' } else { '' })

# ---------------------------------------------------------------------
#  Arranque: Windows PowerShell 5.1, administrador, STA y sin ventana de consola.
#  Toda la salida va a la consola integrada del panel y al archivo de log,
#  así que la ventana negra de PowerShell no hace falta.
# ---------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$needRelaunch = $PSVersionTable.PSEdition -eq 'Core' -or -not $isAdmin -or [Threading.Thread]::CurrentThread.ApartmentState -ne 'STA' -or
                (-not $Consola -and $env:WINX_HIDDEN -ne '1')
if ($needRelaunch) {
    $env:WINX_HIDDEN = '1'   # lo hereda el proceso hijo: evita relanzar en bucle
    $sp = @{ FilePath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"; ArgumentList = $Script:LaunchArgs }
    if (-not $Consola) { $sp.WindowStyle = 'Hidden' }
    if (-not $isAdmin) { $sp.Verb = 'RunAs' }
    try { Start-Process @sp }
    catch {
        Add-Type -AssemblyName PresentationFramework
        [void][System.Windows.MessageBox]::Show('WinX necesita permisos de administrador para funcionar.', 'WinX', 'OK', 'Warning')
    }
    exit
}

# Por si la ventana sigue visible (p. ej. se lanzó desde una consola ya abierta), se oculta
if (-not $Consola) {
    try {
        if (-not ('WinX.ConsoleWin' -as [type])) {
            Add-Type -Name ConsoleWin -Namespace WinX -MemberDefinition '[DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);'
        }
        $h = [WinX.ConsoleWin]::GetConsoleWindow()
        if ($h -ne [IntPtr]::Zero) { [void][WinX.ConsoleWin]::ShowWindow($h, 0) }
    } catch {}
}

$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = 'WinX (consola de depuración)'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$Global:WXRoot = $PSScriptRoot
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms, Microsoft.VisualBasic
# Identidad propia en la barra de tareas: WinX aparece con su icono y no agrupado con PowerShell
try {
    if (-not ('WinX.Shell' -as [type])) {
        Add-Type -Name Shell -Namespace WinX -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);'
    }
    [void][WinX.Shell]::SetCurrentProcessExplicitAppUserModelID('WinX.ControlDeSistema')
} catch {}

# Actualización automática: si hay una versión nueva en GitHub se instala y WinX se reinicia con ella
$Global:WXUpdateInfo = $null
if ($env:WINX_UPDATED -eq '1') {
    $env:WINX_UPDATED = $null
    $Global:WXUpdateInfo = @{ Status = 'updated'; Version = "$(Get-Content -LiteralPath (Join-Path $WXRoot 'version.txt') -TotalCount 1 -ErrorAction SilentlyContinue)".Trim() }
} elseif (-not $SinActualizar) {
    try {
        . (Join-Path $WXRoot 'modules\Updater.ps1')
        $Global:WXUpdateInfo = Invoke-WXSelfUpdate -Root $WXRoot
        if ($Global:WXUpdateInfo.Status -eq 'updated') {
            $env:WINX_UPDATED = '1'   # el proceso nuevo no vuelve a comprobar y anota la actualización en la consola
            $sp = @{ FilePath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"; ArgumentList = $Script:LaunchArgs; WorkingDirectory = $WXRoot }
            if (-not $Consola) { $sp.WindowStyle = 'Hidden' }
            Start-Process @sp
            exit
        }
    } catch { $Global:WXUpdateInfo = @{ Status = 'failed'; Message = $_.Exception.Message } }
}

$Global:WXSync = [hashtable]::Synchronized(@{
    LogQueue    = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    RestoreDone = $false
    Progress    = [hashtable]::Synchronized(@{})   # "Winget|Id" / "App|Id" -> progreso real de cada elemento
    ProgressVer = 0
    UpdLock     = New-Object object               # una sola búsqueda de actualizaciones a la vez
})

. (Join-Path $WXRoot 'modules\Core.ps1')
foreach ($mod in Get-ChildItem -LiteralPath (Join-Path $WXRoot 'modules') -Filter '*.ps1' | Where-Object { $_.Name -ne 'Core.ps1' }) { . $mod.FullName }
trap {
    $msg = "Error inesperado: $($_.Exception.Message)`n$($_.InvocationInfo.PositionMessage)"
    try { Write-WXLog $msg 'ERROR' } catch {}
    [void][System.Windows.MessageBox]::Show($msg, 'WinX', 'OK', 'Error')
    continue
}

if (-not ('WXProgram' -as [type])) {
    $refs = @([System.Windows.Media.ImageSource].Assembly.Location, [System.Windows.Int32Rect].Assembly.Location,
              [System.Xaml.XamlType].Assembly.Location, [System.Uri].Assembly.Location)
    Add-Type -Language CSharp -ReferencedAssemblies $refs -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

public static class WXIcons {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern uint ExtractIconEx(string file, int index, IntPtr[] large, IntPtr[] small, uint count);
    [DllImport("user32.dll")]
    static extern bool DestroyIcon(IntPtr h);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEINFO {
        public IntPtr hIcon; public int iIcon; public uint dwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string szTypeName;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr SHGetFileInfo(string path, uint attr, ref SHFILEINFO info, uint size, uint flags);

    static ImageSource _generic;

    static ImageSource FromHIcon(IntPtr h) {
        BitmapSource src = Imaging.CreateBitmapSourceFromHIcon(h, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
        src.Freeze();
        return src;
    }

    static ImageSource Shell(string path, bool useAttributes) {
        SHFILEINFO info = new SHFILEINFO();
        uint flags = 0x100 | (useAttributes ? 0x10u : 0u);   // SHGFI_ICON | SHGFI_USEFILEATTRIBUTES
        SHGetFileInfo(path, 0x80, ref info, (uint)Marshal.SizeOf(info), flags);
        if (info.hIcon == IntPtr.Zero) return null;
        try { return FromHIcon(info.hIcon); } finally { DestroyIcon(info.hIcon); }
    }

    public static ImageSource Generic() {
        if (_generic == null) { try { _generic = Shell("app.exe", true); } catch { } }
        return _generic;
    }

    public static ImageSource FromFile(string file, int index) {
        try {
            if (string.IsNullOrEmpty(file) || !File.Exists(file)) return null;
            string ext = Path.GetExtension(file).ToLowerInvariant();
            if (ext == ".png" || ext == ".jpg" || ext == ".jpeg" || ext == ".bmp") {
                BitmapImage bi = new BitmapImage();
                bi.BeginInit(); bi.CacheOption = BitmapCacheOption.OnLoad; bi.DecodePixelWidth = 32;
                bi.UriSource = new Uri(file); bi.EndInit(); bi.Freeze();
                return bi;
            }
            IntPtr[] large = new IntPtr[1]; IntPtr[] small = new IntPtr[1];
            uint n = ExtractIconEx(file, index, large, small, 1);
            try {
                IntPtr h = large[0] != IntPtr.Zero ? large[0] : small[0];
                if (n > 0 && h != IntPtr.Zero) return FromHIcon(h);
            } finally {
                if (large[0] != IntPtr.Zero) DestroyIcon(large[0]);
                if (small[0] != IntPtr.Zero) DestroyIcon(small[0]);
            }
            return Shell(file, false);
        } catch { return null; }
    }

    // DisplayIcon admite "ruta", "\"ruta\"", "ruta,indice"
    public static ImageSource FromDisplayIcon(string spec, string installLocation) {
        ImageSource img = null;
        if (!string.IsNullOrWhiteSpace(spec)) {
            string s = Environment.ExpandEnvironmentVariables(spec.Trim());
            int index = 0;
            int comma = s.LastIndexOf(',');
            if (comma > 0) {
                int parsed;
                if (int.TryParse(s.Substring(comma + 1).Trim(), out parsed)) { index = parsed; s = s.Substring(0, comma); }
            }
            s = s.Trim().Trim('"');
            img = FromFile(s, index);
        }
        if (img == null && !string.IsNullOrEmpty(installLocation) && Directory.Exists(installLocation)) {
            try {
                foreach (string exe in Directory.GetFiles(installLocation, "*.exe")) {
                    string name = Path.GetFileName(exe).ToLowerInvariant();
                    if (name.StartsWith("unins") || name.StartsWith("uninst") || name.Contains("update") || name.Contains("crash")) continue;
                    img = FromFile(exe, 0);
                    if (img != null) break;
                }
            } catch { }
        }
        return img ?? Generic();
    }
}

public class WXBindable : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    protected void Raise(string n) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(n)); }
    private bool _selected;
    public bool Selected { get { return _selected; } set { _selected = value; Raise("Selected"); } }
}
public class WXProgram : WXBindable {
    public string Name { get; set; }
    public string Version { get; set; }
    public string Publisher { get; set; }
    public double SizeMB { get; set; }
    public string InstallDate { get; set; }
    public string Kind { get; set; }
    public string Scope { get; set; }
    public string UninstallString { get; set; }
    public string QuietUninstallString { get; set; }
    public string InstallLocation { get; set; }
    public string RegKey { get; set; }
    public string PackageFullName { get; set; }
    public ImageSource Icon { get; set; }
}
// Progreso de una fila (instalación o actualización): la barra avanza suavemente hacia Target
public class WXProgress : WXBindable {
    double _v, _t; bool _ind; string _txt = ""; Visibility _vis = Visibility.Collapsed; Brush _fill;
    public double Value { get { return _v; } set { _v = value; Raise("Value"); } }
    public double Target { get { return _t; } set { _t = value; } }
    public bool Indeterminate { get { return _ind; } set { if (_ind != value) { _ind = value; Raise("Indeterminate"); } } }
    public string Text { get { return _txt; } set { if (_txt != value) { _txt = value; Raise("Text"); } } }
    public Visibility Shown { get { return _vis; } set { if (_vis != value) { _vis = value; Raise("Shown"); } } }
    public Brush Fill { get { return _fill; } set { _fill = value; Raise("Fill"); } }
    public string State { get; set; }
    // Un paso de la animación; devuelve true mientras siga moviéndose
    public bool Step() {
        double d = _t - _v;
        if (Math.Abs(d) < 0.4) { if (_v != _t) Value = _t; return false; }
        Value = _v + d * 0.3;
        return true;
    }
}
public class WXLeftover : WXBindable {
    public string Kind { get; set; }
    public string Path { get; set; }
    public string Detail { get; set; }
    public double SizeMB { get; set; }
    public string Program { get; set; }
}
public class WXPolicyRow : WXBindable {
    public string Name { get; set; }
    private string _state;
    public string State { get { return _state; } set { _state = value; Raise("State"); } }
    public string Scope { get; set; }
    public string ScopeLabel { get; set; }
    public string CategoryPath { get; set; }
    public string Id { get; set; }
    public object Def { get; set; }
}
public class WXSecRow : WXBindable {
    public string Section { get; set; }
    public string Area { get; set; }
    public string Key { get; set; }
    public string Label { get; set; }
    public string Value { get; set; }
    public string Raw { get; set; }
    public string Kind { get; set; }
    public string Hint { get; set; }
    public int RegType { get; set; }
    private string _nv;
    public string NewValue { get { return _nv; } set { _nv = value; Raise("NewValue"); } }
}
public class WXAuditResult : WXBindable {
    public string Id { get; set; }
    public string Category { get; set; }
    public string Name { get; set; }
    public string Severity { get; set; }
    public string Status { get; set; }
    public string StatusText { get; set; }
    public string Icon { get; set; }
    public string Color { get; set; }
    public string Value { get; set; }
    public string Detail { get; set; }
    public string Description { get; set; }
    public string Remediation { get; set; }
    public string Fix { get; set; }
    public int Order { get; set; }
    public int Rank { get; set; }
}
public class WXAuditRow : WXBindable {
    public string Name { get; set; }
    public string Guid { get; set; }
    private bool _s, _f;
    public bool Success { get { return _s; } set { _s = value; Raise("Success"); } }
    public bool Failure { get { return _f; } set { _f = value; Raise("Failure"); } }
    public bool OrigSuccess { get; set; }
    public bool OrigFailure { get; set; }
}
'@
}

# ---------------------------------------------------------------------
#  Interfaz
# ---------------------------------------------------------------------
$xamlText = Get-Content -LiteralPath (Join-Path $WXRoot 'ui\MainWindow.xaml') -Raw -Encoding UTF8
try {
    $Window = [Windows.Markup.XamlReader]::Parse($xamlText)
} catch {
    [System.Windows.MessageBox]::Show("No se pudo cargar la interfaz:`n$($_.Exception.Message)", 'WinX', 'OK', 'Error') | Out-Null
    exit 1
}
$UI = @{}
foreach ($m in [regex]::Matches($xamlText, 'x:Name="([^"]+)"')) {
    $n = $m.Groups[1].Value
    $el = $Window.FindName($n)
    if ($el) { $UI[$n] = $el }
}

# ---------- Logo e icono de la aplicación ----------
try {
    $logoCanvas = [Windows.Markup.XamlReader]::Parse((Get-Content -LiteralPath (Join-Path $WXRoot 'assets\logo.xaml') -Raw -Encoding UTF8))
    $UI.LogoHost.Child = $logoCanvas
} catch { Write-WXLog "No se pudo cargar el logo: $($_.Exception.Message)" 'WARN' }
$Global:WXIconFile = Join-Path $WXRoot 'assets\winx.ico'
if (Test-Path -LiteralPath $Global:WXIconFile) {
    # Se lee en memoria: cargarlo desde la ruta deja el archivo bloqueado mientras WinX está abierto
    # y la actualización automática no podría sustituirlo
    try {
        $ms = New-Object System.IO.MemoryStream (, [IO.File]::ReadAllBytes($Global:WXIconFile))
        $Window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create($ms, 'None', 'OnLoad')
    } catch {}
}

# ---------- Barra de título propia (WindowChrome) ----------
$UI.BtnWinMin.Add_Click({ $Window.WindowState = 'Minimized' })
$UI.BtnWinMax.Add_Click({ $Window.WindowState = if ($Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } })
$UI.BtnWinClose.Add_Click({ $Window.Close() })
$Window.Add_StateChanged({
    # Sin bordes de Windows, una ventana maximizada se sale unos píxeles de la pantalla: se compensa con un margen
    $max = $Window.WindowState -eq 'Maximized'
    $UI.RootGrid.Margin = if ($max) { '7' } else { '0' }
    $UI.BtnWinMax.Content = if ($max) { [string][char]0xE923 } else { [string][char]0xE922 }
})

function New-WXBrush([string]$Hex) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($Hex) }
$Script:BrushOk    = New-WXBrush '#4ADE80'
$Script:BrushMuted = New-WXBrush '#4E6E86'
$Script:BrushStar  = New-WXBrush '#FBBF24'
$Script:BrushText  = New-WXBrush '#CFE8F5'
$Script:BrushInfo  = New-WXBrush '#6E8CA3'
$Script:BrushLevel = @($null, (New-WXBrush '#4ADE80'), (New-WXBrush '#60A5FA'), (New-WXBrush '#F87171'))

function Get-WXFirstLine([string]$Text) { (("$Text" -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 1) }
function Show-WXMsg([string]$Text, [string]$Icon = 'Information') {
    Write-WXLog "Aviso mostrado: $(Get-WXFirstLine $Text)" 'UI'
    [void][System.Windows.MessageBox]::Show($Window, $Text, 'WinX', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]$Icon)
}
function Confirm-WX([string]$Text) {
    $r = [System.Windows.MessageBox]::Show($Window, $Text, 'WinX', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning) -eq [System.Windows.MessageBoxResult]::Yes
    Write-WXLog ("Confirmación: {0}  →  {1}" -f (Get-WXFirstLine $Text), $(if ($r) { 'SÍ' } else { 'NO' })) 'UI'
    $r
}
function Test-WXRestoreChecked { [bool]($UI.ChkRestorePoint.IsChecked -eq $true) }

function New-WXButton {
    param([string]$Text, [scriptblock]$OnClick, [string]$Style, [string]$ToolTip, $Tag)
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text
    if ($Style) { $b.Style = $Window.FindResource($Style) }
    if ($ToolTip) { $b.ToolTip = $ToolTip }
    if ($null -ne $Tag) { $b.Tag = $Tag }
    if ($OnClick) { $b.Add_Click($OnClick) }
    $b
}
function New-WXGroup {
    param([string]$Header, [double]$Width = 0)
    $g = New-Object System.Windows.Controls.GroupBox
    $g.Header = $Header
    if ($Width) { $g.Width = $Width }
    $g
}
function New-WXText {
    param([string]$Text, [switch]$Muted, [double]$Size = 0)
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text; $t.TextWrapping = 'Wrap'; $t.Margin = '0,0,0,8'
    if ($Muted) { $t.Foreground = $Script:BrushInfo }
    if ($Size) { $t.FontSize = $Size }
    $t
}
function Add-WXChildren($Panel, [object[]]$Children) { foreach ($c in $Children) { if ($c) { [void]$Panel.Children.Add($c) } } }

# ---------------------------------------------------------------------
#  Tareas en segundo plano (la interfaz no se congela)
#  Todo lo que hacen llega a la consola: sus mensajes, los programas que
#  ejecutan, los cambios de registro y sus flujos de error, aviso,
#  información y detalle (verbose).
# ---------------------------------------------------------------------
$Global:WXSync.VerboseLog = $true
$Script:Jobs = New-Object System.Collections.ArrayList
function Get-WXForegroundJob { @($Script:Jobs | Where-Object { -not $_.Background })[0] }
function Update-WXBusy {
    $fg = Get-WXForegroundJob
    $any = $Script:Jobs.Count -gt 0
    $UI.PrgBusy.IsIndeterminate = $any
    $UI.TxtStatus.Text = if ($fg) { "Trabajando: $($fg.Title) ..." } elseif ($any) { "En segundo plano: $($Script:Jobs[0].Title) ..." } else { 'Listo' }
}

# ---------------------------------------------------------------------
#  Barras de progreso por elemento: las tareas publican el progreso real en
#  WXSync.Progress (Set-WXProgress) y el temporizador lo pinta en la fila del
#  programa correspondiente, con la barra avanzando de forma suave.
# ---------------------------------------------------------------------
$Script:AppProg = @{}                                    # Instalar: id -> lista de WXProgress
$Script:ProgActive = New-Object 'System.Collections.Generic.HashSet[object]'
$Script:ProgVerSeen = -1
$Script:ProgBrush = @{
    queued = New-WXBrush '#3E6A86'; run = New-WXBrush '#22D3EE'; ok = New-WXBrush '#4ADE80'; fail = New-WXBrush '#F87171'
}
function Set-WXProgressView($o, $p) {
    switch ($p.State) {
        'clear' { $o.Shown = 'Collapsed'; $o.Indeterminate = $false; $o.Target = 0; $o.Value = 0; return }
        'queued' { $o.Indeterminate = $false; $o.Target = 0; $o.Value = 0 }
        'run' {
            if ($p.Pct -lt 0) { $o.Indeterminate = $true }
            else { $o.Indeterminate = $false; if ($p.Pct -lt $o.Value - 1) { $o.Value = $p.Pct }; $o.Target = $p.Pct }
        }
        default { $o.Indeterminate = $false; $o.Target = 100 }   # ok / fail
    }
    $o.Fill = $Script:ProgBrush[$p.State]
    $o.Text = $(if ($p.Text) { $p.Text } elseif ($p.State -eq 'run' -and $p.Pct -ge 0) { "$($p.Pct) %" } else { '' })
    $o.Shown = 'Visible'
    [void]$Script:ProgActive.Add($o)
}
function Get-WXProgressTargets {
    foreach ($id in $Script:AppProg.Keys) { foreach ($o in $Script:AppProg[$id]) { , @("App|$id", $o) } }
    if ($Script:DataTabs) {
        foreach ($st in @($Script:DataTabs.Values | Where-Object { $_.Progress })) {
            foreach ($r in $st.Rows) { if ($r.Prog) { , @("$($r.XKind)|$($r.XId)", $r.Prog) } }
        }
    }
}
function Update-WXProgressView {
    $ver = $Global:WXSync.ProgressVer
    if ($ver -ne $Script:ProgVerSeen) {
        $Script:ProgVerSeen = $ver
        foreach ($t in @(Get-WXProgressTargets)) {
            $p = $Global:WXSync.Progress[$t[0]]
            if ($p -and $t[1].State -ne "$($p.State)|$($p.Pct)|$($p.Text)") { Set-WXProgressView $t[1] $p; $t[1].State = "$($p.State)|$($p.Pct)|$($p.Text)" }
        }
    }
    if ($Script:ProgActive.Count) {
        foreach ($o in @($Script:ProgActive)) { if (-not $o.Step()) { [void]$Script:ProgActive.Remove($o) } }
    }
}

function Start-WXJob {
    # -Background: tareas de solo lectura (detección de estado) que no bloquean al resto
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][scriptblock]$Action,
        [hashtable]$Arguments = @{},
        [scriptblock]$OnComplete,
        [hashtable]$Context = @{},
        [switch]$Background
    )
    $fg = Get-WXForegroundJob
    if (-not $Background -and $fg) { Show-WXMsg "Ya hay una tarea en curso ($($fg.Title)). Espera a que termine."; return }
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('WXSync', $Global:WXSync)
    $rs.SessionStateProxy.SetVariable('WXRoot', $Global:WXRoot)
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $bootstrap = @"
param(`$__Action, `$__Args)
`$Global:WXSync = `$WXSync
`$Global:WXRoot = `$WXRoot
`$ErrorActionPreference = 'Continue'
`$ProgressPreference = 'SilentlyContinue'
. (Join-Path `$WXRoot 'modules\Core.ps1')
foreach (`$mod in Get-ChildItem -LiteralPath (Join-Path `$WXRoot 'modules') -Filter '*.ps1' | Where-Object { `$_.Name -ne 'Core.ps1' }) { . `$mod.FullName }
if (`$WXSync.VerboseLog) { `$VerbosePreference = 'Continue' }
try { & ([scriptblock]::Create(`$__Action)) `$__Args }
catch { Write-WXLog "Error: `$(`$_.Exception.Message)" 'ERROR'; Write-WXLog "   en: `$(`$_.InvocationInfo.PositionMessage -replace '\s+', ' ')" 'VERB' }
"@
    [void]$ps.AddScript($bootstrap).AddArgument($Action.ToString()).AddArgument($Arguments)
    if ($Background) { Write-WXLog "Tarea en segundo plano iniciada: $Title" 'BG' } else { Write-WXLog "==== $Title ====" 'STEP' }
    [void]$Script:Jobs.Add(@{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); OnComplete = $OnComplete; Context = $Context; Title = $Title; Start = Get-Date; Background = [bool]$Background
                             Seen = @{ Error = 0; Warning = 0; Verbose = 0; Information = 0 } })
    Update-WXBusy
}

# Vuelca a la consola lo nuevo de los flujos de PowerShell de una tarea
$Script:VerboseNoise = '^(Loading module|Importing|Exporting|Perform operation|Operation .* complete|Cargando|Importando|Exportando|Se est[aá] (cargando|importando|exportando)|Realice la operaci[oó]n|Operaci[oó]n .* completada|La operaci[oó]n .* se complet|<QueryList|Found matching|Se encontraron|Constructed structured query|Se construy|(GET|POST|PUT|HEAD) with -?\d+-byte payload|received -?\d+-byte response|Populating RunspaceConfiguration)'
function Read-WXJobStreams($j) {
    $tag = if ($j.Background) { "[$($j.Title)] " } else { '' }
    foreach ($name in 'Error', 'Warning', 'Verbose', 'Information') {
        $stream = $j.PS.Streams.$name
        $n = $stream.Count
        for ($i = $j.Seen[$name]; $i -lt $n; $i++) {
            $rec = $stream[$i]
            switch ($name) {
                'Error'       { Write-WXLog "$tag$($rec.Exception.Message)" $(if ($j.Background) { 'BG' } else { 'WARN' }) }
                'Warning'     { Write-WXLog "$tag$($rec.Message)" 'WARN' }
                'Verbose'     { if ("$($rec.Message)" -notmatch $Script:VerboseNoise) { Write-WXLog "$tag$($rec.Message)" 'VERB' } }
                'Information' { if ("$($rec.MessageData)".Trim()) { Write-WXLog "$tag$($rec.MessageData)" 'INFO' } }
            }
        }
        $j.Seen[$name] = $n
    }
}

# ---------------------------------------------------------------------
#  Consola: todas las líneas se guardan y se muestran según los filtros
# ---------------------------------------------------------------------
$Script:LogLines = New-Object 'System.Collections.Generic.List[object]'
$Script:LogFilter = @{ UI = $true; CMD = $true; REG = $true; VERB = $true; BG = $true }
function Test-WXLogVisible([string]$Level) { -not $Script:LogFilter.ContainsKey($Level) -or $Script:LogFilter[$Level] }
function Update-WXLogView {
    $sb = New-Object System.Text.StringBuilder
    foreach ($e in $Script:LogLines) { if (Test-WXLogVisible $e.L) { [void]$sb.AppendLine($e.T) } }
    $UI.TxtLog.Text = $sb.ToString()
    $UI.TxtLog.ScrollToEnd()
}

$Script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$Script:Timer.Interval = [TimeSpan]::FromMilliseconds(150)
$Script:Timer.Add_Tick({
    foreach ($j in @($Script:Jobs)) { try { Read-WXJobStreams $j } catch {} }

    $item = $null
    $sb = New-Object System.Text.StringBuilder
    while ($Global:WXSync.LogQueue.TryDequeue([ref]$item)) {
        $p = "$item".IndexOf('|')
        $lvl = if ($p -gt 0) { "$item".Substring(0, $p) } else { 'INFO' }
        $txt = if ($p -gt 0) { "$item".Substring($p + 1) } else { "$item" }
        $Script:LogLines.Add([pscustomobject]@{ L = $lvl; T = $txt })
        if (Test-WXLogVisible $lvl) { [void]$sb.AppendLine($txt) }
    }
    if ($sb.Length -gt 0) { $UI.TxtLog.AppendText($sb.ToString()); $UI.TxtLog.ScrollToEnd() }
    if ($Script:LogLines.Count -gt 30000) { $Script:LogLines.RemoveRange(0, 5000); Update-WXLogView }
    try { Update-WXProgressView } catch {}

    foreach ($j in @($Script:Jobs | Where-Object { $_.Handle.IsCompleted })) {
        $Script:Jobs.Remove($j)
        $out = @()
        try { $out = @($j.PS.EndInvoke($j.Handle)) } catch { Write-WXLog "Error: $($_.Exception.Message)" 'ERROR' }
        try { Read-WXJobStreams $j } catch {}
        $j.PS.Dispose(); $j.RS.Close(); $j.RS.Dispose()
        Update-WXBusy
        $secs = ((Get-Date) - $j.Start).TotalSeconds
        if ($j.Background) { Write-WXLog ('Tarea en segundo plano terminada: {0} ({1:N1} s)' -f $j.Title, $secs) 'BG' }
        else { Write-WXLog ('{0}: finalizado en {1:N0} s' -f $j.Title, $secs) 'OK' }
        if ($j.OnComplete) {
            try { & $j.OnComplete $out $j.Context } catch { Write-WXLog "Error al actualizar la interfaz: $($_.Exception.Message)" 'ERROR' }
        }
        # Toda tarea que cambia el sistema (no las de solo consulta) refresca Resumen y Actualizaciones
        if (-not $j.Background -and $j.Title -notmatch '^(Auditor|Buscar|Actualizaciones disponibles|Exportar|Escanear|Consultar|Analizar|Comprobar|Ver )' -and (Get-Command Request-WXStateRefresh -ErrorAction SilentlyContinue)) { Request-WXStateRefresh }
    }
})

# ---------------------------------------------------------------------
#  Registro de acciones de la interfaz: botones, casillas y pestañas
# ---------------------------------------------------------------------
function Get-WXControlText($c) {
    $content = $c.Content
    $txt = if ($content -is [string]) { $content }
           elseif ($content -is [System.Windows.Controls.TextBlock]) { $content.Text }
           elseif ($content -is [System.Windows.Controls.Panel]) {
               # Texto directo o el de la primera fila (casillas de Instalar: fila con icono y nombre + barra de progreso)
               $first = @($content.Children)[0]
               $src = if ($first -is [System.Windows.Controls.Panel] -and $content -isnot [System.Windows.Controls.Grid]) { $first.Children } else { $content.Children }
               (@($src | Where-Object { $_ -is [System.Windows.Controls.TextBlock] } | ForEach-Object { $_.Text }) -join ' ') }
           else { '' }
    if ("$txt".Trim().Length -le 2 -and $c.ToolTip) { $txt = "$($c.ToolTip)" }
    "$txt".Trim()
}
[System.Windows.EventManager]::RegisterClassHandler([System.Windows.Controls.Button], [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    $t = Get-WXControlText $s
    if ($t) { Write-WXLog "Botón pulsado: $t" 'UI' }
})
[System.Windows.EventManager]::RegisterClassHandler([System.Windows.Controls.CheckBox], [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    $t = Get-WXControlText $s
    Write-WXLog ("Casilla {0}: {1}" -f $(if ($s.IsChecked) { 'marcada' } else { 'desmarcada' }), $(if ($t) { $t } else { '(en tabla)' })) 'UI'
})
[System.Windows.EventManager]::RegisterClassHandler([System.Windows.Controls.RadioButton], [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    Write-WXLog "Opción elegida: $(Get-WXControlText $s)" 'UI'
})
[System.Windows.EventManager]::RegisterClassHandler([System.Windows.Controls.TabControl], [System.Windows.Controls.Primitives.Selector]::SelectionChangedEvent, [System.Windows.Controls.SelectionChangedEventHandler]{
    param($s, $e)
    if ($e.OriginalSource -ne $s -or -not $s.IsLoaded) { return }
    $it = $s.SelectedItem
    if ($it -is [System.Windows.Controls.TabItem]) { Write-WXLog "Abierto: $($it.Header)" 'UI' }
})

# =====================================================================
#  PESTAÑA: INSTALAR
# =====================================================================
$Script:AppCatalog = Get-Content -LiteralPath (Join-Path $WXRoot 'data\apps.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Script:AppChecks = @{}
$Script:AppNames = @{}
$Script:AppImages = @{}
$Script:AppGroups = @()
foreach ($cat in $Script:AppCatalog) {
    $gb = New-WXGroup $cat.category 280
    $sp = New-Object System.Windows.Controls.StackPanel
    foreach ($a in $cat.apps) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $row = New-Object System.Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'
        $img = New-Object System.Windows.Controls.Image
        $img.Width = 18; $img.Height = 18; $img.Margin = '2,0,7,0'
        [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
        $file = Get-WXAppIconFile $a.id
        $img.Source = if ($file) { [WXIcons]::FromFile($file, 0) } else { [WXIcons]::Generic() }
        $txt = New-Object System.Windows.Controls.TextBlock
        $txt.Text = $a.name; $txt.VerticalAlignment = 'Center'
        [void]$row.Children.Add($img); [void]$row.Children.Add($txt)
        # Barra de progreso de esta app (oculta hasta que se instala)
        $prog = New-Object WXProgress
        $pg = New-Object System.Windows.Controls.Grid
        $pg.DataContext = $prog; $pg.Margin = '27,3,0,3'; $pg.Width = 210; $pg.Height = 14; $pg.HorizontalAlignment = 'Left'
        [void]$pg.SetBinding([System.Windows.UIElement]::VisibilityProperty, (New-Object System.Windows.Data.Binding 'Shown'))
        $bar = New-Object System.Windows.Controls.ProgressBar
        $bar.Minimum = 0; $bar.Maximum = 100
        [void]$bar.SetBinding([System.Windows.Controls.Primitives.RangeBase]::ValueProperty, (New-Object System.Windows.Data.Binding 'Value'))
        [void]$bar.SetBinding([System.Windows.Controls.ProgressBar]::IsIndeterminateProperty, (New-Object System.Windows.Data.Binding 'Indeterminate'))
        [void]$bar.SetBinding([System.Windows.Controls.Control]::ForegroundProperty, (New-Object System.Windows.Data.Binding 'Fill'))
        $ptx = New-Object System.Windows.Controls.TextBlock
        $ptx.FontSize = 10; $ptx.FontFamily = 'Cascadia Mono, Consolas'; $ptx.Foreground = New-WXBrush '#E6F7FF'; $ptx.HorizontalAlignment = 'Center'; $ptx.VerticalAlignment = 'Center'
        [void]$ptx.SetBinding([System.Windows.Controls.TextBlock]::TextProperty, (New-Object System.Windows.Data.Binding 'Text'))
        [void]$pg.Children.Add($bar); [void]$pg.Children.Add($ptx)
        $cell = New-Object System.Windows.Controls.StackPanel
        [void]$cell.Children.Add($row); [void]$cell.Children.Add($pg)
        if (-not $Script:AppProg.ContainsKey($a.id)) { $Script:AppProg[$a.id] = New-Object System.Collections.ArrayList }   # una app puede estar en varias categorías
        [void]$Script:AppProg[$a.id].Add($prog)
        $cb.Content = $cell; $cb.Tag = $a.id
        $cb.ToolTip = if ($a.id -like 'npm:*') { "npm: $($a.id.Substring(4))  (instala Node.js si hace falta)" } else { "winget: $($a.id)" }
        [void]$sp.Children.Add($cb)
        $Script:AppChecks[$a.id] = $cb
        $Script:AppNames[$a.id] = $a.name
        $Script:AppImages[$a.id] = $img
    }
    $gb.Content = $sp
    [void]$UI.PanelApps.Children.Add($gb)
    $Script:AppGroups += , @{ Box = $gb; Panel = $sp }
}

function Update-WXAppIcons {
    # Descarga en segundo plano los iconos oficiales que aún no están en caché
    $missing = @(foreach ($cat in $Script:AppCatalog) { foreach ($a in $cat.apps) { if ($a.domain -and -not (Get-WXAppIconFile $a.id)) { @{ Id = $a.id; Domain = $a.domain } } } })
    if (-not $missing.Count) { return }
    Start-WXJob -Background -Title 'Descargar iconos de aplicaciones' -Arguments @{ Apps = $missing } -Action {
        param($A)
        Save-WXAppIcons -Apps $A.Apps
    } -OnComplete {
        param($out)
        foreach ($id in $out) {
            $f = Get-WXAppIconFile "$id"
            if ($f -and $Script:AppImages.ContainsKey("$id")) { $Script:AppImages["$id"].Source = [WXIcons]::FromFile($f, 0) }
        }
    }
}

function Get-WXCheckedApps { @($Script:AppChecks.Values | Where-Object { $_.IsChecked -eq $true } | ForEach-Object { $_.Tag }) }
function Test-WXWingetOrOffer {
    if (Test-WXWinget) { return $true }
    if (Confirm-WX "winget no está disponible en este equipo.`n`nwinget forma parte de 'Instalador de aplicación' de Microsoft Store. ¿Abrir la Tienda para instalarlo/actualizarlo?") {
        Start-Process 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1'
    }
    $false
}

$UI.TxtAppSearch.Add_TextChanged({
    $q = $UI.TxtAppSearch.Text.Trim()
    foreach ($g in $Script:AppGroups) {
        $visible = 0
        foreach ($cb in $g.Panel.Children) {
            $match = (-not $q) -or ("$($Script:AppNames[$cb.Tag])" -like "*$q*") -or ("$($cb.Tag)" -like "*$q*")
            $cb.Visibility = if ($match) { 'Visible' } else { 'Collapsed' }
            if ($match) { $visible++ }
        }
        $g.Box.Visibility = if ($visible) { 'Visible' } else { 'Collapsed' }
    }
})

$UI.BtnAppInstall.Add_Click({
    $ids = Get-WXCheckedApps
    if (-not $ids.Count) { Show-WXMsg 'Marca al menos una aplicación.'; return }
    if (-not (Test-WXWingetOrOffer)) { return }
    if (Get-WXForegroundJob) { Show-WXMsg "Ya hay una tarea en curso ($((Get-WXForegroundJob).Title)). Espera a que termine."; return }
    foreach ($id in $ids) { Set-WXProgress "App|$id" -Text 'En cola' -State queued }
    Start-WXJob -Title "Instalar $($ids.Count) aplicación(es)" -Arguments @{ Ids = $ids } -Action {
        param($A)
        $i = 0
        foreach ($id in $A.Ids) { $i++; Write-WXLog "[$i/$($A.Ids.Count)] Instalando $id" 'STEP'; Install-WXApp $id }
    } -OnComplete { foreach ($cb in $Script:AppChecks.Values) { $cb.IsChecked = $false } }
})

$UI.BtnAppUninstall.Add_Click({
    $ids = Get-WXCheckedApps
    if (-not $ids.Count) { Show-WXMsg 'Marca al menos una aplicación.'; return }
    if (-not (Test-WXWingetOrOffer)) { return }
    if (-not (Confirm-WX "Se desinstalarán con winget:`n`n$($ids -join "`n")`n`n¿Continuar?")) { return }
    Start-WXJob -Title "Desinstalar $($ids.Count) aplicación(es)" -Arguments @{ Ids = $ids } -Action {
        param($A)
        foreach ($id in $A.Ids) { Write-WXLog "Desinstalando $id" 'STEP'; Uninstall-WXWingetApp $id }
    }
})

$UI.BtnAppDetect.Add_Click({
    if (-not (Test-WXWingetOrOffer)) { return }
    Start-WXJob -Background -Title 'Detectar aplicaciones instaladas' -Action { param($A) Get-WXWingetInstalledIds } -OnComplete {
        param($out)
        $installed = @($out | ForEach-Object { "$_" })
        $n = 0
        foreach ($kv in $Script:AppChecks.GetEnumerator()) {
            if ($installed -contains $kv.Key) { $kv.Value.Foreground = $Script:BrushOk; $kv.Value.ToolTip = "winget: $($kv.Key)  (instalada)"; $n++ }
            else { $kv.Value.Foreground = $Script:BrushText }
        }
        Write-WXLog "$n aplicaciones del catálogo ya están instaladas (en verde)." 'OK'
    }
})

$UI.BtnAppUpgrades.Add_Click({
    if (-not (Test-WXWingetOrOffer)) { return }
    Start-WXJob -Title 'Actualizaciones disponibles' -Action { param($A) Show-WXAvailableUpgrades }
})
$UI.BtnAppUpgradeAll.Add_Click({
    if (-not (Test-WXWingetOrOffer)) { return }
    if (-not (Confirm-WX '¿Actualizar todas las aplicaciones con winget?')) { return }
    Start-WXJob -Title 'Actualizar todas las aplicaciones' -Action { param($A) Update-WXAllApps }
})
$UI.BtnAppClear.Add_Click({ foreach ($cb in $Script:AppChecks.Values) { $cb.IsChecked = $false } })
$UI.BtnEmuSetup.Add_Click({ Show-WXEmuDialog })
$UI.BtnWingetIdInstall.Add_Click({
    $id = $UI.TxtWingetId.Text.Trim()
    if ($id -notmatch '^[\w\.\-\+]+$') { Show-WXMsg 'Escribe un Id de winget válido, por ejemplo: Mozilla.Firefox'; return }
    if (-not (Test-WXWingetOrOffer)) { return }
    Start-WXJob -Title "Instalar $id" -Arguments @{ Id = $id } -Action { param($A) Install-WXApp $A.Id }
})

# =====================================================================
#  PESTAÑA: DESINSTALAR
# =====================================================================
$Script:AllPrograms = @()
$Script:Leftovers = @()

function Set-WXProgramFilter {
    $q = $UI.TxtProgSearch.Text.Trim()
    $items = if ($q) { @($Script:AllPrograms | Where-Object { $_.Name -like "*$q*" -or $_.Publisher -like "*$q*" }) } else { @($Script:AllPrograms) }
    $UI.GridPrograms.ItemsSource = $items
    $total = [math]::Round((($Script:AllPrograms | Measure-Object SizeMB -Sum).Sum) / 1024, 1)
    $UI.TxtProgCount.Text = "$($items.Count) de $($Script:AllPrograms.Count) programas  ·  $total GB estimados"
}

function Update-WXProgramList {
    $Window.Cursor = [System.Windows.Input.Cursors]::Wait
    try {
        $raw = Get-WXInstalledPrograms -IncludeStore:($UI.ChkShowStore.IsChecked -eq $true)
        $Script:AllPrograms = @(foreach ($p in $raw) {
            $o = New-Object WXProgram
            foreach ($prop in 'Name', 'Version', 'Publisher', 'InstallDate', 'Kind', 'Scope', 'UninstallString', 'QuietUninstallString', 'InstallLocation', 'RegKey', 'PackageFullName') { $o.$prop = [string]$p.$prop }
            $o.SizeMB = [double]$p.SizeMB
            $o.Icon = [WXIcons]::FromDisplayIcon([string]$p.IconPath, [string]$p.InstallLocation)
            $o
        })
        Set-WXProgramFilter
    } finally { $Window.Cursor = $null }
}

function Get-WXTargetPrograms {
    $sel = @($Script:AllPrograms | Where-Object { $_.Selected })
    if (-not $sel.Count) { $sel = @($UI.GridPrograms.SelectedItems) }
    $sel
}

function Show-WXLeftovers($Out, [string]$Note = '') {
    $items = @(foreach ($o in $Out) {
        if ($null -eq $o -or -not $o.Kind) { continue }
        $l = New-Object WXLeftover
        # Las coincidencias solo por nombre empiezan desmarcadas: pueden pertenecer a otra versión/programa
        $l.Selected = ($o.Detail -ne 'Coincidencia por nombre'); $l.Kind = $o.Kind; $l.Path = $o.Path; $l.Detail = $o.Detail
        $l.SizeMB = [double]$o.SizeMB; $l.Program = $o.Program
        $l
    })
    $Script:Leftovers = $items
    if (-not $items.Count) {
        $UI.PanelLeftovers.Visibility = 'Collapsed'
        Write-WXLog 'No se encontraron restos.' 'OK'
        return
    }
    $mb = ($items | Measure-Object SizeMB -Sum).Sum
    $UI.TxtLeftTitle.Text = ('Restos encontrados: {0} elementos ({1:N1} MB){2}' -f $items.Count, $mb, $Note)
    $UI.GridLeftovers.ItemsSource = $items
    $UI.PanelLeftovers.Visibility = 'Visible'
}

$UI.TxtProgSearch.Add_TextChanged({ Set-WXProgramFilter })
$UI.BtnProgRefresh.Add_Click({ Update-WXProgramList })
$UI.ChkShowStore.Add_Click({ Update-WXProgramList })

$UI.BtnProgUninstall.Add_Click({
    $sel = Get-WXTargetPrograms
    if (-not $sel.Count) { Show-WXMsg 'Marca (casilla) o selecciona uno o más programas.'; return }
    $list = ($sel | ForEach-Object { "  • $($_.Name) $($_.Version)" }) -join "`n"
    if (-not (Confirm-WX "Se desinstalarán $($sel.Count) programa(s):`n`n$list`n`nLos desinstaladores se ejecutarán uno tras otro. ¿Continuar?")) { return }
    Start-WXJob -Title 'Desinstalar programas' -Arguments @{ Programs = $sel; Silent = ($UI.ChkUninstSilent.IsChecked -eq $true); Scan = ($UI.ChkScanLeftovers.IsChecked -eq $true) } -Action {
        param($A)
        foreach ($p in $A.Programs) {
            Invoke-WXProgramUninstall -Program $p -Silent:$A.Silent
            if ($A.Scan -and $p.Kind -eq 'Win32') {
                if (Test-WXProgramStillInstalled $p) {
                    Write-WXLog "$($p.Name) sigue registrado como instalado (¿se canceló?). No se buscan restos; usa 'Forzar eliminación' si quieres." 'WARN'
                } else {
                    Find-WXLeftovers -Program $p
                }
            }
        }
    } -OnComplete {
        param($out)
        Update-WXProgramList
        if ($out.Count) { Show-WXLeftovers $out }
    }
})

$UI.BtnProgForce.Add_Click({
    $sel = Get-WXTargetPrograms
    if (-not $sel.Count) { Show-WXMsg 'Marca o selecciona el programa a eliminar.'; return }
    $list = ($sel | ForEach-Object { "  • $($_.Name)" }) -join "`n"
    if (-not (Confirm-WX "FORZAR ELIMINACIÓN`n`n$list`n`nNo se ejecutará el desinstalador: se buscarán sus carpetas, claves, servicios y tareas para que elijas qué borrar. Úsalo solo si el desinstalador normal falla.`n`n¿Continuar?")) { return }
    Start-WXJob -Title 'Forzar eliminación' -Arguments @{ Programs = $sel } -Action {
        param($A)
        foreach ($p in $A.Programs) {
            if ($p.Kind -eq 'Tienda') { Invoke-WXProgramUninstall -Program $p }
            else { Find-WXLeftovers -Program $p -Force }
        }
    } -OnComplete { param($out) Show-WXLeftovers $out '  -  modo forzado' }
})

$UI.BtnProgScan.Add_Click({
    $sel = Get-WXTargetPrograms | Where-Object { $_.Kind -eq 'Win32' }
    if (-not @($sel).Count) { Show-WXMsg 'Marca o selecciona un programa Win32.'; return }
    Start-WXJob -Title 'Buscar restos' -Arguments @{ Programs = @($sel) } -Action {
        param($A)
        foreach ($p in $A.Programs) { Find-WXLeftovers -Program $p }
    } -OnComplete { param($out) Show-WXLeftovers $out '  -  ¡ATENCIÓN: el programa sigue instalado!' }
})

$UI.BtnProgFolder.Add_Click({
    $p = @(Get-WXTargetPrograms)[0]
    if (-not $p) { Show-WXMsg 'Selecciona un programa.'; return }
    if ($p.InstallLocation -and (Test-Path -LiteralPath $p.InstallLocation)) { Start-Process explorer.exe "`"$($p.InstallLocation)`"" }
    else { Show-WXMsg 'Este programa no indica su carpeta de instalación.' }
})

$UI.BtnProgRegistry.Add_Click({
    $p = @(Get-WXTargetPrograms)[0]
    if (-not $p -or -not $p.RegKey) { Show-WXMsg 'Selecciona un programa Win32.'; return }
    $rk = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Applets\Regedit'
    $last = (Get-WXRegValueInfo $rk 'LastKey').Value
    $prefix = if ($last -match '^([^\\]+)\\HKEY') { $Matches[1] + '\' } else { '' }
    Set-WXRegValue $rk 'LastKey' ($prefix + $p.RegKey) 'String'
    Start-Process regedit.exe -ArgumentList '-m'
})

$UI.BtnLeftAll.Add_Click({ foreach ($l in $Script:Leftovers) { $l.Selected = $true } })
$UI.BtnLeftNone.Add_Click({ foreach ($l in $Script:Leftovers) { $l.Selected = $false } })
$UI.BtnLeftClose.Add_Click({ $UI.PanelLeftovers.Visibility = 'Collapsed' })
$UI.BtnLeftDelete.Add_Click({
    $sel = @($Script:Leftovers | Where-Object { $_.Selected })
    if (-not $sel.Count) { Show-WXMsg 'No hay elementos marcados.'; return }
    $summary = ($sel | Group-Object Kind | ForEach-Object { "  • $($_.Name): $($_.Count)" }) -join "`n"
    if (-not (Confirm-WX "Se eliminarán $($sel.Count) elementos:`n`n$summary`n`nCarpetas y accesos directos -> Papelera.`nClaves de registro -> copia .reg en %ProgramData%\WinX\backups.`nServicios y tareas -> se borran.`n`n¿Continuar?")) { return }
    Start-WXJob -Title 'Eliminar restos' -Arguments @{ Items = $sel } -Action { param($A) Remove-WXLeftovers -Items $A.Items } -OnComplete {
        $UI.PanelLeftovers.Visibility = 'Collapsed'
        Update-WXProgramList
    }
})

# =====================================================================
#  PESTAÑAS DE AJUSTES (Debloat, Privacidad, Seguridad, Directivas, Ajustes)
# =====================================================================
$Script:TweakChecks = @{}

function Invoke-WXTweaks {
    # Aplica o deshace una lista de ajustes (con confirmación, avisos y punto de restauración)
    param([object[]]$Tweaks, [switch]$Undo, [string]$Title, [string]$Category = '', [string[]]$RerunAudit)
    $sel = @($Tweaks)
    if (-not $sel.Count) { Show-WXMsg 'No hay ajustes que aplicar.'; return }
    $verb = if ($Undo) { 'DESHACER' } else { 'APLICAR' }
    $names = @($sel | Select-Object -First 25 | ForEach-Object { "  • $($_.Name)" })
    if ($sel.Count -gt 25) { $names += "  … y $($sel.Count - 25) más" }
    $msg = "Se van a $verb $($sel.Count) ajuste(s):`n`n" + ($names -join "`n")
    $warn = @($sel | Where-Object { $_.Warning } | ForEach-Object { "  • $($_.Name): $($_.Warning)" })
    if (-not $Undo -and $warn.Count) { $msg += "`n`nATENCIÓN:`n" + ($warn -join "`n") }
    if (-not (Confirm-WX ($msg + "`n`n¿Continuar?"))) { return }
    $reboot = @($sel | Where-Object { $_.Reboot }).Count -gt 0
    if (-not $Title) { $Title = if ($Undo) { "Deshacer ajustes ($Category)" } else { "Aplicar ajustes ($Category)" } }
    Start-WXJob -Title $Title -Arguments @{ Ids = @($sel | ForEach-Object { $_.Id }); Undo = [bool]$Undo; Restore = (Test-WXRestoreChecked) } -Context @{ Category = $Category; Reboot = $reboot; RerunAudit = $RerunAudit } -Action {
        param($A)
        Invoke-WXRestoreIfRequested $A.Restore
        foreach ($id in $A.Ids) { Invoke-WXTweak -Id $id -Undo:$A.Undo }
    } -OnComplete {
        param($out, $ctx)
        Update-WXTweakStates
        if ($ctx.RerunAudit) { Start-WXAudit -Ids $ctx.RerunAudit }
        if ($ctx.Reboot) { Show-WXMsg 'Algunos cambios necesitan reiniciar el equipo para aplicarse por completo.' }
        elseif ($ctx.Category -in 'Ajustes', 'Debloat', 'Privacidad') {
            if (Confirm-WX '¿Reiniciar el Explorador de Windows ahora para ver los cambios de la interfaz?') { Restart-WXExplorer }
        }
    }
}

# ---------------------------------------------------------------------
#  Las casillas reflejan el ESTADO REAL: marcada = aplicado.
#  Marcar lo que no está aplicado -> se aplicará; desmarcar lo aplicado -> se quitará.
#  Los ajustes cuyo estado no se puede detectar solo se aplican si se marcan.
# ---------------------------------------------------------------------
$Script:TweakApplied = @{}     # Id -> $true (aplicado ahora mismo)
$Script:TweakUnknown = @{}     # Id -> $true (Windows no permite detectarlo)
$Script:TweakDetected = $false
$Script:BrushApply = New-WXBrush '#22D3EE'
$Script:BrushRemove = New-WXBrush '#FB923C'

function Update-WXTweakMark([string]$Id) {
    $c = $Script:TweakChecks[$Id]
    if (-not $c) { return }
    $applied = $Script:TweakApplied.ContainsKey($Id); $unknown = $Script:TweakUnknown.ContainsKey($Id)
    $checked = $c.Check.IsChecked -eq $true
    if (-not $Script:TweakDetected) { $c.State.Text = ''; return }
    if ($unknown) {
        $c.State.Text = if ($checked) { '  → se aplicará' } else { '  · estado no detectable' }
        $c.State.Foreground = if ($checked) { $Script:BrushApply } else { $Script:BrushInfo }
    } elseif ($checked -and -not $applied) { $c.State.Text = '  → se aplicará'; $c.State.Foreground = $Script:BrushApply }
    elseif (-not $checked -and $applied) { $c.State.Text = '  → se quitará'; $c.State.Foreground = $Script:BrushRemove }
    elseif ($applied) { $c.State.Text = '  ✓ aplicado'; $c.State.Foreground = $Script:BrushOk }
    else { $c.State.Text = '' }
}
function Update-WXTweakMarks([string]$Category) {
    foreach ($t in Get-WXTweaks | Where-Object { -not $Category -or $_.Category -eq $Category }) { Update-WXTweakMark $t.Id }
}
function Reset-WXTweakChecks([string]$Category) {
    # Casillas = estado actual detectado (se descartan los cambios sin aplicar)
    foreach ($t in Get-WXTweaks | Where-Object { -not $Category -or $_.Category -eq $Category }) {
        $c = $Script:TweakChecks[$t.Id]
        if ($c) { $c.Check.IsChecked = $Script:TweakApplied.ContainsKey($t.Id) }
    }
    Update-WXTweakMarks $Category
}

function Invoke-WXTweakChanges {
    # Aplica lo marcado que no está aplicado y quita lo aplicado que se ha desmarcado
    param([string]$Category)
    if (-not $Script:TweakDetected) { Show-WXMsg 'Aún se está detectando el estado actual de los ajustes. Espera unos segundos.'; return }
    $all = @(Get-WXTweaks | Where-Object { $_.Category -eq $Category })
    $apply = @($all | Where-Object { $Script:TweakChecks[$_.Id].Check.IsChecked -eq $true -and -not $Script:TweakApplied.ContainsKey($_.Id) })
    $remove = @($all | Where-Object { $Script:TweakChecks[$_.Id].Check.IsChecked -ne $true -and $Script:TweakApplied.ContainsKey($_.Id) -and -not $Script:TweakUnknown.ContainsKey($_.Id) })
    if (-not ($apply.Count + $remove.Count)) { Show-WXMsg 'No hay cambios: las casillas coinciden con lo que ya está aplicado.'; return }
    $fmt = { param($l) $x = @($l | Select-Object -First 20 | ForEach-Object { "  • $($_.Name)" }); if ($l.Count -gt 20) { $x += "  … y $($l.Count - 20) más" }; $x -join "`n" }
    $msg = ''
    if ($apply.Count) { $msg += "SE APLICARÁN ($($apply.Count)):`n" + (& $fmt $apply) + "`n`n" }
    if ($remove.Count) { $msg += "SE QUITARÁN ($($remove.Count)), volviendo al valor anterior:`n" + (& $fmt $remove) + "`n`n" }
    $warn = @($apply | Where-Object { $_.Warning } | ForEach-Object { "  • $($_.Name): $($_.Warning)" })
    if ($warn.Count) { $msg += "ATENCIÓN:`n" + ($warn -join "`n") + "`n`n" }
    if (-not (Confirm-WX ($msg + '¿Continuar?'))) { return }
    $reboot = @(@($apply) + @($remove) | Where-Object { $_.Reboot }).Count -gt 0
    Start-WXJob -Title "Aplicar cambios ($Category)" -Arguments @{ Apply = @($apply | ForEach-Object { $_.Id }); Remove = @($remove | ForEach-Object { $_.Id }); Restore = (Test-WXRestoreChecked) } -Context @{ Category = $Category; Reboot = $reboot } -Action {
        param($A)
        Invoke-WXRestoreIfRequested $A.Restore
        foreach ($id in $A.Apply) { Invoke-WXTweak -Id $id }
        foreach ($id in $A.Remove) { Invoke-WXTweak -Id $id -Undo }
    } -OnComplete {
        param($out, $ctx)
        Update-WXTweakStates
        if ($ctx.Reboot) { Show-WXMsg 'Algunos cambios necesitan reiniciar el equipo para aplicarse por completo.' }
        elseif ($ctx.Category -in 'Ajustes', 'Debloat', 'Privacidad') {
            if (Confirm-WX '¿Reiniciar el Explorador de Windows ahora para ver los cambios de la interfaz?') { Restart-WXExplorer }
        }
    }
}

$Script:StateJobRunning = $false
function Update-WXTweakStates {
    # La detección se hace en segundo plano: algunas comprobaciones (Defender, auditpol, firewall) tardan
    if ($Script:StateJobRunning) { return }
    $Script:StateJobRunning = $true
    Start-WXJob -Background -Title 'Detectar estado de los ajustes' -Action {
        param($A)
        $Global:WXMpPrefCache = $null
        foreach ($t in Get-WXTweaks) { $r = Test-WXTweak $t; "$($t.Id)|$(if ($null -eq $r) { '?' } elseif ($r) { '1' } else { '0' })" }
    } -OnComplete {
        param($out)
        $Script:StateJobRunning = $false
        $Script:TweakApplied = @{}; $Script:TweakUnknown = @{}
        foreach ($line in $out) {
            $id, $st = "$line" -split '\|', 2
            if ($st -eq '1') { $Script:TweakApplied[$id] = $true } elseif ($st -eq '?') { $Script:TweakUnknown[$id] = $true }
        }
        $Script:TweakDetected = $true
        Reset-WXTweakChecks              # casillas = estado real
        Write-WXLog ("Ajustes detectados: {0} aplicados · {1} sin aplicar · {2} no detectables." -f $Script:TweakApplied.Count, (@(Get-WXTweaks).Count - $Script:TweakApplied.Count - $Script:TweakUnknown.Count), $Script:TweakUnknown.Count) 'BG'
        Update-WXHardeningScore
    }
}

function New-WXTweakTab {
    param([string]$Category, [string]$Header, [string]$Intro, [object[]]$Extra)
    $tweaks = @(Get-WXTweaks | Where-Object { $_.Category -eq $Category })
    $tab = New-Object System.Windows.Controls.TabItem
    $tab.Header = $Header
    $dock = New-Object System.Windows.Controls.DockPanel

    $bar = New-Object System.Windows.Controls.WrapPanel
    [System.Windows.Controls.DockPanel]::SetDock($bar, 'Top')
    Add-WXChildren $bar @(
        (New-WXButton 'Aplicar cambios' { Invoke-WXTweakChanges -Category $this.Tag } 'AccentButton' -Tag $Category -ToolTip 'Aplica lo que has marcado y quita lo que has desmarcado (las casillas muestran lo que ya está aplicado)')
        (New-WXButton 'Añadir recomendados' {
            foreach ($t in Get-WXTweaks | Where-Object { $_.Category -eq $this.Tag -and $_.Recommended }) { $Script:TweakChecks[$t.Id].Check.IsChecked = $true }
            Update-WXTweakMarks $this.Tag
        } -Tag $Category -ToolTip 'Marca los recomendados (★) sin tocar lo demás')
        (New-WXButton 'Descartar cambios' { Reset-WXTweakChecks $this.Tag } -Tag $Category -ToolTip 'Vuelve a dejar las casillas como el estado actual del sistema')
        (New-WXButton 'Quitar todo' {
            foreach ($t in Get-WXTweaks | Where-Object { $_.Category -eq $this.Tag }) { $Script:TweakChecks[$t.Id].Check.IsChecked = $false }
            Update-WXTweakMarks $this.Tag
        } -Tag $Category -ToolTip 'Desmarca todo: al pulsar Aplicar cambios se quitarán los ajustes aplicados de esta sección')
        (New-WXButton 'Detectar estado' { Update-WXTweakStates })
    )
    [void]$dock.Children.Add($bar)

    $scroll = New-Object System.Windows.Controls.ScrollViewer
    $scroll.VerticalScrollBarVisibility = 'Auto'
    $stack = New-Object System.Windows.Controls.StackPanel
    if ($Intro) { [void]$stack.Children.Add((New-WXText ($Intro + '   Casilla marcada = aplicado ahora mismo: márcala para aplicarla o desmárcala para quitarla y pulsa Aplicar cambios.   ★ = recomendado   ⟳ = requiere reinicio   🛡B/R/M = perfil de blindaje Básico/Recomendado/Máximo') -Muted)) }
    Add-WXChildren $stack $Extra

    $wrap = New-Object System.Windows.Controls.WrapPanel
    foreach ($groupName in @($tweaks | ForEach-Object { $_.Group } | Select-Object -Unique)) {
        $gb = New-WXGroup $groupName 395
        $sp = New-Object System.Windows.Controls.StackPanel
        foreach ($t in $tweaks | Where-Object { $_.Group -eq $groupName }) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $tb = New-Object System.Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'
            [void]$tb.Inlines.Add((New-Object System.Windows.Documents.Run $t.Name))
            if ($t.Recommended) { $r = New-Object System.Windows.Documents.Run ' ★'; $r.Foreground = $Script:BrushStar; [void]$tb.Inlines.Add($r) }
            if ($t.Reboot) { $r = New-Object System.Windows.Documents.Run ' ⟳'; $r.Foreground = $Script:BrushInfo; [void]$tb.Inlines.Add($r) }
            if ($t.Level -ge 1) {
                $r = New-Object System.Windows.Documents.Run (' 🛡' + @('', 'B', 'R', 'M')[$t.Level])
                $r.Foreground = $Script:BrushLevel[$t.Level]; $r.FontSize = 11; [void]$tb.Inlines.Add($r)
            }
            $state = New-Object System.Windows.Documents.Run ''
            $state.Foreground = $Script:BrushOk; $state.FontSize = 11
            [void]$tb.Inlines.Add($state)
            $cb.Content = $tb
            $tip = $t.Description
            if ($t.Warning) { $tip += "`n`n⚠ $($t.Warning)" }
            if ($t.Reboot) { $tip += "`n`n⟳ Requiere reiniciar." }
            if ($t.Level -ge 1) { $tip += "`n`n🛡 Incluido en el perfil de blindaje: " + @('', 'Básico', 'Recomendado', 'Máximo')[$t.Level] }
            $cb.ToolTip = $tip
            $cb.Tag = $t.Id
            $cb.Add_Click({ Update-WXTweakMark "$($this.Tag)" })
            [void]$sp.Children.Add($cb)
            $Script:TweakChecks[$t.Id] = @{ Check = $cb; State = $state }
        }
        $gb.Content = $sp
        [void]$wrap.Children.Add($gb)
    }
    [void]$stack.Children.Add($wrap)
    $scroll.Content = $stack
    [void]$dock.Children.Add($scroll)
    $tab.Content = $dock
    $tab
}

# ---------- Extra de Debloat: apps preinstaladas ----------
$Script:Bloat = Get-Content -LiteralPath (Join-Path $WXRoot 'data\bloatware.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Script:AppxChecks = @{}
$Script:AppxDetected = $false

function Update-WXAppxState {
    Start-WXJob -Background -Title 'Detectar apps preinstaladas' -Action {
        param($A)
        @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) +
        @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | ForEach-Object { $_.DisplayName })
    } -OnComplete {
        param($out)
        $names = @($out | ForEach-Object { "$_" } | Select-Object -Unique)
        $n = 0
        foreach ($kv in $Script:AppxChecks.GetEnumerator()) {
            $pat = $kv.Key
            $present = @($names | Where-Object { $_ -like $pat }).Count -gt 0
            $kv.Value.Opacity = if ($present) { 1.0 } else { 0.4 }
            $kv.Value.ToolTip = if ($present) { "$pat  (instalada)" } else { "$pat  (no instalada)" }
            if ($present) { $n++ }
        }
        $Script:AppxDetected = $true
        Write-WXLog "$n de $($Script:AppxChecks.Count) apps de la lista están presentes (las atenuadas no están instaladas)." 'OK'
    }
}

$appxBox = New-WXGroup 'Aplicaciones preinstaladas (bloatware)'
$appxStack = New-Object System.Windows.Controls.StackPanel
[void]$appxStack.Children.Add((New-WXText 'Se eliminan para todos los usuarios y también de la imagen de Windows (no volverán en cuentas nuevas). Las atenuadas no están instaladas. Se pueden reinstalar desde Microsoft Store.' -Muted))
$appxBar = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $appxBar @(
    (New-WXButton 'Eliminar marcadas' {
        $pats = @($Script:AppxChecks.GetEnumerator() | Where-Object { $_.Value.IsChecked -eq $true } | ForEach-Object { $_.Key })
        if (-not $pats.Count) { Show-WXMsg 'Marca al menos una app.'; return }
        if (-not (Confirm-WX "Se eliminarán $($pats.Count) apps preinstaladas para todos los usuarios.`n`n¿Continuar?")) { return }
        Start-WXJob -Title 'Eliminar apps preinstaladas' -Arguments @{ Patterns = $pats; Restore = (Test-WXRestoreChecked) } -Action {
            param($A)
            Invoke-WXRestoreIfRequested $A.Restore
            foreach ($p in $A.Patterns) { Write-WXLog "Eliminando $p" 'STEP'; Remove-WXAppx $p }
        } -OnComplete { foreach ($cb in $Script:AppxChecks.Values) { $cb.IsChecked = $false }; Update-WXAppxState }
    } 'DangerButton')
    (New-WXButton 'Marcar recomendadas' { foreach ($b in $Script:Bloat) { $Script:AppxChecks[$b.pattern].IsChecked = [bool]$b.recommended } })
    (New-WXButton 'Desmarcar todo' { foreach ($cb in $Script:AppxChecks.Values) { $cb.IsChecked = $false } })
    (New-WXButton 'Detectar instaladas' { Update-WXAppxState })
)
[void]$appxStack.Children.Add($appxBar)
$appxWrap = New-Object System.Windows.Controls.WrapPanel
foreach ($b in $Script:Bloat) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $b.name + $(if ($b.recommended) { ' ★' } else { '' })
    $cb.Tag = $b.pattern; $cb.ToolTip = $b.pattern; $cb.Width = 245
    [void]$appxWrap.Children.Add($cb)
    $Script:AppxChecks[$b.pattern] = $cb
}
[void]$appxStack.Children.Add($appxWrap)
$appxBox.Content = $appxStack

# Auditoría rápida de seguridad (se usa en las pestañas Seguridad y Blindaje)
$Script:SecAuditHandler = {
    Start-WXJob -Title 'Auditoría de seguridad' -Action {
        param($A)
        function R($Name, $Ok, $Detail) { Write-WXLog ("{0,-34} {1}" -f $Name, $Detail) $(if ($Ok) { 'OK' } else { 'WARN' }) }
        try { $mp = Get-MpComputerStatus -ErrorAction Stop
            R 'Defender - protección en tiempo real' $mp.RealTimeProtectionEnabled $(if ($mp.RealTimeProtectionEnabled) { 'Activada' } else { 'DESACTIVADA' })
            R 'Defender - antigüedad de firmas' ($mp.AntivirusSignatureAge -le 3) "$($mp.AntivirusSignatureAge) día(s)"
            R 'Defender - protección contra alteraciones' $mp.IsTamperProtected $(if ($mp.IsTamperProtected) { 'Activada' } else { 'Desactivada' })
        } catch { R 'Microsoft Defender' $false 'No disponible (¿otro antivirus?)' }
        $fw = @(Get-NetFirewallProfile | Where-Object { "$($_.Enabled)" -ne 'True' })
        R 'Firewall (todos los perfiles)' ($fw.Count -eq 0) $(if ($fw.Count) { "Desactivado en: $(($fw | ForEach-Object Name) -join ', ')" } else { 'Activado' })
        $lua = (Get-WXRegValueInfo 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA').Value
        R 'Control de cuentas (UAC)' ($lua -ne 0) $(if ($lua -ne 0) { 'Activado' } else { 'DESACTIVADO' })
        try { $smb = (Get-SmbServerConfiguration).EnableSMB1Protocol; R 'SMBv1' (-not $smb) $(if ($smb) { 'Activado (inseguro)' } else { 'Desactivado' }) } catch {}
        try { $sb = Confirm-SecureBootUEFI -ErrorAction Stop; R 'Arranque seguro' $sb $(if ($sb) { 'Activado' } else { 'Desactivado' }) } catch { R 'Arranque seguro' $false 'No compatible / BIOS heredada' }
        try { $tpm = Get-Tpm -ErrorAction Stop; R 'TPM' $tpm.TpmReady $(if ($tpm.TpmPresent) { "Presente, listo: $($tpm.TpmReady)" } else { 'No presente' }) } catch {}
        try { $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop; R "BitLocker ($env:SystemDrive)" ("$($bl.ProtectionStatus)" -eq 'On') "$($bl.ProtectionStatus) - $($bl.VolumeStatus)" } catch { R 'BitLocker' $false 'No disponible en esta edición' }
        $rdp = (Get-WXRegValueInfo 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections').Value
        R 'Escritorio remoto entrante' ($rdp -eq 1) $(if ($rdp -eq 1) { 'Desactivado' } else { 'ACTIVADO' })
        $g = Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' }
        R 'Cuenta Invitado' (-not $g.Enabled) $(if ($g.Enabled) { 'Habilitada' } else { 'Deshabilitada' })
        try { $dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard -ErrorAction Stop
            $hv = @($dg.SecurityServicesRunning) -contains 2; R 'Integridad de memoria (HVCI)' $hv $(if ($hv) { 'En ejecución' } else { 'No activa' }) } catch {}
        $ppl = (Get-WXRegValueInfo 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'RunAsPPL').Value
        R 'Protección LSA' ($ppl -ge 1) $(if ($ppl -ge 1) { 'Activada' } else { 'Desactivada' })
        $hf = Get-HotFix -ErrorAction SilentlyContinue | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
        if ($hf) { $days = ((Get-Date) - $hf.InstalledOn).Days; R 'Última actualización instalada' ($days -le 45) "$($hf.HotFixID) hace $days días" }
    }
}

# ---------- Extra de Seguridad: herramientas ----------
$secBox = New-WXGroup 'Herramientas de seguridad'
$secWrap = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $secWrap @(
    (New-WXButton 'Auditoría rápida' $Script:SecAuditHandler 'AccentButton')
    (New-WXButton 'Actualizar firmas de Defender' { Start-WXJob -Title 'Actualizar firmas' -Action { param($A) Update-MpSignature -ErrorAction Stop; Write-WXLog 'Firmas actualizadas.' 'OK' } })
    (New-WXButton 'Análisis rápido' { Start-WXJob -Title 'Análisis rápido de Defender' -Action { param($A) Start-MpScan -ScanType QuickScan -ErrorAction Stop; Write-WXLog 'Análisis terminado. Revisa Seguridad de Windows > Historial de protección.' 'OK' } })
    (New-WXButton 'Análisis completo (consola)' { Start-Process cmd.exe -ArgumentList "/k title WinX - Análisis completo & `"$env:ProgramFiles\Windows Defender\MpCmdRun.exe`" -Scan -ScanType 2" })
    (New-WXButton 'Puertos en escucha' {
        Start-WXJob -Title 'Puertos en escucha' -Action {
            param($A)
            $procs = @{}; Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }
            Get-NetTCPConnection -State Listen | Sort-Object LocalPort -Unique | ForEach-Object {
                Write-WXLog ('TCP {0,-6} {1,-16} {2} (PID {3})' -f $_.LocalPort, $_.LocalAddress, $procs[[int]$_.OwningProcess], $_.OwningProcess)
            }
        }
    })
    (New-WXButton 'Programas de inicio' {
        Start-WXJob -Title 'Programas de inicio' -Action {
            param($A)
            Get-CimInstance Win32_StartupCommand | ForEach-Object { Write-WXLog ('{0,-30} {1}  [{2}]' -f $_.Name, $_.Command, $_.Location) }
            Write-WXLog 'Para desactivarlos: Administrador de tareas > Aplicaciones de arranque, o Autoruns (pestaña Instalar).'
        }
    })
    (New-WXButton 'Seguridad de Windows' { Start-Process 'windowsdefender:' })
    (New-WXButton 'Firewall avanzado' { Start-Process wf.msc })
)
$secBox.Content = $secWrap

# ---------- Extra de Directivas: herramientas GPO ----------
$edition = (Get-WXRegValueInfo 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID').Value
$gpoBox = New-WXGroup "Editor de directivas de grupo  (edición: $edition)"
$gpoStack = New-Object System.Windows.Controls.StackPanel
[void]$gpoStack.Children.Add((New-WXText 'Los ajustes de abajo escriben las mismas claves que el Editor de directivas (gpedit), por lo que funcionan también en Windows Home salvo las marcadas como Pro.' -Muted))
$gpoWrap = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $gpoWrap @(
    (New-WXButton 'Abrir gpedit.msc' {
        if (Test-Path "$env:SystemRoot\System32\gpedit.msc") { Start-Process gpedit.msc } else { Show-WXMsg 'gpedit no está disponible. Usa "Habilitar gpedit en Home".' }
    })
    (New-WXButton 'Directiva de seguridad local' { if (Test-Path "$env:SystemRoot\System32\secpol.msc") { Start-Process secpol.msc } else { Show-WXMsg 'secpol.msc no está disponible en esta edición.' } })
    (New-WXButton 'Aplicar directivas (gpupdate /force)' { Start-WXJob -Title 'gpupdate /force' -Action { param($A) Invoke-WXNative gpupdate.exe @('/force') -Oem | Out-Null } })
    (New-WXButton 'Informe de directivas (gpresult)' {
        Start-WXJob -Title 'Informe gpresult' -Action {
            param($A)
            $f = Join-Path $Global:WXDataDir ('gpresult_{0:yyyyMMdd_HHmmss}.html' -f (Get-Date))
            Invoke-WXNative gpresult.exe @('/h', $f, '/f') -Oem | Out-Null
            if (Test-Path $f) { Start-Process $f; Write-WXLog "Informe: $f" 'OK' }
        }
    })
    (New-WXButton 'Habilitar gpedit en Home' {
        if ($edition -notmatch 'Core') { Show-WXMsg "Tu edición ($edition) ya incluye gpedit."; return }
        if (-not (Confirm-WX 'Se instalarán los paquetes de directivas de grupo que Windows Home trae en %SystemRoot%\servicing\Packages mediante DISM. Tarda unos minutos. ¿Continuar?')) { return }
        Start-WXJob -Title 'Habilitar gpedit' -Action {
            param($A)
            $pk = @(Get-ChildItem "$env:SystemRoot\servicing\Packages" -Filter 'Microsoft-Windows-GroupPolicy-ClientExtensions-Package~*.mum') +
                  @(Get-ChildItem "$env:SystemRoot\servicing\Packages" -Filter 'Microsoft-Windows-GroupPolicy-ClientTools-Package~*.mum')
            if (-not $pk.Count) { Write-WXLog 'No se encontraron los paquetes en esta instalación.' 'ERROR'; return }
            foreach ($p in $pk) { Write-WXLog "Añadiendo $($p.Name)"; Invoke-WXNative dism.exe @('/online', '/norestart', "/add-package:$($p.FullName)") -Oem | Out-Null }
            Write-WXLog 'Listo. Abre gpedit.msc (puede requerir reiniciar).' 'OK'
        }
    })
    (New-WXButton 'Restablecer directivas locales' {
        if (-not (Confirm-WX "Se borrarán TODAS las directivas locales configuradas con gpedit (carpetas GroupPolicy y GroupPolicyUsers) y se volverán a aplicar los valores por defecto.`n`nLas claves de registro escritas por WinX no se ven afectadas. ¿Continuar?")) { return }
        Start-WXJob -Title 'Restablecer directivas locales' -Action {
            param($A)
            foreach ($d in "$env:SystemRoot\System32\GroupPolicy", "$env:SystemRoot\System32\GroupPolicyUsers") {
                if (Test-Path $d) {
                    $bak = Join-Path $Global:WXBackupDir ('{0}_{1:yyyyMMdd_HHmmss}' -f (Split-Path $d -Leaf), (Get-Date))
                    Copy-Item $d $bak -Recurse -Force -ErrorAction SilentlyContinue
                    Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue
                    Write-WXLog "Restablecido $d (copia en $bak)" 'OK'
                }
            }
            Invoke-WXNative gpupdate.exe @('/force') -Oem | Out-Null
        }
    } 'DangerButton')
)
[void]$gpoStack.Children.Add($gpoWrap)
$gpoBox.Content = $gpoStack

# =====================================================================
#  BLINDAJE: puntuación y perfiles
# =====================================================================
$hardBox = New-WXGroup 'Nivel de blindaje del sistema'
$hardStack = New-Object System.Windows.Controls.StackPanel
$Script:TxtHardScore = New-Object System.Windows.Controls.TextBlock
$Script:TxtHardScore.FontSize = 22; $Script:TxtHardScore.FontWeight = 'Bold'; $Script:TxtHardScore.Text = 'Calculando...'
$Script:PrgHard = New-Object System.Windows.Controls.ProgressBar
$Script:PrgHard.Height = 10; $Script:PrgHard.Maximum = 100; $Script:PrgHard.Width = 560; $Script:PrgHard.HorizontalAlignment = 'Left'
$Script:PrgHard.Margin = '0,6,0,6'; $Script:PrgHard.Background = New-WXBrush '#050A12'; $Script:PrgHard.BorderThickness = 0
$Script:TxtHardDetail = New-WXText '' -Muted
Add-WXChildren $hardStack @($Script:TxtHardScore, $Script:PrgHard, $Script:TxtHardDetail)
[void]$hardStack.Children.Add((New-WXText ("Perfiles: cada uno incluye el anterior. Se aplican solo los ajustes que aún no tienes y todo se puede deshacer.`n" +
    "  • Básico: seguro para cualquier PC doméstico, no rompe nada.`n" +
    "  • Recomendado: añade endurecimiento de credenciales, red, Defender y auditoría. Adecuado para la mayoría.`n" +
    "  • Máximo: medidas estrictas (TLS antiguo, DEP total, escudo en redes públicas, HVCI...). Puede afectar a programas o dispositivos antiguos.") -Muted))

function Update-WXHardeningScore {
    if (-not $Script:TxtHardScore) { return }
    $all = @(Get-WXTweaks | Where-Object { $_.Level -ge 1 })
    if (-not $all.Count) { return }
    $ok = @($all | Where-Object { $Script:TweakApplied.ContainsKey($_.Id) })
    $pct = [math]::Round(100 * $ok.Count / $all.Count)
    $rating, $color = if ($pct -ge 90) { 'Muy alto', '#4ADE80' } elseif ($pct -ge 70) { 'Alto', '#86EFAC' } elseif ($pct -ge 40) { 'Medio', '#FBBF24' } else { 'Bajo', '#F87171' }
    $Script:TxtHardScore.Text = "Blindaje: $pct %  ·  $rating"
    $Script:TxtHardScore.Foreground = New-WXBrush $color
    $Script:PrgHard.Value = $pct
    $Script:PrgHard.Foreground = New-WXBrush $color
    $parts = foreach ($l in 1..3) {
        $lv = @($all | Where-Object { $_.Level -eq $l })
        $lo = @($lv | Where-Object { $Script:TweakApplied.ContainsKey($_.Id) })
        "{0}: {1}/{2}" -f @('', 'Básico', 'Recomendado', 'Máximo')[$l], $lo.Count, $lv.Count
    }
    $Script:TxtHardDetail.Text = "$($ok.Count) de $($all.Count) medidas aplicadas   ·   " + ($parts -join '   ·   ')
}

$profileHandler = {
    $lvl = [int]$this.Tag
    $name = @('', 'Básico', 'Recomendado', 'Máximo')[$lvl]
    if ($Script:StateJobRunning) { Show-WXMsg 'Todavía se está detectando el estado actual. Espera unos segundos.'; return }
    $todo = @(Get-WXTweaks | Where-Object { $_.Level -ge 1 -and $_.Level -le $lvl -and -not $Script:TweakApplied.ContainsKey($_.Id) })
    if (-not $todo.Count) { Show-WXMsg "Ya tienes aplicadas todas las medidas del perfil $name."; return }
    Invoke-WXTweaks -Tweaks $todo -Title "Blindaje: perfil $name" -Category 'Blindaje'
}

Add-WXChildren $hardStack @(
    (New-Object System.Windows.Controls.WrapPanel)
)
$hardBar = $hardStack.Children[$hardStack.Children.Count - 1]
$hardBar.Margin = '0,6,0,0'
Add-WXChildren $hardBar @(
    (New-WXButton '🛡 Aplicar Básico' $profileHandler -Tag 1 -ToolTip 'Medidas seguras para cualquier equipo.')
    (New-WXButton '🛡 Aplicar Recomendado' $profileHandler 'AccentButton' -Tag 2 -ToolTip 'Básico + credenciales, red, Defender y auditoría.')
    (New-WXButton '🛡 Aplicar Máximo' $profileHandler 'DangerButton' -Tag 3 -ToolTip 'Todo + medidas estrictas que pueden afectar a software antiguo.')
    (New-WXButton 'Deshacer blindaje' {
        $state = Get-WXState
        $undo = @(Get-WXTweaks | Where-Object { $_.Level -ge 1 -and $state.PSObject.Properties[$_.Id] })
        if (-not $undo.Count) { Show-WXMsg 'No hay medidas de blindaje aplicadas por WinX que deshacer.'; return }
        Invoke-WXTweaks -Tweaks $undo -Undo -Title 'Deshacer blindaje' -Category 'Blindaje'
    } -ToolTip 'Restaura los valores originales de todas las medidas de blindaje que aplicó WinX.')
    (New-WXButton 'Informe detallado' {
        Write-WXLog '==== Informe de blindaje ====' 'STEP'
        foreach ($l in 1..3) {
            Write-WXLog ("--- Nivel {0} ---" -f @('', 'Básico', 'Recomendado', 'Máximo')[$l])
            foreach ($t in Get-WXTweaks | Where-Object { $_.Level -eq $l } | Sort-Object { $_.Category }) {
                $ok = $Script:TweakApplied.ContainsKey($t.Id)
                Write-WXLog ("[{0}] {1}" -f $t.Category, $t.Name) $(if ($ok) { 'OK' } else { 'WARN' })
            }
        }
        Write-WXLog 'Las marcadas con [!] no están aplicadas.'
    })
    (New-WXButton 'Auditoría rápida' $Script:SecAuditHandler)
    (New-WXButton 'Cifrar disco (BitLocker)' { Start-Process control.exe -ArgumentList '/name Microsoft.BitLockerDriveEncryption' } -ToolTip 'BitLocker protege tus datos si roban el equipo o el disco. Guarda la clave de recuperación en lugar seguro.')
)
$hardBox.Content = $hardStack

# =====================================================================
#  EDITOR COMPLETO DE DIRECTIVAS (todas las plantillas ADMX)
# =====================================================================
$gpoXaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
  <WrapPanel>
    <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="0,0,6,6"/>
    <TextBox x:Name="GpoSearch" Width="260" Margin="0,0,10,6"/>
    <CheckBox x:Name="GpoMachine" Content="Equipo" IsChecked="True" Margin="0,0,10,6"/>
    <CheckBox x:Name="GpoUser" Content="Usuario" IsChecked="True" Margin="0,0,10,6"/>
    <CheckBox x:Name="GpoOnlyConf" Content="Solo configuradas" Margin="0,0,14,6"/>
    <Button x:Name="GpoBulkOn" Content="Habilitar seleccionadas"/>
    <Button x:Name="GpoBulkOff" Content="Deshabilitar seleccionadas"/>
    <Button x:Name="GpoBulkNC" Content="No configurar seleccionadas"/>
    <Button x:Name="GpoReload" Content="Recargar"/>
    <Button x:Name="GpoGpupdate" Content="gpupdate /force"/>
    <Button x:Name="GpoExport" Content="Exportar configuradas"/>
    <Button x:Name="GpoResetAll" Content="Restablecer TODAS" Style="{DynamicResource DangerButton}"/>
  </WrapPanel>
  <TextBlock x:Name="GpoInfo" Grid.Row="1" Foreground="#6E8CA3" Margin="0,0,0,6" TextWrapping="Wrap"
             Text="Abre esta pestaña para cargar las plantillas administrativas."/>
  <Grid Grid.Row="2">
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="290" MinWidth="150"/><ColumnDefinition Width="6"/>
      <ColumnDefinition Width="*" MinWidth="250"/><ColumnDefinition Width="6"/>
      <ColumnDefinition Width="420" MinWidth="250"/>
    </Grid.ColumnDefinitions>
    <TreeView x:Name="GpoTree" Background="#0A1724" Foreground="#CFE8F5" BorderBrush="#16405E"/>
    <GridSplitter Grid.Column="1" HorizontalAlignment="Stretch" Background="#050A12"/>
    <DataGrid x:Name="GpoGrid" Grid.Column="2" SelectionMode="Extended" EnableRowVirtualization="True">
      <DataGrid.Columns>
        <DataGridTextColumn Header="Directiva" Binding="{Binding Name}" Width="3*"/>
        <DataGridTextColumn Header="Estado" Binding="{Binding State}" Width="110"/>
        <DataGridTextColumn Header="Ámbito" Binding="{Binding ScopeLabel}" Width="75"/>
        <DataGridTextColumn Header="Categoría" Binding="{Binding CategoryPath}" Width="2*"/>
      </DataGrid.Columns>
    </DataGrid>
    <GridSplitter Grid.Column="3" HorizontalAlignment="Stretch" Background="#050A12"/>
    <Border Grid.Column="4" Background="#0A1724" BorderBrush="#16405E" BorderThickness="1" CornerRadius="8">
      <ScrollViewer VerticalScrollBarVisibility="Auto">
        <StackPanel Margin="14">
          <TextBlock x:Name="GpoTitle" FontWeight="SemiBold" FontSize="15" TextWrapping="Wrap" Text="Selecciona una directiva"/>
          <TextBlock x:Name="GpoPath" Foreground="#6E8CA3" FontSize="11" TextWrapping="Wrap" Margin="0,4,0,10"/>
          <WrapPanel Margin="0,0,0,8">
            <RadioButton x:Name="GpoRbNC" Content="No configurada" GroupName="gpostate" Margin="0,0,14,4"/>
            <RadioButton x:Name="GpoRbOn" Content="Habilitada" GroupName="gpostate" Margin="0,0,14,4"/>
            <RadioButton x:Name="GpoRbOff" Content="Deshabilitada" GroupName="gpostate" Margin="0,0,0,4"/>
          </WrapPanel>
          <StackPanel x:Name="GpoElements"/>
          <Button x:Name="GpoApply" Content="Aplicar" Style="{DynamicResource AccentButton}" HorizontalAlignment="Left" Margin="0,8,0,12" IsEnabled="False"/>
          <TextBlock x:Name="GpoSupported" Foreground="#6E8CA3" FontSize="11" TextWrapping="Wrap" Margin="0,0,0,8"/>
          <TextBlock x:Name="GpoExplain" TextWrapping="Wrap"/>
          <TextBlock x:Name="GpoReg" Foreground="#4E6E86" FontSize="11" TextWrapping="Wrap" Margin="0,12,0,0" FontFamily="Consolas"/>
        </StackPanel>
      </ScrollViewer>
    </Border>
  </Grid>
</Grid>
'@
$GpoRoot = [Windows.Markup.XamlReader]::Parse($gpoXaml)
$GpoUI = @{}
foreach ($m in [regex]::Matches($gpoXaml, 'x:Name="([^"]+)"')) { $GpoUI[$m.Groups[1].Value] = $GpoRoot.FindName($m.Groups[1].Value) }
$Script:GpoRows = @()
$Script:GpoLoaded = $false
$Script:GpoLoading = $false
$Script:GpoCatPath = ''
$Script:GpoCurrent = $null
$Script:GpoElementControls = @{}

function Update-WXGpoGrid {
    if (-not $Script:GpoLoaded) { return }
    $q = $GpoUI.GpoSearch.Text.Trim()
    $cp = $Script:GpoCatPath
    $m = $GpoUI.GpoMachine.IsChecked -eq $true
    $u = $GpoUI.GpoUser.IsChecked -eq $true
    $oc = $GpoUI.GpoOnlyConf.IsChecked -eq $true
    $rows = $Script:GpoRows.Where({
        ($cp -eq '' -or $_.CategoryPath -eq $cp -or $_.CategoryPath.StartsWith($cp + '\')) -and
        (($_.Scope -eq 'Machine' -and $m) -or ($_.Scope -eq 'User' -and $u)) -and
        (-not $oc -or $_.State -ne 'No configurada') -and
        (-not $q -or $_.Name.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $_.CategoryPath.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
    $GpoUI.GpoGrid.ItemsSource = @($rows)
    $conf = $Script:GpoRows.Where({ $_.State -ne 'No configurada' }).Count
    $GpoUI.GpoInfo.Text = "$($rows.Count) directivas mostradas de $($Script:GpoRows.Count)  ·  $conf configuradas en este equipo  ·  " +
        'Los cambios se guardan en la directiva local (Registry.pol) y en el registro: efecto inmediato y visibles en gpedit.msc. Selección múltiple con Ctrl/Mayús.'
}

function Start-WXGpoLoad {
    if ($Script:GpoLoading) { return }
    $Script:GpoLoading = $true
    $GpoUI.GpoInfo.Text = 'Cargando todas las plantillas administrativas (unos segundos)...'
    Start-WXJob -Background -Title 'Cargar plantillas de directivas' -Action {
        param($A)
        $cat = Get-WXAdmxCatalog
        Clear-WXRegCache
        $rows = foreach ($p in $cat.Policies) {
            $scopes = if ($p.Class -eq 'Both') { 'Machine', 'User' } else { @($p.Class) }
            foreach ($s in $scopes) {
                if ($s -notin 'Machine', 'User') { continue }
                $r = New-Object WXPolicyRow
                $r.Name = [string]$p.Name; $r.Scope = $s; $r.ScopeLabel = $(if ($s -eq 'Machine') { 'Equipo' } else { 'Usuario' })
                $r.CategoryPath = [string]$p.CategoryPath; $r.Id = $p.Id; $r.Def = $p
                $r.State = Get-WXPolicyState $p $s
                $r
            }
        }
        [pscustomobject]@{ Rows = @($rows | Sort-Object CategoryPath, Name) }
    } -OnComplete {
        param($out)
        $Script:GpoLoading = $false
        $res = @($out | Where-Object { $_.Rows })[0]
        if (-not $res) { $GpoUI.GpoInfo.Text = 'No se pudieron cargar las plantillas. Revisa el registro inferior.'; return }
        $Script:GpoRows = [System.Collections.Generic.List[object]]::new()
        foreach ($r in $res.Rows) { $Script:GpoRows.Add($r) }
        # Árbol de categorías
        $GpoUI.GpoTree.Items.Clear()
        $rootItem = New-Object System.Windows.Controls.TreeViewItem
        $rootItem.Header = 'Todas las directivas'; $rootItem.Tag = ''; $rootItem.IsExpanded = $true; $rootItem.Foreground = $Script:BrushText
        $nodes = @{}
        foreach ($path in ($Script:GpoRows | ForEach-Object { $_.CategoryPath } | Sort-Object -Unique)) {
            if (-not $path) { continue }
            $acc = ''; $parent = $rootItem
            foreach ($part in ($path -split '\\')) {
                $acc = if ($acc) { "$acc\$part" } else { $part }
                if (-not $nodes.ContainsKey($acc)) {
                    $n = New-Object System.Windows.Controls.TreeViewItem
                    $n.Header = $part; $n.Tag = $acc; $n.Foreground = $Script:BrushText
                    [void]$parent.Items.Add($n); $nodes[$acc] = $n
                }
                $parent = $nodes[$acc]
            }
        }
        [void]$GpoUI.GpoTree.Items.Add($rootItem)
        $Script:GpoLoaded = $true
        Update-WXGpoGrid
        Write-WXLog "Editor de directivas listo: $($Script:GpoRows.Count) entradas (Equipo + Usuario)." 'OK'
    }
}

function Show-WXPolicyDetail($Row) {
    $d = $Row.Def
    $Script:GpoCurrent = $Row
    $GpoUI.GpoTitle.Text = $d.Name
    $GpoUI.GpoPath.Text = "$($Row.ScopeLabel) › Plantillas administrativas › $($d.CategoryPath)"
    switch ($Row.State) { 'Habilitada' { $GpoUI.GpoRbOn.IsChecked = $true } 'Deshabilitada' { $GpoUI.GpoRbOff.IsChecked = $true } default { $GpoUI.GpoRbNC.IsChecked = $true } }
    $GpoUI.GpoSupported.Text = if ($d.Supported) { "Compatible con: $($d.Supported)" } else { '' }
    $GpoUI.GpoExplain.Text = "$($d.Explain)"
    $hive = if ($Row.Scope -eq 'Machine') { 'HKLM' } else { 'HKCU' }
    $GpoUI.GpoReg.Text = "$hive\$($d.Key)$(if ($d.ValueName) { "\$($d.ValueName)" })`n$($d.File)"
    $GpoUI.GpoElements.Children.Clear()
    $Script:GpoElementControls = @{}
    if (@($d.Elements).Count) {
        Clear-WXRegCache
        $cur = Get-WXPolicyElementValues $d $Row.Scope
        $h = New-WXText 'Opciones (se usan al Habilitar):'; $h.FontWeight = 'SemiBold'
        [void]$GpoUI.GpoElements.Children.Add($h)
        foreach ($e in $d.Elements) {
            $v = if ($cur.ContainsKey($e.Id)) { $cur[$e.Id] } else { $e.Default }
            $label = $null
            switch ($e.Type) {
                'boolean' {
                    $c = New-Object System.Windows.Controls.CheckBox
                    $tb = New-Object System.Windows.Controls.TextBlock; $tb.Text = $e.Label; $tb.TextWrapping = 'Wrap'
                    $c.Content = $tb; $c.IsChecked = ($v -eq $true -or "$v" -eq 'true')
                }
                'enum' {
                    $label = $e.Label
                    $c = New-Object System.Windows.Controls.ComboBox
                    foreach ($it in $e.Items) { [void]$c.Items.Add([string]$it.Label) }
                    $c.SelectedIndex = if ("$v" -match '^\d+$' -and [int]$v -lt $e.Items.Count) { [int]$v } else { 0 }
                }
                { $_ -in 'list', 'multiText' } {
                    $label = $e.Label + $(if ($e.Type -eq 'list' -and $e.ExplicitValue) { '  (una por línea: nombre=valor)' } else { '  (una entrada por línea)' })
                    $c = New-Object System.Windows.Controls.TextBox
                    $c.AcceptsReturn = $true; $c.Height = 100; $c.VerticalScrollBarVisibility = 'Auto'; $c.VerticalContentAlignment = 'Top'
                    $c.Text = (@($v) | Where-Object { $_ }) -join "`r`n"
                }
                default {
                    $label = $e.Label
                    if ($e.Type -in 'decimal', 'longDecimal' -and ($e.Min -or $e.Max)) { $label += "  ($($e.Min) - $($e.Max))" }
                    if ($e.Required) { $label += '  *' }
                    $c = New-Object System.Windows.Controls.TextBox
                    $c.Text = "$v"
                }
            }
            if ($label) { $lt = New-WXText $label; $lt.Margin = '0,6,0,2'; [void]$GpoUI.GpoElements.Children.Add($lt) }
            $c.Margin = '0,0,0,6'
            [void]$GpoUI.GpoElements.Children.Add($c)
            $Script:GpoElementControls[$e.Id] = @{ Type = $e.Type; Control = $c; Element = $e }
        }
    }
    $GpoUI.GpoApply.IsEnabled = $true
}

$Script:GpoSearchTimer = New-Object System.Windows.Threading.DispatcherTimer
$Script:GpoSearchTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$Script:GpoSearchTimer.Add_Tick({ $Script:GpoSearchTimer.Stop(); Update-WXGpoGrid })
$GpoUI.GpoSearch.Add_TextChanged({ $Script:GpoSearchTimer.Stop(); $Script:GpoSearchTimer.Start() })
foreach ($cb in $GpoUI.GpoMachine, $GpoUI.GpoUser, $GpoUI.GpoOnlyConf) { $cb.Add_Click({ Update-WXGpoGrid }) }
$GpoUI.GpoTree.Add_SelectedItemChanged({ $sel = $GpoUI.GpoTree.SelectedItem; $Script:GpoCatPath = if ($sel) { [string]$sel.Tag } else { '' }; Update-WXGpoGrid })
$GpoUI.GpoGrid.Add_SelectionChanged({ $row = $GpoUI.GpoGrid.SelectedItem; if ($row) { Show-WXPolicyDetail $row } })
$GpoUI.GpoReload.Add_Click({ $Script:GpoLoaded = $false; Start-WXGpoLoad })

$GpoUI.GpoApply.Add_Click({
    $row = $Script:GpoCurrent
    if (-not $row) { return }
    $state = if ($GpoUI.GpoRbOn.IsChecked -eq $true) { 'Enabled' } elseif ($GpoUI.GpoRbOff.IsChecked -eq $true) { 'Disabled' } else { 'NotConfigured' }
    $vals = @{}
    foreach ($kv in $Script:GpoElementControls.GetEnumerator()) {
        $c = $kv.Value.Control; $e = $kv.Value.Element
        switch ($kv.Value.Type) {
            'boolean' { $vals[$kv.Key] = ($c.IsChecked -eq $true) }
            'enum' { $vals[$kv.Key] = $c.SelectedIndex }
            { $_ -in 'list', 'multiText' } { $vals[$kv.Key] = @($c.Text -split "`r?`n" | Where-Object { $_.Trim() }) }
            { $_ -in 'decimal', 'longDecimal' } {
                $t = $c.Text.Trim()
                if ($state -eq 'Enabled' -and $t) {
                    if ($t -notmatch '^\d+$') { Show-WXMsg "'$($e.Label)' debe ser un número entero."; return }
                    if (($e.Min -and [uint64]$t -lt [uint64]$e.Min) -or ($e.Max -and [uint64]$t -gt [uint64]$e.Max)) { Show-WXMsg "'$($e.Label)' debe estar entre $($e.Min) y $($e.Max)."; return }
                }
                $vals[$kv.Key] = $t
            }
            default { $vals[$kv.Key] = $c.Text }
        }
    }
    try {
        Set-WXPolicy -Def $row.Def -Scope $row.Scope -State $state -Values $vals
        $row.State = Get-WXPolicyState $row.Def $row.Scope
        Show-WXPolicyDetail $row
    } catch { Show-WXMsg "No se pudo aplicar la directiva:`n$($_.Exception.Message)" 'Error' }
})

$gpoBulk = {
    $state = [string]$this.Tag
    $rows = @($GpoUI.GpoGrid.SelectedItems)
    if (-not $rows.Count) { Show-WXMsg 'Selecciona una o varias directivas en la lista (Ctrl o Mayús para varias).'; return }
    $label = @{ Enabled = 'HABILITADAS'; Disabled = 'DESHABILITADAS'; NotConfigured = 'NO CONFIGURADAS' }[$state]
    $msg = "Se van a poner $($rows.Count) directiva(s) como $label.`n`nLas que tienen opciones usarán sus valores predeterminados; revísalas después individualmente."
    if ($state -ne 'NotConfigured' -and $rows.Count -gt 30) { $msg += "`n`n⚠ Cambiar muchas directivas a la vez sin revisarlas puede bloquear funciones de Windows (Tienda, actualizaciones, inicio de sesión...). Puedes volver atrás con 'No configurar seleccionadas'." }
    if (-not (Confirm-WX ($msg + "`n`n¿Continuar?"))) { return }
    Start-WXJob -Title "Directivas: $($rows.Count) -> $label" -Arguments @{ Rows = $rows; State = $state } -Action {
        param($A)
        $ok = 0
        foreach ($r in $A.Rows) {
            try { Set-WXPolicy -Def $r.Def -Scope $r.Scope -State $A.State -NoGptUpdate; $ok++ }
            catch { Write-WXLog "$($r.Name): $($_.Exception.Message)" 'WARN' }
        }
        Update-WXGptIni 'Machine'; Update-WXGptIni 'User'
        Clear-WXRegCache
        foreach ($r in $A.Rows) { $r.State = Get-WXPolicyState $r.Def $r.Scope }
        Write-WXLog "$ok de $($A.Rows.Count) directivas actualizadas. Pulsa 'gpupdate /force' si quieres forzar la aplicación completa." 'OK'
    } -OnComplete { $GpoUI.GpoGrid.Items.Refresh(); if ($Script:GpoCurrent) { Show-WXPolicyDetail $Script:GpoCurrent } }
}
$GpoUI.GpoBulkOn.Tag = 'Enabled'; $GpoUI.GpoBulkOn.Add_Click($gpoBulk)
$GpoUI.GpoBulkOff.Tag = 'Disabled'; $GpoUI.GpoBulkOff.Add_Click($gpoBulk)
$GpoUI.GpoBulkNC.Tag = 'NotConfigured'; $GpoUI.GpoBulkNC.Add_Click($gpoBulk)
$GpoUI.GpoGpupdate.Add_Click({ Start-WXJob -Title 'gpupdate /force' -Action { param($A) Invoke-WXNative gpupdate.exe @('/force') -Oem | Out-Null } })
$GpoUI.GpoExport.Add_Click({
    if (-not $Script:GpoLoaded) { return }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'CSV (*.csv)|*.csv'; $dlg.FileName = ('directivas_{0:yyyyMMdd}.csv' -f (Get-Date))
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    $Script:GpoRows.Where({ $_.State -ne 'No configurada' }) | Select-Object @{ n = 'Ambito'; e = { $_.ScopeLabel } }, @{ n = 'Estado'; e = { $_.State } }, @{ n = 'Directiva'; e = { $_.Name } }, @{ n = 'Categoria'; e = { $_.CategoryPath } } |
        Export-Csv -LiteralPath $dlg.FileName -NoTypeInformation -Encoding UTF8 -Delimiter ';'
    Write-WXLog "Directivas configuradas exportadas a $($dlg.FileName)" 'OK'
})
$GpoUI.GpoResetAll.Add_Click({
    if (-not (Confirm-WX "Se borrarán TODAS las directivas de grupo locales (Equipo y Usuario) y sus valores en el registro, como en una instalación limpia.`n`nSe guarda copia de Registry.pol en %ProgramData%\WinX\backups.`n`n¿Continuar?")) { return }
    Start-WXJob -Title 'Restablecer todas las directivas locales' -Arguments @{ Rows = @($Script:GpoRows) } -Action {
        param($A)
        Reset-WXAllLocalPolicies
        Clear-WXRegCache
        foreach ($r in $A.Rows) { $r.State = Get-WXPolicyState $r.Def $r.Scope }
    } -OnComplete { $GpoUI.GpoGrid.Items.Refresh(); Update-WXGpoGrid }
})

# =====================================================================
#  DIRECTIVAS DE SEGURIDAD LOCAL (secpol) + AUDITORÍA
# =====================================================================
$secXaml = @'
<DockPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <WrapPanel DockPanel.Dock="Top">
    <Button x:Name="SecApply" Content="Aplicar cambios" Style="{DynamicResource AccentButton}"/>
    <Button x:Name="SecPropose" Content="Proponer valores seguros" ToolTip="Rellena 'Nuevo valor' con una configuración endurecida (Microsoft Security Baseline / CIS). Revísala antes de aplicar."/>
    <Button x:Name="SecClear" Content="Vaciar cambios"/>
    <Button x:Name="SecReload" Content="Recargar"/>
    <Button x:Name="SecRestore" Content="Restaurar copia..."/>
    <Button x:Name="SecDefaults" Content="Valores predeterminados de Windows" Style="{DynamicResource DangerButton}"/>
    <Button x:Name="SecOpen" Content="Abrir secpol.msc"/>
  </WrapPanel>
  <TextBlock DockPanel.Dock="Top" Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,6"
             Text="Escribe el valor deseado en la columna 'Nuevo valor' y pulsa 'Aplicar cambios'. Antes de cada cambio se exporta una copia completa (.inf). Funciona también en Windows Home."/>
  <TabControl x:Name="SecTabs">
    <TabItem Header="Contraseñas, cuentas, derechos y opciones">
      <DockPanel>
        <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,6">
          <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="0,0,6,0"/>
          <TextBox x:Name="SecSearch" Width="260"/>
          <TextBlock x:Name="SecInfo" Foreground="#6E8CA3" VerticalAlignment="Center" Margin="14,0,0,0"/>
        </WrapPanel>
        <DataGrid x:Name="SecGrid">
          <DataGrid.Columns>
            <DataGridTextColumn Header="Sección" Binding="{Binding Section}" Width="190"/>
            <DataGridTextColumn Header="Directiva" Binding="{Binding Label}" Width="3*"/>
            <DataGridTextColumn Header="Valor actual" Binding="{Binding Value}" Width="2*"/>
            <DataGridTemplateColumn Header="Nuevo valor" Width="170">
              <DataGridTemplateColumn.CellTemplate>
                <DataTemplate>
                  <TextBox Text="{Binding NewValue, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Padding="4,1" BorderThickness="1"/>
                </DataTemplate>
              </DataGridTemplateColumn.CellTemplate>
            </DataGridTemplateColumn>
            <DataGridTextColumn Header="Valores admitidos" Binding="{Binding Hint}" Width="2*"/>
          </DataGrid.Columns>
        </DataGrid>
      </DockPanel>
    </TabItem>
    <TabItem Header="Auditoría avanzada">
      <DockPanel>
        <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,6">
          <Button x:Name="AudApply" Content="Aplicar auditoría" Style="{DynamicResource AccentButton}"/>
          <Button x:Name="AudRecommended" Content="Marcar recomendada"/>
          <Button x:Name="AudNone" Content="Desmarcar todo"/>
          <Button x:Name="AudRestore" Content="Restaurar copia..."/>
          <Button x:Name="AudViewer" Content="Abrir Visor de eventos (Seguridad)"/>
        </WrapPanel>
        <DataGrid x:Name="AudGrid">
          <DataGrid.Columns>
            <DataGridTextColumn Header="Subcategoría" Binding="{Binding Name}" Width="*"/>
            <DataGridTemplateColumn Header="Éxito" Width="80">
              <DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Success, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate>
            </DataGridTemplateColumn>
            <DataGridTemplateColumn Header="Error" Width="80">
              <DataGridTemplateColumn.CellTemplate><DataTemplate>
                <CheckBox IsChecked="{Binding Failure, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" HorizontalAlignment="Center" Margin="0"/>
              </DataTemplate></DataGridTemplateColumn.CellTemplate>
            </DataGridTemplateColumn>
          </DataGrid.Columns>
        </DataGrid>
      </DockPanel>
    </TabItem>
  </TabControl>
</DockPanel>
'@
$SecRoot = [Windows.Markup.XamlReader]::Parse($secXaml)
$SecUI = @{}
foreach ($m in [regex]::Matches($secXaml, 'x:Name="([^"]+)"')) { $SecUI[$m.Groups[1].Value] = $SecRoot.FindName($m.Groups[1].Value) }
$Script:SecRows = @()
$Script:AudRows = @()
$Script:SecLoaded = $false

function Update-WXSecGrid {
    $q = $SecUI.SecSearch.Text.Trim()
    $rows = if ($q) { @($Script:SecRows | Where-Object { $_.Label -like "*$q*" -or $_.Section -like "*$q*" -or $_.Key -like "*$q*" }) } else { @($Script:SecRows) }
    $SecUI.SecGrid.ItemsSource = $rows
    $pending = @($Script:SecRows | Where-Object { "$($_.NewValue)".Trim() }).Count
    $SecUI.SecInfo.Text = "$($rows.Count) directivas  ·  $pending cambio(s) pendiente(s)"
}

function Start-WXSecLoad {
    $SecUI.SecInfo.Text = 'Leyendo la directiva de seguridad...'
    Start-WXJob -Background -Title 'Leer directiva de seguridad' -Action {
        param($A)
        [pscustomobject]@{ Rows = @(Get-WXSecPolicyRows); Audit = @(Get-WXAuditPolicy) }
    } -OnComplete {
        param($out)
        $res = @($out | Where-Object { $_.Rows })[0]
        if (-not $res) { $SecUI.SecInfo.Text = 'No se pudo leer la directiva (¿WinX se ejecuta como administrador?).'; return }
        $Script:SecRows = @(foreach ($r in $res.Rows) {
            $o = New-Object WXSecRow
            foreach ($p in 'Section', 'Area', 'Key', 'Label', 'Value', 'Raw', 'Kind', 'Hint') { $o.$p = [string]$r.$p }
            $o.RegType = [int]$r.RegType
            $o.NewValue = ''
            $o
        })
        $Script:AudRows = @(foreach ($a in $res.Audit) {
            $o = New-Object WXAuditRow
            $o.Name = $a.Name; $o.Guid = $a.Guid
            $o.Success = [bool]$a.Success; $o.Failure = [bool]$a.Failure
            $o.OrigSuccess = $o.Success; $o.OrigFailure = $o.Failure
            $o
        })
        $SecUI.AudGrid.ItemsSource = $Script:AudRows
        $Script:SecLoaded = $true
        Update-WXSecGrid
    }
}

$SecUI.SecSearch.Add_TextChanged({ Update-WXSecGrid })
$SecUI.SecReload.Add_Click({ Start-WXSecLoad })
$SecUI.SecClear.Add_Click({ foreach ($r in $Script:SecRows) { $r.NewValue = '' }; Update-WXSecGrid })
$SecUI.SecOpen.Add_Click({ if (Test-Path "$env:SystemRoot\System32\secpol.msc") { Start-Process secpol.msc } else { Show-WXMsg 'secpol.msc no existe en esta edición; usa esta pestaña.' } })
$SecUI.SecPropose.Add_Click({
    $n = 0
    foreach ($r in $Script:SecRows) {
        if (-not $Global:WXSecHardened.ContainsKey($r.Key)) { continue }
        $want = $Global:WXSecHardened[$r.Key]
        $current = if ($r.Area -eq 'Privilege Rights') { $r.Raw } else { $r.Value }
        if ("$current" -ne $want) { $r.NewValue = $want; $n++ }
    }
    Update-WXSecGrid
    Show-WXMsg "Se han propuesto $n cambios en la columna 'Nuevo valor'. Revísalos y pulsa 'Aplicar cambios' (o 'Vaciar cambios' para descartarlos)."
})
$SecUI.SecApply.Add_Click({
    $changes = @($Script:SecRows | Where-Object { "$($_.NewValue)".Trim() -and "$($_.NewValue)".Trim() -ne $_.Value })
    if (-not $changes.Count) { Show-WXMsg "No hay cambios. Escribe valores en la columna 'Nuevo valor'."; return }
    $list = ($changes | Select-Object -First 30 | ForEach-Object { "  • $($_.Label): $($_.Value) -> $($_.NewValue)" }) -join "`n"
    if (-not (Confirm-WX "Se aplicarán $($changes.Count) cambio(s) a la directiva de seguridad local:`n`n$list`n`n¿Continuar?")) { return }
    $payload = @($changes | ForEach-Object { @{ Area = $_.Area; Key = $_.Key; Kind = $_.Kind; RegType = $_.RegType; NewValue = $_.NewValue } })
    Start-WXJob -Title 'Aplicar directiva de seguridad' -Arguments @{ Changes = $payload } -Action { param($A) Set-WXSecPolicy -Changes $A.Changes } -OnComplete { Start-WXSecLoad }
})
$SecUI.SecRestore.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Copia de directiva de seguridad (*.inf)|*.inf'; $dlg.InitialDirectory = $Global:WXBackupDir
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    if (-not (Confirm-WX "Se restaurará la directiva de seguridad desde:`n$($dlg.FileName)`n`n¿Continuar?")) { return }
    Start-WXJob -Title 'Restaurar directiva de seguridad' -Arguments @{ File = $dlg.FileName } -Action { param($A) Restore-WXSecPolicyBackup $A.File } -OnComplete { Start-WXSecLoad }
})
$SecUI.SecDefaults.Add_Click({
    if (-not (Confirm-WX "Se restablecerá la directiva de seguridad local a los valores con los que se instala Windows (defltbase.inf): contraseñas, bloqueo, derechos de usuario y opciones de seguridad.`n`nSe guarda una copia antes. Requiere reiniciar.`n`n¿Continuar?")) { return }
    Start-WXJob -Title 'Restablecer directiva de seguridad' -Action { param($A) Reset-WXSecPolicyDefaults } -OnComplete { Start-WXSecLoad }
})
$SecUI.AudRecommended.Add_Click({
    foreach ($r in $Script:AudRows) {
        if ($Global:WXAuditRecommended.ContainsKey($r.Guid)) { $rec = $Global:WXAuditRecommended[$r.Guid]; $r.Success = $r.Success -or $rec[0]; $r.Failure = $r.Failure -or $rec[1] }
    }
})
$SecUI.AudNone.Add_Click({ foreach ($r in $Script:AudRows) { $r.Success = $false; $r.Failure = $false } })
$SecUI.AudViewer.Add_Click({ Start-Process eventvwr.msc -ArgumentList '/c:Security' })
$SecUI.AudApply.Add_Click({
    $changed = @($Script:AudRows | Where-Object { $_.Success -ne $_.OrigSuccess -or $_.Failure -ne $_.OrigFailure })
    if (-not $changed.Count) { Show-WXMsg 'No hay cambios en la auditoría.'; return }
    if (-not (Confirm-WX "Se cambiará la auditoría de $($changed.Count) subcategoría(s). Se guarda una copia antes. ¿Continuar?")) { return }
    $items = @($changed | ForEach-Object { @{ Guid = $_.Guid; Name = $_.Name; Success = $_.Success; Failure = $_.Failure } })
    Start-WXJob -Title 'Aplicar auditoría' -Arguments @{ Items = $items } -Action { param($A) Set-WXAuditPolicy -Items $A.Items } -OnComplete { Start-WXSecLoad }
})
$SecUI.AudRestore.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Copia de auditoría (*.csv)|auditpol_*.csv'; $dlg.InitialDirectory = $Global:WXBackupDir
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    Start-WXJob -Title 'Restaurar auditoría' -Arguments @{ File = $dlg.FileName } -Action { param($A) Restore-WXAuditBackup $A.File } -OnComplete { Start-WXSecLoad }
})

# =====================================================================
#  AUDITORÍA DE SEGURIDAD (todo en uno)
# =====================================================================
$auXaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
  <WrapPanel>
    <Button x:Name="AuRun" Content="▶  Ejecutar auditoría completa" Style="{DynamicResource AccentButton}" Padding="16,8"/>
    <Button x:Name="AuFixAll" Content="Corregir automáticamente los fallos" IsEnabled="False"/>
    <Button x:Name="AuHtml" Content="Informe HTML / PDF" IsEnabled="False"/>
    <Button x:Name="AuCsv" Content="Exportar CSV" IsEnabled="False"/>
  </WrapPanel>
  <Border Grid.Row="1" Background="#0A1724" BorderBrush="#16405E" BorderThickness="1" CornerRadius="10" Padding="16" Margin="0,4,0,8">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border x:Name="AuGradeBox" Width="86" Height="86" CornerRadius="12" Background="#0E2234" Margin="0,0,18,0">
        <TextBlock x:Name="AuGrade" Text="?" FontSize="46" FontWeight="Bold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <StackPanel Grid.Column="1" VerticalAlignment="Center">
        <TextBlock x:Name="AuScore" FontSize="20" FontWeight="SemiBold" Text="Auditoría de seguridad de Windows"/>
        <ProgressBar x:Name="AuBar" Height="8" Maximum="100" Width="520" HorizontalAlignment="Left" Margin="0,8,0,8" Background="#050A12" Foreground="#22D3EE"/>
        <TextBlock x:Name="AuCounts" Foreground="#A9C4D6" TextWrapping="Wrap"
                   Text="Revisa unos 70 puntos: actualizaciones, cifrado, antivirus, firewall, red, cuentas, credenciales, persistencia de malware, registros de eventos y privacidad. Es de solo lectura: no cambia nada. Tarda entre 20 y 60 segundos."/>
        <TextBlock x:Name="AuWhen" Foreground="#6E8CA3" FontSize="11" Margin="0,4,0,0"/>
      </StackPanel>
    </Grid>
  </Border>
  <WrapPanel Grid.Row="2" Margin="0,0,0,6">
    <TextBlock Text="Mostrar:" VerticalAlignment="Center" Margin="0,0,8,0"/>
    <CheckBox x:Name="AuFCrit" Content="Crítico" IsChecked="True" Margin="0,0,12,0" Foreground="#F87171"/>
    <CheckBox x:Name="AuFHigh" Content="Alto" IsChecked="True" Margin="0,0,12,0" Foreground="#FB923C"/>
    <CheckBox x:Name="AuFMed" Content="Medio" IsChecked="True" Margin="0,0,12,0" Foreground="#FBBF24"/>
    <CheckBox x:Name="AuFLow" Content="Bajo" IsChecked="True" Margin="0,0,12,0" Foreground="#C4B5FD"/>
    <CheckBox x:Name="AuFInfo" Content="Informativo" IsChecked="True" Margin="0,0,12,0" Foreground="#60A5FA"/>
    <CheckBox x:Name="AuFPass" Content="Correcto" IsChecked="True" Margin="0,0,12,0" Foreground="#4ADE80"/>
    <CheckBox x:Name="AuFNA" Content="No aplica" IsChecked="False" Margin="0,0,18,0" Foreground="#6E8CA3"/>
    <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="0,0,6,0"/>
    <TextBox x:Name="AuSearch" Width="200"/>
  </WrapPanel>
  <Grid Grid.Row="3">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*" MinWidth="300"/><ColumnDefinition Width="6"/><ColumnDefinition Width="440" MinWidth="260"/></Grid.ColumnDefinitions>
    <DataGrid x:Name="AuGrid" SelectionMode="Single">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="" Width="30" SortMemberPath="Rank">
          <DataGridTemplateColumn.CellTemplate><DataTemplate>
            <TextBlock Text="{Binding Icon}" Foreground="{Binding Color}" FontWeight="Bold" HorizontalAlignment="Center"/>
          </DataTemplate></DataGridTemplateColumn.CellTemplate>
        </DataGridTemplateColumn>
        <DataGridTemplateColumn Header="Estado" Width="90" SortMemberPath="Rank">
          <DataGridTemplateColumn.CellTemplate><DataTemplate>
            <TextBlock Text="{Binding StatusText}" Foreground="{Binding Color}" FontWeight="SemiBold"/>
          </DataTemplate></DataGridTemplateColumn.CellTemplate>
        </DataGridTemplateColumn>
        <DataGridTextColumn Header="Categoría" Binding="{Binding Category}" Width="170"/>
        <DataGridTextColumn Header="Comprobación" Binding="{Binding Name}" Width="3*"/>
        <DataGridTextColumn Header="Resultado" Binding="{Binding Value}" Width="2*"/>
      </DataGrid.Columns>
    </DataGrid>
    <GridSplitter Grid.Column="1" HorizontalAlignment="Stretch" Background="#050A12"/>
    <Border Grid.Column="2" Background="#0A1724" BorderBrush="#16405E" BorderThickness="1" CornerRadius="8">
      <ScrollViewer VerticalScrollBarVisibility="Auto">
        <StackPanel Margin="14">
          <TextBlock x:Name="AuDTitle" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap" Text="Ejecuta la auditoría y selecciona una comprobación para ver su explicación."/>
          <TextBlock x:Name="AuDStatus" FontWeight="Bold" Margin="0,6,0,0"/>
          <TextBlock x:Name="AuDCat" Foreground="#6E8CA3" FontSize="11" Margin="0,2,0,10"/>
          <TextBlock Text="RESULTADO" Foreground="#22D3EE" FontSize="11" FontWeight="Bold"/>
          <TextBlock x:Name="AuDValue" TextWrapping="Wrap" Margin="0,2,0,12"/>
          <TextBlock Text="¿QUÉ ES Y POR QUÉ IMPORTA?" Foreground="#22D3EE" FontSize="11" FontWeight="Bold"/>
          <TextBlock x:Name="AuDDesc" TextWrapping="Wrap" Margin="0,2,0,12" LineHeight="19"/>
          <TextBlock x:Name="AuDDetailH" Text="DETALLE" Foreground="#22D3EE" FontSize="11" FontWeight="Bold"/>
          <TextBox x:Name="AuDDetail" IsReadOnly="True" TextWrapping="Wrap" FontFamily="Cascadia Mono, Consolas" FontSize="11"
                   MaxHeight="220" VerticalScrollBarVisibility="Auto" Margin="0,2,0,12" Background="#050A12"/>
          <TextBlock x:Name="AuDRemH" Text="CÓMO CORREGIRLO" Foreground="#22D3EE" FontSize="11" FontWeight="Bold"/>
          <TextBlock x:Name="AuDRem" TextWrapping="Wrap" Margin="0,2,0,12" LineHeight="19"/>
          <WrapPanel>
            <Button x:Name="AuDFix" Content="Corregir automáticamente" Style="{DynamicResource AccentButton}" Visibility="Collapsed"/>
            <Button x:Name="AuDRecheck" Content="Volver a comprobar" Visibility="Collapsed"/>
          </WrapPanel>
          <TextBlock x:Name="AuDFixNote" Foreground="#6E8CA3" FontSize="11" TextWrapping="Wrap"/>
        </StackPanel>
      </ScrollViewer>
    </Border>
  </Grid>
</Grid>
'@
$AuRoot = [Windows.Markup.XamlReader]::Parse($auXaml)
$AuUI = @{}
foreach ($m in [regex]::Matches($auXaml, 'x:Name="([^"]+)"')) { $AuUI[$m.Groups[1].Value] = $AuRoot.FindName($m.Groups[1].Value) }
$Script:AuditRows = @()
$Script:AuditCurrent = $null
$Script:AuditColors = @{ 'Crítico' = '#F87171'; 'Alto' = '#FB923C'; 'Medio' = '#FBBF24'; 'Bajo' = '#C4B5FD'; Pass = '#4ADE80'; Info = '#60A5FA'; NA = '#6E8CA3'; Error = '#F472B6' }
$Script:AuditUiActions = @{ OpenWU = 'ms-settings:windowsupdate'; BitLocker = 'control.exe|/name Microsoft.BitLockerDriveEncryption'; TamperSettings = 'windowsdefender://threatsettings' }

function ConvertTo-WXAuditRow($r) {
    $o = New-Object WXAuditResult
    foreach ($p in 'Id', 'Category', 'Name', 'Severity', 'Status', 'Value', 'Detail', 'Description', 'Remediation', 'Fix') { $o.$p = [string]$r.$p }
    $o.Order = [int]$r.Order
    switch ($o.Status) {
        'Pass'  { $o.StatusText = 'Correcto'; $o.Icon = '✔'; $o.Color = $Script:AuditColors.Pass; $o.Rank = 6 }
        'Fail'  { $o.StatusText = $o.Severity; $o.Icon = $(if ($o.Severity -in 'Crítico', 'Alto') { '✖' } else { '⚠' }); $o.Color = $Script:AuditColors[$o.Severity]
                  $o.Rank = @{ 'Crítico' = 0; 'Alto' = 1; 'Medio' = 2; 'Bajo' = 3 }[$o.Severity] }
        'Info'  { $o.StatusText = 'Info'; $o.Icon = 'ℹ'; $o.Color = $Script:AuditColors.Info; $o.Rank = 5 }
        'NA'    { $o.StatusText = 'No aplica'; $o.Icon = '–'; $o.Color = $Script:AuditColors.NA; $o.Rank = 7 }
        default { $o.StatusText = 'Error'; $o.Icon = '!'; $o.Color = $Script:AuditColors.Error; $o.Rank = 4 }
    }
    $o
}

function Update-WXAuditView {
    $q = $AuUI.AuSearch.Text.Trim()
    $show = @{
        'Crítico' = $AuUI.AuFCrit.IsChecked -eq $true; 'Alto' = $AuUI.AuFHigh.IsChecked -eq $true
        'Medio' = $AuUI.AuFMed.IsChecked -eq $true; 'Bajo' = $AuUI.AuFLow.IsChecked -eq $true
    }
    $rows = @($Script:AuditRows | Where-Object {
        $row = $_   # dentro del switch, $_ pasa a ser el valor evaluado
        $ok = switch ($row.Status) {
            'Fail' { $show[$row.Severity] } 'Pass' { $AuUI.AuFPass.IsChecked -eq $true } 'Info' { $AuUI.AuFInfo.IsChecked -eq $true }
            'NA' { $AuUI.AuFNA.IsChecked -eq $true } default { $true }
        }
        $ok -and (-not $q -or $_.Name -like "*$q*" -or $_.Category -like "*$q*" -or $_.Value -like "*$q*" -or $_.Description -like "*$q*")
    } | Sort-Object Rank, Order)
    $AuUI.AuGrid.ItemsSource = $rows
    if (-not $Script:AuditRows.Count) { return }
    $sc = Get-WXAuditScore $Script:AuditRows
    $gc = @{ A = '#16A34A'; B = '#65A30D'; C = '#CA8A04'; D = '#EA580C'; F = '#DC2626' }[$sc.Grade]
    $AuUI.AuGrade.Text = $sc.Grade
    $AuUI.AuGradeBox.Background = New-WXBrush $gc
    $AuUI.AuBar.Value = $sc.Percent
    $AuUI.AuBar.Foreground = New-WXBrush $gc
    $verdict = switch ($sc.Grade) { 'A' { 'Excelente' } 'B' { 'Bueno' } 'C' { 'Mejorable' } 'D' { 'Deficiente' } default { 'Inseguro' } }
    $AuUI.AuScore.Text = "Puntuación de seguridad: $($sc.Percent) / 100  ·  $verdict"
    $n = { param($st, $sev) @($Script:AuditRows | Where-Object { $_.Status -eq $st -and (-not $sev -or $_.Severity -eq $sev) }).Count }
    $AuUI.AuCounts.Text = "✖ Críticos: $(& $n 'Fail' 'Crítico')    ✖ Altos: $(& $n 'Fail' 'Alto')    ⚠ Medios: $(& $n 'Fail' 'Medio')    ⚠ Bajos: $(& $n 'Fail' 'Bajo')    ✔ Correctos: $(& $n 'Pass')    ℹ Info: $(& $n 'Info')" +
        $(if ($sc.Critical) { "`nHay fallos CRÍTICOS: corrígelos primero (aparecen al principio de la lista)." } else { '' })
    $fixable = @($Script:AuditRows | Where-Object { $_.Status -eq 'Fail' -and $_.Fix -and $_.Fix -notlike 'action:*' })
    $AuUI.AuFixAll.IsEnabled = $fixable.Count -gt 0
    $AuUI.AuFixAll.Content = "Corregir automáticamente ($($fixable.Count))"
    $AuUI.AuHtml.IsEnabled = $true; $AuUI.AuCsv.IsEnabled = $true
}

function Show-WXAuditDetail($r) {
    $Script:AuditCurrent = $r
    if (-not $r) { return }
    $AuUI.AuDTitle.Text = $r.Name
    $AuUI.AuDStatus.Text = "$($r.Icon)  $(if ($r.Status -eq 'Fail') { "Fallo de gravedad $($r.Severity)" } else { $r.StatusText })"
    $AuUI.AuDStatus.Foreground = New-WXBrush $r.Color
    $AuUI.AuDCat.Text = "$($r.Category)  ·  gravedad si falla: $($r.Severity)"
    $AuUI.AuDValue.Text = $r.Value
    $AuUI.AuDDesc.Text = $r.Description
    $hasDetail = [bool]$r.Detail
    $AuUI.AuDDetail.Text = $r.Detail
    foreach ($e in $AuUI.AuDDetail, $AuUI.AuDDetailH) { $e.Visibility = if ($hasDetail) { 'Visible' } else { 'Collapsed' } }
    $AuUI.AuDRem.Text = $r.Remediation
    $AuUI.AuDRecheck.Visibility = 'Visible'
    $canFix = $r.Status -eq 'Fail' -and $r.Fix
    $AuUI.AuDFix.Visibility = if ($canFix) { 'Visible' } else { 'Collapsed' }
    $AuUI.AuDFixNote.Text = ''
    if ($canFix) {
        if ($r.Fix -like 'action:*') {
            $a = $r.Fix.Substring(7)
            $AuUI.AuDFixNote.Text = if ($Script:AuditUiActions.ContainsKey($a)) { 'Abre la pantalla de Windows donde se corrige.' } else { 'Se aplica directamente (con copia de seguridad del registro si lo modifica).' }
        } else {
            $t = Get-WXTweaks | Where-Object { $_.Id -eq $r.Fix } | Select-Object -First 1
            if ($t) { $AuUI.AuDFixNote.Text = "Aplica el ajuste de WinX «$($t.Name)» (pestaña $($t.Category)). Se puede deshacer desde allí." }
        }
    }
}

function Start-WXAudit {
    param([string[]]$Ids)
    $title = if ($Ids) { 'Volver a comprobar' } else { 'Auditoría de seguridad' }
    if (-not $Ids) { $AuUI.AuScore.Text = 'Auditando el sistema... (20-60 segundos)'; $AuUI.AuBar.IsIndeterminate = $true }
    Start-WXJob -Title $title -Arguments @{ Ids = $Ids } -Context @{ Partial = [bool]$Ids } -Action {
        param($A)
        if ($A.Ids) { Invoke-WXSecurityAudit -Ids $A.Ids } else { Invoke-WXSecurityAudit }
    } -OnComplete {
        param($out, $ctx)
        $AuUI.AuBar.IsIndeterminate = $false
        $new = @($out | Where-Object { $_.Id } | ForEach-Object { ConvertTo-WXAuditRow $_ })
        if ($ctx.Partial) {
            $map = @{}; foreach ($n in $new) { $map[$n.Id] = $n }
            $Script:AuditRows = @($Script:AuditRows | ForEach-Object { if ($map.ContainsKey($_.Id)) { $map[$_.Id] } else { $_ } })
        } else {
            $Script:AuditRows = $new
            $AuUI.AuWhen.Text = "Última auditoría: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss')  ·  $($new.Count) comprobaciones"
        }
        Update-WXAuditView
        if ($Script:AuditCurrent) { Show-WXAuditDetail (@($Script:AuditRows | Where-Object { $_.Id -eq $Script:AuditCurrent.Id })[0]) }
        $sc = Get-WXAuditScore $Script:AuditRows
        if (-not $ctx.Partial) { Write-WXLog "Auditoría: $($sc.Percent)/100 (nota $($sc.Grade)), $(@($Script:AuditRows | Where-Object { $_.Status -eq 'Fail' }).Count) problemas." 'OK' }
    }
}

function Invoke-WXAuditFix($r) {
    if (-not $r -or -not $r.Fix) { return }
    if ($r.Fix -like 'action:*') {
        $a = $r.Fix.Substring(7)
        if ($Script:AuditUiActions.ContainsKey($a)) {
            $parts = $Script:AuditUiActions[$a] -split '\|', 2
            if ($parts.Count -gt 1) { Start-Process $parts[0] -ArgumentList $parts[1] } else { Start-Process $parts[0] }
            return
        }
        if (-not (Confirm-WX "Corrección: $($r.Name)`n`n$($r.Remediation)`n`n¿Aplicarla ahora?")) { return }
        Start-WXJob -Title "Corregir: $($r.Name)" -Arguments @{ Name = $a } -Context @{ Id = $r.Id } -Action { param($A) Invoke-WXAuditAction $A.Name } -OnComplete { param($out, $ctx) Start-WXAudit -Ids @($ctx.Id) }
        return
    }
    $t = @(Get-WXTweaks | Where-Object { $_.Id -eq $r.Fix })
    if ($t.Count) { Invoke-WXTweaks -Tweaks $t -Title "Corregir: $($r.Name)" -Category 'Auditoría' -RerunAudit @($r.Id) }
}

$AuUI.AuRun.Add_Click({ Start-WXAudit })
$AuUI.AuGrid.Add_SelectionChanged({ $r = $AuUI.AuGrid.SelectedItem; if ($r) { Show-WXAuditDetail $r } })
$AuUI.AuDFix.Add_Click({ Invoke-WXAuditFix $Script:AuditCurrent })
$AuUI.AuDRecheck.Add_Click({ if ($Script:AuditCurrent) { Start-WXAudit -Ids @($Script:AuditCurrent.Id) } })
foreach ($cb in $AuUI.AuFCrit, $AuUI.AuFHigh, $AuUI.AuFMed, $AuUI.AuFLow, $AuUI.AuFInfo, $AuUI.AuFPass, $AuUI.AuFNA) { $cb.Add_Click({ Update-WXAuditView }) }
$AuUI.AuSearch.Add_TextChanged({ Update-WXAuditView })
$AuUI.AuFixAll.Add_Click({
    $rows = @($Script:AuditRows | Where-Object { $_.Status -eq 'Fail' -and $_.Fix -and $_.Fix -notlike 'action:*' })
    $ids = @($rows | ForEach-Object { $_.Fix } | Select-Object -Unique)
    $tw = @(Get-WXTweaks | Where-Object { $ids -contains $_.Id })
    $manual = @($Script:AuditRows | Where-Object { $_.Status -eq 'Fail' -and $_.Fix -like 'action:*' }).Count
    if ($manual) { Show-WXMsg "Se aplicarán $($tw.Count) correcciones automáticas (ajustes reversibles de WinX).`n`nOtras $manual correcciones (actualizaciones, BitLocker, análisis...) se hacen una a una desde el panel de detalle." }
    Invoke-WXTweaks -Tweaks $tw -Title 'Corregir fallos de la auditoría' -Category 'Auditoría' -RerunAudit @($rows | ForEach-Object { $_.Id })
})
$AuUI.AuHtml.Add_Click({
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'Informe HTML (*.html)|*.html'
    $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
    $dlg.FileName = ('Auditoria_{0}_{1:yyyyMMdd_HHmm}.html' -f $env:COMPUTERNAME, (Get-Date))
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    try {
        Export-WXAuditHtml -Results $Script:AuditRows -Path $dlg.FileName | Out-Null
        Write-WXLog "Informe guardado: $($dlg.FileName)  (desde el navegador puedes imprimirlo o guardarlo como PDF)" 'OK'
        Start-Process $dlg.FileName
    } catch { Show-WXMsg "No se pudo generar el informe: $($_.Exception.Message)" 'Error' }
})
$AuUI.AuCsv.Add_Click({
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'CSV (*.csv)|*.csv'
    $dlg.FileName = ('Auditoria_{0}_{1:yyyyMMdd_HHmm}.csv' -f $env:COMPUTERNAME, (Get-Date))
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    $Script:AuditRows | Sort-Object Order | Select-Object Category, Name, StatusText, Severity, Value, Detail, Description, Remediation |
        Export-Csv -LiteralPath $dlg.FileName -NoTypeInformation -Encoding UTF8 -Delimiter ';'
    Write-WXLog "Auditoría exportada a $($dlg.FileName)" 'OK'
})

# =====================================================================
#  SUBPESTAÑAS DE INVESTIGACIÓN (dentro de Auditoría)
#  Constructor genérico: barra de acciones, filtros, búsqueda, tabla y
#  panel de detalle con la explicación de cada fila.
# =====================================================================
$Script:DataTabs = @{}
$Script:DetailLabels = @{
    UltimoInicio = 'Último inicio de sesión'; PwdCambiada = 'Contraseña cambiada'; Categoria = 'Categoría'; Ubicacion = 'Ubicación'
    Descripcion = 'Descripción'; Primera = 'Primera conexión'; Ultima = 'Última conexión'; Desconexion = 'Última desconexión'; Serie = 'Número de serie'
    PID = 'Id de proceso'; Admin = 'Administrador'
}

function New-WXDataTab {
    param(
        [string]$Key, [string]$Header, [string]$Intro, [object[]]$Columns, [string]$Loader,
        [switch]$Days, [object[]]$Filters = @(), [object[]]$Buttons = @(), [scriptblock]$RowFilter, [scriptblock]$Summary, [int]$DetailWidth = 400,
        # Columna con la barra de progreso real de cada fila (instalaciones y actualizaciones)
        [switch]$Progress
    )
    $cols = @(foreach ($c in $Columns) { '<DataGridTextColumn Header="{0}" Binding="{{Binding {1}}}" Width="{2}" MinWidth="{3}"/>' -f [Security.SecurityElement]::Escape($c.H), $c.B, $(if ($c.W) { $c.W } else { '*' }), $(if ($c.M) { $c.M } else { 40 }) })
    if ($Progress) {
        $pcol = @'
<DataGridTemplateColumn Header="Progreso" Width="170" MinWidth="160">
          <DataGridTemplateColumn.CellTemplate><DataTemplate>
            <Grid Visibility="{Binding Prog.Shown, Mode=OneWay}" Margin="1,3" Height="16">
              <ProgressBar Minimum="0" Maximum="100" Value="{Binding Prog.Value, Mode=OneWay}" IsIndeterminate="{Binding Prog.Indeterminate, Mode=OneWay}" Foreground="{Binding Prog.Fill, Mode=OneWay}"/>
              <TextBlock Text="{Binding Prog.Text, Mode=OneWay}" FontSize="10" FontFamily="Cascadia Mono, Consolas" Foreground="#E6F7FF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
          </DataTemplate></DataGridTemplateColumn.CellTemplate>
        </DataGridTemplateColumn>
'@
        $at = [Math]::Max(0, $cols.Count - 1)   # antes de la última columna (Detalle)
        $cols = @($cols[0..($at - 1)]) + @($pcol) + @($cols[$at..($cols.Count - 1)])
    }
    $xaml = @"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
  <WrapPanel x:Name="Bar"/>
  <WrapPanel x:Name="Flt" Grid.Row="1" Margin="0,2,0,6">
    <TextBlock Text="Buscar:" VerticalAlignment="Center" Margin="0,0,6,0"/>
    <TextBox x:Name="Search" Width="220" Margin="0,0,16,0"/>
  </WrapPanel>
  <TextBlock x:Name="Info" Grid.Row="2" Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,6"/>
  <Grid Grid.Row="3">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*" MinWidth="300"/><ColumnDefinition Width="6"/><ColumnDefinition Width="$DetailWidth" MinWidth="220"/></Grid.ColumnDefinitions>
    <DataGrid x:Name="Grid" SelectionMode="Single" EnableRowVirtualization="True">
      <DataGrid.Columns>
        <DataGridTemplateColumn Header="" Width="22" SortMemberPath="Sev">
          <DataGridTemplateColumn.CellTemplate><DataTemplate>
            <TextBlock Text="●" Foreground="{Binding Color}" HorizontalAlignment="Center"/>
          </DataTemplate></DataGridTemplateColumn.CellTemplate>
        </DataGridTemplateColumn>
        $($cols -join "`n        ")
      </DataGrid.Columns>
    </DataGrid>
    <GridSplitter Grid.Column="1" HorizontalAlignment="Stretch" Background="#050A12"/>
    <TextBox x:Name="Detail" Grid.Column="2" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
             VerticalContentAlignment="Top" FontSize="12" Background="#0A1724" Padding="10"
             Text="Selecciona una fila para ver su explicación."/>
  </Grid>
</Grid>
"@
    $root = [Windows.Markup.XamlReader]::Parse($xaml)
    $st = @{
        Key = $Key; Header = $Header; Intro = $Intro; Root = $root; Loader = $Loader; UseDays = [bool]$Days; DaysValue = 7
        Grid = $root.FindName('Grid'); Detail = $root.FindName('Detail'); Info = $root.FindName('Info'); Search = $root.FindName('Search')
        Bar = $root.FindName('Bar'); Flt = $root.FindName('Flt'); Rows = @(); Filters = @{}; RowFilter = $RowFilter; Summary = $Summary
        Loaded = $false; Loading = $false; Extra = @{}; Progress = [bool]$Progress
    }
    $st.Info.Text = $Intro
    $Script:DataTabs[$Key] = $st

    # Botones (el primero siempre es Actualizar)
    $refresh = New-WXButton 'Actualizar' {
        if ($this.Tag -eq 'updates') { $Global:WXSync.UpdSummary = $null }   # pulsar Actualizar siempre busca de nuevo
        Start-WXDataLoad $Script:DataTabs[$this.Tag]
    } 'AccentButton' -Tag $Key
    [void]$st.Bar.Children.Add($refresh)
    foreach ($b in $Buttons) {
        $btn = New-WXButton $b.Text {
            $s = $Script:DataTabs[$this.Tag.Key]
            $row = $s.Grid.SelectedItem
            if ($this.Tag.NeedRow -and -not $row) { Show-WXMsg 'Selecciona primero una fila de la lista.'; return }
            & $this.Tag.Action $s $row
        } $b.Style -ToolTip $b.Tip -Tag @{ Key = $Key; Action = $b.Action; NeedRow = [bool]$b.NeedRow }
        [void]$st.Bar.Children.Add($btn)
    }
    # Periodo
    if ($Days) {
        [void]$st.Flt.Children.Add((New-WXText 'Periodo:' -Muted))
        $st.Flt.Children[$st.Flt.Children.Count - 1].Margin = '0,3,6,0'
        foreach ($d in 1, 7, 30) {
            $rb = New-Object System.Windows.Controls.RadioButton
            $rb.Content = @{ 1 = 'Últimas 24 h'; 7 = '7 días'; 30 = '30 días' }[$d]; $rb.GroupName = "days-$Key"; $rb.Margin = '0,0,12,0'
            $rb.IsChecked = ($d -eq 7); $rb.Tag = "$Key|$d"; $rb.VerticalAlignment = 'Center'
            $rb.Add_Checked({ $k, $v = $this.Tag -split '\|'; $s = $Script:DataTabs[$k]; $s.DaysValue = [int]$v; if ($s.Loaded) { Start-WXDataLoad $s } })
            [void]$st.Flt.Children.Add($rb)
        }
    }
    # Filtros
    foreach ($f in $Filters) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = $f.Text; $cb.IsChecked = [bool]$f.Checked; $cb.Margin = '0,0,14,0'; $cb.Tag = "$Key|$($f.Name)"
        if ($f.Tip) { $cb.ToolTip = $f.Tip }
        $st.Filters[$f.Name] = [bool]$f.Checked
        $cb.Add_Click({ $k, $n = $this.Tag -split '\|'; $s = $Script:DataTabs[$k]; $s.Filters[$n] = ($this.IsChecked -eq $true); Update-WXDataView $s })
        [void]$st.Flt.Children.Add($cb)
    }
    $st.Search.Tag = $Key
    $st.Search.Add_TextChanged({ Update-WXDataView $Script:DataTabs[$this.Tag] })
    $st.Grid.Tag = $Key
    $st.Grid.Add_SelectionChanged({ Show-WXDataDetail $Script:DataTabs[$this.Tag] })

    $tab = New-Object System.Windows.Controls.TabItem
    $tab.Header = $Header; $tab.Content = $root; $tab.Tag = $Key
    $st.Tab = $tab
    $tab
}

function Update-WXDataView($st) {
    $q = $st.Search.Text.Trim()
    $rf = $st.RowFilter; $flt = $st.Filters
    $rows = @($st.Rows | Where-Object { (-not $rf -or (& $rf $_ $flt)) -and (-not $q -or $_._q -like "*$q*") })
    $st.Grid.ItemsSource = $rows
    if (-not $st.Loaded) { return }
    $sum = if ($st.Summary) { try { & $st.Summary $st.Rows } catch { '' } } else { '' }
    $st.Info.Text = "$($rows.Count) de $($st.Rows.Count) elementos" + $(if ($st.UseDays) { " · últimos $($st.DaysValue) día(s)" } else { '' }) + $(if ($sum) { "  ·  $sum" } else { '' })
}

function Show-WXDataDetail($st) {
    $r = $st.Grid.SelectedItem
    if (-not $r) { return }
    $lines = foreach ($p in $r.PSObject.Properties) {
        if ($p.Name -in 'Color', 'Sev', 'Explicacion', '_q', 'Mensaje', 'Sistema', 'Fallo', 'Prog' -or $p.Name -cmatch '^X[A-Z]') { continue }
        if ("$($p.Value)" -ne '') { '{0}: {1}' -f $(if ($Script:DetailLabels.ContainsKey($p.Name)) { $Script:DetailLabels[$p.Name] } else { $p.Name }), $p.Value }
    }
    $txt = ($lines -join "`n") + "`n`n── QUÉ SIGNIFICA ──`n" + $r.Explicacion
    if ($r.PSObject.Properties['Mensaje'] -and $r.Mensaje) { $txt += "`n`n── MENSAJE COMPLETO DEL EVENTO ──`n" + $r.Mensaje }
    $st.Detail.Text = $txt
}

function Start-WXDataLoad($st) {
    if ($st.Loading) { return }
    $st.Loading = $true
    $st.Info.Text = "Cargando $($st.Header.ToLower())..."
    $args2 = @{}
    if ($st.UseDays) { $args2.Days = $st.DaysValue }
    foreach ($k in $st.Extra.Keys) { $args2[$k] = $st.Extra[$k] }
    Start-WXJob -Background -Title "Cargar: $($st.Header)" -Arguments @{ Fn = $st.Loader; P = $args2 } -Context @{ Key = $st.Key } -Action {
        param($A)
        $p = $A.P
        foreach ($r in @(& $A.Fn @p)) {
            if (-not $r) { continue }
            $r | Add-Member -NotePropertyName _q -NotePropertyValue ((@($r.PSObject.Properties | Where-Object { $_.Name -notin 'Explicacion', 'Mensaje', 'Color' } | ForEach-Object { "$($_.Value)" })) -join ' ') -Force
            $r
        }
    } -OnComplete {
        param($out, $ctx)
        $s = $Script:DataTabs[$ctx.Key]
        $s.Loading = $false; $s.Loaded = $true
        $s.Rows = @($out | Where-Object { $_ -and $_.PSObject.Properties['_q'] })
        if ($s.Progress) {
            foreach ($r in $s.Rows) {
                $pr = [WXProgress]::new()   # sin envoltorio de PowerShell: si no, la tabla no recibe los avisos de cambio
                $r | Add-Member -NotePropertyName Prog -NotePropertyValue $pr -Force
                $k = "$($r.XKind)|$($r.XId)"
                if ($Global:WXSync.Progress.ContainsKey($k) -and $Global:WXSync.Progress[$k].State -in 'queued', 'run') { Set-WXProgressView $pr $Global:WXSync.Progress[$k] }
            }
        }
        Update-WXDataView $s
    }
}

# ---------- Acciones reutilizables ----------
function Open-WXLocation([string]$Path) {
    if (-not $Path) { Show-WXMsg 'Este elemento no tiene un archivo asociado.'; return }
    if (Test-Path -LiteralPath $Path) { Start-Process explorer.exe "/select,`"$Path`"" } else { Show-WXMsg "No existe:`n$Path" }
}
function Start-WXDefenderFileScan([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { Show-WXMsg 'No hay un archivo que analizar.'; return }
    Start-WXJob -Title "Analizar con Defender: $(Split-Path $Path -Leaf)" -Arguments @{ Path = $Path } -Action {
        param($A)
        $before = @(Get-MpThreatDetection -ErrorAction SilentlyContinue).Count
        Start-MpScan -ScanType CustomScan -ScanPath $A.Path -ErrorAction Stop
        $after = @(Get-MpThreatDetection -ErrorAction SilentlyContinue).Count
        if ($after -gt $before) { Write-WXLog "¡Defender ha detectado una amenaza en $($A.Path)! Revisa Seguridad de Windows > Historial de protección." 'ERROR' }
        else { Write-WXLog "Análisis de $($A.Path): sin amenazas detectadas." 'OK' }
    }
}

# ---------- 1. Inicios de sesión ----------
$tabLogons = New-WXDataTab -Key 'logons' -Header 'Inicios de sesión' -Loader 'Get-WXLogonEvents' -Days -DetailWidth 380 `
    -Intro 'Quién ha entrado en el equipo, cuándo, cómo (teclado, red, Escritorio remoto...) y desde dónde, además de los intentos fallidos. Requiere que la auditoría de inicios de sesión esté activa (Blindaje > Auditoría de seguridad recomendada).' `
    -Columns @(
        @{ H = 'Fecha'; B = 'Fecha'; W = '140' }, @{ H = 'Evento'; B = 'Evento'; W = '190' }, @{ H = 'Usuario'; B = 'Usuario'; W = '2*' },
        @{ H = 'Tipo'; B = 'Tipo'; W = '140' }, @{ H = 'Origen'; B = 'Origen'; W = '2*' }, @{ H = 'Detalle'; B = 'Detalle'; W = '2*' }) `
    -Filters @(
        @{ Name = 'HideSystem'; Text = 'Ocultar cuentas del sistema y servicios'; Checked = $true },
        @{ Name = 'OnlyFail'; Text = 'Solo fallidos y bloqueos'; Checked = $false },
        @{ Name = 'HidePriv'; Text = 'Ocultar eventos de privilegios'; Checked = $true; Tip = 'El evento 4672 aparece en cada inicio de un administrador y genera mucho ruido.' }) `
    -RowFilter { param($r, $f) (-not $f.HideSystem -or -not $r.Sistema) -and (-not $f.OnlyFail -or $r.Fallo -or $r.XId -eq 4740) -and (-not $f.HidePriv -or $r.XId -ne 4672) } `
    -Summary {
        param($rows)
        $ok = @($rows | Where-Object { $_.XId -eq 4624 -and -not $_.Sistema }).Count
        $bad = @($rows | Where-Object { $_.Fallo })
        $top = ($bad | Group-Object XIp | Where-Object { $_.Name -and $_.Name -ne '-' } | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', '
        if (-not $rows.Count) { return 'Sin eventos: la auditoría de inicios de sesión puede estar desactivada.' }
        "$ok inicios de usuario correctos · $($bad.Count) fallidos" + $(if ($top) { " · más intentos desde: $top" } else { '' })
    } `
    -Buttons @(
        @{ Text = 'Información de la IP'; NeedRow = $true; Tip = 'Abre ipinfo.io en el navegador con la IP de origen'; Action = { param($s, $r)
            $ip = "$($r.XIp)"; if (-not $ip -or $ip -in '-', '::1', '127.0.0.1' -or (Get-WXAddressScope $ip) -ne 'Internet') { Show-WXMsg 'Esta fila no tiene una IP pública de origen.'; return }
            Start-Process "https://ipinfo.io/$ip" } },
        @{ Text = 'Bloquear IP en el firewall'; NeedRow = $true; Style = 'DangerButton'; Action = { param($s, $r) Invoke-WXBlockIp "$($r.XIp)" } },
        @{ Text = 'Visor de eventos'; Action = { param($s, $r) Start-Process eventvwr.msc -ArgumentList '/c:Security' } }
    )

function Invoke-WXBlockIp([string]$Ip) {
    if (-not $Ip -or $Ip -in '-', '::1', '127.0.0.1', '0.0.0.0', '::') { Show-WXMsg 'Esta fila no tiene una IP remota.'; return }
    if (-not (Confirm-WX "Se crearán dos reglas de firewall que bloquean TODO el tráfico entrante y saliente con:`n`n$Ip`n`nPodrás quitarlas en wf.msc (reglas que empiezan por 'WinX: bloquear'). ¿Continuar?")) { return }
    try {
        New-NetFirewallRule -DisplayName "WinX: bloquear $Ip (entrada)" -Direction Inbound -RemoteAddress $Ip -Action Block -ErrorAction Stop | Out-Null
        New-NetFirewallRule -DisplayName "WinX: bloquear $Ip (salida)" -Direction Outbound -RemoteAddress $Ip -Action Block -ErrorAction Stop | Out-Null
        Write-WXLog "IP $Ip bloqueada en el firewall." 'OK'
    } catch { Show-WXMsg "No se pudo crear la regla: $($_.Exception.Message)" 'Error' }
}

# ---------- 2. Cuentas y sesiones ----------
$tabAccounts = New-WXDataTab -Key 'accounts' -Header 'Cuentas y sesiones' -Loader 'Get-WXAccountsInfo' -DetailWidth 360 `
    -Intro 'Todas las cuentas locales (con sus privilegios, último inicio de sesión y avisos) y las sesiones abiertas en este momento.' `
    -Columns @(
        @{ H = 'Categoría'; B = 'Categoria'; W = '150' }, @{ H = 'Nombre'; B = 'Nombre'; W = '2*' }, @{ H = 'Estado'; B = 'Estado'; W = '130' },
        @{ H = 'Admin'; B = 'Admin'; W = '60' }, @{ H = 'Tipo'; B = 'Tipo'; W = '120' }, @{ H = 'Último inicio'; B = 'UltimoInicio'; W = '140' },
        @{ H = 'Contraseña cambiada'; B = 'PwdCambiada'; W = '140' }, @{ H = 'Detalle'; B = 'Detalle'; W = '2*' }) `
    -Summary { param($rows) "$(@($rows | Where-Object { $_.Categoria -eq 'Cuenta local' -and $_.Estado -eq 'Habilitada' }).Count) cuentas habilitadas · $(@($rows | Where-Object { $_.Admin -eq 'Sí' -and $_.Estado -eq 'Habilitada' }).Count) administradoras · $(@($rows | Where-Object { $_.Categoria -like 'Sesión*' }).Count) sesiones abiertas" } `
    -Buttons @(
        @{ Text = 'Deshabilitar cuenta'; NeedRow = $true; Style = 'DangerButton'; Action = { param($s, $r)
            if (-not $r.XUser) { Show-WXMsg 'Selecciona una cuenta local.'; return }
            if ($r.XUser -eq $env:USERNAME) { Show-WXMsg 'No puedes deshabilitar la cuenta con la que has iniciado sesión.'; return }
            if (-not (Confirm-WX "¿Deshabilitar la cuenta '$($r.XUser)'? No podrá iniciar sesión hasta que la habilites de nuevo.")) { return }
            try { Disable-LocalUser -Name $r.XUser -ErrorAction Stop; Write-WXLog "Cuenta $($r.XUser) deshabilitada." 'OK'; Start-WXDataLoad $s } catch { Show-WXMsg $_.Exception.Message 'Error' } } },
        @{ Text = 'Habilitar cuenta'; NeedRow = $true; Action = { param($s, $r)
            if (-not $r.XUser) { Show-WXMsg 'Selecciona una cuenta local.'; return }
            try { Enable-LocalUser -Name $r.XUser -ErrorAction Stop; Write-WXLog "Cuenta $($r.XUser) habilitada." 'OK'; Start-WXDataLoad $s } catch { Show-WXMsg $_.Exception.Message 'Error' } } },
        @{ Text = 'Administrar cuentas (netplwiz)'; Action = { param($s, $r) Start-Process netplwiz.exe } }
    )

# ---------- 3. Conexiones de red ----------
$tabConns = New-WXDataTab -Key 'conns' -Header 'Conexiones de red' -Loader 'Get-WXNetConnections' -DetailWidth 380 `
    -Intro 'Qué programas están conectados a Internet o a tu red y qué puertos están esperando conexiones, con el proceso, sus servicios y su firma digital.' `
    -Columns @(
        @{ H = 'Proceso'; B = 'Proceso'; W = '140' }, @{ H = 'Estado'; B = 'Estado'; W = '100' }, @{ H = 'Prot.'; B = 'Protocolo'; W = '45' },
        @{ H = 'Local'; B = 'Local'; W = '150' }, @{ H = 'Remoto'; B = 'Remoto'; W = '2*' }, @{ H = 'Destino'; B = 'Destino'; W = '90' },
        @{ H = 'Nombre remoto'; B = 'Nombre'; W = '2*' }, @{ H = 'Servicios'; B = 'Servicios'; W = '*' }, @{ H = 'Firma'; B = 'Firma'; W = '2*' }) `
    -Filters @(
        @{ Name = 'Est'; Text = 'Establecidas'; Checked = $true }, @{ Name = 'Lis'; Text = 'Escuchando'; Checked = $true },
        @{ Name = 'Oth'; Text = 'Otros estados'; Checked = $false }, @{ Name = 'NoLoop'; Text = 'Ocultar conexiones internas del equipo'; Checked = $true }) `
    -RowFilter { param($r, $f)
        $ok = switch ($r.XState) { 'Established' { $f.Est } 'Listen' { $f.Lis } default { $f.Oth } }
        $ok -and (-not $f.NoLoop -or $r.Destino -ne 'Este equipo') } `
    -Summary { param($rows)
        "$(@($rows | Where-Object { $_.XState -eq 'Established' -and $_.Destino -eq 'Internet' }).Count) conexiones a Internet · $(@($rows | Where-Object { $_.XState -eq 'Listen' -and $_.Destino -eq 'Cualquiera' }).Count) puertos abiertos a la red · $(@($rows | Where-Object { $_.Avisos }).Count) con avisos" } `
    -Buttons @(
        @{ Text = 'Resolver nombres'; Tip = 'Averigua el nombre de dominio de cada IP de Internet (tarda unos segundos)'; Action = { param($s, $r) $s.Extra.ResolveNames = $true; Start-WXDataLoad $s } },
        @{ Text = 'Información de la IP'; NeedRow = $true; Action = { param($s, $r) if ($r.Destino -ne 'Internet' -or -not $r.XIp) { Show-WXMsg 'Selecciona una conexión con destino Internet.'; return }; Start-Process "https://ipinfo.io/$($r.XIp)" } },
        @{ Text = 'Bloquear IP'; NeedRow = $true; Style = 'DangerButton'; Action = { param($s, $r) Invoke-WXBlockIp "$($r.XIp)" } },
        @{ Text = 'Terminar proceso'; NeedRow = $true; Style = 'DangerButton'; Action = { param($s, $r)
            if ($r.PID -le 4) { Show-WXMsg 'No se puede terminar un proceso del sistema.'; return }
            if (-not (Confirm-WX "¿Terminar el proceso $($r.Proceso) (PID $($r.PID))? Se perderá el trabajo no guardado en ese programa.")) { return }
            try { Stop-Process -Id $r.PID -Force -ErrorAction Stop; Write-WXLog "Proceso $($r.Proceso) terminado." 'OK'; Start-WXDataLoad $s } catch { Show-WXMsg $_.Exception.Message 'Error' } } },
        @{ Text = 'Abrir ubicación'; NeedRow = $true; Action = { param($s, $r) Open-WXLocation $r.XPath } },
        @{ Text = 'Analizar con Defender'; NeedRow = $true; Action = { param($s, $r) Start-WXDefenderFileScan $r.XPath } }
    )

# ---------- 4. Servicios ----------
$tabServices = New-WXDataTab -Key 'services' -Header 'Servicios' -Loader 'Get-WXServicesInfo' -DetailWidth 380 `
    -Intro 'Todos los servicios de Windows y de terceros: estado, tipo de inicio, cuenta con la que se ejecutan, editor (firma digital) y avisos de seguridad.' `
    -Columns @(
        @{ H = 'Nombre'; B = 'Nombre'; W = '2*' }, @{ H = 'Estado'; B = 'Estado'; W = '100' }, @{ H = 'Inicio'; B = 'Inicio'; W = '150' },
        @{ H = 'Cuenta'; B = 'Cuenta'; W = '120' }, @{ H = 'Editor'; B = 'Editor'; W = '2*' }, @{ H = 'Origen'; B = 'Origen'; W = '80' }, @{ H = 'Avisos'; B = 'Avisos'; W = '2*' }) `
    -Filters @(
        @{ Name = 'Third'; Text = 'Solo de terceros'; Checked = $true }, @{ Name = 'Run'; Text = 'Solo en ejecución'; Checked = $false },
        @{ Name = 'Warn'; Text = 'Solo con avisos'; Checked = $false }) `
    -RowFilter { param($r, $f) (-not $f.Third -or -not $r.XMs) -and (-not $f.Run -or $r.Estado -eq 'En ejecución') -and (-not $f.Warn -or $r.Avisos) } `
    -Summary { param($rows) "$(@($rows | Where-Object { $_.Estado -eq 'En ejecución' }).Count) en ejecución · $(@($rows | Where-Object { -not $_.XMs }).Count) de terceros · $(@($rows | Where-Object { $_.Avisos }).Count) con avisos" } `
    -Buttons @(
        @{ Text = 'Iniciar'; NeedRow = $true; Action = { param($s, $r) Start-WXJob -Title "Iniciar $($r.Servicio)" -Arguments @{ N = $r.XName } -Context @{ K = $s.Key } -Action { param($A) Start-Service -Name $A.N -ErrorAction Stop; Write-WXLog "Servicio $($A.N) iniciado." 'OK' } -OnComplete { param($o, $c) Start-WXDataLoad $Script:DataTabs[$c.K] } } },
        @{ Text = 'Detener'; NeedRow = $true; Action = { param($s, $r)
            if (-not (Confirm-WX "¿Detener el servicio '$($r.Nombre)'?")) { return }
            Start-WXJob -Title "Detener $($r.Servicio)" -Arguments @{ N = $r.XName } -Context @{ K = $s.Key } -Action { param($A) Stop-Service -Name $A.N -Force -ErrorAction Stop; Write-WXLog "Servicio $($A.N) detenido." 'OK' } -OnComplete { param($o, $c) Start-WXDataLoad $Script:DataTabs[$c.K] } } },
        @{ Text = 'Deshabilitar'; NeedRow = $true; Style = 'DangerButton'; Action = { param($s, $r)
            if ($r.XMs -and -not (Confirm-WX "'$($r.Nombre)' es un servicio de Microsoft. Deshabilitarlo puede romper funciones de Windows. ¿Seguro?")) { return }
            if (-not $r.XMs -and -not (Confirm-WX "¿Deshabilitar '$($r.Nombre)'? No volverá a arrancar hasta que lo pongas en Manual o Automático.")) { return }
            Start-WXJob -Title "Deshabilitar $($r.Servicio)" -Arguments @{ N = $r.XName } -Context @{ K = $s.Key } -Action { param($A) Set-WXServiceStartup $A.N 'Disabled' } -OnComplete { param($o, $c) Start-WXDataLoad $Script:DataTabs[$c.K] } } },
        @{ Text = 'Poner en Manual'; NeedRow = $true; Action = { param($s, $r) Start-WXJob -Title "Manual: $($r.Servicio)" -Arguments @{ N = $r.XName } -Context @{ K = $s.Key } -Action { param($A) Set-WXServiceStartup $A.N 'Manual' } -OnComplete { param($o, $c) Start-WXDataLoad $Script:DataTabs[$c.K] } } },
        @{ Text = 'Abrir ubicación'; NeedRow = $true; Action = { param($s, $r) Open-WXLocation $r.XPath } },
        @{ Text = 'Analizar con Defender'; NeedRow = $true; Action = { param($s, $r) Start-WXDefenderFileScan $r.XPath } },
        @{ Text = 'services.msc'; Action = { param($s, $r) Start-Process services.msc } }
    )

# ---------- 5. Inicio automático y persistencia ----------
$tabPersist = New-WXDataTab -Key 'persist' -Header 'Inicio y persistencia' -Loader 'Get-WXPersistence' -DetailWidth 380 `
    -Intro 'Todo lo que se ejecuta solo: programas de inicio (registro y carpeta Inicio), tareas programadas, servicios de terceros y técnicas de persistencia que usa el malware (Winlogon, secuestro IFEO, AppInit, suscripciones WMI).' `
    -Columns @(
        @{ H = 'Ubicación'; B = 'Ubicacion'; W = '190' }, @{ H = 'Nombre'; B = 'Nombre'; W = '2*' }, @{ H = 'Estado'; B = 'Estado'; W = '100' },
        @{ H = 'Comando'; B = 'Comando'; W = '3*' }, @{ H = 'Editor'; B = 'Editor'; W = '2*' }, @{ H = 'Avisos'; B = 'Avisos'; W = '2*' }) `
    -Filters @(
        @{ Name = 'HideMs'; Text = 'Ocultar elementos firmados por Microsoft'; Checked = $true }, @{ Name = 'Warn'; Text = 'Solo con avisos'; Checked = $false }) `
    -RowFilter { param($r, $f) (-not $f.HideMs -or -not $r.XMs -or $r.Avisos -or $r.Estado -eq 'MODIFICADO') -and (-not $f.Warn -or $r.Avisos) } `
    -Summary { param($rows) "$(@($rows | Where-Object { $_.Estado -in 'Habilitado', 'Habilitada', 'En ejecución' }).Count) elementos activos · $(@($rows | Where-Object { $_.Avisos }).Count) con avisos · $(@($rows | Where-Object { $_.Sev -eq 0 }).Count) sospechosos" } `
    -Buttons @(
        @{ Text = 'Deshabilitar en el inicio'; NeedRow = $true; Style = 'DangerButton'; Tip = 'Igual que en el Administrador de tareas: no borra nada y se puede volver a habilitar'; Action = { param($s, $r)
            try { Set-WXPersistenceState $r $false; Start-WXDataLoad $s } catch { Show-WXMsg $_.Exception.Message } } },
        @{ Text = 'Habilitar'; NeedRow = $true; Action = { param($s, $r) try { Set-WXPersistenceState $r $true; Start-WXDataLoad $s } catch { Show-WXMsg $_.Exception.Message } } },
        @{ Text = 'Abrir ubicación'; NeedRow = $true; Action = { param($s, $r)
            if ($r.XKind -eq 'Task') { Start-Process taskschd.msc; return }
            if ($r.XPath -and (Test-Path -LiteralPath $r.XPath)) { Open-WXLocation $r.XPath } else { Show-WXMsg "Ubicación:`n$($r.XLoc)" } } },
        @{ Text = 'Analizar con Defender'; NeedRow = $true; Action = { param($s, $r) Start-WXDefenderFileScan $r.XPath } }
    )

# ---------- 6. Actividad y eventos ----------
$tabActivity = New-WXDataTab -Key 'activity' -Header 'Actividad y eventos' -Loader 'Get-WXSecurityActivity' -Days -DetailWidth 400 `
    -Intro 'Línea de tiempo de lo importante: cuentas creadas o modificadas, servicios y tareas instalados, detecciones de Defender, cambios del firewall, conexiones de Escritorio remoto, scripts sospechosos, registros borrados, apagados inesperados, programas instalados y actualizaciones.' `
    -Columns @(
        @{ H = 'Fecha'; B = 'Fecha'; W = '140' }, @{ H = 'Categoría'; B = 'Categoria'; W = '120' }, @{ H = 'Evento'; B = 'Evento'; W = '2*' },
        @{ H = 'Detalle'; B = 'Detalle'; W = '3*' }, @{ H = 'Gravedad'; B = 'Gravedad'; W = '75' }) `
    -Filters @(
        @{ Name = 'Imp'; Text = 'Solo avisos y alertas'; Checked = $false },
        @{ Name = 'NoSw'; Text = 'Ocultar instalaciones y actualizaciones'; Checked = $false }) `
    -RowFilter { param($r, $f) (-not $f.Imp -or $r.Gravedad -ne 'Info') -and (-not $f.NoSw -or $r.Categoria -notin 'Software', 'Actualizaciones') } `
    -Summary { param($rows) "$(@($rows | Where-Object { $_.Gravedad -eq 'Alerta' }).Count) alertas · $(@($rows | Where-Object { $_.Gravedad -eq 'Aviso' }).Count) avisos" } `
    -Buttons @(@{ Text = 'Visor de eventos'; Action = { param($s, $r) Start-Process eventvwr.msc } })

# ---------- 7. Dispositivos USB ----------
$tabUsb = New-WXDataTab -Key 'usb' -Header 'Dispositivos USB' -Loader 'Get-WXUsbHistory' -DetailWidth 340 `
    -Intro 'Memorias USB, discos externos y teléfonos que se han conectado alguna vez a este equipo, con la primera y la última conexión.' `
    -Columns @(
        @{ H = 'Dispositivo'; B = 'Dispositivo'; W = '3*' }, @{ H = 'Tipo'; B = 'Tipo'; W = '170' }, @{ H = 'Conectado'; B = 'Conectado'; W = '80' },
        @{ H = 'Primera conexión'; B = 'Primera'; W = '140' }, @{ H = 'Última conexión'; B = 'Ultima'; W = '140' }, @{ H = 'Desconexión'; B = 'Desconexion'; W = '140' }, @{ H = 'Nº de serie'; B = 'Serie'; W = '2*' }) `
    -Summary { param($rows) "$($rows.Count) dispositivos registrados · $(@($rows | Where-Object { $_.Conectado -eq 'Sí' }).Count) conectados ahora" } `
    -Buttons @(@{ Text = 'Administrador de dispositivos'; Action = { param($s, $r) Start-Process devmgmt.msc } })

# ---------- Pestaña Auditoría con subpestañas ----------
$tabAudit = New-Object System.Windows.Controls.TabItem
$tabAudit.Header = 'Auditoría'
$Script:AuditInner = New-Object System.Windows.Controls.TabControl
$Script:AuditTabChecks = New-Object System.Windows.Controls.TabItem
$Script:AuditTabChecks.Header = 'Comprobaciones'; $Script:AuditTabChecks.Content = $AuRoot
foreach ($t in $Script:AuditTabChecks, $tabLogons, $tabAccounts, $tabConns, $tabServices, $tabPersist, $tabActivity, $tabUsb) { [void]$Script:AuditInner.Items.Add($t) }
$Script:AuditInner.Add_SelectionChanged({
    if ($_.OriginalSource -ne $Script:AuditInner) { return }
    $k = $Script:AuditInner.SelectedItem.Tag
    if ($k -and $Script:DataTabs.ContainsKey($k) -and -not $Script:DataTabs[$k].Loaded) { Start-WXDataLoad $Script:DataTabs[$k] }
})
$tabAudit.Content = $Script:AuditInner

# ---------- Crear pestañas de ajustes ----------
$tabDebloat = New-WXTweakTab 'Debloat' 'Debloat' 'Elimina componentes y servicios innecesarios.' @($appxBox)
$tabBlindaje = New-WXTweakTab 'Blindaje' 'Blindaje' 'Endurecimiento del sistema operativo (Microsoft Security Baseline / CIS). Usa los perfiles o marca medidas sueltas.' @($hardBox)

# Directivas: pestaña con tres subpestañas
$quick = New-WXTweakTab 'Directivas' 'Frecuentes' 'Directivas de grupo frecuentes aplicadas por registro.' @($gpoBox)
$quickContent = $quick.Content; $quick.Content = $null
$tabDir = New-Object System.Windows.Controls.TabItem
$tabDir.Header = 'Directivas'
$Script:DirInner = New-Object System.Windows.Controls.TabControl
$Script:DirTabQuick = New-Object System.Windows.Controls.TabItem; $Script:DirTabQuick.Header = 'Frecuentes'; $Script:DirTabQuick.Content = $quickContent
$Script:DirTabGpo = New-Object System.Windows.Controls.TabItem; $Script:DirTabGpo.Header = 'Editor completo (todas las directivas)'; $Script:DirTabGpo.Content = $GpoRoot
$Script:DirTabSec = New-Object System.Windows.Controls.TabItem; $Script:DirTabSec.Header = 'Directiva de seguridad local'; $Script:DirTabSec.Content = $SecRoot
foreach ($t in $Script:DirTabQuick, $Script:DirTabGpo, $Script:DirTabSec) { [void]$Script:DirInner.Items.Add($t) }
$Script:DirInner.Add_SelectionChanged({
    if ($_.OriginalSource -ne $Script:DirInner) { return }
    if ($Script:DirInner.SelectedItem -eq $Script:DirTabGpo -and -not $Script:GpoLoaded) { Start-WXGpoLoad }
    if ($Script:DirInner.SelectedItem -eq $Script:DirTabSec -and -not $Script:SecLoaded) { Start-WXSecLoad }
})
$tabDir.Content = $Script:DirInner

# ---------- Organización de pestañas ----------
# Desinstalar -> subpestañas: Programas | Debloat
$uninstallContent = $UI.TabUninstall.Content
$UI.TabUninstall.Content = $null
$Script:UninstallInner = New-Object System.Windows.Controls.TabControl
$Script:UninstallTabPrograms = New-Object System.Windows.Controls.TabItem
$Script:UninstallTabPrograms.Header = 'Programas'; $Script:UninstallTabPrograms.Content = $uninstallContent
foreach ($t in $Script:UninstallTabPrograms, $tabDebloat) { [void]$Script:UninstallInner.Items.Add($t) }
$Script:UninstallInner.Add_SelectionChanged({
    if ($_.OriginalSource -ne $Script:UninstallInner) { return }
    if ($Script:UninstallInner.SelectedItem -eq $tabDebloat -and -not $Script:AppxDetected -and -not $Script:AppxDetecting) { $Script:AppxDetecting = $true; Update-WXAppxState }
})
$UI.TabUninstall.Content = $Script:UninstallInner

# Seguridad y privacidad -> subpestañas: Seguridad | Privacidad | Blindaje | Auditoría | Directivas
$tabSecPriv = New-Object System.Windows.Controls.TabItem
$tabSecPriv.Header = 'Seguridad y privacidad'
$Script:SecPrivInner = New-Object System.Windows.Controls.TabControl
foreach ($t in @(
    (New-WXTweakTab 'Seguridad' 'Seguridad' 'Endurecimiento de Windows y Microsoft Defender.' @($secBox))
    (New-WXTweakTab 'Privacidad' 'Privacidad' 'Telemetría, publicidad, búsqueda web e historial.')
    $tabBlindaje
    $tabAudit
    $tabDir
)) { [void]$Script:SecPrivInner.Items.Add($t) }
$tabSecPriv.Content = $Script:SecPrivInner

$idx = 2
foreach ($t in @($tabSecPriv, (New-WXTweakTab 'Ajustes' 'Ajustes' 'Interfaz, Explorador, entrada y rendimiento.'))) { $UI.Tabs.Items.Insert($idx, $t); $idx++ }

# =====================================================================
#  PESTAÑA: SISTEMA
# =====================================================================
function Start-WXConsole([string]$Title, [string]$Command) {
    Start-Process cmd.exe -ArgumentList "/k title WinX - $Title & $Command"
}

$sysWrap = New-Object System.Windows.Controls.WrapPanel

# Mantenimiento
$g = New-WXGroup 'Mantenimiento' 400
$w = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $w @(
    (New-WXButton 'Crear punto de restauración' { Start-WXJob -Title 'Punto de restauración' -Action { param($A) New-WXRestorePoint 'WinX - manual' | Out-Null } } 'AccentButton')
    (New-WXButton 'Restaurar sistema' { Start-Process rstrui.exe })
    (New-WXButton 'SFC /scannow' { Start-WXConsole 'SFC' 'sfc /scannow' } -ToolTip 'Comprueba y repara archivos del sistema')
    (New-WXButton 'DISM RestoreHealth' { Start-WXConsole 'DISM' 'DISM /Online /Cleanup-Image /RestoreHealth' } -ToolTip 'Repara la imagen de Windows')
    (New-WXButton 'Comprobar disco' { Start-WXConsole 'CHKDSK' "chkdsk $env:SystemDrive /scan" })
    (New-WXButton 'Limpiar temporales' { Start-WXJob -Title 'Limpiar temporales' -Action { param($A) Clear-WXTempFiles } })
    (New-WXButton 'Limpiar WinSxS' { Start-WXConsole 'WinSxS' 'DISM /Online /Cleanup-Image /StartComponentCleanup' } -ToolTip 'Elimina versiones antiguas de componentes')
    (New-WXButton 'Liberador de espacio' { Start-Process cleanmgr.exe })
    (New-WXButton 'Vaciar papelera' {
        if (Confirm-WX "Se vaciará la Papelera de reciclaje. Los archivos se borrarán DEFINITIVAMENTE.`n`n¿Continuar?") {
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue; Write-WXLog 'Papelera vaciada.' 'OK'
        }
    })
)
$g.Content = $w; [void]$sysWrap.Children.Add($g)

# Red
$g = New-WXGroup 'Red y DNS' 400
$s = New-Object System.Windows.Controls.StackPanel
$w = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $w @(
    (New-WXButton 'Vaciar caché DNS' { Start-WXJob -Title 'Vaciar DNS' -Action { param($A) Clear-DnsClientCache; Write-WXLog 'Caché DNS vaciada.' 'OK' } })
    (New-WXButton 'Ver configuración IP' { Start-WXConsole 'IP' 'ipconfig /all' })
    (New-WXButton 'Restablecer red' {
        if (-not (Confirm-WX 'Se restablecerán Winsock y la pila TCP/IP. Necesitarás reiniciar. ¿Continuar?')) { return }
        Start-WXJob -Title 'Restablecer red' -Action {
            param($A)
            Invoke-WXNative netsh.exe @('winsock', 'reset') -Oem | Out-Null
            Invoke-WXNative netsh.exe @('int', 'ip', 'reset') -Oem | Out-Null
            Clear-DnsClientCache
            Write-WXLog 'Red restablecida. Reinicia el equipo.' 'OK'
        }
    })
)
[void]$s.Children.Add($w)
[void]$s.Children.Add((New-WXText 'Servidor DNS para los adaptadores activos:' -Muted))
$w = New-Object System.Windows.Controls.WrapPanel
$dnsHandler = {
    $dns = $this.Tag
    Start-WXJob -Title "Configurar DNS ($($this.Content))" -Arguments @{ Dns = $dns } -Action {
        param($A)
        foreach ($ad in @(Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' })) {
            if ($A.Dns -eq 'DHCP') { Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ResetServerAddresses }
            else { Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses ($A.Dns -split ',') }
            Write-WXLog "$($ad.Name): DNS -> $($A.Dns)" 'OK'
        }
        Clear-DnsClientCache
    }
}
Add-WXChildren $w @(
    (New-WXButton 'Cloudflare' $dnsHandler -Tag '1.1.1.1,1.0.0.1' -ToolTip '1.1.1.1 / 1.0.0.1')
    (New-WXButton 'Google' $dnsHandler -Tag '8.8.8.8,8.8.4.4' -ToolTip '8.8.8.8 / 8.8.4.4')
    (New-WXButton 'Quad9 (antimalware)' $dnsHandler -Tag '9.9.9.9,149.112.112.112' -ToolTip '9.9.9.9 / 149.112.112.112')
    (New-WXButton 'AdGuard (bloquea anuncios)' $dnsHandler -Tag '94.140.14.14,94.140.15.15' -ToolTip '94.140.14.14 / 94.140.15.15')
    (New-WXButton 'Automático (DHCP)' $dnsHandler -Tag 'DHCP')
)
[void]$s.Children.Add($w)
$g.Content = $s; [void]$sysWrap.Children.Add($g)

# Windows Update
$g = New-WXGroup 'Windows Update' 400
$w = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $w @(
    (New-WXButton 'Buscar actualizaciones' { Start-Process 'ms-settings:windowsupdate'; Start-Process UsoClient.exe -ArgumentList 'StartInteractiveScan' -ErrorAction SilentlyContinue })
    (New-WXButton 'Historial' { Start-Process 'ms-settings:windowsupdate-history' })
    (New-WXButton 'Reparar Windows Update' {
        if (-not (Confirm-WX 'Se detendrán los servicios de Windows Update y se renombrarán SoftwareDistribution y catroot2 (se recrean solos). ¿Continuar?')) { return }
        Start-WXJob -Title 'Reparar Windows Update' -Action {
            param($A)
            $svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
            foreach ($s in $svcs) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
            $stamp = Get-Date -Format 'yyyyMMddHHmmss'
            foreach ($d in "$env:SystemRoot\SoftwareDistribution", "$env:SystemRoot\System32\catroot2") {
                if (Test-Path $d) {
                    try { Rename-Item -LiteralPath $d -NewName ("{0}.bak{1}" -f (Split-Path $d -Leaf), $stamp) -ErrorAction Stop; Write-WXLog "Renombrado $d" 'OK' }
                    catch { Write-WXLog "No se pudo renombrar ${d}: $($_.Exception.Message)" 'ERROR' }
                }
            }
            foreach ($s in $svcs) { Start-Service -Name $s -ErrorAction SilentlyContinue }
            Write-WXLog 'Windows Update restablecido. Vuelve a buscar actualizaciones.' 'OK'
        }
    })
    (New-WXButton 'Actualizar apps (winget)' { if (Test-WXWingetOrOffer) { Start-WXJob -Title 'Actualizar todas las aplicaciones' -Action { param($A) Update-WXAllApps } } })
    (New-WXButton 'Reiniciar Explorador' { Restart-WXExplorer })
)
$g.Content = $w; [void]$sysWrap.Children.Add($g)

# Características de Windows
$Script:Features = [ordered]@{
    'Microsoft-Hyper-V-All'                  = 'Hyper-V (Pro/Enterprise)'
    'Microsoft-Windows-Subsystem-Linux'      = 'Subsistema de Windows para Linux (WSL)'
    'VirtualMachinePlatform'                 = 'Plataforma de máquina virtual'
    'Containers-DisposableClientVM'          = 'Windows Sandbox (Pro/Enterprise)'
    'NetFx3'                                 = '.NET Framework 3.5'
    'TelnetClient'                           = 'Cliente Telnet'
    'TFTP'                                   = 'Cliente TFTP'
    'Printing-PrintToPDFServices-Features'   = 'Microsoft Print to PDF'
    'WindowsMediaPlayer'                     = 'Windows Media Player heredado'
    'SMB1Protocol'                           = 'SMB 1.0 (inseguro, solo equipos antiguos)'
}
# Casilla marcada = característica ACTIVADA ahora mismo; se marca/desmarca y se pulsa Aplicar cambios
$Script:FeatureChecks = @{}
$Script:FeatureOn = @{}
$Script:FeatureDetected = $false
$g = New-WXGroup 'Características de Windows' 400
$s = New-Object System.Windows.Controls.StackPanel
[void]$s.Children.Add((New-WXText 'Marcada = activada ahora mismo. Márcala o desmárcala y pulsa Aplicar cambios.' -Muted))
foreach ($k in $Script:Features.Keys) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $Script:Features[$k]; $cb.Tag = $k; $cb.ToolTip = $k
    $cb.Add_Click({ Update-WXFeatureMark "$($this.Tag)" })
    [void]$s.Children.Add($cb); $Script:FeatureChecks[$k] = $cb
}
function Update-WXFeatureMark([string]$Name) {
    $cb = $Script:FeatureChecks[$Name]; if (-not $cb -or -not $cb.IsEnabled) { return }
    $label = $Script:Features[$Name]; $on = $Script:FeatureOn.ContainsKey($Name); $checked = $cb.IsChecked -eq $true
    if ($checked -and -not $on) { $cb.Content = "$label  → se activará"; $cb.Foreground = $Script:BrushApply }
    elseif (-not $checked -and $on) { $cb.Content = "$label  → se desactivará"; $cb.Foreground = $Script:BrushRemove }
    elseif ($on) { $cb.Content = "$label  ✓ activada"; $cb.Foreground = $Script:BrushOk }
    else { $cb.Content = $label; $cb.Foreground = $Script:BrushText }
}
$w = New-Object System.Windows.Controls.WrapPanel
$w.Margin = '0,8,0,0'
$featureJob = {
    if (-not $Script:FeatureDetected) { Show-WXMsg 'Aún se está detectando qué características están activadas. Espera unos segundos.'; return }
    $on = @($Script:FeatureChecks.GetEnumerator() | Where-Object { $_.Value.IsEnabled -and $_.Value.IsChecked -eq $true -and -not $Script:FeatureOn.ContainsKey($_.Key) } | ForEach-Object { $_.Key })
    $off = @($Script:FeatureChecks.GetEnumerator() | Where-Object { $_.Value.IsEnabled -and $_.Value.IsChecked -ne $true -and $Script:FeatureOn.ContainsKey($_.Key) } | ForEach-Object { $_.Key })
    if (-not ($on.Count + $off.Count)) { Show-WXMsg 'No hay cambios: las casillas coinciden con lo que ya está activado.'; return }
    $msg = ''
    if ($on.Count) { $msg += "SE ACTIVARÁN:`n" + (($on | ForEach-Object { "  • $($Script:Features[$_])" }) -join "`n") + "`n`n" }
    if ($off.Count) { $msg += "SE DESACTIVARÁN:`n" + (($off | ForEach-Object { "  • $($Script:Features[$_])" }) -join "`n") + "`n`n" }
    if (-not (Confirm-WX ($msg + '¿Continuar?'))) { return }
    Start-WXJob -Title 'Aplicar cambios (características de Windows)' -Arguments @{ On = $on; Off = $off } -Action {
        param($A)
        foreach ($n in @($A.On) + @($A.Off)) {
            $enable = @($A.On) -contains $n
            try {
                if ($enable) { $r = Enable-WindowsOptionalFeature -Online -FeatureName $n -All -NoRestart -ErrorAction Stop }
                else { $r = Disable-WindowsOptionalFeature -Online -FeatureName $n -NoRestart -ErrorAction Stop }
                Write-WXLog "$n -> $(if ($enable) { 'activada' } else { 'desactivada' })$(if ($r.RestartNeeded) { ' (requiere reinicio)' })" 'OK'
            } catch { Write-WXLog "${n}: $($_.Exception.Message)" 'ERROR' }
        }
    } -OnComplete { Update-WXFeatureState }
}
function Update-WXFeatureState {
    Start-WXJob -Background -Title 'Detectar características' -Arguments @{ Names = @($Script:Features.Keys) } -Action {
        param($A)
        foreach ($n in $A.Names) {
            $f = Get-WindowsOptionalFeature -Online -FeatureName $n -ErrorAction SilentlyContinue
            [pscustomobject]@{ Name = $n; State = if ($f) { "$($f.State)" } else { 'NoDisponible' } }
        }
    } -OnComplete {
        param($out)
        $Script:FeatureOn = @{}
        foreach ($o in $out) {
            $cb = $Script:FeatureChecks[$o.Name]
            if (-not $cb) { continue }
            if ($o.State -eq 'NoDisponible') { $cb.Content = "$($Script:Features[$o.Name])  (no disponible)"; $cb.Foreground = $Script:BrushMuted; $cb.IsEnabled = $false; $cb.IsChecked = $false; continue }
            $cb.IsEnabled = $true
            if ($o.State -eq 'Enabled') { $Script:FeatureOn[$o.Name] = $true }
            $cb.IsChecked = $Script:FeatureOn.ContainsKey($o.Name)   # casilla = estado real
            Update-WXFeatureMark $o.Name
        }
        $Script:FeatureDetected = $true
    }
}
Add-WXChildren $w @(
    (New-WXButton 'Aplicar cambios' $featureJob 'AccentButton' -ToolTip 'Activa lo que has marcado y desactiva lo que has desmarcado')
    (New-WXButton 'Descartar cambios' { foreach ($k in $Script:FeatureChecks.Keys) { $c = $Script:FeatureChecks[$k]; if ($c.IsEnabled) { $c.IsChecked = $Script:FeatureOn.ContainsKey($k); Update-WXFeatureMark $k } } })
    (New-WXButton 'Detectar estado' { Update-WXFeatureState })
)
$Window.Add_ContentRendered({ Update-WXFeatureState })   # casillas con el estado real desde el arranque
[void]$s.Children.Add($w)
$g.Content = $s; [void]$sysWrap.Children.Add($g)

# Herramientas clásicas
$g = New-WXGroup 'Herramientas de Windows' 400
$w = New-Object System.Windows.Controls.WrapPanel
$launch = { $parts = $this.Tag -split '\|', 2; if ($parts.Count -gt 1 -and $parts[1]) { Start-Process $parts[0] -ArgumentList $parts[1] } else { Start-Process $parts[0] } }
foreach ($tool in @(
    @('Panel de control', 'control.exe'), @('Administrador de dispositivos', 'devmgmt.msc'), @('Servicios', 'services.msc'),
    @('Programador de tareas', 'taskschd.msc'), @('Administración de equipos', 'compmgmt.msc'), @('Administración de discos', 'diskmgmt.msc'),
    @('Visor de eventos', 'eventvwr.msc'), @('Editor del registro', 'regedit.exe'), @('Propiedades del sistema', 'SystemPropertiesAdvanced.exe'),
    @('Conexiones de red', 'ncpa.cpl'), @('Opciones de energía', 'powercfg.cpl'), @('Cuentas de usuario', 'netplwiz.exe'),
    @('Configuración del sistema', 'msconfig.exe'), @('Información del sistema', 'msinfo32.exe'), @('Monitor de recursos', 'resmon.exe'),
    @('Programas y características', 'appwiz.cpl'), @('Variables de entorno', 'rundll32.exe|sysdm.cpl,EditEnvironmentVariables')
)) { [void]$w.Children.Add((New-WXButton $tool[0] $launch -Tag $tool[1])) }
$g.Content = $w; [void]$sysWrap.Children.Add($g)

# ---------- Mis herramientas (grupo personalizable) ----------
# Edita libremente: cambia la ruta, añade botones copiando un bloque (New-WXButton ...).
$g = New-WXGroup 'Mis herramientas' 400
$w = New-Object System.Windows.Controls.WrapPanel
Add-WXChildren $w @(
    # Botón que ejecuta un script fijo (cambia la ruta por la tuya)

    # Botones personales: local\MisHerramientas.ps1 (no se publica; ver README)

        # Botón que te deja elegir cualquier script
    (New-WXButton 'Ejecutar script...' {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'Scripts (*.ps1;*.cmd;*.bat)|*.ps1;*.cmd;*.bat'
        if ($dlg.ShowDialog($Window) -ne $true) { return }
        if (-not (Confirm-WX "¿Ejecutar como administrador?`n`n$($dlg.FileName)")) { return }
        if ($dlg.FileName -like '*.ps1') {
            Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$($dlg.FileName)`""
        } else {
            Start-Process cmd.exe -ArgumentList "/c `"$($dlg.FileName)`""
        }
        Write-WXLog "Lanzado: $($dlg.FileName)" 'OK'
    } -ToolTip 'Elige un script .ps1, .cmd o .bat y lo ejecuta')

)
$localTools = Join-Path $WXRoot 'local\MisHerramientas.ps1'
if (Test-Path -LiteralPath $localTools) {
    try { foreach ($b in @(. $localTools)) { if ($b -is [System.Windows.UIElement]) { [void]$w.Children.Add($b) } } }
    catch { Write-WXLog "local\MisHerramientas.ps1: $($_.Exception.Message)" 'WARN' }
}
$g.Content = $w; [void]$sysWrap.Children.Add($g)

$tabSys = New-Object System.Windows.Controls.TabItem
$tabSys.Header = 'Sistema'
$sv = New-Object System.Windows.Controls.ScrollViewer
$sv.VerticalScrollBarVisibility = 'Auto'
$sv.Content = $sysWrap
$tabSys.Content = $sv
[void]$UI.Tabs.Items.Add($tabSys)

# =====================================================================
#  PESTAÑA: MEDIOS DE INSTALACIÓN (ISO oficial, Ventoy, autounattend)
# =====================================================================
$mdXaml = @'
<ScrollViewer xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" VerticalScrollBarVisibility="Auto">
 <StackPanel>
  <GroupBox Header="1 · Imagen de Windows (ISO oficial de Microsoft)">
   <StackPanel>
    <TextBlock Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,8"
      Text="Las ISO se obtienen de Microsoft. La Herramienta de creación de medios se descarga de microsoft.com y WinX comprueba que esté firmada por Microsoft antes de abrirla. Si ya tienes una ISO, añádela y calcula su SHA256 para compararlo con el que publica Microsoft en su página de descarga."/>
    <WrapPanel>
     <Button x:Name="MdMct11" Content="Herramienta de creación de medios (Windows 11)" Style="{DynamicResource AccentButton}"/>
     <Button x:Name="MdMct10" Content="Herramienta de creación de medios (Windows 10)"/>
     <Button x:Name="MdPage11" Content="Página oficial Windows 11"/>
     <Button x:Name="MdPage10" Content="Página oficial Windows 10"/>
    </WrapPanel>
    <WrapPanel Margin="0,6,0,0">
     <Button x:Name="MdAddIso" Content="Añadir ISO..."/>
     <Button x:Name="MdRemoveIso" Content="Quitar seleccionada"/>
     <Button x:Name="MdIsoInfo" Content="Ver contenido (ediciones)"/>
     <Button x:Name="MdIsoHash" Content="Calcular SHA256"/>
    </WrapPanel>
    <ListBox x:Name="MdIsoList" Height="90" Background="#050A12" Foreground="#CFE8F5" BorderBrush="#16405E" Margin="0,4,0,0"/>
   </StackPanel>
  </GroupBox>

  <GroupBox Header="1b · Imágenes de Linux (descarga oficial verificada)">
   <StackPanel>
    <TextBlock Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,8"
      Text="WinX busca la última versión en el servidor oficial de cada distribución, la descarga con BITS (se puede reanudar) y comprueba su SHA256 con el archivo de sumas oficial. Si el hash no coincide, la borra. Las imágenes descargadas se añaden a la lista del paso 1 para copiarlas al pendrive."/>
    <WrapPanel>
     <TextBlock Text="Distribución:" VerticalAlignment="Center" Margin="0,0,8,6"/>
     <ComboBox x:Name="MdLinux" Width="300" Margin="0,0,8,6"/>
     <Button x:Name="MdLinuxCheck" Content="Comprobar última versión"/>
     <Button x:Name="MdLinuxDownload" Content="Descargar y verificar" Style="{DynamicResource AccentButton}"/>
     <Button x:Name="MdCancelDl" Content="Cancelar descarga"/>
    </WrapPanel>
    <TextBlock x:Name="MdLinuxInfo" Foreground="#22D3EE" TextWrapping="Wrap" Margin="0,0,0,8"/>
    <TextBlock Text="Cualquier otra imagen (URL directa a un .iso/.img):" Margin="0,4,0,4"/>
    <WrapPanel>
     <TextBox x:Name="MdUrl" Width="460" Margin="0,0,8,6" ToolTip="https://.../imagen.iso"/>
     <TextBlock Text="SHA256 (opcional):" VerticalAlignment="Center" Margin="0,0,6,6"/>
     <TextBox x:Name="MdUrlHash" Width="300" Margin="0,0,8,6"/>
     <Button x:Name="MdUrlDownload" Content="Descargar"/>
    </WrapPanel>
    <WrapPanel>
     <TextBlock Text="Carpeta de descargas:" VerticalAlignment="Center" Margin="0,0,8,6"/>
     <TextBox x:Name="MdDlDir" Width="460" Margin="0,0,8,6"/>
     <Button x:Name="MdDlBrowse" Content="Cambiar..."/>
     <Button x:Name="MdDlOpen" Content="Abrir carpeta"/>
    </WrapPanel>
   </StackPanel>
  </GroupBox>

  <GroupBox Header="2 · Pendrive multiarranque con Ventoy">
   <StackPanel>
    <TextBlock Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,8"
      Text="Ventoy convierte el pendrive en un menú de arranque: copias tantas ISO como quieras y eliges cuál arrancar. WinX descarga la última versión oficial desde github.com/ventoy y verifica su SHA256. Instalar Ventoy BORRA todo el contenido del pendrive; Actualizar conserva tus ISO."/>
    <WrapPanel>
     <TextBlock Text="Pendrive:" VerticalAlignment="Center" Margin="0,0,8,6"/>
     <ComboBox x:Name="MdDisk" Width="430" Margin="0,0,8,6"/>
     <Button x:Name="MdDiskRefresh" Content="Buscar pendrives"/>
    </WrapPanel>
    <WrapPanel>
     <CheckBox x:Name="MdGpt" Content="Tabla de particiones GPT (recomendado para equipos UEFI modernos)" IsChecked="True" Margin="0,0,18,6"/>
     <CheckBox x:Name="MdSecureBoot" Content="Compatible con Secure Boot" IsChecked="True" Margin="0,0,18,6"/>
    </WrapPanel>
    <WrapPanel>
     <Button x:Name="MdInstallVentoy" Content="Instalar Ventoy (borra el pendrive)" Style="{DynamicResource DangerButton}"/>
     <Button x:Name="MdUpdateVentoy" Content="Actualizar Ventoy (conserva datos)"/>
     <Button x:Name="MdCopyIso" Content="Copiar ISO al pendrive" Style="{DynamicResource AccentButton}"/>
     <Button x:Name="MdOpenUsb" Content="Abrir pendrive"/>
    </WrapPanel>
    <TextBlock x:Name="MdUsbInfo" Foreground="#22D3EE" Margin="0,4,0,0" TextWrapping="Wrap"/>
   </StackPanel>
  </GroupBox>

  <GroupBox Header="3 · Opciones de instalación (ventoy.json y autounattend.xml)">
   <StackPanel>
    <TextBlock Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,8"
      Text="Opciones de Ventoy que se aplican a cualquier ISO de Windows del pendrive y, si quieres, una instalación desatendida: Windows se instalará con el idioma, la cuenta y los ajustes elegidos sin hacer preguntas."/>
    <CheckBox x:Name="MdBypassChecks" Content="Saltar requisitos de Windows 11 (TPM 2.0, Secure Boot, RAM y CPU)" IsChecked="True"/>
    <CheckBox x:Name="MdBypassNro" Content="Permitir cuenta local (no exigir cuenta Microsoft ni Internet)" IsChecked="True"/>
    <WrapPanel Margin="0,2,0,6">
     <TextBlock Text="Tiempo del menú de Ventoy (segundos, 0 = esperar):" VerticalAlignment="Center" Margin="0,0,8,0"/>
     <TextBox x:Name="MdTimeout" Width="60" Text="0"/>
    </WrapPanel>
    <CheckBox x:Name="MdUnattend" Content="Instalación desatendida (generar autounattend.xml)" FontWeight="SemiBold" Margin="0,6,0,6"/>
    <Grid x:Name="MdUnattendPanel" IsEnabled="False" Margin="22,0,0,0">
     <Grid.ColumnDefinitions><ColumnDefinition Width="200"/><ColumnDefinition Width="320"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
     <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
     </Grid.RowDefinitions>
     <TextBlock Text="Idioma de Windows" VerticalAlignment="Center"/>
     <ComboBox x:Name="MdLang" Grid.Column="1" Margin="0,3"/>
     <TextBlock Grid.Row="1" Text="Teclado" VerticalAlignment="Center"/>
     <ComboBox x:Name="MdKeyboard" Grid.Row="1" Grid.Column="1" Margin="0,3"/>
     <TextBlock Grid.Row="2" Text="Zona horaria" VerticalAlignment="Center"/>
     <ComboBox x:Name="MdTz" Grid.Row="2" Grid.Column="1" Margin="0,3"/>
     <TextBlock Grid.Row="3" Text="Edición" VerticalAlignment="Center"/>
     <ComboBox x:Name="MdEdition" Grid.Row="3" Grid.Column="1" Margin="0,3"/>
     <TextBlock Grid.Row="3" Grid.Column="2" Text="  Clave genérica de Microsoft: solo elige la edición, no activa." Foreground="#6E8CA3" VerticalAlignment="Center" TextWrapping="Wrap"/>
     <TextBlock Grid.Row="4" Text="Nombre del equipo" VerticalAlignment="Center"/>
     <TextBox x:Name="MdPcName" Grid.Row="4" Grid.Column="1" Margin="0,3"/>
     <TextBlock Grid.Row="4" Grid.Column="2" Text="  Vacío = nombre aleatorio" Foreground="#6E8CA3" VerticalAlignment="Center"/>
     <TextBlock Grid.Row="5" Text="Usuario local (administrador)" VerticalAlignment="Center"/>
     <TextBox x:Name="MdUser" Grid.Row="5" Grid.Column="1" Margin="0,3"/>
     <TextBlock Grid.Row="5" Grid.Column="2" Text="  Vacío = Windows lo pregunta" Foreground="#6E8CA3" VerticalAlignment="Center"/>
     <TextBlock Grid.Row="6" Text="Contraseña" VerticalAlignment="Center"/>
     <PasswordBox x:Name="MdPass" Grid.Row="6" Grid.Column="1" Margin="0,3" Background="#0A1724" Foreground="#CFE8F5" BorderBrush="#23435A" Padding="6,4"/>
     <TextBlock Grid.Row="6" Grid.Column="2" Text="  Queda en texto claro en el XML del pendrive" Foreground="#FBBF24" VerticalAlignment="Center" TextWrapping="Wrap"/>
     <TextBlock Grid.Row="7" Text="Comando al primer inicio" VerticalAlignment="Center"/>
     <TextBox x:Name="MdFirstCmd" Grid.Row="7" Grid.Column="1" Grid.ColumnSpan="2" Margin="0,3"/>
     <WrapPanel Grid.Row="8" Grid.ColumnSpan="3" Margin="0,6,0,0">
      <CheckBox x:Name="MdSkipPrivacy" Content="Saltar pantallas de privacidad y cuenta online" IsChecked="True" Margin="0,0,16,4"/>
      <CheckBox x:Name="MdAutoLogon" Content="Iniciar sesión automáticamente la primera vez" Margin="0,0,16,4"/>
      <CheckBox x:Name="MdNoBitlocker" Content="No cifrar el disco automáticamente (BitLocker)" Margin="0,0,16,4"/>
      <CheckBox x:Name="MdWipe" Content="Borrar el disco 0 y particionarlo automáticamente" Foreground="#F87171" Margin="0,0,16,4"/>
     </WrapPanel>
    </Grid>
    <WrapPanel Margin="0,10,0,0">
     <Button x:Name="MdSaveUsb" Content="Guardar configuración en el pendrive Ventoy" Style="{DynamicResource AccentButton}"/>
     <Button x:Name="MdSaveXml" Content="Guardar autounattend.xml como..."/>
    </WrapPanel>
    <TextBlock Text="Editor de autounattend.xml" FontWeight="SemiBold" Foreground="#22D3EE" Margin="0,14,0,2"/>
    <TextBlock Foreground="#6E8CA3" TextWrapping="Wrap" Margin="0,0,0,6"
      Text="Genera el XML desde las opciones de arriba y edítalo a mano como quieras (añadir componentes, comandos, cuentas...). Si el editor tiene contenido, los botones de guardar usan EXACTAMENTE lo que hay aquí. Vacíalo para volver a usar solo las opciones."/>
    <WrapPanel>
     <Button x:Name="MdGenXml" Content="Generar desde las opciones" Style="{DynamicResource AccentButton}"/>
     <Button x:Name="MdLoadXml" Content="Cargar XML..."/>
     <Button x:Name="MdValidateXml" Content="Validar y dar formato"/>
     <Button x:Name="MdClearXml" Content="Vaciar editor"/>
     <Button x:Name="MdNotepadXml" Content="Abrir en el Bloc de notas"/>
    </WrapPanel>
    <TextBox x:Name="MdXmlEditor" Height="320" AcceptsReturn="True" AcceptsTab="True" TextWrapping="NoWrap"
             FontFamily="Cascadia Mono, Consolas" FontSize="12" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
             VerticalContentAlignment="Top" Background="#03070D"/>
    <TextBlock x:Name="MdXmlState" Foreground="#6E8CA3" Margin="0,4,0,0" Text="Editor vacío: se usarán las opciones."/>
   </StackPanel>
  </GroupBox>
 </StackPanel>
</ScrollViewer>
'@
$MdRoot = [Windows.Markup.XamlReader]::Parse($mdXaml)
$MdUI = @{}
foreach ($m in [regex]::Matches($mdXaml, 'x:Name="([^"]+)"')) { $MdUI[$m.Groups[1].Value] = $MdRoot.FindName($m.Groups[1].Value) }
$Script:MdDisks = @()
foreach ($pair in @(@($MdUI.MdLang, $Global:WXLanguages), @($MdUI.MdKeyboard, $Global:WXKeyboards), @($MdUI.MdTz, $Global:WXTimeZones), @($MdUI.MdEdition, $Global:WXEditionKeys))) {
    foreach ($k in $pair[1].Keys) { [void]$pair[0].Items.Add($k) }
    $pair[0].SelectedIndex = 0
}
$MdUI.MdEdition.SelectedIndex = 2   # Pro

function Get-WXMdIsos { @($MdUI.MdIsoList.Items | ForEach-Object { "$_" }) }
function Update-WXMdUsbInfo {
    $drv = Get-WXVentoyDrive
    $MdUI.MdUsbInfo.Text = if ($drv) {
        $isos = @(Get-ChildItem -LiteralPath "$drv\" -Filter *.iso -Recurse -ErrorAction SilentlyContinue)
        $v = Get-Volume -DriveLetter $drv.TrimEnd(':')
        $space = '{0:N1} GB libres de {1:N1} GB' -f ($v.SizeRemaining / 1GB), ($v.Size / 1GB)
        $cfg = if (Test-Path "$drv\ventoy\ventoy.json") { '  ·  con ventoy.json' } else { '' }
        "Pendrive Ventoy detectado en $drv  ·  $($isos.Count) ISO  ·  $space$cfg"
    } else { 'No hay ningún pendrive Ventoy conectado.' }
}
function Update-WXMdDisks {
    $Script:MdDisks = @(Get-WXUsbDisks)
    $MdUI.MdDisk.Items.Clear()
    foreach ($d in $Script:MdDisks) { [void]$MdUI.MdDisk.Items.Add($d.Label) }
    if ($Script:MdDisks.Count) { $MdUI.MdDisk.SelectedIndex = 0 }
    Update-WXMdUsbInfo
}
function Get-WXMdSelectedDisk {
    $i = $MdUI.MdDisk.SelectedIndex
    if ($i -lt 0 -or $i -ge $Script:MdDisks.Count) { Show-WXMsg 'Conecta un pendrive y pulsa "Buscar pendrives".'; return $null }
    $Script:MdDisks[$i]
}
function Get-WXMdXml {
    $user = $MdUI.MdUser.Text.Trim()
    if ($MdUI.MdAutoLogon.IsChecked -eq $true -and -not $user) { throw 'El inicio de sesión automático necesita un usuario.' }
    if ($MdUI.MdPcName.Text.Trim() -and $MdUI.MdPcName.Text.Trim() -notmatch '^[A-Za-z0-9\-]{1,15}$') { throw 'El nombre del equipo admite hasta 15 letras, números o guiones.' }
    New-WXAutounattendXml -Language $Global:WXLanguages["$($MdUI.MdLang.SelectedItem)"] -Keyboard $Global:WXKeyboards["$($MdUI.MdKeyboard.SelectedItem)"] `
        -TimeZone $Global:WXTimeZones["$($MdUI.MdTz.SelectedItem)"] -ProductKey $Global:WXEditionKeys["$($MdUI.MdEdition.SelectedItem)"] `
        -ComputerName $MdUI.MdPcName.Text.Trim() -UserName $user -Password $MdUI.MdPass.Password `
        -AutoLogon ($MdUI.MdAutoLogon.IsChecked -eq $true) -BypassChecks ($MdUI.MdBypassChecks.IsChecked -eq $true) `
        -BypassNRO ($MdUI.MdBypassNro.IsChecked -eq $true) -SkipPrivacy ($MdUI.MdSkipPrivacy.IsChecked -eq $true) `
        -NoAutoBitLocker ($MdUI.MdNoBitlocker.IsChecked -eq $true) -WipeDisk0 ($MdUI.MdWipe.IsChecked -eq $true) -FirstLogonCommand $MdUI.MdFirstCmd.Text.Trim()
}

# --- ISO ---
$MdUI.MdMct11.Add_Click({ Start-WXJob -Title 'Herramienta de creación de medios (Windows 11)' -Action { param($A) Start-WXMediaCreationTool -Version '11' } })
$MdUI.MdMct10.Add_Click({ Start-WXJob -Title 'Herramienta de creación de medios (Windows 10)' -Action { param($A) Start-WXMediaCreationTool -Version '10' } })
$MdUI.MdPage11.Add_Click({ Start-Process $Global:WXMediaLinks.Win11Page })
$MdUI.MdPage10.Add_Click({ Start-Process $Global:WXMediaLinks.Win10Page })
$MdUI.MdAddIso.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Imágenes ISO (*.iso)|*.iso'; $dlg.Multiselect = $true
    $dlg.InitialDirectory = Join-Path $env:USERPROFILE 'Downloads'
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    foreach ($f in $dlg.FileNames) { if ((Get-WXMdIsos) -notcontains $f) { [void]$MdUI.MdIsoList.Items.Add($f) } }
})
$MdUI.MdRemoveIso.Add_Click({ if ($MdUI.MdIsoList.SelectedItem) { $MdUI.MdIsoList.Items.Remove($MdUI.MdIsoList.SelectedItem) } })
$MdUI.MdIsoHash.Add_Click({
    $iso = "$($MdUI.MdIsoList.SelectedItem)"
    if (-not $iso) { Show-WXMsg 'Selecciona una ISO de la lista.'; return }
    Start-WXJob -Title "SHA256 de $(Split-Path $iso -Leaf)" -Arguments @{ P = $iso } -Action {
        param($A)
        $h = (Get-FileHash -LiteralPath $A.P -Algorithm SHA256).Hash
        Write-WXLog "SHA256 de $(Split-Path $A.P -Leaf):" 'OK'
        Write-WXLog "   $h"
        Write-WXLog 'Compáralo con el que publica Microsoft en la página de descarga ("Verify your download"). Si coincide, la ISO es original.'
    }
})
$MdUI.MdIsoInfo.Add_Click({
    $iso = "$($MdUI.MdIsoList.SelectedItem)"
    if (-not $iso) { Show-WXMsg 'Selecciona una ISO de la lista.'; return }
    Start-WXJob -Title "Analizar $(Split-Path $iso -Leaf)" -Arguments @{ P = $iso } -Action {
        param($A)
        $i = Get-WXIsoInfo -Path $A.P
        if (-not $i.Windows) { Write-WXLog $i.Detail 'WARN'; return }
        Write-WXLog "Compilación: $($i.Build)  ·  Idioma: $($i.Languages)" 'OK'
        Write-WXLog "Ediciones: $($i.Editions)"
    }
})

# --- Ventoy ---
$MdUI.MdDiskRefresh.Add_Click({ Update-WXMdDisks })
$MdUI.MdInstallVentoy.Add_Click({
    $d = Get-WXMdSelectedDisk; if (-not $d) { return }
    if (-not (Confirm-WX "Se instalará Ventoy en:`n`n  Disco $($d.Number): $($d.Name)  ($($d.SizeGB) GB)  $($d.Letters)`n`nSE BORRARÁ TODO EL CONTENIDO DE ESTE PENDRIVE.`n`n¿Continuar?")) { return }
    if (-not (Confirm-WX "Última confirmación: ¿borrar el disco $($d.Number) ($($d.Name), $($d.SizeGB) GB) e instalar Ventoy?")) { return }
    Start-WXJob -Title "Instalar Ventoy en el disco $($d.Number)" -Arguments @{ N = $d.Number; Gpt = ($MdUI.MdGpt.IsChecked -eq $true); NoSB = ($MdUI.MdSecureBoot.IsChecked -ne $true) } -Action {
        param($A) Invoke-WXVentoyCli -DiskNumber $A.N -Gpt:$A.Gpt -NoSecureBoot:$A.NoSB; Start-Sleep -Seconds 3
    } -OnComplete { Update-WXMdDisks }
})
$MdUI.MdUpdateVentoy.Add_Click({
    $d = Get-WXMdSelectedDisk; if (-not $d) { return }
    if (-not (Confirm-WX "Se actualizará Ventoy en el disco $($d.Number) ($($d.Name)). Tus ISO y archivos se conservan. ¿Continuar?")) { return }
    Start-WXJob -Title "Actualizar Ventoy en el disco $($d.Number)" -Arguments @{ N = $d.Number } -Action { param($A) Invoke-WXVentoyCli -DiskNumber $A.N -Update } -OnComplete { Update-WXMdDisks }
})
$MdUI.MdCopyIso.Add_Click({
    $isos = Get-WXMdIsos
    if (-not $isos.Count) { Show-WXMsg 'Añade al menos una ISO en el paso 1.'; return }
    # Las descargadas por WinX se borran del disco duro tras copiarlas y verificarlas; las tuyas, solo si lo confirmas
    $del = @($isos | Where-Object { Test-WXIsoDownloadedByWinX $_ })
    $ext = @($isos | Where-Object { $del -notcontains $_ })
    if ($ext.Count -and (Confirm-WX ("Estas ISO no las descargó WinX:`n`n" + (($ext | ForEach-Object { "  • $_" }) -join "`n") + "`n`n¿Borrarlas también del disco duro una vez copiadas al pendrive y comprobado que la copia es idéntica?`n(Si respondes No, se conservan.)"))) { $del += $ext }
    $note = if ($del.Count) { "`n`nTras copiarlas y verificar cada copia (SHA-256), se BORRARÁN del disco duro:`n" + (($del | ForEach-Object { "  • $(Split-Path $_ -Leaf)" }) -join "`n") } else { '' }
    if ($del.Count -and -not (Confirm-WX ("Se copiarán $($isos.Count) ISO al pendrive Ventoy.$note`n`n¿Continuar?"))) { return }
    Start-WXJob -Title 'Copiar ISO al pendrive' -Arguments @{ Isos = $isos; Del = $del } -Action { param($A) Copy-WXIsoToVentoy -Isos $A.Isos -DeleteAfter $A.Del } -OnComplete {
        param($out)
        $res = @($out | Where-Object { $_.IsoCopyResult })[0]
        foreach ($p in @($res.Deleted)) { $MdUI.MdIsoList.Items.Remove($p) }   # ya no existen en el disco duro
        Update-WXMdUsbInfo
    }
})
$MdUI.MdOpenUsb.Add_Click({ $drv = Get-WXVentoyDrive; if ($drv) { Start-Process explorer.exe "$drv\" } else { Show-WXMsg 'No hay ningún pendrive Ventoy conectado.' } })

# --- Opciones / autounattend ---
$MdUI.MdUnattend.Add_Click({ $MdUI.MdUnattendPanel.IsEnabled = ($MdUI.MdUnattend.IsChecked -eq $true) })
$MdUI.MdWipe.Add_Click({
    if ($MdUI.MdWipe.IsChecked -eq $true -and -not (Confirm-WX "Con esta opción, el equipo donde arranques el pendrive BORRARÁ su disco 0 (el primero) sin preguntar y Windows se instalará en él.`n`nÚsala solo en equipos o máquinas virtuales de prueba en los que no haya nada que conservar. ¿Activarla?")) { $MdUI.MdWipe.IsChecked = $false }
})
function Get-WXMdXmlFinal {
    # Si el editor tiene contenido, manda el editor (validado); si no, se genera desde las opciones
    $txt = $MdUI.MdXmlEditor.Text.Trim()
    if ($txt) {
        try { [void]([xml]$txt) } catch { throw "El XML del editor no es válido:`n$($_.Exception.Message)" }
        return $txt
    }
    Get-WXMdXml
}
$MdUI.MdSaveUsb.Add_Click({
    try { $xml = if ($MdUI.MdUnattend.IsChecked -eq $true -or $MdUI.MdXmlEditor.Text.Trim()) { Get-WXMdXmlFinal } else { '' } } catch { Show-WXMsg $_.Exception.Message; return }
    $t = 0; [void][int]::TryParse($MdUI.MdTimeout.Text, [ref]$t)
    Start-WXJob -Title 'Guardar configuración en el pendrive Ventoy' -Arguments @{ B = ($MdUI.MdBypassChecks.IsChecked -eq $true); N = ($MdUI.MdBypassNro.IsChecked -eq $true); T = $t; X = $xml } -Action {
        param($A) $json = Write-WXVentoyConfig -BypassChecks $A.B -BypassNRO $A.N -MenuTimeout $A.T -AutounattendXml $A.X; foreach ($l in ($json -split "`n")) { Write-WXLog "   $l" }
    } -OnComplete { Update-WXMdUsbInfo }
})
$MdUI.MdSaveXml.Add_Click({
    try { $xml = Get-WXMdXmlFinal } catch { Show-WXMsg $_.Exception.Message; return }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'Archivo de respuesta (*.xml)|*.xml'; $dlg.FileName = 'autounattend.xml'
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    [IO.File]::WriteAllText($dlg.FileName, $xml, (New-Object Text.UTF8Encoding $false))
    Write-WXLog "autounattend.xml guardado en $($dlg.FileName). Cópialo a la raíz de un USB de instalación normal (Rufus/Media Creation Tool) y Windows lo usará automáticamente." 'OK'
})
# --- Editor de autounattend.xml ---
function Update-WXMdXmlState {
    $MdUI.MdXmlState.Text = if ($MdUI.MdXmlEditor.Text.Trim()) { 'Se usará el XML del editor al guardar.' } else { 'Editor vacío: se usarán las opciones.' }
}
$MdUI.MdXmlEditor.Add_TextChanged({ Update-WXMdXmlState })
$MdUI.MdGenXml.Add_Click({
    if ($MdUI.MdXmlEditor.Text.Trim() -and -not (Confirm-WX 'Se sustituirá el contenido del editor por el XML generado desde las opciones. ¿Continuar?')) { return }
    try { $MdUI.MdXmlEditor.Text = Format-WXXml (Get-WXMdXml) } catch { Show-WXMsg $_.Exception.Message }
})
$MdUI.MdLoadXml.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Archivo de respuesta (*.xml)|*.xml'
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    $MdUI.MdXmlEditor.Text = [IO.File]::ReadAllText($dlg.FileName)
})
$MdUI.MdValidateXml.Add_Click({
    $txt = $MdUI.MdXmlEditor.Text.Trim()
    if (-not $txt) { Show-WXMsg 'El editor está vacío.'; return }
    try {
        $MdUI.MdXmlEditor.Text = Format-WXXml $txt
        $doc = [xml]$MdUI.MdXmlEditor.Text
        $passes = @($doc.GetElementsByTagName('settings') | ForEach-Object { $_.GetAttribute('pass') }) -join ', '
        $MdUI.MdXmlState.Text = "XML válido · pases: $passes · se usará al guardar."
        Write-WXLog "autounattend.xml válido (pases: $passes)." 'OK'
    } catch { Show-WXMsg "El XML no es válido:`n$($_.Exception.Message)" 'Error' }
})
$MdUI.MdClearXml.Add_Click({ $MdUI.MdXmlEditor.Clear() })
$MdUI.MdNotepadXml.Add_Click({
    try { $xml = Get-WXMdXmlFinal } catch { Show-WXMsg $_.Exception.Message; return }
    $tmp = Join-Path $env:TEMP 'winx_autounattend.xml'
    [IO.File]::WriteAllText($tmp, $xml, (New-Object Text.UTF8Encoding $false))
    Start-Process notepad.exe $tmp
})

# --- Linux y descargas ---
foreach ($k in $Global:WXLinuxDistros.Keys) { [void]$MdUI.MdLinux.Items.Add($k) }
$MdUI.MdLinux.SelectedIndex = 0
$MdUI.MdDlDir.Text = Join-Path $env:USERPROFILE 'Downloads\WinX ISO'
function Add-WXMdIso([string]$Path) { if ($Path -and (Test-Path -LiteralPath $Path) -and (Get-WXMdIsos) -notcontains $Path) { [void]$MdUI.MdIsoList.Items.Add($Path) } }
$MdUI.MdLinux.Add_SelectionChanged({ $MdUI.MdLinuxInfo.Text = '' })
$MdUI.MdLinuxCheck.Add_Click({
    $name = "$($MdUI.MdLinux.SelectedItem)"
    $MdUI.MdLinuxInfo.Text = "Consultando el servidor oficial de $name..."
    Start-WXJob -Background -Title "Comprobar $name" -Arguments @{ Id = $Global:WXLinuxDistros[$name] } -Context @{ Name = $name } -Action {
        param($A) try { Resolve-WXLinuxIso $A.Id } catch { [pscustomobject]@{ Error = $_.Exception.Message } }
    } -OnComplete {
        param($out, $ctx)
        $r = @($out)[-1]
        $MdUI.MdLinuxInfo.Text = if ($r.Error) { "Error: $($r.Error)" } else {
            "$($ctx.Name) $($r.Version)  ·  $($r.File)`n$($r.Url)`nSHA256: $(if ($r.Sha256) { $r.Sha256 } else { 'no publicado' })"
        }
    }
})
$MdUI.MdLinuxDownload.Add_Click({
    $name = "$($MdUI.MdLinux.SelectedItem)"
    $dir = $MdUI.MdDlDir.Text.Trim()
    if (-not $dir) { Show-WXMsg 'Indica una carpeta de descargas.'; return }
    Start-WXJob -Title "Descargar $name" -Arguments @{ Id = $Global:WXLinuxDistros[$name]; Dir = $dir } -Action {
        param($A)
        $r = Resolve-WXLinuxIso $A.Id
        Write-WXLog "Última versión: $($r.File)" 'OK'
        if (-not $r.Sha256) { Write-WXLog 'La distribución no publica un SHA256 para este archivo: no se podrá verificar.' 'WARN' }
        Save-WXIsoDownload -Url $r.Url -Folder $A.Dir -FileName $r.File -Sha256 $r.Sha256
    } -OnComplete { param($out) Add-WXMdIso "$(@($out)[-1])" }
})
$MdUI.MdUrlDownload.Add_Click({
    $url = $MdUI.MdUrl.Text.Trim(); $hash = $MdUI.MdUrlHash.Text.Trim()
    if ($url -notmatch '^https?://\S+$') { Show-WXMsg 'Escribe una URL directa que empiece por https://'; return }
    if ($url -like 'http://*' -and -not (Confirm-WX 'La URL usa http (sin cifrar): la descarga podría manipularse por el camino. ¿Continuar?')) { return }
    if ($hash -and $hash -notmatch '^[0-9a-fA-F]{64}$') { Show-WXMsg 'El SHA256 debe tener 64 caracteres hexadecimales (o dejarse vacío).'; return }
    $dir = $MdUI.MdDlDir.Text.Trim()
    Start-WXJob -Title 'Descargar imagen' -Arguments @{ U = $url; H = $hash; Dir = $dir } -Action {
        param($A) Save-WXIsoDownload -Url $A.U -Folder $A.Dir -Sha256 $A.H
    } -OnComplete { param($out) $p = "$(@($out)[-1])"; if ($p -match '\.iso$') { Add-WXMdIso $p } }
})
$MdUI.MdCancelDl.Add_Click({
    $n = Stop-WXIsoDownloads
    if ($n) { Write-WXLog "Descarga cancelada ($n)." 'WARN' } else { Show-WXMsg 'No hay descargas en curso.' }
})
$MdUI.MdDlBrowse.Add_Click({
    $fb = New-Object System.Windows.Forms.FolderBrowserDialog
    $fb.Description = 'Carpeta donde guardar las imágenes descargadas'; $fb.SelectedPath = $MdUI.MdDlDir.Text
    if ($fb.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $MdUI.MdDlDir.Text = $fb.SelectedPath }
})
$MdUI.MdDlOpen.Add_Click({
    $d = $MdUI.MdDlDir.Text.Trim()
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    Start-Process explorer.exe "`"$d`""
})

$tabMedia = New-Object System.Windows.Controls.TabItem
$tabMedia.Header = 'Medios'
$tabMedia.Content = $MdRoot
$tabMedia.Add_GotFocus({ if (-not $Script:MdScanned) { $Script:MdScanned = $true; Update-WXMdDisks } })
[void]$UI.Tabs.Items.Add($tabMedia)


# =====================================================================
#  PESTAÑA: LICENCIA
# =====================================================================
$tabLic = New-Object System.Windows.Controls.TabItem
$tabLic.Header = 'Licencia'
$licDock = New-Object System.Windows.Controls.DockPanel
$licTop = New-Object System.Windows.Controls.StackPanel
[System.Windows.Controls.DockPanel]::SetDock($licTop, 'Top')
[void]$licTop.Children.Add((New-WXText 'Consulta el estado de activación de Windows y Office, recupera la clave OEM grabada en la placa base e instala o activa una clave de producto legítima. WinX no incluye activadores no oficiales.' -Muted))
$licBar = New-Object System.Windows.Controls.WrapPanel
$TxtKey = New-Object System.Windows.Controls.TextBox
$TxtKey.Width = 300; $TxtKey.Margin = '0,0,6,6'; $TxtKey.ToolTip = 'XXXXX-XXXXX-XXXXX-XXXXX-XXXXX'; $TxtKey.CharacterCasing = 'Upper'
$TxtLic = New-Object System.Windows.Controls.TextBox
$TxtLic.IsReadOnly = $true; $TxtLic.FontFamily = 'Cascadia Mono, Consolas'; $TxtLic.VerticalScrollBarVisibility = 'Auto'
$TxtLic.VerticalContentAlignment = 'Top'; $TxtLic.TextWrapping = 'Wrap'

$licStatus = {
    Start-WXJob -Title 'Estado de la licencia' -Action {
        param($A)
        $map = @{ 0 = 'Sin licencia'; 1 = 'ACTIVADO'; 2 = 'Periodo de gracia inicial'; 3 = 'Gracia (cambio de hardware)'; 4 = 'Gracia (no genuino)'; 5 = 'Notificación (no activado)'; 6 = 'Gracia extendida' }
        $sb = New-Object System.Text.StringBuilder
        $os = Get-CimInstance Win32_OperatingSystem
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        [void]$sb.AppendLine("Sistema:   $($os.Caption) $($cv.DisplayVersion) ($($cv.CurrentBuildNumber).$($cv.UBR))")
        [void]$sb.AppendLine("Edición:   $($cv.EditionID)")
        [void]$sb.AppendLine('')
        $apps = @{ '55c92734-d682-4d71-983e-d6ec3f16059f' = 'WINDOWS'; '0ff1ce15-a989-479d-af46-f275c6370663' = 'OFFICE' }
        foreach ($app in $apps.Keys) {
            $prods = @(Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='$app' AND PartialProductKey IS NOT NULL" -ErrorAction SilentlyContinue)
            if (-not $prods.Count) { if ($apps[$app] -eq 'WINDOWS') { [void]$sb.AppendLine('WINDOWS: no hay clave instalada.') }; continue }
            foreach ($p in $prods) {
                [void]$sb.AppendLine("== $($apps[$app]) ==")
                [void]$sb.AppendLine("Producto:      $($p.Name)")
                [void]$sb.AppendLine("Descripción:   $($p.Description)")
                [void]$sb.AppendLine("Estado:        $($map[[int]$p.LicenseStatus])")
                [void]$sb.AppendLine("Clave parcial: XXXXX-XXXXX-XXXXX-XXXXX-$($p.PartialProductKey)")
                if ($p.GracePeriodRemaining -gt 0) { [void]$sb.AppendLine("Gracia:        $([math]::Round($p.GracePeriodRemaining / 1440)) días") }
                [void]$sb.AppendLine('')
            }
        }
        $svc = Get-CimInstance SoftwareLicensingService
        if ($svc.OA3xOriginalProductKey) {
            [void]$sb.AppendLine("Clave OEM del firmware (BIOS/UEFI): $($svc.OA3xOriginalProductKey)")
            [void]$sb.AppendLine("  Edición: $($svc.OA3xOriginalProductKeyDescription)")
        } else { [void]$sb.AppendLine('No hay clave OEM grabada en el firmware.') }
        $sb.ToString()
    } -OnComplete { param($out) $TxtLic.Text = ($out -join "`n") }
}
Add-WXChildren $licBar @(
    (New-WXButton 'Ver estado' $licStatus 'AccentButton')
    $TxtKey
    (New-WXButton 'Instalar clave' {
        $k = $TxtKey.Text.Trim()
        if ($k -notmatch '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$') { Show-WXMsg 'Formato de clave no válido (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX).'; return }
        Start-WXJob -Title 'Instalar clave de producto' -Arguments @{ Key = $k } -Action {
            param($A)
            Invoke-WXNative cscript.exe @('//nologo', "$env:SystemRoot\System32\slmgr.vbs", '/ipk', $A.Key) -Oem | Out-Null
        }
    })
    (New-WXButton 'Activar en línea' { Start-WXJob -Title 'Activar Windows' -Action { param($A) Invoke-WXNative cscript.exe @('//nologo', "$env:SystemRoot\System32\slmgr.vbs", '/ato') -Oem | Out-Null } })
    (New-WXButton 'Detalles (slmgr /dlv)' { Start-WXJob -Title 'slmgr /dlv' -Action { param($A) Invoke-WXNative cscript.exe @('//nologo', "$env:SystemRoot\System32\slmgr.vbs", '/dlv') -Oem | Out-Null } })
    (New-WXButton 'Configuración > Activación' { Start-Process 'ms-settings:activation' })
)
[void]$licTop.Children.Add($licBar)
[void]$licDock.Children.Add($licTop)
[void]$licDock.Children.Add($TxtLic)
$tabLic.Content = $licDock
[void]$UI.Tabs.Items.Add($tabLic)

# =====================================================================
#  Cabecera: exportar / importar selección, carpeta de datos
# =====================================================================
$UI.BtnExportConfig.Add_Click({
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'Configuración WinX (*.json)|*.json'; $dlg.FileName = 'winx-config.json'
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    $cfg = [ordered]@{
        WinX   = 1
        Apps   = @($Script:AppChecks.GetEnumerator() | Where-Object { $_.Value.IsChecked -eq $true } | ForEach-Object { $_.Key })
        Tweaks = @($Script:TweakChecks.GetEnumerator() | Where-Object { $_.Value.Check.IsChecked -eq $true } | ForEach-Object { $_.Key })
        Appx   = @($Script:AppxChecks.GetEnumerator() | Where-Object { $_.Value.IsChecked -eq $true } | ForEach-Object { $_.Key })
    }
    $cfg | ConvertTo-Json | Set-Content -LiteralPath $dlg.FileName -Encoding UTF8
    Write-WXLog "Selección exportada a $($dlg.FileName)" 'OK'
})
$UI.BtnImportConfig.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Configuración WinX (*.json)|*.json'
    if ($dlg.ShowDialog($Window) -ne $true) { return }
    try { $cfg = Get-Content -LiteralPath $dlg.FileName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Show-WXMsg 'Archivo no válido.' 'Error'; return }
    foreach ($cb in $Script:AppChecks.Values) { $cb.IsChecked = (@($cfg.Apps) -contains $cb.Tag) }
    foreach ($kv in $Script:TweakChecks.GetEnumerator()) { $kv.Value.Check.IsChecked = (@($cfg.Tweaks) -contains $kv.Key) }
    foreach ($kv in $Script:AppxChecks.GetEnumerator()) { $kv.Value.IsChecked = (@($cfg.Appx) -contains $kv.Key) }
    Write-WXLog "Selección importada: $(@($cfg.Apps).Count) apps, $(@($cfg.Tweaks).Count) ajustes, $(@($cfg.Appx).Count) apps preinstaladas. Revisa cada pestaña y pulsa Aplicar/Instalar." 'OK'
})
$UI.BtnOpenData.Add_Click({ Start-Process explorer.exe $Global:WXDataDir })
$UI.BtnClearLog.Add_Click({ $Script:LogLines.Clear(); $UI.TxtLog.Clear() })
$UI.BtnCopyLog.Add_Click({
    try { [System.Windows.Clipboard]::SetText($UI.TxtLog.Text); $UI.TxtStatus.Text = 'Consola copiada al portapapeles' } catch {}
})
$UI.BtnOpenLog.Add_Click({
    if (Test-Path -LiteralPath $Global:WXLogFile) { Start-Process notepad.exe -ArgumentList "`"$Global:WXLogFile`"" }
    else { Show-WXMsg "Aún no existe el archivo de log:`n$Global:WXLogFile" }
})
foreach ($pair in @(@('ChkLogUI', 'UI'), @('ChkLogCmd', 'CMD'), @('ChkLogReg', 'REG'), @('ChkLogBg', 'BG'), @('ChkLogVerbose', 'VERB'))) {
    $chk = $UI[$pair[0]]
    $chk.Tag = $pair[1]
    $chk.Add_Click({
        param($s, $e)
        $Script:LogFilter[$s.Tag] = [bool]$s.IsChecked
        if ($s.Tag -eq 'VERB') { $Global:WXSync.VerboseLog = [bool]$s.IsChecked }
        Update-WXLogView
    })
}

# =====================================================================
#  Eventos de ventana
# =====================================================================
$UI.Tabs.Add_SelectionChanged({
    if ($_.OriginalSource -ne $UI.Tabs) { return }
    $sel = $UI.Tabs.SelectedItem
    if ($sel -eq $UI.TabUninstall -and -not $Script:AllPrograms.Count) { Update-WXProgramList }
})

$Window.Add_ContentRendered({
    try { $UI.TxtSysInfo.Text = Get-WXSystemSummary } catch {}
    Write-WXLog 'WinX iniciado como administrador.' 'OK'
    $u = $Global:WXUpdateInfo
    if ($u) {
        $v = if ($u.Version) { "$($u.Version)".Substring(0, [Math]::Min(7, "$($u.Version)".Length)) } else { '' }
        switch ($u.Status) {
            'updated'  { Write-WXLog "WinX se ha actualizado automáticamente a la última versión ($v)." 'OK' }
            'uptodate' { Write-WXLog "WinX está al día (versión $v)." 'OK' }
            'offline'  { Write-WXLog "No se pudo comprobar si hay una versión nueva de WinX: $($u.Message)" 'WARN' }
            'failed'   { Write-WXLog "No se pudo actualizar WinX (se usa la versión actual): $($u.Message)" 'WARN' }
            'dev'      { Write-WXLog 'Copia local de desarrollo: la actualización automática está desactivada.' 'VERB' }
        }
    }
    Write-WXLog "Registros, copias .reg y estado en: $Global:WXDataDir"
    if (-not (Test-WXWinget)) { Write-WXLog 'winget no encontrado: la pestaña Instalar lo necesita (Instalador de aplicación de Microsoft Store).' 'WARN' }
    Update-WXTweakStates
    Update-WXAppIcons
})

$Window.Add_Closing({
    $fg = Get-WXForegroundJob
    if ($fg) {
        if (-not (Confirm-WX "Hay una tarea en curso ($($fg.Title)). Si cierras ahora puede quedar a medias.`n`n¿Cerrar de todos modos?")) { $_.Cancel = $true; return }
    }
    foreach ($j in @($Script:Jobs)) { try { $j.PS.Stop() } catch {} }
    $Script:Timer.Stop()
})

# =====================================================================
#  MÓDULO: ESTADO DEL SISTEMA (resumen por hitos, rendimiento, procesos,
#  discos y hardware)
# =====================================================================
$stXaml = @'
<ScrollViewer xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" VerticalScrollBarVisibility="Auto">
 <StackPanel Margin="0,0,10,0">
  <WrapPanel>
   <Button x:Name="StRefresh" Content="▶  Analizar el sistema" Style="{DynamicResource AccentButton}"/>
   <Button x:Name="StUpdateAll" Content="⟳  Actualizar todo" ToolTip="Windows, Defender, programas, Tienda y controladores OFICIALES de los fabricantes"/>
   <Button x:Name="StWizard" Content="✦  Asistente de configuración" ToolTip="Controladores oficiales, reinicio automático, aplicaciones, emulación y ajustes: todo seguido y sin estar delante"/>
   <TextBlock x:Name="StWhen" Foreground="#6E8CA3" VerticalAlignment="Center" Margin="8,0,0,6" FontFamily="Cascadia Mono, Consolas" FontSize="11"/>
  </WrapPanel>
  <Grid Margin="0,4,0,14">
   <Border Background="#D9081422" BorderBrush="#16405E" BorderThickness="1" Padding="20,18">
    <Grid>
     <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
     <Grid Width="116" Height="126">
      <Path x:Name="StHex" Data="M58,3 L113,34 L113,94 L58,125 L3,94 L3,34 Z" Stroke="#22D3EE" StrokeThickness="2" Fill="#1422D3EE"/>
      <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
       <TextBlock x:Name="StScore" Text="--" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="44" Foreground="#FFFFFF" HorizontalAlignment="Center"/>
       <TextBlock Text="/ 100" FontFamily="Bahnschrift" FontSize="12" Foreground="#6E8CA3" HorizontalAlignment="Center"/>
      </StackPanel>
     </Grid>
     <StackPanel Grid.Column="1" Margin="24,0,24,0" VerticalAlignment="Center">
      <TextBlock x:Name="StLevel" Text="Analizando el sistema..." FontFamily="Bahnschrift" FontSize="24" Foreground="#FFFFFF"/>
      <TextBlock x:Name="StLevelSub" Foreground="#6E8CA3" Margin="0,2,0,0" TextWrapping="Wrap"
                 Text="La puntuación suma los hitos conseguidos: actualizaciones, protección, discos, espacio, estabilidad, memoria, arranque y recuperación."/>
      <ProgressBar x:Name="StBar" Height="8" Maximum="100" Margin="0,12,0,10" MaxWidth="640" HorizontalAlignment="Stretch"/>
      <UniformGrid x:Name="StLevels" Columns="5" MaxWidth="640" HorizontalAlignment="Stretch"/>
     </StackPanel>
     <StackPanel Grid.Column="2" VerticalAlignment="Center" MinWidth="150">
      <TextBlock x:Name="StHits" Text="--" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="30" Foreground="#22D3EE" HorizontalAlignment="Right"/>
      <TextBlock Text="HITOS CONSEGUIDOS" FontFamily="Bahnschrift" FontSize="11" Foreground="#6E8CA3" HorizontalAlignment="Right"/>
      <TextBlock x:Name="StProbs" Text="--" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="30" Foreground="#FBBF24" HorizontalAlignment="Right" Margin="0,10,0,0"/>
      <TextBlock Text="PROBLEMAS" FontFamily="Bahnschrift" FontSize="11" Foreground="#6E8CA3" HorizontalAlignment="Right"/>
     </StackPanel>
    </Grid>
   </Border>
   <Path Data="M0,14 L0,0 L14,0" Stroke="#22D3EE" StrokeThickness="2" HorizontalAlignment="Left" VerticalAlignment="Top"/>
   <Path Data="M0,14 L14,14 L14,0" Stroke="#22D3EE" StrokeThickness="2" HorizontalAlignment="Right" VerticalAlignment="Bottom"/>
  </Grid>
  <StackPanel Orientation="Horizontal" Margin="0,0,0,8">
   <Rectangle Width="3" Height="15" Fill="#22D3EE" Margin="0,0,9,0"/>
   <TextBlock Text="PROBLEMAS Y SOLUCIONES" FontFamily="Bahnschrift" FontSize="15" Foreground="#E6F7FF"/>
  </StackPanel>
  <StackPanel x:Name="StProblems" Margin="0,0,0,14"/>
  <StackPanel Orientation="Horizontal" Margin="0,0,0,8">
   <Rectangle Width="3" Height="15" Fill="#22D3EE" Margin="0,0,9,0"/>
   <TextBlock Text="HITOS" FontFamily="Bahnschrift" FontSize="15" Foreground="#E6F7FF"/>
  </StackPanel>
  <WrapPanel x:Name="StMilestones"/>
 </StackPanel>
</ScrollViewer>
'@
$StRoot = [Windows.Markup.XamlReader]::Parse($stXaml)
$StUI = @{}
foreach ($m in [regex]::Matches($stXaml, 'x:Name="([^"]+)"')) { $StUI[$m.Groups[1].Value] = $StRoot.FindName($m.Groups[1].Value) }
$Script:StLevelNames = @('Crítico', 'Mejorable', 'Estable', 'Sólido', 'Óptimo')
foreach ($i in 0..4) {
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = "NV.$($i + 1) $($Script:StLevelNames[$i].ToUpper())"; $tb.FontFamily = 'Bahnschrift'; $tb.FontSize = 11
    $tb.Foreground = New-WXBrush '#3E6A86'; $tb.HorizontalAlignment = 'Center'
    [void]$StUI.StLevels.Children.Add($tb)
}

function Invoke-WXStateFix([string]$Fix) {
    switch -Regex ($Fix) {
        '^OpenWU$'       { Start-Process 'ms-settings:windowsupdate' }
        '^Updates$'      { $UI.Tabs.SelectedItem = $tabState; $Script:StateInner.SelectedItem = $tabStUpd }
        '^BlockWUDrivers$' { Invoke-WXTweaks -Tweaks @(Get-WXTweaks | Where-Object { $_.Id -eq 'gpo.wu.drivers' }) -Title 'Bloquear controladores de Windows Update' }
        '^Defender$'     { Start-Process 'windowsdefender:' }
        '^Firewall$'     { Invoke-WXTweaks -Tweaks @(Get-WXTweaks | Where-Object { $_.Id -eq 'sec.firewall' }) -Title 'Activar firewall' }
        '^Trim$'         { Invoke-WXTweaks -Tweaks @(Get-WXTweaks | Where-Object { $_.Id -eq 'perf.trim' }) -Title 'Activar TRIM' }
        '^Devices$'      { Start-Process devmgmt.msc }
        '^Reliability$'  { Start-Process perfmon.exe -ArgumentList '/rel' }
        '^Disks$'        { $UI.Tabs.SelectedItem = $tabState; $Script:StateInner.SelectedItem = $tabStDisks }
        '^Processes$'    { $UI.Tabs.SelectedItem = $tabState; $Script:StateInner.SelectedItem = $tabStProcs }
        '^Power$'        { $UI.Tabs.SelectedItem = $tabState; $Script:StateInner.SelectedItem = $tabStPerf }
        '^Startup$'      { $UI.Tabs.SelectedItem = $tabSecPriv; $Script:SecPrivInner.SelectedItem = $tabAudit; $Script:AuditInner.SelectedItem = $tabPersist }
        '^CleanTemp$'    { Start-WXJob -Title 'Liberar espacio (temporales)' -Action { param($A) Clear-WXTempFiles } -OnComplete { Start-WXStateScore }; Start-Process cleanmgr.exe }
        '^RestorePoint$' { Start-WXJob -Title 'Punto de restauración' -Action { param($A) New-WXRestorePoint 'WinX - estado del sistema' | Out-Null } -OnComplete { Start-WXStateScore } }
    }
}

function New-WXStateProblem($Name, $Detail, $Help, $Fix, [string]$Color = '#FBBF24') {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = New-WXBrush '#D9081422'; $b.BorderBrush = New-WXBrush '#16405E'; $b.BorderThickness = '3,1,1,1'
    $b.BorderBrush = New-WXBrush $Color; $b.Padding = '14,10'; $b.Margin = '0,0,0,8'
    $dp = New-Object System.Windows.Controls.DockPanel
    if ($Fix) {
        $btn = New-WXButton 'Solucionar' { Invoke-WXStateFix "$($this.Tag)" } 'AccentButton' -Tag $Fix
        $btn.Margin = '12,0,0,0'; $btn.VerticalAlignment = 'Center'
        [System.Windows.Controls.DockPanel]::SetDock($btn, 'Right'); [void]$dp.Children.Add($btn)
    }
    $sp = New-Object System.Windows.Controls.StackPanel
    $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = $Name; $t1.FontFamily = 'Bahnschrift'; $t1.FontSize = 15; $t1.Foreground = New-WXBrush '#FFFFFF'
    $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = $Detail; $t2.Foreground = New-WXBrush $Color; $t2.Margin = '0,2,0,2'; $t2.FontFamily = 'Cascadia Mono, Consolas'; $t2.FontSize = 11.5
    $t3 = New-Object System.Windows.Controls.TextBlock; $t3.Text = $Help; $t3.Foreground = New-WXBrush '#8FB3C8'; $t3.TextWrapping = 'Wrap'
    Add-WXChildren $sp @($t1, $t2, $t3)
    [void]$dp.Children.Add($sp)
    $b.Child = $dp
    $b
}

# SYS.STATUS del menú lateral: nivel y puntuación reales del sistema (las 5 barras = nivel 1-5)
function Update-WXSysStatus {
    param([int]$Score, [int]$Level, [string]$LevelName, [string]$Color, [int]$Problems)
    $UI.SysStatusRun.Text = "● $($LevelName.ToUpper()) · $Score"
    $UI.SysStatusRun.Foreground = New-WXBrush $Color
    $UI.SysStatusText.ToolTip = "Estado del sistema: $Score/100 · nivel $Level ($LevelName) · $Problems problema(s). Clic para ver el detalle."
    for ($i = 0; $i -lt 5; $i++) {
        $UI.SysStatusBars.Children[$i].Fill = if ($i -lt $Level) { New-WXBrush $Color } else { New-WXBrush '#1622D3EE' }
    }
}
function Show-WXStateScore($s) {
    $col = switch ($s.Level) { 5 { '#4ADE80' } 4 { '#22D3EE' } 3 { '#FBBF24' } 2 { '#FB923C' } default { '#F87171' } }
    $StUI.StScore.Text = "$($s.Score)"
    $StUI.StHex.Stroke = New-WXBrush $col
    $StUI.StLevel.Text = "Nivel $($s.Level) · $($s.LevelName.ToUpper())"
    $StUI.StLevel.Foreground = New-WXBrush $col
    $StUI.StBar.Value = $s.Score; $StUI.StBar.Foreground = New-WXBrush $col
    for ($i = 0; $i -lt 5; $i++) { $StUI.StLevels.Children[$i].Foreground = New-WXBrush $(if ($i + 1 -eq $s.Level) { $col } elseif ($i + 1 -lt $s.Level) { '#5E8AA6' } else { '#24465E' }) }
    $StUI.StHits.Text = "$($s.Achieved) / $($s.Total)"
    $failed = @($s.Milestones | Where-Object { -not $_.Ok })
    Update-WXSysStatus -Score $s.Score -Level $s.Level -LevelName $s.LevelName -Color $col -Problems ($failed.Count + @($s.Extra).Count)
    $StUI.StProbs.Text = "$($failed.Count + @($s.Extra).Count)"
    $StUI.StProblems.Children.Clear()
    foreach ($m in ($failed | Sort-Object Points -Descending)) {
        [void]$StUI.StProblems.Children.Add((New-WXStateProblem "$(if ($m.Problem) { $m.Problem } else { $m.Name })  (−$($m.Points) pts)" $m.Detail $m.Help $m.Fix '#FB923C'))
    }
    foreach ($e in @($s.Extra)) { [void]$StUI.StProblems.Children.Add((New-WXStateProblem $e.Name $e.Detail $e.Help $e.Fix '#FBBF24')) }
    if (-not $StUI.StProblems.Children.Count) {
        $ok = New-WXText '✔  No hay problemas: todos los hitos están conseguidos.'; $ok.Foreground = New-WXBrush '#4ADE80'
        [void]$StUI.StProblems.Children.Add($ok)
    }
    $StUI.StMilestones.Children.Clear()
    foreach ($m in $s.Milestones) {
        $b = New-Object System.Windows.Controls.Border
        $b.Width = 300; $b.Margin = '0,0,10,10'; $b.Padding = '12,10'
        $b.Background = New-WXBrush $(if ($m.Ok) { '#D9081F1E' } else { '#D9081422' })
        $b.BorderBrush = New-WXBrush $(if ($m.Ok) { '#1E6B4A' } else { '#16405E' }); $b.BorderThickness = '1'
        $b.ToolTip = $m.Help
        $dp = New-Object System.Windows.Controls.DockPanel
        $ico = New-Object System.Windows.Controls.TextBlock
        $ico.Text = if ($m.Ok) { '✔' } else { '○' }; $ico.FontSize = 18; $ico.Width = 28; $ico.VerticalAlignment = 'Top'
        $ico.Foreground = New-WXBrush $(if ($m.Ok) { '#4ADE80' } else { '#3E6A86' })
        [System.Windows.Controls.DockPanel]::SetDock($ico, 'Left'); [void]$dp.Children.Add($ico)
        $pts = New-Object System.Windows.Controls.TextBlock
        $pts.Text = "+$($m.Points)"; $pts.FontFamily = 'Bahnschrift'; $pts.FontSize = 14; $pts.VerticalAlignment = 'Top'; $pts.Margin = '8,0,0,0'
        $pts.Foreground = New-WXBrush $(if ($m.Ok) { '#22D3EE' } else { '#3E6A86' })
        [System.Windows.Controls.DockPanel]::SetDock($pts, 'Right'); [void]$dp.Children.Add($pts)
        $sp = New-Object System.Windows.Controls.StackPanel
        $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = $m.Name; $t1.FontFamily = 'Bahnschrift'; $t1.FontSize = 14; $t1.TextWrapping = 'Wrap'
        $t1.Foreground = New-WXBrush $(if ($m.Ok) { '#FFFFFF' } else { '#9FC3D8' })
        $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = $m.Detail; $t2.FontSize = 11.5; $t2.TextWrapping = 'Wrap'; $t2.Foreground = New-WXBrush '#6E8CA3'; $t2.Margin = '0,3,0,0'
        Add-WXChildren $sp @($t1, $t2)
        [void]$dp.Children.Add($sp)
        $b.Child = $dp
        [void]$StUI.StMilestones.Children.Add($b)
    }
    $StUI.StWhen.Text = "Último análisis: $(Get-Date -Format 'HH:mm:ss')"
}

$Script:StScoring = $false
$Script:StRescore = $false
function Start-WXStateScore {
    # Si ya se está analizando, ese resultado puede estar desfasado: se repite al terminar
    if ($Script:StScoring) { $Script:StRescore = $true; return }
    $Script:StScoring = $true
    $StUI.StLevel.Text = 'Analizando el sistema...'
    Start-WXJob -Background -Title 'Analizar estado del sistema' -Action { param($A) Get-WXSystemScore } -OnComplete {
        param($out)
        $Script:StScoring = $false
        $s = @($out | Where-Object { $_.Milestones })[0]
        if ($s) { Show-WXStateScore $s; Write-WXLog "Estado del sistema: $($s.Score)/100 (nivel $($s.Level), $($s.LevelName)) · $($s.Achieved)/$($s.Total) hitos." 'OK' }
        else { $StUI.StLevel.Text = 'No se pudo analizar el sistema (revisa la consola).' }
        if ($Script:StRescore) { $Script:StRescore = $false; Start-WXStateScore }
    }
}

# Tras cualquier cambio en el sistema: datos nuevos en Resumen y Actualizaciones
$Script:StRefreshTimer = New-Object System.Windows.Threading.DispatcherTimer
$Script:StRefreshTimer.Interval = [TimeSpan]::FromSeconds(2)
$Script:StRefreshTimer.Add_Tick({
    $this.Stop()
    if ($Global:WXSync) { $Global:WXSync.UpdSummary = $null }
    Start-WXStateScore
    if ($Script:DataTabs -and $Script:DataTabs.ContainsKey('updates') -and $Script:DataTabs['updates'].Loaded) { Start-WXDataLoad $Script:DataTabs['updates'] }
})
function Request-WXStateRefresh { $Script:StRefreshTimer.Stop(); $Script:StRefreshTimer.Start() }   # agrupa varias peticiones seguidas
$StUI.StRefresh.Add_Click({ Start-WXStateScore })
$StUI.StUpdateAll.Add_Click({ Start-WXUpdateAll })
$StUI.StWizard.Add_Click({ if (Test-WXWizardPending) { Show-WXWizard -Resume } else { Show-WXWizard } })

# ---------- Rendimiento: métricas en vivo + opciones ----------
$pfXaml = @'
<GroupBox xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Header="Uso en tiempo real">
 <StackPanel>
  <UniformGrid Columns="3">
   <StackPanel Margin="0,0,20,0">
    <DockPanel><TextBlock Text="PROCESADOR" FontFamily="Bahnschrift" FontSize="12" Foreground="#6E8CA3"/><TextBlock x:Name="PfCpu" Text="--" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="22" Foreground="#FFFFFF" HorizontalAlignment="Right"/></DockPanel>
    <ProgressBar x:Name="PfCpuBar" Height="6" Maximum="100" Margin="0,4,0,0"/>
    <TextBlock x:Name="PfCpuTxt" Foreground="#6E8CA3" FontSize="11.5" Margin="0,4,0,0"/>
   </StackPanel>
   <StackPanel Margin="0,0,20,0">
    <DockPanel><TextBlock Text="MEMORIA" FontFamily="Bahnschrift" FontSize="12" Foreground="#6E8CA3"/><TextBlock x:Name="PfRam" Text="--" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="22" Foreground="#FFFFFF" HorizontalAlignment="Right"/></DockPanel>
    <ProgressBar x:Name="PfRamBar" Height="6" Maximum="100" Margin="0,4,0,0"/>
    <TextBlock x:Name="PfRamTxt" Foreground="#6E8CA3" FontSize="11.5" Margin="0,4,0,0"/>
   </StackPanel>
   <StackPanel>
    <DockPanel><TextBlock Text="DISCO" FontFamily="Bahnschrift" FontSize="12" Foreground="#6E8CA3"/><TextBlock x:Name="PfDisk" Text="--" FontFamily="Bahnschrift" FontWeight="Bold" FontSize="22" Foreground="#FFFFFF" HorizontalAlignment="Right"/></DockPanel>
    <ProgressBar x:Name="PfDiskBar" Height="6" Maximum="100" Margin="0,4,0,0"/>
    <TextBlock x:Name="PfDiskTxt" Foreground="#6E8CA3" FontSize="11.5" Margin="0,4,0,0" Text="Actividad de todos los discos"/>
   </StackPanel>
  </UniformGrid>
  <WrapPanel Margin="0,12,0,0">
   <Button x:Name="PfClean" Content="Liberar espacio (temporales)"/>
   <Button x:Name="PfOptimize" Content="Optimizar todas las unidades" ToolTip="TRIM en SSD y desfragmentación en discos duros (Optimize-Volume)"/>
   <Button x:Name="PfResmon" Content="Monitor de recursos"/>
   <Button x:Name="PfTaskmgr" Content="Administrador de tareas"/>
  </WrapPanel>
 </StackPanel>
</GroupBox>
'@
$PfRoot = [Windows.Markup.XamlReader]::Parse($pfXaml)
$PfUI = @{}
foreach ($m in [regex]::Matches($pfXaml, 'x:Name="([^"]+)"')) { $PfUI[$m.Groups[1].Value] = $PfRoot.FindName($m.Groups[1].Value) }
$PfUI.PfClean.Add_Click({ Start-WXJob -Title 'Liberar espacio (temporales)' -Action { param($A) Clear-WXTempFiles } })
$PfUI.PfResmon.Add_Click({ Start-Process resmon.exe })
$PfUI.PfTaskmgr.Add_Click({ Start-Process taskmgr.exe })
$PfUI.PfOptimize.Add_Click({
    if (-not (Confirm-WX 'Se optimizarán todas las unidades fijas: TRIM en los SSD (segundos) y desfragmentación en los discos duros (puede tardar bastante). ¿Continuar?')) { return }
    Start-WXJob -Title 'Optimizar unidades' -Action {
        param($A)
        foreach ($v in @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.FileSystem -eq 'NTFS' })) {
            Write-WXLog "Optimizando $($v.DriveLetter):..." 'STEP'
            try { Optimize-Volume -DriveLetter $v.DriveLetter -ErrorAction Stop; Write-WXLog "$($v.DriveLetter): optimizada." 'OK' } catch { Write-WXLog "$($v.DriveLetter): $($_.Exception.Message)" 'WARN' }
        }
    }
})
$Script:PfCores = [Environment]::ProcessorCount
$Script:PfTimer = New-Object System.Windows.Threading.DispatcherTimer
$Script:PfTimer.Interval = [TimeSpan]::FromSeconds(2)
$Script:PfTimer.Add_Tick({
    if ($UI.Tabs.SelectedItem -ne $tabState -or $Script:StateInner.SelectedItem -ne $tabStPerf) { return }
    try {
        $n = Get-WXPerfNow
        foreach ($p in @(@('PfCpu', $n.Cpu), @('PfRam', $n.Ram), @('PfDisk', $n.Disk))) {
            $PfUI[$p[0]].Text = "$($p[1]) %"
            $PfUI["$($p[0])Bar"].Value = $p[1]
            $PfUI["$($p[0])Bar"].Foreground = New-WXBrush $(if ($p[1] -ge 90) { '#F87171' } elseif ($p[1] -ge 70) { '#FBBF24' } else { '#22D3EE' })
        }
        $PfUI.PfCpuTxt.Text = "$($Script:PfCores) hilos · $($n.Procs) procesos"
        $PfUI.PfRamTxt.Text = "$($n.RamText) en uso"
    } catch {}
})
$Script:PfTimer.Start()

$tabStPerfTmp = New-WXTweakTab 'Rendimiento' 'Rendimiento' 'Opciones de rendimiento: energía, juegos, procesador, interfaz y discos. Se pueden deshacer.' @($PfRoot)
$perfContent = $tabStPerfTmp.Content; $tabStPerfTmp.Content = $null

# ---------- Subpestañas de datos ----------
$tabStProcs = New-WXDataTab -Key 'procs' -Header 'Procesos' -Loader 'Get-WXTopProcesses' -DetailWidth 340 `
    -Intro 'Programas que más procesador y memoria están usando ahora mismo.' `
    -Columns @(@{ H = 'Proceso'; B = 'Proceso'; W = '2*' }, @{ H = 'PID'; B = 'PID'; W = '70' }, @{ H = 'CPU %'; B = 'CPU'; W = '70' }, @{ H = 'Memoria (MB)'; B = 'MemoriaMB'; W = '110' }, @{ H = 'Hilos'; B = 'Hilos'; W = '60' }, @{ H = 'Ruta'; B = 'Ruta'; W = '3*' }) `
    -Summary { param($rows) "$($rows.Count) procesos activos · {0:N0} MB en total" -f (($rows | Measure-Object MemoriaMB -Sum).Sum) } `
    -Buttons @(
        @{ Text = 'Terminar proceso'; NeedRow = $true; Style = 'DangerButton'; Action = { param($s, $r)
            if ($r.PID -le 4) { Show-WXMsg 'No se puede terminar un proceso del sistema.'; return }
            if (-not (Confirm-WX "¿Terminar $($r.Proceso) (PID $($r.PID))? Se perderá lo que no esté guardado.")) { return }
            try { Stop-Process -Id $r.PID -Force -ErrorAction Stop; Write-WXLog "Proceso $($r.Proceso) terminado." 'OK'; Start-WXDataLoad $s } catch { Show-WXMsg $_.Exception.Message 'Error' } } },
        @{ Text = 'Abrir ubicación'; NeedRow = $true; Action = { param($s, $r) Open-WXLocation $r.XPath } },
        @{ Text = 'Analizar con Defender'; NeedRow = $true; Action = { param($s, $r) Start-WXDefenderFileScan $r.XPath } },
        @{ Text = 'Administrador de tareas'; Action = { param($s, $r) Start-Process taskmgr.exe } }
    )
$tabStDisks = New-WXDataTab -Key 'disks' -Header 'Discos' -Loader 'Get-WXDiskHealth' -DetailWidth 270 `
    -Intro 'Salud de cada disco físico (SMART, temperatura, desgaste, horas de uso, errores) y espacio libre de cada unidad.' `
    -Columns @(@{ H = 'Disco / unidad'; B = 'Nombre'; W = '2*'; M = 180 }, @{ H = 'Tipo'; B = 'Tipo'; W = '110' }, @{ H = 'Salud'; B = 'Salud'; W = '90' },
               @{ H = 'Capacidad / libre'; B = 'Libre'; W = '200' }, @{ H = 'Temp. / desgaste'; B = 'TempDesgaste'; W = '130' }, @{ H = 'Detalle'; B = 'Detalle'; W = '2*'; M = 130 }) `
    -Summary { param($rows) "$(@($rows | Where-Object { $_.Categoria -eq 'Disco físico' }).Count) discos · $(@($rows | Where-Object { $_.Categoria -eq 'Volumen' }).Count) unidades · $(@($rows | Where-Object { $_.Sev -le 1 }).Count) con avisos" } `
    -Buttons @(
        @{ Text = 'Optimizar unidad'; NeedRow = $true; Tip = 'TRIM en SSD o desfragmentación en HDD'; Action = { param($s, $r)
            if (-not $r.XLetter) { Show-WXMsg 'Selecciona una unidad (fila "Volumen").'; return }
            Start-WXJob -Title "Optimizar $($r.XLetter):" -Arguments @{ L = $r.XLetter } -Action { param($A) Optimize-Volume -DriveLetter $A.L -ErrorAction Stop; Write-WXLog "$($A.L): optimizada." 'OK' } } },
        @{ Text = 'Comprobar errores'; NeedRow = $true; Action = { param($s, $r)
            if (-not $r.XLetter) { Show-WXMsg 'Selecciona una unidad (fila "Volumen").'; return }
            Start-Process cmd.exe -ArgumentList "/k title WinX - CHKDSK $($r.XLetter): & chkdsk $($r.XLetter): /scan" } },
        @{ Text = 'Liberar espacio'; NeedRow = $true; Action = { param($s, $r) if ($r.XLetter) { Start-Process cleanmgr.exe -ArgumentList "/d $($r.XLetter)" } else { Start-Process cleanmgr.exe } } },
        @{ Text = 'Administración de discos'; Action = { param($s, $r) Start-Process diskmgmt.msc } },
        @{ Text = 'Instalar CrystalDiskInfo'; Tip = 'Herramienta gratuita con todos los atributos SMART'; Action = { param($s, $r) Start-WXJob -Title 'Instalar CrystalDiskInfo' -Action { param($A) Install-WXApp 'CrystalDewWorld.CrystalDiskInfo' } } }
    )
$tabStHw = New-WXDataTab -Key 'hardware' -Header 'Hardware' -Loader 'Get-WXHardwareInfo' -DetailWidth 360 `
    -Intro 'Componentes del equipo, controladores con errores, batería, índice de estabilidad y bloqueos de los últimos 30 días.' `
    -Columns @(@{ H = 'Categoría'; B = 'Categoria'; W = '120' }, @{ H = 'Elemento'; B = 'Elemento'; W = '2*' }, @{ H = 'Valor'; B = 'Valor'; W = '3*' }, @{ H = 'Estado'; B = 'Estado'; W = '90' }) `
    -Summary { param($rows) "$(@($rows | Where-Object { $_.Estado -eq 'Problema' }).Count) problemas · $(@($rows | Where-Object { $_.Estado -eq 'Aviso' }).Count) avisos" } `
    -Buttons @(
        @{ Text = 'Administrador de dispositivos'; Action = { param($s, $r) Start-Process devmgmt.msc } },
        @{ Text = 'Monitor de confiabilidad'; Action = { param($s, $r) Start-Process perfmon.exe -ArgumentList '/rel' } },
        @{ Text = 'Informe de batería'; Action = { param($s, $r)
            $f = Join-Path $Global:WXDataDir ('bateria_{0:yyyyMMdd_HHmm}.html' -f (Get-Date))
            Start-WXJob -Title 'Informe de batería' -Arguments @{ F = $f } -Action { param($A) Invoke-WXNative powercfg.exe @('/batteryreport', '/output', $A.F) -Oem | Out-Null; if (Test-Path $A.F) { Start-Process $A.F } else { Write-WXLog 'Este equipo no tiene batería o no se pudo generar el informe.' 'WARN' } } } },
        @{ Text = 'Información del sistema'; Action = { param($s, $r) Start-Process msinfo32.exe } }
    )

# ---------- Actualizaciones (controladores SIEMPRE oficiales) ----------
# Lo que no se puede descargar de forma automática (el fabricante lo bloquea): se ofrece abrir su web oficial
function Show-WXManualPages($out) {
    $pages = @($out | Where-Object { $_ -and $_.PSObject.Properties['Url'] -and $_.Url })
    if (-not $pages.Count) { return }
    $list = ($pages | ForEach-Object { "  • $($_.Name)$(if ($_.PSObject.Properties['Tool'] -and $_.Tool) { ": $($_.Tool)" } else { ': descarga manual desde su web' })" }) -join "`n"
    if (Confirm-WX ("Estos fabricantes no permiten la descarga automática; termina desde sus webs OFICIALES:`n`n$list`n`n¿Abrir esas páginas ahora?")) {
        foreach ($p in $pages) { Start-Process $p.Url }
    }
}
function Start-WXUpdateAll {
    $sum = if ($Global:WXSync.UpdSummary) { $Global:WXSync.UpdSummary } else { $null }
    $msg = "Se actualizará todo lo posible, en este orden:`n`n  1. Firmas de Microsoft Defender`n  2. Windows Update (solo sistema; NUNCA controladores)`n  3. Programas con winget`n  4. Apps de Microsoft Store`n  5. Controladores OFICIALES, instalados de forma autónoma: NVIDIA (API oficial, firma verificada), placas/portátiles ASUS (API oficial, SHA-256 verificado), Dell/Lenovo/HP (sus herramientas). Solo los fabricantes que no lo permiten (AMD, MSI, Gigabyte...) abren su web" +
        $(if ($sum) { "`n`nPendiente ahora: $($sum.Windows) de Windows · $($sum.Apps) programas · $([int]$sum.DriverGeneric + [int]$sum.DriverOld) controladores por revisar" } else { '' }) +
        "`n`nPuede tardar bastante y algunos programas se cerrarán mientras se actualizan. ¿Continuar?"
    if (-not (Confirm-WX $msg)) { return }
    Start-WXJob -Title 'Actualizar todo' -Arguments @{ Restore = (Test-WXRestoreChecked) } -Action { param($A) Update-WXEverything -Restore $A.Restore } -OnComplete {
        param($out)
        Show-WXManualPages $out
        if ($Script:DataTabs['updates'].Loaded) { Start-WXDataLoad $Script:DataTabs['updates'] }
        Start-WXStateScore
    }
}
function Invoke-WXUpdateRow($s, $r) {
    switch ($r.XKind) {
        'WU' {
            Start-WXJob -Title "Instalar: $($r.Nombre)" -Arguments @{ Id = $r.XId } -Context @{ K = $s.Key } -Action { param($A) Install-WXWindowsUpdates -UpdateIds @($A.Id) } -OnComplete { param($o, $c) Start-WXDataLoad $Script:DataTabs[$c.K]; Start-WXStateScore }
        }
        'Winget' {
            # Con los mismos reintentos que "Solo programas" y la barra de progreso en su fila
            if (Get-WXForegroundJob) { Show-WXMsg "Ya hay una tarea en curso ($((Get-WXForegroundJob).Title)). Espera a que termine."; return }
            Set-WXProgress "Winget|$($r.XId)" -Text 'En cola' -State queued
            Start-WXJob -Title "Actualizar $($r.Nombre)" -Arguments @{ Id = $r.XId } -Context @{ K = $s.Key } -Action {
                param($A)
                Update-WXAllApps -Ids @($A.Id)
            } -OnComplete { param($o, $c) Show-WXManualPages $o; Start-WXDataLoad $Script:DataTabs[$c.K] }
        }
        'OfficialDriver' {
            $it = $r.XItem
            if ($it.Method -eq 'Web') { Start-Process $it.Url; return }
            if ($it.Status -eq 'Al día' -and -not (Confirm-WX "$($it.Name) ya está al día ($($it.Installed)). ¿Reinstalarlo igualmente?")) { return }
            $copy = $it.PSObject.Copy(); $copy.Selected = $true
            Start-WXJob -Title "Controlador oficial: $($it.Vendor) $($it.Category)" -Arguments @{ Items = @($copy) } -Context @{ K = $s.Key } -Action { param($A) Invoke-WXOfficialDrivers -Items $A.Items } -OnComplete {
                param($o, $c)
                $res = @($o | Where-Object { $_.DriverResult })[0]
                foreach ($m in @($res.Manual)) { if ($m.Url) { Start-Process $m.Url } }
                if ($res.Reboot -and (Confirm-WX 'Controlador instalado. ¿Reiniciar ahora para completarlo?')) { Restart-Computer -Force }
                Start-WXDataLoad $Script:DataTabs[$c.K]
            }
        }
        'Driver' {
            # Un dispositivo con controlador genérico o antiguo: se aplica el plan oficial completo (solo lo pendiente)
            Start-WXJob -Title 'Controladores oficiales pendientes' -Context @{ K = $s.Key } -Action { param($A) Invoke-WXOfficialDrivers -Items @(Get-WXDriverPlan) } -OnComplete {
                param($o, $c)
                $res = @($o | Where-Object { $_.DriverResult })[0]
                foreach ($m in @($res.Manual)) { if ($m.Url) { Start-Process $m.Url } }
                if ($res.Reboot -and (Confirm-WX 'Controladores instalados. ¿Reiniciar ahora para completarlos?')) { Restart-Computer -Force }
                Start-WXDataLoad $Script:DataTabs[$c.K]
            }
        }
        'DriverTool' {
            if ($r.XId) {
                Start-WXJob -Title "Herramienta oficial: $($r.XVendor)" -Arguments @{ V = [pscustomobject]@{ Name = $r.XVendor; Tool = $r.Nombre; Id = $r.XId; Source = $r.XSource; Key = $r.XVendor } } -Action {
                    param($A)
                    if (-not (Test-WXStoreAppInstalled $A.V.Id $A.V.Source)) { Install-WXVendorTool $A.V } else { Write-WXLog "$($A.V.Tool) ya está instalada: ábrela para buscar controladores." 'OK' }
                    [void](Invoke-WXVendorDriverUpdate $A.V)
                }
            }
            if ($r.XUrl) { Start-Process $r.XUrl } elseif (-not $r.XId) { Show-WXMsg 'Busca el controlador oficial en la web del fabricante del dispositivo.' }
        }
        default { if ($r.XUrl) { Start-Process $r.XUrl } }
    }
}
$tabStUpd = New-WXDataTab -Key 'updates' -Header 'Actualizaciones' -Loader 'Get-WXAllPendingUpdates' -DetailWidth 340 -Progress `
    -Intro 'Windows y Defender (Windows Update), programas desactualizados (winget) y controladores. Los controladores se obtienen SIEMPRE del fabricante oficial (NVIDIA, AMD, Intel, ASUS...), nunca de Windows Update. La búsqueda tarda unos segundos.' `
    -Columns @(@{ H = 'Tipo'; B = 'Tipo'; W = '150' }, @{ H = 'Nombre'; B = 'Nombre'; W = '3*'; M = 200 }, @{ H = 'Instalado'; B = 'Actual'; W = '160' }, @{ H = 'Disponible'; B = 'Nueva'; W = '150' }, @{ H = 'Detalle'; B = 'Detalle'; W = '2*'; M = 120 }) `
    -Filters @(
        @{ Name = 'Win'; Text = 'Windows y Defender'; Checked = $true }, @{ Name = 'Apps'; Text = 'Programas'; Checked = $true },
        @{ Name = 'Drv'; Text = 'Controladores'; Checked = $true }) `
    -RowFilter { param($r, $f) switch -Regex ($r.Tipo) { '^(Windows|Defender)$' { $f.Win } '^Programa$' { $f.Apps } default { $f.Drv } } } `
    -Summary { param($rows)
        $w = @($rows | Where-Object { $_.Tipo -in 'Windows', 'Defender' }).Count; $p = @($rows | Where-Object { $_.Tipo -eq 'Programa' }).Count; $d = @($rows | Where-Object { $_.Tipo -like 'Controlador*' -and $_.Sev -lt 2 }).Count
        "$w de Windows/Defender · $p programas · $d controladores por revisar" } `
    -Buttons @(
        @{ Text = '⟳  Actualizar todo'; Style = 'AccentButton'; Action = { param($s, $r) Start-WXUpdateAll } },
        @{ Text = 'Actualizar seleccionado'; NeedRow = $true; Action = { param($s, $r) Invoke-WXUpdateRow $s $r } },
        @{ Text = 'Solo programas'; Action = { param($s, $r)
            if (-not (Test-WXWingetOrOffer)) { return }
            Start-WXJob -Title 'Actualizar programas' -Context @{ K = $s.Key } -Action { param($A) Update-WXAllApps } -OnComplete { param($o, $c) Show-WXManualPages $o; Start-WXDataLoad $Script:DataTabs[$c.K] } } },
        @{ Text = 'Solo Windows'; Action = { param($s, $r) Start-WXJob -Title 'Windows Update (sistema)' -Context @{ K = $s.Key } -Action { param($A) Install-WXWindowsUpdates } -OnComplete { param($o, $c) Start-WXDataLoad $Script:DataTabs[$c.K] } } },
        @{ Text = 'Bloquear controladores de Windows Update'; Tip = 'Impide que Windows Update sustituya tus controladores oficiales por los suyos'; Action = { param($s, $r) Invoke-WXTweaks -Tweaks @(Get-WXTweaks | Where-Object { $_.Id -eq 'gpo.wu.drivers' }) -Title 'Bloquear controladores de Windows Update' } },
        @{ Text = 'Windows Update'; Action = { param($s, $r) Start-Process 'ms-settings:windowsupdate' } }
    )
# ---------- Ensamblar el módulo ----------
$tabState = New-Object System.Windows.Controls.TabItem
$tabState.Header = 'Estado del sistema'
$Script:StateInner = New-Object System.Windows.Controls.TabControl
$tabStSummary = New-Object System.Windows.Controls.TabItem; $tabStSummary.Header = 'Resumen'; $tabStSummary.Content = $StRoot
$tabStPerf = New-Object System.Windows.Controls.TabItem; $tabStPerf.Header = 'Rendimiento'; $tabStPerf.Content = $perfContent
foreach ($t in $tabStSummary, $tabStUpd, $tabStPerf, $tabStProcs, $tabStDisks, $tabStHw) { [void]$Script:StateInner.Items.Add($t) }
$Script:StateInner.Add_SelectionChanged({
    if ($_.OriginalSource -ne $Script:StateInner) { return }
    $k = $Script:StateInner.SelectedItem.Tag
    if ($k -and $Script:DataTabs.ContainsKey($k) -and -not $Script:DataTabs[$k].Loaded) { Start-WXDataLoad $Script:DataTabs[$k] }
})
$tabState.Content = $Script:StateInner
$UI.Tabs.Items.Insert(0, $tabState)
$UI.Tabs.SelectedIndex = 0
$Window.Add_ContentRendered({ Start-WXStateScore })
# SYS.STATUS está dentro de la plantilla del menú lateral: se busca en la plantilla
[void]$UI.Tabs.ApplyTemplate()
foreach ($n in 'SysStatusText', 'SysStatusRun', 'SysStatusBars') { $UI[$n] = $UI.Tabs.Template.FindName($n, $UI.Tabs) }
# Clic en SYS.STATUS: abre Estado del sistema > Resumen
$UI.SysStatusText.Cursor = 'Hand'
$UI.SysStatusText.Add_MouseLeftButtonUp({ $UI.Tabs.SelectedItem = $tabState; $Script:StateInner.SelectedItem = $tabStSummary })

# ---------- Asistente de configuración ----------
. (Join-Path $WXRoot 'ui\Wizard.ps1')
$Window.Add_ContentRendered({ try { Invoke-WXWizardStartup -AutoContinue:$Asistente } catch { Write-WXLog "Asistente: $($_.Exception.Message)" 'ERROR' } })


# ---------- Estilo HUD: iconos del menú lateral y títulos en mayúsculas ----------
$Script:NavIcons = @{
    'Estado del sistema' = 0xE9D9; 'Instalar' = 0xE896; 'Desinstalar' = 0xE74D; 'Seguridad y privacidad' = 0xEA18; 'Ajustes' = 0xE713
    'Sistema' = 0xE770; 'Medios' = 0xE88E; 'Licencia' = 0xE8D7
}
foreach ($t in $UI.Tabs.Items) {
    $h = "$($t.Header)"
    if ($Script:NavIcons.ContainsKey($h)) { $t.Tag = [string][char]$Script:NavIcons[$h] }
    $t.Header = $h.ToUpper()
}
foreach ($inner in @($Script:StateInner, $Script:UninstallInner, $Script:SecPrivInner, $Script:AuditInner, $Script:DirInner)) {
    if ($inner) { foreach ($t in $inner.Items) { $t.Header = "$($t.Header)".ToUpper() } }
}

$Script:Timer.Start()
[void]$Window.ShowDialog()
