# Dot-source ONLY from Migrate-MoonRoadUserData.ps1 -Mode CoordinatorDataFixture.
# Test adapter: actual DPAPI functions, never accepts a live data root.
# Existing production participant functions and live dispatch remain unchanged.
function Mr7b-Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Mr7b-Write([string]$Path,[string]$Text){Write-New $Path ($utf8.GetBytes($Text))}
function Mr7b-Read([string]$Path){return $utf8.GetString((Get-Bytes $Path 64KB))}
function Mr7b-Digest([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()}
function Mr7b-Case($Json,[string]$Journal){
    $p=Decode-Object $Json
    $r=[IO.Path]::GetFullPath([string]$p.fixtureRoot)
    Mr7b-Require ([IO.Directory]::GetParent($r).FullName -ceq $script:mr7bRoot) 'Outside generated fixture.'
    Mr7b-Require ((Join-Path $r 'journal') -ceq $Journal) 'Fixture journal mismatch.'
    Assert-Plain $script:mr7bRoot $true;Assert-Plain $r $true
    $source=Join-Path $r 'SyntheticAppData'
    Assert-Plain $source $true
    $paths=Data-Paths $source $p.id
    return [pscustomobject]@{Plan=$p;Root=$r;Source=$source;Paths=$paths;Receipt=(Join-Path $r 'data-receipt.json');Journal=$Journal;Json=$Json}
}
function Mr7b-CheckState($C,[string]$State,[string]$Step=''){
    $s=Read-MrJournal $C.Journal
    Mr7b-Require ($s.status -ceq $State -and $s.id -ceq $C.Plan.id -and $s.planHash -ceq (Get-MrPlanDigest $C.Json)) 'Unexpected master journal state.'
    if($Step -ne ''){
        if($State -ceq 'active'){Mr7b-Require ($s.pending -ceq $Step) 'Missing apply intent.'}
        else{Mr7b-Require ($s.undoPending -ceq $Step) 'Missing undo intent.'}
    }
}
function Mr7b-Source($C){
    $p=Get-Plan $C.Source
    Mr7b-Require ((Data-Hash $p.SettingsBytes) -ceq $C.Plan.sourceSettingsHash -and (Data-Hash $p.VaultBytes) -ceq $C.Plan.sourceVaultHash) 'Fixture source changed.'
    return $p
}
function Mr7b-Receipt($C){
    $j=Decode-Object (Mr7b-Read $C.Receipt)
    Mr7b-Require ($j.version -eq 1 -and $j.id -ceq $C.Plan.id -and $j.sid -ceq ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)) 'Invalid data receipt identity.'
    Mr7b-Require ($j.sourceSettingsHash -ceq $C.Plan.sourceSettingsHash -and $j.sourceVaultHash -ceq $C.Plan.sourceVaultHash) 'Data receipt source mismatch.'
    foreach($key in @('sourceSettingsHash','sourceVaultHash','settingsHash','vaultHash')){Mr7b-Require ($j.$key -cmatch '^[0-9a-f]{64}$') 'Invalid receipt hash.'}
    if(Test-EntryStrict $C.Paths.Tx){
        $null=Read-DataJournal $C.Paths
        Mr7b-Require ((Mr7b-Digest $C.Paths.Journal) -ceq (Mr7b-Digest $C.Receipt)) 'Participant journal differs from receipt.'
    }
    return $j
}
function Mr7b-VerifyTarget($C){
    $p=Mr7b-Source $C;$j=Mr7b-Receipt $C
    Mr7b-Require (!(Test-EntryStrict $C.Paths.Stage)) 'Unexpected staged data.'
    Assert-DataContent $C.Paths.Target $j
    $decoded=Read-Protected (Get-Bytes (Join-Path $C.Paths.Target 'flutter_secure_storage.dat') $limit)
    Mr7b-Require (@($decoded.PSObject.Properties).Count -eq $p.NewMap.Count) 'Fixture record count changed.'
    foreach($key in $p.NewMap.Keys){Mr7b-Require ((Prop $decoded $key) -ceq $p.NewMap[$key]) 'Fixture secure record differs.'}
    Mr7b-Require (Same-Bytes (Get-Bytes (Join-Path $C.Paths.Target 'settings.json') 1MB) $p.SettingsBytes) 'Fixture settings differ.'
}
function Mr7b-InjectOnce($C,[string]$Name){
    if($C.Plan.scenario -cne $Name){return $false}
    $marker=Join-Path $C.Root ('fault-'+$Name)
    if(Test-EntryStrict $marker){return $false}
    Mr7b-Write $marker 'injected'
    return $true
}
function Mr7b-Apply($Step,$Json,$Journal){
    $c=Mr7b-Case $Json $Journal;Mr7b-CheckState $c 'active' $Step
    $null=Mr7b-Source $c
    switch -CaseSensitive ($Step){
        'backup' {} # fixture source is retained, hashes bound to master plan
        'payload' {} # not a real application payload
        'data' {
            if(Mr7b-InjectOnce $c 'before-prepare'){throw 'MR7B_BEFORE_PREPARE'}
            if(Mr7b-InjectOnce $c 'partial-prepare'){
                # Simulate incomplete creation before the participant journal exists.
                New-IntegratedPrivateRoot $c.Paths.Parent
                New-IntegratedPrivateRoot $c.Paths.Tx
                throw 'MR7B_PARTIAL_PREPARE'
            }
            $null=Prepare-InstallData $c.Source $c.Plan.id
            # Retain exact journal bytes before publishing. No DPAPI plaintext.
            Write-New $c.Receipt (Get-Bytes $c.Paths.Journal 64KB)
            $null=Mr7b-Receipt $c
            if(Mr7b-InjectOnce $c 'after-prepare'){throw 'MR7B_AFTER_PREPARE'}
            $null=Publish-InstallData $c.Source $c.Plan.id
            Mr7b-VerifyTarget $c
            if(Mr7b-InjectOnce $c 'after-publish'){throw 'MR7B_AFTER_PUBLISH'}
        }
        'service' {
            if(Mr7b-InjectOnce $c 'service-reject'){throw 'MR7B_SERVICE_REJECT'}
            if(Mr7b-InjectOnce $c 'changed-target'){
                Mr7b-Write (Join-Path $c.Paths.Target 'foreign.txt') 'preserve'
                throw 'MR7B_CHANGED_TARGET'
            }
            if(Mr7b-InjectOnce $c 'undo-replay'){throw 'MR7B_REPLAY_START'}
        } # simulated refusal, no SCM operations
        'registration' {} # no registry operations
        'verify' {Mr7b-VerifyTarget $c}
        default {throw 'Unexpected fixture apply step.'}
    }
}
function Mr7b-Undo($Step,$Json,$Journal){
    $c=Mr7b-Case $Json $Journal;Mr7b-CheckState $c 'rolling-back' $Step
    if($Step -cne 'data'){return}
    $null=Mr7b-Source $c
    if(!(Test-EntryStrict $c.Receipt)){
        Mr7b-Require (!(Test-EntryStrict $c.Paths.Parent)) 'MR7B_AMBIGUOUS_PREPARE: preserve all evidence.'
        return
    }
    $null=Mr7b-Receipt $c
    $null=Undo-InstallData $c.Source $c.Plan.id
    if($c.Plan.scenario -ceq 'undo-replay'){
        $marker=Join-Path $c.Root 'undo-interrupted'
        if(!(Test-EntryStrict $marker)){Mr7b-Write $marker 'injected';throw 'MR7B_UNDO_INTERRUPTED'}
    }
}
function Mr7b-FinalizeCommit($Json,$Journal){
    $c=Mr7b-Case $Json $Journal;Mr7b-CheckState $c 'committed'
    Mr7b-VerifyTarget $c
    if(Mr7b-InjectOnce $c 'before-finalize'){throw 'MR7B_BEFORE_FINALIZE'}
    if(Test-EntryStrict $c.Paths.Tx){$null=Finish-InstallData $c.Source $c.Plan.id $true}
    # Retry after completed participant cleanup: exact retained receipt still
    # verifies destination and source. Partial cleanup fails closed instead.
    Mr7b-Require (!(Test-EntryStrict $c.Paths.Tx)) 'Participant journal retained.'
    Mr7b-VerifyTarget $c
    if(Mr7b-InjectOnce $c 'after-finalize'){throw 'MR7B_AFTER_FINALIZE'}
}
function Mr7b-FinalizeRollback($Json,$Journal){
    $c=Mr7b-Case $Json $Journal;Mr7b-CheckState $c 'rolled-back'
    $null=Mr7b-Source $c
    if(Test-EntryStrict $c.Receipt){
        $null=Mr7b-Receipt $c
        if(Test-EntryStrict $c.Paths.Tx){$null=Finish-InstallData $c.Source $c.Plan.id $false}
    }
    Mr7b-Require (!(Test-EntryStrict $c.Paths.Parent)) 'Rollback cleanup incomplete; preserve evidence.'
}
function Mr7b-NewCase([string]$Scenario){
    $r=Join-Path $script:mr7bRoot $Scenario
    New-IntegratedPrivateRoot $r
    New-IntegratedPrivateRoot (Join-Path $r 'journal')
    $source=Join-Path $r 'SyntheticAppData';New-IntegratedPrivateRoot $source
    $old=Join-Path $source 'NovaLink\NovaLink';[void][IO.Directory]::CreateDirectory($old)
    $settings=[ordered]@{};foreach($n in $defaults.Keys){$settings['novalink.'+$n]=$defaults[$n]};$settings['fixture.extra']='retained'
    $link='vless://00000000-0000-4000-8000-000000000001@example.invalid:443?security=tls&type=tcp#Test'
    $map=[ordered]@{'novalink.profiles.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;profiles=@($link);selected=$link});'novalink.split.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;enabled=$true;mode='include';addresses=@('192.0.2.0/24');domains=@('example.invalid')})}
    $s=Encode-Object ([ordered]@{schemaVersion=1;settings=$settings});$v=Protect-Bytes (Encode-Object $map)
    Write-New (Join-Path $old 'settings.json') $s;Write-New (Join-Path $old 'flutter_secure_storage.dat') $v
    Mr7b-Write (Join-Path $r 'transaction.lock') ''
    $plan=[ordered]@{version=1;id=[Guid]::NewGuid().ToString('N');fixtureRoot=$r;scenario=$Scenario;sourceSettingsHash=(Data-Hash $s);sourceVaultHash=(Data-Hash $v)}
    Mr7b-Write (Join-Path $r 'plan.json') (ConvertTo-Json -InputObject $plan -Compress)
    return (Mr7b-Case (Mr7b-Read (Join-Path $r 'plan.json')) (Join-Path $r 'journal'))
}
function Mr7b-Run($C,[switch]$Recover){
    Invoke-MrInstallCoordinator -Directory $C.Root -Apply {param($step,$json,$journal) Mr7b-Apply $step $json $journal} -Undo {param($step,$json,$journal) Mr7b-Undo $step $json $journal} -FinalizeCommit {param($json,$journal) Mr7b-FinalizeCommit $json $journal} -FinalizeRollback {param($json,$journal) Mr7b-FinalizeRollback $json $journal} -Recover:$Recover
}
function Mr7b-ExpectFailure($C,[string]$Message,[switch]$Recover){
    $failed=$false
    try{$null=Mr7b-Run $C -Recover:$Recover}catch{Mr7b-Require ($_.Exception.Message -like ('*'+$Message+'*')) ('Unexpected fixture failure: '+$_.Exception.Message);$failed=$true}
    Mr7b-Require $failed ('Expected fixture failure: '+$Message)
}
function Mr7b-AssertRollback($C){
    Mr7b-CheckState $C 'finalized-rolled-back';$null=Mr7b-Source $C
    Mr7b-Require (!(Test-EntryStrict $C.Paths.Parent)) 'Fixture destination survived rollback.'
}
function Mr7b-AssertCommit($C){
    Mr7b-CheckState $C 'finalized-committed';Mr7b-VerifyTarget $C
    Mr7b-Require (!(Test-EntryStrict $C.Paths.Tx)) 'Fixture journal survived commit.'
}
function Invoke-MrDataFixtureTests {
    $script:phase='coordinator-data-fixture'
    # Inherited dispatch requires normal interactive Windows PowerShell 5.1 x64.
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallJournal.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadLegacyRetirement.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallCoordinator.psm1') -Force
    $repo=[IO.Directory]::GetParent($PSScriptRoot).FullName
    $parent=[IO.Directory]::GetParent($repo).FullName
    $chain=[IO.DirectoryInfo]::new($parent)
    while($null -ne $chain){Assert-Plain $chain.FullName $true;$chain=$chain.Parent}
    $script:mr7bRoot=Join-Path $parent ('MoonRoad_MR06C6E7B1_Fixture_'+[Guid]::NewGuid().ToString('N'))
    New-IntegratedPrivateRoot $script:mr7bRoot
    Write-Output ('Fixture: '+$script:mr7bRoot)
    $c=Mr7b-NewCase 'success';$null=Mr7b-Run $c;Mr7b-AssertCommit $c
    Write-Output 'PASS: actual DPAPI data participant committed; original bytes and secure records preserved'
    foreach($case in @(@('before-prepare','MR7B_BEFORE_PREPARE'),@('after-prepare','MR7B_AFTER_PREPARE'),@('after-publish','MR7B_AFTER_PUBLISH'),@('service-reject','MR7B_SERVICE_REJECT'))){
        $c=Mr7b-NewCase $case[0];Mr7b-ExpectFailure $c $case[1];Mr7b-AssertRollback $c
        Write-Output ('PASS: '+$case[0]+' rolled back')
    }
    $c=Mr7b-NewCase 'undo-replay';Mr7b-ExpectFailure $c 'MR7B_UNDO_INTERRUPTED'
    Mr7b-CheckState $c 'rolling-back' 'data';$null=Mr7b-Run $c -Recover;Mr7b-AssertRollback $c
    Write-Output 'PASS: actual data undo replayed after interruption'
    $c=Mr7b-NewCase 'changed-target';Mr7b-ExpectFailure $c 'unexpected entries';Mr7b-CheckState $c 'rolling-back' 'data'
    $foreign=Join-Path $c.Paths.Target 'foreign.txt';Mr7b-Require ((Mr7b-Read $foreign) -ceq 'preserve') 'Foreign fixture file changed.'
    [IO.File]::Delete($foreign) # remove ONLY the deliberately injected fixture file
    $null=Mr7b-Run $c -Recover;Mr7b-AssertRollback $c
    Write-Output 'PASS: changed target preserved; verified rollback retry'
    foreach($case in @(@('before-finalize','MR7B_BEFORE_FINALIZE'),@('after-finalize','MR7B_AFTER_FINALIZE'))){
        $c=Mr7b-NewCase $case[0];Mr7b-ExpectFailure $c $case[1];Mr7b-CheckState $c 'committed'
        $null=Mr7b-Run $c -Recover;Mr7b-AssertCommit $c
        Write-Output ('PASS: '+$case[0]+' recovered forward only')
    }
    $c=Mr7b-NewCase 'partial-prepare';Mr7b-ExpectFailure $c 'MR7B_AMBIGUOUS_PREPARE';Mr7b-CheckState $c 'rolling-back' 'data'
    Mr7b-ExpectFailure $c 'MR7B_AMBIGUOUS_PREPARE' -Recover
    Mr7b-Require ((Test-EntryStrict $c.Paths.Tx) -and !(Test-EntryStrict $c.Paths.Target)) 'Incomplete prepare evidence lost.'
    $null=Mr7b-Source $c
    Write-Output 'PASS: ambiguous partial prepare refused; evidence retained'
    Write-Output 'PASS: MR-06C6E.7B1 DATA COORDINATOR FIXTURES (live state unchanged)'
    # Intentionally retain the unique fixture tree for inspection, including
    # the ambiguous prepare. All data is synthetic, never from real AppData.
}
