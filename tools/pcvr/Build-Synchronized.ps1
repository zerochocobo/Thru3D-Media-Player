[CmdletBinding()]
param(
    [ValidatePattern('^[a-zA-Z0-9_-]{1,20}$')][string]$RunId = (Get-Date -Format 'yyyyMMdd-HHmmss'),
    [ValidatePattern('^[a-zA-Z0-9_-]{0,32}$')][string]$ReuseImportsFrom = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Push-Location -LiteralPath $root
try {
    $revision = (git rev-parse HEAD).Trim()
    if ($LASTEXITCODE -ne 0) {throw 'No source revision'}
    & python -B tools/pcvr/parity.py --pinned
    if ($LASTEXITCODE -ne 0) {throw 'PCVR synchronization review needed'}
    foreach ($test in 'test_parity','test_isolation') {
        & python -B "tools/pcvr/$test.py"
        if ($LASTEXITCODE -ne 0) {throw "Failed $test"}
    }
    $results = @()
    foreach ($step in 'Test','Release','Debug') {
        $run = "$RunId-$($step.ToLowerInvariant())"
        & python -B tools/pcvr/parity.py --pinned --revision $revision
        if ($LASTEXITCODE -ne 0) {throw 'Source revision changed during sync'}
        $build = @{Source='Revision'; Revision=$revision; RunId=$run}
        # Only matching imports are shared. The editor imports extra test fixtures from source.
        if ($ReuseImportsFrom) { $build.ReuseImportsFrom = $ReuseImportsFrom }
        if ($step -eq 'Test') {
            & ./tools/Build-PCVR.ps1 @build -Mode Test -ImportOnly
        } else {
            & ./tools/Build-PCVR.ps1 @build -Mode Player -BuildType $step
        }
        if ($LASTEXITCODE -ne 0) {throw "Failed $step"}
        if ($step -ne 'Test') {
            $zip = @(Get-ChildItem -LiteralPath "build/output/pcvr/$run" -Filter '*.zip' -File)
            if ($zip.Count -ne 1) {throw 'Expected one PCVR bundle'}
            $manifest = Get-Content -Raw -LiteralPath "build/output/pcvr/$run/build.json" -Encoding utf8 | ConvertFrom-Json
            if ($manifest.head -ne $revision -or $manifest.build -ne $step) {throw 'Package revision mismatch'}
            $results += @{build=$step; file=$zip[0].Name; sha256=(Get-FileHash -LiteralPath $zip[0].FullName).Hash}
        }
    }
    & python -B tools/pcvr/parity.py --pinned --revision $revision
    if ($LASTEXITCODE -ne 0) {throw 'Review changed source revision'}
    $version = (Get-Content -Raw -LiteralPath 'app/pcvr/release_notes.json' -Encoding utf8 | ConvertFrom-Json).entries[0].version
    @{revision=$revision;version=$version;test="$RunId-test";packages=$results} | ConvertTo-Json -Depth 5 |
        Set-Content -LiteralPath "build/output/pcvr/$RunId-sync.json" -Encoding utf8
} finally {
    Pop-Location
}
