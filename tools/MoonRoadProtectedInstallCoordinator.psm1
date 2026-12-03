# MR-08: protected production orchestration library. No executable entry point.
# Callbacks must be trusted, terminating on failure, verified and idempotent.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
$script:steps = @('backup','payload','data','service','registration','verify')
$script:utf8 = [Text.UTF8Encoding]::new($false,$true)
function Require-Mrc([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Assert-MrcPlain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Require-Mrc ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected file type or reparse point.'
    $p=[IO.Directory]::GetParent($i.FullName)
    while($null -ne $p){
        $i=Get-Item -LiteralPath $p.FullName -Force -ErrorAction Stop
        Require-Mrc ($i.PSIsContainer -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Reparse point in workspace chain.'
        $p=$p.Parent
    }
}
function New-MrpDirectory([string]$Path){
    Require-Mrc (!(Test-Path -LiteralPath $Path)) 'Protected directory already exists.'
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
    [void][IO.Directory]::CreateDirectory($Path,$acl)
    Assert-MrProtectedObject $Path $true
}
function New-MrpFile([string]$Path,[byte[]]$Bytes){
    $acl=[Security.AccessControl.FileSecurity]::new()
    $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
    $f=[IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$acl)
    try{$f.Write($Bytes,0,$Bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
    Assert-MrProtectedObject $Path $false
}
function Get-MrpDigest([byte[]]$Bytes){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}
function Invoke-MrProtectedInstallCoordinator {
    [CmdletBinding()]
    param(
        [string]$PlanJson,
        [Parameter(Mandatory)][string]$ExpectedPlanHash,
        [Parameter(Mandatory)][scriptblock]$Apply,
        [Parameter(Mandatory)][scriptblock]$Undo,
        [Parameter(Mandatory)][scriptblock]$FinalizeCommit,
        [Parameter(Mandatory)][scriptblock]$FinalizeRollback,
        [switch]$Recover
    )
    # Only the protected, embedded installation worker may call this library.
    # Never accept callbacks, plans or module paths from a normal-user pipe.
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require-Mrc ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Elevated Windows PowerShell 5.1 x64 required.'
    Require-Mrc ($ExpectedPlanHash -cmatch '^[0-9a-f]{64}$') 'Expected protected plan digest required.'
    # Require the caller to have staged this module and its dependencies in a
    # protected directory; a writable repository is never an elevated source.
    Assert-MrcPlain $PSScriptRoot $true
    Assert-MrProtectedObject $PSScriptRoot $true
    Assert-MrProtectedObject (Join-Path $PSScriptRoot 'MoonRoadProtectedInstallCoordinator.psm1') $false
    Assert-MrProtectedObject (Join-Path $PSScriptRoot 'MoonRoadProtectedInstallJournal.psm1') $false
    $pf=[Environment]::GetFolderPath('ProgramFiles')
    Assert-MrcPlain $pf $true
    $base=Join-Path $pf 'MoonRoad-InstallCoordinator'
    $root=Join-Path $base 'active'
    $lockPath=Join-Path $base 'transaction.lock'
    if(!(Test-Path -LiteralPath $base)){
        Require-Mrc (!$Recover) 'No protected transaction exists.'
        New-MrpDirectory $base
        New-MrpFile $lockPath ([byte[]]@())
    }
    Assert-MrProtectedObject $base $true;Assert-MrProtectedObject $lockPath $false
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $journal=Join-Path $root 'journal';$planPath=Join-Path $root 'plan.json'
        if(!$Recover){
            Require-Mrc (!(Test-Path -LiteralPath $root)) 'Existing transaction: explicit recovery required.'
            $bytes=$script:utf8.GetBytes($PlanJson)
            Require-Mrc ($bytes.Length -gt 0 -and $bytes.Length -le 1048576 -and (Get-MrpDigest $bytes) -ceq $ExpectedPlanHash) 'Plan digest or length differs.'
            $candidate=ConvertFrom-Json -InputObject $PlanJson
            Require-Mrc ($candidate.version -eq 1 -and $candidate.id -cmatch '^[0-9a-f]{32}$') 'Invalid plan identity.'
            New-MrpDirectory $root;New-MrpDirectory $journal;New-MrpFile $planPath $bytes
        }
        Assert-MrProtectedObject $root $true;Assert-MrProtectedObject $journal $true;Assert-MrProtectedObject $planPath $false
        $names=@(Get-ChildItem -LiteralPath $root -Force | ForEach-Object Name)
        Require-Mrc ($names.Count -eq 2 -and @($names | Where-Object {$_ -cnotin @('journal','plan.json')}).Count -eq 0) 'Unexpected protected transaction contents.'
        Require-Mrc ((Get-Item -LiteralPath $planPath).Length -le 1048576) 'Invalid protected plan length.'
        $bytes=[IO.File]::ReadAllBytes($planPath)
        $digest=Get-MrpDigest $bytes
        Require-Mrc ($digest -ceq $ExpectedPlanHash) 'Protected plan does not match expected digest.'
        $json=$script:utf8.GetString($bytes)
        $plan=ConvertFrom-Json -InputObject $json
        Require-Mrc ($plan.version -eq 1 -and $plan.id -cmatch '^[0-9a-f]{32}$') 'Invalid protected plan identity.'
        $id=[string]$plan.id
        function Read-State {
            $s=Read-MrProtectedJournal $journal
            if($s.status -cne 'new'){
                Require-Mrc ($s.id -ceq $id -and $s.planHash -ceq $digest) 'Persisted plan is not bound to journal.'
            }
            return $s
        }
        function Add-Event([string]$Event,[string]$Step=''){
            $null=Add-MrProtectedEvent -Directory $journal -Id $id -PlanHash $digest -Event $Event -Step $Step
        }
        function Finish-Transaction {
            $s=Read-State
            if($s.status -ceq 'active'){Add-Event 'rollback';$s=Read-State}
            if($s.status -ceq 'rolling-back'){
                while($s.undone.Count -lt $s.attempted.Count){
                    $step=$s.attempted[$s.attempted.Count-1-$s.undone.Count]
                    if($s.undoPending -ceq ''){Add-Event 'undo-intent' $step}
                    else{Require-Mrc ($s.undoPending -ceq $step) 'Unexpected pending undo.'}
                    # If interrupted after undo-intent, replay the SAME undo.
                    $null=& $Undo $step $json $journal
                    Add-Event 'undo-done' $step
                    $s=Read-State
                }
                Add-Event 'rolled-back';$s=Read-State
            }
            if($s.status -ceq 'rolled-back'){
                $null=& $FinalizeRollback $json $journal
                Add-Event 'finalized'
            }elseif($s.status -ceq 'committed'){
                # Any exception here leaves a committed journal; never undo.
                $null=& $FinalizeCommit $json $journal
                Add-Event 'finalized'
            }
            $s=Read-State
            Require-Mrc ($s.status -in @('finalized-committed','finalized-rolled-back')) 'Transaction not finalized.'
            # Archive terminal evidence on the same protected volume. A failed
            # move leaves active intact; recovery may retry without callbacks.
            $history=Join-Path $base ('history-'+$id)
            Require-Mrc (!(Test-Path -LiteralPath $history)) 'History destination exists.'
            [IO.Directory]::Move($root,$history)
            Assert-MrProtectedObject $history $true
            return $s
        }
        $s=Read-State
        if($Recover){
            Require-Mrc ($s.status -cne 'new') 'No started transaction to recover.'
            return (Finish-Transaction)
        }
        Require-Mrc ($s.status -ceq 'new') 'Existing transaction: explicit recovery required.'
        Add-Event 'begin'
        try {
            foreach($step in $script:steps){
                Add-Event 'intent' $step
                $null=& $Apply $step $json $journal
                Add-Event 'done' $step
            }
            Add-Event 'commit'
        }catch{
            $failure=$_
            # Never guess whether a failed commit append became durable.
            # A damaged/partial journal throws on read and is preserved.
            $s=Read-State
            if($s.status -ceq 'active'){
                $null=Finish-Transaction
            }
            throw $failure
        }
        return (Finish-Transaction)
    }finally{$lock.Dispose()}
}
Export-ModuleMember -Function Invoke-MrProtectedInstallCoordinator
