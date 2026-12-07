# MR-06A: current-user DPAPI migration. Windows PowerShell 5.1, x64.
# MR-06C6A: preserve the client storage keys; validate the actual Dart/RC source contract.
# MR-06C6E: current-user data participant, explicit transaction authorization required.
[CmdletBinding()]
param([ValidateSet('Audit','SelfTest','InstallerCheck','ClientContract','TransactionSelfTest','IntegratedStaging','IntegratedTrial','DataParticipantSelfTest','CoordinatorDataFixture','PrepareInstallData','PublishInstallData','UndoInstallData','FinalizeInstallData','AbortInstallData','VerifyInstallData','InstallerTransactionPreflight','ParticipantTrial','ParticipantRejectTrial')][string]$Mode = 'Audit', [string]$TransactionId, [switch]$AuthorizeDataTransaction, [ValidateSet('migration','clean','update')][string]$InstallMode='migration')
$ErrorActionPreference = 'Stop'
$script:phase = 'initialization'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Security
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$limit = 16MB
$defaults = [ordered]@{language='ru';lightTheme=$false;autoConnect=$false;startHidden=$false;skipTrayWarning=$false;autoCheckUpdates=$true}
function Assert-Plain([string]$Path,[bool]$Directory) {
    $i = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $i.PSIsContainer -ne $Directory) { throw 'Unexpected path type or reparse point.' }
}
function Exists-Entry([string]$Path) { return $null -ne (Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue) }
function Get-Bytes([string]$Path,[long]$Max) {
    Assert-Plain $Path $false
    $f=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if($f.Length -le 0 -or $f.Length -gt $Max){throw 'Invalid data size.'}
        $b=[byte[]]::new([int]$f.Length); $offset=0
        while($offset -lt $b.Length){$n=$f.Read($b,$offset,$b.Length-$offset);if($n -eq 0){throw 'Incomplete data read.'};$offset+=$n}
        return ,$b
    } finally {$f.Dispose()}
}
function Decode-Object([string]$Text) {
    $v=ConvertFrom-Json -InputObject $Text -ErrorAction Stop
    if($v -isnot [System.Management.Automation.PSCustomObject]){throw 'Expected JSON object.'}
    return $v
}
function Prop($Obj,[string]$Name) { $p=$Obj.PSObject.Properties[$Name];if($null -eq $p){return $null};return ,($p.Value) }
function Protect-Bytes([byte[]]$Bytes) { return ,([Security.Cryptography.ProtectedData]::Protect($Bytes,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)) }
function Read-Protected([byte[]]$Bytes) {
    $plain=[Security.Cryptography.ProtectedData]::Unprotect($Bytes,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    try { return (Decode-Object ($utf8.GetString($plain))) } finally {[Array]::Clear($plain,0,$plain.Length)}
}
function Encode-Object($Obj) { return ,($utf8.GetBytes((ConvertTo-Json -InputObject $Obj -Depth 20 -Compress))) }
function Same-Bytes([byte[]]$A,[byte[]]$B) {
    if($A.Length -ne $B.Length){return $false}
    for($i=0;$i -lt $A.Length;$i++){if($A[$i] -ne $B[$i]){return $false}}
    return $true
}
function Get-Plan([string]$Root) {
    $script:phase = 'source-paths'
    Assert-Plain $Root $true
    $oldParent=Join-Path $Root 'NovaLink'; $old=Join-Path $oldParent 'NovaLink'
    $newParent=Join-Path $Root 'MoonRoad'; $new=Join-Path $newParent 'MoonRoad'
    foreach($d in @($oldParent,$old,$newParent,$new)) {if(Exists-Entry $d){Assert-Plain $d $true}}
    $settings=Join-Path $old 'settings.json'; $vault=Join-Path $old 'flutter_secure_storage.dat'
    $hasSettings=Exists-Entry $settings; $hasVault=Exists-Entry $vault
    if(!$hasSettings -and (Exists-Entry "$settings.previous")){throw 'Current settings missing; previous copy exists.'}
    if(!$hasSettings){throw 'No current NovaLink settings. Legacy-only or clean installation requires a separate path.'}
    if(!$hasVault){throw 'No current DPAPI vault. Empty or legacy-credential-only installation requires a separate path.'}
    $settingsBytes=Get-Bytes $settings 1MB; $vaultBytes=Get-Bytes $vault $limit
    $script:phase = 'settings-schema'
    $obj=Decode-Object ($utf8.GetString($settingsBytes)); $raw=Prop $obj 'settings'
    if((Prop $obj 'schemaVersion') -ne 1 -or $raw -isnot [System.Management.Automation.PSCustomObject]){throw 'Unsupported settings schema.'}
    $newSettings=[ordered]@{}
    foreach($name in $defaults.Keys){
        $key="novalink.$name"; $p=$raw.PSObject.Properties[$key]
        if($null -eq $p){if($name -notin @('skipTrayWarning','autoCheckUpdates')){throw 'Missing required settings field.'};$value=$defaults[$name]}
        else{$value=$p.Value}
        if($name -eq 'language'){if($value -isnot [string] -or $value -cnotin @('ru','en')){throw 'Invalid language.'}}
        elseif($value -isnot [bool]){throw 'Invalid setting type.'}
        # The MR-05 client still uses novalink.* internally. Only the directory changes.
        $newSettings[$key]=$value
    }
    $script:phase = 'dpapi-and-legacy-records'
    $map=Read-Protected $vaultBytes; $newMap=[ordered]@{}; $profileCount=0; $ruleCount=0
    foreach($p in $map.PSObject.Properties){
        if($p.Name -cnotin @('novalink.profiles.v1','novalink.split.v1') -or $p.Value -isnot [string]){throw 'Unexpected secure record; migration refused.'}
        $record=Decode-Object $p.Value
        if((Prop $record 'schema') -ne 1){throw 'Unsupported legacy secure schema.'}
        if($p.Name -ceq 'novalink.profiles.v1'){
            $profiles=Prop $record 'profiles'; $selected=Prop $record 'selected'
            if($profiles -isnot [array]){throw 'Invalid profile collection.'}
            $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach($link in $profiles){if($link -isnot [string] -or !$link.StartsWith('vless://',[StringComparison]::OrdinalIgnoreCase) -or !$seen.Add($link)){throw 'Invalid profile entry.'}}
            if($null -ne $selected -and ($selected -isnot [string] -or !$seen.Contains($selected))){throw 'Invalid selected profile.'}
            $profileCount=$profiles.Count
            $newMap[$p.Name]=$p.Value
        } else {
            $addresses=Prop $record 'addresses'; $domains=Prop $record 'domains'
            if((Prop $record 'enabled') -isnot [bool] -or (Prop $record 'mode') -cnotin @('include','exclude') -or $addresses -isnot [array] -or ($null -ne $domains -and $domains -isnot [array])){throw 'Invalid split rules.'}
            foreach($entry in (@($addresses)+@($domains))){if($null -ne $entry -and ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry))){throw 'Invalid split rule entry.'}}
            $ruleCount=$addresses.Count; if($null -ne $domains){$ruleCount+=$domains.Count}
            $newMap[$p.Name]=$p.Value
        }
    }
    if($newMap.Count -eq 0){throw 'No recognized secure records.'}
    return [pscustomobject]@{Old=$old;NewParent=$newParent;New=$new;SettingsPath=$settings;VaultPath=$vault;SettingsBytes=$settingsBytes;VaultBytes=$vaultBytes;NewSettings=$newSettings;NewMap=$newMap;Profiles=$profileCount;Rules=$ruleCount;TargetExists=(Exists-Entry $new)}
}
function Write-New([string]$Path,[byte[]]$Bytes){
    $f=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$f.Write($Bytes,0,$Bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
}
# Only invoked by SelfTest in this revision. Caller must be the same user as the source.
function Invoke-Migration([string]$Root){
    $p=Get-Plan $Root
    $script:phase = 'target-collision'
    if($p.TargetExists){throw 'MoonRoad data already exists; refusing to overwrite.'}
    if(!(Exists-Entry $p.NewParent)){[IO.Directory]::CreateDirectory($p.NewParent)|Out-Null}
    Assert-Plain $p.NewParent $true
    $script:phase = 'staging'
    $stage=Join-Path $p.NewParent ('.migration-'+[Guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($stage)|Out-Null
    try{
        Assert-Plain $stage $true
        $settings=Encode-Object ([ordered]@{schemaVersion=1;settings=$p.NewSettings})
        $plain=Encode-Object $p.NewMap
        try{$encrypted=Protect-Bytes $plain}finally{[Array]::Clear($plain,0,$plain.Length)}
        $sf=Join-Path $stage 'settings.json';$vf=Join-Path $stage 'flutter_secure_storage.dat'
        Write-New $sf $settings;Write-New $vf $encrypted
        if(!(Same-Bytes (Get-Bytes $sf 1MB) $settings)){throw 'Settings verification failed.'}
        $script:phase = 'staged-verification'
        $check=Read-Protected (Get-Bytes $vf $limit)
        if(@($check.PSObject.Properties).Count -ne $p.NewMap.Count){throw 'Vault verification failed.'}
        foreach($key in $p.NewMap.Keys){if((Prop $check $key) -cne $p.NewMap[$key]){throw 'Vault verification failed.'}}
        if(!(Same-Bytes (Get-Bytes $p.SettingsPath 1MB) $p.SettingsBytes) -or !(Same-Bytes (Get-Bytes $p.VaultPath $limit) $p.VaultBytes)){throw 'Source changed during migration.'}
        if(Exists-Entry $p.New){throw 'MoonRoad data appeared during migration.'}
        $script:phase = 'commit-directory'
        [IO.Directory]::Move($stage,$p.New)
        return $p
    } finally {
        if(Exists-Entry $stage){Assert-Plain $stage $true;foreach($n in @('settings.json','flutter_secure_storage.dat')){$f=Join-Path $stage $n;if(Exists-Entry $f){Assert-Plain $f $false;[IO.File]::Delete($f)}};[IO.Directory]::Delete($stage,$false)}
    }
}
# Strict existence check: access errors are not mistaken for clean installations.
function Test-EntryStrict([string]$Path) {
    try { [void][IO.File]::GetAttributes($Path); return $true }
    catch [IO.FileNotFoundException] { return $false }
    catch [IO.DirectoryNotFoundException] { return $false }
}
# Existing backup directories are not active MoonRoad data and must not be
# moved, opened or overwritten. A transaction directory or any other entry
# remains a conflict; this exception only accepts the prior backup naming contract.
function Assert-DataBackupParent([string]$Parent,[bool]$AllowActive=$false) {
    Assert-Plain $Parent $true
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $owner=(Get-Acl -LiteralPath $Parent -ErrorAction Stop).GetOwner([Security.Principal.SecurityIdentifier]).Value
    if($owner -cne $sid){throw 'Existing MoonRoad data parent belongs to another identity.'}
    foreach($item in @(Get-ChildItem -LiteralPath $Parent -Force -ErrorAction Stop)) {
        if($item.Name -cnotmatch '^MoonRoad_PreMigrationBackup_[0-9a-f]{32}$' -and !($AllowActive -and $item.Name -ceq 'MoonRoad')){throw 'Unexpected entry in existing MoonRoad data parent.'}
        Assert-Plain $item.FullName $true
    }
}
function Get-InstallerPlan([string]$Root,[bool]$LegacyInstalled,[bool]$MoonRoadInstalled=$false,[bool]$PreserveExistingTarget=$false) {
    if($LegacyInstalled -and $MoonRoadInstalled){throw 'Conflicting product identities.'}
    $script:phase='installer-paths'
    Assert-Plain $Root $true
    $oldParent=Join-Path $Root 'NovaLink'; $old=Join-Path $oldParent 'NovaLink'
    $newParent=Join-Path $Root 'MoonRoad'; $new=Join-Path $newParent 'MoonRoad'
    $hasOldParent=Test-EntryStrict $oldParent; $hasNewParent=Test-EntryStrict $newParent
    if($hasOldParent){Assert-Plain $oldParent $true}
    if($hasNewParent){Assert-Plain $newParent $true}
    $hasOld=Test-EntryStrict $old; $hasNew=Test-EntryStrict $new
    if($hasOld){Assert-Plain $old $true}
    if($hasNew){Assert-Plain $new $true}
    $script:phase='installer-classification'
    # A registered MoonRoad installation takes precedence over retained legacy
    # data. Never replay a migration merely because NovaLink AppData still exists.
    if($MoonRoadInstalled){
        if($hasNewParent){
            foreach($item in @(Get-ChildItem -LiteralPath $newParent -Force)){
                if($item.Name -cne 'MoonRoad' -and $item.Name -cnotmatch '^MoonRoad_PreMigrationBackup_[0-9a-f]{32}$'){throw 'Pending or unknown MoonRoad data entry.'}
                Assert-Plain $item.FullName $true
            }
        }
        return [pscustomobject]@{Kind='PRESERVE_EXISTING';Profiles=0;Rules=0}
    }
    if($hasOldParent -and !$hasOld){
        $entries=@(Get-ChildItem -LiteralPath $oldParent -Force)
        foreach($item in $entries){
            if($item.Name -cnotmatch '^NovaLink_PreMoonRoad_[0-9a-f]{32}$'){throw 'Incomplete legacy data layout; manual review required.'}
            Assert-Plain $item.FullName $true
        }
        if($entries.Count -eq 0){throw 'Incomplete legacy data layout; manual review required.'}
    }
    if($hasNewParent -and !$hasNew){Assert-DataBackupParent $newParent}
    if($hasNew){
        if($hasOld -or $LegacyInstalled){
            if(!($PreserveExistingTarget -and $LegacyInstalled -and $hasOld)){throw 'Both legacy and destination data may exist; refusing conflict.'}
            Assert-DataBackupParent $newParent $true
            $p=Get-Plan $Root
            return [pscustomobject]@{Kind='LEGACY_READY';Profiles=$p.Profiles;Rules=$p.Rules}
        }
        return [pscustomobject]@{Kind='PRESERVE_EXISTING';Profiles=0;Rules=0}
    }
    if(!$hasOld){
        if($LegacyInstalled){throw 'Legacy product installed but no current user data; explicit empty migration path required.'}
        return [pscustomobject]@{Kind='CLEAN';Profiles=0;Rules=0}
    }
    $p=Get-Plan $Root
    if($p.TargetExists -or (Test-EntryStrict $new)){throw 'Destination appeared during check.'}
    return [pscustomobject]@{Kind='LEGACY_READY';Profiles=$p.Profiles;Rules=$p.Rules}
}
function Get-DataRegisteredProduct {
    $key='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
    try {
        $entry=$base.OpenSubKey($key,$false)
        if($null -eq $entry){return 'None'}
        try {
            $name=$entry.GetValue('DisplayName','');$version=$entry.GetValue('DisplayVersion','')
            if($name -ceq 'NovaLink' -and $version -ceq '0.9.9'){return 'NovaLink'}
            if($name -ceq 'MoonRoad' -and $version -cin @('1.0.0','1.0.1')){return 'MoonRoad'}
            throw 'Unexpected product registration.'
        } finally {$entry.Dispose()}
    } finally {$base.Dispose()}
}
function Test-LegacyRegistration {return ((Get-DataRegisteredProduct) -ceq 'NovaLink')}
function Assert-PlanKind([string]$Root,[bool]$LegacyInstalled,[string]$Expected){
    if((Get-InstallerPlan $Root $LegacyInstalled).Kind -cne $Expected){throw 'Installer plan mismatch.'}
}
function Assert-PlanRefused([string]$Root,[bool]$LegacyInstalled){
    $refused=$false;try{Get-InstallerPlan $Root $LegacyInstalled|Out-Null}catch{$refused=$true}
    if(!$refused){throw 'Unsafe installer plan accepted.'}
}
# Development-only check: fail if the actual checkout disagrees with the migration.
# Literal checks are a source compatibility guard, not an execution of the Dart reader.
function Assert-ClientContract {
    $script:phase='client-contract'
    $app=Split-Path -Parent $PSScriptRoot
    $source=@{}
    foreach($name in @('lib\main.dart','lib\storage\settings_store.dart','lib\storage\profile_store.dart','lib\storage\split_store.dart','windows\runner\Runner.rc')){
        $path=Join-Path $app $name
        Assert-Plain $path $false
        $source[$name]=[IO.File]::ReadAllText($path)
    }
    foreach($name in $defaults.Keys){
        $literal="'novalink.$name'"
        foreach($file in @('lib\main.dart','lib\storage\settings_store.dart')){
            if(!$source[$file].Contains($literal)){throw 'Client settings key contract differs.'}
        }
    }
    if(!$source['lib\storage\profile_store.dart'].Contains("'novalink.profiles.v1'") -or !$source['lib\storage\profile_store.dart'].Contains('schema == 1')){throw 'Client profile key or legacy schema differs.'}
    if(!$source['lib\storage\split_store.dart'].Contains("'novalink.split.v1'")){throw 'Client split key differs.'}
    foreach($file in @('lib\main.dart','lib\storage\settings_store.dart','lib\storage\profile_store.dart','lib\storage\split_store.dart')){
        if($source[$file] -match "['`"]moonroad\.(profiles\.v1|split\.v1|language|lightTheme|autoConnect|startHidden|skipTrayWarning|autoCheckUpdates)['`"]"){throw 'Mixed client storage namespaces.'}
    }
    $rc=$source['windows\runner\Runner.rc']
    if($rc -cnotmatch 'VALUE\s+"CompanyName"\s*,\s*"MoonRoad"' -or $rc -cnotmatch 'VALUE\s+"ProductName"\s*,\s*"MoonRoad"'){throw 'Client application metadata differs.'}
    Write-Output 'PASS: MR-06C6A actual client source keys and MoonRoad metadata'
}
function SelfTest {
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-MR06A-'+[Guid]::NewGuid().ToString('N'))
    try{
        [IO.Directory]::CreateDirectory($root)|Out-Null
        Assert-PlanKind $root $false 'CLEAN'
        Assert-PlanRefused $root $true
        $retained=Join-Path $root 'MoonRoad\MoonRoad';[IO.Directory]::CreateDirectory($retained)|Out-Null
        Assert-PlanKind $root $false 'PRESERVE_EXISTING'
        Assert-PlanRefused $root $true
        [IO.Directory]::Delete($retained,$false);[IO.Directory]::Delete((Join-Path $root 'MoonRoad'),$false)
        Write-Output 'PASS: installer clean, retained-data and missing-legacy-data decisions'
        $old=Join-Path $root 'NovaLink\NovaLink';[IO.Directory]::CreateDirectory($old)|Out-Null
        $settings=[ordered]@{};foreach($n in $defaults.Keys){$settings["novalink.$n"]=$defaults[$n]};$settings['novalink.language']='en';$settings['novalink.autoConnect']=$true
        $s=Encode-Object ([ordered]@{schemaVersion=1;settings=$settings})
        $link='vless://00000000-0000-4000-8000-000000000001@example.invalid:443?security=tls&type=tcp#Test'
        $map=[ordered]@{'novalink.profiles.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;profiles=@($link);selected=$link});'novalink.split.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;enabled=$true;mode='include';addresses=@('192.0.2.0/24');domains=@('example.invalid')})}
        $v=Protect-Bytes (Encode-Object $map)
        $sf=Join-Path $old 'settings.json';$vf=Join-Path $old 'flutter_secure_storage.dat';Write-New $sf $s;Write-New $vf $v
        $plan=Get-Plan $root;if($plan.Profiles -ne 1 -or $plan.Rules -ne 2 -or $plan.TargetExists){throw 'Fixture audit failed.'};Write-Output 'PASS: DPAPI audit and counts'
        Assert-PlanKind $root $true 'LEGACY_READY'
        $p=Invoke-Migration $root
        Assert-PlanRefused $root $true
        if((Get-InstallerPlan $root $false $true).Kind -cne 'PRESERVE_EXISTING'){throw 'Registered MoonRoad update must not remigrate retained legacy data.'}
        Write-Output 'PASS: installer legacy-ready, target-conflict and registered MoonRoad preservation decisions'
        if(!(Same-Bytes (Get-Bytes $sf 1MB) $s) -or !(Same-Bytes (Get-Bytes $vf $limit) $v)){throw 'Legacy files changed.'};Write-Output 'PASS: legacy files unchanged'
        $newSettings=Decode-Object ($utf8.GetString((Get-Bytes (Join-Path $p.New 'settings.json') 1MB)))
        $values=Prop $newSettings 'settings'
        if(@($values.PSObject.Properties).Count -ne $settings.Count){throw 'Settings key count mismatch.'}
        foreach($key in $settings.Keys){
            $actual=Prop $values $key
            if($null -eq $actual -or $actual.GetType() -ne $settings[$key].GetType() -or $actual -cne $settings[$key]){throw 'Settings key or value mismatch.'}
        }
        if(@($values.PSObject.Properties | Where-Object Name -Like 'moonroad.*').Count -ne 0){throw 'Unexpected renamed settings keys.'}
        $newVault=Read-Protected (Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit)
        if(@($newVault.PSObject.Properties).Count -ne $map.Count){throw 'Secure record count mismatch.'}
        foreach($key in $map.Keys){if((Prop $newVault $key) -cne $map[$key]){throw 'Secure record mismatch.'}}
        Write-Output 'PASS: settings and encrypted records migrated'
        Write-Output 'PASS: MR-06C6A fixture retains exact client keys and values'
        $before=Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit
        $refused=$false;try{Invoke-Migration $root|Out-Null}catch{$refused=$true};if(!$refused -or !(Same-Bytes $before (Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit))){throw 'Existing target overwritten.'};Write-Output 'PASS: existing target refused'
        [IO.File]::WriteAllBytes($vf,[byte[]]@(1,2,3));$refused=$false;try{Get-Plan $root|Out-Null}catch{$refused=$true};if(!$refused){throw 'Invalid DPAPI accepted.'};Write-Output 'PASS: invalid encrypted source refused'
        Write-Output 'PASS: MR-06A SELFTEST'
    } finally {if(Exists-Entry $root){Remove-Item -LiteralPath $root -Recurse -Force}}
}
# MR-06C6B1: fixture-only transaction coordinator. No live service or registry writes.
# Callbacks must implement their own ownership checks and compensating actions.
function Invoke-InstallTransaction($Steps,[scriptblock]$Checkpoint,[string]$FailAfter='') {
    $attempted=[Collections.Generic.List[object]]::new()
    try {
        foreach($step in $Steps){
            & $Checkpoint ('BEGIN '+$step.Name)
            # Register compensation before invoking work, including partially failed work.
            $attempted.Add($step)
            & $step.Apply
            & $Checkpoint ('DONE '+$step.Name)
            if($step.Name -ceq $FailAfter){throw 'INJECTED_FAILURE'}
        }
        & $Checkpoint 'COMMIT'
    } catch {
        $cause=$_
        # Stop on compensation failure. Do not remove prerequisites that recovery may need.
        try {
            & $Checkpoint 'ROLLBACK_BEGIN'
            for($i=$attempted.Count-1;$i -ge 0;$i--){
                $step=$attempted[$i]
                & $step.Undo
                & $Checkpoint ('UNDONE '+$step.Name)
            }
            & $Checkpoint 'ROLLED_BACK'
        } catch {throw 'ROLLBACK_INCOMPLETE'}
        throw $cause
    }
}
function Assert-Transaction([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Add-TransactionEvent([string]$Path,[string]$Event){
    $bytes=[Text.Encoding]::ASCII.GetBytes($Event+"`r`n")
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Append,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try{$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
}
function Test-TransactionCase([string]$FailAfter,[bool]$BreakUndo=$false){
    # No externally supplied paths. All files created in this fresh fixture root.
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-MR06C6B-'+[Guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($root)|Out-Null
    try {
        $old=Join-Path $root 'NovaLink\NovaLink';[IO.Directory]::CreateDirectory($old)|Out-Null
        $settings=[ordered]@{};foreach($n in $defaults.Keys){$settings["novalink.$n"]=$defaults[$n]}
        $link='vless://00000000-0000-4000-8000-000000000001@example.invalid:443?security=tls&type=tcp#Fixture'
        $map=[ordered]@{'novalink.profiles.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;profiles=@($link);selected=$link});'novalink.split.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;enabled=$true;mode='include';addresses=@('192.0.2.0/24');domains=@('example.invalid')})}
        $sf=Join-Path $old 'settings.json';$vf=Join-Path $old 'flutter_secure_storage.dat'
        $s=Encode-Object ([ordered]@{schemaVersion=1;settings=$settings});$v=Protect-Bytes (Encode-Object $map)
        Write-New $sf $s;Write-New $vf $v
        $p=Get-Plan $root
        $payload=Join-Path $root 'payload.fixture';$backup=Join-Path $root 'backup.fixture'
        $service=Join-Path $root 'service.fixture';$journal=Join-Path $root 'transaction.log'
        $payloadBytes=[Text.Encoding]::ASCII.GetBytes('MoonRoad synthetic payload')
        $oldService=[Text.Encoding]::ASCII.GetBytes('legacy-running')
        $newService=[Text.Encoding]::ASCII.GetBytes('moonroad-running')
        Write-New $service $oldService
        $state=@{Backup=$false;Payload=$false;Data=$false;Service=$false;Settings=$null;Vault=$null}
        $steps=@(
            [pscustomobject]@{Name='backup';Apply={
                Write-New $backup $v;$state.Backup=$true
                Assert-Transaction (Same-Bytes (Get-Bytes $backup $limit) $v) 'Backup differs.'
            };Undo={
                if($state.Backup){Assert-Transaction (Same-Bytes (Get-Bytes $backup $limit) $v) 'Backup changed.';[IO.File]::Delete($backup)}
            }},
            [pscustomobject]@{Name='payload';Apply={
                Write-New $payload $payloadBytes;$state.Payload=$true
            };Undo={
                if($state.Payload){Assert-Transaction (Same-Bytes (Get-Bytes $payload 1MB) $payloadBytes) 'Payload changed.';[IO.File]::Delete($payload)}
            }},
            [pscustomobject]@{Name='data';Apply={
                $m=Invoke-Migration $root
                $state.Data=$true
                $state.Settings=Get-Bytes (Join-Path $m.New 'settings.json') 1MB
                $state.Vault=Get-Bytes (Join-Path $m.New 'flutter_secure_storage.dat') $limit
                Assert-Transaction ($m.Profiles -eq 1 -and $m.Rules -eq 2) 'Migrated counts differ.'
            };Undo={
                if($state.Data){
                    Assert-Plain $p.NewParent $true;Assert-Plain $p.New $true
                    $entries=@(Get-ChildItem -LiteralPath $p.New -Force)
                    Assert-Transaction ($entries.Count -eq 2 -and @($entries | Where-Object {$_.Name -cnotin @('settings.json','flutter_secure_storage.dat')}).Count -eq 0) 'Unknown migrated files.'
                    $targetSettings=Join-Path $p.New 'settings.json';$targetVault=Join-Path $p.New 'flutter_secure_storage.dat'
                    Assert-Transaction ((Same-Bytes (Get-Bytes $targetSettings 1MB) $state.Settings) -and (Same-Bytes (Get-Bytes $targetVault $limit) $state.Vault)) 'Migrated files changed.'
                    [IO.File]::Delete($targetSettings);[IO.File]::Delete($targetVault);[IO.Directory]::Delete($p.New,$false)
                    if(@(Get-ChildItem -LiteralPath $p.NewParent -Force).Count -eq 0){[IO.Directory]::Delete($p.NewParent,$false)}
                }
            }},
            [pscustomobject]@{Name='service';Apply={
                # Simulate SCM state using a file. Never invoke SCM here.
                Assert-Transaction (Same-Bytes (Get-Bytes $service 1MB) $oldService) 'Old service fixture differs.'
                $state.Service=$true;[IO.File]::WriteAllBytes($service,$newService)
            };Undo={
                if($state.Service){
                    if($BreakUndo){throw 'INJECTED_UNDO_FAILURE'}
                    Assert-Transaction (Same-Bytes (Get-Bytes $service 1MB) $newService) 'Service fixture changed.'
                    [IO.File]::WriteAllBytes($service,$oldService)
                }
            }},
            [pscustomobject]@{Name='verify';Apply={
                Assert-Transaction (Same-Bytes (Get-Bytes $service 1MB) $newService) 'Service fixture not running.'
                $actual=Read-Protected (Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit)
                foreach($key in $map.Keys){Assert-Transaction ((Prop $actual $key) -ceq $map[$key]) 'Migrated record differs.'}
                Assert-Transaction (Same-Bytes (Get-Bytes $payload 1MB) $payloadBytes) 'Payload verification failed.'
            };Undo={}}
        )
        $failure=''
        try{Invoke-InstallTransaction $steps {param($event) Add-TransactionEvent $journal $event} $FailAfter}catch{$failure=$_.Exception.Message}
        $events=[IO.File]::ReadAllLines($journal)
        Assert-Transaction ((Same-Bytes (Get-Bytes $sf 1MB) $s) -and (Same-Bytes (Get-Bytes $vf $limit) $v)) 'Original data changed.'
        if($BreakUndo){
            Assert-Transaction ($failure -ceq 'ROLLBACK_INCOMPLETE' -and $events[-1] -ceq 'ROLLBACK_BEGIN') 'Rollback failure was swallowed.'
            Assert-Transaction ((Exists-Entry $p.New) -and (Exists-Entry $backup) -and (Exists-Entry $payload)) 'Recovery prerequisites were removed.'
            Write-Output 'PASS: rollback failure reported; fixture recovery prerequisites retained'
        }elseif($FailAfter -ne ''){
            Assert-Transaction ($failure -ceq 'INJECTED_FAILURE' -and $events[-1] -ceq 'ROLLED_BACK') 'Expected rollback not completed.'
            Assert-Transaction (!(Exists-Entry $p.New) -and !(Exists-Entry $payload) -and !(Exists-Entry $backup)) 'Fixture artifacts remain.'
            Assert-Transaction (Same-Bytes (Get-Bytes $service 1MB) $oldService) 'Legacy service fixture not restored.'
            $expected=@();foreach($step in $steps){$expected+=('UNDONE '+$step.Name);if($step.Name -ceq $FailAfter){break}}
            [array]::Reverse($expected)
            Assert-Transaction ((@($events | Where-Object {$_ -like 'UNDONE *'}) -join '|') -ceq ($expected -join '|')) 'Compensation order differs.'
            Write-Output ('PASS: injected failure after '+$FailAfter+'; reverse rollback verified')
        }else{
            Assert-Transaction ($failure -ceq '' -and $events[-1] -ceq 'COMMIT') 'Fixture commit failed.'
            Assert-Transaction ((Exists-Entry $p.New) -and (Exists-Entry $backup) -and (Exists-Entry $payload)) 'Committed fixture incomplete.'
            Assert-Transaction (Same-Bytes (Get-Bytes $service 1MB) $newService) 'Committed service fixture differs.'
            Write-Output 'PASS: fixture commit; original DPAPI data retained'
        }
    }finally{
        # Remove only our uniquely generated test root, including simulated recovery evidence.
        if(Exists-Entry $root){Remove-Item -LiteralPath $root -Recurse -Force}
    }
}
function TransactionSelfTest {
    $script:phase='transaction-fixtures'
    Test-TransactionCase ''
    foreach($name in @('backup','payload','data','service','verify')){Test-TransactionCase $name}
    Test-TransactionCase 'service' $true
    Write-Output 'PASS: MR-06C6B1 TRANSACTION FIXTURES (DPAPI real; SCM simulated)'
}

# MR-06C6B2: isolated data/payload staging + existing real reversible SCM trial.
# No live AppData writes and no permanent service commit.
function Assert-IntegratedServiceRestored {
    $oldService=Get-Service -Name 'NovaLink.Service' -ErrorAction Stop
    Assert-Transaction ($oldService.Status -eq 'Running') 'Legacy service is not running.'
    $newService=Get-Service -Name 'MoonRoad.Service' -ErrorAction SilentlyContinue
    Assert-Transaction ($null -eq $newService) 'Temporary service still exists.'
}
function New-IntegratedPrivateRoot([string]$Path) {
    if(Test-EntryStrict $Path){throw 'Trial directory already exists.'}
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetOwner($sid)
    $acl.SetAccessRuleProtection($true,$false)
    foreach($id in @($sid,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'))){
        $rule=[Security.AccessControl.FileSystemAccessRule]::new($id,[Security.AccessControl.FileSystemRights]::FullControl,([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
        $acl.AddAccessRule($rule)
    }
    [IO.Directory]::CreateDirectory($Path,$acl)|Out-Null
    Assert-Plain $Path $true
    $actual=Get-Acl -LiteralPath $Path
    Assert-Transaction ($actual.AreAccessRulesProtected -and $actual.GetOwner([Security.Principal.SecurityIdentifier]).Value -eq $sid.Value) 'Unexpected trial ACL.'
    foreach($rule in $actual.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
        Assert-Transaction ($rule.IdentityReference.Value -in @($sid.Value,'S-1-5-18') -and $rule.AccessControlType -eq 'Allow') 'Unexpected trial access entry.'
    }
}
function Remove-IntegratedFiles([string]$Directory,[string[]]$Names){
    if(!(Test-EntryStrict $Directory)){return}
    Assert-Plain $Directory $true
    $items=@(Get-ChildItem -LiteralPath $Directory -Force)
    foreach($item in $items){
        Assert-Transaction ($item.Name -cin $Names) 'Unexpected staging entry; preserve directory.'
        Assert-Plain $item.FullName $false
    }
    foreach($item in $items){[IO.File]::Delete($item.FullName)}
    [IO.Directory]::Delete($Directory,$false)
}
function Assert-IntegratedSource($Plan){
    Assert-Transaction ((Same-Bytes (Get-Bytes $Plan.SettingsPath 1MB) $Plan.SettingsBytes) -and (Same-Bytes (Get-Bytes $Plan.VaultPath $limit) $Plan.VaultBytes)) 'Original user data changed.'
    Assert-Transaction (!(Test-EntryStrict $Plan.New)) 'Live MoonRoad data appeared; do not retry.'
}
function IntegratedTrial([bool]$UseService){
    $script:phase='integrated-preflight'
    if(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue){throw 'Client is running.'}
    $liveRoot=[Environment]::GetFolderPath('ApplicationData')
    Assert-Transaction (![string]::IsNullOrWhiteSpace($liveRoot)) 'ApplicationData unavailable.'
    Assert-Transaction (Test-LegacyRegistration) 'Expected legacy installation.'
    Assert-Transaction ((Get-InstallerPlan $liveRoot $true).Kind -ceq 'LEGACY_READY') 'Unexpected data layout.'
    $live=Get-Plan $liveRoot
    Assert-IntegratedServiceRestored
    $repo=Split-Path -Parent $PSScriptRoot
    $release=Join-Path $repo 'build\windows\x64\runner\Release'
    $wrapper=Join-Path $PSScriptRoot 'Start-MoonRoadAutoServiceCheck.ps1'
    $ps=Join-Path $PSHOME 'powershell.exe'
    Assert-Plain $release $true
    Assert-Plain (Join-Path $release 'service') $true
    Assert-Plain (Join-Path $release 'core') $true
    $payloadSpec=[ordered]@{
        'MoonRoad.exe'='MoonRoad.exe';
        'MoonRoad.Service.DesktopBridge.exe'='MoonRoad.Service.DesktopBridge.exe';
        'MoonRoad.Service.exe'='service\MoonRoad.Service.exe';
        'xray.exe'='core\xray.exe';
        'wintun.dll'='core\wintun.dll'
    }
    $payloadHashes=@{}
    foreach($name in $payloadSpec.Keys){
        $src=Join-Path $release $payloadSpec[$name];Assert-Plain $src $false
        $payloadHashes[$name]=(Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
    }
    Assert-Transaction ($payloadHashes['xray.exe'] -ieq '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185') 'Unexpected Xray hash.'
    Assert-Transaction ($payloadHashes['wintun.dll'] -ieq 'e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce') 'Unexpected Wintun hash.'
    if($UseService){
        foreach($file in @($wrapper,(Join-Path $repo 'build\mr06c5\MoonRoad-AutoServiceCheck-0.9.10-x64.exe'))){Assert-Plain $file $false}
    }
    $temp=[IO.Path]::GetTempPath();Assert-Plain $temp $true
    $root=Join-Path $temp ('MoonRoad-MR06C6B2-'+[Guid]::NewGuid().ToString('N'))
    Write-Output ('MR-06C6B2 staging: ' + $root)
    New-IntegratedPrivateRoot $root
    $journal=Join-Path $root 'transaction.log'
    $oldParent=Join-Path $root 'NovaLink';$old=Join-Path $oldParent 'NovaLink'
    $newParent=Join-Path $root 'MoonRoad';$new=Join-Path $newParent 'MoonRoad'
    $payload=Join-Path $root 'payload'
    $state=@{ServiceStarted=$false;ServicePassed=$false;DataVerified=$false}
    $steps=@(
        [pscustomobject]@{Name='backup';Apply={
            $script:phase='integrated-backup'
            [IO.Directory]::CreateDirectory($old)|Out-Null
            Write-New (Join-Path $old 'settings.json') $live.SettingsBytes
            Write-New (Join-Path $old 'flutter_secure_storage.dat') $live.VaultBytes
            $copy=Get-Plan $root
            Assert-Transaction ((Same-Bytes $copy.SettingsBytes $live.SettingsBytes) -and (Same-Bytes $copy.VaultBytes $live.VaultBytes)) 'Backup differs.'
            Write-Output 'PASS: actual encrypted source copied to private staging'
        };Undo={
            Remove-IntegratedFiles $old @('settings.json','flutter_secure_storage.dat')
            if(Test-EntryStrict $oldParent){Assert-Plain $oldParent $true;[IO.Directory]::Delete($oldParent,$false)}
        }},
        [pscustomobject]@{Name='payload';Apply={
            $script:phase='integrated-payload'
            [IO.Directory]::CreateDirectory($payload)|Out-Null
            foreach($name in $payloadSpec.Keys){
                $src=Join-Path $release $payloadSpec[$name];Assert-Plain $src $false
                $dst=Join-Path $payload $name
                [IO.File]::Copy($src,$dst,$false)
                Assert-Transaction ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ieq $payloadHashes[$name]) 'Staged payload hash differs.'
            }
            Write-Output 'PASS: five real build components staged and hashed'
        };Undo={Remove-IntegratedFiles $payload @($payloadSpec.Keys)}},
        [pscustomobject]@{Name='data';Apply={
            $script:phase='integrated-data'
            $m=Invoke-Migration $root
            Assert-Transaction ($m.Profiles -eq $live.Profiles -and $m.Rules -eq $live.Rules) 'Migrated counts differ.'
            $check=Read-Protected (Get-Bytes (Join-Path $new 'flutter_secure_storage.dat') $limit)
            Assert-Transaction (@($check.PSObject.Properties).Count -eq $live.NewMap.Count) 'Migrated record count differs.'
            foreach($key in $live.NewMap.Keys){Assert-Transaction ((Prop $check $key) -ceq $live.NewMap[$key]) 'Migrated record differs.'}
            $settings=Decode-Object ($utf8.GetString((Get-Bytes (Join-Path $new 'settings.json') 1MB)))
            $raw=Prop $settings 'settings'
            Assert-Transaction ((Prop $settings 'schemaVersion') -eq 1) 'Migrated settings schema differs.'
            foreach($key in $live.NewSettings.Keys){Assert-Transaction ((Prop $raw $key) -ceq $live.NewSettings[$key]) 'Migrated setting differs.'}
            $state.DataVerified=$true
            Write-Output ('PASS: isolated DPAPI migration; profiles={0}; splitRules={1}' -f $live.Profiles,$live.Rules)
        };Undo={
            Remove-IntegratedFiles $new @('settings.json','flutter_secure_storage.dat')
            if(Test-EntryStrict $newParent){Assert-Plain $newParent $true;[IO.Directory]::Delete($newParent,$false)}
        }}
    )
    if($UseService){
        $steps+= [pscustomobject]@{Name='service';Apply={
            $script:phase='integrated-service'
            Assert-IntegratedSource $live
            Assert-IntegratedServiceRestored
            # The existing compiled installer owns SCM mutation and unconditional compensation.
            # Never elevate this user-data script or pass the temporary vault to the worker.
            $state.ServiceStarted=$true
            Write-Host 'MR-06C6B2: confirm UAC for the reversible service trial.'
            $output=@(& $ps -NoLogo -NoProfile -ExecutionPolicy Bypass -File $wrapper -UiProtocol)
            $code=$LASTEXITCODE
            $output | Write-Output
            Assert-Transaction ($code -eq 0 -and $output -ccontains 'MRUI DONE' -and $output -ccontains 'PASS: MR-06C5 NORMAL-USER IPC AND INSTALLER AUTO TRIAL') 'Service trial did not complete successfully.'
            Assert-IntegratedServiceRestored
            $state.ServicePassed=$true
            Write-Output 'PASS: real SCM trial and normal-user IPC; legacy service restored'
        };Undo={
            # A failed restore must preserve staged evidence, not delete prerequisites.
            # The existing elevated Recover mode is separate and is not launched blindly.
            if($state.ServiceStarted){Assert-IntegratedServiceRestored}
        }}
    }
    $steps+= [pscustomobject]@{Name='verify';Apply={
        $script:phase='integrated-verification'
        Assert-Transaction ($state.DataVerified -and (!$UseService -or $state.ServicePassed)) 'Required checks missing.'
        Assert-IntegratedSource $live
        Assert-IntegratedServiceRestored
        foreach($name in $payloadSpec.Keys){Assert-Transaction ((Get-FileHash -LiteralPath (Join-Path $payload $name) -Algorithm SHA256).Hash -ieq $payloadHashes[$name]) 'Staged payload changed.'}
        Write-Output 'PASS: original user data unchanged; staged payload verified'
    };Undo={}}
    $failure=''
    try{Invoke-InstallTransaction $steps {param($event) Add-TransactionEvent $journal $event} 'verify'}catch{$failure=$_.Exception.Message}
    # The injected failure is intentional: no commit is permitted in either mode.
    if($failure -cne 'INJECTED_FAILURE'){Write-Output ('MR-06C6B2: failed stage=' + $script:phase)}
    $script:phase='integrated-rollback'
    Assert-Transaction ($failure -ceq 'INJECTED_FAILURE') 'Trial failed or rollback incomplete; staging journal retained.'
    $events=[IO.File]::ReadAllLines($journal)
    Assert-Transaction ($events[-1] -ceq 'ROLLED_BACK' -and $events -cnotcontains 'COMMIT') 'Expected rollback not recorded.'
    $expected=@($steps | ForEach-Object {'UNDONE '+$_.Name});[array]::Reverse($expected)
    Assert-Transaction ((@($events | Where-Object {$_ -like 'UNDONE *'}) -join '|') -ceq ($expected -join '|')) 'Rollback order differs.'
    Assert-IntegratedSource $live
    Assert-IntegratedServiceRestored
    Assert-Plain $root $true
    $remaining=@(Get-ChildItem -LiteralPath $root -Force)
    Assert-Transaction ($remaining.Count -eq 1 -and $remaining[0].Name -ceq 'transaction.log') 'Unexpected remaining staging artifacts.'
    Assert-Plain $journal $false
    [IO.File]::Delete($journal);[IO.Directory]::Delete($root,$false)
    Write-Output 'PASS: injected post-verification failure; staging rolled back in reverse order'
    if($UseService){Write-Output 'PASS: MR-06C6B2 INTEGRATED REVERSIBLE TRIAL'}else{Write-Output 'PASS: MR-06C6B2 STAGING CHECK (no SCM changes)'}
}

# MR-06C6E data participant. Same-user only. The installation coordinator
# must retain the transaction ID until its machine-side commit/rollback.
# No SCM or registry changes are performed by this participant.
function Data-Hash([byte[]]$Bytes) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Data-Paths([string]$Root,[string]$Id) {
    if($Id -cnotmatch '^[0-9a-f]{32}$'){throw 'Invalid data transaction ID.'}
    Assert-Plain $Root $true
    $parent=Join-Path $Root 'MoonRoad';$tx=Join-Path $parent ('.install-data-'+$Id)
    return [pscustomobject]@{Parent=$parent;Target=(Join-Path $parent 'MoonRoad');Tx=$tx;Stage=(Join-Path $tx 'data');Journal=(Join-Path $tx 'journal.json');Id=$Id;Root=$Root;Previous=(Join-Path $parent ('MoonRoad_PreMigrationBackup_'+$Id));LegacyArchive=(Join-Path $Root ('NovaLink_Recovery_'+$Id))}
}
function Assert-DataIdle {
    if(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue){throw 'Client process is active.'}
}
function Assert-DataContent([string]$Path,$Record) {
    Assert-Plain $Path $true
    $entries=@(Get-ChildItem -LiteralPath $Path -Force)
    if($entries.Count -ne 2 -or @($entries | Where-Object {$_.Name -cnotin @('settings.json','flutter_secure_storage.dat')}).Count -ne 0){throw 'Data directory contains unexpected entries.'}
    $settings=Get-Bytes (Join-Path $Path 'settings.json') 1MB
    $vault=Get-Bytes (Join-Path $Path 'flutter_secure_storage.dat') $limit
    if((Data-Hash $settings) -cne $Record.settingsHash -or (Data-Hash $vault) -cne $Record.vaultHash){throw 'Data transaction content changed.'}
    [void](Read-Protected $vault)
}
function Read-DataJournal($Paths) {
    Assert-Plain $Paths.Parent $true;Assert-Plain $Paths.Tx $true
    $entries=@(Get-ChildItem -LiteralPath $Paths.Tx -Force)
    if(@($entries | Where-Object {$_.Name -cnotin @('journal.json','data')}).Count -ne 0){throw 'Unexpected transaction entries.'}
    return (Read-DataRecord $Paths $Paths.Journal)
}
function Read-DataRecord($Paths,[string]$RecordPath) {
    $j=Decode-Object ($utf8.GetString((Get-Bytes $RecordPath 64KB)))
    if($j.version -ne 1 -or $j.id -cne $Paths.Id -or $j.sid -cne ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)){throw 'Invalid transaction identity.'}
    foreach($n in @('sourceSettingsHash','sourceVaultHash','settingsHash','vaultHash')){if($j.$n -cnotmatch '^[0-9a-f]{64}$'){throw 'Invalid journal hash.'}}
    $created=Prop $j 'createdParent'
    if($null -ne $created -and $created -isnot [bool]){throw 'Invalid parent ownership flag.'}
    $preserved=Prop $j 'preservedTarget'
    if($null -ne $preserved -and $preserved -isnot [bool]){throw 'Invalid prior target flag.'}
    return $j
}
function Assert-DataSource([string]$Root,$Record) {
    $p=Get-Plan $Root
    if((Data-Hash $p.SettingsBytes) -cne $Record.sourceSettingsHash -or (Data-Hash $p.VaultBytes) -cne $Record.sourceVaultHash){throw 'Legacy data changed after preparation.'}
}
function Prepare-InstallData([string]$Root,[string]$Id,[bool]$PreserveExistingTarget=$false) {
    $script:phase='data-prepare'
    $paths=Data-Paths $Root $Id
    $p=Get-Plan $Root
    # Accept an existing parent containing only explicitly named backup folders.
    # Never adopt active MoonRoad storage or another transaction.
    if($p.TargetExists -and !$PreserveExistingTarget){throw 'Destination already exists.'}
    $preservedTarget=[bool]$p.TargetExists
    if(Test-EntryStrict $paths.Previous){throw 'Prior-target backup already exists.'}
    $createdParent=!(Test-EntryStrict $paths.Parent)
    if(!$createdParent){Assert-DataBackupParent $paths.Parent $preservedTarget}
    $settings=$p.SettingsBytes
    $plain=Encode-Object $p.NewMap
    try{$vault=Protect-Bytes $plain}finally{[Array]::Clear($plain,0,$plain.Length)}
    $record=[ordered]@{version=1;id=$Id;sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;createdParent=$createdParent;preservedTarget=$preservedTarget;sourceSettingsHash=(Data-Hash $p.SettingsBytes);sourceVaultHash=(Data-Hash $p.VaultBytes);settingsHash=(Data-Hash $settings);vaultHash=(Data-Hash $vault)}
    # Journal before any publication. A partial prepare is retained, never
    # mistaken for an existing valid installation or automatically deleted.
    if($createdParent){New-IntegratedPrivateRoot $paths.Parent}else{Assert-DataBackupParent $paths.Parent $preservedTarget}
    New-IntegratedPrivateRoot $paths.Tx
    Write-New $paths.Journal (Encode-Object $record)
    New-IntegratedPrivateRoot $paths.Stage
    Write-New (Join-Path $paths.Stage 'settings.json') $settings
    Write-New (Join-Path $paths.Stage 'flutter_secure_storage.dat') $vault
    $j=Read-DataJournal $paths;Assert-DataContent $paths.Stage $j
    $decoded=Read-Protected (Get-Bytes (Join-Path $paths.Stage 'flutter_secure_storage.dat') $limit)
    if(@($decoded.PSObject.Properties).Count -ne $p.NewMap.Count){throw 'Prepared vault record count differs.'}
    foreach($key in $p.NewMap.Keys){if((Prop $decoded $key) -cne $p.NewMap[$key]){throw 'Prepared vault record differs.'}}
    Assert-DataSource $Root $j
    if($preservedTarget){
        Assert-Plain $paths.Target $true
        if(Test-EntryStrict $paths.Previous){throw 'Prior-target backup appeared.'}
        # Original user's same-volume rename; no decrypted records or unknown files deleted.
        [IO.Directory]::Move($paths.Target,$paths.Previous)
        Assert-Plain $paths.Previous $true
    }
    if(Test-EntryStrict $paths.Target){throw 'Destination appeared during preparation.'}
    Write-Output ('PASS: MR-06C6E DATA PREPARED; profiles={0}; splitRules={1}' -f $p.Profiles,$p.Rules)
}
function Publish-InstallData([string]$Root,[string]$Id) {
    $script:phase='data-publish'
    $paths=Data-Paths $Root $Id;$j=Read-DataJournal $paths
    if((Test-EntryStrict $paths.Target) -or !(Test-EntryStrict $paths.Stage)){throw 'Expected unpublished data transaction.'}
    if((Prop $j 'preservedTarget') -eq $true){Assert-Plain $paths.Previous $true}
    Assert-DataSource $Root $j;Assert-DataContent $paths.Stage $j
    # Same-volume atomic rename, no overwrite. A journal survives the move.
    [IO.Directory]::Move($paths.Stage,$paths.Target)
    Assert-DataContent $paths.Target $j
    Assert-DataSource $Root $j
    Write-Output 'PASS: MR-06C6E DATA PUBLISHED (rollback journal retained)'
}
function Undo-InstallData([string]$Root,[string]$Id) {
    $script:phase='data-rollback'
    $paths=Data-Paths $Root $Id
    # A refused prepare may have made no changes at all.
    if(!(Test-EntryStrict $paths.Tx)){
        if(Test-EntryStrict $paths.Previous){throw 'Unexpected prior-target backup without transaction.'}
        return
    }
    $j=Read-DataJournal $paths;$preserved=((Prop $j 'preservedTarget') -eq $true)
    $staged=Test-EntryStrict $paths.Stage;$published=Test-EntryStrict $paths.Target
    if(!$staged){
        if(!$published -or ($preserved -and !(Test-EntryStrict $paths.Previous))){throw 'Ambiguous transaction state; preserve all data.'}
        Assert-DataContent $paths.Target $j
        [IO.Directory]::Move($paths.Target,$paths.Stage)
    }elseif($published -and (!$preserved -or (Test-EntryStrict $paths.Previous))){throw 'Ambiguous transaction state; preserve all data.'}
    Assert-DataContent $paths.Stage $j
    if($preserved){
        if(Test-EntryStrict $paths.Previous){
            Assert-Plain $paths.Previous $true
            if(Test-EntryStrict $paths.Target){throw 'Destination occupied during prior data restoration.'}
            [IO.Directory]::Move($paths.Previous,$paths.Target)
        }
        Assert-Plain $paths.Target $true
    }elseif(Test-EntryStrict $paths.Target){throw 'Destination exists after rollback.'}
    Write-Output 'PASS: MR-06C6E DATA ROLLED BACK (staging retained)'
}
function Assert-ArchivedLegacySource([string]$Path,$Record){
    Assert-Plain $Path $true
    if((Data-Hash (Get-Bytes (Join-Path $Path 'settings.json') 1MB)) -cne $Record.sourceSettingsHash -or (Data-Hash (Get-Bytes (Join-Path $Path 'flutter_secure_storage.dat') $limit)) -cne $Record.sourceVaultHash){throw 'Archived legacy data differs.'}
}
function Finish-LiveCommittedData([string]$Root,$Paths){
    # Only the existing authorized post-commit operation calls this live branch.
    if((Get-DataRegisteredProduct) -cne 'MoonRoad'){throw 'Expected successor registration.'}
    Assert-Plain $Paths.Parent $true
    $oldParent=Join-Path $Root 'NovaLink';$old=Join-Path $oldParent 'NovaLink'
    $arch=$Paths.LegacyArchive
    # Keep recoverable source bytes outside Roaming. The archive is replay
    # evidence for legacy app retirement; it is not an active settings folder.
    if(!(Test-EntryStrict $arch)){
        $local=[Environment]::GetFolderPath('LocalApplicationData');Assert-Plain $local $true
        $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $p=Join-Path $local 'MoonRoad';$recovery=Join-Path $p 'Recovery'
        foreach($d in @($p,$recovery)){
            if(!(Test-EntryStrict $d)){New-IntegratedPrivateRoot $d}
            Assert-Plain $d $true
            if((Get-Acl -LiteralPath $d -ErrorAction Stop).GetOwner([Security.Principal.SecurityIdentifier]).Value -cne $sid){throw 'Unexpected recovery owner.'}
        }
        $arch=Join-Path $recovery ('NovaLink_Recovery_'+$Paths.Id)
        if([IO.Path]::GetPathRoot($arch) -ine [IO.Path]::GetPathRoot($Root)){
            $arch=$Paths.LegacyArchive;Write-Warning 'Recovery retained in Roaming: LocalAppData is on another volume.'
        }
    }
    $receipt=Join-Path $arch '.moonroad-migration-receipt.json' 
    if(Test-EntryStrict $arch){Assert-Plain $arch $true}
    $hasReceipt=Test-EntryStrict $receipt
    if($hasReceipt){
        if(Test-EntryStrict $old){throw 'Legacy active storage and archived receipt both exist.'}
        if(Test-EntryStrict $Paths.Journal){throw 'Duplicate data receipts.'}
        $j=Read-DataRecord $Paths $receipt
    }else{$j=Read-DataJournal $Paths}
    if((Test-EntryStrict $Paths.Stage) -or !(Test-EntryStrict $Paths.Target)){throw 'Expected published data before finalization.'}
    Assert-DataContent $Paths.Target $j
    $previousArchive=Join-Path $arch 'PreviousMoonRoad'
    if((Prop $j 'preservedTarget') -eq $true){
        $inRoaming=Test-EntryStrict $Paths.Previous;$inArchive=Test-EntryStrict $previousArchive
        if($inRoaming -eq $inArchive){throw 'Ambiguous prior target recovery location.'}
        if($inRoaming){Assert-Plain $Paths.Previous $true}else{Assert-Plain $previousArchive $true}
    }
    if(!$hasReceipt){
        if(Test-EntryStrict $old){
            Assert-Plain $oldParent $true;Assert-Plain $old $true
            if(Test-EntryStrict $arch){throw 'Legacy archive destination exists.'}
            if(Test-EntryStrict (Join-Path $old '.moonroad-migration-receipt.json')){throw 'Unexpected legacy receipt filename.'}
            Assert-DataSource $Root $j
            [IO.Directory]::Move($old,$arch)
        }
        Assert-ArchivedLegacySource $arch $j
        # Keep the original receipt in the same-user archive for replay. No data deletion.
        Assert-Plain $Paths.Journal $false
        [IO.File]::Move($Paths.Journal,$receipt)
    }
    Assert-ArchivedLegacySource $arch $j
    if((Prop $j 'preservedTarget') -eq $true -and (Test-EntryStrict $Paths.Previous)){
        Assert-Plain $Paths.Previous $true;Assert-Plain $arch $true
        if(Test-EntryStrict $previousArchive){throw 'Prior target recovery collision.'}
        [IO.Directory]::Move($Paths.Previous,$previousArchive);Assert-Plain $previousArchive $true
    }
    if(Test-EntryStrict $Paths.Tx){Assert-Plain $Paths.Tx $true;[IO.Directory]::Delete($Paths.Tx,$false)}
    if(Test-EntryStrict $oldParent){
        Assert-Plain $oldParent $true
        if(@(Get-ChildItem -LiteralPath $oldParent -Force).Count -eq 0){[IO.Directory]::Delete($oldParent,$false)}
    }
    Write-Output 'PASS: committed legacy data archived (same-user recovery retained)'
}
function Finish-InstallData([string]$Root,[string]$Id,[bool]$Committed,[bool]$LiveRetirement=$false) {
    $script:phase='data-finish'
    $paths=Data-Paths $Root $Id
    if($Committed -and $LiveRetirement){Finish-LiveCommittedData $Root $paths;return}
    if(!$Committed -and !(Test-EntryStrict $paths.Tx)){
        if(Test-EntryStrict $paths.Previous){throw 'Unexpected prior-target backup without transaction.'}
        return
    }
    $j=Read-DataJournal $paths
    if($Committed){
        if((Test-EntryStrict $paths.Stage) -or !(Test-EntryStrict $paths.Target)){throw 'Expected published data before finalization.'}
        Assert-DataContent $paths.Target $j
    }else{
        $preserved=((Prop $j 'preservedTarget') -eq $true)
        if(!(Test-EntryStrict $paths.Stage) -or (Test-EntryStrict $paths.Target) -ne $preserved -or ($preserved -and (Test-EntryStrict $paths.Previous))){throw 'Expected rolled-back data before cleanup.'}
        if($preserved){Assert-Plain $paths.Target $true}
        Assert-DataContent $paths.Stage $j
        Remove-IntegratedFiles $paths.Stage @('settings.json','flutter_secure_storage.dat')
    }
    Assert-Plain $paths.Journal $false
    [IO.File]::Delete($paths.Journal);[IO.Directory]::Delete($paths.Tx,$false)
    $created=Prop $j 'createdParent'
    if(!$Committed -and ($null -eq $created -or $created -eq $true) -and @(Get-ChildItem -LiteralPath $paths.Parent -Force).Count -eq 0){[IO.Directory]::Delete($paths.Parent,$false)}
    Write-Output 'PASS: MR-06C6E DATA JOURNAL FINALIZED'
}
function ParticipantTrial([bool]$Reject) {
    $script:phase='participant-trial-preflight'
    Assert-DataIdle;Assert-IntegratedServiceRestored
    $liveRoot=[Environment]::GetFolderPath('ApplicationData')
    Assert-Transaction (Test-LegacyRegistration) 'Expected legacy installation.'
    Assert-Transaction ((Get-InstallerPlan $liveRoot $true).Kind -ceq 'LEGACY_READY') 'Unexpected data layout.'
    $live=Get-Plan $liveRoot
    $wrapper=Join-Path $PSScriptRoot 'Start-MoonRoadParticipantCheck.ps1';Assert-Plain $wrapper $false
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-participants-'+[Guid]::NewGuid().ToString('N'))
    Write-Output ('MR-06C6E.3 staging: '+$root)
    New-IntegratedPrivateRoot $root
    $oldParent=Join-Path $root 'NovaLink';$old=Join-Path $oldParent 'NovaLink'
    New-IntegratedPrivateRoot $oldParent;New-IntegratedPrivateRoot $old
    Write-New (Join-Path $old 'settings.json') $live.SettingsBytes
    Write-New (Join-Path $old 'flutter_secure_storage.dat') $live.VaultBytes
    $id=[Guid]::NewGuid().ToString('N')
    $script:phase='participant-data'
    Prepare-InstallData $root $id
    Publish-InstallData $root $id
    $script:phase='participant-service'
    $ps=Join-Path $PSHOME 'powershell.exe'
    $trialExit=-1
    try {
        if($Reject){& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $wrapper -RejectNewAudit}
        else{& $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $wrapper}
        $trialExit=$LASTEXITCODE
        # Explicit cancellation is not a successful trial, but must reach
        # the same verified data rollback and cleanup path as success.
        Assert-Transaction ($trialExit -in @(0,20)) 'Service participant check failed.'
    }finally{
        # If machine-side rollback is not confirmed, preserve the entire data fixture.
        Assert-IntegratedServiceRestored
        $script:phase='participant-data-rollback'
        Undo-InstallData $root $id;Finish-InstallData $root $id $false
    }
    $script:phase='participant-verify-cleanup'
    Assert-IntegratedSource $live
    Assert-Transaction (!(Test-EntryStrict (Join-Path $liveRoot 'MoonRoad'))) 'Unexpected live target.'
    Assert-IntegratedServiceRestored
    # Verify the exact private backup before deleting only its known files.
    Assert-Plain $root $true;Assert-Plain $oldParent $true;Assert-Plain $old $true
    Assert-Transaction ((Same-Bytes (Get-Bytes (Join-Path $old 'settings.json') 1MB) $live.SettingsBytes) -and (Same-Bytes (Get-Bytes (Join-Path $old 'flutter_secure_storage.dat') $limit) $live.VaultBytes)) 'Private backup changed; retain for diagnosis.'
    Assert-Transaction (@(Get-ChildItem -LiteralPath $root -Force).Count -eq 1 -and @(Get-ChildItem -LiteralPath $oldParent -Force).Count -eq 1 -and @(Get-ChildItem -LiteralPath $old -Force).Count -eq 2) 'Unexpected staging entries; retain for diagnosis.'
    Remove-IntegratedFiles $old @('settings.json','flutter_secure_storage.dat')
    [IO.Directory]::Delete($oldParent,$false);[IO.Directory]::Delete($root,$false)
    Assert-Transaction (!(Test-EntryStrict $root)) 'Temporary staging still exists.'
    if($trialExit -eq 20){
        Write-Output 'PASS: MR-06C6E.4 UAC CANCELLATION; data rolled back; staging removed'
        Write-Output 'CANCEL: MR-06C6E.4 PARTICIPANT TRIAL (exit 20)'
        exit 20
    }
    if($Reject){Write-Output 'PASS: MR-06C6E.3 PARTICIPANTS REJECT AND ROLLBACK'}else{Write-Output 'PASS: MR-06C6E.3 PARTICIPANTS PUBLISH AND ROLLBACK'}
}

function DataParticipantSelfTest {
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-data-fixture-'+[Guid]::NewGuid().ToString('N'))
    New-IntegratedPrivateRoot $root
    try {
        $old=Join-Path $root 'NovaLink\NovaLink';[void][IO.Directory]::CreateDirectory($old)
        $settings=[ordered]@{};foreach($n in $defaults.Keys){$settings['novalink.'+$n]=$defaults[$n]};$settings['fixture.extra']='retained'
        $link='vless://00000000-0000-4000-8000-000000000001@example.invalid:443?security=tls&type=tcp#Test'
        $map=[ordered]@{'novalink.profiles.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;profiles=@($link);selected=$link});'novalink.split.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;enabled=$true;mode='include';addresses=@('192.0.2.0/24');domains=@('example.invalid')})}
        $s=Encode-Object ([ordered]@{schemaVersion=1;settings=$settings});$v=Protect-Bytes (Encode-Object $map)
        $sf=Join-Path $old 'settings.json';$vf=Join-Path $old 'flutter_secure_storage.dat';Write-New $sf $s;Write-New $vf $v
        $id=[Guid]::NewGuid().ToString('N');$p=Data-Paths $root $id
        Prepare-InstallData $root $id
        if(Test-EntryStrict $p.Target){throw 'Prepare unexpectedly published data.'}
        # Reject if the legacy snapshot has changed, even if it is valid JSON.
        $settings['novalink.language']='en';[IO.File]::WriteAllBytes($sf,(Encode-Object ([ordered]@{schemaVersion=1;settings=$settings})))
        $blocked=$false;try{Publish-InstallData $root $id}catch{$blocked=$true}
        if(!$blocked -or (Test-EntryStrict $p.Target)){throw 'Changed source was published.'}
        [IO.File]::WriteAllBytes($sf,$s)
        Write-Output 'PASS: changed source refused before publication'
        # Refuse even a nonempty target created by another process.
        [void][IO.Directory]::CreateDirectory($p.Target);$sentinel=Join-Path $p.Target 'keep.txt';Write-New $sentinel ([byte[]]@(1,2,3))
        $blocked=$false;try{Publish-InstallData $root $id}catch{$blocked=$true}
        if(!$blocked -or !(Test-EntryStrict $sentinel)){throw 'Target collision was not preserved.'}
        [IO.File]::Delete($sentinel);[IO.Directory]::Delete($p.Target,$false)
        Write-Output 'PASS: target collision preserved'
        Publish-InstallData $root $id
        # Changed target must not be deleted or moved by rollback.
        $sentinel=Join-Path $p.Target 'keep.txt';Write-New $sentinel ([byte[]]@(1))
        $blocked=$false;try{Undo-InstallData $root $id}catch{$blocked=$true}
        if(!$blocked -or !(Test-EntryStrict $sentinel)){throw 'Changed destination was not preserved.'}
        [IO.File]::Delete($sentinel)
        Write-Output 'PASS: changed destination preserved during rollback'
        Undo-InstallData $root $id;Finish-InstallData $root $id $false
        if(Test-EntryStrict $p.Parent){throw 'Abort left destination parent.'}
        New-IntegratedPrivateRoot $p.Parent
        $backup=Join-Path $p.Parent ('MoonRoad_PreMigrationBackup_'+[Guid]::NewGuid().ToString('N'))
        New-IntegratedPrivateRoot $backup
        $marker=Join-Path $backup 'keep.txt';Write-New $marker ([byte[]]@(7,8,9))
        Assert-PlanKind $root $true 'LEGACY_READY'
        $unknown=Join-Path $p.Parent 'unknown';New-IntegratedPrivateRoot $unknown
        Assert-PlanRefused $root $true
        [IO.Directory]::Delete($unknown,$false)
        $id=[Guid]::NewGuid().ToString('N');$p=Data-Paths $root $id
        Prepare-InstallData $root $id;Publish-InstallData $root $id;Undo-InstallData $root $id;Finish-InstallData $root $id $false
        if(!(Same-Bytes (Get-Bytes $marker 32) ([byte[]]@(7,8,9))) -or (Test-EntryStrict $p.Target)){throw 'Backup-only parent not preserved after rollback.'}
        $id=[Guid]::NewGuid().ToString('N');$p=Data-Paths $root $id
        New-IntegratedPrivateRoot $p.Target
        $priorMarker=Join-Path $p.Target 'keep.txt';Write-New $priorMarker ([byte[]]@(4,5,6))
        if((Get-InstallerPlan $root $true $false $true).Kind -cne 'LEGACY_READY'){throw 'Explicit preservation mode refused.'}
        Prepare-InstallData $root $id $true;Publish-InstallData $root $id
        if(!(Test-EntryStrict (Join-Path $p.Previous 'keep.txt'))){throw 'Previous target was not retained.'}
        Undo-InstallData $root $id;Finish-InstallData $root $id $false
        if(!(Same-Bytes (Get-Bytes $priorMarker 32) ([byte[]]@(4,5,6))) -or (Test-EntryStrict $p.Previous)){throw 'Prior target was not restored.'}
        [IO.File]::Delete($priorMarker);[IO.Directory]::Delete($p.Target,$false)
        $id=[Guid]::NewGuid().ToString('N');$p=Data-Paths $root $id
        Prepare-InstallData $root $id;Publish-InstallData $root $id;Finish-InstallData $root $id $true
        if(!(Same-Bytes (Get-Bytes $marker 32) ([byte[]]@(7,8,9)))){throw 'Backup changed during commit.'}
        Write-Output 'PASS: existing backup-only parent preserved in commit and rollback'
        if(!(Test-EntryStrict $p.Target) -or (Test-EntryStrict $p.Tx)){throw 'Finalization failed.'}
        if(!(Same-Bytes (Get-Bytes $sf 1MB) $s) -or !(Same-Bytes (Get-Bytes $vf $limit) $v)){throw 'Original fixture changed.'}
        if(!(Same-Bytes (Get-Bytes (Join-Path $p.Target 'settings.json') 1MB) $s)){throw 'Committed settings differ.'}
        $check=Read-Protected (Get-Bytes (Join-Path $p.Target 'flutter_secure_storage.dat') $limit)
        foreach($k in $map.Keys){if((Prop $check $k) -cne $map[$k]){throw 'Committed record differs.'}}
        Write-Output 'PASS: MR-06C6E DATA PARTICIPANT SELFTEST (fixture only)'
    }finally{if(Test-EntryStrict $root){Remove-Item -LiteralPath $root -Recurse -Force}}
}

try {
    if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use 64-bit Windows PowerShell 5.1.'}
    if([Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){throw 'Interactive user required.'}
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Run as the ordinary interactive user, not elevated.'}
    if($Mode -in @('ParticipantTrial','ParticipantRejectTrial')){ParticipantTrial ($Mode -eq 'ParticipantRejectTrial');exit 0}
    if($Mode -eq 'DataParticipantSelfTest'){DataParticipantSelfTest;exit 0}
    if($Mode -eq 'CoordinatorDataFixture'){try{. (Join-Path $PSScriptRoot 'Test-MoonRoadCoordinatorDataFixture.ps1'); Invoke-MrDataFixtureTests;exit 0}catch{Write-Output ('FAIL: MR-06C6E.7B1 fixture: '+$_.Exception.Message);exit 1}}
    if($Mode -eq 'InstallerTransactionPreflight'){
        if(!$AuthorizeDataTransaction){throw 'Explicit transaction authorization required.'}
        Assert-DataIdle
        $liveRoot=[Environment]::GetFolderPath('ApplicationData')
        $product=Get-DataRegisteredProduct
        $plan=Get-InstallerPlan $liveRoot ($product -ceq 'NovaLink') ($product -ceq 'MoonRoad') ($InstallMode -ceq 'migration')
        switch($InstallMode){
            'migration' {if($product -cne 'NovaLink' -or $plan.Kind -cne 'LEGACY_READY'){throw 'Legacy data preflight refused.'}}
            'clean' {if($product -cne 'None' -or $plan.Kind -cnotin @('CLEAN','PRESERVE_EXISTING')){throw 'Clean data preflight refused.'}}
            'update' {if($product -cne 'MoonRoad' -or $plan.Kind -cne 'PRESERVE_EXISTING'){throw 'Update data preflight refused.'}}
        }
        Write-Output 'PASS: original user data preflight';exit 0
    }
    if($Mode -eq 'VerifyInstallData'){
        if(!$AuthorizeDataTransaction){throw 'Explicit transaction authorization required.'}
        Assert-DataIdle
        $liveRoot=[Environment]::GetFolderPath('ApplicationData')
        if($InstallMode -ceq 'migration'){
            $paths=Data-Paths $liveRoot $TransactionId;$j=Read-DataJournal $paths
            if((Test-EntryStrict $paths.Stage) -or !(Test-EntryStrict $paths.Target)){throw 'Expected published data.'}
            Assert-DataContent $paths.Target $j;Assert-DataSource $liveRoot $j
        }else{
            if((Get-DataRegisteredProduct) -cne 'MoonRoad'){throw 'Expected new registration.'}
            $plan=Get-InstallerPlan $liveRoot $false $true
            if($plan.Kind -cne 'PRESERVE_EXISTING'){throw 'Unexpected active data state.'}
        }
        Write-Output 'PASS: original user data verified';exit 0
    }
    if($Mode -in @('PrepareInstallData','PublishInstallData','UndoInstallData','FinalizeInstallData','AbortInstallData')){
        if(!$AuthorizeDataTransaction){throw 'Explicit transaction authorization required.'}
        Assert-DataIdle
        $liveRoot=[Environment]::GetFolderPath('ApplicationData')
        if([string]::IsNullOrWhiteSpace($liveRoot)){throw 'ApplicationData unavailable.'}
        switch($Mode){
            'PrepareInstallData' { if(!(Test-LegacyRegistration)){throw 'Expected legacy registration.'};Prepare-InstallData $liveRoot $TransactionId $true }
            'PublishInstallData' { Publish-InstallData $liveRoot $TransactionId }
            'UndoInstallData' { Undo-InstallData $liveRoot $TransactionId }
            'FinalizeInstallData' { Finish-InstallData $liveRoot $TransactionId $true $true }
            'AbortInstallData' { Finish-InstallData $liveRoot $TransactionId $false }
        }
        exit 0
    }
    if($Mode -eq 'SelfTest'){SelfTest;exit 0}
    if($Mode -eq 'TransactionSelfTest'){TransactionSelfTest;exit 0}
    if($Mode -eq 'IntegratedStaging'){IntegratedTrial $false;exit 0}
    if($Mode -eq 'IntegratedTrial'){IntegratedTrial $true;exit 0}
    if($Mode -eq 'ClientContract'){Assert-ClientContract}
    $script:phase = 'application-idle'
    if(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue){throw 'Close NovaLink and MoonRoad using the tray before auditing.'}
    $root=[Environment]::GetFolderPath('ApplicationData');if([string]::IsNullOrWhiteSpace($root)){throw 'ApplicationData unavailable.'}
    if($Mode -in @('InstallerCheck','ClientContract')){
        SelfTest
        $script:phase='installer-registry'
        $product=Get-DataRegisteredProduct
        $plan=Get-InstallerPlan $root ($product -ceq 'NovaLink') ($product -ceq 'MoonRoad')
        if($plan.Kind -ceq 'LEGACY_READY'){
            Write-Output ('PASS: installer plan={0}; profiles={1}; splitRules={2}' -f $plan.Kind,$plan.Profiles,$plan.Rules)
        } else {Write-Output ('PASS: installer plan={0}' -f $plan.Kind)}
        Write-Output 'PASS: MR-06C2 USER DATA CHECK (read-only live data)'
        if($Mode -eq 'ClientContract'){Write-Output 'PASS: MR-06C6A CLIENT CONTRACT AND DATA PREFLIGHT'}
        exit 0
    }
    $p=Get-Plan $root
    Write-Output ('PASS: current-user DPAPI readable; profiles={0}; splitRules={1}; destinationExists={2}' -f $p.Profiles,$p.Rules,$p.TargetExists)
    Write-Output 'PASS: MR-06A AUDIT (read-only)'
    exit 0
} catch {
    # Never print exception details or decrypted records: JSON/DPAPI errors can include sensitive text.
    if($Mode -in @('ParticipantTrial','ParticipantRejectTrial','DataParticipantSelfTest','CoordinatorDataFixture','PrepareInstallData','PublishInstallData','UndoInstallData','FinalizeInstallData','AbortInstallData','VerifyInstallData','InstallerTransactionPreflight')){
        Write-Output ('FAIL: MR-06C6E data phase={0}; inspect retained transaction state before retrying.' -f $script:phase)
    }elseif($Mode -in @('IntegratedStaging','IntegratedTrial')){
        Write-Output ('FAIL: MR-06C6B2 phase={0}; inspect service state and retained staging journal; do not retry.' -f $script:phase)
    }else{
    Write-Output ('FAIL: MR-06A phase={0}; no live migration was requested.' -f $script:phase)
    }
    exit 1
}
