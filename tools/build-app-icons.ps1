$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName WindowsBase, PresentationCore

$root = Split-Path -Parent $PSScriptRoot
$resources = Join-Path $root 'android/app/src/main/res'
$namespace = 'http://schemas.android.com/apk/res/android'
[xml]$foreground = Get-Content -LiteralPath (Join-Path $resources 'drawable/ic_launcher_foreground.xml') -Raw
[xml]$background = Get-Content -LiteralPath (Join-Path $resources 'drawable/ic_launcher_background.xml') -Raw
$gradient = $background.shape.gradient

function Get-Color([string]$hex) {
    [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
}

function Get-Brush([string]$hex, [double]$opacity = 1) {
    $brush = [System.Windows.Media.SolidColorBrush]::new((Get-Color $hex))
    $brush.Opacity = $opacity
    $brush
}

$tile = [System.Windows.Media.LinearGradientBrush]::new()
$tile.GradientStops.Add([System.Windows.Media.GradientStop]::new((Get-Color $gradient.GetAttribute('startColor', $namespace)), 0))
$tile.GradientStops.Add([System.Windows.Media.GradientStop]::new((Get-Color $gradient.GetAttribute('centerColor', $namespace)), 0.5))
$tile.GradientStops.Add([System.Windows.Media.GradientStop]::new((Get-Color $gradient.GetAttribute('endColor', $namespace)), 1))
$paths = foreach ($path in $foreground.vector.path) {
    $geometry = [System.Windows.Media.Geometry]::Parse($path.GetAttribute('pathData', $namespace))
    $fill = $path.GetAttribute('fillColor', $namespace)
    $alpha = $path.GetAttribute('fillAlpha', $namespace)
    $stroke = $path.GetAttribute('strokeColor', $namespace)
    $pen = if ($stroke) {
        $line = [System.Windows.Media.Pen]::new((Get-Brush $stroke), [double]$path.GetAttribute('strokeWidth', $namespace))
        $line.StartLineCap = $line.EndLineCap = 'Round'
        $line.LineJoin = 'Round'
        $line
    }
    [pscustomobject]@{
        Geometry = $geometry
        Fill = if ($fill) { Get-Brush $fill $(if ($alpha) { [double]$alpha } else { 1 }) }
        Pen = $pen
    }
}

function New-IconPng([int]$size, [switch]$circle) {
    $visual = [System.Windows.Media.DrawingVisual]::new()
    $drawing = $visual.RenderOpen()
    $width = if ($circle) { 72 } else { 86 }
    $inset = (108 - $width) / 2
    try {
        $drawing.PushTransform([System.Windows.Media.ScaleTransform]::new($size / $width, $size / $width))
        $drawing.PushTransform([System.Windows.Media.TranslateTransform]::new(-$inset, -$inset))
        if ($circle) {
            $drawing.DrawEllipse($tile, $null, [System.Windows.Point]::new(54, 54), 36, 36)
        } else {
            $drawing.DrawRoundedRectangle($tile, $null, [System.Windows.Rect]::new(11, 11, 86, 86), 21, 21)
            $rim = [System.Windows.Media.Pen]::new((Get-Brush '#FFFFFF' 0.19), 0.8)
            $drawing.DrawRoundedRectangle($null, $rim, [System.Windows.Rect]::new(11.7, 11.7, 84.6, 84.6), 20.3, 20.3)
        }
        foreach ($path in $paths) {
            $drawing.DrawGeometry($path.Fill, $path.Pen, $path.Geometry)
        }
    } finally {
        $drawing.Close()
    }
    $bitmap = [System.Windows.Media.Imaging.RenderTargetBitmap]::new($size, $size, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $encoder = [System.Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $buffer = [IO.MemoryStream]::new()
    try {
        $encoder.Save($buffer)
        ,$buffer.ToArray()
    } finally {
        $buffer.Dispose()
    }
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$frames = foreach ($size in $sizes) {
    [pscustomobject]@{ Size = $size; Bytes = (New-IconPng $size) }
}
$icon = [IO.BinaryWriter]::new([IO.MemoryStream]::new())
try {
    $icon.Write([uint16]0)
    $icon.Write([uint16]1)
    $icon.Write([uint16]$frames.Count)
    $offset = 6 + 16 * $frames.Count
    foreach ($frame in $frames) {
        $edge = [byte]($frame.Size % 256)
        $icon.Write([byte[]]@($edge, $edge, 0, 0))
        $icon.Write([uint16]1)
        $icon.Write([uint16]32)
        $icon.Write([uint32]$frame.Bytes.Length)
        $icon.Write([uint32]$offset)
        $offset += $frame.Bytes.Length
    }
    foreach ($frame in $frames) { $icon.Write([byte[]]$frame.Bytes) }
    [IO.File]::WriteAllBytes((Join-Path $root 'windows/runner/resources/app_icon.ico'), $icon.BaseStream.ToArray())
} finally {
    $icon.Dispose()
}

$densities = @{ mdpi = 48; hdpi = 72; xhdpi = 96; xxhdpi = 144; xxxhdpi = 192 }
foreach ($entry in $densities.GetEnumerator()) {
    [IO.File]::WriteAllBytes((Join-Path $resources "mipmap-$($entry.Key)/ic_launcher.png"), (New-IconPng $entry.Value))
}

$preview = Join-Path $root 'build/branding'
[IO.Directory]::CreateDirectory($preview) | Out-Null
[IO.File]::WriteAllBytes((Join-Path $preview 'study-alarm-windows.png'), (New-IconPng 256))
[IO.File]::WriteAllBytes((Join-Path $preview 'study-alarm-android.png'), (New-IconPng 256 -Circle))
