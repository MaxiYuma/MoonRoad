[CmdletBinding()]
param([Parameter(Mandatory)][string]$Bundle,[ValidatePattern('^[0-9a-fA-F]{64}$')][string]$EngineHash,[switch]$Uninstall)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Assert-Plain([string]$Path,[bool]$Directory){$item=Get-Item -LiteralPath $Path -Force;if($item.PSIsContainer -ne $Directory -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw ('Unexpected object: '+$Path)}; $parent=[IO.Directory]::GetParent($item.FullName);while($null -ne $parent){$a=Get-Item -LiteralPath $parent.FullName -Force;if(!$a.PSIsContainer -or ($a.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw ('Unexpected parent: '+$parent.FullName)};$parent=$parent.Parent}}
function Get-MrPackDigest([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Get-MrPackFiles([string]$Directory){Assert-Plain $Directory $true;foreach($f in @(Get-ChildItem -LiteralPath $Directory -Force | Sort-Object Name)){Assert-Plain $f.FullName $f.PSIsContainer;if($f.PSIsContainer){Get-MrPackFiles $f.FullName}else{$f}}}
$work=$null
try{
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Build in a normal terminal.'}
    $root=Split-Path -Parent $PSScriptRoot;$buildRoot=Join-Path (Split-Path -Parent $root) 'builds';Assert-Plain $buildRoot $true
    $bundlePath=[IO.Path]::GetFullPath($Bundle).TrimEnd('\');Assert-Plain $bundlePath $true
    if(!$bundlePath.StartsWith($buildRoot+'\',[StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $bundlePath) -cne $(if($Uninstall){'MoonRoad-Uninstall-1.0.0'}else{'MoonRoad-Setup-1.0.0'})){throw 'Select a built MoonRoad Flutter bundle.'}
    $engine=Join-Path $bundlePath 'MoonRoad-Setup.exe'
    foreach($n in @('moonroad_setup.exe','flutter_windows.dll','data\icudtl.dat')){Assert-Plain (Join-Path $bundlePath $n) $false}
    if(!$Uninstall){Assert-Plain $engine $false;if(!$EngineHash -or (Get-MrPackDigest $engine) -ine $EngineHash){throw 'Engine hash differs.'}}
    $framework=Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework64\v4.0.30319';$csc=Join-Path $framework 'csc.exe';Assert-Plain $csc $false
    $source=Join-Path $PSScriptRoot 'MoonRoadSetupLauncher.cs';$manifest=Join-Path $PSScriptRoot 'MoonRoadSetupLauncher.manifest';$icon=Join-Path $root 'setup_ui\windows\runner\resources\app_icon.ico'
    foreach($p in @($source,$manifest,$icon)){Assert-Plain $p $false}
    $work=Join-Path $buildRoot ($(if($Uninstall){'MoonRoad_SingleUninstall_'}else{'MoonRoad_SingleSetup_'})+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($work)
    $files=@(Get-MrPackFiles $bundlePath);$before=@{};foreach($f in $files){$before[$f.FullName]=Get-MrPackDigest $f.FullName}
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipPath=Join-Path $work 'bundle.zip';$stream=[IO.File]::Open($zipPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create,$true);try{foreach($f in $files){$rel=$f.FullName.Substring($bundlePath.Length+1).Replace('\','/');[void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$f.FullName,$rel,[IO.Compression.CompressionLevel]::Optimal)}}finally{$zip.Dispose()}}finally{$stream.Dispose()}
    # Compare every entry with the pre-compression digest, not only the engine.
    $check=[IO.Compression.ZipFile]::OpenRead($zipPath);try{
        if($check.Entries.Count -ne $files.Count){throw 'Archive file count mismatch.'}
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach($e in $check.Entries){$path=Join-Path $bundlePath $e.FullName.Replace('/','\');if(!$seen.Add($path) -or !$before.ContainsKey($path)){throw 'Unexpected archive entry.'};$s=$e.Open();$sha=[Security.Cryptography.SHA256]::Create();try{$digest=[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose();$s.Dispose()};if($digest -cne $before[$path]){throw ('Archive digest mismatch: '+$e.FullName)}}
    }finally{$check.Dispose()}
    if(!$Uninstall -and $before[$engine] -ine $EngineHash){throw 'Engine changed during packaging.'}
    $exe=Join-Path $work $(if($Uninstall){'MoonRoad-Uninstall.exe'}else{'MoonRoad-Setup-1.0.0-x64.exe'})
    $args=@('/nologo','/target:winexe','/platform:x64','/optimize+','/warnaserror+',('/out:'+$exe),('/win32manifest:'+$manifest),('/win32icon:'+$icon),('/resource:'+$zipPath+',MoonRoad.Setup.Bundle.zip'),('/reference:'+(Join-Path $framework 'System.IO.Compression.dll')),('/reference:'+(Join-Path $framework 'System.Windows.Forms.dll')),$source)
    if($Uninstall){$args+=@("/define:MR_UNINSTALL",('/reference:'+(Join-Path $framework 'System.Web.Extensions.dll')),('/reference:'+(Join-Path $framework 'Microsoft.CSharp.dll')),('/reference:'+(Join-Path $framework 'System.Drawing.dll')))}
    & $csc @args
    if($LASTEXITCODE -ne 0){throw 'Launcher compilation failed.'};Assert-Plain $exe $false
    Write-Host 'PASS: MR-11 SINGLE EXE PACKAGED (no installation performed)' -ForegroundColor Green
    Write-Host ($(if($Uninstall){'Uninstaller: '}else{'Setup: '})+$exe);Write-Host ('SHA256: '+(Get-MrPackDigest $exe));Write-Host ('Bundle SHA256: '+(Get-MrPackDigest $zipPath));exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;if($work){Write-Host ('Build evidence: '+$work)};exit 1}
