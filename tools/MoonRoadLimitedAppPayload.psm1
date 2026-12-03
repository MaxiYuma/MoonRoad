# MR-12: client-only publication on a writable fixed NTFS volume, under the
# original interactive user's token. This module is NOT an installer entrypoint.
# The protected uninstaller/registration participant must be connected before
# this route may be selected by the master. No service, registry or ACL writes.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Need-Mrlap([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Assert-MrlapPlain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Need-Mrlap ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected file type or reparse point.'
}
function Assert-MrlapChain([string]$Path){
    $p=[IO.DirectoryInfo]::new($Path)
    while($null -ne $p){Assert-MrlapPlain $p.FullName $true;$p=$p.Parent}
}
function Hash-Mrlap([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()}
function Get-MrlapContext([string]$PlanJson){
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Need-Mrlap ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -ceq 'Desktop' -and !$a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and !$i.IsSystem -and [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0) 'Limited interactive Windows PowerShell x64 required.'
    $p=ConvertFrom-Json -InputObject $PlanJson
    Need-Mrlap ($p.version -eq 1 -and $p.placement -ceq 'limited' -and $p.id -cmatch '^[0-9a-f]{32}$' -and $p.mode -cin @('clean','migration','update') -and $p.service.sid -ceq $i.User.Value -and $p.payloadManifestHash -cmatch '^[0-9a-f]{64}$') 'Invalid limited publication plan.'
    $dest=[string]$p.registration.newApp
    Need-Mrlap ($dest.Length -le 180 -and $dest -match '^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*MoonRoad$' -and [IO.Path]::GetFullPath($dest) -ieq $dest) 'Invalid client destination.'
    foreach($part in $dest.Substring(3).Split('\')){Need-Mrlap ($part -notin @('.','..') -and !$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') 'Invalid destination component.'}
    $drive=[IO.Path]::GetPathRoot($dest);$system=[IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows'));$di=[IO.DriveInfo]::new($drive)
    Need-Mrlap ($drive -ine $system -and $di.IsReady -and $di.DriveType -eq 'Fixed' -and $di.DriveFormat -eq 'NTFS') 'Limited client publication requires a non-system fixed NTFS volume.'
    $parent=[IO.Directory]::GetParent($dest).FullName;Assert-MrlapChain $parent
    if($p.mode -ceq 'migration'){
        $old=[IO.Path]::GetFullPath([string]$p.registration.legacyApp).TrimEnd('\')
        Need-Mrlap (!(($old+'\').StartsWith($dest+'\',[StringComparison]::OrdinalIgnoreCase)) -and !(($dest+'\').StartsWith($old+'\',[StringComparison]::OrdinalIgnoreCase))) 'Legacy and destination overlap.'
    }
    $runtime=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) ('MoonRoad-InstallerUserRuntime-'+$p.id)
    Assert-MrlapChain $runtime
    $mf=Join-Path $runtime 'MoonRoadPayloadManifest.json';Assert-MrlapPlain $mf $false
    Need-Mrlap ((Hash-Mrlap $mf) -ceq $p.payloadManifestHash) 'Manifest digest differs.'
    $m=Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json
    $files=@($m.files | Where-Object group -ceq 'app');Need-Mrlap ($files.Count -gt 0 -and $files.Count -le 10000) 'Invalid app payload count.'
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($r in $files){
        Need-Mrlap ($r.relative -is [string] -and $r.relative -match '^[^\\/]+(?:\\[^\\/]+)*$' -and $r.relative -notmatch '[:*?"<>|{}\x00-\x1f]' -and $r.relative -ine '.moonroad-install.json' -and $r.sha256 -cmatch '^[0-9a-f]{64}$' -and $r.length -ge 0 -and $r.length -le 536870912) 'Invalid client manifest record.'
        foreach($part in $r.relative.Split('\')){Need-Mrlap ($part -notin @('.','..') -and !$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') 'Unsafe payload component.'}
        Need-Mrlap ($seen.Add($r.relative)) 'Duplicate client file.'
        $d=[IO.Path]::GetDirectoryName($r.relative)
        while($d){[void]$dirs.Add($d);$d=[IO.Path]::GetDirectoryName($d)}
    }
    foreach($d in $dirs){Need-Mrlap (!$seen.Contains($d)) 'File/directory payload collision.'}
    Need-Mrlap ($seen.Contains('MoonRoad.exe') -and $seen.Contains('MoonRoad.Service.DesktopBridge.exe')) 'Missing client entrypoints.'
    $sha=[Security.Cryptography.SHA256]::Create();try{$ph=[BitConverter]::ToString($sha.ComputeHash([Text.UTF8Encoding]::new($false,$true).GetBytes($PlanJson))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
    return @{p=$p;dest=$dest;parent=$parent;stage=(Join-Path $parent ('MoonRoad-Stage-'+$p.id));rejected=(Join-Path $parent ('MoonRoad-Rejected-'+$p.id));previous=(Join-Path $parent ('MoonRoad-AppPrevious-'+$p.id));source=(Join-Path $runtime 'app');files=$files;names=$seen;dirs=$dirs;marker=('{0}:{1}' -f $p.id,$ph)}
}
function Assert-MrlapMarker($C,[string]$Root){
    Assert-MrlapChain $Root
    $f=Join-Path $Root '.moonroad-install.json';Assert-MrlapPlain $f $false
    Need-Mrlap ((Get-Item -LiteralPath $f).Length -le 128 -and [IO.File]::ReadAllText($f) -ceq $C.marker) 'Client ownership marker differs.'
}
function Get-MrlapTree([string]$Root,[string]$Dir){
    Assert-MrlapChain $Dir
    foreach($i in @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction Stop)){
        Assert-MrlapPlain $i.FullName $i.PSIsContainer
        [pscustomobject]@{relative=$i.FullName.Substring($Root.Length+1);directory=$i.PSIsContainer}
        if($i.PSIsContainer){Get-MrlapTree $Root $i.FullName}
    }
}
function Assert-MrlapComplete($C,[string]$Root){
    Assert-MrlapMarker $C $Root
    $tree=@(Get-MrlapTree $Root $Root)
    Need-Mrlap ($tree.Count -eq ($C.files.Count+$C.dirs.Count+1)) 'Client tree differs from manifest.'
    foreach($item in $tree){
        if($item.directory){Need-Mrlap ($C.dirs.Contains($item.relative)) 'Unexpected client directory.'}
        elseif($item.relative -cne '.moonroad-install.json'){Need-Mrlap ($C.names.Contains($item.relative)) 'Unexpected client file.'}
    }
    foreach($r in $C.files){$f=Join-Path $Root $r.relative;Assert-MrlapPlain $f $false;Need-Mrlap ((Get-Item -LiteralPath $f).Length -eq [long]$r.length -and (Hash-Mrlap $f) -ceq $r.sha256) 'Client file differs from manifest.'}
}
function Assert-MrlapPrevious($C,[string]$Root){
    $p=$C.p.previousLimited
    Need-Mrlap ($null -ne $p -and $p.marker -cmatch '^[0-9a-f]{32}:[0-9a-f]{64}$') 'Missing previous limited receipt.'
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($r in $p.tree){
        Need-Mrlap ($r.relative -is [string] -and $r.relative -match '^[^\\/]+(?:\\[^\\/]+)*$' -and $r.relative -notmatch '[:*?"<>|{}\x00-\x1f]' -and $r.relative -ine '.moonroad-install.json' -and $r.sha256 -cmatch '^[0-9a-f]{64}$' -and $r.length -ge 0) 'Invalid previous inventory.'
        foreach($part in $r.relative.Split('\')){Need-Mrlap ($part -notin @('.','..') -and !$part.EndsWith('.') -and !$part.EndsWith(' ')) 'Unsafe previous inventory.'}
        Need-Mrlap ($seen.Add($r.relative)) 'Duplicate previous entry.'
        $d=[IO.Path]::GetDirectoryName($r.relative);while($d){[void]$dirs.Add($d);$d=[IO.Path]::GetDirectoryName($d)}
    }
    Need-Mrlap ($seen.Contains('MoonRoad.exe') -and $seen.Contains('MoonRoad.Service.DesktopBridge.exe')) 'Missing previous client entrypoints.'
    Assert-MrlapComplete @{files=@($p.tree);names=$seen;dirs=$dirs;marker=$p.marker} $Root
}
function Assert-MrlapBefore($C){
    foreach($path in @($C.stage,$C.rejected,$C.previous)){Need-Mrlap (!(Test-Path -LiteralPath $path)) 'Client transaction directory exists.'}
    if($C.p.mode -ceq 'update'){Assert-MrlapPrevious $C $C.dest}else{Need-Mrlap (!(Test-Path -LiteralPath $C.dest)) 'Destination exists.'}
    Assert-MrlapChain $C.source
}
# Called only by the authenticated original-user host after durable master commit.
# Full validation precedes any deletion; never recursively delete a user tree.
function Remove-MrlapCommittedPrevious($C){
    Need-Mrlap ($C.p.mode -ceq 'update') 'Previous retirement requires update.'
    Assert-MrlapComplete $C $C.dest
    if(!(Test-Path -LiteralPath $C.previous)){return}
    Assert-MrlapPrevious $C $C.previous
    $tree=@(Get-MrlapTree $C.previous $C.previous)
    foreach($r in $C.p.previousLimited.tree){
        Assert-MrlapMarker @{marker=$C.p.previousLimited.marker} $C.previous
        $f=Join-Path $C.previous $r.relative
        Assert-MrlapChain ([IO.Path]::GetDirectoryName($f));Assert-MrlapPlain $f $false
        Need-Mrlap ((Get-Item -LiteralPath $f).Length -eq [long]$r.length -and (Hash-Mrlap $f) -ceq $r.sha256) 'Previous file changed during retirement.'
        [IO.File]::Delete($f)
    }
    foreach($d in @($tree | Where-Object directory | Sort-Object {$_.relative.Length} -Descending)){
        $path=Join-Path $C.previous $d.relative;Assert-MrlapChain $path;[IO.Directory]::Delete($path,$false)
    }
    Assert-MrlapMarker @{marker=$C.p.previousLimited.marker} $C.previous
    Need-Mrlap (@(Get-ChildItem -LiteralPath $C.previous -Force).Count -eq 1) 'Unexpected previous entries; preserve marker.'
    [IO.File]::Delete((Join-Path $C.previous '.moonroad-install.json'))
    Assert-MrlapChain $C.previous;[IO.Directory]::Delete($C.previous,$false)
}
function Invoke-MrLimitedAppPayload {
    [CmdletBinding()]param([Parameter(Mandatory)][ValidateSet('preflight','publish','verify','undo','retire')][string]$Operation,[Parameter(Mandatory)][string]$PlanJson)
    $c=Get-MrlapContext $PlanJson
    switch($Operation){
        'preflight' {
            Assert-MrlapBefore $c
        }
        'publish' {
            Assert-MrlapBefore $c
            $null=New-Item -ItemType Directory -Path $c.stage -ErrorAction Stop
            Assert-MrlapChain $c.stage
            $marker=Join-Path $c.stage '.moonroad-install.json';$bytes=[Text.UTF8Encoding]::new($false).GetBytes($c.marker)
            $ms=[IO.File]::Open($marker,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);try{$ms.Write($bytes,0,$bytes.Length);$ms.Flush($true)}finally{$ms.Dispose()}
            foreach($d in @($c.dirs | Sort-Object Length)){$target=Join-Path $c.stage $d;Assert-MrlapChain ([IO.Path]::GetDirectoryName($target));$null=New-Item -ItemType Directory -Path $target -ErrorAction Stop;Assert-MrlapPlain $target $true}
            foreach($r in $c.files){
                $src=Join-Path $c.source $r.relative;$dst=Join-Path $c.stage $r.relative
                Assert-MrlapChain ([IO.Path]::GetDirectoryName($src));Assert-MrlapPlain $src $false;Assert-MrlapChain ([IO.Path]::GetDirectoryName($dst))
                $inputStream=[IO.File]::Open($src,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
                try{
                    Need-Mrlap ($inputStream.Length -eq [long]$r.length) 'Source size differs.'
                    $sha=[Security.Cryptography.SHA256]::Create();try{$h=[BitConverter]::ToString($sha.ComputeHash($inputStream)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()};Need-Mrlap ($h -ceq $r.sha256) 'Source digest differs.';$inputStream.Position=0
                    $out=[IO.File]::Open($dst,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);try{$inputStream.CopyTo($out);$out.Flush($true)}finally{$out.Dispose()}
                }finally{$inputStream.Dispose()}
            }
            Assert-MrlapComplete $c $c.stage;Assert-MrlapChain $c.parent
            if($c.p.mode -ceq 'update'){Assert-MrlapPrevious $c $c.dest;Need-Mrlap (!(Test-Path -LiteralPath $c.previous)) 'Previous directory appeared.';[IO.Directory]::Move($c.dest,$c.previous)}
            Need-Mrlap (!(Test-Path -LiteralPath $c.dest)) 'Destination appeared during publication.' 
            [IO.Directory]::Move($c.stage,$c.dest);Assert-MrlapComplete $c $c.dest
        }
        'verify' {Assert-MrlapComplete $c $c.dest}
        'retire' {Remove-MrlapCommittedPrevious $c}
        'undo' {
            # Never recursively delete an unknown or partially copied user tree.
            # An interrupted stage is retained; a published tree is quarantined
            # only if its transaction marker and entire payload match.
            if($c.p.mode -ceq 'update' -and !(Test-Path -LiteralPath $c.previous)){
                Assert-MrlapPrevious $c $c.dest
            }elseif(Test-Path -LiteralPath $c.dest){
                Assert-MrlapComplete $c $c.dest;Need-Mrlap (!(Test-Path -LiteralPath $c.rejected) -and !(Test-Path -LiteralPath $c.stage)) 'Unexpected transaction tree.';[IO.Directory]::Move($c.dest,$c.rejected)
            }
            if(Test-Path -LiteralPath $c.stage){Assert-MrlapMarker $c $c.stage;Need-Mrlap (!(Test-Path -LiteralPath $c.rejected)) 'Existing rejected tree.';[IO.Directory]::Move($c.stage,$c.rejected)}
            if($c.p.mode -ceq 'update' -and (Test-Path -LiteralPath $c.previous)){
                Assert-MrlapPrevious $c $c.previous;Need-Mrlap (!(Test-Path -LiteralPath $c.dest)) 'Destination occupied during restoration.';[IO.Directory]::Move($c.previous,$c.dest);Assert-MrlapPrevious $c $c.dest
            }
        }
    }
    return $true
}
Export-ModuleMember -Function Invoke-MrLimitedAppPayload
