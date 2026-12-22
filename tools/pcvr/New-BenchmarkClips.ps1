# Desktop throughput reference. These simple patterns are not a real-film benchmark.
[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]{1,32}$')][string]$RunId)
$ErrorActionPreference = 'Stop'
$out = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) "build\output\pcvr\$RunId"
New-Item -ItemType Directory -Path $out | Out-Null
foreach ($size in '1920x1080','3840x2160','7680x3840') {
    foreach ($codec in 'libx264','libx265') {
        $argsCodec = if ($codec -eq 'libx265') { @('-x265-params','pools=4:frame-threads=2:log-level=error') } else { @('-threads','4') }
        & ffmpeg -hide_banner -loglevel error -n -f lavfi -i "testsrc2=size=$($size):rate=24" -f lavfi -i 'sine=frequency=440:sample_rate=48000' `
            -t 4 -c:v $codec -preset ultrafast @argsCodec -g 24 -pix_fmt yuv420p -c:a aac -af 'volume=0.03' (Join-Path $out "$size-$codec.mp4")
        if ($LASTEXITCODE) { throw "$size $codec failed" }
        Write-Output "$size $codec"
    }
}
