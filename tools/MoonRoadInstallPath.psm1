# MR-10: local application destination policy. No ACL changes to existing folders.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# The host verifies every worker against the embedded manifest before import.
# Reuse the same pinned system-path policy as the bootstrap. Private functions
# remain module-local; only the two existing destination APIs are exported.
. (Join-Path $PSScriptRoot 'MoonRoadRuntimeStage.ps1')
function Assert-MrApplicationDestination([Parameter(Mandatory)][string]$Path,[switch]$LimitedClient) {
    if($Path.Length -gt 180 -or $Path -notmatch '^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*MoonRoad$'){throw 'Choose a local directory named MoonRoad, with a pre-existing parent.'}
    $canonical=[IO.Path]::GetFullPath($Path)
    if($canonical -ine $Path){throw 'Noncanonical destination.'}
    foreach($part in $canonical.Substring(3).Split('\')){
        if($part -in @('.','..') -or $part.EndsWith('.') -or $part.EndsWith(' ') -or $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)'){throw 'Unsafe path component.'}
    }
    $drive=$canonical.Substring(0,2)
    $volumes=@(Get-CimInstance Win32_Volume -Filter "DriveLetter='$drive'" -ErrorAction Stop)
    if($volumes.Count -ne 1 -or $volumes[0].DriveType -ne 3 -or $volumes[0].FileSystem -ne 'NTFS'){throw 'Destination must be on a local fixed NTFS volume.'}
    $di=[IO.DriveInfo]::new($drive+'\');if(!$di.IsReady -or $di.DriveType -ne 'Fixed' -or $di.DriveFormat -ne 'NTFS'){throw 'Destination volume differs.'}
    $pf=[Environment]::GetFolderPath('ProgramFiles');$normal=Join-Path $pf 'MoonRoad'
    # Never place the application inside the service, coordinator, user profiles,
    # Windows or other existing product trees. Nonstandard paths are restricted
    # to a protected pre-existing ancestor chain on a fixed non-system volume.
    $systemDrive=[IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows')).TrimEnd('\')
    if($canonical -ine $normal -and ($drive -ieq $systemDrive)){throw 'Choose Program Files\MoonRoad or a MoonRoad directory with protected existing parents on another local fixed NTFS drive.'}
    if($LimitedClient){
        if($drive -ieq $systemDrive){throw 'Limited placement is available only on a non-system fixed NTFS volume.'}
        return $canonical
    }
    # The default application and the system service share Program Files.
    # Use precisely the same guard, including the existing verified-admin
    # root policy. Do not waive the guard for other accounts or other paths.
    if($canonical -ieq $normal){
        Assert-MrNativeProgramFiles $pf
        return $canonical
    }
    $trusted=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $parent=[IO.Directory]::GetParent($canonical);$direct=$true
    while($null -ne $parent){
        $i=Get-Item -LiteralPath $parent.FullName -Force -ErrorAction Stop
        if(!$i.PSIsContainer -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unsafe destination ancestor.'}
        $acl=Get-Acl -LiteralPath $parent.FullName -ErrorAction Stop
        if($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted){throw ('Untrusted destination parent owner: '+$parent.FullName)}
        # Deny unsafe effective allow rights conservatively. Do not rely on deny
        # ACE ordering, and do not modify the parent ACL. Ancestors above the
        # immediate parent may allow creation of unrelated children, not deletion.
        # At a volume root, adding a new child does not grant DELETE_CHILD.
        # New-MraAppRoot creates a protected DACL and validates ownership before writes.
        $bad=[int]([Security.AccessControl.FileSystemRights]::Delete -bor [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::WriteAttributes -bor [Security.AccessControl.FileSystemRights]::WriteExtendedAttributes -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor [Security.AccessControl.FileSystemRights]::TakeOwnership)
        if($direct -and $null -ne $parent.Parent){$bad=$bad -bor [int]([Security.AccessControl.FileSystemRights]::WriteData -bor [Security.AccessControl.FileSystemRights]::AppendData)}
        foreach($r in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
            if($r.AccessControlType -eq 'Allow' -and !($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and $r.IdentityReference.Value -notin $trusted -and ([int]$r.FileSystemRights -band $bad)){throw ('Destination parent permits untrusted writes or deletion: '+$parent.FullName)}
        }
        $direct=$false;$parent=$parent.Parent
    }
    return $canonical
}
function Test-MrLimitedClientDestination([string]$Path){
    return ([IO.Path]::GetPathRoot($Path) -ine [IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows')))
}
Export-ModuleMember -Function Assert-MrApplicationDestination,Test-MrLimitedClientDestination
