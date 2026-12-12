# Regenerate the screen-printed scale on the walnut TV. Run on Windows, then import in Godot.
# One model unit is the height of the picture. Sample the red channel of the opaque mask.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$path = Join-Path $PSScriptRoot '../../app/godot/assets/screen_styles/walnut_tuner.png'
$scale = 4
# Only the top .58 units of the panel have ink. Omit the speaker from the mask.
$width = 512
$height = 1024
$pixels = $width / .29
$originY = $height / 2 + .24 * $pixels
$canvas = [Drawing.Bitmap]::new($width * $scale, $height * $scale, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
$ink = [Drawing.Graphics]::FromImage($canvas)
$ink.Clear([Drawing.Color]::Black)
$ink.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
$ink.ScaleTransform($scale, $scale)
$family = [Drawing.FontFamily]::new('Arial')

function Write-DialMark([double]$x, [double]$y, [double]$endX, [double]$endY, [double]$weight) {
    $pen = [Drawing.Pen]::new([Drawing.Color]::White, $weight * $pixels)
    $ink.DrawLine($pen, [single]($width / 2 + $x * $pixels), [single]($originY - $y * $pixels),
        [single]($width / 2 + $endX * $pixels), [single]($originY - $endY * $pixels))
    $pen.Dispose()
}

function Write-DialLabel([string]$text, [double]$x, [double]$y, [double]$cap, [double]$spacing = 0.001) {
    # Measure the ink, not the advance or baseline. Keep the channel numbers upright.
    $letters = [Drawing.Drawing2D.GraphicsPath]::new()
    $advance = 0.0
    foreach ($letter in $text.ToCharArray()) {
        $glyph = [Drawing.Drawing2D.GraphicsPath]::new()
        $glyph.AddString([string]$letter, $family, [int][Drawing.FontStyle]::Bold, 200,
            [Drawing.PointF]::Empty, [Drawing.StringFormat]::GenericTypographic)
        $bounds = $glyph.GetBounds()
        $sx = $cap * $pixels / 145.0 * 0.84
        $sy = $cap * $pixels / 145.0
        $fit = [Drawing.Drawing2D.Matrix]::new($sx, 0, 0, $sy, $advance - $bounds.X * $sx, 0)
        $glyph.Transform($fit)
        $letters.AddPath($glyph, $false)
        $advance += $bounds.Width * $sx + $spacing * $pixels
        $fit.Dispose()
        $glyph.Dispose()
    }
    $bounds = $letters.GetBounds()
    $offset = [Drawing.Drawing2D.Matrix]::new()
    $offset.Translate($width / 2 + $x * $pixels - $bounds.X - $bounds.Width / 2,
        $originY - $y * $pixels - $bounds.Y - $bounds.Height / 2)
    $letters.Transform($offset)
    $ink.FillPath([Drawing.Brushes]::White, $letters)
    $offset.Dispose()
    $letters.Dispose()
}

function Write-TunerScale([double]$centre, [int]$first, [int]$last, [string]$band) {
    $vhf = $band -eq 'VHF'
    $steps = if ($vhf) { 3 } else { 1 }
    $count = ($last - $first) * $steps
    for ($index = 0; $index -le $count; $index++) {
        $channel = $first + $index / $steps
        $angle = (270.0 * $index / $count - 135.0) * [Math]::PI / 180.0
        $dx = [Math]::Sin($angle)
        $dy = [Math]::Cos($angle)
        $large = if ($vhf) { $index % $steps -eq 0 } else {
            $channel -eq $first -or $channel -eq $last -or ($channel % 10 -eq 0 -and $channel -lt 80)
        }
        if ($large) {
            Write-DialMark ($dx * .088) ($centre + $dy * .088) ($dx * .097) ($centre + $dy * .097) .0034
            Write-DialLabel ([int]$channel) ($dx * .116) ($centre + $dy * .116) .0225 .0018
        } else {
            $r = if ($channel % 5 -eq 0) { .095 } else { .092 }
            Write-DialMark ($dx * .088) ($centre + $dy * .088) ($dx * $r) ($centre + $dy * $r) .0016
        }
    }
    $labelY = $centre - .108
    Write-DialLabel $band 0 $labelY .017 .003
    foreach ($side in -1,1) {
        Write-DialMark ($side * .032) $labelY ($side * .051) $labelY .0017
    }
}

Write-TunerScale .386 2 13 'VHF'
Write-TunerScale .117 14 83 'UHF'
Write-DialLabel 'POWER' -.09 -.035 .011 .00065
Write-DialLabel 'VOL-' -.03 -.035 .011 .0011
Write-DialLabel 'VOL+' .03 -.035 .011 .0011
Write-DialLabel 'AUTO' .09 -.035 .011 .0009
$family.Dispose()
$ink.Dispose()

$result = [Drawing.Bitmap]::new($width, $height, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
$output = [Drawing.Graphics]::FromImage($result)
$output.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$output.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::Half
$output.Clear([Drawing.Color]::Black)
$output.DrawImage($canvas, 0, 0, $width, $height)
$result.Save($path, [Drawing.Imaging.ImageFormat]::Png)
$output.Dispose()
$result.Dispose()
$canvas.Dispose()
