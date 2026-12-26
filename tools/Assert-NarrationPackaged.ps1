param([string]$ArchivePath = '', [string]$ManifestPath = '', [string]$CloneManifestPath = '', [string]$VadManifestPath = '', [string]$ComicManifestPath = '', [string]$TextManifestPath = '', [string]$PacksPath = '')
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
if (-not $ManifestPath) { $ManifestPath = Join-Path $workspace 'third_party/narration/model.json' }
if (-not $CloneManifestPath) { $CloneManifestPath = Join-Path $workspace 'third_party/narration/clone_model.json' }
if (-not $VadManifestPath) { $VadManifestPath = Join-Path $workspace 'third_party/narration/vad_model.json' }
if (-not $ComicManifestPath) { $ComicManifestPath = Join-Path $workspace 'third_party/comic-ocr/model.json' }
if (-not $TextManifestPath) { $TextManifestPath = Join-Path $workspace 'third_party/text-protection/model.json' }
if (-not $PacksPath) { $PacksPath = Join-Path $workspace 'app/godot/i18n/narration_packs.json' }
$sourceChecks = @(
    @('app/godot/scripts/narration_settings.gd', '(?m)^static var FEATURE_ENABLED := true\s*$'),
    @('android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/NarrationPolicy.kt', '(?m)^\s*const val FEATURE_ENABLED = BuildConfig\.NARRATION_ENABLED\s*$')
)
foreach ($check in $sourceChecks) {
    if ((Get-Content -LiteralPath (Join-Path $workspace $check[0]) -Raw) -notmatch $check[1]) { throw "Default subtitle narration is disabled: $($check[0])" }
}
if (-not $ArchivePath) { return }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
try {
    $prefix = if ($ArchivePath.EndsWith('.apk')) { 'lib' } else { 'jni' }
    foreach ($name in @("$prefix/arm64-v8a/libquest_narration.so", "$prefix/arm64-v8a/libonnxruntime.so")) {
        $entry = $zip.GetEntry($name)
        if (-not $entry -or $entry.Length -le 0) { throw "Narration package is missing: $name" }
    }
    # The voice and cloning models are downloads: their manifests are packaged, their weights never are.
    if ($zip.Entries.FullName -match '(^|/)(moss-nano[^/]*|MOSS-TTS-Nano[^/]*|MOSS-Audio-Tokenizer[^/]*)/|(^|/)(moss_tts_[^/]*|moss_audio_tokenizer_[^/]*)$|(^|/)moss-(narration|clone)-[0-9a-f]+\.zip$') {
        throw 'Downloaded narration weights must stay outside the player package.'
    }
    $packs = Get-Content -LiteralPath $PacksPath -Raw | ConvertFrom-Json
    $packEntry = $zip.GetEntry('assets/narration_packs.json')
    if (-not $packEntry -or $packEntry.Length -ne (Get-Item -LiteralPath $PacksPath).Length) { throw 'Narration download list is missing or differs.' }
    foreach ($bundle in @(@{ path=$ManifestPath; asset='model.json'; pack='narration' }, @{ path=$CloneManifestPath; asset='clone_model.json'; pack='clone' }, @{ path=$VadManifestPath; asset='vad_model.json' }, @{ path=$ComicManifestPath; asset='model.json'; prefix='comic-ocr' }, @{ path=$TextManifestPath; asset='model.json'; prefix='text-protection' })) {
    $manifestBytes = [IO.File]::ReadAllBytes($bundle.path)
    $manifest = [Text.Encoding]::UTF8.GetString($manifestBytes) | ConvertFrom-Json
    if ($manifest.directory -match '(^/|\\|(^|/)\.\.(/|$)|:)') { throw 'Unsafe model directory.' }
    $assetPrefix = if ($bundle.ContainsKey('prefix')) { $bundle.prefix } else { 'narration' }
    $entry = $zip.GetEntry('assets/' + $assetPrefix + '/' + $bundle.asset)
    if (-not $entry) { throw 'Narration package is missing its manifest.' }
    $stream = $entry.Open(); $copy = [IO.MemoryStream]::new()
    try { $stream.CopyTo($copy); $actualManifest = $copy.ToArray() } finally { $stream.Dispose(); $copy.Dispose() }
    if ([Convert]::ToBase64String($actualManifest) -ne [Convert]::ToBase64String($manifestBytes)) { throw 'Packaged narration manifest differs.' }
    foreach ($file in $manifest.files.PSObject.Properties) {
        if ($file.Name -match '(^/|\\|(^|/)\.\.(/|$)|:)') { throw 'Unsafe model file path.' }
        if ($bundle.ContainsKey('pack')) {
            # What the app downloads must be what the engine checks.
            $listed = $packs.($bundle.pack).files.($file.Name)
            if (-not $listed) { throw "Narration download differs from its manifest: $($file.Name)" }
            if ($listed.bytes -ne $file.Value.bytes -or $listed.sha256 -ne $file.Value.sha256 -or $manifest.directory -ne ('narration/' + $packs.($bundle.pack).directory)) { throw "Narration download differs from its manifest: $($file.Name)" }
            if ($zip.GetEntry('assets/' + $manifest.directory + '/' + $file.Name)) { throw "Downloaded narration weights must stay outside the player package: $($file.Name)" }
            continue
        }
        $name = 'assets/' + $manifest.directory + '/' + $file.Name
        $entry = $zip.GetEntry($name)
        if (-not $entry -or $entry.Length -ne $file.Value.bytes) { throw "Narration package is missing or has incorrect model bytes: $name" }
        $stream = $entry.Open(); $digest = [Security.Cryptography.SHA256]::Create()
        try { $actual = -join ($digest.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') }) }
        finally { $stream.Dispose(); $digest.Dispose() }
        if ($actual -ne $file.Value.sha256) { throw "Packaged narration model digest differs: $name" }
    }
    }
} finally { $zip.Dispose() }
