# Build-time inventory and read-only verification. Not an authenticated machine
# authorization or an elevated installer. A future trusted worker must bind the
# manifest to its embedded, authenticated payload and secure execution context.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Assert-Mrp([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Assert-MrpPlain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Assert-Mrp ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) ('Unexpected file type or reparse point: '+$Path)
    $p=[IO.Directory]::GetParent($i.FullName)
    while($null -ne $p){
        $item=Get-Item -LiteralPath $p.FullName -Force -ErrorAction Stop
        Assert-Mrp ($item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) ('Unexpected parent: '+$p.FullName)
        $p=$p.Parent
    }
}
function Assert-MrpRelative([string]$Relative){
    Assert-Mrp ($Relative -match '^[^\\/]+(?:\\[^\\/]+)*$' -and $Relative -notmatch '[:*?"<>|{}\x00-\x1f]' -and $Relative -notmatch '(?:^|\\)\.{1,2}(?:\\|$)') ('Invalid payload relative path: '+$Relative)
    foreach($part in $Relative.Split('\')){
        Assert-Mrp (!$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') ('Unsafe payload path: '+$Relative)
    }
}
function Get-MrpFileTree([string]$Root){
    Assert-MrpPlain $Root $true
    foreach($item in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop | Sort-Object Name)){
        Assert-MrpPlain $item.FullName $item.PSIsContainer
        if($item.PSIsContainer){Get-MrpFileTree $item.FullName}else{$item}
    }
}
function Get-MrPayloadManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)
    $base=(Get-Item -LiteralPath $Root -Force -ErrorAction Stop).FullName.TrimEnd('\')
    Assert-MrpPlain $base $true
    $groups=@('app','machine','worker')
    $entries=@(Get-ChildItem -LiteralPath $base -Force -ErrorAction Stop)
    Assert-Mrp ($entries.Count -eq 3 -and @($entries | Where-Object {$_.Name -cnotin $groups -or !$_.PSIsContainer}).Count -eq 0) 'Unexpected payload group.'
    $records=[Collections.Generic.List[object]]::new()
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($group in $groups){
        $dir=Join-Path $base $group
        $files=@(Get-MrpFileTree $dir)
        Assert-Mrp ($files.Count -gt 0) ('Empty payload group: '+$group)
        foreach($file in $files){
            $relative=$file.FullName.Substring($dir.Length+1)
            Assert-MrpRelative $relative
            Assert-Mrp ($seen.Add($group+'\'+$relative)) 'Duplicate payload file.'
            $records.Add([pscustomobject][ordered]@{group=$group;relative=$relative;length=[long]$file.Length;sha256=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()})
        }
    }
    return [pscustomobject][ordered]@{schema=1;product='MoonRoad';version='1.0.0';files=@($records.ToArray())}
}
function Assert-MrPayloadManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)]$Manifest)
    Assert-Mrp ($Manifest.schema -eq 1 -and $Manifest.product -ceq 'MoonRoad' -and $Manifest.version -ceq '1.0.0') 'Unexpected payload manifest identity.'
    $actual=Get-MrPayloadManifest $Root
    $map=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($f in $Manifest.files){
        Assert-Mrp ($f.group -cin @('app','machine','worker') -and $f.sha256 -cmatch '^[0-9a-f]{64}$' -and $f.length -ge 0) 'Invalid manifest file record.'
        Assert-MrpRelative $f.relative
        $map.Add(($f.group+'\'+$f.relative),$f)
    }
    Assert-Mrp ($map.Count -eq $actual.files.Count) 'Payload file count differs.'
    foreach($f in $actual.files){
        $key=$f.group+'\'+$f.relative
        Assert-Mrp ($map.ContainsKey($key)) ('Unlisted payload file: '+$key)
        $expected=$map[$key]
        Assert-Mrp ($f.relative -ceq $expected.relative -and $f.group -ceq $expected.group -and $f.length -eq $expected.length -and $f.sha256 -ceq $expected.sha256) ('Payload file changed: '+$key)
    }
}
# Verify an already staged/published successor against a trusted expected group.
# Other files (e.g. uninstaller files) are deliberately not adopted as owned.
# The returned shape matches the existing retirement library's successor records.
function Get-MrVerifiedSuccessorInventory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)]$Manifest,[Parameter(Mandatory)][ValidateSet('app','machine')][string]$Group)
    Assert-Mrp ($Manifest.schema -eq 1 -and $Manifest.product -ceq 'MoonRoad' -and $Manifest.version -ceq '1.0.0') 'Unexpected payload manifest identity.'
    Assert-MrpPlain $Root $true
    $base=(Get-Item -LiteralPath $Root -Force).FullName.TrimEnd('\')
    $records=@($Manifest.files | Where-Object {$_.group -ceq $Group})
    Assert-Mrp ($records.Count -gt 0) 'Missing successor records.'
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $out=[Collections.Generic.List[object]]::new()
    foreach($f in $records){
        Assert-MrpRelative $f.relative
        Assert-Mrp ($f.sha256 -cmatch '^[0-9a-f]{64}$' -and $f.length -ge 0 -and $seen.Add($f.relative)) 'Invalid or duplicate successor record.'
        $path=[IO.Path]::GetFullPath((Join-Path $base $f.relative))
        Assert-Mrp ($path.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)) 'Successor escaped root.'
        Assert-MrpPlain $path $false
        $item=Get-Item -LiteralPath $path -Force
        Assert-Mrp ($item.Length -eq $f.length -and (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $f.sha256) ('Successor differs: '+$f.relative)
        $out.Add([pscustomobject]@{relative=$f.relative;sha256=$f.sha256})
    }
    return $out.ToArray()
}
Export-ModuleMember -Function Get-MrPayloadManifest,Assert-MrPayloadManifest,Get-MrVerifiedSuccessorInventory
