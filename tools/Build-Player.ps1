[CmdletBinding()]
param([string]$ToolRoot = $(if ($env:THRU3D_TOOL_ROOT) { $env:THRU3D_TOOL_ROOT } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.cache\thru3d-toolchain' }),
    [ValidateSet('OfficialRelease','SourceFrame')][string]$MpvCandidate = 'SourceFrame',
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9_.-]*\.apk$')][string]$ApkName = '',
    [ValidateSet('Quest','Pico','OpenXR')][string]$XrVendor = 'Quest',
    [ValidateSet('Debug','Release')][string]$BuildType = 'Debug',
    # Only to deploy while unrelated work-in-progress unit tests do not compile.
    [switch]$SkipUnitTests,
    # Dedicated device diagnostics only; normal Debug APKs contain no test media/oracles.
    [switch]$IncludeDiagnostics,
    # Version-matched assets imported with tools/Import-ModelAssets.ps1.
    [switch]$UsePreparedModelAssets,
    [string]$RvmDistillCandidate = '',
    # Legacy argument accepted for existing callers; narration is included by default.
    [switch]$EnableNarrationDevelopment,
    # A worktree has no keystore of its own: point at the main checkout's keystore/signing.
    [string]$SigningDirectory = '',
    # A separate package keeps emulator Debug diagnostics apart from an installed Release; .probe is the
    # QUEST Debug twin of the Douyin frame probe package. The .cabinbench app uses its own settings
    # for cold starts and idle scene comparisons on QUEST.
    [ValidateSet('','com.wapok.thru3d.emulator','com.wapok.thru3d.probe','com.wapok.thru3d.cabinbench','com.wapok.thru3d.asrtest','com.wapok.thru3d.filmlight','com.wapok.thru3d.drawing','com.wapok.thru3d.pc','com.wapok.thru3d.secondui','com.wapok.thru3d.hybrid','com.wapok.thru3d.gaussian','com.wapok.thru3d.zoomtest','com.wapok.thru3d.picowindow','com.wapok.thru3d.galaxy')][string]$DebugApplicationId = '',
    # PICO China uses the same identity, with a distinct channel and upload build number.
    [switch]$PicoChinaStore,
    # Optional Meta store identity, separate from the ordinary Quest application.
    [switch]$QuestStore,
    [switch]$DouyinPlaybackLog,
    [string]$GeckoProbeAar = '',
    # Comparison build: store native libraries without ZIP compression, retaining extraction.
    [switch]$UncompressedNativeLibraries,
    # Legacy: every build includes the private beach now; accepted so older commands still run.
    [switch]$IncludePrivateBeach,
    [ValidateRange(0,2100000000)][int]$AndroidVersionCode = 0,
    [ValidatePattern('^[0-9]{8}$')][string]$ReleaseDate = '')
$ErrorActionPreference = 'Stop'
$rvmCandidateHash = $null
if ($RvmDistillCandidate) {
    if ($BuildType -ne 'Debug' -or $XrVendor -ne 'Quest' -or $DebugApplicationId -or $QuestStore -or $DouyinPlaybackLog -or $IncludeDiagnostics) {
        throw 'RvmDistillCandidate requires a separate ordinary QUEST Debug comparison build.'
    }
    $RvmDistillCandidate = (Resolve-Path -LiteralPath $RvmDistillCandidate).Path
    if ([IO.Path]::GetExtension($RvmDistillCandidate) -ne '.mnn') { throw 'Expected a converted MNN candidate.' }
    $rvmCandidateHash = (Get-FileHash -LiteralPath $RvmDistillCandidate -Algorithm SHA256).Hash.ToLowerInvariant()
    if (-not $ApkName) { $ApkName = "Thru3D-QUEST-RVM-AB-$($rvmCandidateHash.Substring(0,12))-debug.apk" }
}
$releaseStamp = if ($ReleaseDate) {
    if ($BuildType -ne 'Release') { throw 'ReleaseDate is limited to Release builds.' }
    [void][datetime]::ParseExact($ReleaseDate, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture)
    $ReleaseDate
} else { Get-Date -Format 'yyyyMMdd' }
if (($PicoChinaStore -or $AndroidVersionCode -gt 0) -and ($BuildType -ne 'Release' -or $XrVendor -ne 'Pico')) {
    throw 'PicoChinaStore and AndroidVersionCode are limited to PICO Release builds.'
}
if ($PicoChinaStore -and $AndroidVersionCode -eq 0) { throw 'PICO China requires an explicit AndroidVersionCode greater than the last PICO upload.' }
if ($QuestStore -and ($BuildType -ne 'Release' -or $XrVendor -ne 'Quest')) { throw 'QuestStore is limited to QUEST Release builds.' }
$distributionChannel = if ($PicoChinaStore) { 'pico_cn_store' } elseif ($QuestStore) { 'quest_store' } else { 'standard' }
if ($UncompressedNativeLibraries -and ($BuildType -ne 'Release' -or $XrVendor -ne 'Quest')) { throw 'UncompressedNativeLibraries is limited to QUEST Release comparison builds.' }
$probeVerification = $DebugApplicationId -eq 'com.wapok.thru3d.probe'
if ($probeVerification -and -not ($DouyinPlaybackLog -and $BuildType -eq 'Debug' -and $XrVendor -eq 'Quest')) {
    throw 'The probe application id is limited to the QUEST Debug verification of DouyinPlaybackLog.'
}
if ($DouyinPlaybackLog -and -not ($QuestStore -or $probeVerification -or ($XrVendor -eq 'Pico' -and $BuildType -eq 'Release'))) {
    throw 'DouyinPlaybackLog requires a dedicated QUEST store or PICO Release diagnostic package.'
}
if ($DouyinPlaybackLog -and (-not $GeckoProbeAar -or -not (Test-Path -LiteralPath $GeckoProbeAar -PathType Leaf))) { throw 'The diagnostic build requires the patched ARM64 GeckoProbeAar.' }
if ($GeckoProbeAar -and -not $DouyinPlaybackLog) { throw 'GeckoProbeAar is only for the diagnostic build.' }
if ($env:THRU3D_PROBE_MAVEN -or $env:THRU3D_PROBE_COORDINATE) { throw 'Unexpected inherited diagnostic engine override.' }
$customApkName = [bool]$ApkName
if (-not $ApkName) {
    $ApkName = if ($BuildType -eq 'Release') {
        switch ($XrVendor) {
            'Pico' { if ($PicoChinaStore) { 'Thru3D-PICO-CN-STORE-release.apk' } else { 'Thru3D-PICO-release.apk' } }
            'OpenXR' { 'Thru3D-OpenXR-release.apk' }
            default { 'Thru3D-QUEST-release.apk' }
        }
    } else {
        switch ($XrVendor) {
            'Pico' { 'Thru3D-PICO-debug.apk' }
            'OpenXR' { 'Thru3D-OpenXR-debug.apk' }
            default { 'Thru3D-QUEST-debug.apk' }
        }
    }
}
$exportPreset = switch ($XrVendor) {
    'Pico' { 'PICO 4' }
    'OpenXR' { 'OpenXR (Experimental)' }
    default { 'Quest 3' }
}
if ($XrVendor -eq 'OpenXR') {
    Write-Output 'Experimental standard OpenXR target: device runtime, full controller input and passthrough require device validation.'
}
$applicationId = if ($QuestStore) { 'com.thru3d.quest' } else { 'com.wapok.thru3d' }
$applicationName = if ($QuestStore) { 'Thru3D Media Player XR' } else { 'Thru3D Media Player' }
$cabinBenchmark = $DebugApplicationId -eq 'com.wapok.thru3d.cabinbench'
$asrTest = $DebugApplicationId -eq 'com.wapok.thru3d.asrtest'
$filmLightTest = $DebugApplicationId -eq 'com.wapok.thru3d.filmlight'
$pcTest = $DebugApplicationId -eq 'com.wapok.thru3d.pc'
$drawingTest = $DebugApplicationId -eq 'com.wapok.thru3d.drawing'
$secondUiTest = $DebugApplicationId -eq 'com.wapok.thru3d.secondui'
$hybridTest = $DebugApplicationId -eq 'com.wapok.thru3d.hybrid'
$gaussianTest = $DebugApplicationId -eq 'com.wapok.thru3d.gaussian'
$zoomTest = $DebugApplicationId -eq 'com.wapok.thru3d.zoomtest'
$picoWindowTest = $DebugApplicationId -eq 'com.wapok.thru3d.picowindow'
$concertTest = $DebugApplicationId -eq 'com.wapok.thru3d.galaxy'
if ($cabinBenchmark -or $asrTest -or $filmLightTest -or $drawingTest -or $pcTest -or $secondUiTest -or $hybridTest -or $gaussianTest -or $zoomTest -or $concertTest) {
    if ($BuildType -ne 'Debug' -or $XrVendor -ne 'Quest') { throw 'The isolated player tests require QUEST Debug.' }
    $applicationId = $DebugApplicationId
    $applicationName = if ($secondUiTest) { 'Thru3D UI Test' } elseif ($asrTest) { 'Thru3D ASR Test' } elseif ($filmLightTest) { 'Thru3D Film Light' } elseif ($pcTest) { 'Thru3D PC Test' } elseif ($drawingTest) { 'Thru3D Drawing Test' } else { 'Thru3D Cabin Benchmark' }
    if ($hybridTest) { $applicationName = 'Thru3D Hybrid' }
    if ($gaussianTest) { $applicationName = 'Thru3D Gaussian Test' }
    if ($zoomTest) { $applicationName = 'Thru3D Zoom Test' }
    if ($concertTest) { $applicationName = 'Thru3D Galaxy' }
} elseif ($DebugApplicationId -and -not $probeVerification) {
    if ($BuildType -ne 'Debug' -or $XrVendor -ne 'Pico') { throw 'The emulator and window test application ids are limited to PICO Debug builds.' }
    $applicationId = $DebugApplicationId
    if ($picoWindowTest) { $applicationName = 'Thru3D Window Test' }
}
if ($probeVerification) {
    $applicationId = $DebugApplicationId
}
if ($RvmDistillCandidate) {
    $applicationId = 'com.wapok.thru3d.rvmab'
    $applicationName = 'Thru3D RVM A-B'
}
function Convert-HexString([byte[]]$Bytes) { -join ($Bytes | ForEach-Object { $_.ToString('X2') }) }
$workspace = Split-Path -Parent $PSScriptRoot
$projectDirectory = Join-Path $workspace 'app\godot'
$appVersion = [regex]::Match((Get-Content (Join-Path $projectDirectory 'project.godot') -Raw), '(?m)^config/version="([^"]+)"').Groups[1].Value
$releaseNotesPath = Join-Path $projectDirectory 'data\release_notes.json'
$notesChecker = Join-Path $PSScriptRoot 'check_release_notes.py'
& (Join-Path $workspace '.venv/Scripts/python.exe') $notesChecker $releaseNotesPath $appVersion --build-type $BuildType --channel $distributionChannel
if ($LASTEXITCODE -ne 0) { throw 'Release notes input check failed.' }
& (Join-Path $workspace '.venv/Scripts/python.exe') (Join-Path $PSScriptRoot 'check_ui_texts.py') --build-type $BuildType
if ($LASTEXITCODE -ne 0) { throw 'UI texts are not translated into every language.' }
& (Join-Path $workspace '.venv/Scripts/python.exe') (Join-Path $PSScriptRoot 'check_image_transfers.py')
if ($LASTEXITCODE -ne 0) { throw 'Runtime image transfer guard failed.' }
& (Join-Path $workspace '.venv/Scripts/python.exe') (Join-Path $PSScriptRoot 'Build-ChineseLexicon.py') --check
if ($LASTEXITCODE -ne 0) { throw 'Chinese keyboard lexicon is missing or stale.' }
& "$PSScriptRoot\Assert-NarrationPackaged.ps1"
& "$PSScriptRoot\Assert-VideoDepthModels.ps1" -Workspace $workspace
& "$PSScriptRoot\Assert-TextProtectionModel.ps1" -Workspace $workspace
# Gradle outputs, Godot's import cache and evidence paths belong to one checkout.
# Concurrent builds can otherwise package another run's plugin or overwrite its tests.
$buildMutex = [Threading.Mutex]::new($false, 'Local\VRPassthroughPlayer-Build')
$buildLockHeld = $false
$originalExportPresets = $null
$originalAndroidBuildScript = $null
$uncompressedAndroidBuildScript = $null
$originalProjectConfig = $null
$channelProjectConfig = $null
$originalSigningEnvironment = @{ THRU3D_QUEST_GECKO_SIZE = $env:THRU3D_QUEST_GECKO_SIZE }
foreach ($key in @('GODOT_ANDROID_KEYSTORE_DEBUG_PATH','GODOT_ANDROID_KEYSTORE_DEBUG_USER','GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD','GODOT_ANDROID_KEYSTORE_RELEASE_PATH','GODOT_ANDROID_KEYSTORE_RELEASE_USER','GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD','ORG_GRADLE_PROJECT_android.jetifier.ignorelist')) {
    $originalSigningEnvironment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
}
$projectConfigPath = Join-Path $workspace 'app/godot/project.godot'
$exportPresetsPath = Join-Path $workspace 'app\godot\export_presets.cfg'
try {
    try { $buildLockHeld = $buildMutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $buildLockHeld = $true }
    if (-not $buildLockHeld) {
        Write-Output 'Waiting for the active player build to finish...'
        try { $buildLockHeld = $buildMutex.WaitOne() }
        catch [Threading.AbandonedMutexException] { $buildLockHeld = $true }
    }
# Stops here when the folders moved to the fast disk lost their links; otherwise the build
# would quietly start over on the slow disk.
$buildDiskSwitch = Join-Path $PSScriptRoot 'Switch-BuildDisk.ps1'
if (Test-Path -LiteralPath $buildDiskSwitch) { & $buildDiskSwitch -Check -ToolRoot $ToolRoot }
. "$PSScriptRoot\environment\Activate-QuestEnvironment.ps1" -ToolRoot $ToolRoot
if ($DouyinPlaybackLog) {
    $probeRepo = Join-Path $workspace 'build/gecko-frame-maven'
    $probeTool = Join-Path $workspace 'tools/geckoview/stage_engine.py'
    $probeArgs = @($GeckoProbeAar, '--gradle-cache', $env:GRADLE_USER_HOME, '--repository', $probeRepo)
}
if ($DouyinPlaybackLog) {
    $coordinate = & (Join-Path $workspace '.venv/Scripts/python.exe') $probeTool @probeArgs
    if ($LASTEXITCODE -ne 0) { throw 'Could not stage diagnostic GeckoView.' }
    $env:THRU3D_PROBE_MAVEN = ([Uri]$probeRepo).AbsoluteUri
    $env:THRU3D_PROBE_COORDINATE = $coordinate
}
# Bouncy Castle contains newer-JDK multi-release entries. It has no Android support
# library references to rewrite; old Jetifier must leave this pure Java jar alone.
[Environment]::SetEnvironmentVariable('ORG_GRADLE_PROJECT_android.jetifier.ignorelist',
    (@($originalSigningEnvironment['ORG_GRADLE_PROJECT_android.jetifier.ignorelist'], 'bcprov-jdk18on') | Where-Object { $_ }) -join ',', 'Process')
if ($BuildType -eq 'Release') {
    if ($IncludeDiagnostics) { throw 'Distribution Release builds cannot include diagnostic models/media.' }
    & "$PSScriptRoot\environment\Prepare-ReleaseSigning.ps1" -ToolRoot $ToolRoot -SigningDirectory $SigningDirectory
} else {
    & "$PSScriptRoot\environment\Prepare-DebugSigning.ps1" -ToolRoot $ToolRoot -SigningDirectory $SigningDirectory
}
$presetText = [IO.File]::ReadAllText($exportPresetsPath)
$presetHeader = [regex]::Match($presetText, '(?m)^\[preset\.(\d+)\]\r?\nname="' + [regex]::Escape($exportPreset) + '"')
if (-not $presetHeader.Success) { throw 'Export preset not found.' }
$presetOptions = [regex]::Match($presetText, '(?ms)^\[preset\.' + $presetHeader.Groups[1].Value + '\.options\]\r?\n(.*?)(?=^\[|\z)').Groups[1].Value
$sourceVersionCode = [int][regex]::Match($presetOptions, '(?m)^version/code=(\d+)').Groups[1].Value
if ($sourceVersionCode -lt 1) { throw 'Export preset has no valid Android versionCode.' }
$expectedVersionCode = if ($AndroidVersionCode -gt 0) { $AndroidVersionCode } else { $sourceVersionCode }
if ($AndroidVersionCode -gt 0 -and $AndroidVersionCode -le $sourceVersionCode) { throw 'Upload AndroidVersionCode must exceed the source versionCode. Choose a value above the last code already uploaded to either PICO channel.' }
if ($XrVendor -eq 'Pico' -and $BuildType -eq 'Release' -and -not $customApkName) {
    $channelName = if ($PicoChinaStore) { 'PICO-CN-STORE' } else { 'PICO' }
    $ApkName = "Thru3D-$channelName-$appVersion-vc$expectedVersionCode-release-${releaseStamp}.apk"
}
if ($hybridTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-vc$expectedVersionCode-hybrid-debug-${releaseStamp}.apk"
}
if ($picoWindowTest -and -not $customApkName) {
    $ApkName = "Thru3D-PICO-$appVersion-vc$expectedVersionCode-window-debug-${releaseStamp}.apk"
}
if ($gaussianTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-vc$expectedVersionCode-gaussian-debug-${releaseStamp}.apk"
}
if ($concertTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-vc$expectedVersionCode-galaxy-debug-${releaseStamp}.apk"
}
if ($zoomTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-vc$expectedVersionCode-zoom-debug-${releaseStamp}.apk"
}
if ($secondUiTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-vc$expectedVersionCode-second-ui-debug-${releaseStamp}.apk"
}
if ($pcTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-pc-debug-${releaseStamp}.apk"
}
if ($drawingTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-drawing-test-debug-${releaseStamp}.apk"
}
if ($filmLightTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-filmlight-debug-${releaseStamp}.apk"
}
if ($asrTest -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-asrtest-debug-${releaseStamp}.apk"
}
if ($cabinBenchmark -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-cabinbench-debug-${releaseStamp}.apk"
}
if ($UncompressedNativeLibraries -and -not $customApkName) {
    $ApkName = "Thru3D-QUEST-$appVersion-NO-NATIVE-COMPRESSION-release-${releaseStamp}.apk"
}
if ($QuestStore -and -not $customApkName) {
    $suffix = if ($UncompressedNativeLibraries) { '-NO-NATIVE-COMPRESSION' } else { '' }
    $ApkName = "Thru3D-QUEST-META-STORE-$appVersion$suffix-release-${releaseStamp}.apk"
}
$originalProjectConfig = [IO.File]::ReadAllBytes($projectConfigPath)
$projectText = [Text.Encoding]::UTF8.GetString($originalProjectConfig)
if ($projectText -notmatch '(?m)^config/distribution_channel="standard"\r?$') { throw 'Source distribution channel must remain standard.' }
$channelProjectText = $projectText.Replace('config/distribution_channel="standard"', 'config/distribution_channel="' + $distributionChannel + '"')
if ($QuestStore) {
    $channelProjectText = [regex]::Replace($channelProjectText, '(?m)^config/name="[^"]*"', 'config/name="' + $applicationName + '"')
}
$channelProjectConfig = [Text.UTF8Encoding]::new($false).GetBytes($channelProjectText)
[IO.File]::WriteAllBytes($projectConfigPath, $channelProjectConfig)
if ($AndroidVersionCode -gt 0) {
    $originalExportPresets = [IO.File]::ReadAllBytes($exportPresetsPath)
    [IO.File]::WriteAllText($exportPresetsPath, [regex]::Replace($presetText, '(?m)^version/code=\d+', "version/code=$expectedVersionCode"), [Text.UTF8Encoding]::new($false))
}
if ($DebugApplicationId -or $QuestStore -or $RvmDistillCandidate) {
    if ($null -eq $originalExportPresets) { $originalExportPresets = [IO.File]::ReadAllBytes($exportPresetsPath) }
    $packagePresets = [IO.File]::ReadAllText($exportPresetsPath).Replace('package/unique_name="com.wapok.thru3d"', 'package/unique_name="' + $applicationId + '"')
    if ($gaussianTest) {
        $packagePresets = $packagePresets.Replace('custom_features="quest"', 'custom_features="quest,gaussian_bench"')
        if (-not $packagePresets.Contains('quest,gaussian_bench')) { throw 'Quest Gaussian test feature missing.' }
    }
    if ($QuestStore -or $RvmDistillCandidate -or $cabinBenchmark -or $asrTest -or $filmLightTest -or $drawingTest -or $pcTest -or $secondUiTest -or $hybridTest -or $gaussianTest -or $zoomTest -or $picoWindowTest -or $concertTest) {
        $packagePresets = [regex]::Replace($packagePresets, '(?m)^package/name="[^"]*"', 'package/name="' + $applicationName + '"')
    }
    [IO.File]::WriteAllText($exportPresetsPath, $packagePresets, [Text.UTF8Encoding]::new($false))
}
if ($DouyinPlaybackLog) {
    if ($QuestStore) {
        $ApkName = "Thru3D-QUEST-META-STORE-$appVersion-DOUYIN-FRAME-$releaseStamp.apk"
    } elseif ($probeVerification) {
        $ApkName = "Thru3D-QUEST-$appVersion-DOUYIN-FRAME-VERIFY-debug-$releaseStamp.apk"
    } else {
        $probePlatform = if ($PicoChinaStore) { 'PICO-CN-STORE' } else { 'PICO' }
        $ApkName = "Thru3D-$probePlatform-$appVersion-vc$expectedVersionCode-DOUYIN-FRAME-$releaseStamp.apk"
    }
}
if ($IncludeDiagnostics) {
    if ($null -eq $originalExportPresets) { $originalExportPresets = [IO.File]::ReadAllBytes($exportPresetsPath) }
    $diagnosticPresets = [IO.File]::ReadAllText($exportPresetsPath).Replace('exclude_filter="tests/*,media/*', 'exclude_filter="tests/*').Replace('include_filter="input/*,i18n/*.json,', 'include_filter="media/*.mp4,input/*,i18n/*.json,')
    [IO.File]::WriteAllText($exportPresetsPath, $diagnosticPresets, [Text.UTF8Encoding]::new($false))
}
# Co-watch is Debug-only for now: its WebRTC library lists only debug builds, and a release export
# would stop on "no suitable library", so release builds leave the folder out.
if ($BuildType -eq 'Release') {
    if ($null -eq $originalExportPresets) { $originalExportPresets = [IO.File]::ReadAllBytes($exportPresetsPath) }
    $releasePresets = [IO.File]::ReadAllText($exportPresetsPath).Replace('exclude_filter="tests/*', 'exclude_filter="addons/webrtc_native/*,tests/*')
    [IO.File]::WriteAllText($exportPresetsPath, $releasePresets, [Text.UTF8Encoding]::new($false))
}
$artifactDirectory = Join-Path $workspace 'build/output'
$logDirectory = Join-Path $artifactDirectory 'logs'
New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
$engineVersion = (& $env:GODOT_EXE --headless --version 2>&1 | Out-String).Trim()
if ($engineVersion -ne '4.7.2.stable.official.ed1daf0bf') { throw "Godot differs from the locked version: $engineVersion" }
if ($UsePreparedModelAssets) {
    if ($IncludeDiagnostics) { throw 'Prepared runtime assets do not include full diagnostics.' }
    & "$workspace/tools/Import-ModelAssets.ps1" -VerifyOnly
} else {
    & "$workspace\tools\models\Prepare-RvmCandidate.ps1" -ToolRoot $ToolRoot
}
& "$workspace\tools\environment\Prepare-MpvAndroid.ps1" -ToolRoot $ToolRoot -Candidate $MpvCandidate
& "$workspace\tools\environment\Prepare-Airplay.ps1" -ToolRoot $ToolRoot
& python "$workspace\tools\environment\prepare_pc_stream.py"
if ($LASTEXITCODE -ne 0) { throw 'PC streaming dependency check failed.' }
& python "$workspace\tools\environment\prepare_ps5_stream.py"
if ($LASTEXITCODE -ne 0) { throw 'PS5 streaming dependency check failed.' }
& "$workspace\tools\environment\Prepare-Narration.ps1"
& "$workspace\tools\environment\Prepare-VoiceVadModel.ps1"
& "$workspace\tools\environment\Prepare-Listening.ps1"
& "$workspace\tools\environment\Prepare-WebVideo.ps1"
& "$workspace\tools\environment\Prepare-WebBrowserToolchain.ps1" -ToolRoot $ToolRoot

# Extract the Java API from the matching official template, not a second engine dependency.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$apiDirectory = Join-Path $ToolRoot 'godot-android-api\4.7.2'
$godotApi = Join-Path $apiDirectory 'godot-lib.template_debug.aar'
if (-not (Test-Path -LiteralPath $godotApi)) {
    New-Item -ItemType Directory -Path $apiDirectory -Force | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $ToolRoot 'godot-templates\4.7.2.stable\android_source.zip'))
    try {
        $entry = $archive.Entries | Where-Object { $_.FullName -eq 'libs/debug/godot-lib.template_debug.aar' } | Select-Object -First 1
        if (-not $entry) { throw 'Godot Android Java API was not found in the template.' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $godotApi, $false)
    } finally { $archive.Dispose() }
}
& "$PSScriptRoot\environment\Prepare-OpenList.ps1" -ToolRoot $ToolRoot
# A cold Gradle daemon prints an SDK XML warning on stderr; only the exit code decides.
$ErrorActionPreference = 'Continue'
[string[]]$pluginTasks = @(':player-plugin:assembleDebug', ':player-plugin:assembleRelease', ':web-browser:assembleDebug', ':web-browser:assembleRelease')
& "$workspace\android\gradlew.bat" -p "$workspace\android" "-PgodotAarPath=$godotApi" "-PincludeDiagnostics=$($IncludeDiagnostics.IsPresent.ToString().ToLowerInvariant())" "-PrvmDistillCandidate=$RvmDistillCandidate" "-PdouyinPlaybackLog=$($DouyinPlaybackLog.IsPresent.ToString().ToLowerInvariant())" @pluginTasks $(if ($SkipUnitTests) { @() } else { @(':player-plugin:testDebugUnitTest', ':web-browser:testDebugUnitTest') }) --console=plain 2>&1 | Out-File (Join-Path $logDirectory 'plugin-build.log') -Encoding utf8
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE -ne 0) { throw 'Android plugin build failed; inspect build/output/logs/plugin-build.log.' }
if ($XrVendor -eq 'Pico') {
    # The 3D picture of the window on PICO OS 6.
    $picoWindowRepo = Join-Path $workspace 'build/pico-window-maven'
    $ErrorActionPreference = 'Continue'
    & "$workspace\android\gradlew.bat" -p "$workspace\android\pico-window" --project-cache-dir "$picoWindowRepo/cache" "-PpicoWindowMaven=$($picoWindowRepo.Replace('\','/'))" publishReleasePublicationToWindowRepository 2>&1 | Out-File (Join-Path $logDirectory 'pico-window-build.log') -Encoding utf8
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0) { throw 'PICO 3D window library build failed; inspect build/output/logs/pico-window-build.log.' }
    $env:THRU3D_PICO_WINDOW_MAVEN = ([Uri]$picoWindowRepo).AbsoluteUri
}
$pluginDirectory = Join-Path $projectDirectory 'addons\quest_player\bin'
if ($XrVendor -eq 'OpenXR') {
    & "$workspace/.venv/Scripts/python.exe" "$PSScriptRoot/environment/prepare_yvr_openxr.py" --aar "$pluginDirectory/yvr-openxr.aar"
    if ($LASTEXITCODE -ne 0) { throw 'YVR OpenXR library packaging failed.' }
    & "$workspace/.venv/Scripts/python.exe" "$PSScriptRoot/environment/prepare_yvr_openxr.py" --map "$pluginDirectory/yvr_input.tres"
    if ($LASTEXITCODE -ne 0) { throw 'YVR input map preparation failed.' }
}
New-Item -ItemType Directory -Path $pluginDirectory -Force | Out-Null
foreach ($variant in @('debug','release')) {
    & "$PSScriptRoot\Assert-AirplayPackaged.ps1" -ArchivePath "$workspace\android\player-plugin\build\outputs\aar\player-plugin-$variant.aar"
    & "$PSScriptRoot\Assert-NarrationPackaged.ps1" -ArchivePath "$workspace\android\player-plugin\build\outputs\aar\player-plugin-$variant.aar"
    & "$PSScriptRoot\Assert-ComicJapanesePackaged.ps1" -ArchivePath "$workspace\android\player-plugin\build\outputs\aar\player-plugin-$variant.aar"
    & "$PSScriptRoot\Assert-ListeningPackaged.ps1" -ArchivePath "$workspace\android\player-plugin\build\outputs\aar\player-plugin-$variant.aar"
    Copy-Item -LiteralPath "$workspace\android\player-plugin\build\outputs\aar\player-plugin-$variant.aar" -Destination $pluginDirectory -Force
    Copy-Item -LiteralPath "$workspace\android\web-browser\build\outputs\aar\web-browser-$variant.aar" -Destination $pluginDirectory -Force
}
# OpenXR layer extensions Godot does not request (native/xr-layer/layer_extensions.cpp): a GDExtension
# declared for this export only. Its Android library ships in the plugin AAR; the editor loads an empty
# Windows stub, so desktop runs register nothing and the export treats the declaration as valid.
$layerExtension = Join-Path $projectDirectory 'addons\quest_player\layer_extensions.gdextension'
$layerSource = Join-Path $workspace 'native\xr-layer'
$stubDirectory = Join-Path $pluginDirectory 'windows'
$stubBuild = Join-Path $workspace 'build\layer-extension-stub'
New-Item -ItemType Directory -Path $stubDirectory, $stubBuild -Force | Out-Null
$vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
if (-not (Test-Path -LiteralPath $vcvars)) { throw "MSVC Build Tools are required for the editor stub: $vcvars" }
cmd /c "`"$vcvars`" >nul 2>nul && cl /nologo /LD /std:c++17 /O2 /EHsc /W3 /WX /I`"$layerSource\gdextension`" /Fo`"$stubBuild\\`" /Fe`"$stubBuild\layer_extensions_stub.dll`" `"$layerSource\layer_extensions.cpp`"" 2>&1 | Out-File (Join-Path $logDirectory 'layer-extension-stub.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'Layer extension editor stub failed; inspect build/output/logs/layer-extension-stub.log.' }
# A running desktop preview may retain the previous stub. Never overwrite its
# mapped DLL or stop that process: select a verified, content-addressed copy.
# Only the DLL enters the project; Godot would import MSVC's .obj as a 3D model.
$stubBinary = Join-Path $stubBuild 'layer_extensions_stub.dll'
$stubHash = (Get-FileHash -LiteralPath $stubBinary -Algorithm SHA256).Hash.ToLowerInvariant()
$stubFilename = 'layer_extensions_stub_' + $stubHash.Substring(0,16) + '.dll'
$stubTarget = Join-Path $stubDirectory $stubFilename
if (-not (Test-Path -LiteralPath $stubTarget)) { Copy-Item -LiteralPath $stubBinary -Destination $stubTarget }
if ((Get-FileHash -LiteralPath $stubTarget -Algorithm SHA256).Hash.ToLowerInvariant() -ne $stubHash) {
    throw 'Layer extension editor stub content hash mismatch.'
}
# The declaration names the Android library at a project path, as the vendors addon does.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$layerVariant = $BuildType.ToLowerInvariant()
$pluginArchive = [IO.Compression.ZipFile]::OpenRead((Join-Path $pluginDirectory "player-plugin-$layerVariant.aar"))
try {
    $entry = $pluginArchive.GetEntry('jni/arm64-v8a/libquest_video_layer.so')
    if (-not $entry) { throw 'The player plugin AAR lacks libquest_video_layer.so.' }
    New-Item -ItemType Directory -Path (Join-Path $pluginDirectory 'android\arm64') -Force | Out-Null
    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $pluginDirectory 'android\arm64\libquest_video_layer.so'), $true)
} finally { $pluginArchive.Dispose() }
$extensionDeclaration = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'environment\godot\layer_extensions.gdextension')).Replace('layer_extensions_stub.dll', $stubFilename)
[IO.File]::WriteAllText($layerExtension, $extensionDeclaration, [Text.UTF8Encoding]::new($false))
$vendorsDirectory = Join-Path $projectDirectory 'addons\godotopenxrvendors'
if (-not (Test-Path -LiteralPath $vendorsDirectory)) {
    Copy-Item -LiteralPath (Join-Path $ToolRoot 'openxr-vendors\5.1.0\asset\addons\godotopenxrvendors') -Destination (Split-Path $vendorsDirectory) -Recurse
}

$androidBuildScript = Join-Path $projectDirectory 'android\build\build.gradle'
$androidTemplateVersion = Join-Path $projectDirectory 'android\.build_version'
$androidImportIgnore = Join-Path $projectDirectory 'android\build\.gdignore'
if (-not (Test-Path -LiteralPath $androidBuildScript) -or -not (Test-Path -LiteralPath $androidTemplateVersion) -or -not (Test-Path -LiteralPath $androidImportIgnore)) {
    & "$PSScriptRoot/environment/Prepare-GodotAndroidTemplate.ps1" -ToolRoot $ToolRoot -ProjectDirectory $projectDirectory | Out-File (Join-Path $logDirectory 'android-template.log') -Encoding utf8
}

# With this fixed Godot/Vendors pair, immediate --import exit crashes on a fresh
# extension scan. Let the editor finish its background metadata work before exit.
# Godot warnings arrive on stderr; the exit code and the logged errors below decide.
$ErrorActionPreference = 'Continue'
& $env:GODOT_EXE --headless --xr-mode off --path $projectDirectory --editor --quit-after 600 2>&1 | Out-File (Join-Path $logDirectory 'godot-import.log') -Encoding utf8
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE -ne 0) { throw 'Godot import failed; inspect build/output/logs/godot-import.log.' }
if ((Get-Content (Join-Path $logDirectory 'godot-import.log') -Raw) -match '(?m)^(SCRIPT ERROR:|SHADER ERROR:|ERROR:)') { throw 'Godot import reported errors.' }
$apkPath = Join-Path $artifactDirectory $ApkName
$exportArguments = @('--headless','--xr-mode','off','--path',$projectDirectory)
if ($XrVendor -eq 'Pico') {
    # Stock selection remains first; the extra candidate path is gated to the PICO ranchu emulator.
    & (Join-Path $workspace '.venv\Scripts\python.exe') (Join-Path $PSScriptRoot 'environment\prepare_pico_emulator_egl.py') --workspace $workspace --tool-root $ToolRoot
    if ($LASTEXITCODE -ne 0) { throw 'PICO emulator EGL compatibility overlay failed.' }
}
# Keep the reviewed external launch guard reproducible when Godot recreates its template.
$hostOptions = @(if ($XrVendor -eq 'OpenXR') { '--yvr' })
& (Join-Path $workspace '.venv\Scripts\python.exe') (Join-Path $PSScriptRoot 'environment\prepare_android_host.py') --workspace $workspace @hostOptions
if ($LASTEXITCODE -ne 0) { throw 'Godot Android launch guard preparation failed.' }
# The browser AAR declares SDK37.2, and Godot's generated build must use the same
# compiler/runtime dependency versions as the plugin. Keep the device target unchanged.
& "$workspace\tools\environment\Prepare-WebBrowserToolchain.ps1" -ToolRoot $ToolRoot -ForExport
$env:THRU3D_QUEST_GECKO_SIZE = if ($XrVendor -eq 'Quest' -and -not $DouyinPlaybackLog) { '1' } else { '0' }
# These are desktop OSGi manifests in multi-release jars, not Android runtime code.
# BC and jspecify both provide them; keep the dependency classes and license resources.
$osgiExclusion = "        exclude 'META-INF/versions/*/OSGI-INF/MANIFEST.MF'"
$androidBuildText = [IO.File]::ReadAllText($androidBuildScript)
if (-not $androidBuildText.Contains($osgiExclusion)) {
    if (-not $androidBuildText.Contains('    packagingOptions {')) { throw 'Godot Android packaging block changed.' }
    $androidBuildText = $androidBuildText.Replace('    packagingOptions {', "    packagingOptions {`n$osgiExclusion")
    [IO.File]::WriteAllText($androidBuildScript, $androidBuildText, [Text.UTF8Encoding]::new($false))
}
if ($UncompressedNativeLibraries) {
    # Godot couples extraction to its legacy flag. Override only ZIP compression,
    # preserving installed executable Python/QuickJS and the current resolver.
    $originalAndroidBuildScript = [IO.File]::ReadAllBytes($androidBuildScript)
    $rule = "`n// Uncompressed native comparison build, with install extraction.`nandroid { androidResources { noCompress += 'so' } }`n"
    $uncompressedAndroidBuildScript = [Text.UTF8Encoding]::new($false).GetBytes([Text.Encoding]::UTF8.GetString($originalAndroidBuildScript) + $rule)
    [IO.File]::WriteAllBytes($androidBuildScript, $uncompressedAndroidBuildScript)
}
$exportArguments += @($(if ($BuildType -eq 'Release') { '--export-release' } else { '--export-debug' }),$exportPreset,$apkPath)
$ErrorActionPreference = 'Continue'
& $env:GODOT_EXE @exportArguments 2>&1 | ForEach-Object {
    $safeLine = [string]$_
    foreach ($secret in @($env:GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD,$env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD)) {
        if ($secret) { $safeLine = $safeLine.Replace($secret,'<redacted>') }
    }
    $safeLine
} | Out-File (Join-Path $logDirectory 'godot-export.log') -Encoding utf8
$exportExitCode = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($exportExitCode -ne 0) { throw 'APK export failed; inspect build/output/logs/godot-export.log.' }
if ((Get-Content (Join-Path $logDirectory 'godot-export.log') -Raw) -match '(?m)^(SCRIPT ERROR:|SHADER ERROR:|ERROR:)') { throw 'Godot export reported errors.' }
if ($UncompressedNativeLibraries) {
    # Legacy extraction does not page-align stored libraries. Finish this new APK
    # with zipalign and the same prepared signing identity before normal assertions.
    & "$PSScriptRoot/environment/Complete-UncompressedNativeApk.ps1" -ApkPath $apkPath -BuildType $BuildType
}
& (Join-Path $workspace '.venv/Scripts/python.exe') (Join-Path $PSScriptRoot 'assert_native_compression.py') $apkPath $(if ($UncompressedNativeLibraries) { 'stored' } else { 'deflate' })
if ($LASTEXITCODE -ne 0) { throw 'APK native library compression policy differs.' }
& "$env:ANDROID_HOME\build-tools\36.1.0\apksigner.bat" verify --verbose $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'apk-signature.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK signature validation failed.' }
& "$env:ANDROID_HOME\build-tools\36.1.0\apksigner.bat" verify --print-certs $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'apk-signer-certificate.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK signer certificate inspection failed.' }
& "$env:ANDROID_HOME\build-tools\36.1.0\zipalign.exe" -c -P 16 -v 4 $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'apk-alignment.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK alignment validation failed.' }
& "$env:ANDROID_HOME\build-tools\36.1.0\aapt2.exe" dump xmltree $apkPath --file AndroidManifest.xml 2>&1 | Out-File (Join-Path $logDirectory 'apk-manifest.txt') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK manifest inspection failed.' }
& "$env:ANDROID_HOME\build-tools\36.1.0\aapt2.exe" dump badging $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'apk-badging.txt') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK display name inspection failed.' }
$applicationLabels = [regex]::Matches((Get-Content (Join-Path $logDirectory 'apk-badging.txt') -Raw), "(?m)^application-label(?:-[^:]+)?:'([^']*)'")
if ($applicationLabels.Count -eq 0 -or @($applicationLabels | Where-Object { $_.Groups[1].Value -cne $applicationName }).Count -gt 0) {
    throw "APK application display name differs from $applicationName."
}
$manifestText = Get-Content (Join-Path $logDirectory 'apk-manifest.txt') -Raw
foreach ($feature in @('org.vrpassthroughplayer.plugin.QuestPanelActivity','org.godotengine.plugin.v2.QuestHybrid')) {
    if ($manifestText.Contains($feature) -ne ($XrVendor -in @('Quest','Pico'))) { throw "Unexpected hybrid window manifest state for $feature." }
}
if ($manifestText.Contains('com.oculus.intent.category.2D') -ne ($XrVendor -eq 'Quest')) { throw 'Unexpected Quest window category.' }
# PICO OS 5 shows an activity as a window, and spares the player behind it, only with this mark.
if ([regex]::IsMatch($manifestText, 'pvr\.app\.type[^\n]*\n[^\n]*="2d"') -ne ($XrVendor -eq 'Pico')) { throw 'Unexpected PICO 2D window declaration.' }
foreach ($feature in @('org.vrpassthroughplayer.window.SpaceWindow','pico.spatial.windowcontainer.id')) {
    if ($manifestText.Contains($feature) -ne ($XrVendor -eq 'Pico')) { throw "Unexpected PICO 3D window declaration: $feature." }
}
& "$PSScriptRoot/Assert-ExternalPlaybackPackaged.ps1" -ManifestText $manifestText
if ($manifestText -notmatch ('(?m)^\s*A: package="' + [regex]::Escape($applicationId) + '"')) {
    throw 'APK application id differs from the requested package.'
}
if ($manifestText.Contains('android.permission.ACCESS_MEDIA_LOCATION')) {
    throw 'APK requests media GPS metadata access, which the player does not use.'
}
if ($XrVendor -in @('Quest','OpenXR') -and $manifestText.Contains('android.permission.READ_PHONE_STATE')) {
    throw "$XrVendor APK acquired android.permission.READ_PHONE_STATE during manifest merging."
}
# Inspect the merged APK, not just the preset. Meta immersive apps target SDK 34;
# the compile SDK may remain newer. Minimum SDK 32 excludes retired Quest 1 OSes.
$androidSdk = @{}
foreach ($sdkAttribute in @('minSdkVersion', 'targetSdkVersion')) {
    $sdkMatch = [regex]::Match($manifestText, ('android:' + $sdkAttribute + '[^\r\n]*=\s*(0x[0-9a-fA-F]+|[0-9]+)\b'))
    if (-not $sdkMatch.Success) { throw "APK manifest is missing an inspectable Android $sdkAttribute." }
    $sdkLiteral = $sdkMatch.Groups[1].Value
    $androidSdk[$sdkAttribute] = if ($sdkLiteral.StartsWith('0x')) { [Convert]::ToInt32($sdkLiteral.Substring(2), 16) } else { [int]$sdkLiteral }
}
if ($XrVendor -eq 'Quest' -and ($androidSdk.targetSdkVersion -ne 34 -or $androidSdk.minSdkVersion -ne 32)) {
    throw "Meta Quest APK must use Android min SDK 32 / target SDK 34; actual: $($androidSdk.minSdkVersion) / $($androidSdk.targetSdkVersion)."
}
if ($XrVendor -in @('Pico','OpenXR') -and $androidSdk.minSdkVersion -ne 29) {
    throw 'PICO/standard OpenXR APK must retain Android min SDK 29 for older headsets.'
}
if ($manifestText -notmatch 'android:requestLegacyExternalStorage[^\r\n]*=true') {
    throw 'APK lost Android 10 legacy shared-storage compatibility.'
}
if ($manifestText -notmatch 'android:extractNativeLibs[^\r\n]*=true') {
    throw 'The web extractor requires installed executable native libraries; enable compressed native libraries in the Godot export preset.'
}
foreach ($storagePermission in @('android.permission.READ_EXTERNAL_STORAGE','android.permission.MANAGE_EXTERNAL_STORAGE')) {
    if (-not $manifestText.Contains($storagePermission)) { throw "APK is missing local storage permission: $storagePermission" }
}
# Spatial video sound and streamed voices. An implied microphone feature would hide the app from
# headsets a store lists without one.
if (-not $manifestText.Contains('android.permission.RECORD_AUDIO')) { throw 'APK is missing the microphone permission.' }
if ((Get-Content (Join-Path $logDirectory 'apk-badging.txt') -Raw) -notmatch "(?m)^\s*uses-feature-not-required: name='android\.hardware\.microphone'") {
    throw 'APK must declare the microphone as optional hardware.'
}
if ($manifestText -notmatch ('android:versionCode[^\r\n]*=' + $expectedVersionCode + '\b')) { throw 'APK Android versionCode differs from the requested build number.' }
& "$PSScriptRoot/Assert-DistributionPackaged.ps1" -ArchivePath $apkPath -ExpectedChannel $distributionChannel
if ($DouyinPlaybackLog) {
    & (Join-Path $workspace '.venv/Scripts/python.exe') $probeTool @probeArgs --apk $apkPath
    if ($LASTEXITCODE -ne 0) { throw 'Packaged GeckoView differs from the diagnostic engine.' }
}
& (Join-Path $workspace '.venv/Scripts/python.exe') $notesChecker $releaseNotesPath $appVersion --build-type $BuildType --channel $distributionChannel --apk $apkPath
if ($LASTEXITCODE -ne 0) { throw 'Packaged release notes check failed.' }
if ($manifestText -notmatch ('android:versionName[^\r\n]*="' + [regex]::Escape($appVersion) + '"')) {
    throw 'APK version differs from the project version.'
}
if ($BuildType -eq 'Release' -and ($manifestText -match 'android:debuggable[^\r\n]*=true' -or $manifestText -match 'DebugDiagnosticsReceiver|MpvDiagnosticActivity|ExternalPlaybackProbeActivity|LocalAccessTestProvider|DEBUG_RVM_STANDALONE')) {
    throw 'Distribution APK contains debugging or diagnostic entry points.'
}
$manifestLines = $manifestText -split "`n"
$headFeature = @($manifestLines | Select-String 'android\.hardware\.vr\.headtracking')
if ($headFeature.Count -ne 1) { throw 'Expected exactly one headtracking feature.' }
$headFeatureIndex = $headFeature[0].LineNumber - 1
$headFeatureBlock = $manifestLines[$headFeatureIndex..($headFeatureIndex + 3)] -join "`n"
if ($headFeatureBlock -notmatch 'android:required[^\r\n]*=true') { throw 'Immersive APK must require 6DoF headtracking hardware.' }
$vendorManifest = @(switch ($XrVendor) {
    'Pico' { @('handtracking', 'pvr.app.splash', 'Hand_Tracking_HighFrequency', 'pvr.app.type', 'pxr.sdk.version_code', 'com.picovr.permission.HAND_TRACKING', 'com.picovr.permission.EYE_TRACKING') }
    'Quest' { @('com.oculus.ossplash', 'com.oculus.feature.PASSTHROUGH', 'com.oculus.permission.HAND_TRACKING', 'oculus.software.handtracking') }
    'OpenXR' { @('qiyu-sdk-flag', 'wave.feature.handtracking', 'com.htc.intent.category.VRAPP') }
})
foreach ($expected in (@('org.vrpassthroughplayer.plugin.QuestPlayerPlugin','org.khronos.openxr.intent.category.IMMERSIVE_HMD', $applicationId) + $vendorManifest)) {
    if (-not $manifestText.Contains($expected)) { throw "APK manifest is missing: $expected" }
}
if ($XrVendor -eq 'Pico') {
    # aapt2 prints the typed value on the line immediately following android:name.
    $eyeTracking = @($manifestLines | Select-String -CaseSensitive 'android:name[^\r\n]*="picovr\.software\.eye_tracking"')
    if ($eyeTracking.Count -ne 1 -or $manifestLines[$eyeTracking[0].LineNumber] -cnotmatch 'android:value[^\r\n]*=true\s*$') {
        throw 'PICO Store requires picovr.software.eye_tracking as boolean true in the APK manifest.'
    }
    if ($manifestText.Contains('com.oculus.permission.HAND_TRACKING')) { throw 'PICO APK contains Meta hand tracking configuration.' }
}
if ($XrVendor -ne 'Pico' -and $manifestText.Contains('com.picovr.permission.HAND_TRACKING')) { throw "$XrVendor APK contains PICO hand tracking configuration." }
if ($XrVendor -eq 'Quest' -and $manifestText.Contains('pvr.app.type')) { throw 'Quest APK contains PICO VR configuration.' }
if ($XrVendor -ne 'Pico' -and $manifestText.Contains('pvr.app.splash')) { throw "$XrVendor APK contains the PICO launch picture setting." }
if ($XrVendor -ne 'Quest' -and $manifestText.Contains('com.oculus.ossplash')) { throw "$XrVendor APK contains the Meta launch picture setting." }
if ($XrVendor -ne 'OpenXR' -and $manifestText.Contains('qiyu-sdk-flag')) { throw "$XrVendor APK contains QIYU VR configuration." }
if ($XrVendor -ne 'OpenXR' -and ($manifestText.Contains('wave.feature.') -or $manifestText.Contains('com.htc.intent.category.VRAPP'))) { throw "$XrVendor APK contains HTC VIVE Wave configuration." }
if (($XrVendor -in @('Pico','OpenXR')) -ne $manifestText.Contains('android.permission.CAMERA')) { throw "$XrVendor APK has an incorrect CAMERA declaration (PICO and OpenXR only)." }
if (($XrVendor -eq 'Quest') -ne $manifestText.Contains('horizonos.permission.HEADSET_CAMERA')) { throw "$XrVendor APK has an incorrect HEADSET_CAMERA declaration (Quest only)." }
if ($XrVendor -eq 'Quest') {
    $devicesLine = @($manifestLines | Select-String 'com\.oculus\.supportedDevices')
    if ($devicesLine.Count -ne 1) { throw 'Quest APK must declare supported devices exactly once.' }
    $devicesIndex = $devicesLine[0].LineNumber - 1
    $devicesBlock = $manifestLines[$devicesIndex..($devicesIndex + 1)] -join "`n"
    if ($devicesBlock -notmatch '="quest2\|quest3\|quest3s"') { throw 'Quest APK must support Quest 2, Quest 3 and Quest 3S.' }
}
if ($XrVendor -eq 'OpenXR' -and ($manifestText.Contains('com.oculus.supportedDevices') -or $manifestText.Contains('com.oculus.permission.HAND_TRACKING') -or $manifestText.Contains('pvr.app.type'))) {
    throw 'Standard OpenXR APK contains vendor-specific device/hand-tracking configuration.'
}
& "$workspace/.venv/Scripts/python.exe" -B "$workspace/research/object_scan/android/prepare_runtime.py" --verify-apk $apkPath
if ($LASTEXITCODE -ne 0) { throw 'Photo scanner APK verification failed.' }
$apkArchive = [IO.Compression.ZipFile]::OpenRead($apkPath)
try {
    foreach ($asset in @('netflix-debug/manifest.json','netflix-debug/nf-http.js','netflix-debug/nf-eme.js','netflix-debug/nf-events.js','netflix-plain/manifest.json')) {
        if ($null -ne $apkArchive.GetEntry("assets/$asset")) {
            throw "Unexpected Netflix diagnostic packaging: $asset"
        }
    }
    if ($XrVendor -eq 'OpenXR') {
        if ($manifestText.Contains('android.intent.category.HOME') -or -not $manifestText.Contains('android.intent.category.LAUNCHER') -or
            -not $manifestText.Contains('com.yvr.systemcore') -or $manifestText -notmatch 'com\.yvr\.application\.mode[^\n]*\n[^\n]*"vr_only"') {
            throw 'Unexpected YVR VR launch configuration.'
        }
        & "$workspace/.venv/Scripts/python.exe" "$PSScriptRoot/environment/prepare_yvr_openxr.py" --verify-apk $apkPath
        if ($LASTEXITCODE -ne 0) { throw 'OpenXR loader verification failed.' }
    } else {
        if ($manifestText.Contains('com.yvr.application.mode') -or $manifestText.Contains('com.yvr.systemcore')) {
            throw 'YVR configuration belongs only in the OpenXR distribution.'
        }
        & "$workspace/.venv/Scripts/python.exe" "$PSScriptRoot/environment/prepare_yvr_openxr.py" --verify-other-apk $apkPath
        if ($LASTEXITCODE -ne 0) { throw 'YVR distribution isolation check failed.' }
    }
    $abis = @($apkArchive.Entries | Where-Object { $_.FullName -match '^lib/([^/]+)/.+\.so$' } | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique)
    if ($abis.Count -ne 1 -or $abis[0] -ne 'arm64-v8a') { throw 'APK has unexpected native architectures.' }
    if (@($apkArchive.Entries | Where-Object { $_.FullName -match '^lib/.*/libgodot_android\.so$' }).Count -ne 1) { throw 'APK must contain exactly one Godot engine library.' }
    if (-not $apkArchive.GetEntry('lib/arm64-v8a/libgojni.so')) { throw 'APK is missing the embedded OpenList core.' }
    # Connect to PC ships in the ordinary app too. Check the finished APK for every channel.
    foreach ($pcEntry in @('lib/arm64-v8a/libquest_pc_stream.so','assets/player-licenses/pc-stream.txt',
            'assets/scripts/toolbox/tool_cards.gdc','assets/scripts/toolbox/pc_desktop.gdc',
            'assets/scripts/toolbox/pc_screen.gdc','assets/scripts/toolbox/pc_stream_info.gdc',
            'assets/scripts/toolbox/pc_illustration.gdc')) {
        $entry = $apkArchive.GetEntry($pcEntry)
        if (-not $entry -or $entry.Length -eq 0) { throw "APK is missing Connect to PC component $pcEntry" }
    }
    $coWatchLibrary = $apkArchive.Entries | Where-Object { $_.FullName -like 'lib/*/libwebrtc_native*' }
    if ($BuildType -eq 'Release' -and $coWatchLibrary) { throw 'Release APK must not carry the co-watch WebRTC library.' }
    if ($BuildType -ne 'Release' -and (Test-Path -LiteralPath (Join-Path $workspace 'app/godot/addons/webrtc_native/webrtc_native.gdextension')) -and -not $coWatchLibrary) { throw 'Debug APK is missing the co-watch WebRTC library.' }
    & "$PSScriptRoot/Assert-ImagePackaged.ps1" -ArchivePath $apkPath
    # The system shows this picture from launch until the first frame.
    foreach ($splash in @{ Quest = 'assets/vr_splash.png'; Pico = 'assets/pico_splash.png' }.GetEnumerator()) {
        $entry = $apkArchive.GetEntry($splash.Value)
        if (($null -ne $entry -and $entry.Length -gt 0) -ne ($XrVendor -eq $splash.Key)) { throw "$XrVendor APK has an incorrect launch picture: $($splash.Value)" }
    }
    if (-not $apkArchive.GetEntry('assets/p115rsacipher/LICENSE')) { throw 'APK is missing the MIT 115 cipher license.' }
    $accountLicenses = Get-Content (Join-Path $workspace 'app/godot/i18n/licenses.json') -Raw | ConvertFrom-Json
    if (-not $apkArchive.GetEntry('assets/licenses.json')) { throw 'APK is missing the global About license index.' }
    foreach ($component in $accountLicenses) {
        foreach ($asset in $component.assets) {
            if (-not $apkArchive.GetEntry('assets/' + $asset)) { throw "APK is missing global About license text: $asset" }
        }
    }
    foreach ($notice in @('assets/backgrounds/CC0-1.0.txt', 'assets/backgrounds/NOTICE.txt')) {
        if (-not $apkArchive.GetEntry($notice)) { throw "APK is missing panorama attribution/license: $notice" }
    }
    foreach ($panorama in @('belfast_sunset_puresky', 'kloppenheim_06_puresky', 'eso0932a')) {
        $panoramaImport = Get-Content (Join-Path $projectDirectory ('backgrounds/' + $panorama + '.jpg.import')) -Raw
        if ($panoramaImport -notmatch 'compress/mode=2' -or $panoramaImport -notmatch 'mipmaps/generate=true' -or $panoramaImport -notmatch 'process/size_limit=0') {
            throw "Built-in panorama must keep full dimensions, mipmaps and GPU compression: $panorama"
        }
        $panoramaMatch = [regex]::Match($panoramaImport, '(?m)^path.astc="res://([^"]+)"')
        if (-not $panoramaMatch.Success -or -not $apkArchive.GetEntry('assets/' + $panoramaMatch.Groups[1].Value)) {
            throw "APK is missing the full-resolution ASTC panorama texture: $panorama"
        }
    }
    if (-not ($apkArchive.Entries | Where-Object { $_.FullName -like '*openxr_action_map*' })) { throw 'APK is missing the fixed controller action map.' }
    $fixtureHash = $null
    $maskImportedHash = $null
    if ($IncludeDiagnostics) {
        $fixtureEntry = $apkArchive.GetEntry('assets/media/c03_sbs_grid.mp4')
        if (-not $fixtureEntry) { throw 'APK is missing the C03 calibration video.' }
        $fixtureManifest = Get-Content (Join-Path $workspace 'tests\fixtures\c03_sbs_grid.json') -Raw | ConvertFrom-Json
        $fixtureStream = $fixtureEntry.Open()
        $hashAlgorithm = [Security.Cryptography.SHA256]::Create()
        try { $fixtureHash = (Convert-HexString ($hashAlgorithm.ComputeHash($fixtureStream))).ToLowerInvariant() }
        finally { $fixtureStream.Dispose(); $hashAlgorithm.Dispose() }
        if ($fixtureHash -ne $fixtureManifest.sha256 -or $fixtureEntry.Length -ne $fixtureManifest.bytes) { throw 'Packaged C03 video does not match its fixture manifest.' }
        if ($MpvCandidate -eq 'SourceFrame') {
            $audioFixture = Get-Content (Join-Path $workspace 'tests\fixtures\mp06_audio_clock.json') -Raw | ConvertFrom-Json
            $audioEntry = $apkArchive.GetEntry('assets/media/mp06_audio_clock.mp4')
            if (-not $audioEntry -or $audioEntry.Length -ne $audioFixture.bytes) { throw 'Missing/wrong-size audio clock fixture.' }
            $audioStream = $audioEntry.Open()
            $audioSha = [Security.Cryptography.SHA256]::Create()
            try { $audioHash = (Convert-HexString ($audioSha.ComputeHash($audioStream))).ToLowerInvariant() }
            finally { $audioStream.Dispose(); $audioSha.Dispose() }
            if ($audioHash -ne $audioFixture.sha256) { throw 'Audio clock fixture bytes differ inside APK.' }
            $identityFixture = Get-Content (Join-Path $workspace 'tests\fixtures\mp03_frame_identity.json') -Raw | ConvertFrom-Json
            $identityEntry = $apkArchive.GetEntry('assets/media/mp03_frame_identity.mp4')
            if (-not $identityEntry -or $identityEntry.Length -ne $identityFixture.bytes) { throw 'Missing source-frame identity fixture.' }
            $identityStream = $identityEntry.Open()
            $identitySha = [Security.Cryptography.SHA256]::Create()
            try { $identityHash = (Convert-HexString ($identitySha.ComputeHash($identityStream))).ToLowerInvariant() }
            finally { $identityStream.Dispose(); $identitySha.Dispose() }
            if ($identityHash -ne $identityFixture.sha256) { throw 'Source-frame fixture bytes differ inside APK.' }
        }
        $alphaFixtures = Get-Content (Join-Path $workspace 'tests\fixtures\c04_alpha.json') -Raw | ConvertFrom-Json
        foreach ($asset in @($alphaFixtures.assets | Where-Object { $_.file.EndsWith('.mp4') })) {
            $entry = $apkArchive.GetEntry('assets/' + $asset.file.Replace('app/godot/', ''))
            if (-not $entry -or $entry.Length -ne $asset.bytes) { throw "Missing/wrong size C04 media: $($asset.file)" }
            $stream = $entry.Open()
            $sha = [Security.Cryptography.SHA256]::Create()
            try { $hash = (Convert-HexString ($sha.ComputeHash($stream))).ToLowerInvariant() }
            finally { $stream.Dispose(); $sha.Dispose() }
            if ($hash -ne $asset.sha256) { throw "Wrong hash C04 media: $($asset.file)" }
        }
        # PNG resources are remapped to imported textures; verify the actual imported
        # numeric mask bytes as well as its remap, not just its original source filename.
        $maskSource = Join-Path $projectDirectory 'media\c04_independent_mask.png'
        $maskAsset = $alphaFixtures.assets | Where-Object { $_.file -eq 'app/godot/media/c04_independent_mask.png' } | Select-Object -First 1
        if (-not $maskAsset -or (Get-FileHash -LiteralPath $maskSource -Algorithm SHA256).Hash.ToLowerInvariant() -ne $maskAsset.sha256) { throw 'C04 source mask hash changed.' }
        $maskImport = Get-Content ($maskSource + '.import') -Raw
        if ($maskImport -notmatch 'compress/mode=0' -or $maskImport -notmatch 'mipmaps/generate=false' -or $maskImport -notmatch 'process/premult_alpha=false') { throw 'Numeric C04 mask import must be lossless with no mipmaps/premultiply.' }
        $maskMatch = [regex]::Match($maskImport, '(?m)^path="res://([^"]+)"')
        if (-not $maskMatch.Success) { throw 'C04 mask import path missing.' }
        $maskImportedRelative = $maskMatch.Groups[1].Value
        $maskImported = Join-Path $projectDirectory $maskImportedRelative
        $maskTextureEntry = $apkArchive.GetEntry('assets/' + $maskImportedRelative)
        $maskRemapEntry = $apkArchive.GetEntry('assets/media/c04_independent_mask.png.import')
        if (-not $maskTextureEntry -or -not $maskRemapEntry) { throw 'APK lacks imported C04 numeric mask or remap.' }
        $remapReader = [IO.StreamReader]::new($maskRemapEntry.Open())
        try { $packagedRemap = $remapReader.ReadToEnd() }
        finally { $remapReader.Dispose() }
        if (-not $packagedRemap.Contains('path="res://' + $maskImportedRelative + '"')) { throw 'APK numeric mask remap points to the wrong texture.' }
        $stream = $maskTextureEntry.Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $maskImportedHash = (Convert-HexString ($sha.ComputeHash($stream))).ToLowerInvariant() }
        finally { $stream.Dispose(); $sha.Dispose() }
        if ($maskImportedHash -ne (Get-FileHash -LiteralPath $maskImported -Algorithm SHA256).Hash.ToLowerInvariant()) { throw 'APK imported C04 mask bytes changed.' }
    } else {
        if ($apkArchive.Entries | Where-Object { $_.FullName -like 'assets/media/*' -or $_.FullName -like 'assets/rvm/reference/*' -or $_.FullName -match '(?i)c04_.*\.(ctex|import)$' }) {
            throw 'Normal player APK contains diagnostic media or numerical oracles.'
        }
    }
    $rvmBundlePath = Join-Path $workspace 'android\player-plugin\src\main\assets\rvm\bundle_manifest.json'
    $rvmBundle = Get-Content $rvmBundlePath -Raw | ConvertFrom-Json
    $packagedRvmAssets = @($rvmBundle.assets | Where-Object { $IncludeDiagnostics -or $_.path -eq 'rvm/RVM_GPL-3.0.txt' })
    foreach ($asset in $packagedRvmAssets) {
        $entry = $apkArchive.GetEntry('assets/' + $asset.path)
        if (-not $entry -or $entry.Length -ne $asset.bytes) { throw "Missing or wrong size RVM asset: $($asset.path)" }
        $stream = $entry.Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = (Convert-HexString ($sha.ComputeHash($stream))).ToLowerInvariant() }
        finally { $stream.Dispose(); $sha.Dispose() }
        if ($hash -ne $asset.sha256) { throw "Wrong hash for packaged RVM asset: $($asset.path)" }
    }
    if (-not $IncludeDiagnostics -and ($apkArchive.Entries | Where-Object { $_.FullName -match '^assets/rvm/.*\.(bin|param)$' -or $_.FullName -eq 'assets/rvm-mnn/rvm_quality.mnn' })) {
        throw 'Normal player APK contains unused diagnostic/quality models.'
    }
    $mnnManifest = Get-Content (Join-Path $projectDirectory '..\..\android\player-plugin\src\main\assets\rvm-mnn\manifest.json') -Raw | ConvertFrom-Json
    $compatibleDepthManifest = Get-Content (Join-Path $workspace 'models/manifest/zipdepth_video_compat.json') -Raw | ConvertFrom-Json
    $photoDepthManifest = Get-Content (Join-Path $workspace 'android\player-plugin\src\main\assets\depth-mnn\photo_manifest.json') -Raw | ConvertFrom-Json
    if ($photoDepthManifest.width -ne 518 -or $photoDepthManifest.height -ne 518 -or $photoDepthManifest.usage -ne 'photo') { throw 'Photo depth model profile differs.' }
    $requiredModels = @(@('rvm-mnn/rvm.mnn', $mnnManifest.mnn_sha256), @('depth-mnn/photo_depth.mnn', $photoDepthManifest.mnn_sha256))
    $requiredModels += ,@('depth-mnn/depth_compat.mnn', $compatibleDepthManifest.mnn_sha256)
    # The 512x288 video graph was packaged for comparison only and no session used it: it stays out (2026-12-08).
    if ($apkArchive.Entries | Where-Object { $_.FullName -in @('assets/depth-mnn/depth.mnn', 'assets/depth-mnn/manifest.json') }) {
        throw 'APK contains the retired 512x288 video depth model.'
    }
    # Video and web 2D to 3D on CPU threads (XR2 Gen 1 headsets by default, any headset by choice): 320x192 ZipDepth.
    $cpuDepthManifest = Get-Content (Join-Path $workspace 'models/manifest/zipdepth_video_cpu.json') -Raw | ConvertFrom-Json
    if ($cpuDepthManifest.width -ne 320 -or $cpuDepthManifest.height -ne 192 -or $cpuDepthManifest.usage -ne 'video' -or $cpuDepthManifest.mnn_file -ne 'depth_cpu.mnn') { throw 'CPU video depth model profile differs.' }
    $requiredModels += ,@('depth-mnn/depth_cpu.mnn', $cpuDepthManifest.mnn_sha256)
    # The project's own video depth model, the default since 2026-12-29; ZipDepth above stays as the other choice. With a memory
    # of the frames before for videos and pages (2027-01-01), without one for single pictures and where that graph does not run.
    foreach ($ownDepth in @('thru3d_memory', 'thru3d_memory_cpu', 'thru3d_depth', 'thru3d_depth_cpu')) {
        $ownDepthManifest = Get-Content (Join-Path $workspace "models/manifest/$ownDepth.json") -Raw | ConvertFrom-Json
        if ($ownDepthManifest.usage -ne 'video' -or $ownDepthManifest.mnn_file -ne "$ownDepth.mnn") { throw "Thru3D depth model profile differs: $ownDepth" }
        $requiredModels += ,@("depth-mnn/$ownDepth.mnn", $ownDepthManifest.mnn_sha256)
    }
    # Headsets without OpenCL (Quest 2) convert photos with the fast model only: the Vulkan DA2 graph stays out (2026-12-05).
    if ($apkArchive.Entries | Where-Object { $_.FullName -in @('assets/depth-mnn/photo_depth_vulkan.mnn', 'assets/depth-mnn/photo_vulkan_manifest.json') }) {
        throw 'APK contains the retired Vulkan photo depth model.'
    }
    # The fast first map of a photo (progressive and fast 3D conversion): 512x512 ZipDepth, OpenCL and Vulkan.
    $photoFastManifest = Get-Content (Join-Path $workspace 'models/manifest/zipdepth_photo.json') -Raw | ConvertFrom-Json
    if ($photoFastManifest.width -ne 512 -or $photoFastManifest.height -ne 512 -or $photoFastManifest.usage -ne 'photo' -or $photoFastManifest.mnn_file -ne 'photo_fast.mnn') { throw 'Fast photo depth model profile differs.' }
    $requiredModels += ,@('depth-mnn/photo_fast.mnn', $photoFastManifest.mnn_sha256)
    # 360 panorama 3D: DA360 Small, 8-bit weights, the whole 2:1 picture at 1036x518. Downloads, one graph for
    # OpenCL headsets and one for Vulkan ones (Quest 2: 2D attention and spelt-out LayerNorm keep it on the GPU).
    $panoramaManifest = Get-Content (Join-Path $workspace 'models/manifest/da360_panorama.json') -Raw | ConvertFrom-Json
    if ($panoramaManifest.width -ne 1036 -or $panoramaManifest.height -ne 518 -or $panoramaManifest.usage -ne 'panorama' -or $panoramaManifest.mnn_file -ne 'pano_depth.mnn') { throw 'Panorama depth model profile differs.' }
    $panoramaVulkanManifest = Get-Content (Join-Path $workspace 'models/manifest/da360_panorama_vulkan.json') -Raw | ConvertFrom-Json
    if ($panoramaVulkanManifest.width -ne 1036 -or $panoramaVulkanManifest.height -ne 518 -or $panoramaVulkanManifest.usage -ne 'panorama_vulkan' -or $panoramaVulkanManifest.mnn_file -ne 'pano_depth_vulkan.mnn') { throw 'Vulkan panorama depth model profile differs.' }
    $panoramaDownloads = Get-Content (Join-Path $workspace 'app/godot/i18n/panorama_models.json') -Raw | ConvertFrom-Json
    if ($panoramaDownloads.opencl.sha256 -ne $panoramaManifest.mnn_sha256 -or $panoramaDownloads.vulkan.sha256 -ne $panoramaVulkanManifest.mnn_sha256 -or -not $apkArchive.GetEntry('assets/panorama_models.json')) { throw 'Panorama depth downloads differ from their manifests.' }
    if ($apkArchive.Entries.FullName -match '(^|/)pano[_-]depth[^/]*\.mnn$') { throw 'The panorama depth model is a download and must stay outside the package.' }
    # The single-frame matting net of the "Matting model" setting, in every build.
    $matteLiteManifest = Get-Content (Join-Path $workspace 'models/manifest/matte_lite.json') -Raw | ConvertFrom-Json
    $requiredModels += ,@($matteLiteManifest.asset, $matteLiteManifest.mnn_sha256)
    $requiredModels += ,@($matteLiteManifest.width256.asset, $matteLiteManifest.width256.mnn_sha256)
    if ($IncludeDiagnostics) { $requiredModels += ,@('rvm-mnn/rvm_quality.mnn', $mnnManifest.quality_mnn_sha256) }
    if ($RvmDistillCandidate) {
        $requiredModels += ,@('rvm-mnn/rvm_candidate.mnn', $rvmCandidateHash)
    } elseif ($apkArchive.GetEntry('assets/rvm-mnn/rvm_candidate.mnn')) {
        throw 'Unexpected RVM candidate in a regular player APK.'
    }
    foreach ($model in $requiredModels) {
        $entry = $apkArchive.GetEntry('assets/' + $model[0])
        if (-not $entry) { throw "APK is missing playback model $($model[0])" }
        $modelStream = $entry.Open()
        $modelSha = [Security.Cryptography.SHA256]::Create()
        try { $modelHash = (Convert-HexString ($modelSha.ComputeHash($modelStream))).ToLowerInvariant() }
        finally { $modelStream.Dispose(); $modelSha.Dispose() }
        if ($modelHash -ne $model[1]) { throw "APK playback model hash differs: $($model[0])" }
    }
    $nativeEntry = $apkArchive.GetEntry('lib/arm64-v8a/libquest_rvm.so')
    if (-not $nativeEntry) { throw 'APK is missing the RVM JNI library.' }
    $nativeEvidenceDirectory = Join-Path $artifactDirectory 'native'
    New-Item -ItemType Directory -Path $nativeEvidenceDirectory -Force | Out-Null
    & "$PSScriptRoot\Assert-NarrationPackaged.ps1" -ArchivePath $apkPath
    & "$PSScriptRoot\Assert-ComicJapanesePackaged.ps1" -ArchivePath $apkPath
    & "$PSScriptRoot\Assert-ListeningPackaged.ps1" -ArchivePath $apkPath
    & "$PSScriptRoot\Assert-WebVideoPackaged.ps1" -ArchivePath $apkPath
    & (Join-Path $workspace '.venv/Scripts/python.exe') (Join-Path $PSScriptRoot 'Build-ChineseLexicon.py') --check --archive $apkPath
    if ($LASTEXITCODE -ne 0) { throw 'Packaged Chinese keyboard lexicon or notices differ.' }
    # Every build ships the private beach; the gate fails a package without it.
    & "$PSScriptRoot\Assert-CinemaPackaged.ps1" -ArchivePath $apkPath
    & "$PSScriptRoot\Assert-PrivateBeachPackaged.ps1" -ArchivePath $apkPath
    # What the size is made of, and a warning when it nears what the Meta store accepts.
    & (Join-Path $workspace '.venv/Scripts/python.exe') -B (Join-Path $PSScriptRoot 'report_apk_size.py') $apkPath
    $rvmLibrary = Join-Path $nativeEvidenceDirectory 'libquest_rvm.so'
    [IO.Compression.ZipFileExtensions]::ExtractToFile($nativeEntry, $rvmLibrary, $true)
} finally { $apkArchive.Dispose() }
& "$env:ANDROID_NDK_HOME\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-readelf.exe" -h -d -l $rvmLibrary 2>&1 | Out-File (Join-Path $logDirectory 'rvm-elf.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'RVM ELF inspection failed.' }
$elfText = Get-Content (Join-Path $logDirectory 'rvm-elf.log') -Raw
if ($elfText -notmatch 'Machine:\s+AArch64') { throw 'RVM JNI is not AArch64.' }
$loadSegments = @($elfText -split "`n" | Where-Object { $_ -match '^\s*LOAD\s' })
if ($loadSegments.Count -eq 0 -or @($loadSegments | Where-Object { $_ -notmatch '0x4000\s*$' }).Count -gt 0) { throw 'RVM ELF LOAD segment is not 16 KB aligned.' }
& "$env:ANDROID_NDK_HOME\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-nm.exe" -D $rvmLibrary 2>&1 | Out-File (Join-Path $logDirectory 'rvm-symbols.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'RVM JNI symbol inspection failed.' }
$symbols = Get-Content (Join-Path $logDirectory 'rvm-symbols.log') -Raw
foreach ($symbol in @('Java_org_vrpassthroughplayer_plugin_RvmNative_runBenchmark','Java_org_vrpassthroughplayer_plugin_RvmNative_setGeneration',
    'Java_org_vrpassthroughplayer_plugin_RvmNative_runtimeCapabilities','Java_org_vrpassthroughplayer_plugin_RvmNative_prepareRuntime',
    'Java_org_vrpassthroughplayer_plugin_RvmNative_processRuntime','Java_org_vrpassthroughplayer_plugin_RvmNative_resetRuntime',
    'Java_org_vrpassthroughplayer_plugin_RvmNative_closeRuntime',
    'Java_org_vrpassthroughplayer_plugin_DepthNative_createPhoto','Java_org_vrpassthroughplayer_plugin_DepthNative_processPhoto')) {
    if (-not $symbols.Contains($symbol)) { throw "Missing native JNI symbol: $symbol" }
}
& "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex packages --defined-only $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'apk-dex-packages.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK DEX inspection failed.' }
$dexReport = Get-Content (Join-Path $logDirectory 'apk-dex-packages.log') -Raw
foreach ($externalClass in @('ExternalPlaybackActivity','ExternalPlaybackStreams','ExternalPlaybackPending')) {
    if ($dexReport -notmatch ('(?m)\sorg\.vrpassthroughplayer\.plugin\.' + $externalClass + '\r?$')) {
        throw "APK is missing production external playback code: $externalClass"
    }
}
if ($dexReport -notmatch '(?m)\scom\.godot\.game\.GodotLaunchIntentGuard\r?$') {
    throw 'APK is missing the persistent Godot launch guard.'
}
foreach ($launchEntry in @('onCreate(Landroid/os/Bundle;)V','onNewIntent(Landroid/content/Intent;)V')) {
    $launchEntryLog = Join-Path $logDirectory ($launchEntry.Split('(')[0] + '-launch-guard-dex.log')
    & "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class com.godot.game.GodotApp --method $launchEntry $apkPath 2>&1 | Out-File $launchEntryLog -Encoding utf8
    if ($LASTEXITCODE -ne 0) { throw 'APK host launch entry inspection failed.' }
    $launchEntryCode = Get-Content $launchEntryLog -Raw
    $guardCall = $launchEntryCode.IndexOf('GodotLaunchIntentGuard;->sanitize(')
    $parentCall = $launchEntryCode.IndexOf('GodotActivity;->' + $launchEntry.Split('(')[0] + '(')
    if ($guardCall -lt 0 -or $parentCall -lt 0 -or $guardCall -ge $parentCall) {
        throw 'APK host does not filter launch controls before GodotActivity.'
    }
}
if ($dexReport -notmatch '(?m)\scom\.atilika\.kuromoji\.ipadic\.Tokenizer\r?$') { throw 'APK is missing the Japanese reading tokenizer.' }
if ($dexReport -notmatch '(?m)\scom\.ibm\.icu\.text\.CharsetDetector\r?$') { throw 'APK is missing the subtitle charset detector.' }
if ($dexReport -match 'org\.codelibs\.jcifs\.smb1?\.(http|https)(\.|\s|$)') {
    throw 'APK contains unused jcifs HTTP NTLM/TLS adapters; check the filtered SMB dependency.'
}
foreach ($smbClass in @('org.codelibs.jcifs.smb.impl.SmbFile','org.codelibs.jcifs.smb.impl.SmbRandomAccessFile','org.codelibs.jcifs.smb.impl.NtlmPasswordAuthenticator')) {
    if ($dexReport -notmatch ('(?m)\s' + [regex]::Escape($smbClass) + '\r?$')) { throw "APK is missing required SMB class: $smbClass" }
}
foreach ($expectedClass in @('androidx.media3.exoplayer.ExoPlayer','okhttp3.OkHttpClient','okhttp3.Call','okio.BufferedSource','org.vrpassthroughplayer.plugin.CancellableMediaConnection','org.vrpassthroughplayer.plugin.LocalVideoBridge','org.vrpassthroughplayer.plugin.LocalVideoPicker','org.vrpassthroughplayer.plugin.MediaSessionGate','org.vrpassthroughplayer.plugin.RvmNative','org.vrpassthroughplayer.plugin.RvmBenchmarkRunner','org.vrpassthroughplayer.plugin.RvmRuntime','org.vrpassthroughplayer.plugin.RvmProfiles','org.vrpassthroughplayer.plugin.FramePairGate','org.vrpassthroughplayer.plugin.RvmVideoProbe')) {
    if ($dexReport -notmatch ('(?m)\s' + [regex]::Escape($expectedClass) + '\r?$')) { throw "APK is missing required media class: $expectedClass" }
}
& "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class org.vrpassthroughplayer.plugin.QuestPlayerPlugin --method 'restart_video_at(III)I' $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'c05-plugin-method.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK seek method inspection failed.' }
$seekMethod = Get-Content (Join-Path $logDirectory 'c05-plugin-method.log') -Raw
if (-not $seekMethod.Contains('.method public final restart_video_at(III)I') -or -not $seekMethod.Contains('.annotation runtime Lorg/godotengine/godot/plugin/UsedByGodot;') -or -not $seekMethod.Contains('LocalVideoBridge;->restart(III)I')) { throw 'APK seek method/signature/runtime Godot binding differs from the contract.' }
& "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class org.vrpassthroughplayer.plugin.QuestPlayerPlugin --method 'request_rvm_profile_benchmark(ZLjava/lang/String;)I' $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'r01-plugin-method.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK profile benchmark method inspection failed.' }
$profileMethod = Get-Content (Join-Path $logDirectory 'r01-plugin-method.log') -Raw
if (-not $profileMethod.Contains('.method public final request_rvm_profile_benchmark(ZLjava/lang/String;)I') -or -not $profileMethod.Contains('.annotation runtime Lorg/godotengine/godot/plugin/UsedByGodot;')) { throw 'APK profile method/Godot annotation differs.' }
& "$workspace\tools\Verify-RenderBridge.ps1" -ToolRoot $ToolRoot -ApkPath $apkPath
& "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class org.vrpassthroughplayer.plugin.QuestPlayerPlugin --method 'set_mpv_audio(IIDZ)Z' $apkPath 2>&1 | Out-File (Join-Path $logDirectory 'mpv-audio-plugin-method.log') -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK MPV audio method inspection failed.' }
$audioMethod = Get-Content (Join-Path $logDirectory 'mpv-audio-plugin-method.log') -Raw
if (-not $audioMethod.Contains('.method public final set_mpv_audio(IIDZ)Z') -or -not $audioMethod.Contains('.annotation runtime Lorg/godotengine/godot/plugin/UsedByGodot;') -or -not $audioMethod.Contains('MpvVideoBridge;->setAudio(IIDZ)Z')) { throw 'APK MPV audio method/Godot annotation differs.' }
& "$workspace\tools\Verify-MpvCandidate.ps1" -ToolRoot $ToolRoot -Candidate $MpvCandidate -ApkPath $apkPath
foreach ($binding in @(@('set_mpv_subtitle(II)Z', 'setSubtitle(II)Z'), @('get_mpv_subtitles(IJ)Ljava/lang/String;', 'subtitles(IJ)Ljava/lang/String;'), @('get_mpv_subtitle_bitmap(IJ)[B', 'subtitleBitmap(IJ)[B'), @('set_mpv_narration(ILjava/lang/String;)Z', 'setNarration(ILjava/lang/String;)Z'),
    @('get_mpv_subtitle_bitmap_tinted(IJI)[B', 'subtitleBitmap(IJIF)[B'),
    @('get_mpv_subtitle_bitmap_styled(IJIF)[B', 'subtitleBitmap(IJIF)[B'),
    @('set_mpv_secondary_subtitle(IID)Z', 'setSecondarySubtitle(IID)Z'),
    @('mpv_voice_clone_request(ILjava/lang/String;)Z', 'voiceCloneRequest(ILjava/lang/String;)Z'), @('mpv_voice_clone_status(I)Ljava/lang/String;', 'voiceCloneStatus(I)Ljava/lang/String;'),
    @('narration_voice_manager_request(Ljava/lang/String;)Z', 'voiceManagerRequest(Ljava/lang/String;)Z'), @('narration_voice_manager_status()Ljava/lang/String;', 'voiceManagerStatus()Ljava/lang/String;'))) {
    $methodName = $binding[0].Split('(')[0]
    $methodLog = Join-Path $logDirectory ($methodName + '-dex.log')
    & "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class org.vrpassthroughplayer.plugin.QuestPlayerPlugin --method $binding[0] $apkPath 2>&1 | Out-File $methodLog -Encoding utf8
    if ($LASTEXITCODE -ne 0) { throw "APK subtitle method inspection failed: $methodName" }
    $methodText = Get-Content $methodLog -Raw
    if (-not $methodText.Contains('.method public final ' + $binding[0]) -or -not $methodText.Contains('.annotation runtime Lorg/godotengine/godot/plugin/UsedByGodot;') -or -not $methodText.Contains('MpvVideoBridge;->' + $binding[1])) { throw "APK subtitle binding differs: $methodName" }
}
foreach ($binding in @(@('request_local_video_access(Ljava/lang/String;)I', 'request(ILjava/lang/String;)Z'), @('cancel_local_video_access(I)V', 'cancel(I)V'))) {
    $name = $binding[0].Split('(')[0]
    $path = Join-Path $logDirectory ($name + '-dex.log')
    & "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class org.vrpassthroughplayer.plugin.QuestPlayerPlugin --method $binding[0] $apkPath 2>&1 | Out-File $path -Encoding utf8
    if ($LASTEXITCODE -ne 0) { throw "APK local access method inspection failed: $name" }
    $method = Get-Content $path -Raw
    if (-not $method.Contains('.method public final ' + $binding[0]) -or -not $method.Contains('.annotation runtime Lorg/godotengine/godot/plugin/UsedByGodot;') -or -not $method.Contains('LocalVideoAccess;->' + $binding[1])) { throw "APK local access binding differs: $name" }
}
$pickerCancelPath = Join-Path $logDirectory 'cancel_local_video_pick-dex.log'
& "$env:ANDROID_HOME\cmdline-tools\latest\bin\apkanalyzer.bat" dex code --class org.vrpassthroughplayer.plugin.QuestPlayerPlugin --method 'cancel_local_video_pick(I)V' $apkPath 2>&1 | Out-File $pickerCancelPath -Encoding utf8
if ($LASTEXITCODE -ne 0) { throw 'APK picker cancellation method missing.' }
$pickerCancelMethod = Get-Content $pickerCancelPath -Raw
if (-not $pickerCancelMethod.Contains('.method public final cancel_local_video_pick(I)V') -or -not $pickerCancelMethod.Contains('.annotation runtime Lorg/godotengine/godot/plugin/UsedByGodot;') -or -not $pickerCancelMethod.Contains('runOnHostThread')) { throw 'APK picker cancellation Godot/UI binding differs.' }
$narrationBundle = Get-Content (Join-Path $workspace 'third_party/narration/model.json') -Raw | ConvertFrom-Json
$voiceEncoderBundle = Get-Content (Join-Path $workspace 'third_party/narration/clone_model.json') -Raw | ConvertFrom-Json
$voiceVadBundle = Get-Content (Join-Path $workspace 'third_party/narration/vad_model.json') -Raw | ConvertFrom-Json
$buildManifest = [ordered]@{
    subtitle_narration = @{ enabled = $true; model_id = $narrationBundle.id; model_files = @($narrationBundle.files.PSObject.Properties).Count; model_bytes = ($narrationBundle.files.PSObject.Properties.Value.bytes | Measure-Object -Sum).Sum; bundled = $false }
    voice_reference_encoder = @{ enabled = $true; model_id = $voiceEncoderBundle.id; model_files = @($voiceEncoderBundle.files.PSObject.Properties).Count; model_bytes = ($voiceEncoderBundle.files.PSObject.Properties.Value.bytes | Measure-Object -Sum).Sum; process = ':voice_clone'; bundled = $false }
    voice_activity_detector = @{ enabled = $true; model_id = $voiceVadBundle.id; model_files = @($voiceVadBundle.files.PSObject.Properties).Count; model_bytes = ($voiceVadBundle.files.PSObject.Properties.Value.bytes | Measure-Object -Sum).Sum; bundled = $true }
    schema_version = 1
    built_utc = [DateTime]::UtcNow.ToString('o')
    application_id = $applicationId
    application_name = $applicationName
    distribution_channel = $distributionChannel
    native_library_compression = if ($UncompressedNativeLibraries) { 'stored' } else { 'deflate' }
    native_library_install_extraction = $true
    android_version_code = $expectedVersionCode
    source_android_version_code = $sourceVersionCode
    web_browser_entry_enabled = $true
    featured_sites_region = if ($PicoChinaStore) { "CN" } else { "all" }
    xr_vendor = $XrVendor
    hand_tracking = 'OpenXR runtime aim/select preferred; joint pinch fallback; physical validation pending'
    app_version = $appVersion
    android_min_sdk = $androidSdk.minSdkVersion
    android_target_sdk = $androidSdk.targetSdkVersion
    build_type = $BuildType
    stage = 'MP04_MPV_shared_RVM_player_integration_development'
    engine = $engineVersion
    engine_java_compatibility = if ($XrVendor -eq 'Pico') { 'PICO ranchu-only EGL config fallback; stock native engine' } else { 'stock' }
    vendors = '5.1.0-stable'
    apk = $apkPath
    apk_sha256 = (Get-FileHash -LiteralPath $apkPath -Algorithm SHA256).Hash.ToLowerInvariant()
    api_aar_sha256 = (Get-FileHash -LiteralPath $godotApi -Algorithm SHA256).Hash.ToLowerInvariant()
    abis = $abis
    build_signature_alignment_checks = 'passed'
    device_execution = 'not_verified'
    passthrough_display = 'not_verified'
    video_implemented = $true
    video_device_validation = 'not_verified'
    media_backend = 'Android libmpv private SourceFrame source; Godot player UI wired; device display/audio validation pending'
    diagnostic_assets_included = $IncludeDiagnostics.IsPresent
    rvm_distill_candidate_sha256 = $rvmCandidateHash
    playback_models = @($requiredModels | ForEach-Object { $_[0] })
    automatic_rvm_profile = '320x320'
    calibration_fixture_sha256 = $fixtureHash
    media_dex_inspection = 'passed'
    subtitle_implemented = $true
    subtitle_scope = 'Text subtitles in independent flat/immersive Godot layers; PGS bitmap overlay on flat video only; MPV playback clock; full ASS styling pending'
    subtitle_dex_inspection = 'passed'
    subtitle_device_validation = 'not_verified'
    file_mode_memory_implemented = $true
    file_mode_memory_schema_version = 1
    file_mode_memory_storage = 'Two checksummed generations; validated newest bank, previous bank retained during replacement'
    file_mode_memory_device_validation = 'not_verified'
    recent_files_implemented = $true
    recent_files_limit = 32
    resume_position_source = 'Current bound verified MPV source PTS; confirmed session/generation; periodic and pause/close checkpoints'
    local_uri_preflight_implemented = $true
    local_uri_preflight_dex_checks = 'passed'
    local_uri_preflight_device_validation = 'not_verified'
    recent_files_android_storage_validation = 'not_verified'
    recent_menu_implemented = $true
    recent_menu_selection = 'Left/right OpenXR aim pose ray hover; corresponding trigger press recomputes hit; pointer paging and close; no thumbstick menu navigation'
    recent_menu_pointer_host_validation = 'not_verified'
    player_menu_implemented = $true
    player_menu_sections = @('Playback', 'Picture', 'Sound', 'Info')
    player_menu_selection = 'Shared OpenXR aim ray geometry; corresponding trigger; no thumbstick selection'
    player_menu_host_validation = 'not_verified'
    player_menu_physical_quest_validation = 'not_verified'
    recent_menu_xr_device_validation = 'not_verified'
    local_picker_provider_work_on_background_worker = $true
    local_picker_selection_timeout_ms = 10000
    local_picker_cancel_dex_check = 'passed'
    local_picker_slow_provider_device_validation = 'not_verified'
    eye_order_control_implemented = $true
    playback_seek_implemented = $true
    playback_seek_backend = 'MPV absolute+exact seek; retained native source and new RVM/display processing generation'
    playback_seek_device_validation = 'not_verified'
    playback_seek_dex_method_annotation = 'passed'
    playback_clock = 'MPV audio/video clock; Godot time-pos observation is not a source-frame timestamp; device sync pending'
    source_pts_verified = $false
    alpha_display_implemented = $true
    alpha_device_validation = 'not_verified'
    alpha_fixture_media_checks = if ($IncludeDiagnostics) { 'passed' } else { 'not_packaged' }
    alpha_mask_imported_sha256 = $maskImportedHash
    video_geometries = @('flat', 'half_equirect_180', 'fisheye_180')
    rvm_benchmark_implemented = $IncludeDiagnostics.IsPresent
    rvm_model_bundled = $true
    rvm_model_param_sha256 = if ($IncludeDiagnostics) { $rvmBundle.param_sha256 } else { $null }
    rvm_model_bin_sha256 = if ($IncludeDiagnostics) { $rvmBundle.bin_sha256 } else { $null }
    rvm_assets = $packagedRvmAssets.Count
    rvm_profiles = @($rvmBundle.profiles | Where-Object { $IncludeDiagnostics -or $_.key -eq '320x320' } | ForEach-Object { $_.key })
    rvm_profile_param_sha256 = @($rvmBundle.profiles | Where-Object { $IncludeDiagnostics } | ForEach-Object { @{ profile = $_.key; sha256 = $_.param_sha256 } })
    rvm_runtime_bridge_implemented = $true
    rvm_runtime_bridge_device_execution = 'not_verified'
    rvm_jni_elf_symbols_checks = 'passed'
    rvm_device_execution = 'not_verified'
    rvm_implemented = $false
    controlled_decode_implemented = $true
    video_rvm_probe_implemented = $true
    video_rvm_probe_device_execution = 'not_verified_for_this_build'
    video_rvm_alpha_gpu_upload = $true
    video_rvm_alpha_gpu_device_execution = 'not_verified_for_this_build'
    video_rvm_pair_presented = $false
    playback_target_backend = 'libmpv_android; migration in progress'
    mpv_debug_candidate = $MpvCandidate
    mpv_core_revision = '0b7ed670f7c353dd3dd4f8ae0fc788a181a15aa6'
    mpv_source_frame_extension = ($MpvCandidate -eq 'SourceFrame')
    mpv_core_device_execution = 'not_verified_for_this_build'
    mpv_gpu_device_execution = 'not_verified_for_this_build'
    mpv_gpu_rvm_integrated = $false
    mpv_gpu_rvm_integration_code_present = $true
    mpv_godot_display_device_verified = $false
    mpv_audio_device_verified = $false
    controlled_decode_device_execution = 'not_verified_for_this_build'
    controlled_decode_audio = 'Historical video-only probe; production main playback uses MPV'
    controlled_color_slots = 3
    controlled_frame_source = 'MediaCodec output BufferInfo PTS + one released Surface buffer + exact timestamp comparison'
    render_bridge_jni_elf_dex_checks = 'passed'
}
if ($BuildType -eq 'Release') {
    $platformName = switch ($XrVendor) { 'Pico' { 'PICO' } 'OpenXR' { 'OpenXR' } default { 'QUEST' } }
    if ($appVersion -notmatch '^[0-9A-Za-z][0-9A-Za-z._-]*$') { throw 'Unsafe release version path.' }
    if (-not $ReleaseDate) { $releaseStamp = Get-Date -Format 'yyyyMMdd' }
    $releaseDirectory = Join-Path $workspace ("releases/$appVersion/$releaseStamp/" + $buildManifest.apk_sha256.Substring(0,12))
    New-Item -ItemType Directory -Path $releaseDirectory -Force | Out-Null
    if ($PicoChinaStore) { $platformName = 'PICO-CN-STORE' }
    if ($QuestStore) { $platformName = 'QUEST-META-STORE' }
    $codeSuffix = if ($XrVendor -eq 'Pico') { "-vc$expectedVersionCode" } else { '' }
    $compressionSuffix = if ($UncompressedNativeLibraries) { '-NO-NATIVE-COMPRESSION' } else { '' }
    $releaseApk = Join-Path $releaseDirectory "Thru3D-$platformName-$appVersion$codeSuffix$compressionSuffix-release-$releaseStamp.apk"
    if ($DouyinPlaybackLog) {
        $releaseApk = Join-Path $releaseDirectory $ApkName
        $buildManifest['douyin_playback_log'] = $true
    }
    if (Test-Path -LiteralPath $releaseApk) {
        if ((Get-FileHash -LiteralPath $releaseApk).Hash.ToLowerInvariant() -ne $buildManifest.apk_sha256) { throw 'Permanent release archive already contains different bytes.' }
    } else { Copy-Item -LiteralPath $apkPath -Destination $releaseApk }
    if ((Get-FileHash -LiteralPath $releaseApk).Hash.ToLowerInvariant() -ne $buildManifest.apk_sha256) { throw 'Permanent release archive copy differs.' }
    $buildManifest['release_archive'] = $releaseApk
    $buildManifest | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $releaseDirectory 'build.json') -Encoding utf8
    Write-Output "Archived release: $releaseApk"
}
$buildManifest | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $artifactDirectory 'build_manifest.json') -Encoding utf8
$buildManifest | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $artifactDirectory ($ApkName.Replace('.apk', '.build.json'))) -Encoding utf8
# Old unpacked copies of our own plugins pile up by about 1 GB per change. Never a reason to fail a build.
$transformCleanup = Join-Path $PSScriptRoot 'Clear-PluginTransforms.ps1'
if (Test-Path -LiteralPath $transformCleanup) {
    try { & $transformCleanup -Workspace $workspace -ToolRoot $ToolRoot } catch { Write-Warning "Old plugin copies were not removed: $($_.Exception.Message)" }
}
Write-Output "Built: $apkPath"
Write-Output "SHA256: $($buildManifest.apk_sha256)"
} finally {
    if ($DouyinPlaybackLog) {
        Remove-Item Env:THRU3D_PROBE_MAVEN,Env:THRU3D_PROBE_COORDINATE -ErrorAction SilentlyContinue
    }
    Remove-Item Env:THRU3D_PICO_WINDOW_MAVEN -ErrorAction SilentlyContinue
    if ($null -ne $originalAndroidBuildScript) {
        if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($androidBuildScript)) -eq [Convert]::ToBase64String($uncompressedAndroidBuildScript)) {
            [IO.File]::WriteAllBytes($androidBuildScript, $originalAndroidBuildScript)
        } else { Write-Warning 'Android build script changed concurrently; preserving edits.' }
    }
    foreach ($key in $originalSigningEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($key, $originalSigningEnvironment[$key], 'Process')
    }
    if ($null -ne $originalExportPresets) { [IO.File]::WriteAllBytes($exportPresetsPath, $originalExportPresets) }
    if ($null -ne $originalProjectConfig -and $null -ne $channelProjectConfig) {
        $currentProject = [Convert]::ToBase64String([IO.File]::ReadAllBytes($projectConfigPath))
        if ($currentProject -eq [Convert]::ToBase64String($channelProjectConfig)) { [IO.File]::WriteAllBytes($projectConfigPath, $originalProjectConfig) }
        else { Write-Warning 'Project changed during build; preserving concurrent edits instead of restoring it.' }
    }
    # The export-only GDExtension declaration never stays in the project.
    $layerExtensionFile = Join-Path $workspace 'app\godot\addons\quest_player\layer_extensions.gdextension'
    # Its .uid stays (git-ignored): deleting it makes the next import warn about the cached UID.
    if (Test-Path -LiteralPath $layerExtensionFile) { [IO.File]::Delete($layerExtensionFile) }
    $extensionList = Join-Path $workspace 'app\godot\.godot\extension_list.cfg'
    if (Test-Path -LiteralPath $extensionList) {
        $remaining = @(Get-Content -LiteralPath $extensionList | Where-Object { $_ -notmatch 'layer_extensions\.gdextension' })
        [IO.File]::WriteAllLines($extensionList, [string[]]$remaining)
    }
    if ($buildLockHeld) { $buildMutex.ReleaseMutex() }
    $buildMutex.Dispose()
}

