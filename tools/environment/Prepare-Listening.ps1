# What film listening, casts and screen mirroring are built from. The recognizers themselves are downloads.
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
& python -I -B (Join-Path $PSScriptRoot 'prepare_speech_features.py')
if ($LASTEXITCODE -ne 0) { throw 'Speech feature source preparation failed.' }
# The recognizer before this one was a library of its own; a checkout that built it still holds a copy.
$earlier = Join-Path $root 'android/player-plugin/src/main/jniLibs/arm64-v8a/libmoonshine.so'
if (Test-Path -LiteralPath $earlier) { Remove-Item -LiteralPath $earlier }
