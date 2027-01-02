# Speech recognition on the viewer's own computer: cutting, requests, answers, falling back (JVM only).
# With -Server http://127.0.0.1:8080/v1 and -Film "en=film.wav;zh=other.wav" the player's client also talks to a real
# server; what it heard is in build/output/remote-listening/live.txt. See RemoteListeningLiveTest.kt for the files.
param([int]$WaitSeconds = 0, [string]$Server = '', [string]$Film = '')
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$output = Join-Path $workspace 'build/output/remote-listening'
New-Item -ItemType Directory -Force $output | Out-Null
. "$PSScriptRoot/environment/Activate-QuestEnvironment.ps1"
# The same lock as Build-Player.ps1: a package being built must not see this project change under it.
$mutex = [Threading.Mutex]::new($false, 'Local\VRPassthroughPlayer-Build')
$held = $false
$env:THRU3D_LISTENING_SERVER = $Server; $env:THRU3D_LISTENING_FILM = $Film; $env:THRU3D_LISTENING_REPORT = "$output/live.txt"
# Gradle does not see these change: a run with a server is always a run.
$again = @(if ($Server) { '--rerun' })
try {
    try { $held = $mutex.WaitOne($WaitSeconds * 1000) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (!$held) { throw 'A build or another test is using the Android project. Try again when it is done.' }
    & "$workspace/android/gradlew.bat" -p "$workspace/android" "-PgodotAarPath=$ToolRoot/godot-android-api/4.7.2/godot-lib.template_debug.aar" --offline --console=plain :player-plugin:testDebugUnitTest @again --tests '*RemoteListeningTest' --tests '*RemoteListeningLiveTest' --tests '*ListeningPolicyTest' --tests '*ListeningCueCacheTest' --tests '*ListeningModelsTest' --tests '*ListeningTasksTest' --tests '*PhoneFormTest' > "$output/jvm.log"
    if ($LASTEXITCODE) { throw 'Remote listening JVM checks failed; see build/output/remote-listening/jvm.log.' }
    'Remote listening JVM checks passed.'
} finally {
    if ($held) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
