param([Parameter(Mandatory=$true)][string]$ArchivePath)
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$project = Join-Path $workspace 'app/godot'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
try {
    $prefix = if ([IO.Path]::GetExtension($ArchivePath) -ieq '.apk') { 'assets/' } else { '' }
    function Require-Entry([string]$Relative) {
        $entry = $zip.GetEntry($prefix + $Relative)
        if (-not $entry -or $entry.Length -le 0) { throw "Cinema package is missing: $Relative" }
        return $entry
    }
    function Read-EntryText([string]$Relative) {
        $entry = Require-Entry $Relative
        $reader = [IO.StreamReader]::new($entry.Open())
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    }
    function Assert-CinemaResource([string]$Relative) {
        # All four scenes and bakes share the same basenames. Ensure a mapping
        # cannot silently point at another room or an earlier bake.
        $mapping = Read-EntryText ($Relative + '.import')
        $pattern = if ($Relative.EndsWith('.glb')) { '(?m)^path="res://([^"]+\.scn)"' }
            elseif ($Relative.StartsWith('backgrounds/previews/')) { '(?m)^path="res://([^"]+\.ctex)"' }
            else { '(?m)^path(?:\.(?:etc2|astc))?="res://([^"]+\.(?:etc2|astc)\.ctex)"' }
        $match = [regex]::Match($mapping, $pattern)
        if (-not $match.Success) { throw "Cinema resource has no packaged scene/mobile texture mapping: $Relative" }
        $source = [IO.File]::ReadAllText((Join-Path $project ($Relative + '.import')))
        $expected = [regex]::Match($source, $pattern)
        $path = $match.Groups[1].Value
        if (-not $expected.Success -or $path -cne $expected.Groups[1].Value) { throw "Cinema resource mapping differs: $Relative" }
        $entry = Require-Entry $path
        $stream = $entry.Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $digest = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
        finally { $stream.Dispose(); $sha.Dispose() }
        if ($digest -ne (Get-FileHash -LiteralPath (Join-Path $project $path) -Algorithm SHA256).Hash) {
            throw "Packaged cinema resource differs from import: $Relative"
        }
    }
    $base = @('cinema.glb','cinema_light.jpg','cinema_light_off.jpg','cinema_screen_light.jpg')
    # Scope and studio reuse five scans and share a separate grille. Each auditorium
    # retains its own seating texture. The VHS sofa is part of the room mesh.
    $scans = @('cinema_carpet_color.jpg','cinema_wall_color.jpg','cinema_wood_color.jpg',
        'cinema_metal_brushed.jpg','cinema_cloud_felt.jpg','cinema_velvet_black.jpg')
    $lounge = @('cinema_metal_brushed.jpg','cinema_wall_fabric.jpg','cinema_wood_walnut.jpg',
        'cinema_vhs_linen.jpg','cinema_vhs_palette.jpg','drama.png','sci_fi.png')
    Assert-CinemaResource 'backgrounds/previews/cinema.jpg'
    Assert-CinemaResource 'environments/cinema_materials/grille.png'
    foreach ($room in @('grand_cinema','scope_cinema','studio_cinema','vhs_cinema')) {
        $directory = "environments/$room/"
        Assert-CinemaResource "backgrounds/previews/halls/$room.jpg"
        $manifest = $directory + 'manifest.json'
        if ((Read-EntryText $manifest) -cne [IO.File]::ReadAllText((Join-Path $project $manifest))) {
            throw "Packaged cinema navigation differs from source: $room"
        }
        $resources = $base
        if ($room -eq 'grand_cinema') { $resources += $scans }
        if ($room -eq 'vhs_cinema') { $resources += $lounge }
        else { $resources += 'cinema_seat_albedo.jpg' }
        foreach ($name in $resources) { Assert-CinemaResource ($directory + $name) }
    }
    foreach ($shader in @('cinema_baked_surface.gdshader','cinema_baked_seat.gdshader','cinema_vertex_light.gdshaderinc',
        'cinema_vhs_props.gdshader','cinema_vhs_counter.gdshader','cinema_house_fixture.gdshader','cinema_projector.gdshader')) {
        $relative = "shaders/$shader"
        if ((Read-EntryText $relative) -cne [IO.File]::ReadAllText((Join-Path $project $relative))) { throw "Packaged cinema shader differs: $shader" }
    }
    foreach ($script in @('cinema_environment','cinema_feature','cinema_film_light','cinema_loader','cinema_locomotion',
        'cinema_seat_targets','cinema_halls','cinema_seat_map','cinema_chart_art','vhs_pictures','vhs_wall_clock')) {
        $mapping = Read-EntryText "scripts/environments/$script.gd.remap"
        $match = [regex]::Match($mapping, 'path="res://([^"]+)"')
        if (-not $match.Success) { throw "Cinema script remap is missing: $script" }
        $null = Require-Entry $match.Groups[1].Value
    }
    Write-Output 'Cinema package verified: four halls, navigation, all light maps, shared scans, seats, VHS wall art, shaders and runtime scripts.'
} finally { $zip.Dispose() }
