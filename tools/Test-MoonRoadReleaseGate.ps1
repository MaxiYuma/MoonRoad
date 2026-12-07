[CmdletBinding()]param([switch]$Build)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Use normal Windows PowerShell 5.1 x64.'}
function Run([string]$Label,[scriptblock]$Command){Write-Host ('=== '+$Label+' ===') -ForegroundColor Cyan;& $Command;if($LASTEXITCODE -ne 0){throw ('FAILED: '+$Label+' (exit '+$LASTEXITCODE+')')};Write-Host ('PASS: '+$Label) -ForegroundColor Green}
function Archive-NativeBuildCache {
    $backupRoot='S:\MoonRoad\archive\Backups'
    foreach($d in @($root,$backupRoot)) {
        $i=Get-Item -LiteralPath $d -Force
        if(!$i.PSIsContainer -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw ('Unsafe build or backup root: '+$d)}
        $p=$i.Parent;while($null -ne $p){if($p.Attributes -band [IO.FileAttributes]::ReparsePoint){throw ('Unsafe ancestor: '+$p.FullName)};$p=$p.Parent}
    }
    if([IO.Path]::GetPathRoot($root) -ine [IO.Path]::GetPathRoot($backupRoot)){throw 'Build cache backup must be on the same volume.'}
    $entries=[ordered]@{'build\windows\x64'='native-x64';'.dart_tool\flutter_build'='flutter-build'}
    $moves=@()
    foreach($entry in $entries.GetEnumerator()) {
        $src=Join-Path $root $entry.Key
        if(!(Test-Path -LiteralPath $src)){continue}
        $item=Get-Item -LiteralPath $src -Force
        if(!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw ('Unsafe cache directory: '+$src)}
        $p=$item.Parent;while($null -ne $p){if($p.Attributes -band [IO.FileAttributes]::ReparsePoint){throw ('Unsafe ancestor: '+$p.FullName)};$p=$p.Parent}
        $moves+=@([pscustomobject]@{Source=$src;Name=$entry.Value})
    }
    if($moves.Count -gt 0){
        $backup=Join-Path $backupRoot ('ReleaseBuildCache_'+[Guid]::NewGuid().ToString('N'))
        if(Test-Path -LiteralPath $backup){throw 'Backup destination already exists.'}
        [void][IO.Directory]::CreateDirectory($backup)
        foreach($move in $moves){[IO.Directory]::Move($move.Source,(Join-Path $backup $move.Name));if(Test-Path -LiteralPath $move.Source){throw 'Build cache was not retired.'}}
        Write-Host ('Previous build caches archived: '+$backup)
    }
    Write-Host 'PASS: CLEAN NATIVE AND FLUTTER BUILD CACHES' -ForegroundColor Green
}
Push-Location -LiteralPath $root
try {
    Run 'FLUTTER VERSION' {flutter --version}
    $pub=[IO.File]::ReadAllText((Join-Path $root 'pubspec.yaml'))
    $main=[IO.File]::ReadAllText((Join-Path $root 'lib\main.dart'))
    if($pub -notmatch '(?m)^version: 1\.0\.1\+83\s*$' -or $main -notmatch "(?m)^const version = '1\.0\.1';"){throw 'Version contract differs from MoonRoad 1.0.1+83.'}
    $builder=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Build-MoonRoadInstaller.ps1'))
    $pins=[regex]::Matches($builder,"'([^']+\.(?:ps1|psm1|json))'='([0-9a-f]{64})'")
    if($pins.Count -ne 26){throw 'Installer pin inventory changed; audit required.'}
    foreach($pin in $pins){$p=Join-Path $PSScriptRoot $pin.Groups[1].Value;if((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ine $pin.Groups[2].Value){throw ('Installer pin differs: '+$p)}}
    Write-Host 'PASS: VERSION AND 26 INSTALLER PINS' -ForegroundColor Green
    Run 'NATIVE PROGRAM FILES ACL REGRESSION' {powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Test-MoonRoadNativeProgramFiles.ps1')}
    Run 'SYSTEM LAYOUT STATIC TESTS' {py -3 (Join-Path $PSScriptRoot 'test_release_consolidation.py')}
    Run 'DIRECT INSTALLER SOURCE PINS' {py -3 (Join-Path $PSScriptRoot 'prepare_direct_payload.py') --check-pins}
    Run 'DIRECT INSTALLER UNIT TESTS' {py -3 (Join-Path $PSScriptRoot 'test_direct_installer.py')}
    Run 'CORE ARCHIVE UNIT TESTS' {py -3 (Join-Path $PSScriptRoot 'test_prepare_core.py')}
    Run 'MAIN ANALYSIS' {flutter analyze --no-fatal-infos}
    Run 'MAIN UNIT AND WIDGET TESTS' {flutter test}
    Push-Location -LiteralPath (Join-Path $root 'setup_ui')
    try {Run 'SETUP ANALYSIS' {flutter analyze --no-fatal-infos};Run 'SETUP TESTS' {flutter test}} finally {Pop-Location}
    if($Build){
        Run 'PINNED CORE CHECK' {powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'prepare_core.ps1') -Check}
        Archive-NativeBuildCache
        Run 'FRESH CLIENT RELEASE BUILD' {flutter build windows --release}
        $release=Join-Path $root 'build\windows\x64\runner\Release'
        $app=Join-Path $release 'MoonRoad.exe'
        $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($app)
        if($v.ProductName -cne 'MoonRoad' -or $v.OriginalFilename -cne 'MoonRoad.exe' -or $v.ProductVersion -cne '1.0.1' -or $v.FileVersion -cne '1.0.1' -or $v.FileMajorPart -ne 1 -or $v.FileMinorPart -ne 0 -or $v.FileBuildPart -ne 1 -or $v.FilePrivatePart -ne 83 -or $v.IsDebug){throw 'Client metadata differs from release contract.'}
        Write-Host ('Client SHA256: '+(Get-FileHash -LiteralPath $app -Algorithm SHA256).Hash)
        $compiledService=Join-Path $root 'build\windows\x64\service\Release\MoonRoad.Service.exe'
        $bundledService=Join-Path $release 'service\MoonRoad.Service.exe'
        $serviceHash=(Get-FileHash -LiteralPath $compiledService -Algorithm SHA256).Hash
        if($serviceHash -cne (Get-FileHash -LiteralPath $bundledService -Algorithm SHA256).Hash){throw 'Compiled and bundled service hashes differ.'}
        Write-Host ('Service SHA256: '+$serviceHash)
        Write-Host 'PASS: FRESH SERVICE MATCHES CLIENT BUNDLE' -ForegroundColor Green
        foreach($name in @('ProtocolTest','OwnerTest','ConfigTest','IpcPolicyTest','ProfileTest','CoreConfigPolicyTest','RecoveryTest')){
            $fixture=Join-Path $root ('build\windows\x64\service\Release\MoonRoad.Service.'+$name+'.exe')
            if(!(Test-Path -LiteralPath $fixture -PathType Leaf)){throw ('Native fixture missing: '+$fixture)}
            Run ('NATIVE '+$name) {& $fixture}
        }
        Run 'DNS NATIVE JSON AND PINNED XRAY CONFIGS' {py -3 (Join-Path $PSScriptRoot 'test_dns_config_fixtures.py') --fixture (Join-Path $root 'build\windows\x64\service\Release\MoonRoad.Service.ConfigTest.exe') --pinned-core}
        Run 'FINAL SINGLE INSTALLER' {powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Build-MoonRoadFlutterSetup.ps1') -SingleExe}
        Write-Host 'PASS: DIRECT INSTALLER CANDIDATE BUILT (native acceptance and legacy migration pending)' -ForegroundColor Green
    }else{Write-Host 'PASS: AUTOMATED FLUTTER GATE (no build or installation performed)' -ForegroundColor Green}
}finally{Pop-Location}
