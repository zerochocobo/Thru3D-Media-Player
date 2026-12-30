param([string]$ToolRoot = $(if ($env:THRU3D_TOOL_ROOT) { $env:THRU3D_TOOL_ROOT } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.cache\thru3d-toolchain' }), [switch]$Force)
$ErrorActionPreference = 'Stop'
# All callers, including Test-CloudCore and other chat builds, share one output.
$coreBuildMutex = [Threading.Mutex]::new($false, 'Local\VRPassthroughPlayer-OpenList')
$coreBuildLockHeld = $false
$pendingOutput = $null
try {
    try { $coreBuildLockHeld = $coreBuildMutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $coreBuildLockHeld = $true }
    if (!$coreBuildLockHeld) {
        Write-Output 'Waiting for the active OpenList binding to finish...'
        try { $coreBuildLockHeld = $coreBuildMutex.WaitOne() }
        catch [Threading.AbandonedMutexException] { $coreBuildLockHeld = $true }
    }
$workspace = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$cache = Join-Path $workspace '.cache\openlist'
$revision = '2bdf16d5967d0a403f67d809efd5a418b8f5bd30' # OpenList v4.2.6
$mobileVersion = 'v0.0.0-20260908204917-8b95e45f8d3e'
$source = Join-Path $cache "OpenList-$revision"
$output = Join-Path $workspace 'app\godot\addons\quest_player\bin\cloudcore.aar'
# Cache identities must not depend on the caller's culture or PowerShell sort rules.
function Sort-BindingInputs([IO.FileInfo[]]$Files) {
    $comparison = [Collections.Generic.Comparer[IO.FileInfo]]::Create(
        [Comparison[IO.FileInfo]] { param($left, $right) [StringComparer]::Ordinal.Compare($left.FullName, $right.FullName) })
    [Array]::Sort($Files, $comparison)
    $Files
}
$adapters = @(Sort-BindingInputs @(Get-ChildItem (Join-Path $workspace 'cloud\openlist') -File -Filter '*.go' | Where-Object { $_.Name -notlike '*_test.go' }))
$adapterHashes = ($adapters | ForEach-Object { "$($_.Name):$((Get-FileHash $_.FullName -Algorithm SHA256).Hash)" }) -join '/'
$searchAdapters = @(Sort-BindingInputs @(Get-ChildItem (Join-Path $workspace 'cloud\openlist\search') -File -Filter '*.go' -Recurse | Where-Object { $_.Name -notlike '*_test.go' }))
$adapterHashes += '/' + (($searchAdapters | ForEach-Object { "$($_.Directory.Name)/$($_.Name):$((Get-FileHash $_.FullName -Algorithm SHA256).Hash)" }) -join '/')
$zipCompatibility = Join-Path $PSScriptRoot 'Set-OpenListZipCompatibility.ps1'
$adapterHashes += '/zip-compatibility:' + (Get-FileHash -LiteralPath $zipCompatibility -Algorithm SHA256).Hash
$requestPatch = Join-Path $PSScriptRoot 'openlist-request-context.patch'
$copyPatch = Join-Path $PSScriptRoot 'openlist-copy.patch'
$partsPatch = Join-Path $PSScriptRoot 'openlist-first-parts.patch'
$adapterHashes += '/copy:' + (Get-FileHash -LiteralPath $copyPatch -Algorithm SHA256).Hash
$adapterHashes += '/first-parts:' + (Get-FileHash -LiteralPath $partsPatch -Algorithm SHA256).Hash
$adapterHashes += '/request-context:' + (Get-FileHash -LiteralPath $requestPatch -Algorithm SHA256).Hash
$fingerprint = "$revision/$mobileVersion/$adapterHashes/$((Get-FileHash $PSCommandPath -Algorithm SHA256).Hash)"
$stamp = Join-Path $cache 'build.stamp'
if (!$Force -and (Test-Path $output) -and (Test-Path $stamp) -and (Get-Content $stamp -Raw).Trim() -eq $fingerprint) { return }
New-Item -ItemType Directory -Force $cache, (Split-Path $output) | Out-Null
function Fetch-Verified([string]$Url, [string]$Path, [string]$Sha) {
    if (!(Test-Path $Path)) { Invoke-WebRequest $Url -OutFile $Path }
    if ((Get-FileHash $Path -Algorithm SHA256).Hash -ne $Sha) { throw "Dependency checksum mismatch: $Path" }
}
Fetch-Verified 'https://go.dev/dl/go1.27.1.windows-amd64.zip' (Join-Path $cache 'go.zip') 'a3911b5e0e1b1053f25ed0675f4c1c6aad1e2bfcf253df2b9be4caabd2edd95d'
if (!(Test-Path "$cache\go\bin\go.exe")) { Expand-Archive "$cache\go.zip" $cache }
Fetch-Verified "https://codeload.github.com/OpenListTeam/OpenList/zip/$revision" (Join-Path $cache 'openlist.zip') '7276424f72a2a5b78ec754a9559bdee25d4e32610b2d9321f17496e31768bad7'
if (!(Test-Path $source)) { Expand-Archive "$cache\openlist.zip" $cache }
. "$PSScriptRoot\Activate-QuestEnvironment.ps1" -ToolRoot $ToolRoot
$env:PATH = "$cache\go\bin;$cache\gobin;$env:PATH"
$env:GOROOT = "$cache\go"
$env:GOPATH = "$cache\gopath"
$env:GOMODCACHE = "$cache\modules"
$env:GOCACHE = "$cache\go-build"
$env:GOBIN = "$cache\gobin"
$env:GOTOOLCHAIN = 'local'
# Activate-QuestEnvironment sets ANDROID_NDK_HOME for the pinned NDK.
$env:GOFLAGS = '-mod=mod'
New-Item -ItemType Directory -Force "$source\cloudcore", "$source\public\dist" | Out-Null
foreach ($adapter in $adapters) { Copy-Item -LiteralPath $adapter.FullName -Destination "$source\cloudcore\$($adapter.Name)" -Force }
foreach ($adapter in $searchAdapters) {
    $packageRoot = if ($adapter.Directory.Name -eq 'gowebdav') { 'pkg' } else { 'drivers' }
    New-Item -ItemType Directory -Force -Path (Join-Path $source "$packageRoot\$($adapter.Directory.Name)") | Out-Null
    Copy-Item -LiteralPath $adapter.FullName -Destination (Join-Path $source "$packageRoot\$($adapter.Directory.Name)\$($adapter.Name)") -Force
}
# Reapply the small driver changes to pristine files from the verified upstream archive.
# Other overlays (including encryption and ZIP support) touch different files.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $cache 'openlist.zip'))
try {
    foreach ($line in (Get-Content -LiteralPath $requestPatch,$copyPatch,$partsPatch)) {
        if ($line -cmatch '^\+\+\+ b/((?:drivers|internal)/[a-z0-9_]+/[a-z0-9_]+\.go)$') {
            $relative = $Matches[1]
            $entry = $archive.GetEntry("OpenList-$revision/$relative")
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $source $relative), $true)
        }
    }
} finally { $archive.Dispose() }
& git -c "safe.directory=$($workspace.Replace('\','/'))" -C $workspace apply --no-index --whitespace=nowarn "--directory=.cache/openlist/OpenList-$revision" $requestPatch
if ($LASTEXITCODE) { throw 'OpenList request context patch failed.' }
& git -c "safe.directory=$($workspace.Replace('\','/'))" -C $workspace apply --no-index --whitespace=nowarn "--directory=.cache/openlist/OpenList-$revision" $copyPatch
if ($LASTEXITCODE) { throw 'OpenList create-only upload patch failed.' }
& git -c "safe.directory=$($workspace.Replace('\','/'))" -C $workspace apply --no-index --whitespace=nowarn "--directory=.cache/openlist/OpenList-$revision" $partsPatch
if ($LASTEXITCODE) { throw 'OpenList first parts patch failed.' }
$storageModel = Join-Path $source 'internal\model\storage.go'
$modelText = Get-Content $storageModel -Raw
$originalTag = 'json:"addition" gorm:"type:text"'
$encryptedTag = 'json:"addition" gorm:"type:text;serializer:vrpp_secret"'
if (!$modelText.Contains($originalTag) -and !$modelText.Contains($encryptedTag)) { throw 'OpenList credential field changed; review the adapter.' }
[IO.File]::WriteAllText($storageModel, $modelText.Replace($originalTag, $encryptedTag))
# Only JNI management and a stream router are used; upstream's web assets are not packaged.
Set-Content "$source\public\dist\index.html" '<!doctype html><title>VR Player Cloud</title>' -Encoding utf8
Push-Location $source
try {
    & go mod download 'github.com/KirCute/zip@v1.0.1'
    if ($LASTEXITCODE) { throw 'Pinned archive ZIP dependency download failed' }
    & $zipCompatibility -Source $source -Go "$cache\go\bin\go.exe" -ModuleCache "$cache\modules"
    & go install "golang.org/x/mobile/cmd/gomobile@$mobileVersion"
    if ($LASTEXITCODE) { throw 'gomobile installation failed' }
    & go install "golang.org/x/mobile/cmd/gobind@$mobileVersion"
    if ($LASTEXITCODE) { throw 'gobind installation failed' }
    & go mod edit "-require=golang.org/x/mobile@$mobileVersion"
    # File.Replace requires source and destination to be on the same volume. The cache may
    # be a junction to another drive when a managed worktree reuses the dependency runtime.
    $pendingOutput = Join-Path (Split-Path -Parent $output) ('cloudcore-' + [Guid]::NewGuid().ToString('N') + '.aar')
    & gomobile bind -target=android/arm64 -androidapi 29 -javapkg org.vrpassthroughplayer -ldflags '-s -w -extldflags=-Wl,-z,max-page-size=16384' -o $pendingOutput ./cloudcore
    if ($LASTEXITCODE) { throw 'OpenList Android binding failed' }
    # Read every entry before publishing; a failed/partial archive must not be stamped.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($pendingOutput)
    try {
        if (!$archive.GetEntry('jni/arm64-v8a/libgojni.so') -or !$archive.GetEntry('classes.jar')) {
            throw 'OpenList binding is missing its Android library or JNI classes.'
        }
        foreach ($entry in $archive.Entries) {
            $stream = $entry.Open()
            try { $stream.CopyTo([IO.Stream]::Null) } finally { $stream.Dispose() }
        }
    } finally { $archive.Dispose() }
    if (Test-Path -LiteralPath $output) { [IO.File]::Replace($pendingOutput, $output, [NullString]::Value) }
    else { [IO.File]::Move($pendingOutput, $output) }
    $pendingOutput = $null
    Set-Content $stamp $fingerprint -Encoding ascii
} finally { Pop-Location }

} finally {
    if ($pendingOutput -and (Test-Path -LiteralPath $pendingOutput)) {
        $resolvedPending = [IO.Path]::GetFullPath($pendingOutput)
        $resolvedCache = [IO.Path]::GetFullPath($cache).TrimEnd('\') + '\'
        if (!$resolvedPending.StartsWith($resolvedCache, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Refusing to remove an OpenList temporary file outside its cache.'
        }
        Remove-Item -LiteralPath $resolvedPending -Force
    }
    if ($coreBuildLockHeld) { $coreBuildMutex.ReleaseMutex() }
    $coreBuildMutex.Dispose()
}
