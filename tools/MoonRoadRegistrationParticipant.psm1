# MR-09 draft: registration participant for migration, clean and same-version repair.
# Library only. A trusted worker holds the protected master lock. Native Inno
# setup owns the new uninstall log; never execute the legacy uninstaller.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
$script:keyName='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
$script:utf8=[Text.UTF8Encoding]::new($false,$true)
$script:sections=[Security.AccessControl.AccessControlSections]::Access -bor [Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Group
function New-MrrRegistrySecurity {
    $security=[Security.AccessControl.RegistrySecurity]::new()
    $security.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;CI;KA;;;SY)(A;CI;KA;;;BA)(A;CI;KR;;;BU)',$script:sections)
    return $security
}
function Require-Mrr([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Get-MrrHash([byte[]]$Bytes){$h=[Security.Cryptography.SHA256]::Create();try{return [BitConverter]::ToString($h.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
function Get-MrrJson($Value){return (ConvertTo-Json -InputObject $Value -Depth 20 -Compress)}
function Get-MrrPath([string]$Path){
    Require-Mrr ($Path -match '^[A-Za-z]:\\' -and $Path.Substring(2) -notmatch '[:*?"<>|\r\n\x00]') 'Invalid application directory.'
    $p=[IO.Path]::GetFullPath($Path).TrimEnd('\')
    Require-Mrr ($p.Length -gt 3 -and $p -ieq $Path.TrimEnd('\')) 'Noncanonical application directory.'
    return $p
}
function Get-MrrContext([string]$PlanJson,[string]$JournalDirectory,[string]$Phase){
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Require-Mrr ($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Elevated Windows PowerShell 5.1 x64 required.'
    $base=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'MoonRoad-System\Installer';$active=Join-Path $base 'active'
    Require-Mrr ($JournalDirectory -ceq (Join-Path $active 'journal')) 'Not the active protected journal.'
    foreach($d in @($PSScriptRoot,$base,$active,$JournalDirectory)){Assert-MrProtectedObject $d $true}
    foreach($n in @('MoonRoadRegistrationParticipant.psm1','MoonRoadProtectedInstallJournal.psm1')){Assert-MrProtectedObject (Join-Path $PSScriptRoot $n) $false}
    $f=Join-Path $active 'plan.json';Assert-MrProtectedObject $f $false
    Require-Mrr ((Get-Item -LiteralPath $f).Length -le 1048576) 'Invalid plan size.'
    $bytes=[IO.File]::ReadAllBytes($f);Require-Mrr ($script:utf8.GetString($bytes) -ceq $PlanJson) 'Plan differs from protected bytes.'
    $p=ConvertFrom-Json -InputObject $PlanJson;$s=Read-MrProtectedJournal $JournalDirectory;$hash=Get-MrrHash $bytes
    Require-Mrr ($p.version -eq 1 -and $p.id -cmatch '^[0-9a-f]{32}$' -and $s.id -ceq $p.id -and $s.planHash -ceq $hash) 'Plan not bound to journal.'
    $mode=[string]$p.mode;$new=Get-MrrPath $p.registration.newApp;$old='';$oldUninstaller=''
    switch -CaseSensitive ($mode){
        'migration' {
            $old=Get-MrrPath $p.registration.legacyApp
            $oldUninstaller=[string]$p.registration.legacyUninstaller
            Require-Mrr ($oldUninstaller -imatch ('^'+[regex]::Escape($old)+'\\unins[0-9]{3}\.exe$')) 'Invalid legacy uninstaller identity.'
            Require-Mrr ($old -ieq (Get-MrrPath $p.service.legacyApp) -and !(($old+'\').StartsWith($new+'\',[StringComparison]::OrdinalIgnoreCase)) -and !(($new+'\').StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase))) 'Registration paths overlap or service plan disagrees.'
        }
        'clean' {Require-Mrr ([string]::IsNullOrEmpty([string]$p.registration.legacyApp)) 'Clean plan cannot adopt a legacy directory.'}
        'update' {
            $old=Get-MrrPath $p.registration.legacyApp
            Require-Mrr ($old -ieq $new -and $p.registration.previousVersion -cin @('1.0.0','1.0.1')) 'Only an approved predecessor at the registered directory is supported.'
        }
        default {throw 'Unknown registration mode.'}
    }
    switch -CaseSensitive ($Phase){
      'backup' {Require-Mrr ($s.status -ceq 'active' -and $s.pending -ceq 'backup') 'Backup intent required.'}
      'registration' {Require-Mrr ($s.status -ceq 'active' -and $s.pending -ceq 'registration') 'Registration intent required.'}
      'verify' {Require-Mrr ($s.status -ceq 'active' -and $s.pending -ceq 'verify' -and $s.completed -ccontains 'registration') 'Verify intent required.'}
      'undo' {Require-Mrr ($s.status -ceq 'rolling-back' -and $s.undoPending -ceq 'registration') 'Registration undo intent required.'}
      'committed' {Require-Mrr ($s.status -ceq 'committed' -and $s.completed -ccontains 'registration') 'Durable commit required.'}
      default {throw 'Unknown registration phase.'}
    }
    return @{limited=($p.placement -ceq 'limited');id=$p.id;hash=$hash;mode=$mode;previousVersion=[string]$p.registration.previousVersion;old=$old;oldUninstaller=$oldUninstaller;new=$new;dir=$base;before=(Join-Path $base ('registration-before-'+$p.id+'.json'));after=(Join-Path $base ('registration-after-'+$p.id+'.json'));undo=(Join-Path $base ('registration-undo-'+$p.id+'.json'))}
}
function Get-MrrSnapshot {
    $b=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
    try{
        $k=$b.OpenSubKey($script:keyName,$false)
        if($null -eq $k){return [ordered]@{exists=$false;acl='';entries=@()}}
        try{
            Require-Mrr ($k.SubKeyCount -eq 0) 'Unexpected uninstall subkeys.'
            $names=$k.GetValueNames();[Array]::Sort($names,[StringComparer]::Ordinal)
            $entries=@(foreach($n in $names){
                $kind=$k.GetValueKind($n);$v=$k.GetValue($n,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                switch($kind.ToString()){
                    'String' {$data=[string]$v}
                    'ExpandString' {$data=[string]$v}
                    'MultiString' {$data=@([string[]]$v)}
                    'Binary' {$data=[Convert]::ToBase64String([byte[]]$v)}
                    'DWord' {$data=([int]$v).ToString([Globalization.CultureInfo]::InvariantCulture)}
                    'QWord' {$data=([long]$v).ToString([Globalization.CultureInfo]::InvariantCulture)}
                    default {throw ('Unsupported registry value kind: '+$kind)}
                }
                [ordered]@{name=$n;kind=$kind.ToString();data=$data}
            })
            return [ordered]@{exists=$true;acl=$k.GetAccessControl($script:sections).GetSecurityDescriptorSddlForm($script:sections);entries=$entries}
        }finally{$k.Dispose()}
    }finally{$b.Dispose()}
}
function Get-MrrEntry($Snapshot,[string]$Name){
    $v=@($Snapshot.entries | Where-Object {$_.name -ieq $Name});Require-Mrr ($v.Count -eq 1) ('Missing or duplicate registry value: '+$Name);return $v[0]
}
function Get-MrrString($Snapshot,[string]$Name){$v=Get-MrrEntry $Snapshot $Name;Require-Mrr ($v.kind -ceq 'String') ('Unexpected registry value type: '+$Name);return [string]$v.data}
function Assert-MrrIdentity($Snapshot,[string]$Root,[string]$Product,[string]$Version){
    Require-Mrr ($Snapshot.exists -eq $true) 'Registration absent.'
    Require-Mrr ((Get-MrrString $Snapshot 'DisplayName') -ceq $Product -and (Get-MrrString $Snapshot 'DisplayVersion') -ceq $Version -and (Get-MrrString $Snapshot 'Publisher') -ceq $Product) 'Unexpected installed product identity.'
    Require-Mrr ((Get-MrrPath (Get-MrrString $Snapshot 'InstallLocation')) -ieq $Root) 'Unexpected registered application directory.'
    $cmd=Get-MrrString $Snapshot 'UninstallString'
    $pattern='^"'+[regex]::Escape($Root)+'\\unins[0-9]{3}\.exe"$'
    $separate='^"'+[regex]::Escape([Environment]::GetFolderPath('ProgramFiles'))+'\\MoonRoad-System\\Uninstall\\[0-9a-f]{32}\\(?:unins[0-9]{3}|Uninstall|MoonRoad-Uninstall)\.exe"$'
    Require-Mrr ($cmd -imatch $pattern -or ($Product -ceq 'MoonRoad' -and $cmd -imatch $separate)) 'Unexpected uninstall executable path or arguments.' 
    $quiet=$cmd+' /SILENT'
    if($Product -ceq 'MoonRoad' -and ($cmd.EndsWith('\Uninstall.exe"',[StringComparison]::OrdinalIgnoreCase) -or $cmd.EndsWith('\MoonRoad-Uninstall.exe"',[StringComparison]::OrdinalIgnoreCase))){
        $native=Get-MrrString $Snapshot 'MoonRoadNativeUninstaller';$digest=Get-MrrString $Snapshot 'MoonRoadNativeUninstallerSha256'
        $dir=[IO.Path]::GetDirectoryName($cmd.Trim('"'))
        Require-Mrr ($native -imatch ('^'+[regex]::Escape($dir)+'\\unins[0-9]{3}\.exe$') -and $digest -cmatch '^[0-9a-f]{64}$') 'Invalid native removal identity.'
        $quiet='"'+$native+'" /SILENT'
    }
    if($Product -ceq 'MoonRoad' -and $cmd.EndsWith('\MoonRoad-Uninstall.exe"',[StringComparison]::OrdinalIgnoreCase)){
        Require-Mrr (@($Snapshot.entries | Where-Object name -ieq 'QuietUninstallString').Count -eq 0) 'Unexpected silent removal registration.'
    }else{Require-Mrr ((Get-MrrString $Snapshot 'QuietUninstallString') -ieq $quiet) 'Unexpected quiet uninstall command.'} 
    $icon=(Get-MrrString $Snapshot 'DisplayIcon') -replace ',\s*0$',''
    Require-Mrr ($icon.Trim('"') -ieq (Join-Path $Root ($Product+'.exe'))) 'Unexpected display icon.'
}
function Assert-MrrBeforeIdentity($C,$Snapshot){
    switch -CaseSensitive ($C.mode){
        'migration' {Assert-MrrIdentity $Snapshot $C.old 'NovaLink' '0.9.9';Require-Mrr ((Get-MrrString $Snapshot 'UninstallString') -ieq ('"'+$C.oldUninstaller+'"')) 'Legacy uninstall command changed.'}
        'clean' {Require-Mrr ($Snapshot.exists -eq $false -and $Snapshot.acl -ceq '' -and @($Snapshot.entries).Count -eq 0) 'Clean install requires absent registration.'}
        'update' {Assert-MrrIdentity $Snapshot $C.old 'MoonRoad' $C.previousVersion}
        default {throw 'Unknown registration mode.'}
    }
}
function Write-MrrReceipt($C,[string]$Path,$Snapshot){
    $bytes=$script:utf8.GetBytes((Get-MrrJson ([ordered]@{id=$C.id;planHash=$C.hash;snapshot=$Snapshot})))
    Require-Mrr ($bytes.Length -le 1048576) 'Registry snapshot too large.'
    $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
    $f=[IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$acl)
    try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
    Assert-MrProtectedObject $Path $false
}
function Read-MrrReceipt($C,[string]$Path){
    Assert-MrProtectedObject $Path $false;Require-Mrr ((Get-Item -LiteralPath $Path).Length -le 1048576) 'Registry receipt too large.'
    $r=ConvertFrom-Json -InputObject ($script:utf8.GetString([IO.File]::ReadAllBytes($Path)))
    Require-Mrr ($r.id -ceq $C.id -and $r.planHash -ceq $C.hash) 'Registry receipt differs from master plan.'
    return $r.snapshot
}
function Assert-MrrEqual($A,$B,[string]$Message){Require-Mrr ((Get-MrrJson $A) -ceq (Get-MrrJson $B)) $Message}
function Save-MrRegistrationBefore([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrrContext $PlanJson $JournalDirectory 'backup';$s=Get-MrrSnapshot
    Assert-MrrBeforeIdentity $c $s
    Write-MrrReceipt $c $c.before $s
    Assert-MrrEqual $s (Get-MrrSnapshot) 'Registration changed while taking snapshot.'
}
function Assert-MrRegistrationBeforePublish([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrrContext $PlanJson $JournalDirectory 'registration';$old=Read-MrrReceipt $c $c.before
    Assert-MrrBeforeIdentity $c $old;Assert-MrrEqual $old (Get-MrrSnapshot) 'Registration changed before publication.'
    Require-Mrr (!(Test-Path -LiteralPath $c.after) -and !(Test-Path -LiteralPath $c.undo)) 'Unexpected registration receipt.'
}
# Construct and persist the complete intended registration BEFORE writing any value.
# Only an authenticated embedded worker may call this function. The caller must
# prove ownership of the new uninstall log and the installed application payload.
function Publish-MrRegistration([string]$PlanJson,[string]$JournalDirectory,[string]$UninstallerPath,[string]$ExpectedUninstallerHash){
    $c=Get-MrrContext $PlanJson $JournalDirectory 'registration'
    Assert-MrRegistrationBeforePublish $PlanJson $JournalDirectory
    $old=Read-MrrReceipt $c $c.before
     $removalRoot=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) ('MoonRoad-System\Uninstall\'+$c.id)
    Require-Mrr ($UninstallerPath -imatch ('^'+[regex]::Escape($removalRoot)+'\\unins[0-9]{3}\.exe$')) 'Unexpected new uninstaller path.'
    Require-Mrr ($ExpectedUninstallerHash -cmatch '^[0-9a-f]{64}$') 'Expected trusted uninstaller digest required.'
    $front=Join-Path $removalRoot 'MoonRoad-Uninstall.exe'
    $paths=@($front,$UninstallerPath,[IO.Path]::ChangeExtension($UninstallerPath,'.dat'));if(!$c.limited){$paths+=@(Join-Path $c.new 'MoonRoad.exe')}
    foreach($path in $paths){
        $i=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        Require-Mrr (!$i.PSIsContainer -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $i.Length -gt 0) 'Invalid new uninstall payload.'
        $parent=[IO.Directory]::GetParent($i.FullName)
        while($null -ne $parent){
            $d=Get-Item -LiteralPath $parent.FullName -Force -ErrorAction Stop
            Require-Mrr ($d.PSIsContainer -and !($d.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected new application parent.'
            $parent=$parent.Parent
        }
    }
    foreach($path in @($removalRoot,$front,$UninstallerPath,[IO.Path]::ChangeExtension($UninstallerPath,'.dat'))){
        $acl=Get-Acl -LiteralPath $path
        Require-Mrr ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @('S-1-5-32-544','S-1-5-18')) 'Unsafe uninstall object owner.'
        $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
        Require-Mrr ($rules.Count -gt 0) 'Missing uninstall ACL.'
        foreach($rule in $rules){$sid=$rule.IdentityReference.Value;Require-Mrr ($rule.AccessControlType -eq 'Allow' -and $sid -in @('S-1-5-32-544','S-1-5-18','S-1-5-32-545')) 'Unexpected uninstall ACL.';if($sid -ceq 'S-1-5-32-545'){Require-Mrr (([int]$rule.FileSystemRights -band (-bnot 0x1200a9)) -eq 0) 'Untrusted uninstall write access.'}}
    }
    Require-Mrr ((Get-FileHash -LiteralPath $UninstallerPath -Algorithm SHA256).Hash -ieq $ExpectedUninstallerHash) 'New uninstaller digest differs.' 
    $cmd='"'+$front+'"'
    $quiet='"'+$UninstallerPath+'" /SILENT'
    # Explicit Windows uninstall metadata; do not copy old NovaLink commands,
    # icons or Inno-specific previous-install values into the new entry.
    $values=[ordered]@{
        DisplayName='MoonRoad';DisplayVersion='1.0.1';Publisher='MoonRoad'
        InstallLocation=($c.new+'\');DisplayIcon=(Join-Path $c.new 'MoonRoad.exe')
        UninstallString=$cmd;MoonRoadNativeUninstaller=$UninstallerPath;MoonRoadNativeUninstallerSha256=$ExpectedUninstallerHash
        URLInfoAbout='https://github.com/MaxiYuma/MoonRoad'
        HelpLink='https://github.com/MaxiYuma/MoonRoad/issues'
        URLUpdateInfo='https://github.com/MaxiYuma/MoonRoad/releases'
        InstallDate=(Get-Date -Format 'yyyyMMdd')
        NoModify=1;NoRepair=1
    }
    $names=[string[]]@($values.Keys);[Array]::Sort($names,[StringComparer]::Ordinal)
    $entries=@(foreach($n in $names){
        $kind='String';$data=[string]$values[$n]
        if($n -cin @('NoModify','NoRepair')){$kind='DWord'}
        [ordered]@{name=$n;kind=$kind;data=$data}
    })
    $acl=if($old.exists){$old.acl}else{(New-MrrRegistrySecurity).GetSecurityDescriptorSddlForm($script:sections)}
    $target=[ordered]@{exists=$true;acl=$acl;entries=$entries}
    Assert-MrrIdentity $target $c.new 'MoonRoad' '1.0.1'
    Write-MrrReceipt $c $c.after $target
    # Receipt is durable before first registry write. An interruption leaves
    # a subset of old/new values that Undo-MrRegistration can recognize.
    Assert-MrrEqual $target (Read-MrrReceipt $c $c.after) 'Intended registration receipt differs.'
    Assert-MrrEqual $old (Get-MrrSnapshot) 'Legacy registration changed before publication.'
    Set-MrrSnapshot $old $target
}
function Confirm-MrRegistration([string]$PlanJson,[string]$JournalDirectory,[switch]$Committed){
    $phase=if($Committed){'committed'}else{'verify'};$c=Get-MrrContext $PlanJson $JournalDirectory $phase
    $s=Read-MrrReceipt $c $c.after;Assert-MrrIdentity $s $c.new 'MoonRoad' '1.0.1';Assert-MrrEqual $s (Get-MrrSnapshot) 'New registration differs from protected receipt.'
}
function Set-MrrValue($Key,$Entry){
    $kind=[Microsoft.Win32.RegistryValueKind]$Entry.kind
    switch($Entry.kind){
      'String' {$v=[string]$Entry.data}
      'ExpandString' {$v=[string]$Entry.data}
      'MultiString' {$v=[string[]]@($Entry.data)}
      'Binary' {$v=[Convert]::FromBase64String([string]$Entry.data)}
      'DWord' {$v=[int]::Parse([string]$Entry.data,[Globalization.CultureInfo]::InvariantCulture)}
      'QWord' {$v=[long]::Parse([string]$Entry.data,[Globalization.CultureInfo]::InvariantCulture)}
      default {throw 'Unsupported restore value type.'}
    }
    $Key.SetValue([string]$Entry.name,$v,$kind)
}
function Assert-MrrKnownTransition($Live,$Old,$New){
    if(!$Old.exists){
        Require-Mrr ($New.exists -eq $true) 'Invalid clean registration receipt.'
        if(!$Live.exists){return}
        Require-Mrr ($Live.acl -ceq $New.acl) 'Unexpected clean registration security descriptor.'
    }else{
        Require-Mrr ($Live.exists -and $New.exists -and $Live.acl -ceq $Old.acl -and $New.acl -ceq $Old.acl) 'Unexpected registry security descriptor.'
    }
    foreach($e in $Live.entries){
        $j=Get-MrrJson $e
        $matches=@(@($Old.entries)+@($New.entries) | Where-Object {(Get-MrrJson $_) -ceq $j})
        Require-Mrr ($matches.Count -gt 0) 'Unexpected registry value during transition; preserve for recovery.'
    }
}
function Set-MrrSnapshot($ExpectedLive,$Target){
    if($ExpectedLive.exists -and $Target.exists){Require-Mrr ($ExpectedLive.acl -ceq $Target.acl) 'Registry ACL changes not authorized.'}
    $b=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
    try{
        Assert-MrrEqual $ExpectedLive (Get-MrrSnapshot) 'Registration changed before write.'
        if(!$Target.exists){
            # Clean rollback only; caller verified that every live value belongs
            # to the protected expected registration. Never delete subtrees.
            if($ExpectedLive.exists){$b.DeleteSubKey($script:keyName,$true);$b.Flush()}
        }else{
            if($ExpectedLive.exists){$k=$b.OpenSubKey($script:keyName,$true)}else{
                $security=New-MrrRegistrySecurity
                Require-Mrr ($Target.acl -ceq $security.GetSecurityDescriptorSddlForm($script:sections)) 'Unexpected new registration ACL.'
                $k=$b.CreateSubKey($script:keyName,[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[Microsoft.Win32.RegistryOptions]::None,$security)
            }
            Require-Mrr ($null -ne $k) 'Cannot open registration for publication.'
            try{
                if(!$ExpectedLive.exists){
                    Assert-MrrEqual ([ordered]@{exists=$true;acl=$Target.acl;entries=@()}) (Get-MrrSnapshot) 'Created registry key differs from planned empty key.'
                }else{Assert-MrrEqual $ExpectedLive (Get-MrrSnapshot) 'Registration changed before write.'}
                foreach($e in $Target.entries){Set-MrrValue $k $e}
                foreach($e in $ExpectedLive.entries){if(@($Target.entries | Where-Object {$_.name -ieq $e.name}).Count -eq 0){$k.DeleteValue([string]$e.name,$false)}}
                $k.Flush()
            }finally{$k.Dispose()}
        }
    }finally{$b.Dispose()}
    Assert-MrrEqual $Target (Get-MrrSnapshot) 'Registry publication or restore incomplete.'
}
function Undo-MrRegistration([string]$PlanJson,[string]$JournalDirectory){
    $c=Get-MrrContext $PlanJson $JournalDirectory 'undo';$old=Read-MrrReceipt $c $c.before;Assert-MrrBeforeIdentity $c $old;$live=Get-MrrSnapshot
    if((Get-MrrJson $old) -ceq (Get-MrrJson $live)){return}
    # The target receipt predates all writes. Both publication and restoration
    # may be interrupted. Never adopt an unknown value, subkey or ACL.
    $new=Read-MrrReceipt $c $c.after;Assert-MrrIdentity $new $c.new 'MoonRoad' '1.0.1'
    Assert-MrrKnownTransition $live $old $new
    Set-MrrSnapshot $live $old
}
Export-ModuleMember -Function Save-MrRegistrationBefore,Assert-MrRegistrationBeforePublish,Publish-MrRegistration,Confirm-MrRegistration,Undo-MrRegistration
