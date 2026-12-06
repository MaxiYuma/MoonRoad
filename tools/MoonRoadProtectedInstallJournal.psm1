# MR-08: protected master journal, v1 event format. No SCM, registry or AppData writes.
# Callers must supply a private, pre-created directory and hold the transaction lock.
# An intent without completion means the participant MAY have changed state.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:steps = @('backup','payload','data','service','registration','verify')
$script:utf8 = [Text.UTF8Encoding]::new($false,$true)
function Assert-Mr([bool]$Condition,[string]$Message) { if(!$Condition){throw $Message} }
function Get-MrDigest([byte[]]$Bytes) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant() } finally { $sha.Dispose() }
}
function Assert-MrProtectedObject([string]$Path,[bool]$Directory) {
    try{
        $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        Assert-Mr ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected protected object.'
        $a=Get-Acl -LiteralPath $Path -ErrorAction Stop
        Assert-Mr ($a.AreAccessRulesProtected -and $a.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @('S-1-5-32-544','S-1-5-18')) 'Protected owner or DACL invalid.'
        $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
        Assert-Mr ($rules.Count -eq 2) 'Expected exactly two protected access rules.'
        foreach($sid in @('S-1-5-32-544','S-1-5-18')){
            $r=@($rules | Where-Object {$_.IdentityReference.Value -ceq $sid})
            Assert-Mr ($r.Count -eq 1) 'Protected access identity missing.'
            Assert-Mr ($r[0].AccessControlType -eq 'Allow' -and !$r[0].IsInherited -and $r[0].FileSystemRights -eq [Security.AccessControl.FileSystemRights]::FullControl -and $r[0].PropagationFlags -eq 'None') 'Unexpected protected access rights.'
            $inherit=if($Directory){[Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit}else{[Security.AccessControl.InheritanceFlags]::None}
            Assert-Mr ($r[0].InheritanceFlags -eq $inherit) 'Unexpected protected inheritance.'
        }
    }catch{throw ('Protected object validation failed ['+$Path+']: '+$_.Exception.Message)}
}
function Assert-MrDirectory([string]$Directory) {
    Assert-MrProtectedObject $Directory $true
    $p=[IO.Path]::GetFullPath($Directory)
    while($p){
        $i=Get-Item -LiteralPath $p -Force
        Assert-Mr ($i.PSIsContainer -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Journal path must be a plain directory.'
        $parent=[IO.Directory]::GetParent($p)
        if($null -eq $parent){break};$p=$parent.FullName
    }
}
function New-MrJournalState {
    return @{id='';planHash='';status='new';attempted=@();completed=@();pending='';undoPending='';undone=@();seq=0;lastHash=('0'*64)}
}
function Update-MrJournalState($S,$E) {
    Assert-Mr ($E.version -eq 1 -and $E.seq -eq ($S.seq+1) -and $E.previous -ceq $S.lastHash) 'Journal sequence or hash chain invalid.'
    Assert-Mr ($E.id -cmatch '^[0-9a-f]{32}$' -and $E.planHash -cmatch '^[0-9a-f]{64}$') 'Invalid journal identity.'
    if($S.seq -gt 0){Assert-Mr ($E.id -ceq $S.id -and $E.planHash -ceq $S.planHash) 'Journal identity changed.'}
    switch -CaseSensitive ($E.event) {
        'begin' {
            Assert-Mr ($S.status -eq 'new' -and $E.step -ceq '') 'Invalid begin.'
            $S.id=$E.id;$S.planHash=$E.planHash;$S.status='active'
        }
        'intent' {
            Assert-Mr ($S.status -eq 'active' -and $S.pending -eq '' -and $S.completed.Count -lt $script:steps.Count) 'Invalid participant intent.'
            Assert-Mr ($E.step -ceq $script:steps[$S.completed.Count]) 'Unexpected participant order.'
            $S.attempted+=@($E.step);$S.pending=$E.step
        }
        'done' {
            Assert-Mr ($S.status -eq 'active' -and $S.pending -ne '' -and $E.step -ceq $S.pending) 'Completion without matching intent.'
            $S.completed+=@($E.step);$S.pending=''
        }
        'commit' {
            Assert-Mr ($S.status -eq 'active' -and $E.step -ceq '' -and $S.pending -eq '' -and $S.completed.Count -eq $script:steps.Count) 'Commit refused: participants or verification incomplete.'
            $S.status='committed'
        }
        'rollback' {
            Assert-Mr ($S.status -eq 'active' -and $E.step -ceq '') 'Rollback is not allowed after commit.'
            $S.status='rolling-back'
        }
        'undo-intent' {
            Assert-Mr ($S.status -eq 'rolling-back' -and $S.undoPending -eq '' -and $S.undone.Count -lt $S.attempted.Count) 'Unexpected rollback intent.'
            Assert-Mr ($E.step -ceq $S.attempted[$S.attempted.Count-1-$S.undone.Count]) 'Rollback must follow reverse attempted order.'
            $S.undoPending=$E.step
        }
        'undo-done' {
            Assert-Mr ($S.status -eq 'rolling-back' -and $S.undoPending -ne '' -and $E.step -ceq $S.undoPending) 'Rollback completion without intent.'
            $S.undone+=@($E.step);$S.undoPending=''
        }
        'rolled-back' {
            Assert-Mr ($S.status -eq 'rolling-back' -and $E.step -ceq '' -and $S.undoPending -eq '' -and $S.undone.Count -eq $S.attempted.Count) 'Rollback incomplete.'
            $S.status='rolled-back'
        }
        'finalized' {
            Assert-Mr ($S.status -in @('committed','rolled-back') -and $E.step -ceq '') 'Finalization requires a terminal outcome.'
            $S.status='finalized-'+$S.status
        }
        default { throw 'Unknown journal event.' }
    }
    $S.seq=$E.seq
}
function Read-MrProtectedJournal([string]$Directory) {
    Assert-MrDirectory $Directory
    $s=New-MrJournalState
    $entries=@(Get-ChildItem -LiteralPath $Directory -Force | Sort-Object Name)
    foreach($item in $entries){
        Assert-MrProtectedObject $item.FullName $false
        Assert-Mr (!$item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $item.Name -cmatch '^\d{6}\.json$' -and $item.Length -gt 0 -and $item.Length -le 16384) 'Unexpected or interrupted journal entry; preserve for recovery.'
        Assert-Mr ($item.Name -ceq ('{0:D6}.json' -f ($s.seq+1))) 'Missing journal event.'
        $bytes=[IO.File]::ReadAllBytes($item.FullName)
        $e=ConvertFrom-Json -InputObject ($script:utf8.GetString($bytes))
        Assert-Mr (@($e.PSObject.Properties).Count -eq 7) 'Invalid event schema.'
        Update-MrJournalState $s $e
        $s.lastHash=Get-MrDigest $bytes
    }
    return $s
}
function Add-MrProtectedEvent {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Directory,[Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][string]$PlanHash,[Parameter(Mandatory)][string]$Event,[string]$Step='')
    # The outer coordinator serializes writers across the whole transaction.
    # Atomic rename on the same volume; a stranded .pending fails closed.
    $s=Read-MrProtectedJournal $Directory
    $e=[ordered]@{version=1;seq=($s.seq+1);id=$Id;planHash=$PlanHash;previous=$s.lastHash;event=$Event;step=$Step}
    Update-MrJournalState $s ([pscustomobject]$e)
    $bytes=$script:utf8.GetBytes((ConvertTo-Json -InputObject $e -Compress))
    $target=Join-Path $Directory ('{0:D6}.json' -f $s.seq)
    $temp=$target+'.pending'
    $acl=[Security.AccessControl.FileSecurity]::new()
    $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
    $f=[IO.FileStream]::new($temp,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$acl)
    try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
    [IO.File]::Move($temp,$target)
    $after=Read-MrProtectedJournal $Directory
    Assert-Mr ($after.seq -eq $s.seq -and $after.lastHash -ceq (Get-MrDigest $bytes)) 'Journal readback mismatch.'
    return $after
}
function Get-MrProtectedRecoveryAction([string]$Directory) {
    $s=Read-MrProtectedJournal $Directory
    switch($s.status){
        'new' {'no-transaction'}
        'active' {'rollback-required'}
        'rolling-back' {'rollback-required'}
        'committed' {'finish-commit-only'}
        'rolled-back' {'finish-rollback-only'}
        'finalized-committed' {'none'}
        'finalized-rolled-back' {'none'}
        default {throw 'Unknown state.'}
    }
}
Export-ModuleMember -Function Read-MrProtectedJournal,Add-MrProtectedEvent,Get-MrProtectedRecoveryAction,Assert-MrProtectedObject
