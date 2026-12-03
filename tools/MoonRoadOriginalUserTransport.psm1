# MR-09: fixed-operation, SID-bound local pipe transport. Windows PowerShell 5.1 x64.
# The embedded installer host must stage both workers with verified ACLs/hashes.
# A user acknowledgement is not authority for machine changes or commit.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:utf8=[Text.UTF8Encoding]::new($false,$true)
$script:ops=@('preflight','prepare-data','publish-data','preserve-data','verify-data','verify-service-ipc','undo-data','finish-data-commit','finish-data-rollback','retire-legacy-app','finish-shortcuts','preflight-app','publish-app','verify-app','undo-app','retire-app')
$script:maxFrame=2097152
$script:failureCodes=@('MR_DATA_FAILED','MR_BRIDGE_FAILED','MR_READY_CONFLICT','MR_READY_FAILED','MR_OWNER_BUSY','MR_STATUS_NOT_IDLE','MR_STATUS_DUP_NAME','MR_USER_OPERATION_FAILED','MR_APP_PAYLOAD_FAILED')
function Assert-Mrut([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Get-MrutHash([string]$Text){$sha=[Security.Cryptography.SHA256]::Create();try{return [BitConverter]::ToString($sha.ComputeHash($script:utf8.GetBytes($Text))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}}
function Assert-MrutIdentity([string]$Id,[string]$Sid,[bool]$Elevated){
    Assert-Mrut ($Id -cmatch '^[0-9a-f]{32}$' -and $Sid -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Invalid pipe identity.'
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Assert-Mrut ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop' -and $a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -eq $Elevated) 'Unexpected transport process token.'
    if(!$Elevated){Assert-Mrut ($i.User.Value -ceq $Sid) 'Original user differs.'}
}
function New-MrutSecurity([string]$Sid){
    $acl=[IO.Pipes.PipeSecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
    foreach($s in @('S-1-5-18','S-1-5-32-544',$Sid)){
        $rights=if($s -ceq $Sid){([IO.Pipes.PipeAccessRights]::ReadWrite -bor [IO.Pipes.PipeAccessRights]::ReadPermissions)}else{[IO.Pipes.PipeAccessRights]::FullControl}
        $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new([Security.Principal.SecurityIdentifier]::new($s),$rights,[Security.AccessControl.AccessControlType]::Allow))
    }
    return $acl
}
function Assert-MrutSecurity($Pipe,[string]$Sid){
    $acl=$Pipe.GetAccessControl();$expected=New-MrutSecurity $Sid
    Assert-Mrut ($acl.AreAccessRulesProtected -and $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ceq 'S-1-5-32-544') 'Pipe owner or DACL differs.'
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]));$want=@($expected.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    Assert-Mrut ($rules.Count -eq 3) 'Unexpected pipe access rules.'
    foreach($w in $want){$match=@($rules | Where-Object {$_.IdentityReference.Value -ceq $w.IdentityReference.Value});Assert-Mrut ($match.Count -eq 1 -and $match[0].AccessControlType -eq 'Allow' -and !$match[0].IsInherited -and $match[0].PipeAccessRights -eq $w.PipeAccessRights) 'Pipe access rights differ.'}
}
function Get-MrutRemaining($Clock,[int]$Timeout){$n=$Timeout-$Clock.ElapsedMilliseconds;Assert-Mrut ($n -gt 0) 'Pipe operation timed out.';return [int]$n}
function Read-MrutBytes($Pipe,[int]$Count,$Clock,[int]$Timeout){
    $b=New-Object byte[] $Count;$offset=0
    while($offset -lt $Count){
        $ar=$Pipe.BeginRead($b,$offset,($Count-$offset),$null,$null)
        try{Assert-Mrut ($ar.AsyncWaitHandle.WaitOne((Get-MrutRemaining $Clock $Timeout))) 'Pipe read timed out.';$n=$Pipe.EndRead($ar);Assert-Mrut ($n -gt 0) 'Pipe closed.';$offset+=$n}finally{$ar.AsyncWaitHandle.Close()}
    }
    return ,$b
}
function Read-MrutFrame($Pipe,[int]$Timeout){
    $clock=[Diagnostics.Stopwatch]::StartNew();$header=Read-MrutBytes $Pipe 4 $clock $Timeout;$size=[BitConverter]::ToInt32($header,0)
    Assert-Mrut ($size -gt 0 -and $size -le $script:maxFrame) 'Invalid frame length.'
    $text=$script:utf8.GetString((Read-MrutBytes $Pipe $size $clock $Timeout))
    $frame=ConvertFrom-Json -InputObject $text
    Assert-Mrut ($frame -is [pscustomobject]) 'Invalid frame type.'
    return $frame
}
function Write-MrutFrame($Pipe,$Frame,[int]$Timeout){
    $bytes=$script:utf8.GetBytes((ConvertTo-Json -InputObject $Frame -Depth 6 -Compress))
    Assert-Mrut ($bytes.Length -gt 0 -and $bytes.Length -le $script:maxFrame) 'Invalid outgoing frame length.'
    $packet=New-Object byte[] ($bytes.Length+4);[Array]::Copy([BitConverter]::GetBytes([int]$bytes.Length),0,$packet,0,4);[Array]::Copy($bytes,0,$packet,4,$bytes.Length)
    $ar=$Pipe.BeginWrite($packet,0,$packet.Length,$null,$null)
    try{Assert-Mrut ($ar.AsyncWaitHandle.WaitOne($Timeout)) 'Pipe write timed out.';$Pipe.EndWrite($ar)}finally{$ar.AsyncWaitHandle.Close()}
}
function Assert-MrutFrame($Frame,[string[]]$Names){
    $actual=@($Frame.PSObject.Properties | ForEach-Object Name)
    Assert-Mrut ($actual.Count -eq $Names.Count -and @($actual | Where-Object {$_ -cnotin $Names}).Count -eq 0) 'Unexpected frame schema.'
    Assert-Mrut ($Frame.version -is [ValueType] -and $Frame.version -eq 1) 'Unexpected frame version.'
}
function New-MrOriginalUserServer {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][string]$Sid,[Parameter(Mandatory)][string]$PlanJson,[Parameter(Mandatory)][string]$PlanHash)
    Assert-MrutIdentity $Id $Sid $true
    Assert-Mrut ($PlanHash -cmatch '^[0-9a-f]{64}$' -and (Get-MrutHash $PlanJson) -ceq $PlanHash) 'Plan digest differs.'
    $p=ConvertFrom-Json -InputObject $PlanJson
    Assert-Mrut ($p.id -ceq $Id -and $p.service.sid -ceq $Sid) 'Plan identity differs.'
    $pipe=[IO.Pipes.NamedPipeServerStream]::new(('MoonRoad.MR09.'+$Id),[IO.Pipes.PipeDirection]::InOut,1,[IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous,65536,65536,(New-MrutSecurity $Sid))
    try{Assert-MrutSecurity $pipe $Sid;return @{pipe=$pipe;id=$Id;sid=$Sid;json=$PlanJson;hash=$PlanHash;seq=0;connected=$false;failed=$false;finished=$false}}catch{$pipe.Dispose();throw}
}
function Connect-MrOriginalUserServer {
    [CmdletBinding()]param([Parameter(Mandatory)][hashtable]$Session,[ValidateRange(1000,120000)][int]$Timeout=60000)
    Assert-Mrut (!$Session.connected -and !$Session.failed -and !$Session.finished) 'Unexpected server session state.'
    try{
        $ar=$Session.pipe.BeginWaitForConnection($null,$null)
        try{Assert-Mrut ($ar.AsyncWaitHandle.WaitOne($Timeout)) 'Original-user connection timed out.';$Session.pipe.EndWaitForConnection($ar)}finally{$ar.AsyncWaitHandle.Close()}
        $hello=Read-MrutFrame $Session.pipe 15000;Assert-MrutFrame $hello @('version','type','id')
        Assert-Mrut ($hello.type -ceq 'hello' -and $hello.id -ceq $Session.id) 'Unexpected original-user hello.'
        $peer=[Security.Principal.NTAccount]::new($Session.pipe.GetImpersonationUserName()).Translate([Security.Principal.SecurityIdentifier]).Value
        Assert-Mrut ($peer -ceq $Session.sid) 'Pipe peer SID differs.'
        Write-MrutFrame $Session.pipe ([ordered]@{version=1;type='plan';id=$Session.id;hash=$Session.hash;json=$Session.json}) 15000
        $ack=Read-MrutFrame $Session.pipe 15000;Assert-MrutFrame $ack @('version','type','id','hash')
        Assert-Mrut ($ack.type -ceq 'ready' -and $ack.id -ceq $Session.id -and $ack.hash -ceq $Session.hash) 'Original-user plan not acknowledged.'
        $Session.connected=$true
    }catch{$Session.failed=$true;$Session.pipe.Dispose();throw}
}
function Invoke-MrOriginalUserServerOperation {
    [CmdletBinding()]param([Parameter(Mandatory)][hashtable]$Session,[Parameter(Mandatory)][string]$Operation,[Parameter(Mandatory)][string]$PlanJson)
    Assert-Mrut ($Session.connected -and !$Session.failed -and !$Session.finished -and $Operation -cin $script:ops -and $PlanJson -ceq $Session.json) 'Operation not bound to active session.'
    $Session.seq++
    try{
        Write-MrutFrame $Session.pipe ([ordered]@{version=1;type='call';id=$Session.id;hash=$Session.hash;seq=$Session.seq;op=$Operation}) 15000
        $ack=Read-MrutFrame $Session.pipe 600000;Assert-MrutFrame $ack @('version','type','id','hash','seq','op','ok','code')
        Assert-Mrut ($ack.type -ceq 'result' -and $ack.id -ceq $Session.id -and $ack.hash -ceq $Session.hash -and $ack.seq -eq $Session.seq -and $ack.op -ceq $Operation -and $ack.ok -is [bool] -and (($ack.ok -and $ack.code -ceq 'OK') -or (!$ack.ok -and $ack.code -cin $script:failureCodes))) 'Operation reply differs.'
    }catch{$Session.failed=$true;$Session.pipe.Dispose();throw}
    # A reported operation failure is not a broken transport. Keep the connection
    # available for rollback, which is independently authorized by the master journal.
    Assert-Mrut $ack.ok ('Original-user operation failed: '+$Operation+' ['+$ack.code+']')
    return $true
}
function Close-MrOriginalUserServer {
    [CmdletBinding()]param([Parameter(Mandatory)][hashtable]$Session)
    try{if($Session.connected -and !$Session.failed -and !$Session.finished){Write-MrutFrame $Session.pipe ([ordered]@{version=1;type='close';id=$Session.id;hash=$Session.hash}) 15000}}finally{$Session.finished=$true;$Session.pipe.Dispose()}
}
function Invoke-MrOriginalUserClient {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][string]$Sid,[Parameter(Mandatory)][scriptblock]$OperationHandler)
    Assert-MrutIdentity $Id $Sid $false
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',('MoonRoad.MR09.'+$Id),[IO.Pipes.PipeDirection]::InOut,[IO.Pipes.PipeOptions]::Asynchronous,[Security.Principal.TokenImpersonationLevel]::Identification)
    try{
        $pipe.Connect(60000);Assert-MrutSecurity $pipe $Sid
        Write-MrutFrame $pipe ([ordered]@{version=1;type='hello';id=$Id}) 15000
        $f=Read-MrutFrame $pipe 15000;Assert-MrutFrame $f @('version','type','id','hash','json')
        Assert-Mrut ($f.type -ceq 'plan' -and $f.id -ceq $Id -and $f.json -is [string] -and $f.hash -cmatch '^[0-9a-f]{64}$' -and (Get-MrutHash $f.json) -ceq $f.hash) 'Invalid original-user plan.'
        $json=[string]$f.json;$hash=[string]$f.hash;$p=ConvertFrom-Json -InputObject $json
        Assert-Mrut ($p.id -ceq $Id -and $p.service.sid -ceq $Sid) 'Original-user plan identity differs.'
        Write-MrutFrame $pipe ([ordered]@{version=1;type='ready';id=$Id;hash=$hash}) 15000
        $seq=0
        while($true){
            $f=Read-MrutFrame $pipe 900000
            Assert-Mrut ($f.id -ceq $Id -and $f.hash -ceq $hash) 'Request not bound to plan.'
            if($f.type -ceq 'close'){Assert-MrutFrame $f @('version','type','id','hash');return}
            Assert-MrutFrame $f @('version','type','id','hash','seq','op')
            Assert-Mrut ($f.type -ceq 'call' -and $f.seq -eq ($seq+1) -and $f.op -cin $script:ops) 'Unknown or repeated operation.'
            $seq++;$ok=$false;$code='MR_USER_OPERATION_FAILED'
            try{$result=@(& $OperationHandler ([string]$f.op) $json);$ok=($result.Count -eq 1 -and $result[0] -is [bool] -and $result[0]);if($ok){$code='OK'}}catch{if($_.Exception.Message -cin $script:failureCodes){$code=$_.Exception.Message}}
            Write-MrutFrame $pipe ([ordered]@{version=1;type='result';id=$Id;hash=$hash;seq=$seq;op=$f.op;ok=$ok;code=$code}) 15000
        }
    }finally{$pipe.Dispose()}
}
Export-ModuleMember -Function New-MrOriginalUserServer,Connect-MrOriginalUserServer,Invoke-MrOriginalUserServerOperation,Close-MrOriginalUserServer,Invoke-MrOriginalUserClient
