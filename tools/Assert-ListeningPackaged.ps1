param([Parameter(Mandatory)][string]$ArchivePath)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$ort = Get-Content (Join-Path $root 'third_party/narration/dependencies.json') -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
try {
    $prefix = if ($ArchivePath.EndsWith('.apk')) { 'lib' } else { 'jni' }
    if ($zip.Entries.Name -match '^sensevoice-.*\.(onnx|txt)(\.partial)?$|^model\.int8\.onnx$') {
        throw 'Optional SenseVoice files must stay outside the player package.'
    }
    # The one file allowed there is the short voice sample the viewer's-own-computer connection test sends.
    if ($zip.Entries.FullName -match '^assets/listening/(?!test\.wav$).+|\.tzf$|tinyasr-[a-z-]+-[0-9a-f]+\.zip|(^|/)(encoder|decoder|joiner\.[A-Za-z-]+)\.onnx$') {
        throw 'Downloaded listening models must stay outside the player package.'
    }
    if ($zip.Entries.FullName -match 'moonshine') { throw 'The recognizer before TinyASR is still in the package.' }
    $packs = Join-Path $root 'app/godot/i18n/listening_packs.json'
    $manifest = Join-Path $root 'third_party/tinyasr/model.json'
    $sample = Join-Path $root 'android/player-plugin/src/main/assets/listening/test.wav'
    $catalog = Get-Content -LiteralPath $packs -Raw | ConvertFrom-Json
    $checks = @(
        @{ name="assets/listening/test.wav"; bytes=(Get-Item -LiteralPath $sample).Length; sha256=(Get-FileHash -LiteralPath $sample).Hash },
        @{ name="assets/listening_packs.json"; bytes=(Get-Item -LiteralPath $packs).Length; sha256=(Get-FileHash -LiteralPath $packs).Hash },
        @{ name="assets/tinyasr/model.json"; bytes=(Get-Item -LiteralPath $manifest).Length; sha256=(Get-FileHash -LiteralPath $manifest).Hash }
    )
    foreach ($library in @('quest_listening', 'onnxruntime', 'avformat', 'avcodec', 'avutil', 'swresample')) {
        $entry = $zip.GetEntry("$prefix/arm64-v8a/lib$library.so")
        if (-not $entry -or $entry.Length -le 0) { throw "Listening library missing: $library" }
    }
    # What the app downloads must be what the engine checks.
    $models = (Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json).models
    $languages = 0
    foreach ($model in $models.PSObject.Properties) {
        foreach ($language in $model.Value.languages.PSObject.Properties) {
            $languages++
            $pack = $catalog.($language.Name)
            if ($pack.directory -ne $model.Name -or $pack.code -ne $language.Value -or @($pack.files.PSObject.Properties).Count -ne @($model.Value.files.PSObject.Properties).Count) { throw "Listening download differs from its manifest: $($language.Name)" }
            foreach ($file in $model.Value.files.PSObject.Properties) {
                if ($file.Name -match '(^/|\\|(^|/)\.\.(/|$)|:)') { throw 'Unsafe listening model filename.' }
                $listed = $pack.files.($file.Name)
                if ($listed.bytes -ne $file.Value.bytes -or $listed.sha256 -ne $file.Value.sha256) { throw "Listening download differs from its manifest: $($language.Name)/$($file.Name)" }
            }
        }
    }
    if ($languages -ne @($catalog.PSObject.Properties).Count) { throw 'The listening downloads list a language without a model.' }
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
