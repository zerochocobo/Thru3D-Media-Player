param([Parameter(Mandatory)][string]$ArchivePath)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $root 'third_party/moonshine/model.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$receipt = Get-Content (Join-Path $root 'build/listening-runtime/receipt.json') -Raw | ConvertFrom-Json
$manifestHash = (Get-FileHash -LiteralPath $manifestPath).Hash.ToLowerInvariant()
if ($receipt.revision -ne $manifest.revision -or $receipt.manifest_sha256 -ne $manifestHash -or
    $receipt.builder_sha256 -ne (Get-FileHash (Join-Path $root 'tools/environment/Build-ListeningRuntime.ps1')).Hash.ToLowerInvariant()) { throw 'Stale Moonshine source-build receipt; prepare listening again.' }
if ($receipt.patcher_sha256 -ne (Get-FileHash (Join-Path $root 'tools/moonshine/patch_runtime.py')).Hash.ToLowerInvariant()) { throw 'Stale Moonshine lifetime patch receipt.' }
$runtime = & "$PSScriptRoot/Assert-ListeningRuntime.ps1" -LibraryPath (Join-Path $root 'android/player-plugin/src/main/jniLibs/arm64-v8a/libmoonshine.so')
if ($receipt.library.sha256 -ne $runtime.sha256) { throw 'Moonshine binary differs from the verified source build.' }
$ort = Get-Content (Join-Path $root 'third_party/narration/dependencies.json') -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
try {
    $prefix = if ($ArchivePath.EndsWith('.apk')) { 'lib' } else { 'jni' }
    if ($zip.Entries.Name -match '^sensevoice-.*\.(onnx|txt)(\.partial)?$|^model\.int8\.onnx$') {
        throw 'Optional SenseVoice files must stay outside the player package.'
    }
    if ($zip.Entries.FullName -match '^assets/listening/.+|moonshine-[a-z]+-[0-9a-f]+\.zip') {
        throw 'Downloaded Moonshine weights must stay outside the player package.'
    }
    if ($zip.Entries.FullName -match '\.tzf$|tinyasr-[a-z-]+-[0-9a-f]+\.zip') {
        throw 'Downloaded live caption models must stay outside the player package.'
    }
    $packs = Join-Path $root 'app/godot/i18n/listening_packs.json'
    $live = Join-Path $root 'app/godot/i18n/live_caption_packs.json'
    $liveManifest = Join-Path $root 'third_party/tinyasr/model.json'
    $catalog = Get-Content -LiteralPath $packs -Raw | ConvertFrom-Json
    $checks = @(
        @{ name="assets/listening_packs.json"; bytes=(Get-Item -LiteralPath $packs).Length; sha256=(Get-FileHash -LiteralPath $packs).Hash },
        @{ name="assets/live_caption_packs.json"; bytes=(Get-Item -LiteralPath $live).Length; sha256=(Get-FileHash -LiteralPath $live).Hash },
        @{ name="assets/tinyasr/model.json"; bytes=(Get-Item -LiteralPath $liveManifest).Length; sha256=(Get-FileHash -LiteralPath $liveManifest).Hash },
        @{ name="assets/moonshine/model.json"; bytes=(Get-Item -LiteralPath $manifestPath).Length; sha256=(Get-FileHash -LiteralPath $manifestPath).Hash },
        @{ name="$prefix/arm64-v8a/libmoonshine.so"; bytes=$runtime.bytes; sha256=$runtime.sha256 }
    )
    foreach ($library in @('quest_listening', 'onnxruntime', 'avformat', 'avcodec', 'avutil', 'swresample')) {
        $entry = $zip.GetEntry("$prefix/arm64-v8a/lib$library.so")
        if (-not $entry -or $entry.Length -le 0) { throw "Listening library missing: $library" }
    }
    # What the app downloads must be what the engine checks.
    foreach ($language in @('en', 'ja', 'zh')) {
        $model = $manifest.models.$language
        if ($model.directory -ne "listening/$language") { throw 'Unexpected listening model directory.' }
        foreach ($file in $model.files.PSObject.Properties) {
            if ($file.Name -match '(^/|\\|(^|/)\.\.(/|$)|:)') { throw 'Unsafe listening model filename.' }
            $listed = $catalog.$language.files.($file.Name)
            if ($listed.bytes -ne $file.Value.bytes -or $listed.sha256 -ne $file.Value.sha256) { throw "Listening download differs from its manifest: $language/$($file.Name)" }
        }
    }
    $liveCatalog = Get-Content -LiteralPath $live -Raw | ConvertFrom-Json
    $liveModels = (Get-Content -LiteralPath $liveManifest -Raw | ConvertFrom-Json).models
    foreach ($language in $liveModels.PSObject.Properties) {
        $listed = $liveCatalog.($language.Name).files.($language.Value.file)
        if ($listed.bytes -ne $language.Value.bytes -or $listed.sha256 -ne $language.Value.sha256) { throw "Live caption download differs from its manifest: $($language.Name)" }
    }
    foreach ($item in $checks) {
        $entry = $zip.GetEntry($item.name)
        if (-not $entry -or $entry.Length -ne $item.bytes) { throw "Listening asset missing or wrong size: $($item.name)" }
        $stream = $entry.Open(); $digest = [Security.Cryptography.SHA256]::Create()
        try { $hash = -join ($digest.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') }) }
        finally { $stream.Dispose(); $digest.Dispose() }
        if ($hash -ne $item.sha256) { throw "Listening asset hash mismatch: $($item.name)" }
    }
    $stream = $zip.GetEntry("$prefix/arm64-v8a/libonnxruntime.so").Open()
    $digest = [Security.Cryptography.SHA256]::Create()
    try { $hash = -join ($digest.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') }) }
    finally { $stream.Dispose(); $digest.Dispose() }
    if ($hash -notin @($ort.runtime_library.sha256, $ort.runtime_library.packaged_sha256)) { throw 'Packaged ONNX Runtime differs from the existing pinned library.' }
} finally { $zip.Dispose() }
