# MR-06A: current-user DPAPI migration. Windows PowerShell 5.1, x64.
# Audit and SelfTest only at this stage; Apply is deliberately not exposed.
[CmdletBinding()]
param([ValidateSet('Audit','SelfTest')][string]$Mode = 'Audit')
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
        $newSettings["moonroad.$name"]=$value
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
            $newMap['moonroad.profiles.v1']=$p.Value
        } else {
            $addresses=Prop $record 'addresses'; $domains=Prop $record 'domains'
            if((Prop $record 'enabled') -isnot [bool] -or (Prop $record 'mode') -cnotin @('include','exclude') -or $addresses -isnot [array] -or ($null -ne $domains -and $domains -isnot [array])){throw 'Invalid split rules.'}
            foreach($entry in (@($addresses)+@($domains))){if($null -ne $entry -and ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry))){throw 'Invalid split rule entry.'}}
            $ruleCount=$addresses.Count; if($null -ne $domains){$ruleCount+=$domains.Count}
            $newMap['moonroad.split.v1']=$p.Value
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
function SelfTest {
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-MR06A-'+[Guid]::NewGuid().ToString('N'))
    try{
        $old=Join-Path $root 'NovaLink\NovaLink';[IO.Directory]::CreateDirectory($old)|Out-Null
        $settings=[ordered]@{};foreach($n in $defaults.Keys){$settings["novalink.$n"]=$defaults[$n]};$settings['novalink.language']='en';$settings['novalink.autoConnect']=$true
        $s=Encode-Object ([ordered]@{schemaVersion=1;settings=$settings})
        $link='vless://00000000-0000-4000-8000-000000000001@example.invalid:443?security=tls&type=tcp#Test'
        $map=[ordered]@{'novalink.profiles.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;profiles=@($link);selected=$link});'novalink.split.v1'=(ConvertTo-Json -Compress -InputObject @{schema=1;enabled=$true;mode='include';addresses=@('192.0.2.0/24');domains=@('example.invalid')})}
        $v=Protect-Bytes (Encode-Object $map)
        $sf=Join-Path $old 'settings.json';$vf=Join-Path $old 'flutter_secure_storage.dat';Write-New $sf $s;Write-New $vf $v
        $plan=Get-Plan $root;if($plan.Profiles -ne 1 -or $plan.Rules -ne 2 -or $plan.TargetExists){throw 'Fixture audit failed.'};Write-Output 'PASS: DPAPI audit and counts'
        $p=Invoke-Migration $root
        if(!(Same-Bytes (Get-Bytes $sf 1MB) $s) -or !(Same-Bytes (Get-Bytes $vf $limit) $v)){throw 'Legacy files changed.'};Write-Output 'PASS: legacy files unchanged'
        $newSettings=Decode-Object ($utf8.GetString((Get-Bytes (Join-Path $p.New 'settings.json') 1MB)))
        $values=Prop $newSettings 'settings';if((Prop $values 'moonroad.language') -cne 'en' -or (Prop $values 'moonroad.autoConnect') -ne $true){throw 'Settings mismatch.'}
        $newVault=Read-Protected (Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit)
        if((Prop $newVault 'moonroad.profiles.v1') -cne $map['novalink.profiles.v1'] -or (Prop $newVault 'moonroad.split.v1') -cne $map['novalink.split.v1']){throw 'Secure record mismatch.'};Write-Output 'PASS: settings and encrypted records migrated'
        $before=Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit
        $refused=$false;try{Invoke-Migration $root|Out-Null}catch{$refused=$true};if(!$refused -or !(Same-Bytes $before (Get-Bytes (Join-Path $p.New 'flutter_secure_storage.dat') $limit))){throw 'Existing target overwritten.'};Write-Output 'PASS: existing target refused'
        [IO.File]::WriteAllBytes($vf,[byte[]]@(1,2,3));$refused=$false;try{Get-Plan $root|Out-Null}catch{$refused=$true};if(!$refused){throw 'Invalid DPAPI accepted.'};Write-Output 'PASS: invalid encrypted source refused'
        Write-Output 'PASS: MR-06A SELFTEST'
    } finally {if(Exists-Entry $root){Remove-Item -LiteralPath $root -Recurse -Force}}
}
try {
    if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use 64-bit Windows PowerShell 5.1.'}
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Run as the ordinary interactive user, not elevated.'}
    if($Mode -eq 'SelfTest'){SelfTest;exit 0}
    $script:phase = 'application-idle'
    if(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue){throw 'Close NovaLink and MoonRoad using the tray before auditing.'}
    $root=[Environment]::GetFolderPath('ApplicationData');if([string]::IsNullOrWhiteSpace($root)){throw 'ApplicationData unavailable.'}
    $p=Get-Plan $root
    Write-Output ('PASS: current-user DPAPI readable; profiles={0}; splitRules={1}; destinationExists={2}' -f $p.Profiles,$p.Rules,$p.TargetExists)
    Write-Output 'PASS: MR-06A AUDIT (read-only)'
    exit 0
} catch {
    # Never print exception details or decrypted records: JSON/DPAPI errors can include sensitive text.
    Write-Output ('FAIL: MR-06A phase={0}; no live migration was requested.' -f $script:phase)
    exit 1
}
