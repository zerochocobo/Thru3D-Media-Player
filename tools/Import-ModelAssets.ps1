param([string]$FromDirectory, [switch]$VerifyOnly)
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$catalog = Get-Content (Join-Path $workspace 'models/manifest/runtime-assets.json') -Raw | ConvertFrom-Json
$assetRoot = Join-Path $workspace 'android/player-plugin/src/main/assets'
if (-not $VerifyOnly -and -not $FromDirectory) { throw 'Pass -FromDirectory with a version-matched model asset directory. See docs/MODELS.md.' }
$sourceRoot = if ($VerifyOnly) { $assetRoot } else { (Resolve-Path -LiteralPath $FromDirectory).Path }
# Verify the complete input before copying any file. The catalog is committed metadata.
foreach ($asset in $catalog.assets) {
    if ($asset.path -notmatch '^(rvm-mnn/(rvm|rvm_lite|rvm_lite256)\.mnn|depth-mnn/(thru3d_depth|thru3d_depth_cpu|thru3d_memory|thru3d_memory_cpu|depth_compat|depth_cpu|photo_depth|photo_fast|pano_depth|pano_depth_vulkan)\.mnn)$') { throw 'Unexpected model asset path.' }
    $source = Join-Path $sourceRoot $asset.path
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing model: $($asset.path). See docs/MODELS.md." }
    if ((Get-Item -LiteralPath $source).Length -ne $asset.bytes -or (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant() -ne $asset.sha256) {
        throw "Model differs from the source snapshot: $($asset.path)"
    }
}
if ($VerifyOnly) {
    foreach ($variant in @('thru3d', 'thru3d_cpu', 'thru3d_memory', 'thru3d_memory_cpu')) {
        $graph = if ($variant -eq 'thru3d') { 'thru3d_depth' } elseif ($variant -eq 'thru3d_cpu') { 'thru3d_depth_cpu' } else { $variant }
        $metadata = Get-Content -LiteralPath (Join-Path $assetRoot "depth-mnn/$($variant)_manifest.json") -Raw | ConvertFrom-Json
        $expected = @($catalog.assets | Where-Object { $_.path -eq "depth-mnn/$graph.mnn" })
        if ($expected.Count -ne 1 -or $metadata.mnn_sha256 -ne $expected[0].sha256) { throw 'Thru3D depth manifest mismatch.' }
    }
    $header = Join-Path $workspace 'build/rvm/include/rvm_profiles.generated.h'
    $contract = Join-Path $workspace 'models/contracts/rvm_profiles.generated.h'
    if (-not (Test-Path -LiteralPath $header) -or (Get-FileHash -LiteralPath $header).Hash -ne (Get-FileHash -LiteralPath $contract).Hash) {
        throw 'Missing or mismatched native profile contract; rerun Import-ModelAssets.ps1 -FromDirectory.'
    }
    $manifest = Get-Content (Join-Path $assetRoot 'rvm-mnn/manifest.json') -Raw | ConvertFrom-Json
    $record = @($catalog.assets | Where-Object { $_.path -eq 'rvm-mnn/rvm.mnn' })[0]
    if ($manifest.mnn_sha256 -ne $record.sha256) { throw 'Model manifest mismatch: rvm-mnn' }
    $photoManifest = Get-Content (Join-Path $assetRoot 'depth-mnn/photo_manifest.json') -Raw | ConvertFrom-Json
    $photoRecord = @($catalog.assets | Where-Object { $_.path -eq 'depth-mnn/photo_depth.mnn' })[0]
    if ($photoManifest.mnn_sha256 -ne $photoRecord.sha256 -or $photoManifest.width -ne 518 -or $photoManifest.height -ne 518) { throw 'Photo model manifest mismatch.' }
    $photoFastManifest = Get-Content (Join-Path $assetRoot 'depth-mnn/photo_fast_manifest.json') -Raw | ConvertFrom-Json
    $photoFastRecord = @($catalog.assets | Where-Object { $_.path -eq 'depth-mnn/photo_fast.mnn' })[0]
    if ($photoFastManifest.mnn_sha256 -ne $photoFastRecord.sha256 -or $photoFastManifest.width -ne 512 -or $photoFastManifest.height -ne 512) { throw 'Fast photo model manifest mismatch.' }
    $panoramaManifest = Get-Content (Join-Path $assetRoot 'depth-mnn/pano_manifest.json') -Raw | ConvertFrom-Json
    $panoramaRecord = @($catalog.assets | Where-Object { $_.path -eq 'depth-mnn/pano_depth.mnn' })[0]
    if ($panoramaManifest.mnn_sha256 -ne $panoramaRecord.sha256 -or $panoramaManifest.width -ne 1036 -or $panoramaManifest.height -ne 518) { throw 'Panorama model manifest mismatch.' }
    $panoramaVulkanManifest = Get-Content (Join-Path $assetRoot 'depth-mnn/pano_vulkan_manifest.json') -Raw | ConvertFrom-Json
    $panoramaVulkanRecord = @($catalog.assets | Where-Object { $_.path -eq 'depth-mnn/pano_depth_vulkan.mnn' })[0]
    if ($panoramaVulkanManifest.mnn_sha256 -ne $panoramaVulkanRecord.sha256 -or $panoramaVulkanManifest.width -ne 1036 -or $panoramaVulkanManifest.height -ne 518) { throw 'Vulkan panorama model manifest mismatch.' }
    & (Join-Path $workspace 'tools/Assert-VideoDepthModels.ps1') -Workspace $workspace
    Write-Output 'Version-matched runtime model assets verified.'
    return
}
foreach ($asset in $catalog.assets) {
    $target = Join-Path $assetRoot $asset.path
    New-Item -ItemType Directory -Path (Split-Path $target) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $sourceRoot $asset.path) -Destination $target -Force
}
$headerDirectory = Join-Path $workspace 'build/rvm/include'
New-Item -ItemType Directory -Path $headerDirectory -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $workspace 'models/contracts/rvm_profiles.generated.h') -Destination $headerDirectory -Force
$catalog.manifests.'rvm-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'rvm-mnn/manifest.json') -Encoding utf8
$catalog.manifests.'photo-depth-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/photo_manifest.json') -Encoding utf8
$catalog.manifests.'photo-fast-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/photo_fast_manifest.json') -Encoding utf8
$catalog.manifests.'pano-depth-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/pano_manifest.json') -Encoding utf8
$catalog.manifests.'pano-depth-vulkan-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/pano_vulkan_manifest.json') -Encoding utf8
$catalog.manifests.'depth-compat-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/compat_manifest.json') -Encoding utf8
$catalog.manifests.'thru3d-depth-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/thru3d_manifest.json') -Encoding utf8
$catalog.manifests.'thru3d-depth-cpu-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/thru3d_cpu_manifest.json') -Encoding utf8
$catalog.manifests.'thru3d-memory-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/thru3d_memory_manifest.json') -Encoding utf8
$catalog.manifests.'thru3d-memory-cpu-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/thru3d_memory_cpu_manifest.json') -Encoding utf8
$catalog.manifests.'depth-cpu-mnn' | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $assetRoot 'depth-mnn/cpu_manifest.json') -Encoding utf8
$rvmLicense = Join-Path $workspace 'models/licenses/RVM_GPL-3.0.txt'
$rvmRoot = Join-Path $assetRoot 'rvm'
New-Item -ItemType Directory -Path $rvmRoot -Force | Out-Null
Copy-Item -LiteralPath $rvmLicense -Destination (Join-Path $rvmRoot 'RVM_GPL-3.0.txt') -Force
Copy-Item -LiteralPath $rvmLicense -Destination (Join-Path $assetRoot 'rvm-mnn/RVM_GPL-3.0.txt') -Force
Copy-Item -LiteralPath (Join-Path $workspace 'models/licenses/DepthAnythingV2_Apache-2.0.txt') -Destination (Join-Path $assetRoot 'depth-mnn/LICENSE-DepthAnythingV2-Small.txt') -Force
Copy-Item -LiteralPath (Join-Path $workspace 'models/licenses/ZipDepth_MIT.txt') -Destination (Join-Path $assetRoot 'depth-mnn/LICENSE-ZipDepth.txt') -Force
Copy-Item -LiteralPath (Join-Path $workspace 'models/licenses/DA360_MIT.txt') -Destination (Join-Path $assetRoot 'depth-mnn/LICENSE-DA360.txt') -Force
$licenseInfo = Get-Item -LiteralPath $rvmLicense
@{ assets = @(@{ path = 'rvm/RVM_GPL-3.0.txt'; bytes = $licenseInfo.Length; sha256 = (Get-FileHash -LiteralPath $rvmLicense).Hash.ToLowerInvariant() }) } |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $rvmRoot 'bundle_manifest.json') -Encoding utf8
Write-Output 'Imported verified models; all model files remain ignored by Git.'
