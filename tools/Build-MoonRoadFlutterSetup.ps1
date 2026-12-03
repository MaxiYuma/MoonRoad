[CmdletBinding()]
param([string]$Compiler='S:\MoonRoad\installer\Inno Setup 7\ISCC.exe',[switch]$SingleExe)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$buildRoot=Join-Path (Split-Path -Parent $root) 'builds'
$work=Join-Path $buildRoot ('MoonRoad_FlutterSetup_'+[Guid]::NewGuid().ToString('N'))
try {
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Build in a normal terminal.'}
    $source=Join-Path $root 'setup_ui'; if(!(Test-Path -LiteralPath (Join-Path $source 'lib\install_main.dart') -PathType Leaf)){throw 'Flutter setup source missing.'}
    [void][IO.Directory]::CreateDirectory($buildRoot)
    $buildDir=Get-Item -LiteralPath $buildRoot -Force; if(!$buildDir.PSIsContainer -or ($buildDir.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid builds directory.'}
    [void][IO.Directory]::CreateDirectory($work)
    # Build the independent removal frontend before the engine (no circular hash dependency).
    $removalProject=Join-Path $work 'removal-project';[void][IO.Directory]::CreateDirectory($removalProject)
    foreach($n in @('lib','windows','assets','test','.gitignore','.metadata','analysis_options.yaml','pubspec.yaml','pubspec.lock')){Copy-Item -LiteralPath (Join-Path $source $n) -Destination $removalProject -Recurse}
    $removalPin=Join-Path $removalProject 'windows\runner\engine_pin.h'
    [IO.File]::WriteAllText($removalPin,('#pragma once'+"`r`n"+'#define MR_ENGINE_SHA256 "'+('0'*64)+'"'+"`r`n"),[Text.UTF8Encoding]::new($false))
    Push-Location -LiteralPath $removalProject
    try { & flutter build windows --release --target=lib/uninstall_main.dart; if($LASTEXITCODE -ne 0){throw 'Flutter removal build failed.'} } finally { Pop-Location }
    $removalBundle=Join-Path $work 'MoonRoad-Uninstall-1.0.0';[void][IO.Directory]::CreateDirectory($removalBundle)
    foreach($f in Get-ChildItem -LiteralPath (Join-Path $removalProject 'build\windows\x64\runner\Release') -Force){Copy-Item -LiteralPath $f.FullName -Destination $removalBundle -Recurse}
    $removalLog=Join-Path $work 'removal-pack.txt'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Pack-MoonRoadFlutterSetup.ps1') -Bundle $removalBundle -Uninstall | Tee-Object -FilePath $removalLog
    if($LASTEXITCODE -ne 0){throw 'Removal packaging failed.'}
    $removalOutput=@(Get-Content -LiteralPath $removalLog | Where-Object {$_ -like 'Uninstaller: *'})
    if($removalOutput.Count -ne 1){throw 'Expected one removal frontend output.'}
    $removalExe=$removalOutput[0].Substring(13).Trim()
    if(!(Test-Path -LiteralPath $removalExe -PathType Leaf)){throw 'Missing removal frontend.'}
    $compilerLog=Join-Path $work 'engine-build.txt' 
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Build-MoonRoadInstaller.ps1') -Compiler $Compiler -IntegrationCandidate -UninstallFrontend $removalExe | Tee-Object -FilePath $compilerLog
    if($LASTEXITCODE -ne 0){throw 'Engine build failed.'}
    $matches=@(Get-Content -LiteralPath $compilerLog | Where-Object {$_ -like 'Installer: *'})
    if($matches.Count -ne 1){throw 'Expected one installer output.'}
    $engine=$matches[0].Substring(11).Trim();$engineItem=Get-Item -LiteralPath $engine
    if($engineItem.Name -cne 'MoonRoad-Setup.exe' -or ($engineItem.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected engine output.'}
    $hash=(Get-FileHash -LiteralPath $engine -Algorithm SHA256).Hash.ToLowerInvariant()
    $pins=@(Get-Content -LiteralPath $compilerLog | Where-Object {$_ -like 'SHA256: *'})
    if($pins.Count -ne 1 -or $pins[0].Substring(8).Trim() -ine $hash){throw 'Engine output hash differs.'}
    $project=Join-Path $work 'project';[void][IO.Directory]::CreateDirectory($project)
    foreach($n in @('lib','windows','assets','test','.gitignore','.metadata','analysis_options.yaml','pubspec.yaml','pubspec.lock')){Copy-Item -LiteralPath (Join-Path $source $n) -Destination $project -Recurse}
    $pin=Join-Path $project 'windows\runner\engine_pin.h'
    [IO.File]::WriteAllText($pin,('#pragma once'+"`r`n"+'#define MR_ENGINE_SHA256 "'+$hash+'"'+"`r`n"),[Text.UTF8Encoding]::new($false))
    Push-Location -LiteralPath $project
    try { & flutter build windows --release --target=lib/install_main.dart --dart-define=MOONROAD_LOCAL_INTEGRATION=true; if($LASTEXITCODE -ne 0){throw 'Flutter setup build failed.'} } finally { Pop-Location }
    $release=Join-Path $project 'build\windows\x64\runner\Release'
    $bundle=Join-Path $work 'MoonRoad-Setup-1.0.0';[void][IO.Directory]::CreateDirectory($bundle)
    foreach($f in Get-ChildItem -LiteralPath $release -Force){Copy-Item -LiteralPath $f.FullName -Destination $bundle -Recurse}
    $frontend=Join-Path $bundle 'moonroad_setup.exe';if(!(Test-Path -LiteralPath $frontend -PathType Leaf)){throw 'Flutter runner missing.'}
    $engineCopy=Join-Path $bundle $engineItem.Name;[IO.File]::Copy($engine,$engineCopy,$false)
    if((Get-FileHash -LiteralPath $engineCopy -Algorithm SHA256).Hash -ine $hash){throw 'Copied engine differs.'}
    Write-Host 'PASS: MR-10 FLUTTER INSTALLER BUNDLE BUILT (no installation performed)' -ForegroundColor Green
    Write-Host ('Frontend: '+$frontend);Write-Host ('Engine SHA256: '+$hash);Write-Host ('Bundle: '+$bundle)
    if($SingleExe){
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Pack-MoonRoadFlutterSetup.ps1') -Bundle $bundle -EngineHash $hash
        if($LASTEXITCODE -ne 0){throw 'Single EXE packaging failed.'}
        Write-Host 'PASS: MR-14 INSTALLER CANDIDATE PACKAGED (no installation performed)' -ForegroundColor Green
    }
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;Write-Host ('Build evidence: '+$work);exit 1}
