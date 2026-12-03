# MR-06C6E.7A: real master journal + retirement library, inert file participants.
# All mutations are restricted to uniquely created test directories.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function New-Dir([string]$Path){[void][IO.Directory]::CreateDirectory($Path)}
function Write-Text([string]$Path,[string]$Value){[IO.File]::WriteAllText($Path,$Value,[Text.UTF8Encoding]::new($false))}
function Hash-Text([string]$Value){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}
function Refuse([scriptblock]$Action,[string]$Expected){
    $caught=$false
    try{$null=& $Action}catch{Require ($_.Exception.Message -like ('*'+$Expected+'*')) ('Unexpected failure: '+$_.Exception.Message);$caught=$true}
    Require $caught ('Expected failure: '+$Expected)
}
function New-Case([string]$Name,[string]$FailStep='', [string]$FailUndo='', [string]$CleanupMode=''){
    $r=Join-Path $root $Name;New-Dir $r
    foreach($d in @('journal','markers','NovaLink','MoonRoad','OldData','NewData')){New-Dir (Join-Path $r $d)}
    Write-Text (Join-Path $r 'transaction.lock') ''
    Write-Text (Join-Path $r 'NovaLink\NovaLink.exe') 'old app fixture'
    Write-Text (Join-Path $r 'NovaLink\personal.txt') 'foreign file'
    Write-Text (Join-Path $r 'OldData\settings.json') 'old data fixture'
    $p=[ordered]@{version=1;id=[Guid]::NewGuid().ToString('N');fixtureRoot=$r;failStep=$FailStep;failUndo=$FailUndo;cleanupMode=$CleanupMode;retirements=@(
        @{oldRoot=(Join-Path $r 'NovaLink');newRoot=(Join-Path $r 'MoonRoad');retire=@(@{relative='NovaLink.exe';sha256=(Hash-Text 'old app fixture')});successor=@(@{relative='MoonRoad.exe';sha256=(Hash-Text 'new app fixture')})},
        @{oldRoot=(Join-Path $r 'OldData');newRoot=(Join-Path $r 'NewData');retire=@(@{relative='settings.json';sha256=(Hash-Text 'old data fixture')});successor=@(@{relative='settings.json';sha256=(Hash-Text 'new data fixture')})}
    )}
    Write-Text (Join-Path $r 'plan.json') (ConvertTo-Json -InputObject $p -Depth 10 -Compress)
    return $r
}
function Assert-Legacy([string]$r){
    Require (([IO.File]::ReadAllText((Join-Path $r 'NovaLink\NovaLink.exe'))) -ceq 'old app fixture') 'Legacy app changed.'
    Require (([IO.File]::ReadAllText((Join-Path $r 'OldData\settings.json'))) -ceq 'old data fixture') 'Legacy data changed.'
    Require (([IO.File]::ReadAllText((Join-Path $r 'NovaLink\personal.txt'))) -ceq 'foreign file') 'Foreign file changed.'
}
function Assert-Successor([string]$r){
    Require (([IO.File]::ReadAllText((Join-Path $r 'MoonRoad\MoonRoad.exe'))) -ceq 'new app fixture') 'New app invalid.'
    Require (([IO.File]::ReadAllText((Join-Path $r 'NewData\settings.json'))) -ceq 'new data fixture') 'New data invalid.'
}
function Assert-RolledBack([string]$r){
    Assert-Legacy $r
    Require (!(Test-Path -LiteralPath (Join-Path $r 'MoonRoad\MoonRoad.exe')) -and !(Test-Path -LiteralPath (Join-Path $r 'NewData\settings.json'))) 'New files survived rollback.'
    Require (@(Get-ChildItem -LiteralPath (Join-Path $r 'markers') -Force).Count -eq 0) 'Participant markers survived rollback.'
}
function Assert-Committed([string]$r){
    Assert-Successor $r
    Require (!(Test-Path -LiteralPath (Join-Path $r 'NovaLink\NovaLink.exe')) -and !(Test-Path -LiteralPath (Join-Path $r 'OldData'))) 'Legacy owned files survived retirement.'
    Require (([IO.File]::ReadAllText((Join-Path $r 'NovaLink\personal.txt'))) -ceq 'foreign file') 'Foreign file changed.'
}
$apply={param($step,$json,$journal)
    $p=ConvertFrom-Json $json;$r=$p.fixtureRoot
    $s=Read-MrJournal $journal
    Require ($s.status -ceq 'active' -and $s.pending -ceq $step) 'Mutation without durable intent.'
    Assert-Legacy $r
    switch($step){
        'payload'{Write-Text (Join-Path $r 'MoonRoad\MoonRoad.exe') 'new app fixture'}
        'data'{Write-Text (Join-Path $r 'NewData\settings.json') 'new data fixture'}
        'verify'{Assert-Successor $r;Require (@(Get-ChildItem -LiteralPath (Join-Path $r 'markers') -File).Count -eq 5) 'Verification missing prior participants.'}
    }
    Write-Text (Join-Path $r ('markers\'+$step)) 'applied'
    if($step -ceq $p.failStep){throw ('MR_APPLY_FAIL_'+$step)}
}
$undo={param($step,$json,$journal)
    $p=ConvertFrom-Json $json;$r=$p.fixtureRoot
    $s=Read-MrJournal $journal
    Require ($s.status -ceq 'rolling-back' -and $s.undoPending -ceq $step) 'Undo without durable intent.'
    Assert-Legacy $r
    switch($step){
        'payload'{[IO.File]::Delete((Join-Path $r 'MoonRoad\MoonRoad.exe'))}
        'data'{[IO.File]::Delete((Join-Path $r 'NewData\settings.json'))}
    }
    [IO.File]::Delete((Join-Path $r ('markers\'+$step)))
    if($step -ceq $p.failUndo -and !(Test-Path -LiteralPath (Join-Path $r 'undo-interrupted'))){
        Write-Text (Join-Path $r 'undo-interrupted') 'once';throw 'MR_UNDO_FAIL'
    }
}
$commitFinalize={param($json,$journal)
    $p=ConvertFrom-Json $json;$r=$p.fixtureRoot
    Require ((Read-MrJournal $journal).status -ceq 'committed') 'Finalize without commit.'
    if($p.cleanupMode -ceq 'partial' -and !(Test-Path -LiteralPath (Join-Path $r 'cleanup-interrupted'))){
        # Simulated interruption after a named legacy file was retired.
        [IO.File]::Delete((Join-Path $r 'NovaLink\NovaLink.exe'))
        Write-Text (Join-Path $r 'cleanup-interrupted') 'once';throw 'MR_CLEANUP_FAIL'
    }
    if($p.cleanupMode -ceq 'changed-successor' -and !(Test-Path -LiteralPath (Join-Path $r 'cleanup-interrupted'))){
        Write-Text (Join-Path $r 'cleanup-interrupted') 'once'
        Write-Text (Join-Path $r 'NewData\settings.json') 'changed successor'
    }
    $null=Invoke-MrLegacyRetirement -JournalDirectory $journal -PlanJson $json
    Assert-Committed $r
}
$rollbackFinalize={param($json,$journal)
    $p=ConvertFrom-Json $json
    Require ((Read-MrJournal $journal).status -ceq 'rolled-back') 'Rollback finalization without terminal state.'
    Assert-RolledBack $p.fixtureRoot
}
function Run([string]$r,[switch]$Recover){
    Invoke-MrInstallCoordinator -Directory $r -Apply $apply -Undo $undo -FinalizeCommit $commitFinalize -FinalizeRollback $rollbackFinalize -Recover:$Recover
}
$root=$null
try{
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Use 64-bit Windows PowerShell 5.1.'
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Use a normal terminal.'
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallJournal.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadLegacyRetirement.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallCoordinator.psm1') -Force
    $repo=[IO.Directory]::GetParent($PSScriptRoot).FullName
    $parent=[IO.Directory]::GetParent($repo).FullName
    $candidate=Join-Path $parent ('MoonRoad_MR06C6E7A_Fixture_'+[Guid]::NewGuid().ToString('N'))
    Require (!(Test-Path -LiteralPath $candidate)) 'Fixture collision.'
    $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false);$acl.SetOwner($identity.User)
    foreach($sid in @($identity.User.Value,'S-1-5-18','S-1-5-32-544')){
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    [void][IO.Directory]::CreateDirectory($candidate,$acl);$root=$candidate
    Write-Output ('Fixture: '+$root)
    $r=New-Case 'success'
    $s=Run $r;Require ($s.status -ceq 'finalized-committed') 'Commit did not finalize.';Assert-Committed $r
    $seq=$s.seq;$s=Run $r -Recover;Require ($s.seq -eq $seq) 'Finalized recovery appended events.'
    Refuse {Run $r} 'explicit recovery required'
    Write-Output 'PASS: full journal-driven commit and real fixture retirement; foreign file preserved'
    $steps=@('backup','payload','data','service','registration','verify')
    foreach($step in $steps){
        $r=New-Case ('fail-'+$step) $step
        Refuse {Run $r} ('MR_APPLY_FAIL_'+$step)
        $s=Read-MrJournal (Join-Path $r 'journal')
        $expected=@($steps[0..([Array]::IndexOf($steps,$step))]);[Array]::Reverse($expected)
        Require ($s.status -ceq 'finalized-rolled-back' -and ($s.undone -join ',') -ceq ($expected -join ',')) 'Rollback order/outcome invalid.'
        Assert-RolledBack $r
        Write-Output ('PASS: partial '+$step+' rolled back in reverse attempted order')
    }
    $r=New-Case 'undo-recovery' 'registration' 'data'
    Refuse {Run $r} 'MR_UNDO_FAIL'
    $s=Read-MrJournal (Join-Path $r 'journal');Require ($s.status -ceq 'rolling-back' -and $s.undoPending -ceq 'data') 'Undo recovery state invalid.'
    $s=Run $r -Recover;Require ($s.status -ceq 'finalized-rolled-back') 'Undo recovery failed.';Assert-RolledBack $r
    Write-Output 'PASS: pending undo replayed and rollback finalized'
    $r=New-Case 'cleanup-recovery' '' '' 'partial'
    Refuse {Run $r} 'MR_CLEANUP_FAIL'
    $s=Read-MrJournal (Join-Path $r 'journal');Require ($s.status -ceq 'committed' -and $s.undone.Count -eq 0) 'Post-commit failure rolled back.';Assert-Successor $r
    $s=Run $r -Recover;Require ($s.status -ceq 'finalized-committed') 'Forward recovery failed.';Assert-Committed $r
    Write-Output 'PASS: post-commit interruption recovered forward only'
    $r=New-Case 'changed-successor' '' '' 'changed-successor'
    Refuse {Run $r} 'Successor inventory changed'
    Assert-Legacy $r;Require ((Read-MrJournal (Join-Path $r 'journal')).status -ceq 'committed') 'Cleanup refusal lost commit.'
    Write-Text (Join-Path $r 'NewData\settings.json') 'new data fixture'
    $s=Run $r -Recover;Require ($s.status -ceq 'finalized-committed') 'Recovery after successor repair failed.';Assert-Committed $r
    Write-Output 'PASS: changed successor refused before any deletion; verified forward retry'
    $r=New-Case 'active-recovery'
    $journal=Join-Path $r 'journal';$json=[IO.File]::ReadAllText((Join-Path $r 'plan.json'));$p=ConvertFrom-Json $json;$hash=Get-MrPlanDigest $json
    $null=Add-MrJournalEvent -Directory $journal -Id $p.id -PlanHash $hash -Event 'begin'
    $null=Add-MrJournalEvent -Directory $journal -Id $p.id -PlanHash $hash -Event 'intent' -Step 'backup'
    $null=& $apply 'backup' $json $journal
    $null=Add-MrJournalEvent -Directory $journal -Id $p.id -PlanHash $hash -Event 'done' -Step 'backup'
    $null=Add-MrJournalEvent -Directory $journal -Id $p.id -PlanHash $hash -Event 'intent' -Step 'payload'
    $null=& $apply 'payload' $json $journal
    Refuse {Run $r} 'explicit recovery required'
    Write-Text (Join-Path $r 'plan.json') ($json+' ')
    Refuse {Run $r -Recover} 'Persisted plan is not bound to journal'
    Write-Text (Join-Path $r 'plan.json') $json
    $s=Run $r -Recover;Require ($s.status -ceq 'finalized-rolled-back' -and ($s.undone -join ',') -ceq 'payload,backup') 'Active recovery order invalid.';Assert-RolledBack $r
    Write-Output 'PASS: interrupted apply recovered; changed persisted plan refused'
    $r=New-Case 'pending-journal'
    $journal=Join-Path $r 'journal';$json=[IO.File]::ReadAllText((Join-Path $r 'plan.json'));$p=ConvertFrom-Json $json;$hash=Get-MrPlanDigest $json
    $null=Add-MrJournalEvent -Directory $journal -Id $p.id -PlanHash $hash -Event 'begin'
    $null=Add-MrJournalEvent -Directory $journal -Id $p.id -PlanHash $hash -Event 'intent' -Step 'backup'
    $null=& $apply 'backup' $json $journal
    Write-Text (Join-Path $journal '000003.json.pending') 'interrupted write'
    Refuse {Run $r -Recover} 'Unexpected or interrupted journal entry'
    Require ((Test-Path -LiteralPath (Join-Path $r 'markers\backup')) -and (Test-Path -LiteralPath (Join-Path $journal '000003.json.pending'))) 'Damaged journal caused mutation.'
    Assert-Legacy $r
    Write-Output 'PASS: interrupted journal write refused; evidence retained'
    $r=New-Case 'lock'
    $lock=[IO.File]::Open((Join-Path $r 'transaction.lock'),[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try{
        $refused=$false;try{$null=Run $r}catch{$refused=$true}
        Require ($refused -and (Read-MrJournal (Join-Path $r 'journal')).status -ceq 'new') 'Concurrent writer was not refused.'
    }finally{$lock.Dispose()}
    Assert-Legacy $r
    $s=Run $r;Require ($s.status -ceq 'finalized-committed') 'Lock did not release.'
    Write-Output 'PASS: exclusive transaction lock enforced'
    # Preserve the fixture evidence if anything above failed. Delete only our own
    # freshly created fixture directory after all assertions pass.
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
    Write-Output 'PASS: MR-06C6E.7A MASTER COORDINATOR FIXTURES (live state unchanged)'
    exit 0
}catch{
    if($root){Write-Host ('Fixture retained for inspection: '+$root)}
    Write-Error ('MR-06C6E.7A: '+$_.Exception.Message) -ErrorAction Continue
    exit 1
}
