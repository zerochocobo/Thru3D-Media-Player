# Host test of the panorama near map and ODS pair (native/rvm/pano_stereo.h).
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$out = Join-Path $workspace 'build\pano-stereo-test'
New-Item -ItemType Directory -Path $out -Force | Out-Null
$vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
$sources = "`"$workspace\tests\native\pano_stereo_test.cpp`""
$ErrorActionPreference = 'Continue'
cmd /c "`"$vcvars`" >nul 2>nul && cl /nologo /std:c++17 /O2 /EHsc /W4 /WX /Fo`"$out\\`" /Fe`"$out\pano_stereo_test.exe`" $sources"
if ($LASTEXITCODE -ne 0) { throw 'Panorama stereo test build failed.' }
$ErrorActionPreference = 'Stop'
& "$out\pano_stereo_test.exe"
if ($LASTEXITCODE -ne 0) { throw 'Panorama stereo test failed.' }
