# Unified system path contract; mirrored by authenticated installer and native code.
# Read-only functions. No directory creation, ACL repair, registry or SCM writes. Production paths use this contract.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Get-MrSystemLayout {
    [CmdletBinding()]param([string]$TransactionId='')
    if($TransactionId -cne '' -and $TransactionId -cnotmatch '\A[0-9a-f]{32}\z'){throw 'Invalid transaction id.'}
    if(![Environment]::Is64BitProcess){throw '64-bit process required for native Program Files.'}
    $pf=[Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
    if($pf -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($pf) -ine $pf -or $pf.EndsWith('\')){throw 'Invalid native Program Files.'}
    $root=Join-Path $pf 'MoonRoad-System'
    $uninstall=Join-Path $root 'Uninstall';$runtime=Join-Path $root 'Runtime'
    $service=Join-Path $root 'Service';$coordinator=Join-Path $root 'Installer'
    $result=[ordered]@{
        programFiles=$pf;root=$root;service=$service;coordinator=$coordinator;uninstall=$uninstall;runtime=$runtime
        defaultApp=(Join-Path $pf 'MoonRoad');serviceExe=(Join-Path $service 'MoonRoad.Service.exe');core=(Join-Path $service 'core');temp=(Join-Path $service 'temp')
        active=(Join-Path $coordinator 'active');lock=(Join-Path $coordinator 'transaction.lock');machineRuntime=(Join-Path $runtime 'machine')
        oldService=(Join-Path $pf 'MoonRoad-Service');oldCoordinator=(Join-Path $pf 'MoonRoad-InstallCoordinator');oldMachineRuntime=(Join-Path $pf 'MoonRoad-InstallerRuntime')
        novaLinkService=(Join-Path $pf 'NovaLink-Service')
    }
    if($TransactionId -cne ''){
        $id=$TransactionId;$removal=Join-Path $uninstall $id
        $result['id']=$id;$result['removal']=$removal;$result['removalFrontend']=Join-Path $removal 'MoonRoad-Uninstall.exe'
        $result['removalRejected']=Join-Path $runtime ('uninstall-rejected-'+$id)
        $result['userRuntime']=Join-Path $runtime ('user-'+$id)
        $result['machineHistory']=Join-Path $runtime ('machine-history-'+$id)
        $result['userHistory']=Join-Path $runtime ('user-history-'+$id)
        $result['serviceStage']=Join-Path $runtime ('service-stage-'+$id)
        $result['servicePrevious']=Join-Path $runtime ('service-previous-'+$id)
        $result['history']=Join-Path $coordinator ('history-'+$id)
        $result['receipt']=Join-Path $coordinator ('app-committed-'+$id+'.json')
        $result['oldRemoval']=Join-Path $pf ('MoonRoad-Uninstall-'+$id)
        $result['oldUserRuntime']=Join-Path $pf ('MoonRoad-InstallerUserRuntime-'+$id)
    }
    [pscustomobject]$result
}
function Test-MrSystemPathOverlap {
    [CmdletBinding()]param([Parameter(Mandatory)][string]$First,[Parameter(Mandatory)][string]$Second)
    foreach($p in @($First,$Second)){
        if($p -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($p) -ine $p){throw 'Canonical local absolute paths required.'}
        foreach($part in $p.Substring(3).TrimEnd('\').Split('\')){
            if($part -ne '' -and ($part -in @('.','..') -or $part.EndsWith('.') -or $part.EndsWith(' ') -or $part -match '[:*?"<>|\x00-\x1f]' -or $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)')){throw 'Invalid path component.'}
        }
        if($p.Substring(3).Contains('\\')){throw 'Noncanonical path separator.'}
    }
    $a=$First.TrimEnd('\')+'\';$b=$Second.TrimEnd('\')+'\'
    return ($a.StartsWith($b,[StringComparison]::OrdinalIgnoreCase) -or $b.StartsWith($a,[StringComparison]::OrdinalIgnoreCase))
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
Export-ModuleMember -Function Get-MrSystemLayout,Test-MrSystemPathOverlap,Get-MrSystemContainerSddl,Assert-MrSystemContainerAcl
