<#
.SYNOPSIS
    Genera assets\winx.png (512 px) y assets\winx.ico (16-256 px) a partir de assets\logo.xaml.
    Solo hace falta volver a ejecutarlo si se cambia el logo.
#>
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$dir = $PSScriptRoot
$xaml = Get-Content -LiteralPath (Join-Path $dir 'logo.xaml') -Raw -Encoding UTF8

function Get-LogoPng([int]$Size) {
    $canvas = [Windows.Markup.XamlReader]::Parse($xaml)
    $vb = New-Object System.Windows.Controls.Viewbox
    $vb.Child = $canvas; $vb.Width = $Size; $vb.Height = $Size
    $vb.Measure((New-Object System.Windows.Size $Size, $Size))
    $vb.Arrange((New-Object System.Windows.Rect 0, 0, $Size, $Size))
    $vb.UpdateLayout()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($vb)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object IO.MemoryStream
    $enc.Save($ms)
    , $ms.ToArray()
}

# Imagen DIB de 32 bits (BGRA + máscara AND) para los tamaños pequeños del .ico
function Get-LogoDib([int]$Size) {
    $canvas = [Windows.Markup.XamlReader]::Parse($xaml)
    $vb = New-Object System.Windows.Controls.Viewbox
    $vb.Child = $canvas; $vb.Width = $Size; $vb.Height = $Size
    $vb.Measure((New-Object System.Windows.Size $Size, $Size))
    $vb.Arrange((New-Object System.Windows.Rect 0, 0, $Size, $Size))
    $vb.UpdateLayout()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($vb)
    $conv = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap $bmp, ([System.Windows.Media.PixelFormats]::Bgra32), $null, 0
    $stride = $Size * 4
    $px = New-Object byte[] ($stride * $Size)
    $conv.CopyPixels($px, $stride, 0)
    $ms = New-Object IO.MemoryStream
    $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$Size); $w.Write([int32]($Size * 2))
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]0); $w.Write([uint32]0)
    $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $Size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }      # de abajo arriba
    $maskStride = [int]([math]::Ceiling($Size / 32) * 4)
    $w.Write((New-Object byte[] ($maskStride * $Size)))                                # máscara vacía (usa el alfa)
    $w.Flush()
    , $ms.ToArray()
}
[IO.File]::WriteAllBytes((Join-Path $dir 'winx.png'), (Get-LogoPng 512))

# ICO: 256 px en PNG y el resto en DIB clásico (compatible con todo)
$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$images = @(foreach ($s in $sizes) { if ($s -ge 256) { , (Get-LogoPng $s) } else { , (Get-LogoDib $s) } })
$ms = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $ms
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $images[$i].Length
    $w.Write([byte]($s % 256)); $w.Write([byte]($s % 256))   # 256 se escribe como 0
    $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$len); $w.Write([uint32]$offset)
    $offset += $len
}
foreach ($img in $images) { $w.Write($img) }
$w.Flush()
[IO.File]::WriteAllBytes((Join-Path $dir 'winx.ico'), $ms.ToArray())
"Generados winx.png y winx.ico en $dir"
