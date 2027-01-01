param([string]$Workspace = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$assetRoot = Join-Path $Workspace 'android/player-plugin/src/main/assets/depth-mnn'
foreach ($profile in @(@('thru3d_memory.json','thru3d_memory_manifest.json','thru3d_memory.mnn',384,224,'Thru3D depth b6m'),
        @('thru3d_memory_cpu.json','thru3d_memory_cpu_manifest.json','thru3d_memory_cpu.mnn',320,192,'Thru3D depth b6m'),
        @('thru3d_depth.json','thru3d_manifest.json','thru3d_depth.mnn',384,224,'Thru3D depth b6c'),
        @('thru3d_depth_cpu.json','thru3d_cpu_manifest.json','thru3d_depth_cpu.mnn',320,192,'Thru3D depth b6c'),
        @('zipdepth_video_compat.json','compat_manifest.json','depth_compat.mnn',384,224,'ZipDepth base'),
        @('zipdepth_video_cpu.json','cpu_manifest.json','depth_cpu.mnn',320,192,'ZipDepth base'))) {
    $pinned = Get-Content (Join-Path $Workspace "models/manifest/$($profile[0])") -Raw | ConvertFrom-Json
    $bundled = Get-Content (Join-Path $assetRoot $profile[1]) -Raw | ConvertFrom-Json
    foreach ($record in @($pinned, $bundled)) {
        if ($record.model -ne $profile[5] -or $record.usage -ne 'video' -or $record.width -ne $profile[3] -or $record.height -ne $profile[4] -or $record.compute_precision -ne 'fp16' -or $record.gpu_mode -ne 16) {
            throw "Video depth profile differs: $($profile[0])"
        }
    }
    $hash = (Get-FileHash -LiteralPath (Join-Path $assetRoot $profile[2]) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($pinned.mnn_sha256 -ne $hash -or $bundled.mnn_sha256 -ne $hash) { throw "Video depth model differs: $($profile[2])" }
}
Write-Output 'Verified Thru3D and ZipDepth video models: 384x224 (FP16 GPU), 320x192 (FP16 CPU).'
