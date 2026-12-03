# MR-09 original-user participant. No elevated operations. Dot-source from the
# authenticated limited-user host. The host owns transport and request lifetime.
if($MyInvocation.InvocationName -ne '.'){throw 'Load from the original-user host only.'}
$script:mrUserRuntime=$PSScriptRoot
function Set-MrUserLinks([string]$AppRoot,[string]$Mode,[bool]$Desktop) {
    $i=[Security.Principal.WindowsIdentity]::GetCurrent()
    $a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or $i.IsSystem){throw 'Limited interactive user required.'}
    $target=Join-Path $AppRoot 'MoonRoad.exe'
    if($Mode -eq 'create' -and !(Test-Path -LiteralPath $target -PathType Leaf)){throw 'Missing committed application.'}
    $shell=New-Object -ComObject WScript.Shell
    try{
        $folders=@([Environment]::GetFolderPath('Programs'))
        if($Desktop -or $Mode -eq 'remove'){$folders+=@([Environment]::GetFolderPath('DesktopDirectory'))}
        foreach($folder in $folders){
            if([string]::IsNullOrWhiteSpace($folder) -or !(Test-Path -LiteralPath $folder -PathType Container)){continue}
            $link=Join-Path $folder 'MoonRoad.lnk'
            if(Test-Path -LiteralPath $link){
                $item=Get-Item -LiteralPath $link -Force
                if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
                $old=$shell.CreateShortcut($link)
                $owned=($old.TargetPath -ieq $target -and [string]::IsNullOrEmpty($old.Arguments) -and $old.Description -ceq 'MoonRoad client')
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($old)
                if(!$owned){continue}
                if($Mode -eq 'remove'){[IO.File]::Delete($link)}
                continue
            }
            if($Mode -ne 'create'){continue}
            $shortcut=$shell.CreateShortcut($link)
            try{$shortcut.TargetPath=$target;$shortcut.WorkingDirectory=$AppRoot;$shortcut.IconLocation=$target+',0';$shortcut.Description='MoonRoad client';$shortcut.Save()}finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut)}
        }
    }finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
}

# Best effort under the original limited token. No ownership/ACL escalation.
function Remove-MrLegacyUserLinks([string]$LegacyRoot){
    if([string]::IsNullOrWhiteSpace($LegacyRoot)){return}
    $target=Join-Path $LegacyRoot 'NovaLink.exe'
    if(Test-Path -LiteralPath $target){return}
    $shell=New-Object -ComObject WScript.Shell
    try{
        foreach($folder in @([Environment]::GetFolderPath('Programs'),[Environment]::GetFolderPath('CommonPrograms'),[Environment]::GetFolderPath('DesktopDirectory'))){
            if([string]::IsNullOrWhiteSpace($folder)){continue}
            foreach($relative in @('NovaLink.lnk','NovaLink\NovaLink.lnk')){
                $link=Join-Path $folder $relative
                if(!(Test-Path -LiteralPath $link -PathType Leaf)){continue}
                try{
                    $item=Get-Item -LiteralPath $link -Force
                    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
                    $dir=$item.Directory;$safe=$true
                    while($null -ne $dir){if($dir.Attributes -band [IO.FileAttributes]::ReparsePoint){$safe=$false;break};$dir=$dir.Parent}
                    if(!$safe){continue}
                    $old=$shell.CreateShortcut($link)
                    try{$owned=($old.TargetPath -ieq $target -and [string]::IsNullOrEmpty($old.Arguments))}finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($old)}
                    if($owned -and !(Test-Path -LiteralPath $target)){
                        [IO.File]::Delete($link)
                        $parent=$item.Directory.FullName
                        if($relative -ceq 'NovaLink\NovaLink.lnk' -and @(Get-ChildItem -LiteralPath $parent -Force).Count -eq 0){[IO.Directory]::Delete($parent,$false)}
                    }
                }catch{Write-Warning 'Legacy shortcut retained: cannot verify or remove with limited token.'}
            }
        }
    }finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
}
function Invoke-MrOriginalUserOperation {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Operation,[Parameter(Mandatory)][string]$PlanJson)
    Set-StrictMode -Version Latest
    $ErrorActionPreference='Stop'
    $i=[Security.Principal.WindowsIdentity]::GetCurrent()
    $a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Original limited Windows PowerShell 5.1 x64 required.'}
    $p=ConvertFrom-Json -InputObject $PlanJson
    if($p.version -ne 1 -or $p.id -cnotmatch '^[0-9a-f]{32}$' -or $p.mode -cnotin @('migration','clean','update') -or $p.service.sid -cne $i.User.Value){throw 'Original-user plan identity differs.'}
    $root=$script:mrUserRuntime
    $scriptPath=Join-Path $root 'Migrate-MoonRoadUserData.ps1'
    $ps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    # Child script exits; do not dot-source it into the transport process.
    $data={param([string]$Mode)
        $si=[Diagnostics.ProcessStartInfo]::new();$si.FileName=$ps;$si.WorkingDirectory=$root
        $si.Arguments='-NoLogo -NoProfile -NonInteractive -File "'+$scriptPath+'" -Mode '+$Mode+' -InstallMode '+$p.mode+' -TransactionId '+$p.id+' -AuthorizeDataTransaction'
        $si.UseShellExecute=$false;$si.CreateNoWindow=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
        $child=[Diagnostics.Process]::new();$child.StartInfo=$si
        try{
            if(!$child.Start()){throw 'MR_DATA_FAILED'}
            $out=$child.StandardOutput.ReadToEndAsync();$err=$child.StandardError.ReadToEndAsync()
            $child.WaitForExit();$out.GetAwaiter().GetResult() | Out-Host;$err.GetAwaiter().GetResult() | Out-Host
            if($child.ExitCode -ne 0){throw 'MR_DATA_FAILED'}
        }finally{$child.Dispose()}
    }
    $audit={param([string]$Bridge,[string]$ExpectedHash,[bool]$AllowLegacyErrorHint=$false)
        if($ExpectedHash -cnotmatch '^[0-9a-f]{64}$' -or (Get-FileHash -LiteralPath $Bridge -Algorithm SHA256).Hash -ine $ExpectedHash){throw 'Unexpected bridge hash.'}
        $file=Get-Item -LiteralPath $Bridge -Force
        if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected bridge file.'}
        if(@(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue).Count -ne 0){throw 'Close the client before switching the service.'}
        $expected=@{'STATUS 1'=@('OK STATUS 1 DISCONNECTED','OK STATUS 1 DISCONNECTED CHANGED');'OWNER 1'=@('OK OWNER 1 FREE');'READY 1'=@('OK READY 1')}
        $statusError=$false
        foreach($command in @('STATUS 1','OWNER 1','READY 1')){
            $si=[Diagnostics.ProcessStartInfo]::new();$si.FileName=$Bridge;$si.WorkingDirectory=$file.DirectoryName
            $si.UseShellExecute=$false;$si.CreateNoWindow=$true;$si.RedirectStandardInput=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
            $child=[Diagnostics.Process]::new();$child.StartInfo=$si
            try{
                if(!$child.Start()){throw 'Cannot start bridge.'}
                $out=$child.StandardOutput.ReadToEndAsync();$err=$child.StandardError.ReadToEndAsync()
                $child.StandardInput.Write($command+"`n");$child.StandardInput.Close()
                if(!$child.WaitForExit(90000)){try{$child.Kill()}catch{};throw 'Bridge timeout.'}
                $reply=$out.GetAwaiter().GetResult().TrimEnd("`r","`n");[void]$err.GetAwaiter().GetResult()
                if($child.ExitCode -ne 0){throw 'MR_BRIDGE_FAILED'}
                # Only a previous update bridge may report this exact legacy symptom.
                # This is a hint, not authorization to stop a machine service.
                if($AllowLegacyErrorHint -and $command -ceq 'STATUS 1' -and $reply -ceq 'OK STATUS 1 ERROR'){$statusError=$true;continue}
                if($statusError){
                    if($command -ceq 'OWNER 1' -and $reply -ceq 'ERR LIVE 52'){throw 'MR_STATUS_DUP_NAME'}
                    throw 'MR_STATUS_NOT_IDLE'
                }
                if($reply -cnotin $expected[$command]){
                    if($command -ceq 'READY 1' -and $reply -ceq 'ERR LIVE 183'){throw 'MR_READY_CONFLICT'}
                    if($command -ceq 'READY 1'){throw 'MR_READY_FAILED'}
                    if($command -ceq 'OWNER 1'){throw 'MR_OWNER_BUSY'}
                    throw 'MR_STATUS_NOT_IDLE'
                }
            }finally{$child.Dispose()}
        }
    }
    if($Operation -cin @('preflight-app','publish-app','verify-app','undo-app','retire-app')){
        if($p.placement -cne 'limited'){throw 'MR_APP_PAYLOAD_FAILED'}
        try{
            Import-Module (Join-Path $root 'MoonRoadLimitedAppPayload.psm1') -ErrorAction Stop
            $op=$Operation.Substring(0,$Operation.Length-4)
            return (Invoke-MrLimitedAppPayload -Operation $op -PlanJson $PlanJson)
        }catch{throw 'MR_APP_PAYLOAD_FAILED'}
    }
    switch -CaseSensitive ($Operation){
        'preflight' {
            & $data 'InstallerTransactionPreflight'
            if($p.mode -ceq 'migration'){
                Import-Module (Join-Path $root 'MoonRoadLegacyInventory.psm1') -ErrorAction Stop
                $m=Get-MrKnownLegacyInventory
                $r=@($m.applicationFiles | Where-Object relative -ceq 'NovaLink.Service.DesktopBridge.exe')
                if($r.Count -ne 1){throw 'Missing pinned legacy bridge.'}
                & $audit (Join-Path $p.registration.legacyApp $r[0].relative) $r[0].sha256
            }elseif($p.mode -ceq 'update'){
                & $audit (Join-Path $p.registration.newApp 'MoonRoad.Service.DesktopBridge.exe') $p.previousBridgeHash $true
            }
        }
        'prepare-data' {if($p.mode -cne 'migration'){throw 'Not a migration.'};& $data 'PrepareInstallData'}
        'publish-data' {if($p.mode -cne 'migration'){throw 'Not a migration.'};& $data 'PublishInstallData'}
        'preserve-data' {if($p.mode -ceq 'migration'){throw 'Migration requires publication.'};& $data 'InstallerTransactionPreflight'}
        'verify-data' {& $data 'VerifyInstallData'}
        'verify-service-ipc' {& $audit (Join-Path $p.registration.newApp 'MoonRoad.Service.DesktopBridge.exe') $p.bridgeHash}
        'undo-data' {if($p.mode -cne 'migration'){throw 'Not a migration.'};& $data 'UndoInstallData'}
        'finish-data-commit' {if($p.mode -cne 'migration'){throw 'Not a migration.'};& $data 'FinalizeInstallData'}
        'finish-data-rollback' {if($p.mode -cne 'migration'){throw 'Not a migration.'};& $data 'AbortInstallData'}
        'retire-legacy-app' {
            if($p.mode -cne 'migration'){throw 'Not a migration.'}
            $manifestPath=Join-Path $root 'MoonRoadPayloadManifest.json'
            if($p.payloadManifestHash -cnotmatch '^[0-9a-f]{64}$' -or (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash -ine $p.payloadManifestHash){throw 'Manifest differs from protected plan.'}
            $manifest=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            Import-Module (Join-Path $root 'MoonRoadLegacyAppRetirement.psm1') -ErrorAction Stop
            $null=Invoke-MrLimitedLegacyAppRetirement -LegacyAppRoot $p.registration.legacyApp -NewAppRoot $p.registration.newApp -OriginalSid $p.service.sid -SuccessorManifest $manifest -LegacyUninstaller $p.registration.legacyUninstaller -TransactionId $p.id
        }
        'finish-shortcuts' {
            $desktop=($p.PSObject.Properties.Name -contains 'desktopShortcut' -and $p.desktopShortcut -ceq 'yes')
            Set-MrUserLinks -AppRoot $p.registration.newApp -Mode create -Desktop $desktop
            if($p.mode -ceq 'migration'){Remove-MrLegacyUserLinks $p.registration.legacyApp}
        }
        default {throw 'Unknown original-user operation.'}
    }
    return $true
}
