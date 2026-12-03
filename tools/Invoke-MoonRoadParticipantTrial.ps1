# Developer-only reversible service participant integration. No commit mode.
[CmdletBinding()]
param([ValidateSet('Preflight','AutoTrial','RejectTrial')][string]$Mode='Preflight', [string]$Bundle,[string]$ServiceHash,[string]$BridgeHash,[string]$PipeId)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$requestedMode=$Mode
$env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
try {
    . (Join-Path $PSScriptRoot 'Install-MoonRoadServiceParticipant.ps1') -Mode Library -Bundle $Bundle -ServiceHash $ServiceHash -BridgeHash $BridgeHash -PipeId $PipeId
    InstallService-Preflight
    if($requestedMode -eq 'Preflight'){exit 0}
function Read-PipeByte($Pipe,[int]$TimeoutMs){
    $buf=New-Object byte[] 1
    $ar=$Pipe.BeginRead($buf,0,1,$null,$null)
    try{
        Require ($ar.AsyncWaitHandle.WaitOne($TimeoutMs)) 'IPC acknowledgement timed out.'
        Require ($Pipe.EndRead($ar) -eq 1) 'IPC channel closed.'
        return [int]$buf[0]
    }finally{$ar.AsyncWaitHandle.Close()}
}
function New-AuditPipe([string]$Sid){
    Require ($PipeId -cmatch '^[0-9a-f]{32}$') 'Invalid trial channel ID.'
    $acl=[IO.Pipes.PipeSecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    foreach($entry in @($systemSid,$adminSid,$Sid)){
        $identity=[Security.Principal.SecurityIdentifier]::new($entry)
        $rights=[IO.Pipes.PipeAccessRights]::ReadWrite
        if($entry -ne $Sid){$rights=[IO.Pipes.PipeAccessRights]::FullControl}
        $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new($identity,$rights,[Security.AccessControl.AccessControlType]::Allow))
    }
    return [IO.Pipes.NamedPipeServerStream]::new(('MoonRoad.MR06C6E3.'+$PipeId),[IO.Pipes.PipeDirection]::InOut,1,[IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous,256,256,$acl)
}
    $sid=Get-OldSid
    $pipe=New-AuditPipe $sid
    $attempted=$false;$completed=$false;$rejected=$false
    try {
        $wait=$pipe.BeginWaitForConnection($null,$null)
        try{Require ($wait.AsyncWaitHandle.WaitOne(120000)) 'Audit client connection timeout.';$pipe.EndWaitForConnection($wait)}finally{$wait.AsyncWaitHandle.Close()}
        Require ((Read-PipeByte $pipe 15000) -eq 72) 'Legacy audit not acknowledged.'
        $peer=[Security.Principal.NTAccount]::new($pipe.GetImpersonationUserName())
        Require ($peer.Translate([Security.Principal.SecurityIdentifier]).Value -eq $sid) 'Unexpected peer SID.'
        $attempted=$true
        Prepare-InstallService
        try {
            Publish-InstallService {
                param($expectedSid)
                Require ($expectedSid -eq $sid) 'SID changed.'
                $pipe.WriteByte(82);$pipe.Flush()
                $reply=Read-PipeByte $pipe 300000
                if($reply -eq 70 -and $requestedMode -eq 'RejectTrial'){throw 'MR_EXPECTED_REJECT'}
                Require ($reply -eq 80 -and $requestedMode -eq 'AutoTrial') 'IPC audit rejected.'
                return $true
            }
            Confirm-InstallService
            $completed=$true
        }catch{if($_.Exception.Message -ne 'MR_EXPECTED_REJECT'){throw};$rejected=$true;Write-Output 'PASS: injected IPC rejection blocked promotion'}
    }finally{
        try {
            if($attempted -and (Test-Path -LiteralPath $installJournalRoot)){
                Undo-InstallService
                Finish-InstallServiceRollback
            }
        }finally{$pipe.Dispose()}
    }
    Require (($completed -and $requestedMode -eq 'AutoTrial') -or ($rejected -and $requestedMode -eq 'RejectTrial')) 'Unexpected trial outcome.'
    Service-Audit
    Write-Output 'PASS: MR-06C6E.3 SERVICE PARTICIPANT TRIAL AND ROLLBACK'
    exit 0
}catch{Write-Error ('MR-06C6E.3: '+$_.Exception.Message) -ErrorAction Continue;exit 1}
