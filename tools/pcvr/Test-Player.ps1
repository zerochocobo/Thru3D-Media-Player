# Called with a fresh, already imported Test project by Build-PCVR.ps1.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][string]$Engine
)
$ErrorActionPreference = 'Stop'
$metadata = Get-Content -LiteralPath "$Stage\inputs.json" -Raw -Encoding utf8 | ConvertFrom-Json
if ($metadata.mode -ne 'Test') { throw 'Test project required' }
$project = Join-Path $Stage 'app\godot'
$localTools = Join-Path $Stage 'tools'
New-Item -ItemType Directory -Path $localTools | Out-Null
# The original generator resolves output relative to its own location.
$clips = 'Generate-CinemaDesktopTestClips.ps1'
Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) $clips) -Destination $localTools
& (Join-Path $localTools $clips) | Out-Null
& (Join-Path $PSScriptRoot 'New-TestMedia.ps1') -Stage $Stage
$sample = Join-Path $Stage 'build\output\cinema-desktop-video\samples\synthetic-audio.mp4'
$rangeSample = Join-Path (Split-Path -Parent $sample) 'pcvr-range.mp4'
& python -B (Join-Path $PSScriptRoot 'inference.py') --stage $Stage
if ($LASTEXITCODE) { throw 'PCVR inference build failed' }
& python -B (Join-Path $PSScriptRoot 'test_inference.py') (Join-Path $Stage 'inference')
if ($LASTEXITCODE) { throw 'PCVR inference protocol failed' }
& python -B (Join-Path $PSScriptRoot 'test_voices.py') (Join-Path $Stage 'inference')
if ($LASTEXITCODE) { throw 'PCVR voice sample protocol failed' }
$aiInput = Join-Path (Split-Path -Parent $sample) 'pcvr-speech.wav'
$aiClip = Join-Path (Split-Path -Parent $sample) 'pcvr-speech.mp4'
$aiExtra = @()
$voice = $null
try {
    Add-Type -AssemblyName System.Speech
    $voice = New-Object System.Speech.Synthesis.SpeechSynthesizer
    $english = $voice.GetInstalledVoices() | Where-Object { $_.Enabled -and $_.VoiceInfo.Culture.Name -eq 'en-US' } | Select-Object -First 1
    if ($english) {
        $voice.SelectVoice($english.VoiceInfo.Name)
        $voice.SetOutputToWaveFile($aiInput)
        $voice.Speak('Hello world. This is a test of the video player. The quick brown fox jumps over the lazy dog.')
        $aiExtra = @('speech')
    }
} catch {
    Write-Output 'PCVR_AI No local English voice. Testing silent PCM.'
} finally {
    if ($voice) { $voice.Dispose() }
}
$audioArgs = @('-f','lavfi','-i','anullsrc=r=48000:cl=stereo')
if ($aiExtra.Count) { $audioArgs = @('-i',$aiInput) }
& ffmpeg -nostdin -hide_banner -loglevel error -n -f lavfi -i 'testsrc2=size=960x540:rate=30:duration=20' @audioArgs -t 20 -c:v libx264 -preset ultrafast -c:a aac -ar 48000 -ac 2 -af apad $aiClip
if ($LASTEXITCODE) { throw 'PCVR speech fixture failed' }
& python -B (Join-Path $PSScriptRoot '../../app/pcvr/tests/pgs_fixture.py') (Split-Path -Parent $sample) --audit
if ($LASTEXITCODE) { throw 'PCVR audit fixtures failed' }
$bindingLog = Join-Path $OutputDirectory 'test_translation_binding.log'
& $Engine --path $project --headless --xr-mode off --script res://pcvr_tests/test_translation_binding.gd *> $bindingLog
if ($LASTEXITCODE -or -not (Select-String -LiteralPath $bindingLog -Pattern 'PCVR_KEY_BINDING setup=true wrong_provider=false retained=true')) {
    throw "Translation provider binding failed. See $bindingLog"
}
if ($metadata.revision) {
    $vaultInputs = @('native/pc-stream','tools/environment/prepare_pc_stream.py','app/pcvr/remote','native/airplay','third_party/airplay','app/pcvr/airplay','tools/pcvr/vault.py','app/pcvr/vault','models/licenses/DepthAnythingV2_Apache-2.0.txt',
        'android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/FavoritesVault.kt',
        'android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/FavoritesVaultTasks.kt')
    $repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path.Replace('\','/')
    $vaultInputs += @(& python -B (Join-Path $PSScriptRoot 'services.py') --inputs)
    if ($LASTEXITCODE) { throw 'Cannot enumerate shared Kotlin inputs' }
    & git -c "safe.directory=$repo" -C $repo diff --quiet $metadata.revision -- @vaultInputs
    if ($LASTEXITCODE) { throw 'Unpinned Kotlin inputs in PCVR test' }
}
& python -B (Join-Path $PSScriptRoot 'services.py') (Join-Path $Stage 'inference')
if ($LASTEXITCODE) { throw 'Kotlin services unavailable' }
& python -B (Join-Path $PSScriptRoot 'companions.py') --test-host $Stage
if ($LASTEXITCODE) { throw 'Windows test companions unavailable' }
& python -B (Join-Path $PSScriptRoot 'test_launcher.py') (Join-Path $Stage 'inference/Thru3D-PCVR.exe')
if ($LASTEXITCODE) { throw 'Windows child process containment failed' }
& python -B (Join-Path $PSScriptRoot 'ffmpeg_runtime.py') $Stage
if ($LASTEXITCODE) { throw 'Windows codec capability check failed' }
& python -B (Join-Path $PSScriptRoot 'test_airplay.py') $Stage
if ($LASTEXITCODE) { throw 'Windows AirPlay loopback or samples failed' }
& python -B (Join-Path $PSScriptRoot 'test_services.py') (Join-Path $Stage 'inference/Thru3D-Services.exe')
if ($LASTEXITCODE) { throw 'Shared Kotlin rules failed' }
& python -B (Join-Path $PSScriptRoot 'test_web_video.py') (Join-Path $Stage 'inference/web-video')
if ($LASTEXITCODE) { throw 'Page extractor rules failed' }
& python -B (Join-Path $PSScriptRoot 'test_photo_codec.py') --stage $Stage
if ($LASTEXITCODE) { throw 'Picture decoder (test_photo_codec) failed' }
& python -B (Join-Path $PSScriptRoot 'test_subtitles.py') (Join-Path $Stage 'inference/Thru3D-Services.exe')
if ($LASTEXITCODE) { throw 'Online subtitle rules failed' }
& python -B (Join-Path $PSScriptRoot 'test_pdf.py') (Join-Path $Stage 'inference/Thru3D-Pdf.exe')
if ($LASTEXITCODE) { throw 'PDF page rules failed' }
& python -B (Join-Path $PSScriptRoot 'test_comic.py') (Join-Path $Stage 'inference/Thru3D-Comic.exe')
if ($LASTEXITCODE) { throw 'Comic page rules failed' }
if (Get-Command cl.exe -ErrorAction SilentlyContinue) {
    & python -B (Join-Path $PSScriptRoot '../../tests/pcvr/placed_sound.py')
    if ($LASTEXITCODE) { throw 'Changing the place of the sound failed' }
}
& python -B (Join-Path $PSScriptRoot 'test_surround.py') $Stage $Engine
if ($LASTEXITCODE) { throw 'Surround output failed' }
$oldProfile = $env:APPDATA
$sceneLog = Join-Path $OutputDirectory 'test_scene.log'
try {
    $env:APPDATA = Join-Path $Stage ('scene-profile-' + [Guid]::NewGuid().ToString('N'))
    & $Engine --path $project --xr-mode off --audio-driver Dummy --position -2400,-1200 --max-fps 60 --quit-after 1200 --script res://pcvr_tests/test_scene.gd *> $sceneLog
    if ($LASTEXITCODE -or (Select-String -LiteralPath $sceneLog -Pattern 'ERROR:|SCRIPT ERROR') -or
        -not (Select-String -LiteralPath $sceneLog -Pattern '^PCVR_SCENE checks=[1-9][0-9]* failed=false$')) {
        throw "Scene and prop import failed. See $sceneLog"
    }
} finally { $env:APPDATA = $oldProfile }
# The room behind cut-outs, in the images a runtime is really handed: once without and once with a camera of its own.
$standIn = & python -B (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'tests/pcvr/openxr_stand_in.py') (Join-Path $Stage 'xr-stand-in') | Select-Object -Last 1
if ($LASTEXITCODE) { throw 'Stand-in OpenXR runtime build failed' }
$oldXr = @($env:APPDATA,$env:XR_RUNTIME_JSON,$env:THRU3D_XR_LOG,$env:THRU3D_XR_BLEND)
try {
    foreach ($blend in @('opaque','alpha')) {
        $roomLog = Join-Path $OutputDirectory "test_room_xr-$blend.log"
        $env:APPDATA = Join-Path $Stage ('room-profile-' + [Guid]::NewGuid().ToString('N'))
        $env:XR_RUNTIME_JSON = $standIn
        $env:THRU3D_XR_LOG = Join-Path $Stage ('xr-stand-in/' + $blend + '-' + [Guid]::NewGuid().ToString('N') + '.txt')
        $env:THRU3D_XR_BLEND = $blend
        # A warning on stderr is not a failure: the exit code and the log decide.
        $ErrorActionPreference = 'Continue'
        & $Engine --path $project --xr-mode on --audio-driver Dummy --position -2400,-1200 --quit-after 3000 --script res://pcvr_tests/test_room_xr.gd *> $roomLog
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        # The engine itself reports leaks when it closes OpenXR, so only this case's own errors count.
        if ($code -or (Select-String -LiteralPath $roomLog -Pattern 'ERROR: PCVR_TEST|SCRIPT ERROR') -or
            -not (Select-String -LiteralPath $roomLog -Pattern '^PCVR_TEST checks=[1-9][0-9]* failed=false$')) {
            throw "Room passthrough ($blend) failed. See $roomLog"
        }
    }
    # What the desktop window says while the headset has the picture.
    $signLog = Join-Path $OutputDirectory 'test_desk_sign.log'
    $env:APPDATA = Join-Path $Stage ('sign-profile-' + [Guid]::NewGuid().ToString('N'))
    $ErrorActionPreference = 'Continue'
    & $Engine --path $project --xr-mode on --audio-driver Dummy --position -2400,-1200 --quit-after 3000 --script res://pcvr_tests/test_desk_sign.gd *> $signLog
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -or (Select-String -LiteralPath $signLog -Pattern 'ERROR: PCVR_TEST|SCRIPT ERROR') -or
        -not (Select-String -LiteralPath $signLog -Pattern '^PCVR_TEST checks=[1-9][0-9]* failed=false$')) {
        throw "Desktop window message failed. See $signLog"
    }
} finally { $env:APPDATA,$env:XR_RUNTIME_JSON,$env:THRU3D_XR_LOG,$env:THRU3D_XR_BLEND = $oldXr }
& python -B (Join-Path $PSScriptRoot 'vault.py') (Join-Path $Stage 'inference')
if ($LASTEXITCODE) { throw 'PCVR favorites build failed' }
$vaultLog = Join-Path $OutputDirectory 'test_vault.log'
& $Engine --path $project --headless --xr-mode off --max-fps 60 --quit-after 6000 --script res://pcvr_tests/test_vault.gd *> $vaultLog
if ($LASTEXITCODE -or (Select-String -LiteralPath $vaultLog -Pattern 'ERROR:|SCRIPT ERROR') -or
    -not (Select-String -LiteralPath $vaultLog -Pattern '^PCVR_VAULT checks=[1-9][0-9]* failures=0$')) {
    throw "Protected favorites failed. See $vaultLog"
}
# First of the cases that need the drives' program: it builds that and leaves it in the project.
$cloudLog = Join-Path $OutputDirectory 'test_cloud.log'
& python -B (Join-Path $PSScriptRoot 'test_cloud.py') $Engine $project $rangeSample *> $cloudLog
if ($LASTEXITCODE -or -not (Select-String -LiteralPath $cloudLog -SimpleMatch 'PCVR_CLOUD_OK')) {
    throw "PCVR cloud regression failed. See $cloudLog"
}
Write-Output 'PCVR_CLOUD_OK'
$previousBackend = $env:THRU3D_PCVR_AI
try {
    foreach ($backend in @('auto','cpu')) {
        $env:THRU3D_PCVR_AI = $backend
        $log = Join-Path $OutputDirectory "test_inference-$backend.log"
        & $Engine --path $project --xr-mode off --audio-driver Dummy --position -2400,-1200 --max-fps 60 --quit-after 9000 --script res://pcvr_tests/test_inference.gd -- $aiClip @aiExtra *> $log
        if ($LASTEXITCODE -or (Select-String -LiteralPath $log -Pattern 'ERROR:|SCRIPT ERROR|ObjectDB instances leaked') -or
            -not (Select-String -LiteralPath $log -Pattern '^PCVR_INFERENCE checks=[1-9][0-9]* errors=0$')) {
            throw "PCVR inference ($backend) failed. See $log"
        }
        Select-String -LiteralPath $log -Pattern '^PCVR_' | ForEach-Object { Write-Output $_.Line }
    }
} finally {
    [Environment]::SetEnvironmentVariable('THRU3D_PCVR_AI',$previousBackend,'Process')
}
$managementLog = Join-Path $OutputDirectory 'test_cloud_management.log'
& $Engine --path $project --xr-mode off --headless --quit-after 300 --script res://pcvr_tests/test_cloud_management.gd *> $managementLog
if ($LASTEXITCODE -or (Select-String -LiteralPath $managementLog -Pattern 'ERROR:|SCRIPT ERROR') -or
    -not (Select-String -LiteralPath $managementLog -Pattern '^PCVR_MANAGEMENT checks=[1-9][0-9]* failures=0$')) {
    throw "PCVR cloud management failed. See $managementLog"
}
Select-String -LiteralPath $managementLog -Pattern '^PCVR_' | ForEach-Object { Write-Output $_.Line }
$keyboardLog = Join-Path $OutputDirectory 'test_windows_input.log'
& $Engine --path $project --xr-mode off --audio-driver Dummy --position -2400,-1200 --max-fps 60 --quit-after 1800 --script res://pcvr_tests/test_windows_input.gd *> $keyboardLog
if ($LASTEXITCODE -or (Select-String -LiteralPath $keyboardLog -Pattern 'ERROR:|SCRIPT ERROR|ObjectDB instances leaked') -or
    -not (Select-String -LiteralPath $keyboardLog -Pattern '^PCVR_SYSTEM_INPUT passed=[1-9][0-9]* failed=0$')) {
    throw "PCVR Windows input regression failed. See $keyboardLog"
}
Select-String -LiteralPath $keyboardLog -Pattern '^PCVR_SYSTEM_INPUT' | ForEach-Object { Write-Output $_.Line }
$deskLog = Join-Path $OutputDirectory 'test_desk_input.log'
& $Engine --path $project --xr-mode off --audio-driver Dummy --position -2400,-1200 --max-fps 60 --quit-after 3600 --script res://pcvr_tests/test_desk_input.gd *> $deskLog
if ($LASTEXITCODE -or (Select-String -LiteralPath $deskLog -Pattern 'ERROR:|SCRIPT ERROR|ObjectDB instances leaked') -or
    -not (Select-String -LiteralPath $deskLog -Pattern '^PCVR_DESK_INPUT passed=[1-9][0-9]* failed=0$')) {
    throw "PCVR mouse and keyboard regression failed. See $deskLog"
}
Select-String -LiteralPath $deskLog -Pattern '^PCVR_DESK_INPUT' | ForEach-Object { Write-Output $_.Line }
$networkLog = Join-Path $OutputDirectory 'test_network.log'
& python -B (Join-Path $PSScriptRoot 'test_network.py') $Engine $project $rangeSample *> $networkLog
if ($LASTEXITCODE) { throw "PCVR network regression failed. See $networkLog" }
Select-String -LiteralPath $networkLog -Pattern '^PCVR_' | ForEach-Object { Write-Output $_.Line }
$stashLog = Join-Path $OutputDirectory 'test_stash.log'
& python -B (Join-Path $PSScriptRoot 'test_stash.py') $Engine $project $rangeSample *> $stashLog
if ($LASTEXITCODE) { throw "PCVR Stash test failed. See $stashLog" }
Select-String -LiteralPath $stashLog -Pattern '^PCVR_STASH_' | ForEach-Object { Write-Output $_.Line }
$bufferingLog = Join-Path $OutputDirectory 'test_buffering.log'
& python -B (Join-Path $PSScriptRoot 'test_buffering.py') $Engine $project *> $bufferingLog
if ($LASTEXITCODE) { throw "PCVR buffering test failed. See $bufferingLog" }
Select-String -LiteralPath $bufferingLog -Pattern '^PCVR_BUFFERING' | ForEach-Object { Write-Output $_.Line }
$apartLog = Join-Path $OutputDirectory 'test_apart.log'
& python -B (Join-Path $PSScriptRoot 'test_apart.py') $Engine $project *> $apartLog
if ($LASTEXITCODE) { throw "PCVR test of films with picture and sound apart failed. See $apartLog" }
Select-String -LiteralPath $apartLog -Pattern '^PCVR_APART' | ForEach-Object { Write-Output $_.Line }
$oldDecoder = $env:THRU3D_PCVR_DECODER
$failed = @()
try {
    foreach ($decoder in @('auto','software')) {
        $env:THRU3D_PCVR_DECODER = $decoder
        # The player remembers layout, tracks and delay per film. The second round
        # opens the same clips, so it starts without the first round's choices.
        if ($decoder -eq 'software') { $env:APPDATA = Join-Path $Stage ('software-profile-' + [Guid]::NewGuid().ToString('N')) }
        $cases = @('test_decoder','test_opening','test_web_stream','test_player','test_media','test_narration','test_panorama','test_autofocus','test_rooms','test_web','test_volume','test_music','test_airplay','test_remote','test_stress')
        if ($decoder -eq 'auto') { $cases += @('test_feed','test_audit','test_xr_start','test_log_upload','test_pages','test_books','test_covers','test_depth_pair','test_photo','test_picture','test_perspective','test_library','test_shelf','test_subtitles','test_pdf','test_comic','test_recycle','test_mounted','test_seek_depth','test_depth_start','test_web_capture','test_web_faults','test_return','test_recording','test_room') }
        if ($decoder -eq 'auto') { $cases += 'test_photo_full','test_photo_motion','test_photo_panorama','test_photo_splat','test_photo_heic','test_photo_lenses','test_decor_stereo' }
        if ($decoder -eq 'auto') { $cases += 'test_sound_sides','test_speakers','test_reverse','test_pickers','test_model_download','test_web_mask' }
        if ($decoder -eq 'auto') { $cases += 'test_capture_names','test_capture_eyes' }
        if ($decoder -eq 'auto') { $cases += 'test_licenses','test_disc_folder','test_share_moved','test_web_windows','test_web_sites','test_web_private','test_web_extensions' }
        if ($decoder -eq 'auto') { $cases += 'test_voices','test_children','test_incoming','test_photo_next','test_photo_ahead','test_pictures','test_songs','test_sidecars','test_danmaku','test_track_language','test_strm','test_folder_order','test_select_all','test_ears_page','test_concert','test_cinemas','test_terrace','test_seek_mode','test_skip_range','test_speed_hold','test_model_look','test_fixed_mode','test_disc_recovery' }
        if ($decoder -eq 'auto' -and $env:THRU3D_PCVR_TEST_DVD) { $cases += 'test_dvd' }
        # DISC or DISC|TITLE|X|Y: what the button at X,Y (0..1) of the disc's menu starts.
        if ($decoder -eq 'auto' -and $env:THRU3D_PCVR_TEST_MENU) { $cases += 'test_disc_menu' }
        if ($decoder -eq 'auto' -and $env:THRU3D_PCVR_TEST_VIEWS) { $cases += 'test_two_views' }
        if ($decoder -eq 'auto' -and $env:THRU3D_PCVR_TEST_DISC3D) { $cases += 'test_disc_views' }
        if ($env:THRU3D_PCVR_TEST_ONLY) {
            $cases = @($cases | Where-Object { $_ -in $env:THRU3D_PCVR_TEST_ONLY.Split(',') })
            Write-Output "PCVR ONLY $($cases -join ', ') ($decoder)"
        }
        foreach ($test in $cases) {
            if ($decoder -eq 'software' -and $test -in @('test_panorama','test_autofocus','test_rooms','test_web','test_volume','test_music','test_airplay','test_remote')) { continue }
            if ($test -eq 'test_rooms' -and -not (Test-Path -LiteralPath "$project/pcvr/decoder/rooms.gdextension")) { throw "Missing Debug room support" }
            $log = Join-Path $OutputDirectory "$test-$decoder.log"
            $options = @('--path',$project,'--xr-mode','off','--audio-driver','Dummy','--position','-2400,-1200',
                         '--max-fps','60','--quit-after','2400','--script',"res://pcvr_tests/$test.gd",'--',$sample)
            # The web cases wait for real browser processes to hang, die and return.
            if ($test -like 'test_web*' -or $test -in @('test_picture','test_shelf')) { $options[11] = '12000' }
            if ($test -in @('test_player','test_library','test_recycle','test_subtitles','test_pdf','test_volume','test_return','test_books','test_autofocus','test_covers','test_room')) { $options[11] = '6000' }
            # A voice is made, used, renamed and deleted, then every way out is tried.
            if ($test -eq 'test_voices') { $options[11] = '40000' }
            # Several browsers start, share a sign-in and end, over and over.
            if ($test -in 'test_web_private','test_web_extensions') { $options[11] = '30000' }
            # Every page and bubble goes through the real models.
            if ($test -eq 'test_comic') { $options[11] = '30000' }
            if ($test -eq 'test_photo') { $options[11] = '9000' }
            if ($test -in 'test_capture_names','test_capture_eyes') { $options[11] = '12000' }
            if ($test -in 'test_photo_full','test_photo_motion','test_photo_panorama','test_photo_splat','test_photo_heic','test_photo_lenses','test_decor_stereo') { $options[11] = '9000' }
            if ($test -in 'test_sound_sides','test_speakers','test_reverse','test_pickers','test_model_download','test_web_mask','test_remote','test_seek_mode','test_skip_range','test_speed_hold','test_model_look','test_fixed_mode','test_concert','test_opening','test_danmaku') { $options[11] = '9000' }
            if ($test -in 'test_cinemas','test_terrace') { $options[11] = '30000' }
            if ($test -in 'test_seek_depth','test_depth_start') {
                $options[11] = '9000'
                $options[-1] = Join-Path (Split-Path -Parent $sample) 'pcvr-speech.mp4'
            }
            if ($test -eq 'test_disc_recovery') {
                $options[11] = '30000'
                $options = $options[0..($options.Count-2)] + @((Join-Path (Split-Path -Parent $sample) 'pcvr-damaged.iso'),'2d')
            }
            if ($test -eq 'test_two_views') {
                $options[11] = '20000'
                $options[-1] = (Resolve-Path -LiteralPath $env:THRU3D_PCVR_TEST_VIEWS -ErrorAction Stop).Path
            }
            if ($test -eq 'test_disc_views') {
                $options[11] = '20000'
                $options[-1] = (Resolve-Path -LiteralPath $env:THRU3D_PCVR_TEST_DISC3D -ErrorAction Stop).Path
            }
            # Without a folder of Insta360 originals only the rules and the order of opening are checked.
            if ($test -eq 'test_recording' -and $env:THRU3D_PCVR_TEST_INSV) {
                $options[11] = '9000'
                $options = $options[0..($options.Count-2)] + @(Get-ChildItem -LiteralPath $env:THRU3D_PCVR_TEST_INSV -Directory | ForEach-Object FullName)
            }
            if ($test -eq 'test_disc_menu') {
                $options[11] = '30000'
                $options = $options[0..($options.Count-2)] + $env:THRU3D_PCVR_TEST_MENU.Split('|')
            }
            if ($test -eq 'test_dvd') {
                $options[-1] = (Resolve-Path -LiteralPath $env:THRU3D_PCVR_TEST_DVD -ErrorAction Stop).Path
            }
            # Lists and refusals only. With a DVD's VIDEO_TS.IFO the folder is also played from a WebDAV server.
            $served = $null
            if ($test -in 'test_disc_folder','test_share_moved') { $options = $options[0..($options.Count-2)] }
            $share = ''
            if ($test -eq 'test_disc_folder' -and $env:THRU3D_PCVR_TEST_DVD -like '*VIDEO_TS.IFO') {
                $film = Split-Path -Parent (Split-Path -Parent (Resolve-Path -LiteralPath $env:THRU3D_PCVR_TEST_DVD -ErrorAction Stop).Path)
                $share = "dvd=$film"
            }
            # Films and discs in several languages, made here and played from this PC and from a WebDAV server.
            if ($test -eq 'test_track_language') {
                $spoken = Join-Path $Stage 'build\output\languages'
                & python -B (Join-Path $PSScriptRoot 'disc_media.py') (Split-Path -Parent $sample) $spoken
                if ($LASTEXITCODE) { throw 'Films in several languages could not be made' }
                $options[-1] = $spoken
                $share = "media=$spoken"
            }
            if ($share) {
                $start = New-Object Diagnostics.ProcessStartInfo 'python',"-B `"$PSScriptRoot\disc_server.py`" `"$share`""
                $start.UseShellExecute = $false
                $start.RedirectStandardOutput = $true
                $start.CreateNoWindow = $true
                $served = [Diagnostics.Process]::Start($start)
                $options[11] = '20000'
                $options += "http://127.0.0.1:$($served.StandardOutput.ReadLine().Trim())"
                if ($test -eq 'test_disc_folder') { $options += 'dvd','dvd' }
            }
            # Codec libraries print harmless notes to stderr. Judge the exit code, the
            # result line and engine errors, not the stream a line arrived on.
            $ErrorActionPreference = 'Continue'
            & $Engine @options *> $log
            $code = $LASTEXITCODE
            if ($served) { $served.Kill() }
            $ErrorActionPreference = 'Stop'
            $result = Get-Content -LiteralPath $log -Raw -Encoding utf8
            $required = switch ($test) {
                'test_decoder' {'PCVR_DECODER_OK'}
                'test_opening' {'PCVR_OPENING checks=\d+ failures=0'}
                'test_web_stream' {'PCVR_WEB_STREAM_OK'}
                'test_audit' {'PCVR_AUDIT checks=\d+ failed=0'}
                'test_pages' {'PCVR_PAGES checks=\d+ failures=0'}
                'test_library' {'PCVR_LIBRARY checks=\d+ failures=0'}
                'test_shelf' {'PCVR_SHELF checks=\d+ failures=0'}
                'test_recycle' {'PCVR_RECYCLE checks=\d+ failures=0'}
                'test_seek_depth' {'PCVR_SEEK checks=\d+ failures=0'}
                'test_web_capture' {'PCVR_CAPTURE checks=\d+ failures=0'}
                'test_web_faults' {'PCVR_FAULTS checks=\d+ failures=0'}
                'test_recording' {'PCVR_RECORDING checks=\d+ failures=0'}
                'test_return' {'PCVR_RETURN checks=\d+ failures=0'}
                'test_disc_folder' {'PCVR_DISC_FOLDER checks=\d+ failures=0'}
                'test_disc_recovery' {'PCVR_DISC_RECOVERY checks=\d+ failures=0'}
                'test_share_moved' {'PCVR_SHARE_MOVED checks=\d+ failures=0'}
                'test_web_windows' {'PCVR_WEB_WINDOWS checks=\d+ failures=0'}
                'test_web_sites' {'PCVR_WEB_SITES checks=\d+ failures=0'}
                'test_web_private' {'PCVR_WEB_PRIVATE checks=\d+ failures=0'}
                'test_web_extensions' {'PCVR_WEB_EXTENSIONS checks=\d+ failures=0'}
                'test_capture_names' {'PCVR_NAMES checks=[1-9]\d* ok=true'}
                'test_capture_eyes' {'PCVR_EYES checks=[1-9]\d* ok=true'}
                'test_depth_pair' {'PCVR_PAIR passed'}
                'test_picture' {'PCVR_PICTURE_OK'}
                'test_perspective' {'PCVR_PERSPECTIVE_OK'}
                'test_stress' {'PCVR_STRESS switches=30 confirmed=100 errors=0'}
                default {'PCVR_TEST checks=\d+ failed=false|PCVR_[A-Z]+ checks=[1-9]\d* failures=0'}
            }
            if ($code -ne 0 -or $result -notmatch $required -or
                $result -match '(?m)^(?:\S+\.exe : )?(?:SCRIPT ERROR|SHADER ERROR|ERROR):|ObjectDB instances leaked') {
                # The rest still runs: one long suite then names every fault.
                $failed += "$test ($decoder) $code"
                Write-Output "PCVR FAILED $test ($decoder) $code. See $log"
                continue
            }
            Select-String -LiteralPath $log -Pattern '^PCVR_' | ForEach-Object { Write-Output $_.Line }
        }
    }
} finally {
    [Environment]::SetEnvironmentVariable('THRU3D_PCVR_DECODER',$oldDecoder,'Process')
    $env:APPDATA = $oldProfile
}
if ($failed) { throw ('PCVR cases failed: ' + ($failed -join ', ')) }
