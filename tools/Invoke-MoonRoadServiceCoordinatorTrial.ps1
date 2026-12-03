# MR-06C6E.7B2 developer-only protected child coordinator. No permanent commit.
[CmdletBinding()]
param([ValidateSet('Preflight','AutoTrial','RejectTrial','Recover')][string]$Mode='Preflight', [string]$Bundle,[string]$ServiceHash,[string]$BridgeHash,[string]$PipeId)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$requestedMode=$Mode
$env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
$lock=$null;$pipe=$null;$workspace=$null
try {
    . (Join-Path $PSScriptRoot 'Install-MoonRoadServiceParticipant.ps1') -Mode Library -Bundle $Bundle -ServiceHash $ServiceHash -BridgeHash $BridgeHash -PipeId $PipeId
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadServiceTrialJournal.psm1') -Force -ErrorAction Stop
    $base=Join-Path $pf 'MoonRoad-ServiceCoordinator'
    $workspace=Join-Path $base 'active'
    $events=Join-Path $workspace 'events'
    $planFile=Join-Path $workspace 'plan.json'
    $lockFile=Join-Path $base 'transaction.lock'
    $utf8=[Text.UTF8Encoding]::new($false,$true)
    function New-C7File([string]$Path,[byte[]]$Bytes){
        $acl=[Security.AccessControl.FileSecurity]::new()
        $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
        $f=[IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$acl)
        try{$f.Write($Bytes,0,$Bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
        Assert-Protected $Path $false
    }
    function Read-C7State {
        Assert-Protected $base $true;Assert-Protected $workspace $true
        Assert-Entries $workspace @('plan.json','events')
        Assert-Protected $planFile $false;Assert-Protected $events $true
        foreach($item in @(Get-ChildItem -LiteralPath $events -Force)){Assert-Protected $item.FullName $false}
        $bytes=[IO.File]::ReadAllBytes($planFile)
        Require ($bytes.Length -gt 0 -and $bytes.Length -le 16384) 'Invalid protected plan length.'
        $p=ConvertFrom-Json -InputObject ($utf8.GetString($bytes))
        Require (@($p.PSObject.Properties).Count -eq 6 -and $p.version -eq 1 -and $p.id -cmatch '^[0-9a-f]{32}$' -and $p.sid -match '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$' -and $p.legacyHash -cmatch '^[0-9a-f]{64}$' -and $p.newHash -cmatch '^[0-9a-f]{64}$') 'Invalid protected service plan.'
        Require ($p.newHash -ieq $ServiceHash) 'Recovery must use the original service payload.'
        Require ($p.legacyApp -ceq (Get-LegacyInstall)) 'Legacy installation path changed.'
        $d=Hash-Bytes $bytes
        $s=Read-MrServiceTrialJournal $events
        if($s.status -cne 'new'){Require ($s.id -ceq $p.id -and $s.planHash -ceq $d) 'Service plan is not bound to journal.'}
        return @{plan=$p;digest=$d;state=$s}
    }
    function Add-C7Event([string]$Event,[string]$Step=''){
        $c=Read-C7State
        $null=Add-MrServiceTrialEvent -Directory $events -Id $c.plan.id -PlanHash $c.digest -Event $Event -Step $Step
    }
    function Assert-C7Participant($p){
        $j=Read-InstallJournal
        Require ($j.sid -ceq $p.sid -and $j.hash -ceq $p.newHash -and $j.legacyHash -ceq $p.legacyHash -and $j.legacyApp -ceq $p.legacyApp) 'Protected participant receipt differs from service plan.'
    }
    function Assert-C7Restored($p){
        Require (!(Test-Path -LiteralPath $installJournalRoot)) 'Participant journal remains.'
        Service-Audit
        Require ((Get-OldSid) -ceq $p.sid) 'Restored SID differs.'
        Require ((Get-FileHash -LiteralPath $oldExe -Algorithm SHA256).Hash -ieq $p.legacyHash) 'Restored legacy binary differs.'
    }
    function Complete-C7Rollback {
        $c=Read-C7State;$p=$c.plan;$s=$c.state
        Require ($s.status -in @('active','rolling-back','rolled-back','finalized-rolled-back')) 'Ambiguous service trial state; retain evidence.'
        if($s.status -ceq 'active'){Add-C7Event 'rollback';$s=(Read-C7State).state}
        if($s.status -ceq 'rolling-back'){
            if($s.attempted.Count -eq 1 -and $s.undone.Count -eq 0){
                if($s.undoPending -ceq ''){Add-C7Event 'undo-intent' 'service'}
                if(Test-Path -LiteralPath $installJournalRoot){Assert-C7Participant $p;Undo-InstallService}
                else{Assert-C7Restored $p}
                Add-C7Event 'undo-done' 'service'
            }
            Add-C7Event 'rolled-back';$s=(Read-C7State).state
        }
        if($s.status -ceq 'rolled-back'){
            if(Test-Path -LiteralPath $installJournalRoot){
                Require ($s.attempted.Count -eq 1 -and $s.undone.Count -eq 1) 'Unexpected participant journal.'
                Assert-C7Participant $p;Finish-InstallServiceRollback
            }
            Assert-C7Restored $p
            Add-C7Event 'finalized';$s=(Read-C7State).state
        }
        Require ($s.status -ceq 'finalized-rolled-back') 'Rollback not finalized.'
        Assert-C7Restored $p
        $history=Join-Path $base ('history-'+$p.id)
        Require (!(Test-Path -LiteralPath $history)) 'History destination exists.'
        [IO.Directory]::Move($workspace,$history)
        Write-Output 'PASS: MR-06C6E.7B2 PROTECTED ROLLBACK FINALIZED'
    }
    function Read-PipeByte($Pipe,[int]$TimeoutMs){
        $buf=New-Object byte[] 1;$ar=$Pipe.BeginRead($buf,0,1,$null,$null)
        try{Require ($ar.AsyncWaitHandle.WaitOne($TimeoutMs)) 'IPC acknowledgement timed out.';Require ($Pipe.EndRead($ar) -eq 1) 'IPC channel closed.';return [int]$buf[0]}finally{$ar.AsyncWaitHandle.Close()}
    }
    function New-AuditPipe([string]$Sid){
        Require ($PipeId -cmatch '^[0-9a-f]{32}$') 'Invalid trial channel ID.'
        $acl=[IO.Pipes.PipeSecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        foreach($entry in @($systemSid,$adminSid,$Sid)){
            $identity=[Security.Principal.SecurityIdentifier]::new($entry)
            $rights=[IO.Pipes.PipeAccessRights]::ReadWrite
            if($entry -ne $Sid){$rights=[IO.Pipes.PipeAccessRights]::FullControl}
            $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new($identity,$rights,[Security.AccessControl.AccessControlType]::Allow))
        }
        return [IO.Pipes.NamedPipeServerStream]::new(('MoonRoad.MR06C6E7B2.'+$PipeId),[IO.Pipes.PipeDirection]::InOut,1,[IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous,256,256,$acl)
    }
    # Preflight remains read-only. Actual trial/recovery is serialized using a fixed protected lock.
    if($requestedMode -eq 'Preflight'){
        if(Test-Path -LiteralPath $base){Assert-Protected $base $true;Require (!(Test-Path -LiteralPath $workspace)) 'Previous protected transaction exists.'}
        InstallService-Preflight
        Write-Output 'PASS: MR-06C6E.7B2 SERVICE COORDINATOR PREFLIGHT'
        exit 0
    }
    if(!(Test-Path -LiteralPath $base)){
        Require ($requestedMode -ne 'Recover') 'No protected coordinator state.'
        New-PrivateDir $base
        New-C7File $lockFile ([byte[]]@())
    }
    Assert-Protected $base $true;Assert-Protected $lockFile $false
    $lock=[IO.File]::Open($lockFile,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    if($requestedMode -eq 'Recover'){
        Require (Test-Path -LiteralPath $workspace) 'No active protected transaction.'
        Assert-ClientsClosed;Complete-C7Rollback
        Write-Output 'PASS: MR-06C6E.7B2 SERVICE COORDINATOR RECOVERED'
        exit 0
    }
    Require (!(Test-Path -LiteralPath $workspace)) 'Previous protected transaction exists; do not start a new trial.'
    InstallService-Preflight
    $sid=Get-OldSid;$pipe=New-AuditPipe $sid
    $wait=$pipe.BeginWaitForConnection($null,$null)
    try{Require ($wait.AsyncWaitHandle.WaitOne(120000)) 'Audit client connection timeout.';$pipe.EndWaitForConnection($wait)}finally{$wait.AsyncWaitHandle.Close()}
    Require ((Read-PipeByte $pipe 15000) -eq 72) 'Legacy audit not acknowledged.'
    $peer=[Security.Principal.NTAccount]::new($pipe.GetImpersonationUserName())
    Require ($peer.Translate([Security.Principal.SecurityIdentifier]).Value -eq $sid) 'Unexpected peer SID.'
    InstallService-Preflight
    $p=[ordered]@{version=1;id=[Guid]::NewGuid().ToString('N');sid=$sid;legacyHash=(Get-FileHash -LiteralPath $oldExe -Algorithm SHA256).Hash.ToLowerInvariant();newHash=$ServiceHash.ToLowerInvariant();legacyApp=(Get-LegacyInstall)}
    New-PrivateDir $workspace;New-PrivateDir $events
    New-C7File $planFile ($utf8.GetBytes((ConvertTo-Json -InputObject $p -Compress)))
    Add-C7Event 'begin'
    $completed=$false;$rejected=$false
    try{
        Add-C7Event 'intent' 'service'
        Prepare-InstallService;Assert-C7Participant ((Read-C7State).plan)
        Publish-InstallService {
            param($expectedSid)
            Require ($expectedSid -ceq $sid) 'SID changed.'
            $pipe.WriteByte(82);$pipe.Flush();$reply=Read-PipeByte $pipe 300000
            if($reply -eq 70 -and $requestedMode -eq 'RejectTrial'){throw 'MR_EXPECTED_REJECT'}
            Require ($reply -eq 80 -and $requestedMode -eq 'AutoTrial') 'IPC audit rejected.'
            return $true
        }
        Confirm-InstallService;Add-C7Event 'done' 'service';$completed=$true
        Write-Output 'PASS: MR-06C6E.7B2 PROTECTED SERVICE INTENT COMPLETED'
    }catch{if($_.Exception.Message -cne 'MR_EXPECTED_REJECT'){throw};$rejected=$true;Write-Output 'PASS: MR-06C6E.7B2 IPC REJECTION BLOCKED PROMOTION'}
    finally{Complete-C7Rollback}
    Require (($completed -and $requestedMode -eq 'AutoTrial') -or ($rejected -and $requestedMode -eq 'RejectTrial')) 'Unexpected trial outcome.'
    Write-Output 'PASS: MR-06C6E.7B2 SERVICE COORDINATOR TRIAL AND ROLLBACK'
    exit 0
}catch{
    Write-Error ('MR-06C6E.7B2: '+$_.Exception.Message) -ErrorAction Continue
    if($null -ne $workspace -and (Test-Path -LiteralPath $workspace)){Write-Output 'RECOVERY REQUIRED: protected active transaction retained; do not retry automatically.'}
    exit 1
}finally{if($null -ne $pipe){$pipe.Dispose()};if($null -ne $lock){$lock.Dispose()}}
