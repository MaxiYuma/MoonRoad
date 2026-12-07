[CmdletBinding()]param([string]$Compiler='S:\MoonRoad\installer\Inno Setup 7\ISCC.exe')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$work=$null
try{
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Use normal Windows PowerShell 5.1 x64.'}
    $repo=Split-Path -Parent $PSScriptRoot;$release=Join-Path $repo 'build\windows\x64\runner\Release'
    $compilerItem=Get-Item -LiteralPath $Compiler -Force
    if($compilerItem.PSIsContainer -or ($compilerItem.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid Inno compiler.'}
    $v=[Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $release 'MoonRoad.exe'))
    if($v.ProductName -cne 'MoonRoad' -or $v.OriginalFilename -cne 'MoonRoad.exe' -or $v.ProductVersion -cne '1.0.1' -or $v.IsDebug){throw 'Rebuild MoonRoad Windows Release first.'}
    $compiled=Join-Path $repo 'build\windows\x64\service\Release\MoonRoad.Service.exe'
    if((Get-FileHash -LiteralPath $compiled).Hash -cne (Get-FileHash -LiteralPath (Join-Path $release 'service\MoonRoad.Service.exe')).Hash){throw 'Bundled service differs from compiled service.'}
    $builds=Join-Path (Split-Path -Parent $repo) 'builds';[void][IO.Directory]::CreateDirectory($builds)
    $work=Join-Path $builds ('MoonRoad_DirectInstaller_'+[guid]::NewGuid().ToString('N'))
    & py -3 (Join-Path $PSScriptRoot 'prepare_direct_payload.py') --repo $repo --workspace $work
    if($LASTEXITCODE -ne 0){throw 'Direct payload staging failed.'}
    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $work 'MoonRoadDirectLifecycle.ps1'),[ref]$tokens,[ref]$errors)
    if(@($errors).Count){throw ('Lifecycle parse error: '+(($errors | ForEach-Object Message) -join '; '))}
    Write-Host 'PASS: GENERATED LIFECYCLE POWERSHELL SYNTAX'
    & $compilerItem.FullName (Join-Path $work 'MoonRoad.Direct.iss')
    if($LASTEXITCODE -ne 0){throw 'Direct Inno compilation failed.'}
    $out=Join-Path $work 'MoonRoad-Setup.exe'
    if(!(Test-Path -LiteralPath $out -PathType Leaf)){throw 'Inno compiler output missing.'}
    Write-Host 'PASS: DIRECT INNO ENGINE BUILT (no installation performed)'
    Write-Host ('Installer: '+$out)
    Write-Host ('SHA256: '+(Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant())
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;if($work){Write-Host ('Build evidence: '+$work)};exit 1}
