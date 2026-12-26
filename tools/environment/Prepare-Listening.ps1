# The languages are downloads for the player; -Models restores the pinned files for publish_packs.py and the PC build.
param([switch]$Models)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$manifest = Get-Content (Join-Path $root 'third_party/moonshine/model.json') -Raw | ConvertFrom-Json
& "$PSScriptRoot/Build-ListeningRuntime.ps1"
if (-not $Models) { Write-Output 'Pinned Moonshine runtime verified.'; return }
foreach ($language in @('en', 'ja')) {
    $directory = Join-Path $root "models/listening/$language"
    New-Item -ItemType Directory -Force $directory | Out-Null
    foreach ($property in $manifest.models.$language.files.PSObject.Properties) {
        & "$PSScriptRoot/Download-Artifact.ps1" -Uri $property.Value.url -Destination (Join-Path $directory $property.Name) -Sha256 $property.Value.sha256
    }
}
Write-Output 'Pinned Moonshine runtime and two listening models verified.'
