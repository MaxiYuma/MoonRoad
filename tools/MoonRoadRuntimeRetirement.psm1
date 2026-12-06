# MR-12: remove only redundant installer runtime after a finalized transaction.
# The protected plan and journal remain permanently available to the coordinator.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
function Assert-MrRetirementObject([string]$Path,[bool]$Directory,[string]$ReaderSid='',[bool]$Root=$false){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if($i.PSIsContainer -ne $Directory -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected runtime object.'}
    $a=Get-Acl -LiteralPath $Path -ErrorAction Stop
    $trusted=@('S-1-5-18','S-1-5-32-544')
    if($a.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted -or ($Root -and !$a.AreAccessRulesProtected)){throw 'Untrusted runtime owner or root ACL.'}
    $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    if(!$rules.Count){throw 'Empty runtime DACL.'}
    foreach($r in $rules){
        if($r.AccessControlType -ne 'Allow'){throw 'Unexpected runtime access rule.'}
        $sid=$r.IdentityReference.Value
        if($sid -in $trusted){continue}
        if(!$ReaderSid -or $sid -cne $ReaderSid -or ([int]$r.FileSystemRights -band (-bnot 0x1200a9))){throw 'Untrusted write access to runtime.'}
    }
    foreach($sid in $trusted){if(!@($rules | Where-Object {$_.IdentityReference.Value -ceq $sid -and $_.FileSystemRights -eq [Security.AccessControl.FileSystemRights]::FullControl -and !($_.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly)}).Count){throw 'Missing protected runtime access.'}}
}
function Get-MrRetirementTree([string]$Root,[string]$Sid,[bool]$Top=$true){
    Assert-MrRetirementObject $Root $true $Sid $Top
    foreach($i in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop)){
        Assert-MrRetirementObject $i.FullName $i.PSIsContainer $Sid
        if($i.PSIsContainer){Get-MrRetirementTree $i.FullName $Sid $false}else{[pscustomobject]@{path=$i.FullName;directory=$false;root=$false}}
    }
    [pscustomobject]@{path=$Root;directory=$true;root=$Top}
}
function Invoke-MrRuntimeRetirement {
    [CmdletBinding()]param()
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($identity)
    if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Elevated Windows PowerShell x64 required.'}
    $pf=[Environment]::GetFolderPath('ProgramFiles');$base=Join-Path $pf 'MoonRoad-System\Installer';$active=Join-Path $base 'active'
    $parent=[IO.DirectoryInfo]::new($pf)
    while($null -ne $parent){if(!$parent.Exists -or ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected Program Files ancestor.'};$parent=$parent.Parent}
    Assert-MrProtectedObject $base $true
    $lockPath=Join-Path $base 'transaction.lock';Assert-MrProtectedObject $lockPath $false
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try{
        if(Test-Path -LiteralPath $active){throw 'Active installation transaction; runtime retirement refused.'}
        $tasks=@(Get-ScheduledTask -ErrorAction Stop)
        $roots=@(Get-ChildItem -LiteralPath (Join-Path $pf 'MoonRoad-System\Runtime') -Directory -Force -ErrorAction Stop | Where-Object Name -cmatch '^(?:machine|user)-history-[0-9a-f]{32}$')
        foreach($r in $roots){
            $id=$r.Name.Substring($r.Name.Length-32);$isUser=$r.Name.StartsWith('user-', [StringComparison]::Ordinal)
            try{
                $history=Join-Path $base ('history-'+$id);Assert-MrProtectedObject $history $true
                $planFile=Join-Path $history 'plan.json';Assert-MrProtectedObject $planFile $false
                if((Get-Item -LiteralPath $planFile).Length -gt 1048576){throw 'Unexpected plan size.'}
                $p=Get-Content -LiteralPath $planFile -Raw | ConvertFrom-Json
                $state=Read-MrProtectedJournal (Join-Path $history 'journal')
                if($p.id -cne $id -or $state.id -cne $id -or (Get-FileHash -LiteralPath $planFile -Algorithm SHA256).Hash -ine $state.planHash -or $state.status -cnotin @('finalized-committed','finalized-rolled-back')){throw 'No matching finalized protected transaction.'}
                if($p.service.sid -cnotmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$' -or $p.payloadManifestHash -cnotmatch '^[0-9a-f]{64}$'){throw 'Invalid protected plan identity.'}
                if(@($tasks | Where-Object TaskName -ceq ('MoonRoad-InstallerUser-'+$id)).Count){throw 'Original-user task remains.'}
                if(Test-Path -LiteralPath (Join-Path $pf ('MoonRoad-System\Runtime\user-'+$id))){throw 'Original-user runtime still active.'}
                $sid=if($isUser){[string]$p.service.sid}else{''}
                $items=@(Get-MrRetirementTree $r.FullName $sid)
                $manifest=Join-Path $r.FullName 'MoonRoadPayloadManifest.json';Assert-MrRetirementObject $manifest $false $sid
                if((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash -ine $p.payloadManifestHash){throw 'Runtime manifest is not bound to the protected plan.'}
                # Preserve native installer diagnostics for both commit and rollback.
                # A verified runtime is never the authority for further installation.
                $log=Join-Path $r.FullName 'inner-setup.log'
                if(!$isUser -and (Test-Path -LiteralPath $log)){
                    Assert-MrRetirementObject $log $false
                    $logTarget=Join-Path $base ('runtime-log-'+$id+'.log')
                    if(!(Test-Path -LiteralPath $logTarget)){
                        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
                        $src=[IO.File]::Open($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
                        try{$dst=[IO.FileStream]::new($logTarget,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,65536,[IO.FileOptions]::WriteThrough,$acl);try{$src.CopyTo($dst);$dst.Flush($true)}finally{$dst.Dispose()}}finally{$src.Dispose()}
                    }
                    Assert-MrProtectedObject $logTarget $false
                    if((Get-FileHash -LiteralPath $logTarget).Hash -ine (Get-FileHash -LiteralPath $log).Hash){throw 'Archived log differs; retain runtime.'}
                }
                # Keep the manifest until last so a partially deleted tree remains identifiable.
                $ordered=@($items | Where-Object {$_.path -ine $manifest -and !$_.root})+@($items | Where-Object {$_.path -ieq $manifest})+@($items | Where-Object root)
                foreach($entry in $ordered){
                    Assert-MrRetirementObject $entry.path $entry.directory $sid $entry.root
                    if($entry.directory){[IO.Directory]::Delete($entry.path,$false)}else{[IO.File]::Delete($entry.path)}
                }
                Write-Host ('MoonRoad: removed finalized runtime '+$r.Name)
            }catch{Write-Warning ('MoonRoad: runtime retained '+$r.Name+' ('+$_.Exception.Message+')')}
        }
    }finally{$lock.Dispose()}
}
# InstallerFinal: retire only the verified predecessor chain of a committed update.
# Keep its receipt, journal and a protected archive for acceptance/recovery.
function Get-MrRetirementReceipt([string]$Base,[string]$Id,[string]$Sid){
    if($Id -cnotmatch '^[0-9a-f]{32}$'){throw 'Invalid receipt identity.'}
    $history=Join-Path $Base ('history-'+$Id);Assert-MrProtectedObject $history $true
    $planFile=Join-Path $history 'plan.json';Assert-MrProtectedObject $planFile $false
    $receiptFile=Join-Path $Base ('app-committed-'+$Id+'.json');Assert-MrProtectedObject $receiptFile $false
    if((Get-Item -LiteralPath $planFile).Length -gt 1048576 -or (Get-Item -LiteralPath $receiptFile).Length -gt 1048576){throw 'Retirement evidence too large.'}
    $j=Read-MrProtectedJournal (Join-Path $history 'journal')
    $p=Get-Content -LiteralPath $planFile -Raw | ConvertFrom-Json
    $r=Get-Content -LiteralPath $receiptFile -Raw | ConvertFrom-Json
    if($j.status -cne 'finalized-committed' -or $j.id -cne $Id -or $p.id -cne $Id -or $r.id -cne $Id -or $r.planHash -cne $j.planHash -or (Get-FileHash -LiteralPath $planFile -Algorithm SHA256).Hash -ine $j.planHash -or $p.service.sid -cne $Sid -or $r.sid -cne $Sid -or $r.root -ine $p.registration.newApp){throw 'Retirement evidence is not bound to the committed installation.'}
    return @{plan=$p;receipt=$r}
}
function Assert-MrSupersededTree([string]$Root,$Receipt){
    Assert-MrRetirementObject $Root $true 'S-1-5-32-545' $true
    if($Receipt.path -inotmatch ('^'+[regex]::Escape($Root)+'\\unins[0-9]{3}\.exe$') -or $Receipt.sha256 -cnotmatch '^[0-9a-f]{64}$'){throw 'Unexpected native uninstaller identity.'}
    $map=@{}
    foreach($e in @($Receipt.uninstallTree)){
        if($e.relative -cnotmatch '^(unins[0-9]{3}\.(exe|dat|msg)|Uninstall\.exe|MoonRoad-Uninstall\.exe|MoonRoadRemovalWorker\.ps1)$' -or $e.sha256 -cnotmatch '^[0-9a-f]{64}$' -or $map.ContainsKey([string]$e.relative)){throw 'Unexpected retirement record.'}
        $map[[string]$e.relative]=$e
    }
    $items=@(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop)
    if(!$items.Count -or $items.Count -ne $map.Count){throw 'Uninstaller tree differs from receipt.'}
    foreach($f in $items){
        Assert-MrRetirementObject $f.FullName $false 'S-1-5-32-545'
        if(!$map.ContainsKey($f.Name) -or $f.Length -ne $map[$f.Name].length -or (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash -ine $map[$f.Name].sha256){throw 'Uninstaller content differs from receipt.'}
    }
    if(!$map.ContainsKey([IO.Path]::GetFileName($Receipt.path)) -or (Get-FileHash -LiteralPath $Receipt.path -Algorithm SHA256).Hash -ine $Receipt.sha256){throw 'Native uninstaller digest differs.'}
}
function Invoke-MrSupersededUninstallerRetirement {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$CurrentId,[Parameter(Mandatory)][string]$Sid)
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($identity)
    if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Elevated Windows PowerShell x64 required.'}
    $pf=[Environment]::GetFolderPath('ProgramFiles');$base=Join-Path $pf 'MoonRoad-System\Installer'
    for($a=[IO.DirectoryInfo]::new($pf);$null -ne $a;$a=$a.Parent){if(!$a.Exists -or ($a.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected Program Files ancestor.'}}
    Assert-MrProtectedObject $base $true;$lockPath=Join-Path $base 'transaction.lock';Assert-MrProtectedObject $lockPath $false
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try{
        if(Test-Path -LiteralPath (Join-Path $base 'active')){throw 'Active installation transaction.'}
        $current=Get-MrRetirementReceipt $base $CurrentId $Sid
        if($current.plan.mode -cne 'update'){return}
        $currentRoot=Join-Path $pf ('MoonRoad-System\Uninstall\'+$CurrentId)
        $newFront=Join-Path $currentRoot 'MoonRoad-Uninstall.exe'
        if($current.receipt.frontendPath -ine $newFront -or $current.receipt.frontendHash -cnotmatch '^[0-9a-f]{64}$'){throw 'Current uninstaller receipt differs.'}
        Assert-MrSupersededTree $currentRoot $current.receipt
        if((Get-FileHash -LiteralPath $newFront -Algorithm SHA256).Hash -ine $current.receipt.frontendHash){throw 'Current frontend digest differs.'}
        $hklm=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
        try{
            $key=$hklm.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1')
            if($null -eq $key){throw 'Current registration missing.'}
            try{if($key.GetValue('DisplayName') -cne 'MoonRoad' -or $key.GetValue('UninstallString') -ine ('"'+$newFront+'"') -or ([string]$key.GetValue('InstallLocation')).TrimEnd('\') -ine $current.receipt.root -or $key.GetValue('MoonRoadNativeUninstaller') -ine $current.receipt.path -or $key.GetValue('MoonRoadNativeUninstallerSha256') -cne $current.receipt.sha256){throw 'Current registration differs from committed receipt.'}}finally{$key.Dispose()}
        }finally{$hklm.Dispose()}
        $visited=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$visited.Add($CurrentId);$successor=$current
        while($successor.plan.mode -ceq 'update'){
            $oldId=[string]$successor.plan.previousAppId
            if($oldId -cnotmatch '^[0-9a-f]{32}$' -or !$visited.Add($oldId) -or $visited.Count -gt 64){throw 'Unexpected or excessive predecessor chain.'}
            $oldRoot=Join-Path $pf ('MoonRoad-System\Uninstall\'+$oldId)
            $old=Get-MrRetirementReceipt $base $oldId $Sid
            if($old.receipt.root -ine $successor.receipt.root -or $old.receipt.bridgeHash -cne $successor.plan.previousBridgeHash -or $old.receipt.serviceHash -cne $successor.plan.service.legacyHash){throw 'Predecessor receipt differs from committed update plan.'}
            $successor=$old
            if(!(Test-Path -LiteralPath $oldRoot)){continue}
            Assert-MrSupersededTree $oldRoot $old.receipt
            foreach($task in @(Get-ScheduledTask -ErrorAction Stop)){
                foreach($action in @($task.Actions)){
                    if($null -eq $action){continue}
                    foreach($prop in @('Execute','Arguments','WorkingDirectory')){
                        $v=$action.PSObject.Properties[$prop]
                        if($null -ne $v -and ([string]$v.Value).IndexOf($oldRoot,[StringComparison]::OrdinalIgnoreCase) -ge 0){throw 'A scheduled task still references the predecessor.'}
                    }
                }
            }
            foreach($process in @(Get-CimInstance Win32_Process -ErrorAction Stop)){
                foreach($v in @($process.ExecutablePath,$process.CommandLine)){if($v -and ([string]$v).IndexOf($oldRoot,[StringComparison]::OrdinalIgnoreCase) -ge 0){throw 'A process still references the predecessor.'}}
            }
            $archive=Join-Path $base ('retired-uninstaller-'+$oldId)
            if(Test-Path -LiteralPath $archive){throw 'Predecessor archive already exists.'}
            Assert-MrSupersededTree $oldRoot $old.receipt
            [IO.Directory]::Move($oldRoot,$archive)
            Assert-MrRetirementObject $archive $true 'S-1-5-32-545' $true
            Write-Host ('PASS: SUPERSEDED UNINSTALLER ARCHIVED '+$oldId)
        }
    }finally{$lock.Dispose()}
}
Export-ModuleMember -Function Invoke-MrRuntimeRetirement,Invoke-MrSupersededUninstallerRetirement
