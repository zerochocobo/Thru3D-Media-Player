$ErrorActionPreference = 'Stop'
$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$output = Join-Path $workspace ('build/output/narration-package-check/' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $output -Force | Out-Null
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$bytes = [Text.Encoding]::UTF8.GetBytes('verified test model')
$digest = [Security.Cryptography.SHA256]::Create()
try { $hash = -join ($digest.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) } finally { $digest.Dispose() }
$manifest = @{ id='test'; directory='narration/test'; files=@{ 'model/weights.data'=@{ bytes=$bytes.Length; sha256=$hash } } } | ConvertTo-Json -Depth 5
$manifestPath = Join-Path $output 'model.json'
[IO.File]::WriteAllText($manifestPath,$manifest,[Text.UTF8Encoding]::new($false))
$cloneManifestPath = Join-Path $output 'clone_model.json'
$cloneManifest = @{ id='clone-test'; directory='narration/clone-test'; files=@{ 'encoder.data'=@{ bytes=$bytes.Length; sha256=$hash } } } | ConvertTo-Json -Depth 5
[IO.File]::WriteAllText($cloneManifestPath,$cloneManifest,[Text.UTF8Encoding]::new($false))
$vadManifestPath = Join-Path $output 'vad_model.json'
$vadManifest = $cloneManifest.Replace('clone-test','vad-test')
[IO.File]::WriteAllText($vadManifestPath,$vadManifest,[Text.UTF8Encoding]::new($false))
$comicManifestPath = Join-Path $output 'comic_model.json'
$comicManifest = @{ id='comic-test'; directory='comic-ocr/comic-test'; files=@{ 'detector.onnx'=@{ bytes=$bytes.Length; sha256=$hash }; 'recognizer.onnx'=@{ bytes=$bytes.Length; sha256=$hash }; 'auxiliary.onnx'=@{ bytes=$bytes.Length; sha256=$hash } } } | ConvertTo-Json -Depth 5
[IO.File]::WriteAllText($comicManifestPath,$comicManifest,[Text.UTF8Encoding]::new($false))
$textManifestPath = Join-Path $output 'text_model.json'
[IO.File]::WriteAllText($textManifestPath,$cloneManifest.Replace('narration/clone-test','text-protection/text-test'),[Text.UTF8Encoding]::new($false))
# What the app downloads: the voice model and the cloning encoder.
$packsPath = Join-Path $output 'narration_packs.json'
$packs = @{ narration=@{ directory='test'; files=($manifest | ConvertFrom-Json).files }; clone=@{ directory='clone-test'; files=($cloneManifest | ConvertFrom-Json).files } } | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText($packsPath,$packs,[Text.UTF8Encoding]::new($false))
$driftedPacksPath = Join-Path $output 'drifted_packs.json'
[IO.File]::WriteAllText($driftedPacksPath,$packs.Replace($hash,('0' * 64)),[Text.UTF8Encoding]::new($false))
$checks = 0
foreach ($format in @('aar','apk')) {
    foreach ($fault in @('none','runtime','manifest','weights','archive','packs','packs-drift','manifest-drift','clone-manifest','clone-weights','vad-manifest','vad-weights','vad-digest','comic-manifest','comic-manifest-drift','comic-detector','comic-recognizer','comic-length','comic-digest','comic-auxiliary','comic-auxiliary-length','comic-auxiliary-digest')) {
        $path = Join-Path $output "$format-$fault.$format"
        $zip = [IO.Compression.ZipFile]::Open($path,[IO.Compression.ZipArchiveMode]::Create)
        try {
            $prefix = if ($format -eq 'apk') { 'lib' } else { 'jni' }
            $entries = @{
                "$prefix/arm64-v8a/libquest_narration.so"=[byte[]]@(1)
                "$prefix/arm64-v8a/libonnxruntime.so"=[byte[]]@(1)
                'assets/narration/model.json'=[IO.File]::ReadAllBytes($manifestPath)
                'assets/narration/clone_model.json'=[IO.File]::ReadAllBytes($cloneManifestPath)
                'assets/narration/vad_model.json'=[IO.File]::ReadAllBytes($vadManifestPath)
                'assets/narration/vad-test/encoder.data'=$bytes
                'assets/narration_packs.json'=[IO.File]::ReadAllBytes($packsPath)
                'assets/text-protection/model.json'=[IO.File]::ReadAllBytes($textManifestPath)
                'assets/text-protection/text-test/encoder.data'=$bytes
                'assets/comic-ocr/model.json'=[IO.File]::ReadAllBytes($comicManifestPath)
                'assets/comic-ocr/comic-test/detector.onnx'=$bytes
                'assets/comic-ocr/comic-test/recognizer.onnx'=$bytes
                'assets/comic-ocr/comic-test/auxiliary.onnx'=$bytes
            }
            switch ($fault) {
                'runtime' { $entries.Remove("$prefix/arm64-v8a/libonnxruntime.so") }
                'manifest' { $entries.Remove('assets/narration/model.json') }
                'weights' { $entries['assets/narration/test/model/weights.data']=$bytes }
                'archive' { $entries['assets/moss-narration-0123456789ab.zip']=$bytes }
                'packs' { $entries.Remove('assets/narration_packs.json') }
                'manifest-drift' { $entries['assets/narration/model.json']=[Text.Encoding]::UTF8.GetBytes('{}') }
                'vad-manifest' { $entries.Remove('assets/narration/vad_model.json') }
                'vad-weights' { $entries.Remove('assets/narration/vad-test/encoder.data') }
                'vad-digest' { $entries['assets/narration/vad-test/encoder.data']=[byte[]]::new($bytes.Length) }
                'clone-manifest' { $entries.Remove('assets/narration/clone_model.json') }
                'clone-weights' { $entries['assets/narration/clone-test/encoder.data']=$bytes }
                'comic-manifest' { $entries.Remove('assets/comic-ocr/model.json') }
                'comic-manifest-drift' { $entries['assets/comic-ocr/model.json']=[Text.Encoding]::UTF8.GetBytes('{}') }
                'comic-detector' { $entries.Remove('assets/comic-ocr/comic-test/detector.onnx') }
                'comic-recognizer' { $entries.Remove('assets/comic-ocr/comic-test/recognizer.onnx') }
                'comic-length' { $entries['assets/comic-ocr/comic-test/detector.onnx']=[byte[]]@(1) }
                'comic-digest' { $entries['assets/comic-ocr/comic-test/recognizer.onnx']=[byte[]]::new($bytes.Length) }
                'comic-auxiliary' { $entries.Remove('assets/comic-ocr/comic-test/auxiliary.onnx') }
                'comic-auxiliary-length' { $entries['assets/comic-ocr/comic-test/auxiliary.onnx']=[byte[]]@(1) }
                'comic-auxiliary-digest' { $entries['assets/comic-ocr/comic-test/auxiliary.onnx']=[byte[]]::new($bytes.Length) }
            }
            foreach ($name in $entries.Keys) {
                $stream=$zip.CreateEntry($name).Open()
                try { $stream.Write($entries[$name],0,$entries[$name].Length) } finally { $stream.Dispose() }
            }
        } finally { $zip.Dispose() }
        $rejected=$false
        try { & "$workspace/tools/Assert-NarrationPackaged.ps1" -ArchivePath $path -ManifestPath $manifestPath -CloneManifestPath $cloneManifestPath -VadManifestPath $vadManifestPath -ComicManifestPath $comicManifestPath -TextManifestPath $textManifestPath -PacksPath $(if ($fault -eq 'packs-drift') { $driftedPacksPath } else { $packsPath }) }
        catch { $rejected=$true }
        if ($rejected -ne ($fault -ne 'none')) { throw "Wrong narration package result: $format/$fault" }
        $checks++
    }
}
Write-Output "Default narration package checks=$checks failures=0"
