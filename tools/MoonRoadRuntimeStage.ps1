# MR-09: embedded elevated bootstrap helper. Load from authenticated setup code.
# Manifest digest must come from the compiled setup, never from a pipe or user file.
if($MyInvocation.InvocationName -ne '.'){throw 'Load from the embedded installer bootstrap.'}
function Initialize-MrInstallerRuntime {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SourceRoot,[Parameter(Mandatory)][string]$ManifestPath,[Parameter(Mandatory)][string]$ManifestHash,[Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][string]$OriginalSid)
    Set-StrictMode -Version Latest
    $ErrorActionPreference='Stop'
    function Need([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Need ($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Elevated Windows PowerShell 5.1 x64 required.'
    Need ($Id -cmatch '^[0-9a-f]{32}$' -and $OriginalSid -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$' -and $ManifestHash -cmatch '^[0-9a-f]{64}$') 'Invalid staging identity.'
    $pf=[Environment]::GetFolderPath('ProgramFiles');$parent=[IO.DirectoryInfo]::new($pf)
    while($null -ne $parent){Need ($parent.Exists -and !($parent.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected Program Files ancestor.';$parent=$parent.Parent}
    $machine=Join-Path $pf 'MoonRoad-System\Runtime\machine';$user=Join-Path $pf ('MoonRoad-System\Runtime\user-'+$Id)
    # Do not adopt an existing runtime, even if it looks like the same package.
    # Explicit recovery must inspect existing protected evidence separately.
    Need (!(Test-Path -LiteralPath $machine) -and !(Test-Path -LiteralPath $user)) 'Existing runtime requires recovery.'
    function HashBytes([byte[]]$Bytes){$h=[Security.Cryptography.SHA256]::Create();try{return [BitConverter]::ToString($h.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
    $mf=[IO.File]::Open($ManifestPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try{Need ($mf.Length -gt 0 -and $mf.Length -le 1048576) 'Invalid manifest length.';$bytes=New-Object byte[] ([int]$mf.Length);$offset=0;while($offset -lt $bytes.Length){$n=$mf.Read($bytes,$offset,$bytes.Length-$offset);Need ($n -gt 0) 'Truncated manifest.';$offset+=$n}}finally{$mf.Dispose()}
    Need ((HashBytes $bytes) -ceq $ManifestHash) 'Embedded manifest digest differs.'
    $m=ConvertFrom-Json -InputObject ([Text.UTF8Encoding]::new($false,$true).GetString($bytes))
    Need ($m.schema -eq 1 -and $m.product -ceq 'MoonRoad' -and $m.version -ceq '1.0.1' -and $m.files.Count -gt 0 -and $m.files.Count -le 10000) 'Invalid manifest identity.'
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $records=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    $total=0L
    foreach($r in $m.files){
        Need ($r.group -cin @('app','machine','worker') -and $r.relative -is [string] -and $r.relative -match '^[^\\/]+(?:\\[^\\/]+)*$' -and $r.relative -notmatch '[:*?"<>|{}\x00-\x1f]' -and $r.sha256 -cmatch '^[0-9a-f]{64}$' -and $r.length -ge 0 -and $r.length -le 536870912) 'Invalid payload record.'
        foreach($part in $r.relative.Split('\')){Need ($part -notin @('.','..') -and !$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') 'Unsafe relative path.'}
        $key=$r.group+'\'+$r.relative;Need ($seen.Add($key)) 'Duplicate payload entry.';$records.Add($key,$r);$total+=[long]$r.length
    }
    Need ($total -le 2147483648) 'Payload exceeds staging limit.'
    $userFiles=@('MoonRoadOriginalUserTransport.psm1','MoonRoadOriginalUserParticipant.ps1','Start-MoonRoadOriginalUserHost.ps1','MoonRoad.OriginalUserLauncher.exe','Migrate-MoonRoadUserData.ps1','MoonRoadLegacyInventory.psm1','MoonRoadLegacyAppRetirement.psm1','MoonRoadPayloadManifest.psm1','NovaLink_0.9.9_PayloadInventory.json','MoonRoadLimitedAppPayload.psm1')
    foreach($n in $userFiles){Need ($records.ContainsKey('worker\'+$n)) ('Missing user worker: '+$n)}
    foreach($n in @('machine\MoonRoad.Service.exe','machine\core\xray.exe','machine\core\wintun.dll','app\MoonRoad.Service.DesktopBridge.exe','worker\MoonRoadUnifiedInstaller.ps1','worker\MoonRoadProtectedInstallJournal.psm1','worker\MoonRoadProtectedInstallCoordinator.psm1')){Need ($records.ContainsKey($n)) ('Missing machine worker: '+$n)}
    function NewStageDirectory([string]$Path,[bool]$Shared){
        Need (!(Test-Path -LiteralPath $Path)) 'Stage path already exists.'
        $acl=[Security.AccessControl.DirectorySecurity]::new();$sddl='O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)';if($Shared){$sddl+='(A;OICI;0x1200a9;;;'+$OriginalSid+')'};$acl.SetSecurityDescriptorSddlForm($sddl)
        [void][IO.Directory]::CreateDirectory($Path,$acl)
        AssertStageAcl $Path $true $Shared
    }
    function AssertStageAcl([string]$Path,[bool]$Directory,[bool]$Shared){
        $item=Get-Item -LiteralPath $Path -Force;Need ($item.PSIsContainer -eq $Directory -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected staged object.'
        $acl=Get-Acl -LiteralPath $Path;Need ($acl.AreAccessRulesProtected -and $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ceq 'S-1-5-32-544') 'Invalid staging owner/DACL.'
        $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]));$ids=@('S-1-5-18','S-1-5-32-544');if($Shared){$ids+=@($OriginalSid)}
        Need ($rules.Count -eq $ids.Count) 'Unexpected staging rules.'
        foreach($sid in $ids){$r=@($rules | Where-Object {$_.IdentityReference.Value -ceq $sid});$rights=if($sid -ceq $OriginalSid){[Security.AccessControl.FileSystemRights]0x1200a9}else{[Security.AccessControl.FileSystemRights]::FullControl};$inherit=if($Directory){[Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit}else{[Security.AccessControl.InheritanceFlags]::None};Need ($r.Count -eq 1 -and !$r[0].IsInherited -and $r[0].AccessControlType -eq 'Allow' -and $r[0].FileSystemRights -eq $rights -and $r[0].InheritanceFlags -eq $inherit -and $r[0].PropagationFlags -eq 'None') 'Staging access rule differs.'}
    }
    function NewStageParents([string]$Root,[string]$Relative,[bool]$Shared){
        $dir=[IO.Path]::GetDirectoryName($Relative);if([string]::IsNullOrEmpty($dir)){return}
        $p=$Root;foreach($part in $dir.Split('\')){$p=Join-Path $p $part;if(!(Test-Path -LiteralPath $p)){NewStageDirectory $p $Shared}else{AssertStageAcl $p $true $Shared}}
    }
    function OpenStageFile([string]$Path,[bool]$Shared){
        $acl=[Security.AccessControl.FileSecurity]::new();$sddl='O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)';if($Shared){$sddl+='(A;;0x1200a9;;;'+$OriginalSid+')'};$acl.SetSecurityDescriptorSddlForm($sddl)
        return [IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,65536,[IO.FileOptions]::WriteThrough,$acl)
    }
    function CopyStageRecord([string]$From,[string]$To,$Record,[bool]$Shared){
        $sourceStream=[IO.File]::Open($From,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        try{
            Need ($sourceStream.Length -eq [long]$Record.length) 'Source size differs.'
            $sha=[Security.Cryptography.SHA256]::Create();try{$h=[BitConverter]::ToString($sha.ComputeHash($sourceStream)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()};Need ($h -ceq $Record.sha256) 'Source digest differs.';$sourceStream.Position=0
            $out=OpenStageFile $To $Shared;try{$sourceStream.CopyTo($out);$out.Flush($true)}finally{$out.Dispose()}
        }finally{$sourceStream.Dispose()}
        AssertStageAcl $To $false $Shared;Need ((Get-FileHash -LiteralPath $To -Algorithm SHA256).Hash -ieq $Record.sha256) 'Staged digest differs.'
    }
    function WriteStageManifest([string]$Root,[bool]$Shared){$p=Join-Path $Root 'MoonRoadPayloadManifest.json';$out=OpenStageFile $p $Shared;try{$out.Write($bytes,0,$bytes.Length);$out.Flush($true)}finally{$out.Dispose()};AssertStageAcl $p $false $Shared;Need ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $ManifestHash) 'Staged manifest differs.'}
    # All executable bytes are pinned before use. Source contents are only read;
    # paths selected by the user never receive elevated executable writes here.
    NewStageDirectory $machine $false;NewStageDirectory $user $true
    $payload=Join-Path $machine 'payload';NewStageDirectory $payload $false
    foreach($g in @('app','machine','worker')){NewStageDirectory (Join-Path $payload $g) $false}
    $index=0
    foreach($r in $m.files){$index++;$relative=$r.group+'\'+$r.relative;NewStageParents $payload $relative $false;CopyStageRecord (Join-Path $SourceRoot ('mr-{0:D6}.bin' -f $index)) (Join-Path $payload $relative) $r $false}
    foreach($r in $m.files | Where-Object {$_.group -ceq 'worker'}){
        NewStageParents $machine $r.relative $false;CopyStageRecord (Join-Path $payload ('worker\'+$r.relative)) (Join-Path $machine $r.relative) $r $false
        if($r.relative -cin $userFiles){CopyStageRecord (Join-Path $machine $r.relative) (Join-Path $user $r.relative) $r $true}
    }
    NewStageDirectory (Join-Path $user 'app') $true
    foreach($r in $m.files | Where-Object group -ceq 'app'){
        $rel='app\'+$r.relative;NewStageParents $user $rel $true;CopyStageRecord (Join-Path $payload $rel) (Join-Path $user $rel) $r $true
    }
    $bundle=Join-Path $machine 'bundle';NewStageDirectory $bundle $false;NewStageDirectory (Join-Path $bundle 'service') $false;NewStageDirectory (Join-Path $bundle 'core') $false
    foreach($pair in @(@{source='machine\MoonRoad.Service.exe';target='service\MoonRoad.Service.exe'},@{source='machine\core\xray.exe';target='core\xray.exe'},@{source='machine\core\wintun.dll';target='core\wintun.dll'},@{source='app\MoonRoad.Service.DesktopBridge.exe';target='MoonRoad.Service.DesktopBridge.exe'})){CopyStageRecord (Join-Path $payload $pair.source) (Join-Path $bundle $pair.target) $records[$pair.source] $false}
    WriteStageManifest $machine $false;WriteStageManifest $user $true
    # An interrupted stage is retained, not recursively removed. The host must
    # use a protected recovery path to distinguish it from an active transaction.
    return [pscustomobject]@{machine=$machine;user=$user;payload=$payload;bundle=$bundle;manifestHash=$ManifestHash;id=$Id}
}

# Recovery helpers are loaded from the hash-verified bootstrap source, not
# from the existing runtime. Validate the existing trust boundary before use.
function Assert-MrExistingRuntimeObject([string]$Path,[bool]$Directory,[string]$Sid=''){
    $i=Get-Item -LiteralPath $Path -Force
    if($i.PSIsContainer -ne $Directory -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid runtime object.'}
    $a=Get-Acl -LiteralPath $Path
    if(!$a.AreAccessRulesProtected -or $a.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin @('S-1-5-32-544','S-1-5-18')){throw 'Invalid runtime owner/DACL.'}
    $want=@('S-1-5-32-544','S-1-5-18');if($Sid){$want+=@($Sid)}
    $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]));if($rules.Count -ne $want.Count){throw 'Unexpected runtime DACL.'}
    foreach($id in $want){$r=@($rules | Where-Object {$_.IdentityReference.Value -ceq $id});$rights=if($id -ceq $Sid){[Security.AccessControl.FileSystemRights]0x1200a9}else{[Security.AccessControl.FileSystemRights]::FullControl};$inherit=if($Directory){[Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit}else{[Security.AccessControl.InheritanceFlags]::None};if($r.Count -ne 1 -or $r[0].IsInherited -or $r[0].AccessControlType -ne 'Allow' -or $r[0].FileSystemRights -ne $rights -or $r[0].InheritanceFlags -ne $inherit -or $r[0].PropagationFlags -ne 'None'){throw 'Invalid runtime access rule.'}}
}
function Assert-MrExistingRuntimeRoot([string]$Path){Assert-MrExistingRuntimeObject $Path $true}
function Assert-MrExistingRuntimeFile([string]$Path){Assert-MrExistingRuntimeObject $Path $false}
function Assert-MrExistingUserRuntime([string]$Root,[string]$Sid,$Manifest,[string]$ManifestHash){
    Assert-MrExistingRuntimeObject $Root $true $Sid
    $names=@('MoonRoadOriginalUserTransport.psm1','MoonRoadOriginalUserParticipant.ps1','Start-MoonRoadOriginalUserHost.ps1','MoonRoad.OriginalUserLauncher.exe','Migrate-MoonRoadUserData.ps1','MoonRoadLegacyInventory.psm1','MoonRoadLegacyAppRetirement.psm1','MoonRoadPayloadManifest.psm1','NovaLink_0.9.9_PayloadInventory.json','MoonRoadLimitedAppPayload.psm1')
    foreach($n in $names){$f=Join-Path $Root $n;Assert-MrExistingRuntimeObject $f $false $Sid;$r=@($Manifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq $n});if($r.Count -ne 1 -or (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ine $r[0].sha256){throw 'Original-user runtime differs.'}}
    Assert-MrExistingRuntimeObject (Join-Path $Root 'app') $true $Sid
    foreach($r in $Manifest.files | Where-Object group -ceq 'app'){
        $f=Join-Path (Join-Path $Root 'app') $r.relative;Assert-MrExistingRuntimeObject $f $false $Sid
        if((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ine $r.sha256){throw 'Original-user app payload differs.'}
    }
    $f=Join-Path $Root 'MoonRoadPayloadManifest.json';Assert-MrExistingRuntimeObject $f $false $Sid;if((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ine $ManifestHash){throw 'User manifest differs.'}
}


function Get-MrSystemContainerSddl {
    # SYSTEM/Admin: full control. Users: RX on this folder ONLY. No inheritance
    # of Users permissions to the private service or journal subtrees.
    'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;;0x1200a9;;;BU)'
}
function Assert-MrSystemContainerAcl {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$Path)
    # Intended for the unified root and the Uninstall and Runtime containers.
    # Not for the private Service, InstallCoordinator or transaction children.
    try{
        $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if(!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Not a plain directory.'}
        for($parent=$item.Parent;$null -ne $parent;$parent=$parent.Parent){if(!$parent.Exists -or ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected ancestor.'}}
        $acl=Get-Acl -LiteralPath $Path -ErrorAction Stop
        if(!$acl.AreAccessRulesProtected -or $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -cne 'S-1-5-32-544'){throw 'Owner or protected DACL differs.'}
        $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
        if($rules.Count -ne 3){throw 'Expected exactly three explicit container ACEs.'}
        foreach($sid in @('S-1-5-18','S-1-5-32-544','S-1-5-32-545')){
            $r=@($rules | Where-Object {$_.IdentityReference.Value -ceq $sid})
            $shared=$sid -ceq 'S-1-5-32-545'
            $rights=if($shared){[Security.AccessControl.FileSystemRights]0x1200a9}else{[Security.AccessControl.FileSystemRights]::FullControl}
            $inherit=if($shared){[Security.AccessControl.InheritanceFlags]::None}else{[Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit}
            if($r.Count -ne 1 -or $r[0].IsInherited -or $r[0].AccessControlType -ne 'Allow' -or $r[0].FileSystemRights -ne $rights -or $r[0].InheritanceFlags -ne $inherit -or $r[0].PropagationFlags -ne 'None'){throw ('Unexpected container ACE: '+$sid)}
        }
    }catch{throw ('System container ACL validation failed ['+$Path+']: '+$_.Exception.Message)}
}
# System-wide installation/removal gate. It protects the namespace even when
# no coordinator directory exists. A pre-created untrusted mutex is rejected.
function Enter-MrSystemOperation {
    $security=[Security.AccessControl.MutexSecurity]::new()
    $security.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
    $security.SetAccessRuleProtection($true,$false)
    foreach($sid in @('S-1-5-18','S-1-5-32-544')){
        $security.AddAccessRule([Security.AccessControl.MutexAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),[Security.AccessControl.MutexRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow))
    }
    $created=$false;$m=[Threading.Mutex]::new($false,'Global\MoonRoad.SystemOperation.v1',[ref]$created,$security)
    try{
        $a=$m.GetAccessControl();$rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
        if(!$a.AreAccessRulesProtected -or $a.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne 'S-1-5-32-544' -or $rules.Count -ne 2){throw 'System operation mutex security differs.'}
        foreach($sid in @('S-1-5-18','S-1-5-32-544')){
            $x=@($rules | Where-Object {$_.IdentityReference.Value -ceq $sid})
            if($x.Count -ne 1 -or $x[0].IsInherited -or $x[0].AccessControlType -ne 'Allow' -or $x[0].MutexRights -ne [Security.AccessControl.MutexRights]::FullControl){throw 'System operation mutex access differs.'}
        }
        try{$owned=$m.WaitOne(0)}catch [Threading.AbandonedMutexException]{$m.ReleaseMutex();throw 'Previous system operation was interrupted. Inspect recovery evidence before retrying.'}
        if(!$owned){throw 'Another MoonRoad system operation is running.'}
        return $m
    }catch{$m.Dispose();throw}
}
function Ensure-MrSystemContainer([string]$Path){
    # Only called under the system operation gate and after parent validation.
    if(!(Test-Path -LiteralPath $Path)){
        $security=[Security.AccessControl.DirectorySecurity]::new()
        $security.SetSecurityDescriptorSddlForm((Get-MrSystemContainerSddl))
        [void][IO.Directory]::CreateDirectory($Path,$security)
    }
    Assert-MrSystemContainerAcl $Path
}
function Get-MrRootAdministratorSids {
    # Windows administrator identities are trusted for the volume-root policy.
    # Never accept a SID from the GUI, arguments, registry values or a profile.
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{
        $principal=[Security.Principal.WindowsPrincipal]::new($identity)
        if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){return}
        $accountPattern='^S-1-(?:5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$'
        $sids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        if($null -ne $identity.User -and $identity.User.Value -cmatch $accountPattern){[void]$sids.Add($identity.User.Value)}
        # Also recognize other direct administrator USER members, so a different
        # administrator can update/uninstall. Never infer trust from group names,
        # nested groups, unresolved accounts, or a failed membership query.
        try{
            $modulePath=Join-Path $PSHOME 'Modules\Microsoft.PowerShell.LocalAccounts\Microsoft.PowerShell.LocalAccounts.psd1'
            if(Test-Path -LiteralPath $modulePath -PathType Leaf){
                $modules=@(Import-Module -Name $modulePath -Scope Local -PassThru -ErrorAction Stop)
                if($modules.Count -eq 1){
                    $command=$modules[0].ExportedCommands['Get-LocalGroupMember']
                    if($null -ne $command){
                        $members=@(& $command -SID ([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')) -ErrorAction Stop)
                        $verified=@(foreach($member in $members){
                            if($member.ObjectClass -ceq 'User' -and $null -ne $member.SID -and $member.SID.Value -cmatch $accountPattern){$member.SID.Value}
                        })
                        foreach($sid in $verified){[void]$sids.Add($sid)}
                    }
                }
            }
        }catch{Write-Verbose 'MoonRoad: local administrator membership enumeration unavailable; use only the elevated token identity.'}
        foreach($sid in $sids){$sid}
    }finally{$identity.Dispose()}
}
function Assert-MrProgramFilesDescriptor($raw,[bool]$VolumeRoot,[string]$Path,[string[]]$RootAdministratorSids=@()){
    $trusted=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    if($null -eq $raw.Owner -or $raw.Owner.Value -notin $trusted -or $null -eq $raw.DiscretionaryAcl){throw ('Untrusted Program Files ancestor: '+$Path)}
    # Existing volume root: creating unrelated siblings is not authority to replace
    # an existing protected child. The administrator trust policy applies only
    # to the volume root; ordinary accounts and non-root paths stay strict.
    # This does not change Windows ACLs and does not provide UAC isolation
    # against processes of administrators with explicit root grants.
    $mask=0x520D0156
    if($VolumeRoot){$mask=$mask -band (-bnot 0x6)}
    $priorDenied=@{}
    foreach($ace in $raw.DiscretionaryAcl){
        if($ace -isnot [Security.AccessControl.CommonAce] -or $ace.IsCallback -or $ace.AceQualifier -notin @([Security.AccessControl.AceQualifier]::AccessAllowed,[Security.AccessControl.AceQualifier]::AccessDenied)){throw ('Unsupported Program Files ACL: '+$Path)}
        if((([int]$ace.AceFlags) -band ([int][Security.AccessControl.AceFlags]::InheritOnly)) -ne 0){continue}
        $sid=$ace.SecurityIdentifier.Value
        # A matching ordinary account SID must match an earlier unconditional
        # deny whenever it matches a later allow. Only concrete rights count;
        # generic/maximum-allowed masks and special identities stay conservative.
        $ordinary=$sid -cmatch '^S-1-(?:5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$'
        if($ace.AceQualifier -eq [Security.AccessControl.AceQualifier]::AccessDenied){
            if($ordinary){$previous=0;if($priorDenied.ContainsKey($sid)){$previous=[int]$priorDenied[$sid]};$priorDenied[$sid]=$previous -bor ($ace.AccessMask -band 0x000D0156)}
            continue
        }
        if($sid -in $trusted){continue}
        $blocked=$ace.AccessMask -band $mask
        if($ordinary -and $priorDenied.ContainsKey($sid)){$blocked=$blocked -band (-bnot ([int]$priorDenied[$sid]))}
        if($blocked -and $VolumeRoot -and $ordinary -and $sid -cin $RootAdministratorSids){
            Write-Warning ('MoonRoad: volume root grant belongs to a verified administrator; UAC defense in depth is reduced. Path='+$Path)
            continue
        }
        if($blocked){
            throw ('Untrusted Program Files modification rights. Path={0}; SID={1}; mask=0x{2:X8}; blocked=0x{3:X8}; flags={4}' -f $Path,$sid,$ace.AccessMask,$blocked,$ace.AceFlags)
        }
    }
}
function Assert-MrNativeProgramFiles([string]$Path){
    $rootAdministrators=@(Get-MrRootAdministratorSids)
    for($i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop;$null -ne $i;$i=$i.Parent){
        if($i -isnot [IO.DirectoryInfo] -or !$i.Exists -or ((([int]$i.Attributes) -band ([int][IO.FileAttributes]::ReparsePoint)) -ne 0)){throw 'Invalid Program Files ancestor.'}
        # The exemption applies only to a volume root strictly above Program Files.
        if($null -eq $i.Parent -and $i.FullName -ieq [IO.Path]::GetFullPath($Path)){throw 'Invalid Program Files ancestor.'}
        $a=Get-Acl -LiteralPath $i.FullName -ErrorAction Stop
        $raw=[Security.AccessControl.RawSecurityDescriptor]::new($a.GetSecurityDescriptorBinaryForm(),0)
        $volumeRoot=($null -eq $i.Parent -and $i.FullName -cmatch '^[A-Za-z]:\\$')
        Assert-MrProgramFilesDescriptor $raw $volumeRoot $i.FullName $rootAdministrators
    }
}
function Assert-MrNoFlatLayout([string]$Pf){
    # Flat pre-release MoonRoad packages do not know the new operation mutex.
    # Never run two independent coordinators or adopt their historical plans.
    $legacy=@(Get-ChildItem -LiteralPath $Pf -Force -ErrorAction Stop | Where-Object {$_.Name -match '^MoonRoad-(?:Service(?:$|-stage-|-previous-)|InstallCoordinator$|Installer(?:User)?Runtime(?:$|-)|Uninstall(?:Rejected)?-|RemovalUserRuntime-|RecoveryEvidence-|InstallService$|MigrationTrial$)'})
    if($legacy.Count){throw 'Legacy MoonRoad system layout detected. Use the original uninstaller (keep settings) and archive terminal legacy evidence before installing this candidate. No legacy state adopted.'}
    if(Test-Path -LiteralPath (Join-Path $Pf 'MoonRoad-ServiceCoordinator\active')){throw 'Protected developer trial is active.'}
    $svc=Get-CimInstance Win32_Service -Filter "Name='MoonRoad.Service'" -ErrorAction Stop
    if($null -ne $svc -and !([string]$svc.PathName).StartsWith(('"'+(Join-Path $Pf 'MoonRoad-System\Service\MoonRoad.Service.exe')+'" '),[StringComparison]::OrdinalIgnoreCase)){throw 'Legacy service is still registered.'}
}
function Initialize-MrUnifiedContainers([string]$Pf){
    Assert-MrNativeProgramFiles $Pf
    Assert-MrNoFlatLayout $Pf
    $root=Join-Path $Pf 'MoonRoad-System'
    Ensure-MrSystemContainer $root
    foreach($i in Get-ChildItem -LiteralPath $root -Force -ErrorAction Stop){
        if(!$i.PSIsContainer -or $i.Name -cnotin @('Service','Installer','Uninstall','Runtime') -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected unified system root entry.'}
    }
    $u=Join-Path $root 'Uninstall';$runtime=Join-Path $root 'Runtime'
    Ensure-MrSystemContainer $u;Ensure-MrSystemContainer $runtime
    foreach($i in Get-ChildItem -LiteralPath $runtime -Force -ErrorAction Stop){
        if(!$i.PSIsContainer -or $i.Name -cnotmatch '^(?:machine|user)-history-[0-9a-f]{32}$' -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Pending or unowned runtime; preserve evidence.'}
    }
    # An unregistered predecessor removal may be between service removal and
    # broker cleanup. Do not start a clean install in that interval.
    $reg=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1' -ErrorAction SilentlyContinue
    if(($null -eq $reg -or $reg.DisplayName -cne 'MoonRoad') -and @(Get-ChildItem -LiteralPath $u -Force -ErrorAction Stop).Count){throw 'Pending removal artifacts; preserve evidence.'}
}
