# MR-06C6E.6: destination selection and manifest-bound post-commit file retirement.
# Library only. A trusted coordinator must own the lock, plan, and journal.
# Never call from elevated code using a user-writable plan or module.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallJournal.psm1') -ErrorAction Stop
function Require-Mr([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Get-MrFullPath([string]$Path){
    Require-Mr ($Path -match '^[A-Za-z]:\\' -and $Path -notmatch '[\r\n\x00]' -and $Path.Substring(2) -notmatch '[:*?"<>|]') 'Expected absolute local drive path.'
    $p=[IO.Path]::GetFullPath($Path).TrimEnd('\')
    Require-Mr ($p.Length -gt 3) 'Drive root cannot be an installation or cleanup directory.'
    foreach($part in $p.Substring(3).Split('\')){
        Require-Mr ($part.Length -gt 0 -and !$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') 'Unsafe path component.'
    }
    return $p
}
function Test-MrEntry([string]$Path){
    try{[void][IO.File]::GetAttributes($Path);return $true}
    catch [IO.FileNotFoundException]{return $false}
    catch [IO.DirectoryNotFoundException]{return $false}
}
function Assert-MrPlainChain([string]$Path,[bool]$LeafDirectory){
    $p=$Path;$leaf=$true
    while($p){
        if(Test-MrEntry $p){
            $i=Get-Item -LiteralPath $p -Force -ErrorAction Stop
            Require-Mr (!($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Reparse point refused.'
            Require-Mr ($i.PSIsContainer -eq (!$leaf -or $LeafDirectory)) 'Unexpected file type.'
        }
        $parent=[IO.Directory]::GetParent($p);if($null -eq $parent){break};$p=$parent.FullName;$leaf=$false
    }
}
function Assert-MrSeparate([string]$A,[string]$B){
    $a1=$A.TrimEnd('\')+'\';$b1=$B.TrimEnd('\')+'\'
    Require-Mr (!$a1.StartsWith($b1,[StringComparison]::OrdinalIgnoreCase) -and !$b1.StartsWith($a1,[StringComparison]::OrdinalIgnoreCase)) 'Source and destination overlap.'
}
function Get-MrMigrationDestination {
    param([Parameter(Mandatory)][string]$LegacyDirectory,[string]$RequestedDirectory)
    $old=Get-MrFullPath $LegacyDirectory
    Assert-MrPlainChain $old $true
    Require-Mr (Test-MrEntry $old) 'Legacy installation directory missing.'
    if([string]::IsNullOrWhiteSpace($RequestedDirectory)){
        $RequestedDirectory=Join-Path ([IO.Directory]::GetParent($old).FullName) 'MoonRoad'
    }
    $new=Get-MrFullPath $RequestedDirectory
    Assert-MrSeparate $old $new
    Assert-MrPlainChain $new $true
    # Do not silently adopt even an empty directory: coordinator needs exclusive ownership.
    Require-Mr (!(Test-MrEntry $new)) 'Destination already exists; choose an unused directory.'
    return $new
}
function Get-MrManifestPath([string]$Root,[string]$Relative){
    Require-Mr ($Relative -match '^[^\\/]+(?:\\[^\\/]+)*$' -and $Relative -notmatch '[:*?"<>|\r\n\x00]' -and $Relative -notmatch '(?:^|\\)\.{1,2}(?:\\|$)') 'Invalid manifest relative path.'
    $p=Get-MrFullPath (Join-Path $Root $Relative)
    Require-Mr ($p.StartsWith($Root+'\',[StringComparison]::OrdinalIgnoreCase)) 'Manifest path escaped root.'
    Assert-MrPlainChain $p $false
    return $p
}
function Get-MrFileDigest([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()}
function Get-MrPlanDigest([string]$Json){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Json))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}
function Invoke-MrLegacyRetirement {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$JournalDirectory,[Parameter(Mandatory)][string]$PlanJson)
    # The plan is the SAME exact UTF-8 string bound at master begin; it is not
    # a free-standing cleanup authorization. Production must authenticate it.
    $j=Read-MrJournal $JournalDirectory
    Require-Mr ($j.status -ceq 'committed') 'Legacy cleanup requires committed master journal.'
    Require-Mr ($j.planHash -ceq (Get-MrPlanDigest $PlanJson)) 'Cleanup plan is not bound to journal.'
    $p=ConvertFrom-Json -InputObject $PlanJson
    Require-Mr ($p.version -eq 1 -and $p.id -ceq $j.id) 'Cleanup plan identity mismatch.'
    $groups=@($p.retirements);Require-Mr ($groups.Count -gt 0) 'Missing retirement groups.'
    $roots=[Collections.Generic.List[string]]::new()
    $files=[Collections.Generic.List[object]]::new()
    $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($group in $groups){
        $old=Get-MrFullPath $group.oldRoot;$new=Get-MrFullPath $group.newRoot
        Assert-MrSeparate $old $new
        foreach($root in $roots){Assert-MrSeparate $root $old;Assert-MrSeparate $root $new}
        $roots.Add($old);$roots.Add($new)
        Assert-MrPlainChain $old $true;Assert-MrPlainChain $new $true
        # All groups are checked before any cleanup. No recursive deletion.
        $successor=@($group.successor);Require-Mr ($successor.Count -gt 0) 'Missing verified successor inventory.'
        foreach($entry in $successor){
            Require-Mr ($entry.sha256 -cmatch '^[0-9a-f]{64}$') 'Invalid successor hash.'
            $file=Get-MrManifestPath $new $entry.relative
            Require-Mr ($seen.Add($file)) 'Duplicate successor path.'
            Require-Mr ((Test-MrEntry $file) -and (Get-MrFileDigest $file) -ceq $entry.sha256) 'Successor inventory changed.'
        }
        $retire=@($group.retire);Require-Mr ($retire.Count -gt 0) 'Missing legacy ownership inventory.'
        foreach($entry in $retire){
            Require-Mr ($entry.sha256 -cmatch '^[0-9a-f]{64}$') 'Invalid legacy hash.'
            $file=Get-MrManifestPath $old $entry.relative
            Require-Mr ($seen.Add($file)) 'Duplicate legacy path.'
            if(Test-MrEntry $file){Require-Mr ((Get-MrFileDigest $file) -ceq $entry.sha256) 'Legacy file changed; preserve it.'}
            $files.Add([pscustomobject]@{Path=$file;Hash=$entry.sha256})
            $dir=[IO.Path]::GetDirectoryName($file)
            while($dir.StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase)){[void]$dirs.Add($dir);$dir=[IO.Path]::GetDirectoryName($dir)}
        }
        [void]$dirs.Add($old)
    }
    # Validate the complete plan before deleting anything. Never recursively
    # delete a directory or expand a wildcard. Missing files allow forward retry.
    $removed=0
    foreach($f in $files){
        Assert-MrPlainChain $f.Path $false
        if(Test-MrEntry $f.Path){
            Require-Mr ((Get-MrFileDigest $f.Path) -ceq $f.Hash) 'Legacy file changed during cleanup.'
            [IO.File]::Delete($f.Path);$removed++
        }
    }
    foreach($dir in @($dirs | Sort-Object -Property Length -Descending)){
        Assert-MrPlainChain $dir $true
        if((Test-MrEntry $dir) -and @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop).Count -eq 0){[IO.Directory]::Delete($dir,$false)}
    }
    return [pscustomobject]@{RemovedFiles=$removed;RetainedLegacyRoots=@($groups | ForEach-Object { if(Test-MrEntry $_.oldRoot){$_.oldRoot} })}
}
Export-ModuleMember -Function Get-MrMigrationDestination,Get-MrPlanDigest,Invoke-MrLegacyRetirement
