<#
    Actualización automática de WinX al arrancar.

    Solo actúa en copias instaladas con "irm ... | iex" (las que tienen version.txt con el
    commit instalado). Una copia de desarrollo (con .git o sin version.txt) no se toca.

    1. Pregunta a GitHub cuál es el último commit de la rama (5 s como máximo).
    2. Si es distinto del instalado, descarga ese commit exacto (.zip de github.com),
       sustituye los archivos de la aplicación (conserva local\) y guarda la versión nueva.
    3. WinX.ps1 se vuelve a lanzar para arrancar ya con la versión nueva.

    Sin conexión o si GitHub no responde, WinX arranca con la versión que hay.
    Se desactiva con:  WinX.ps1 -SinActualizar
#>

$Global:WXRepo   = 'Romezzn/WinX'
$Global:WXBranch = 'main'

function Get-WXInstalledVersion([string]$Root) {
    $f = Join-Path $Root 'version.txt'
    if (Test-Path -LiteralPath $f) { (Get-Content -LiteralPath $f -TotalCount 1 -ErrorAction SilentlyContinue).Trim() }
}

function Show-WXUpdateSplash([string]$Text) {
    try {
        $w = New-Object System.Windows.Window
        $w.WindowStyle = 'None'; $w.ResizeMode = 'NoResize'; $w.SizeToContent = 'WidthAndHeight'
        $w.WindowStartupLocation = 'CenterScreen'; $w.Topmost = $true; $w.ShowInTaskbar = $true; $w.Title = 'WinX'
        $w.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#071220')
        $w.BorderBrush = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#22D3EE'); $w.BorderThickness = 1
        $ico = Join-Path $Global:WXRoot 'assets\winx.ico'
        if (Test-Path -LiteralPath $ico) {
            # En memoria: si se carga desde la ruta, el archivo queda bloqueado y no se puede sustituir
            try { $w.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.IO.MemoryStream (, [IO.File]::ReadAllBytes($ico))), 'None', 'OnLoad') } catch {}
        }
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.Margin = '28,20,28,22'
        $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = 'WINX'; $t1.FontFamily = 'Bahnschrift'; $t1.FontSize = 22
        $t1.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#22D3EE')
        $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = $Text; $t2.FontFamily = 'Cascadia Mono, Consolas'; $t2.FontSize = 12; $t2.Margin = '0,8,0,10'
        $t2.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#8FB3C8')
        $pb = New-Object System.Windows.Controls.ProgressBar; $pb.IsIndeterminate = $true; $pb.Height = 4; $pb.Width = 300
        $pb.Foreground = $t1.Foreground; $pb.Background = $w.Background; $pb.BorderThickness = 0
        [void]$sp.Children.Add($t1); [void]$sp.Children.Add($t2); [void]$sp.Children.Add($pb)
        $w.Content = $sp
        $w.Show()
        # Dibujar la ventana antes de seguir (la descarga bloquea este hilo)
        $w.Dispatcher.Invoke([action] {}, [System.Windows.Threading.DispatcherPriority]::Background)
        $w
    } catch { $null }
}

function Invoke-WXSelfUpdate {
    # Devuelve @{ Status = 'dev' | 'uptodate' | 'offline' | 'updated' | 'failed'; Version; Message }
    param([Parameter(Mandatory)][string]$Root)
    $cur = Get-WXInstalledVersion $Root
    if ((Test-Path -LiteralPath (Join-Path $Root '.git')) -or -not $cur) { return @{ Status = 'dev' } }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

    try {
        $latest = "$(Invoke-RestMethod -Uri "https://api.github.com/repos/$Global:WXRepo/commits/$Global:WXBranch" `
                    -Headers @{ Accept = 'application/vnd.github.sha'; 'User-Agent' = 'WinX-updater' } -TimeoutSec 5 -UseBasicParsing)".Trim()
    } catch { return @{ Status = 'offline'; Version = $cur; Message = $_.Exception.Message } }
    if ($latest -notmatch '^[0-9a-f]{40}$') { return @{ Status = 'offline'; Version = $cur; Message = 'Respuesta inesperada de GitHub' } }
    if ($latest -eq $cur) { return @{ Status = 'uptodate'; Version = $cur } }

    $splash = Show-WXUpdateSplash 'Descargando la nueva versión...'
    $tmp = Join-Path $env:TEMP ("winx_upd_{0}" -f [guid]::NewGuid().ToString('N'))
    $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try {
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $zip = Join-Path $tmp 'winx.zip'
        Invoke-WebRequest -Uri "https://github.com/$Global:WXRepo/archive/$latest.zip" -OutFile $zip -UseBasicParsing -TimeoutSec 120
        Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
        $src = Get-ChildItem -LiteralPath $tmp -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'WinX.ps1') } | Select-Object -First 1
        if (-not $src) { throw 'El paquete descargado no contiene WinX.ps1.' }
        # Comprobar que el paquete se puede leer antes de sustituir nada
        $errs = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $src.FullName 'WinX.ps1'), [ref]$null, [ref]$errs)
        if ($errs) { throw "El WinX.ps1 descargado tiene errores: $($errs[0].Message)" }

        # Espejo de la versión nueva; local\ (botones personales) y version.txt se conservan.
        # Si un archivo está en uso (p. ej. otra ventana de WinX de una versión antigua) se reintenta unos segundos.
        $rc = robocopy $src.FullName $Root /MIR /XD local /XF version.txt /R:8 /W:1 /NFL /NDL /NJH /NJS /NP
        if ($LASTEXITCODE -ge 8) {
            $busy = @($rc | Where-Object { "$_" -match 'ERROR 32|siendo utilizado|being used' }).Count
            if ($busy) { throw 'Algún archivo de WinX está en uso por otra ventana de WinX abierta. Ciérrala y vuelve a abrir WinX para terminar de actualizar.' }
            throw "No se pudieron copiar los archivos (robocopy $LASTEXITCODE): $(($rc | Where-Object { "$_".Trim() } | Select-Object -Last 3) -join ' ')"
        }
        Get-ChildItem -LiteralPath $Root -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
        Set-Content -LiteralPath (Join-Path $Root 'version.txt') -Value $latest -Encoding ASCII
        @{ Status = 'updated'; Version = $latest; Previous = $cur }
    } catch {
        @{ Status = 'failed'; Version = $cur; Message = $_.Exception.Message }
    } finally {
        $ProgressPreference = $old
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        if ($splash) { try { $splash.Close() } catch {} }
    }
}
