# MR-08: service adapter for the protected master coordinator. Windows PS 5.1 x64.
# Dot-source ONLY after the original service participant in a protected worker.
# No live entry point; no SCM operations on loading. Caller holds master lock.
if($MyInvocation.InvocationName -ne '.'){throw 'Library must be dot-sourced by the protected installation worker.'}
$script:mrPermanentLibraryRoot=$PSScriptRoot
function Get-MrPermanentServiceContext([string]$PlanJson,[string]$JournalDirectory,[string]$Phase){
    Require (Is-Admin) 'Administrator required.'
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Windows PowerShell 5.1 x64 required.'
    $base=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'MoonRoad-System\Installer'
    $active=Join-Path $base 'active'
    $expected=Join-Path $active 'journal'
    Require ($JournalDirectory -ceq $expected) 'Service adapter requires the active protected master journal.'
    $lib=$script:mrPermanentLibraryRoot
    Assert-Protected $lib $true
    foreach($n in @('MoonRoadProtectedInstallJournal.psm1','MoonRoadPermanentService.ps1','Install-MoonRoadServiceParticipant.ps1')){Assert-Protected (Join-Path $lib $n) $false}
    Import-Module (Join-Path $lib 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
    foreach($d in @($lib,$base,$active,$expected)){Assert-MrProtectedObject $d $true}
    $planFile=Join-Path $active 'plan.json';Assert-MrProtectedObject $planFile $false
    $bytes=[IO.File]::ReadAllBytes($planFile)
    $utf8=[Text.UTF8Encoding]::new($false,$true)
    Require ($bytes.Length -gt 0 -and $bytes.Length -le 1048576 -and $utf8.GetString($bytes) -ceq $PlanJson) 'Master plan differs from protected bytes.'
    $digest=Hash-Bytes $bytes;$p=ConvertFrom-Json -InputObject $PlanJson;$s=Read-MrProtectedJournal $expected
    Require ($p.version -eq 1 -and $p.id -cmatch '^[0-9a-f]{32}$' -and $s.id -ceq $p.id -and $s.planHash -ceq $digest) 'Service plan is not bound to the protected master.'
    $v=$p.service
    Require ($v.sid -match '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$' -and $v.newHash -cmatch '^[0-9a-f]{64}$') 'Invalid service plan.'
    $mode=[string]$p.mode
    switch -CaseSensitive ($mode){
        'migration' {
            Require ($v.legacyApp -match '^[A-Za-z]:\\.+' -and $v.legacyHash -ceq 'f0f2ae7abb8969ebce9fac6616bb4c5078a79b034449efb0f9184137be42aa6b') 'Only the reviewed NovaLink 0.9.9 service is supported.'
        }
        'clean' {Require ([string]::IsNullOrEmpty([string]$v.legacyHash) -and [string]::IsNullOrEmpty([string]$v.legacyApp)) 'Clean service plan contains legacy state.'}
        'update' {Require ($v.legacyHash -cmatch '^[0-9a-f]{64}$' -and $v.legacyApp -ieq $p.registration.newApp) 'Invalid previous MoonRoad service identity.'}
        default {throw 'Unknown service plan mode.'}
    }
    switch($Phase){
        'apply' {Require ($s.status -ceq 'active' -and $s.pending -ceq 'service') 'Service apply requires master service intent.'}
        'verify' {Require ($s.status -ceq 'active' -and $s.pending -ceq 'verify' -and $s.completed -ccontains 'service') 'Service verification requires master verify intent.'}
        'undo' {Require ($s.status -ceq 'rolling-back' -and $s.undoPending -ceq 'service') 'Service undo requires master service undo intent.'}
        'finish-rollback' {Require ($s.status -ceq 'rolled-back' -and $s.undone -ccontains 'service') 'Service rollback finalization refused.'}
        'finish-commit' {Require ($s.status -ceq 'committed' -and $s.completed -ccontains 'service') 'Service retirement requires durable master commit.'}
        default {throw 'Invalid service phase.'}
    }
    return @{plan=$p;mode=$mode;service=$v;digest=$digest;binding=(Join-Path $base ('service-binding-'+$p.id));archive=(Join-Path $base ('service-history-'+$p.id));stage=(Join-Path $pf ('MoonRoad-System\Runtime\service-stage-'+$p.id));previous=(Join-Path $pf ('MoonRoad-System\Runtime\service-previous-'+$p.id))}
}
function Assert-MrPermanentBinding($C){
    Assert-MrProtectedObject $C.binding $true
    Assert-Entries $C.binding @('binding.json')
    $path=Join-Path $C.binding 'binding.json';Assert-MrProtectedObject $path $false
    $b=Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    Require ($b.id -ceq $C.plan.id -and $b.planHash -ceq $C.digest) 'Service binding differs from master.'
}
function Assert-MrPermanentReceipt($C,$J){
    Require ($J.sid -ceq $C.service.sid -and $J.hash -ceq $C.service.newHash -and $J.legacyHash -ceq $C.service.legacyHash -and $J.legacyApp -ceq $C.service.legacyApp) 'Service participant receipt differs from master.'
}
function Assert-MrPermanentRestored($C){
    $j=[pscustomobject]@{sid=$C.service.sid;legacyHash=$C.service.legacyHash;legacyApp=$C.service.legacyApp}
    Check-Registration (Assert-InstallLegacy $j) $oldExe $j.sid
    Require ($null -eq (Get-ServiceRow $newName) -and !(Test-Path -LiteralPath $newRoot)) 'New service state remains; preserve journal.'
}
function Apply-MrPermanentService([string]$PlanJson,[string]$JournalDirectory,[scriptblock]$VerifyOriginalUserIpc){
    $c=Get-MrPermanentServiceContext $PlanJson $JournalDirectory 'apply'
    if($c.mode -cne 'migration'){Invoke-MrNativeServiceApply $c $VerifyOriginalUserIpc;return}
    Require ($null -ne $VerifyOriginalUserIpc) 'Authenticated original-user IPC callback required.'
    Require (!(Test-Path -LiteralPath $c.binding) -and !(Test-Path -LiteralPath $c.archive) -and !(Test-Path -LiteralPath $installJournalRoot)) 'Existing service state; do not adopt.'
    Require (!(Test-Path -LiteralPath (Join-Path $pf 'MoonRoad-ServiceCoordinator\active'))) 'Protected developer trial exists.'
    Require ($ServiceHash -ieq $c.service.newHash -and (Get-OldSid) -ceq $c.service.sid -and (Get-LegacyInstall) -ceq $c.service.legacyApp) 'Live service identity differs from plan.'
    Assert-MrPermanentRestored $c
    InstallService-Preflight | Out-Host
    New-PrivateDir $c.binding
    # Persist a transaction-specific binding BEFORE any service participant mutation.
    Write-Private (Join-Path $c.binding 'binding.json') ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @{id=$c.plan.id;planHash=$c.digest} -Compress)))
    Assert-MrPermanentBinding $c
    Prepare-InstallService | Out-Host
    Assert-MrPermanentReceipt $c (Read-InstallJournal)
    Publish-InstallService $VerifyOriginalUserIpc | Out-Host
    Assert-MrPermanentReceipt $c (Read-InstallJournal)
    Confirm-InstallService | Out-Host
}
function Confirm-MrPermanentService([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrPermanentServiceContext $PlanJson $JournalDirectory 'verify'
    if($c.mode -cne 'migration'){Assert-MrNativeServicePublished $c;return}
    Assert-MrPermanentBinding $c;Assert-MrPermanentReceipt $c (Read-InstallJournal)
    Confirm-InstallService | Out-Host
}
function Undo-MrPermanentService([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrPermanentServiceContext $PlanJson $JournalDirectory 'undo'
    if($c.mode -cne 'migration'){Invoke-MrNativeServiceUndo $c;return}
    if(!(Test-Path -LiteralPath $c.binding)){
        Require (!(Test-Path -LiteralPath $installJournalRoot)) 'Unbound participant journal; preserve for recovery.'
        Assert-MrPermanentRestored $c;return
    }
    # A failed binding write precedes service changes. Only accept empty binding
    # with proven original state; malformed nonempty receipts fail closed.
    Assert-Protected $c.binding $true
    if(@(Get-ChildItem -LiteralPath $c.binding -Force).Count -eq 0){
        Require (!(Test-Path -LiteralPath $installJournalRoot)) 'Unbound service journal.'
        Assert-MrPermanentRestored $c;return
    }
    Assert-MrPermanentBinding $c
    if(Test-Path -LiteralPath $installJournalRoot){
        Assert-Protected $installJournalRoot $true
        if(@(Get-ChildItem -LiteralPath $installJournalRoot -Force).Count -eq 0){Assert-MrPermanentRestored $c;return}
        Assert-MrPermanentReceipt $c (Read-InstallJournal)
        Undo-InstallService | Out-Host
    }
    Assert-MrPermanentRestored $c
}
function Finish-MrPermanentServiceRollback([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrPermanentServiceContext $PlanJson $JournalDirectory 'finish-rollback'
    if($c.mode -cne 'migration'){Assert-MrNativeServiceRestored $c;Require (!(Test-Path -LiteralPath $c.stage) -and !(Test-Path -LiteralPath $c.previous)) 'Service staging remains.';return}
    Assert-MrPermanentRestored $c
    if(Test-Path -LiteralPath $installJournalRoot){
        Assert-MrPermanentBinding $c;Assert-Protected $installJournalRoot $true
        if(@(Get-ChildItem -LiteralPath $installJournalRoot -Force).Count -eq 0){[IO.Directory]::Delete($installJournalRoot,$false)}
        else{Assert-MrPermanentReceipt $c (Read-InstallJournal);Finish-InstallServiceRollback | Out-Host}
    }
    # Retain binding evidence in protected storage. It is transaction-specific.
    Assert-MrPermanentRestored $c
}
# Called ONLY from committed finalization after SCM deletion and receipt archival.
# The old service directory is fixed, administrator-owned, and never an arbitrary app path.
function Test-MrRetiredServiceEntry([string]$Path){
    try{[void][IO.File]::GetAttributes($Path);return $true}
    catch [IO.FileNotFoundException]{return $false}
    catch [IO.DirectoryNotFoundException]{return $false}
}
function Remove-MrCommittedServiceFiles($C,$J){
    Require ($null -eq (Get-ServiceRow $oldName)) 'Legacy service is still registered.'
    Assert-InstallPayload $J;Assert-InstallNetworkClear $J
    Assert-MrProtectedObject $C.archive $true
    $lib=$script:mrPermanentLibraryRoot
    foreach($n in @('MoonRoadLegacyInventory.psm1','NovaLink_0.9.9_PayloadInventory.json')){Assert-MrProtectedObject (Join-Path $lib $n) $false}
    Import-Module (Join-Path $lib 'MoonRoadLegacyInventory.psm1') -ErrorAction Stop
    $m=Get-MrKnownLegacyInventory
    $expectedRoot=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-Service'
    Require ($oldRoot -ceq $expectedRoot) 'Unexpected legacy service root.'
    $parent=[IO.Directory]::GetParent($oldRoot)
    while($null -ne $parent){Assert-Plain $parent.FullName $true;$parent=$parent.Parent}
    $dirs=@($oldRoot,(Join-Path $oldRoot 'core'),(Join-Path $oldRoot 'temp'))
    foreach($d in $dirs){if(Test-MrRetiredServiceEntry $d){Assert-Protected $d $true}}
    $records=@($m.serviceFiles)
    Require ($records.Count -eq 3) 'Incomplete pinned legacy service inventory.'
    foreach($r in $records){
        Require ($r.relative -cin @('NovaLink.Service.exe','core\xray.exe','core\wintun.dll')) 'Unexpected pinned legacy service path.'
        $f=Join-Path $oldRoot ([string]$r.relative)
        if(Test-MrRetiredServiceEntry $f){
            Assert-Protected $f $false
            Require ((Get-Item -LiteralPath $f -Force).Length -eq $r.size -and (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ieq $r.sha256) 'Legacy service file differs; preserve evidence.'
        }
    }
    # Full validation before first removal. No wildcard, recursive delete or ACL change.
    foreach($r in $records){
        $f=Join-Path $oldRoot ([string]$r.relative)
        if(Test-MrRetiredServiceEntry $f){
            Require ($null -eq (Get-ServiceRow $oldName)) 'Legacy service reappeared.'
            Assert-Protected $oldRoot $true;Assert-Protected ([IO.Path]::GetDirectoryName($f)) $true;Assert-Protected $f $false
            Require ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ieq $r.sha256) 'Legacy service file changed; preserve it.'
            [IO.File]::Delete($f)
        }
    }
    foreach($d in @($dirs[2],$dirs[1],$dirs[0])){
        if(Test-MrRetiredServiceEntry $d){
            Assert-Protected $d $true
            if(@(Get-ChildItem -LiteralPath $d -Force -ErrorAction Stop).Count -eq 0){[IO.Directory]::Delete($d,$false)}
        }
    }
    # An unfamiliar entry is deliberately retained. Missing known files allow retry.
    foreach($r in $records){Require (!(Test-MrRetiredServiceEntry (Join-Path $oldRoot ([string]$r.relative)))) 'Known service payload remains.'}
    if(Test-MrRetiredServiceEntry $oldRoot){Write-Warning 'Legacy service directory contains retained entries; no recursive removal.'}
}
function Finish-MrPermanentServiceCommit([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrPermanentServiceContext $PlanJson $JournalDirectory 'finish-commit'
    if($c.mode -cne 'migration'){Invoke-MrNativeServiceFinish $c;return}
    Assert-MrPermanentBinding $c
    Assert-ClientsClosed
    if(Test-Path -LiteralPath $c.archive){
        Require (!(Test-Path -LiteralPath $installJournalRoot)) 'Ambiguous service archive.'
        Assert-Protected $c.archive $true;Assert-Entries $c.archive @('participant.json')
        $f=Join-Path $c.archive 'participant.json';Assert-Protected $f $false
        $j=Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
    }else{$j=Read-InstallJournal}
    Assert-MrPermanentReceipt $c $j
    $new=Get-ServiceRow $newName;Assert-Identity $new $newExe $j.sid 'Auto'
    Require ($new.State -eq 'Running' -and $new.ProcessId -gt 0 -and $new.ExitCode -eq 0) 'New service not healthy; retain legacy evidence.'
    Assert-InstallPayload $j;Assert-InstallNetworkClear $j
    $old=Get-ServiceRow $oldName
    if($null -ne $old){
        Require (!(Test-Path -LiteralPath $c.archive)) 'Legacy service reappeared after retirement.'
        $old=Assert-InstallLegacy $j
        Assert-Identity $old $oldExe $j.sid 'Disabled'
        Require ($old.State -eq 'Stopped' -and $old.ExitCode -eq 0) 'Legacy service is not safely stopped.'
        Invoke-Sc @('delete',$oldName)
        $deadline=[DateTime]::UtcNow.AddSeconds(20)
        while($null -ne (Get-ServiceRow $oldName)){Require ([DateTime]::UtcNow -lt $deadline) 'Legacy registration still exists; retry committed recovery.';Start-Sleep -Milliseconds 500}
    }
    # A crash after SCM delete can replay here: absence is success, never undo.
    # Archive the receipt atomically before legacy binary cleanup; never delete AppData.
    if(!(Test-Path -LiteralPath $c.archive)){[IO.Directory]::Move($installJournalRoot,$c.archive)}
    Assert-Protected $c.archive $true;Assert-Entries $c.archive @('participant.json')
    Assert-Protected (Join-Path $c.archive 'participant.json') $false
    Require (!(Test-Path -LiteralPath $installJournalRoot) -and $null -eq (Get-ServiceRow $oldName)) 'Service retirement incomplete.'
    Remove-MrCommittedServiceFiles $c $j
    Write-Output 'PASS: MR-08 COMMITTED SERVICE REGISTRATION AND KNOWN PAYLOAD RETIRED'
}

# MR-09 draft: clean installation and same-version repair. The only caller is
# the shared phase-gated adapter above. The plan is protected and bound to the
# master journal. No old NovaLink registration is ever touched by these modes.
function Assert-MrNativeServiceNetwork($C){
    Assert-InstallNetworkClear ([pscustomobject]@{legacyApp=[string]$C.plan.registration.newApp})
    Require ($null -eq (Get-ServiceRow $oldName)) 'Unexpected NovaLink service in native installation.'
    Require (@(Get-CimInstance Win32_Service | Where-Object {$_.Name -like 'NovaLink.WS*' -or $_.Name -like 'MoonRoad.WS*'} | Where-Object State -ne 'Stopped').Count -eq 0) 'A developer service is active.'
}
function Get-MrNativeServiceInventory([string]$Digest){
    Require ($Digest -cmatch '^[0-9a-f]{64}$') 'Service digest not bound to plan.'
    return [ordered]@{'MoonRoad.Service.exe'=$Digest;'core\xray.exe'=$hashes['xray.exe'];'core\wintun.dll'=$hashes['wintun.dll']}
}
function Assert-MrNativeServiceLayout([string]$Path,[string]$Digest,[bool]$Complete){
    $inventory=Get-MrNativeServiceInventory $Digest
    if(!(Test-Path -LiteralPath $Path)){Require (!$Complete) 'Service payload absent.';return}
    Assert-Protected $Path $true
    $items=@(Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop)
    Require (@($items | Where-Object {$_.Name -cnotin @('MoonRoad.Service.exe','core','temp')}).Count -eq 0) 'Unrecognized service payload entry.'
    foreach($d in @('core','temp')){
        $dir=Join-Path $Path $d
        if(Test-Path -LiteralPath $dir){
            Assert-Protected $dir $true
            $allowed=if($d -ceq 'core'){@('xray.exe','wintun.dll')}else{@()}
            Require (@(Get-ChildItem -LiteralPath $dir -Force | Where-Object {$_.Name -cnotin $allowed}).Count -eq 0) 'Unexpected service payload contents.'
        }else{Require (!$Complete) 'Service directory absent.'}
    }
    foreach($n in $inventory.Keys){
        $f=Join-Path $Path $n
        if(Test-Path -LiteralPath $f){Assert-Protected $f $false;Require ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ieq $inventory[$n]) 'Unexpected service payload hash.'}
        else{Require (!$Complete) 'Service payload file absent.'}
    }
}
function Remove-MrNativeServiceLayout([string]$Path,[string]$Digest){
    # Only protected, transaction-owned payloads. Validate all before removal.
    if(!(Test-Path -LiteralPath $Path)){return}
    Assert-MrNativeServiceLayout $Path $Digest $false
    $inventory=Get-MrNativeServiceInventory $Digest
    foreach($n in $inventory.Keys){
        $f=Join-Path $Path $n
        if(Test-Path -LiteralPath $f){Assert-Protected $f $false;Require ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ieq $inventory[$n]) 'Service payload changed.';[IO.File]::Delete($f)}
    }
    foreach($d in @((Join-Path $Path 'temp'),(Join-Path $Path 'core'),$Path)){
        if(Test-Path -LiteralPath $d){Assert-Protected $d $true;Assert-Entries $d @();[IO.Directory]::Delete($d,$false)}
    }
}
function Assert-MrNativeServiceRunning($C,[string]$Digest){
    $r=Get-ServiceRow $newName;Assert-Identity $r $newExe $C.service.sid 'Auto'
    Require ($r.State -ceq 'Running' -and $r.ProcessId -gt 0 -and $r.ExitCode -eq 0) 'MoonRoad service is not healthy.'
    Assert-MrNativeServiceLayout $newRoot $Digest $true
    Assert-MrNativeServiceNetwork $C
}
function Assert-MrNativeServiceRestored($C){
    Assert-MrNativeServiceNetwork $C
    if($C.mode -ceq 'clean'){
        Require ($null -eq (Get-ServiceRow $newName) -and !(Test-Path -LiteralPath $newRoot)) 'Clean service baseline not restored.'
    }else{Assert-MrNativeServiceRunning $C $C.service.legacyHash}
}
function Assert-MrNativeServicePublished($C){
    Assert-MrPermanentBinding $C
    Require (!(Test-Path -LiteralPath $C.stage)) 'Unexpected service staging directory.'
    Assert-MrNativeServiceRunning $C $C.service.newHash
    # During verify a repair must retain the previous payload. Committed
    # finalization uses its own check, permitting partial retirement on replay.
    if($C.mode -ceq 'update'){Assert-MrNativeServiceLayout $C.previous $C.service.legacyHash $true}
    else{Require (!(Test-Path -LiteralPath $C.previous)) 'Unexpected previous service directory.'}
}
function Stop-MrNativeService($C){
    $r=Get-ServiceRow $newName
    Require ($null -ne $r -and $r.StartMode -in @('Auto','Manual','Disabled')) 'Unexpected service identity during stop.'
    Assert-Identity $r $newExe $C.service.sid $r.StartMode
    if($r.StartMode -ne 'Disabled'){Invoke-Sc @('config',$newName,'start=','disabled')}
    $r=Get-ServiceRow $newName;Assert-Identity $r $newExe $C.service.sid 'Disabled'
    if($r.State -eq 'Stop Pending'){Wait-State $newName 'Stopped'}
    elseif($r.State -ne 'Stopped'){Invoke-Sc @('stop',$newName);Wait-State $newName 'Stopped'}
    else{Require ($r.ExitCode -eq 0) 'Service stop reported an error.'}
    Assert-MrNativeServiceNetwork $C
}
function Start-MrNativePrevious($C){
    Assert-MrNativeServiceLayout $newRoot $C.service.legacyHash $true
    $r=Get-ServiceRow $newName
    Require ($null -ne $r -and $r.StartMode -in @('Auto','Manual','Disabled') -and $r.State -in @('Running','Stopped') -and $r.ExitCode -eq 0) 'Unexpected previous service state.'
    Assert-Identity $r $newExe $C.service.sid $r.StartMode
    if($r.StartMode -ne 'Auto'){Invoke-Sc @('config',$newName,'start=','auto')}
    if($r.State -ne 'Running'){Invoke-Sc @('start',$newName);Wait-State $newName 'Running'}
    Assert-MrNativeServiceRestored $C
}
function Invoke-MrNativeServiceApply($C,[scriptblock]$VerifyOriginalUserIpc){
    Require ($null -ne $VerifyOriginalUserIpc -and $ServiceHash -ieq $C.service.newHash) 'Trusted IPC callback and matching payload required.'
    foreach($d in @($C.binding,$C.archive,$C.stage,$C.previous,$installJournalRoot,$journalRoot,(Join-Path $pf 'MoonRoad-ServiceCoordinator\active'))){Require (!(Test-Path -LiteralPath $d)) 'Pending or unowned service state.'}
    Assert-MrNativeServiceRestored $C
    $payload=Get-Payload
    # A binding must precede all changes to service payload and SCM.
    New-PrivateDir $C.binding
    Write-Private (Join-Path $C.binding 'binding.json') ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @{id=$C.plan.id;planHash=$C.digest} -Compress)))
    Assert-MrPermanentBinding $C
    New-PrivateDir $C.stage;New-PrivateDir (Join-Path $C.stage 'core');New-PrivateDir (Join-Path $C.stage 'temp')
    Write-Private (Join-Path $C.stage 'MoonRoad.Service.exe') $payload['MoonRoad.Service.exe']
    foreach($n in $hashes.Keys){Write-Private (Join-Path $C.stage ('core\'+$n)) $payload[$n]}
    Assert-MrNativeServiceLayout $C.stage $C.service.newHash $true
    Assert-MrNativeServiceRestored $C
    if($C.mode -ceq 'update'){
        Stop-MrNativeService $C
        Assert-MrNativeServiceLayout $newRoot $C.service.legacyHash $true
        [IO.Directory]::Move($newRoot,$C.previous)
        Assert-MrNativeServiceLayout $C.previous $C.service.legacyHash $true
    }
    [IO.Directory]::Move($C.stage,$newRoot)
    Assert-MrNativeServiceLayout $newRoot $C.service.newHash $true
    if($C.mode -ceq 'clean'){
        Require ($null -eq (Get-ServiceRow $newName)) 'Unexpected service appeared.'
        New-Service -Name $newName -BinaryPathName ('"'+$newExe+'" '+$C.service.sid) -DisplayName 'MoonRoad Service' -StartupType Manual | Out-Null
    }else{Invoke-Sc @('config',$newName,'start=','demand')}
    Assert-Identity (Get-ServiceRow $newName) $newExe $C.service.sid 'Manual'
    Invoke-Sc @('start',$newName);Wait-State $newName 'Running'
    $ack=@(& $VerifyOriginalUserIpc $C.service.sid)
    Require ($ack.Count -eq 1 -and $ack[0] -is [bool] -and $ack[0]) 'Authenticated IPC acknowledgement missing.'
    Assert-MrNativeServiceNetwork $C
    $r=Get-ServiceRow $newName;Assert-Identity $r $newExe $C.service.sid 'Manual'
    Require ($r.State -ceq 'Running' -and $r.ExitCode -eq 0) 'MoonRoad service did not remain healthy.'
    Invoke-Sc @('config',$newName,'start=','auto')
    Assert-MrNativeServicePublished $C
}
function Invoke-MrNativeServiceUndo($C){
    Assert-MrNativeServiceNetwork $C
    if(!(Test-Path -LiteralPath $C.binding)){
        Require (!(Test-Path -LiteralPath $C.stage) -and !(Test-Path -LiteralPath $C.previous)) 'Unbound service staging.'
        Assert-MrNativeServiceRestored $C;return
    }
    Assert-Protected $C.binding $true
    if(@(Get-ChildItem -LiteralPath $C.binding -Force).Count -eq 0){
        Require (!(Test-Path -LiteralPath $C.stage) -and !(Test-Path -LiteralPath $C.previous)) 'Unbound service staging.'
        Assert-MrNativeServiceRestored $C;return
    }
    Assert-MrPermanentBinding $C
    Assert-MrNativeServiceLayout $C.stage $C.service.newHash $false
    if($C.mode -ceq 'clean'){
        Require (!(Test-Path -LiteralPath $C.previous)) 'Unexpected previous service directory.'
        Assert-MrNativeServiceLayout $newRoot $C.service.newHash $false
        if($null -ne (Get-ServiceRow $newName)){
            Assert-MrNativeServiceLayout $newRoot $C.service.newHash $true
            Stop-MrNativeService $C
            Invoke-Sc @('delete',$newName)
            $deadline=[DateTime]::UtcNow.AddSeconds(20)
            while($null -ne (Get-ServiceRow $newName)){Require ([DateTime]::UtcNow -lt $deadline) 'Service registration still exists.';Start-Sleep -Milliseconds 500}
        }
        Remove-MrNativeServiceLayout $newRoot $C.service.newHash
    }else{
        if(Test-Path -LiteralPath $C.previous){
            Assert-MrNativeServiceLayout $C.previous $C.service.legacyHash $true
            Assert-MrNativeServiceLayout $newRoot $C.service.newHash $false
            Stop-MrNativeService $C
            Remove-MrNativeServiceLayout $newRoot $C.service.newHash
            [IO.Directory]::Move($C.previous,$newRoot)
        }
        # If interrupted after restoring the old directory, this also replays.
        Start-MrNativePrevious $C
    }
    Remove-MrNativeServiceLayout $C.stage $C.service.newHash
    Assert-MrNativeServiceRestored $C
}
function Invoke-MrNativeServiceFinish($C){
    Assert-MrPermanentBinding $C
    Require (!(Test-Path -LiteralPath $C.stage)) 'Unexpected service staging directory.'
    Assert-MrNativeServiceRunning $C $C.service.newHash
    if($C.mode -ceq 'update'){Remove-MrNativeServiceLayout $C.previous $C.service.legacyHash}
    else{Require (!(Test-Path -LiteralPath $C.previous)) 'Unexpected previous service directory.'}
    Assert-MrNativeServiceRunning $C $C.service.newHash
}
