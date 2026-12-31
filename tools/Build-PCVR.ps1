[CmdletBinding()]
param(
    [ValidateSet('Preview','Probe','Test','Player')][string]$Mode = 'Player',
    [ValidateSet('gl_compatibility','mobile')][string]$Renderer = 'gl_compatibility',
    [ValidateSet('Debug','Release')][string]$BuildType = 'Debug',
    [ValidateSet('Workspace','Revision')][string]$Source = 'Workspace',
    [string]$Revision = 'HEAD',
    [ValidatePattern('^[a-zA-Z0-9_-]{1,32}$')][string]$ReuseImportsFrom,
    [ValidatePattern('^[a-zA-Z0-9_-]{1,32}$')][string]$RunId = (Get-Date -Format 'yyyyMMdd-HHmmss-fff'),
    [string]$Godot = 'godot_console.exe',
    [string]$TemplateDir = "$env:APPDATA\Godot\export_templates\4.7.2.stable",
    [switch]$StageOnly,
    [switch]$ImportOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# build\p52 can be a link to the fast disk. The Python steps work on real paths and refuse others.
$place = Get-Item -LiteralPath $root -Force
if ($place.LinkType -eq 'Junction') { $root = [string]@($place.Target)[0] }
$stage = Join-Path $root "build\pcvr\$RunId"
$project = Join-Path $stage 'app\godot'
$out = Join-Path $root "build\output\pcvr\$RunId"
$engine = (Get-Command $Godot -CommandType Application | Select-Object -First 1).Source
if ($BuildType -eq 'Release' -and ($Mode -ne 'Player' -or $Source -ne 'Revision')) {
    throw 'Windows internal Release requires -Mode Player -Source Revision'
}
$kind = $BuildType.ToLowerInvariant()
$template = Join-Path $TemplateDir "windows_${kind}_x86_64.exe"
if (-not ($ImportOnly -or $StageOnly) -and -not (Test-Path -LiteralPath $template -PathType Leaf)) {
    throw "Missing Windows $BuildType template: $template"
}
if (Test-Path -LiteralPath $out) { throw "Use a new RunId. Output exists: $out" }
$pcLock = [Threading.Mutex]::new($false, 'Local\Thru3D-PCVR-Build')
$pcHeld = $false
$previous = @{}
try {
    foreach ($key in Get-ChildItem Env: | Where-Object { $_.Name -match '^(THRU3D_SIGNING_PASSWORD$|GODOT_ANDROID_KEYSTORE_)' }) {
        $previous[$key.Name] = $key.Value
        [Environment]::SetEnvironmentVariable($key.Name, $null, 'Process')
    }
    $version = (& $engine --headless --version | Out-String).Trim()
    if ($version -ne '4.7.2.stable.official.ed1daf0bf') {throw "Unexpected Godot: $version"}
    try { $pcHeld = $pcLock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $pcHeld = $true }
    if (-not $pcHeld) {throw 'PCVR build in progress'}
    if ($Mode -in @('Player','Test')) {
        & python -B "$PSScriptRoot\pcvr\decoder.py"
        if ($LASTEXITCODE -ne 0) {throw 'PCVR decoder failed'}
    }
    $arguments = @('-B', "$PSScriptRoot\pcvr\stage.py", $RunId, $Mode, $Renderer)
    $arguments += @('--build', $BuildType)
    if ($ReuseImportsFrom) { $arguments += @('--imports', $ReuseImportsFrom) }
    if ($Source -eq 'Revision') {
        & python @arguments --revision $Revision
    } else {
        $lock = [Threading.Mutex]::new($false, 'Local\VRPassthroughPlayer-Build')
        $held = $false
        try {
            try { $held = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
            if (-not $held) {throw 'Android build active. Retry later or use a clean Revision build.'}
            & python @arguments
        } finally {
            if ($held) { $lock.ReleaseMutex() }
            $lock.Dispose()
        }
    }
    if ($LASTEXITCODE -ne 0) {throw 'PCVR staging failed'}
    if ($StageOnly) { return }
    foreach ($name in @('APPDATA','LOCALAPPDATA')) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
    $env:APPDATA = Join-Path $stage 'settings'
    $env:LOCALAPPDATA = Join-Path $stage 'local'
    New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA,$out | Out-Null
    function Invoke-PCVREditor([string]$Step, [string[]]$Options) {
        $logFile = Join-Path $out "$Step.log"
        $ErrorActionPreference = 'Continue'
        & $engine --headless --xr-mode off --path $project @Options 2>&1 | Out-File -FilePath $logFile -Encoding utf8
        $code = $LASTEXITCODE
        $problems = @(Select-String -Path $logFile -Pattern '^(SCRIPT ERROR:|SHADER ERROR:|ERROR:|.*Parse Error:|.*Export failed)')
        if ($code -ne 0 -or $problems.Count) {
            $problems | Select-Object -First 5 | ForEach-Object {Write-Output $_.Line}
            throw "PCVR $Step failed ($code). Inspect $logFile"
        }
    }
    Invoke-PCVREditor 'import' @('--import')
    if ($Mode -eq 'Test') {
        & "$PSScriptRoot\pcvr\Test-Player.ps1" -Stage $stage -OutputDirectory $out -Engine $engine
    }
    if ($ImportOnly) {return}
    $templates = Join-Path $env:APPDATA 'Godot\export_templates\4.7.2.stable'
    New-Item -ItemType Directory -Path $templates -Force | Out-Null
    Copy-Item -LiteralPath $template -Destination $templates
    $package = Join-Path $out 'Thru3D-PCVR'
    New-Item -ItemType Directory -Path $package | Out-Null
    $stem = if ($Mode -eq 'Player') { 'Thru3D-Engine' } else { 'Thru3D-PCVR' }
    $runtime = $package
    if ($Mode -eq 'Player') {
        $runtime = Join-Path $package 'runtime'
        New-Item -ItemType Directory -Path $runtime | Out-Null
    }
    $exe = Join-Path $runtime "$stem.exe"
    Invoke-PCVREditor 'export' @("--export-$kind",'PCVR',$exe)
    & python -B "$PSScriptRoot\pcvr\package.py" "$runtime\$stem.pck" $Mode "$project\data\release_notes.json"
    if ($LASTEXITCODE -ne 0) {throw 'Unexpected PCVR package contents'}
    $manifest = Get-Content -LiteralPath "$stage\inputs.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($item in $manifest.libraries.PSObject.Properties) {
        $hash = (Get-FileHash -LiteralPath (Join-Path $runtime $item.Name)).Hash
        if ($hash -ne $item.Value) {throw "Exported DLL differs: $($item.Name)"}
    }
    foreach ($file in @($exe, "$runtime\$stem.pck")) {
        if ((Get-Item -LiteralPath $file).Length -lt 1024) {throw "Missing exported content: $file"}
    }
    Copy-Item -Path "$root\third_party\desktop-video\LICENSE-*.txt" -Destination $runtime
    Copy-Item -LiteralPath "$root\LICENSE" -Destination $runtime
    if ($Mode -eq 'Player') {
        Copy-Item -LiteralPath "$root\app\pcvr\portable\START.txt" -Destination (Join-Path $package "README.txt")
        & python -B "$PSScriptRoot\pcvr\companions.py" $package $manifest.head $Source
        if ($LASTEXITCODE -ne 0) {throw 'Windows cloud companion failed'}
        $exe = Join-Path $package 'Thru3D-PCVR.exe'
    }
    [ordered]@{
        mode=$Mode; renderer=$Renderer; build=$BuildType; engine=$version; source=$Source
        head=$manifest.head; input_hash=$manifest.input_hash
        files=@(Get-ChildItem -LiteralPath $package -File -Recurse -Force | ForEach-Object {
            $relative = $_.FullName.Substring($package.Length + 1).Replace('\','/')
            [ordered]@{name=$relative; sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}
        })
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$out\build.json" -Encoding utf8
    & python -B -c "import sys; sys.path.insert(0, sys.argv[1]); import stage; stage.cache_index(sys.argv[2])" "$PSScriptRoot\pcvr" $RunId
    if ($LASTEXITCODE -ne 0) {throw 'PCVR import index failed'}
    if ($Mode -eq 'Player' -and $Source -eq 'Revision') {
        & python -B "$PSScriptRoot\pcvr\portable.py" $RunId
        if ($LASTEXITCODE -ne 0) { throw 'Portable archive verification failed' }
    }
    Write-Output "PCVR internal $Mode $BuildType build: $exe"
} finally {
    foreach ($key in $previous.Keys) { [Environment]::SetEnvironmentVariable($key, $previous[$key], 'Process') }
    if ($pcHeld) { $pcLock.ReleaseMutex() }
    $pcLock.Dispose()
}
