param([string]$Godot = 'godot')
# After the Blender builders install their models, import once to extract the
# embedded scans, then pin the mobile texture and mesh settings and reimport.
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$project = Join-Path $workspace 'app/godot'
$engine = (Get-Command $Godot).Source
$out = Join-Path $workspace 'build/output/cinema-halls'
New-Item -ItemType Directory -Path $out -Force | Out-Null

function Invoke-CinemaHallImport([string]$Pass) {
    $log = Join-Path $out "import-$Pass.log"
    $p = Start-Process -FilePath $engine -WorkingDirectory $workspace -WindowStyle Hidden -PassThru -ArgumentList @(
        '--headless','--xr-mode','off','--path',('"'+$project+'"'),'--editor','--import'
    ) -RedirectStandardOutput $log -RedirectStandardError "$log.errors"
    $null = $p.Handle
    $p.WaitForExit()
    if ($p.ExitCode -ne 0 -or (Select-String -Path @($log, "$log.errors") -Pattern 'SCRIPT ERROR:|SHADER ERROR:|^ERROR:')) {
        throw "Check $log and its errors file"
    }
}
Invoke-CinemaHallImport 'models'
foreach ($name in @('scope_cinema','studio_cinema','vhs_cinema','cinema_materials')) {
    $directory = Join-Path $project "environments/$name"
    foreach ($file in Get-ChildItem -LiteralPath $directory -Filter '*.import') {
        $raw = [IO.File]::ReadAllText($file.FullName)
        if ($file.Name -eq 'cinema.glb.import') {
            $text = $raw -replace 'meshes/ensure_tangents=true','meshes/ensure_tangents=false' -replace 'meshes/create_shadow_meshes=true','meshes/create_shadow_meshes=false' -replace 'meshes/light_baking=\d+', 'meshes/light_baking=0'
        } elseif ($file.Name -match '\.(jpg|png)\.import$') {
            $text = $raw -replace 'compress/mode=\d+', 'compress/mode=2' -replace 'mipmaps/generate=false', 'mipmaps/generate=true'
            # light_atlas.py fits the extra precision into the original residency budget.
            if ($file.Name -in @('cinema_light.jpg.import','grille.png.import') -or
                    ($name -eq 'vhs_cinema' -and $file.Name -eq 'cinema_screen_light.jpg.import')) {
                $text = $text -replace 'compress/high_quality=false', 'compress/high_quality=true'
            }
            if ($file.Name -in @('drama.png.import','sci_fi.png.import')) {
                $text = $text -replace 'process/size_limit=\d+', 'process/size_limit=1024'
            }
        } else { continue }
        if ($text -ne $raw) { [IO.File]::WriteAllText($file.FullName, $text) }
    }
}
Invoke-CinemaHallImport 'mobile'
Write-Output 'Imported the three additional cinema rooms.'
