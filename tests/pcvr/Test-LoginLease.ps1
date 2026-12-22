param([Parameter(Mandatory=$true)][string]$Login)
$ErrorActionPreference='Stop'
$base=Join-Path $PSScriptRoot '../../build/pcvr'
$root=Join-Path ([IO.Path]::GetFullPath($base)) ('test-leases-'+[Guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($root)|Out-Null
function New-PcvrLeaseFixture([string]$Kind) {
    $id=[Guid]::NewGuid()
    $folder=Join-Path $root ('Thru3D-Auth-'+$id.ToString('N'))
    $leaf=Join-Path $folder 'session'
    [IO.Directory]::CreateDirectory($leaf)|Out-Null
    [IO.File]::SetAttributes($folder,[IO.FileAttributes]::Hidden)
    [IO.File]::WriteAllText((Join-Path $leaf 'synthetic.txt'),'fixture')
    if($Kind -ne 'legacy') {
        $bytes=if($Kind -eq 'invalid'){[Guid]::NewGuid().ToByteArray()}else{$id.ToByteArray()}
        [IO.File]::WriteAllBytes($folder+'.lease',$bytes)
    }
    if($Kind -eq 'extra'){[IO.File]::WriteAllText((Join-Path $folder 'unrelated.txt'),'fixture')}
    return $folder
}
$hostType=[Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $Login).Path).GetType('SignIn',$true)
$method=$hostType.GetMethod('ReapSessions',[Reflection.BindingFlags]'NonPublic,Static')
$expired=New-PcvrLeaseFixture expired
$active=New-PcvrLeaseFixture active
$legacy=New-PcvrLeaseFixture legacy
$invalid=New-PcvrLeaseFixture invalid
$extra=New-PcvrLeaseFixture extra
$release=$hostType.GetMethod('ReleaseSession',[Reflection.BindingFlags]'NonPublic,Static')
if($release.Invoke($null,[object[]]@([string]$extra)) -or ![IO.File]::Exists((Join-Path $extra 'unrelated.txt'))){
    throw 'Normal exit accepted a directory with unrelated files'
}
$lock=[IO.File]::Open($active+'.lease','Open','Read','None')
try {
    $method.Invoke($null,[object[]]@([string]$root))
    if([IO.Directory]::Exists($expired) -or [IO.File]::Exists($expired+'.lease')){throw 'Stale fixture retained'}
    foreach($keep in @($active,$legacy,$invalid,$extra)){
        if(![IO.File]::Exists((Join-Path $keep 'session/synthetic.txt'))){throw 'Live or unrelated data changed'}
    }
} finally { $lock.Dispose() }
$method.Invoke($null,[object[]]@([string]$root))
if([IO.Directory]::Exists($active)){throw 'Released lease retained'}
Write-Output 'PCVR_LOGIN_LEASE_OK'
