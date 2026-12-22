# Reproducible inputs for the PC-only, off-headset integration suite.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Stage)
$ErrorActionPreference = 'Stop'
$meta = Get-Content -LiteralPath (Join-Path $Stage 'inputs.json') -Raw -Encoding utf8 | ConvertFrom-Json
if ($meta.mode -ne 'Test') { throw 'Test project required' }
$samples = Join-Path $Stage 'build\output\cinema-desktop-video\samples'
$video = Join-Path $samples 'synthetic-audio.mp4'
$captions = Join-Path $samples 'synthetic-captions.srt'
& ffmpeg -hide_banner -loglevel error -n -i $video -itsoffset 1.6 -f lavfi -i 'sine=frequency=880:sample_rate=48000:duration=2.4' -i $captions `
    -map 0:v -map 0:a -map 1:a -map 2:s -c:v copy -c:a aac -c:s srt -metadata:s:a:0 language=eng `
    -metadata:s:a:1 language=jpn -metadata:s:a:1 title=Alternate -disposition:a:0 default -disposition:a:1 0 `
    -af 'volume=0.03' (Join-Path $samples 'pcvr-multi.mkv')
if ($LASTEXITCODE) { throw 'Multi-track sample generation failed' }
Copy-Item -LiteralPath $captions -Destination (Join-Path $samples 'pcvr-multi.srt')
& ffmpeg -hide_banner -loglevel error -n -i $video -frames:v 1 (Join-Path $samples 'pcvr-photo.png')
if ($LASTEXITCODE) { throw 'Image sample generation failed' }
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'color=c=red:size=1918x1080:rate=24,drawbox=x=0:y=1056:w=1918:h=24:color=blue:t=fill' `
    -t 1 -c:v libx264 -pix_fmt yuv420p (Join-Path $samples 'pcvr-stride.mp4')
if ($LASTEXITCODE) { throw 'Stride sample generation failed' }
# Larger than the AVIO buffer, with a second keyframe well beyond it.
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=1280x720:rate=24' -t 6 -c:v libx264 -preset ultrafast -g 24 -movflags +faststart (Join-Path $samples 'pcvr-range.mp4')
if ($LASTEXITCODE) { throw 'Range sample generation failed' }
# What the web page adapters publish: files with separate sound, playlists, and one without an end.
$web = Join-Path $samples 'web-stream'
New-Item -ItemType Directory -Path $web | Out-Null
$both = Join-Path $web 'both.mp4'
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=640x360:rate=30:duration=8' -f lavfi -i 'sine=frequency=440:duration=8' `
    -c:v libx264 -preset veryfast -g 30 -pix_fmt yuv420p -c:a aac $both
if ($LASTEXITCODE) { throw 'Web sample generation failed' }
foreach ($entry in @(@('video.mp4','0:v'),@('audio.m4a','0:a'))) {
    & ffmpeg -hide_banner -loglevel error -n -i $both -map $entry[1] -c copy (Join-Path $web $entry[0])
    if ($LASTEXITCODE) { throw 'Web sample generation failed' }
}
foreach ($entry in @(@('both.mp4','both.m3u8'),@('video.mp4','video.m3u8'),@('audio.m4a','audio.m3u8'))) {
    & ffmpeg -hide_banner -loglevel error -n -i (Join-Path $web $entry[0]) -c copy -hls_time 2 -hls_list_size 0 (Join-Path $web $entry[1])
    if ($LASTEXITCODE) { throw 'Web playlist generation failed' }
}
$list = [IO.File]::ReadAllText((Join-Path $web 'both.m3u8'))
[IO.File]::WriteAllText((Join-Path $web 'live.m3u8'), $list.Replace('#EXT-X-ENDLIST',''))
[IO.File]::WriteAllText((Join-Path $web 'foreign.m3u8'), $list.Replace('both','http://localhost:9/both'))
# These inputs exercise the original importer and its Win64 FFmpeg fallback.
$audioSamples = Join-Path (Split-Path -Parent $samples) 'music'
New-Item -ItemType Directory -Path $audioSamples | Out-Null
$codecs = [ordered]@{m4a='aac';flac='flac';opus='libopus';mka='flac';ac3='ac3';eac3='eac3';dts='dca'}
foreach ($entry in $codecs.GetEnumerator()) {
    & ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i 'sine=f=440:d=1.5:r=48000' -ac 2 -c:a $entry.Value -strict -2 (Join-Path $audioSamples ("audio."+$entry.Key))
    if ($LASTEXITCODE) { throw ("Audio sample generation failed for "+$entry.Key) }
}
