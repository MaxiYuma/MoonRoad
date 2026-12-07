# MR-08: limited-token legacy application retirement participant.
# Library only. A trusted worker must authorize dispatch AFTER durable master commit.
# The user token cannot read the protected master journal. Arguments alone do NOT prove commit.
# Never dot-source or invoke this library in an elevated worker.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadLegacyInventory.psm1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'MoonRoadPayloadManifest.psm1') -ErrorAction Stop
function Require-Mra([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Get-MraPath([string]$Path){
    Require-Mra ($Path -match '^[A-Za-z]:\\.+' -and $Path.Substring(2) -notmatch '[:*?"<>|\r\n\x00]') 'Expected absolute local path.'
    $v=[IO.Path]::GetFullPath($Path).TrimEnd('\')
    Require-Mra ($v.Length -gt 3 -and $v -ieq $Path.TrimEnd('\')) 'Noncanonical application path.'
    foreach($part in $v.Substring(3).Split('\')){
        Require-Mra ($part.Length -gt 0 -and !$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') 'Unsafe application path.'
    }
    return $v
}
function Test-MraEntry([string]$Path){
    try{[void][IO.File]::GetAttributes($Path);return $true}
    catch [IO.FileNotFoundException]{return $false}
    catch [IO.DirectoryNotFoundException]{return $false}
}
function Assert-MraChain([string]$Path,[bool]$Directory){
    $p=$Path;$leaf=$true
    while($p){
        if(Test-MraEntry $p){
            $i=Get-Item -LiteralPath $p -Force -ErrorAction Stop
            Require-Mra (!($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $i.PSIsContainer -eq (!$leaf -or $Directory)) 'Unexpected file type or reparse point.'
        }
        $parent=[IO.Directory]::GetParent($p);if($null -eq $parent){break};$p=$parent.FullName;$leaf=$false
    }
}
function Assert-MraRegistration([string]$New){
    $key='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
    $r=Get-ItemProperty -LiteralPath $key -ErrorAction Stop
    Require-Mra ($r.DisplayName -ceq 'MoonRoad' -and $r.DisplayVersion -ceq '1.0.1' -and $r.Publisher -ceq 'MoonRoad' -and (Get-MraPath $r.InstallLocation) -ieq $New) 'Successor registration differs.'
    $separate='^"'+[regex]::Escape([Environment]::GetFolderPath('ProgramFiles'))+'\\MoonRoad-System\\Uninstall\\[0-9a-f]{32}\\(?:unins[0-9]{3}|Uninstall|MoonRoad-Uninstall)\.exe"$'
    Require-Mra ($r.UninstallString -imatch ('^"'+[regex]::Escape($New)+'\\unins[0-9]{3}\.exe"$') -or $r.UninstallString -imatch $separate) 'Successor uninstaller registration differs.' 
    $u=$r.UninstallString.Trim('"');Assert-MraChain $u $false
    Require-Mra (Test-MraEntry $u) 'Successor uninstaller missing.'
    Require-Mra ($null -eq (Get-CimInstance Win32_Service -Filter "Name='NovaLink.Service'" -ErrorAction Stop)) 'Legacy service remains registered.'
    $svc=Get-CimInstance Win32_Service -Filter "Name='MoonRoad.Service'" -ErrorAction Stop
    Require-Mra ($null -ne $svc -and $svc.State -eq 'Running' -and $svc.StartMode -eq 'Auto') 'Successor service not healthy.'
    Require-Mra (@(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue).Count -eq 0) 'Close both clients before cleanup.'
}
function Invoke-MrLimitedLegacyAppRetirement {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LegacyAppRoot,[Parameter(Mandatory)][string]$NewAppRoot,[Parameter(Mandatory)][string]$OriginalSid,[Parameter(Mandatory)]$SuccessorManifest,[Parameter(Mandatory)][string]$LegacyUninstaller,[Parameter(Mandatory)][string]$TransactionId)
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require-Mra ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop' -and !$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and $identity.User.Value -ceq $OriginalSid -and $OriginalSid -match '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Original limited user token required.'
    $old=Get-MraPath $LegacyAppRoot;$new=Get-MraPath $NewAppRoot
    Require-Mra (!(($old+'\').StartsWith($new+'\',[StringComparison]::OrdinalIgnoreCase)) -and !(($new+'\').StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase))) 'Application paths overlap.'
    Assert-MraChain $old $true;Assert-MraChain $new $true
    Assert-MraRegistration $new
    $successor=@(Get-MrVerifiedSuccessorInventory -Root $new -Manifest $SuccessorManifest -Group app)
    Require-Mra (@($successor | Where-Object relative -ceq 'MoonRoad.exe').Count -eq 1 -and $successor.Count -gt 1) 'Successor application inventory incomplete.'
    Require-Mra ($TransactionId -cmatch '^[0-9a-f]{32}$' -and $LegacyUninstaller -imatch ('^'+[regex]::Escape($old)+'\\unins[0-9]{3}\.exe$')) 'Invalid legacy uninstall record.'
    $m=Get-MrKnownLegacyInventory
    $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending=[Collections.Generic.List[object]]::new()
    foreach($r in $m.applicationFiles){
        $path=Get-MraPath (Join-Path $old ([string]$r.relative))
        Require-Mra ($path.StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase)) 'Legacy path escaped root.'
        $parent=[IO.Path]::GetDirectoryName($path)
        while($parent -ine $old){[void]$dirs.Add($parent);$parent=[IO.Path]::GetDirectoryName($parent)}
        Assert-MraChain $path $false
        if(Test-MraEntry $path){
            Require-Mra ((Get-Item -LiteralPath $path -Force).Length -eq $r.size -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ieq $r.sha256) ('Changed legacy file: '+$r.relative)
            $pending.Add([pscustomobject]@{path=$path;hash=$r.sha256})
        }
    }
    # No elevated file operations. Generated uninstall files are not pinned payload.
    # Archive those separately using the protected pre-commit registry identity.
    $removed=0
    foreach($r in $pending){
        Assert-MraRegistration $new;Assert-MraChain $r.path $false
        if(Test-MraEntry $r.path){
            Require-Mra ((Get-FileHash -LiteralPath $r.path -Algorithm SHA256).Hash -ieq $r.hash) 'Legacy app file changed during retirement.'
            [IO.File]::Delete($r.path);$removed++
        }
    }
    # Never run the obsolete uninstaller (shared AppId). Save byte-identical copies
    # with non-executable extensions before removing its registered file pair.
    $arch=Join-Path ([Environment]::GetFolderPath('ApplicationData')) ('NovaLink_Recovery_'+$TransactionId)
    if(!(Test-MraEntry $arch)){$arch=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('MoonRoad\Recovery\NovaLink_Recovery_'+$TransactionId)}
    $receipt=Join-Path $arch '.moonroad-migration-receipt.json'
    Assert-MraChain $arch $true;Assert-MraChain $receipt $false
    Require-Mra (Test-MraEntry $receipt) 'Legacy data recovery receipt missing.'
    $archiveDir=Join-Path $arch 'RetiredUninstaller'
    if(!(Test-MraEntry $archiveDir)){[void][IO.Directory]::CreateDirectory($archiveDir)}
    Assert-MraChain $archiveDir $true
    $retired=0
    foreach($path in @($LegacyUninstaller,[IO.Path]::ChangeExtension($LegacyUninstaller,'.dat'),[IO.Path]::ChangeExtension($LegacyUninstaller,'.msg'))){
        Assert-MraRegistration $new;Assert-MraChain $path $false
        if(!(Test-MraEntry $path)){continue}
        $saved=Join-Path $archiveDir ([IO.Path]::GetFileName($path)+'.retired')
        $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
        if(!(Test-MraEntry $saved)){
            # CreateNew, same user's copy, no overwrite and no executable suffix.
            $inputStream=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            try{
                $out=[IO.File]::Open($saved,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try{$inputStream.CopyTo($out);$out.Flush($true)}finally{$out.Dispose()}
            }finally{$inputStream.Dispose()}
        }
        Assert-MraChain $saved $false;Assert-MraChain $path $false
        Require-Mra ((Get-FileHash -LiteralPath $saved -Algorithm SHA256).Hash -ieq $hash -and (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ieq $hash) 'Retired uninstall copy differs; source preserved.'
        Assert-MraRegistration $new;[IO.File]::Delete($path);$retired++
    }
    # Only manifest-derived directories, deepest first, never recursive.
    foreach($dir in @($dirs | Sort-Object Length -Descending)+@($old)){
        if(Test-MraEntry $dir){
            Assert-MraChain $dir $true
            if(@(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0){[IO.Directory]::Delete($dir,$false)}
        }
    }
    return [pscustomobject]@{RemovedFiles=$removed;ArchivedUninstallerFiles=$retired;LegacyRoot=$old;LegacyRootRemaining=(Test-MraEntry $old)}
}
Export-ModuleMember -Function Invoke-MrLimitedLegacyAppRetirement
