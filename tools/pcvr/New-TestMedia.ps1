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
# One tone per channel, named and unnamed, to hear which ear each one reaches.
$sides = [ordered]@{'stereo'=@('stereo',500,700);'51'=@('5.1',500,700,900,60,1300,1500);'71'=@('7.1',500,700,900,60,1300,1500,1700,1900);'40'=@('4.0',500,700,900,1300)}
foreach ($entry in $sides.GetEnumerator()) {
    $layout, $tones = $entry.Value
    $waves = ($tones | ForEach-Object { "0.1*sin(2*PI*$_*t)" }) -join '|'
    & ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=320x180:rate=30:duration=8' -f lavfi -i "aevalsrc=exprs='$waves':c=${layout}:s=48000:d=8" `
        -c:v libx264 -preset ultrafast -c:a pcm_s16le (Join-Path $samples "pcvr-sides-$($entry.Key).mkv")
    if ($LASTEXITCODE) { throw 'Channel sample generation failed' }
}
& ffmpeg -nostdin -hide_banner -loglevel error -n -i (Join-Path $samples 'pcvr-sides-51.mkv') -c:v copy -c:a ac3 -b:a 640k (Join-Path $samples 'pcvr-sides-ac3.mkv')
if ($LASTEXITCODE) { throw 'AC3 sample generation failed' }
# Two channels first, six from the second second on, as broadcasts change over.
& ffmpeg -nostdin -hide_banner -loglevel error -n -t 2 -i (Join-Path $samples 'pcvr-sides-stereo.mkv') -vn -c:a ac3 -b:a 384k (Join-Path $samples 'sides-two.ac3')
& ffmpeg -nostdin -hide_banner -loglevel error -n -t 6 -i (Join-Path $samples 'pcvr-sides-51.mkv') -vn -c:a ac3 -b:a 384k (Join-Path $samples 'sides-six.ac3')
$joined = [IO.File]::ReadAllBytes((Join-Path $samples 'sides-two.ac3')) + [IO.File]::ReadAllBytes((Join-Path $samples 'sides-six.ac3'))
[IO.File]::WriteAllBytes((Join-Path $samples 'sides-both.ac3'), [byte[]]$joined)
& ffmpeg -nostdin -hide_banner -loglevel error -n -i (Join-Path $samples 'pcvr-sides-stereo.mkv') -i (Join-Path $samples 'sides-both.ac3') -map 0:v -map 1:a -c copy (Join-Path $samples 'pcvr-sides-change.mkv')
if ($LASTEXITCODE) { throw 'Changing channel sample generation failed' }
# From two channels to one: the left tone stays, for both ears.
& ffmpeg -nostdin -hide_banner -loglevel error -n -t 6 -i (Join-Path $samples 'pcvr-sides-stereo.mkv') -vn -af 'pan=mono|c0=c0' -c:a ac3 -b:a 192k (Join-Path $samples 'sides-one.ac3')
$joined = [IO.File]::ReadAllBytes((Join-Path $samples 'sides-two.ac3')) + [IO.File]::ReadAllBytes((Join-Path $samples 'sides-one.ac3'))
[IO.File]::WriteAllBytes((Join-Path $samples 'sides-less.ac3'), [byte[]]$joined)
& ffmpeg -nostdin -hide_banner -loglevel error -n -i (Join-Path $samples 'pcvr-sides-stereo.mkv') -i (Join-Path $samples 'sides-less.ac3') -map 0:v -map 1:a -c copy (Join-Path $samples 'pcvr-sides-less.mkv')
if ($LASTEXITCODE) { throw 'Mono turn sample generation failed' }
# Sound around the viewer: 500 Hz from the left, 700 Hz from the right.
$around = '0.1*sin(2*PI*500*t)+0.1*sin(2*PI*700*t)|0.1*sin(2*PI*500*t)-0.1*sin(2*PI*700*t)|0|0'
& ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=320x180:rate=30:duration=8' -f lavfi -i "aevalsrc=exprs='$around':c=4.0:s=48000:d=8" `
    -filter_complex '[1:a]channelmap=map=0|1|2|3:channel_layout=ambisonic 1[a]' -map 0:v -map '[a]' -c:v libx264 -preset ultrafast -c:a libopus -mapping_family 2 -b:a 256k (Join-Path $samples 'pcvr-sides-around.mkv')
if ($LASTEXITCODE) { throw 'Ambisonic sample generation failed' }
# The same as AAC in an MP4, whose header alone knows that these are not four loudspeakers. And six channels at another rate.
$plain = Join-Path $samples 'sides-four.mp4'
if (-not (Test-Path -LiteralPath (Join-Path $samples 'pcvr-sides-declared.mp4'))) {
    & ffmpeg -nostdin -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=320x180:rate=30:duration=8' -f lavfi -i "aevalsrc=exprs='$around':c=4.0:s=48000:d=8" `
        -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -b:a 384k $plain
    if ($LASTEXITCODE) { throw 'Declared sample generation failed' }
    & python -B (Join-Path $PSScriptRoot '../../tests/pcvr/sound_field_clip.py') $plain (Join-Path $samples 'pcvr-sides-declared.mp4')
    if ($LASTEXITCODE) { throw 'Declared sample generation failed' }
}
& ffmpeg -nostdin -hide_banner -loglevel error -n -i (Join-Path $samples 'pcvr-sides-51.mkv') -c:v copy -c:a pcm_s16le -ar 44100 (Join-Path $samples 'pcvr-sides-441.mkv')
if ($LASTEXITCODE) { throw 'Rate sample generation failed' }
# A film that carries its own cover, and a server's moving one.
$cover = Join-Path $samples 'cover.png'
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'color=c=0x20a040:size=320x180' -frames:v 1 $cover
if ($LASTEXITCODE) { throw 'Cover generation failed' }
& ffmpeg -hide_banner -loglevel error -n -i $video -map 0:v -map 0:a -c copy -attach $cover -metadata:s:t mimetype=image/png -metadata:s:t filename=cover.png (Join-Path $samples 'pcvr-cover.mkv')
if ($LASTEXITCODE) { throw 'Covered film generation failed' }
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=320x180:rate=10' -t 1 -c:v libwebp_anim -loop 0 -quality 60 (Join-Path $samples 'pcvr-moving.webp')
if ($LASTEXITCODE) { throw 'Moving cover generation failed' }
# Larger than the AVIO buffer, with a second keyframe well beyond it.
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=1280x720:rate=24' -t 6 -c:v libx264 -preset ultrafast -g 24 -movflags +faststart (Join-Path $samples 'pcvr-range.mp4')
if ($LASTEXITCODE) { throw 'Range sample generation failed' }
# A key picture every five seconds, in containers with an index and without one.
$keys = Join-Path $samples 'pcvr-keys.mp4'
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=s=640x360:r=30:d=40' -f lavfi -i 'sine=440:d=40' `
    -c:v libx264 -preset ultrafast -pix_fmt yuv420p -g 150 -keyint_min 150 -sc_threshold 0 -bf 2 -c:a aac $keys
if ($LASTEXITCODE) { throw 'Key picture sample generation failed' }
foreach ($kind in 'mkv','ts','avi') {
    $sound = if ($kind -eq 'avi') { 'mp3' } else { 'copy' }
    & ffmpeg -hide_banner -loglevel error -n -i $keys -c:v copy -c:a $sound (Join-Path $samples "pcvr-keys.$kind")
    if ($LASTEXITCODE) { throw "Key picture sample generation failed: $kind" }
}
# A Blu-ray image of that film whose first sectors and navigation files are blank.
$clip = Join-Path $samples 'pcvr-clip.m2ts'
& ffmpeg -hide_banner -loglevel error -n -i $keys -c:v copy -c:a ac3 -f mpegts -mpegts_m2ts_mode 1 `
    -streamid 0:0x1011 -streamid 1:0x1100 $clip
if ($LASTEXITCODE) { throw 'Disc clip generation failed' }
& python -B (Join-Path $PSScriptRoot 'disc_server.py') --image (Join-Path $samples 'pcvr-damaged.iso') --no-start $clip
if ($LASTEXITCODE) { throw 'Damaged disc generation failed' }
# One upright and one level straight line, as a side by side half sphere sees them.
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'color=black:s=1024x1024:r=30:d=30,drawbox=x=720:y=0:w=20:h=1024:c=white:t=fill,drawbox=x=0:y=300:w=1024:h=20:c=white:t=fill,v360=flat:hequirect:ih_fov=130:iv_fov=130:w=1024:h=1024,split[a][b];[a][b]hstack' -c:v libx264 -preset veryfast -g 30 -pix_fmt yuv420p (Join-Path $samples 'pcvr-lines_180_LR.mp4')
if ($LASTEXITCODE) { throw 'Straight line sample generation failed' }
# Two eyes of a 180 degree film: the right eye's picture of one flat noise lies 32 of 2048 pixels further left, 2.8 degrees.
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'color=c=gray:size=260x128:rate=24,noise=alls=100:all_seed=7,format=gray,scale=2080:1024:flags=bicubic,split[a][b];[a]crop=2048:1024:0:0[l];[b]crop=2048:1024:32:0[r];[l][r]hstack,format=yuv420p' `
    -t 6 -c:v libx264 -preset ultrafast -crf 23 -g 24 (Join-Path $samples 'pcvr-focus_180_LR.mp4')
if ($LASTEXITCODE) { throw 'Stereo sample generation failed' }
# The same with the right eye's picture 6 of 1024 rows lower.
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'color=c=gray:size=260x132:rate=24,noise=alls=100:all_seed=7,format=gray,scale=2080:1056:flags=bicubic,split[a][b];[a]crop=2048:1024:0:16[l];[b]crop=2048:1024:16:10[r];[l][r]hstack,format=yuv420p' `
    -t 12 -c:v libx264 -preset ultrafast -crf 23 -g 24 (Join-Path $samples 'pcvr-tilt_180_LR.mp4')
if ($LASTEXITCODE) { throw 'Uneven stereo sample generation failed' }
# Eyes told apart by colour, for pictures and clips of one of them: left red, right blue. The half sphere's left eye is
# yellow to the right of straight ahead. VP9 states nothing that could be narrowed to one eye.
$eyes = [ordered]@{
    'pcvr-eyes_LR.mp4'=@('color=red:s=640x360:r=30:d=3[l];color=blue:s=640x360:r=30:d=3[r];[l][r]hstack','libx264')
    'pcvr-eyes-stacked_HTB.mp4'=@('color=red:s=1280x360:r=30:d=3[l];color=blue:s=1280x360:r=30:d=3[r];[l][r]vstack','libx264')
    'pcvr-eyes-squeezed_HSBS.mp4'=@('color=red:s=640x720:r=30:d=3[l];color=blue:s=640x720:r=30:d=3[r];[l][r]hstack','libx264')
    'pcvr-eyes-sphere_180_LR.mp4'=@('color=red:s=1024x1024:r=30:d=3,drawbox=x=512:y=0:w=512:h=1024:c=yellow:t=fill[l];color=blue:s=1024x1024:r=30:d=3[r];[l][r]hstack','libx264')
    'pcvr-eyes-vp9_LR.mkv'=@('color=red:s=640x360:r=30:d=3[l];color=blue:s=640x360:r=30:d=3[r];[l][r]hstack','libvpx-vp9')
}
foreach ($entry in $eyes.GetEnumerator()) {
    $graph, $codec = $entry.Value
    & ffmpeg -nostdin -hide_banner -loglevel error -n -filter_complex "$graph,format=yuv420p[v]" -map '[v]' -c:v $codec -g 15 (Join-Path $samples $entry.Key)
    if ($LASTEXITCODE) { throw 'Two eye sample generation failed' }
}
# A line of its own every two seconds for two minutes, for subtitles moved far from their time.
$timed = Join-Path $samples 'pcvr-timed.srt.txt'
$lines = foreach ($i in 0..59) {
    $a = [TimeSpan]::FromSeconds($i*2); $b = $a.Add([TimeSpan]::FromMilliseconds(1900))
    "$($i+1)`n$($a.ToString('hh\:mm\:ss\,fff')) --> $($b.ToString('hh\:mm\:ss\,fff'))`nline $($i*2)`n"
}
[IO.File]::WriteAllText($timed, ($lines -join "`n"))
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=640x360:rate=24' -f srt -i $timed -map 0:v -map 1 -t 118 `
    -c:v libx264 -preset ultrafast -g 48 -pix_fmt yuv420p -c:s srt (Join-Path $samples 'pcvr-timed.mkv')
if ($LASTEXITCODE) { throw 'Timed subtitle sample generation failed' }
# A disc menu that is one picture, then another.
$feed = Join-Path $samples 'feed'
New-Item -ItemType Directory -Path $feed | Out-Null
foreach ($entry in @(@('red','0'),@('blue','1'))) {
    & ffmpeg -hide_banner -loglevel error -n -f lavfi -i "color=$($entry[0]):s=720x480:r=30000/1001" -frames:v 1 -c:v mpeg2video -b:v 2M -output_ts_offset $entry[1] -f vob (Join-Path $feed ($entry[0]+'.vob'))
    if ($LASTEXITCODE) { throw 'Menu sample generation failed' }
}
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
# Sound of another pitch, to be kept beside a film.
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'sine=frequency=1000:duration=8' -c:a aac (Join-Path $web 'other.m4a')
if ($LASTEXITCODE) { throw 'Web sample generation failed' }
# A recording whose clock starts at 100 s, and sound for it that sets in after four seconds.
& ffmpeg -hide_banner -loglevel error -n -i $both -c copy -output_ts_offset 100 (Join-Path $web 'clock.ts')
if ($LASTEXITCODE) { throw 'Web sample generation failed' }
& ffmpeg -hide_banner -loglevel error -n -f lavfi -i 'aevalsrc=sin(2*PI*1000*t)*gte(t\,4):d=8' -c:a aac (Join-Path $web 'late.m4a')
if ($LASTEXITCODE) { throw 'Web sample generation failed' }
foreach ($entry in @(@('both.mp4','both.m3u8'),@('video.mp4','video.m3u8'),@('audio.m4a','audio.m3u8'))) {
    & ffmpeg -hide_banner -loglevel error -n -i (Join-Path $web $entry[0]) -c copy -hls_time 2 -hls_list_size 0 (Join-Path $web $entry[1])
    if ($LASTEXITCODE) { throw 'Web playlist generation failed' }
}
$list = [IO.File]::ReadAllText((Join-Path $web 'both.m3u8'))
[IO.File]::WriteAllText((Join-Path $web 'live.m3u8'), $list.Replace('#EXT-X-ENDLIST',''))
[IO.File]::WriteAllText((Join-Path $web 'foreign.m3u8'), $list.Replace('both','http://localhost:9/both'))
# Parts with one key picture each, a tenth of a second shorter than the list says.
& ffmpeg -hide_banner -loglevel error -n -i $both -c:v libx264 -preset veryfast -g 120 -keyint_min 120 -sc_threshold 0 -c:a copy `
    -hls_time 4 -hls_list_size 0 (Join-Path $web 'exact.m3u8')
if ($LASTEXITCODE) { throw 'Web playlist generation failed' }
$list = [IO.File]::ReadAllText((Join-Path $web 'exact.m3u8'))
[IO.File]::WriteAllText((Join-Path $web 'long.m3u8'), $list.Replace('#EXTINF:4.0','#EXTINF:4.1'))
# These inputs exercise the original importer and its Win64 FFmpeg fallback.
$audioSamples = Join-Path (Split-Path -Parent $samples) 'music'
New-Item -ItemType Directory -Path $audioSamples | Out-Null
$codecs = [ordered]@{m4a='aac';flac='flac';opus='libopus';mka='flac';ac3='ac3';eac3='eac3';dts='dca'}
foreach ($entry in $codecs.GetEnumerator()) {
    & ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i 'sine=f=440:d=1.5:r=48000' -ac 2 -c:a $entry.Value -strict -2 (Join-Path $audioSamples ("audio."+$entry.Key))
    if ($LASTEXITCODE) { throw ("Audio sample generation failed for "+$entry.Key) }
}
# Black at its tenth part, where a library picture is taken first.
& ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i 'color=black:size=640x360:rate=24:duration=6' -f lavfi -i 'testsrc2=size=640x360:rate=24:duration=14' `
    -filter_complex '[0][1]concat=n=2:v=1,format=yuv420p' -c:v libx264 -preset veryfast -g 24 (Join-Path $samples 'pcvr-dark-start.mp4')
if ($LASTEXITCODE) { throw 'Dark sample generation failed' }
# Films to play backwards: the number of each picture stands in its top line as black and white squares, lowest bit first.
$numbered = @(@('pcvr-reverse-h264.mp4',30,12,'1920x1080',@('-c:v','libx264','-preset','veryfast','-pix_fmt','yuv420p','-bf','3')),
    @('pcvr-reverse-hevc.mkv',24,10,'1280x720',@('-c:v','libx265','-preset','veryfast','-pix_fmt','yuv420p10le','-x265-params','log-level=error:keyint=48:open-gop=1')),
    @('pcvr-reverse-soft.avi',25,8,'640x360',@('-c:v','mpeg4','-q:v','4','-bf','2','-g','50')))
foreach ($entry in $numbered) {
    $name, $rate, $length, $size, $codec = $entry
    & ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i "testsrc2=size=${size}:rate=${rate}:duration=$length" `
        -f lavfi -i "color=c=black:size=16x2:rate=${rate}:duration=$length,format=gray,geq=lum='255*mod(floor(N/pow(2,X)),2)',scale=$($size.Split('x')[0]):64:flags=neighbor" `
        -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=$length" -filter_complex '[0][1]overlay=0:0:format=yuv420[v]' -map '[v]' -map 2 -c:a aac @codec (Join-Path $samples $name)
    if ($LASTEXITCODE) { throw 'Numbered sample generation failed' }
}
