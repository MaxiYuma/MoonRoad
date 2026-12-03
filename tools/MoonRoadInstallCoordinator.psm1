# MR-06C6E.7A: developer-only orchestration contract. NOT an elevated installer.
# Callbacks must be trusted, terminating on failure, verified and idempotent.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallJournal.psm1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'MoonRoadLegacyRetirement.psm1') -ErrorAction Stop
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
function Invoke-MrInstallCoordinator {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][scriptblock]$Apply,
        [Parameter(Mandatory)][scriptblock]$Undo,
        [Parameter(Mandatory)][scriptblock]$FinalizeCommit,
        [Parameter(Mandatory)][scriptblock]$FinalizeRollback,
        [switch]$Recover
    )
    # Deliberately refuse elevation. Production requires a separately reviewed
    # protected coordinator and authenticated cross-privilege protocol.
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require-Mrc (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Developer coordinator must not be elevated.'
    $root=[IO.Path]::GetFullPath($Directory)
    Assert-MrcPlain $root $true
    $journal=Join-Path $root 'journal';$planPath=Join-Path $root 'plan.json';$lockPath=Join-Path $root 'transaction.lock'
    Assert-MrcPlain $journal $true;Assert-MrcPlain $planPath $false;Assert-MrcPlain $lockPath $false
    # The fixture owner precreates the lock, journal directory and exact plan.
    # No lock file is placed inside the numbered master journal.
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $json=$script:utf8.GetString([IO.File]::ReadAllBytes($planPath))
        $plan=ConvertFrom-Json -InputObject $json
        Require-Mrc ($plan.version -eq 1 -and $plan.id -cmatch '^[0-9a-f]{32}$') 'Invalid plan identity.'
        $id=[string]$plan.id;$digest=Get-MrPlanDigest $json
        function Read-State {
            $s=Read-MrJournal $journal
            if($s.status -cne 'new'){
                Require-Mrc ($s.id -ceq $id -and $s.planHash -ceq $digest) 'Persisted plan is not bound to journal.'
            }
            return $s
        }
        function Add-Event([string]$Event,[string]$Step=''){
            $null=Add-MrJournalEvent -Directory $journal -Id $id -PlanHash $digest -Event $Event -Step $Step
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
Export-ModuleMember -Function Invoke-MrInstallCoordinator
