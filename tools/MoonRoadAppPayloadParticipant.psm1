# MR-09: application publication participant. Only the protected master may call it.
# The private inner Inno installer creates the native uninstall log at its final path.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'MoonRoadPayloadManifest.psm1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallPath.psm1') -ErrorAction Stop
$script:utf8=[Text.UTF8Encoding]::new($false,$true)
function Require-Mra([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Hash-Mra([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function TextHash-Mra([string]$Text){$h=[Security.Cryptography.SHA256]::Create();try{[BitConverter]::ToString($h.ComputeHash($script:utf8.GetBytes($Text))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
function Write-MraReceipt([string]$Path,$Value){
    $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
    $tmp=$Path+'.pending';$f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$acl)
    try{$b=$script:utf8.GetBytes((ConvertTo-Json -InputObject $Value -Depth 10 -Compress));$f.Write($b,0,$b.Length);$f.Flush($true)}finally{$f.Dispose()}
    [IO.File]::Move($tmp,$Path);Assert-MrProtectedObject $Path $false
}
function Assert-MraAppObject([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force
    Require-Mra ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected app file or reparse point.'
    $acl=Get-Acl -LiteralPath $Path
    Require-Mra ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @('S-1-5-32-544','S-1-5-18')) 'Unexpected application object owner.'
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    Require-Mra ($rules.Count -gt 0) 'Missing application DACL.'
    foreach($r in $rules){
        $sid=$r.IdentityReference.Value
        Require-Mra ($r.AccessControlType -eq 'Allow' -and $sid -in @('S-1-5-32-544','S-1-5-18','S-1-5-32-545')) 'Unexpected application access rule.'
        if($sid -ceq 'S-1-5-32-545'){Require-Mra (([int]$r.FileSystemRights -band (-bnot 0x1200a9)) -eq 0) 'Ordinary user has write access to application.'}
    }
}
function New-MraAppRoot([string]$Path){
    Require-Mra (!(Test-Path -LiteralPath $Path)) 'Application destination exists.'
    $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)')
    [void][IO.Directory]::CreateDirectory($Path,$acl);Assert-MraAppObject $Path $true
}
function Get-MraTree([string]$Root,[string]$Dir){
    Assert-MraAppObject $Dir $true
    foreach($i in @(Get-ChildItem -LiteralPath $Dir -Force | Sort-Object Name)){
        Assert-MraAppObject $i.FullName $i.PSIsContainer
        if($i.PSIsContainer){Get-MraTree $Root $i.FullName}else{[pscustomobject][ordered]@{relative=$i.FullName.Substring($Root.Length+1);length=[long]$i.Length;sha256=(Hash-Mra $i.FullName)}}
    }
}
function Assert-MraTree([string]$Root,$Expected){
    $actual=@(Get-MraTree $Root $Root);$map=@{}
    foreach($r in $Expected){Require-Mra (!$map.ContainsKey([string]$r.relative)) 'Duplicate expected app entry.';$map[[string]$r.relative]=$r}
    Require-Mra ($actual.Count -eq $map.Count) 'App tree differs from receipt.'
    foreach($r in $actual){Require-Mra ($map.ContainsKey($r.relative) -and $r.length -eq $map[$r.relative].length -and $r.sha256 -ceq $map[$r.relative].sha256) 'Application file differs from receipt.'}
}
# Protected destination only: remove known files and expected empty directories.
function Remove-MraCommittedPrevious($C){
    Require-Mra (!$C.limited -and $C.p.mode -ceq 'update') 'Invalid protected retirement context.'
    if(!(Test-Path -LiteralPath $C.old)){return}
    $b=Read-MraReceipt $C.before $C.p.id $C.h
    Assert-MraTree $C.old $b.tree
    $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($r in $b.tree){
        $rel=[string]$r.relative
        Require-Mra ($rel -match '^[^\\/:*?"<>|]+(?:\\[^\\/:*?"<>|]+)*$' -and @($rel.Split('\') | Where-Object {$_ -in @('.','..') -or $_.EndsWith('.') -or $_.EndsWith(' ')}).Count -eq 0) 'Unsafe previous entry.'
        $d=[IO.Path]::GetDirectoryName($rel);while($d){[void]$dirs.Add($d);$d=[IO.Path]::GetDirectoryName($d)}
    }
    # Inspect only validated ordinary directory chains, no reparse traversal.
    $queue=[Collections.Generic.Queue[string]]::new();$queue.Enqueue($C.old)
    while($queue.Count -gt 0){
        $d=$queue.Dequeue();Assert-MraAppObject $d $true
        foreach($item in @(Get-ChildItem -LiteralPath $d -Force)){
            Assert-MraAppObject $item.FullName $item.PSIsContainer
            if($item.PSIsContainer){Require-Mra ($dirs.Contains($item.FullName.Substring($C.old.Length+1))) 'Unexpected previous directory.';$queue.Enqueue($item.FullName)}
        }
    }
    foreach($r in $b.tree){$f=Join-Path $C.old $r.relative;Assert-MraAppObject $f $false;Require-Mra ((Get-Item -LiteralPath $f).Length -eq [long]$r.length -and (Hash-Mra $f) -ceq $r.sha256) 'Previous file changed.';[IO.File]::Delete($f)}
    foreach($d in @($dirs | Sort-Object Length -Descending)){$path=Join-Path $C.old $d;Assert-MraAppObject $path $true;[IO.Directory]::Delete($path,$false)}
    Assert-MraAppObject $C.old $true;[IO.Directory]::Delete($C.old,$false)
}
function Read-MraReceipt([string]$Path,[string]$Id,[string]$Hash){
    Assert-MrProtectedObject $Path $false
    $r=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path,$script:utf8))
    Require-Mra ($r.id -ceq $Id -and $r.planHash -ceq $Hash) 'Application receipt is not bound to plan.';return $r
}
function Get-MraContext([string]$Json,[string]$Journal,[string]$Op){
    $pf=[Environment]::GetFolderPath('ProgramFiles');$base=Join-Path $pf 'MoonRoad-System\Installer';$active=Join-Path $base 'active'
    Require-Mra ($Journal -ceq (Join-Path $active 'journal') -and $PSScriptRoot -ieq (Join-Path $pf 'MoonRoad-System\Runtime\machine')) 'Invalid application participant context.'
    foreach($d in @($PSScriptRoot,$base,$active,$Journal)){Assert-MrProtectedObject $d $true}
    $planFile=Join-Path $active 'plan.json';Assert-MrProtectedObject $planFile $false
    Require-Mra ([IO.File]::ReadAllText($planFile,$script:utf8) -ceq $Json) 'Protected plan differs.'
    $p=ConvertFrom-Json -InputObject $Json;$h=TextHash-Mra $Json;$s=Read-MrProtectedJournal $Journal
    Require-Mra ($p.id -cmatch '^[0-9a-f]{32}$' -and $s.id -ceq $p.id -and $s.planHash -ceq $h) 'Application operation not bound to journal.'
    $limited=($p.placement -ceq 'limited')
    $root=Assert-MrApplicationDestination -Path ([string]$p.registration.newApp) -LimitedClient:$limited
    $parent=[IO.Path]::GetDirectoryName($root)
    Require-Mra ($p.mode -cin @('migration','clean','update')) 'Unsupported application mode.'
    $allowed=switch -CaseSensitive ($Op){
      'backup' {$s.status -ceq 'active' -and $s.pending -ceq 'backup'}
      'publish' {$s.status -ceq 'active' -and $s.pending -ceq 'payload'}
      'verify' {$s.status -ceq 'active' -and $s.pending -cin @('registration','verify')}
      'registration-receipt' {$s.status -ceq 'active' -and $s.pending -ceq 'registration'}
      'undo' {$s.status -ceq 'rolling-back' -and $s.undoPending -ceq 'payload'}
      'undo-backup' {$s.status -ceq 'rolling-back' -and $s.undoPending -ceq 'backup'}
      'finish-commit' {$s.status -ceq 'committed'}
      'finish-rollback' {$s.status -ceq 'rolled-back'}
      default {$false}
    }
    Require-Mra $allowed 'Application operation refused by master journal.'
    $mfile=Join-Path $PSScriptRoot 'MoonRoadPayloadManifest.json';Assert-MrProtectedObject $mfile $false
    Require-Mra ((Hash-Mra $mfile) -ceq $p.payloadManifestHash) 'Payload manifest differs.'
    $m=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($mfile,$script:utf8));$id=$p.id
    $uninstall=Join-Path $pf ('MoonRoad-System\Uninstall\'+$id)
    $uninstallRejected=Join-Path $pf ('MoonRoad-System\Runtime\uninstall-rejected-'+$id)
    return @{limited=$limited;uninstall=$uninstall;uninstallRejected=$uninstallRejected;p=$p;h=$h;root=$root;base=$base;old=(Join-Path $parent ('MoonRoad-AppPrevious-'+$id));rejected=(Join-Path $parent ('MoonRoad-AppRejected-'+$id));before=(Join-Path $base ('app-before-'+$id+'.json'));after=(Join-Path $base ('app-after-'+$id+'.json'));current=(Join-Path $base ('app-committed-'+$id+'.json'));manifest=$m;inner=(Join-Path $PSScriptRoot $(if($limited){'MoonRoad-RemovalPayload.exe'}else{'MoonRoad-AppPayload.exe'}))}
}
function Assert-MraSeparateUninstaller($R){
    $pf=[Environment]::GetFolderPath('ProgramFiles')
    Require-Mra ($R.id -cmatch '^[0-9a-f]{32}$') 'Invalid uninstall receipt identity.'
    $root=Join-Path $pf ('MoonRoad-System\Uninstall\'+$R.id)
    Require-Mra ($R.path -imatch ('^'+[regex]::Escape($root)+'\\unins[0-9]{3}\.exe$') -and $R.sha256 -cmatch '^[0-9a-f]{64}$') 'Uninstaller is not in the protected removal directory.'
    Assert-MraTree $root $R.uninstallTree
    Require-Mra ((Hash-Mra $R.path) -ceq $R.sha256) 'Uninstaller digest differs.'
}
function Get-MraNewReceipt($C){
    if($C.limited){
        $tree=@($C.manifest.files | Where-Object group -ceq 'app' | Select-Object relative,length,sha256)
    }else{
        $null=Get-MrVerifiedSuccessorInventory -Root $C.root -Manifest $C.manifest -Group app
        $tree=@(Get-MraTree $C.root $C.root);$names=@($C.manifest.files | Where-Object group -ceq 'app' | ForEach-Object relative)
        Require-Mra ($tree.Count -eq $names.Count -and @($tree | Where-Object {$_.relative -cnotin $names}).Count -eq 0) 'Unexpected files in application tree.'
    }
    $extra=@(Get-MraTree $C.uninstall $C.uninstall)
    $exe=@($extra | Where-Object {$_.relative -cmatch '^unins[0-9]{3}\.exe$'})
    Require-Mra ($exe.Count -eq 1) 'Expected exactly one native uninstaller.'
    $stem=[IO.Path]::GetFileNameWithoutExtension($exe[0].relative)
    Require-Mra (@($extra | Where-Object {$_.relative -ceq ($stem+'.dat')}).Count -eq 1 -and @($extra | Where-Object {$_.relative -cnotin @(($stem+'.exe'),($stem+'.dat'),($stem+'.msg'),'MoonRoad-Uninstall.exe','MoonRoadRemovalWorker.ps1')}).Count -eq 0) 'Unexpected uninstaller output.'
    $front=@($extra | Where-Object relative -ceq 'MoonRoad-Uninstall.exe')
    Require-Mra ($front.Count -eq 1) 'Expected branded removal frontend.'
    $pin=@($C.manifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq 'MoonRoad-Uninstall.exe'})
    Require-Mra ($pin.Count -eq 1 -and $pin[0].sha256 -ceq $front[0].sha256) 'Removal frontend digest differs.'
    $worker=@($extra | Where-Object relative -ceq 'MoonRoadRemovalWorker.ps1')
    $workerPin=@($C.manifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq 'MoonRoadRemovalWorker.ps1'})
    Require-Mra ($worker.Count -eq 1 -and $workerPin.Count -eq 1 -and $worker[0].sha256 -ceq $workerPin[0].sha256) 'Removal worker digest differs.'
    $placement=if($C.limited){'limited'}else{'protected'}
    return [ordered]@{id=$C.p.id;planHash=$C.h;placement=$placement;marker=($C.p.id+':'+$C.h);root=$C.root;tree=$tree;uninstallTree=$extra;frontendPath=(Join-Path $C.uninstall 'MoonRoad-Uninstall.exe');frontendHash=$front[0].sha256;path=(Join-Path $C.uninstall $exe[0].relative);sha256=$exe[0].sha256;bridgeHash=$C.p.bridgeHash;serviceHash=$C.p.service.newHash;sid=$C.p.service.sid}
}
function Assert-MraPublished($C,$R){
    Require-Mra ($R.root -ceq $C.root -and $R.serviceHash -ceq $C.p.service.newHash -and $R.sid -ceq $C.p.service.sid) 'Application receipt identity differs.'
    Require-Mra (($R.placement -ceq 'limited') -eq $C.limited -and $R.marker -ceq ($C.p.id+':'+$C.h)) 'Application placement receipt differs.'
    if(!$C.limited){Assert-MraTree $C.root $R.tree}
    Assert-MraSeparateUninstaller $R
}
function Invoke-MrAppPayloadOperation {
    [CmdletBinding()]param([string]$Operation,[string]$PlanJson,[string]$JournalDirectory)
    $c=Get-MraContext $PlanJson $JournalDirectory $Operation
    switch -CaseSensitive ($Operation){
      'backup' {
        Require-Mra (!(Test-Path -LiteralPath $c.before) -and !(Test-Path -LiteralPath $c.uninstall) -and !(Test-Path -LiteralPath $c.uninstallRejected)) 'Existing application transaction.'
        if($c.limited){Write-MraReceipt $c.before ([ordered]@{id=$c.p.id;planHash=$c.h;tree=@()});return $true}
        Require-Mra (!(Test-Path -LiteralPath $c.old) -and !(Test-Path -LiteralPath $c.rejected)) 'Existing application transaction.'
        $oldTree=@()
        if($c.p.mode -ceq 'update'){
            $prevId=[string]$c.p.previousAppId;Require-Mra ($prevId -cmatch '^[0-9a-f]{32}$') 'Missing previous installation receipt.'
            $prev=Join-Path $c.base ('app-committed-'+$prevId+'.json');Assert-MrProtectedObject $prev $false
            $r=Get-Content -LiteralPath $prev -Raw | ConvertFrom-Json
            Require-Mra ($r.id -ceq $prevId -and $r.root -ceq $c.root -and $r.bridgeHash -ceq $c.p.previousBridgeHash -and $r.serviceHash -ceq $c.p.service.legacyHash) 'Previous installation identity differs.'
            Assert-MraTree $c.root $r.tree; if($r.PSObject.Properties.Name -contains 'uninstallTree'){Assert-MraSeparateUninstaller $r};$oldTree=@($r.tree)
        }else{Require-Mra (!(Test-Path -LiteralPath $c.root)) 'Target already exists.'}
        Write-MraReceipt $c.before ([ordered]@{id=$c.p.id;planHash=$c.h;tree=$oldTree})
      }
      'publish' {
        $b=Read-MraReceipt $c.before $c.p.id $c.h
        if(!$c.limited){
            if($c.p.mode -ceq 'update'){Assert-MraTree $c.root $b.tree;[IO.Directory]::Move($c.root,$c.old)}
            New-MraAppRoot $c.root
        }
        New-MraAppRoot $c.uninstall
        $innerRoot=if($c.limited){$c.uninstall}else{$c.root}
        $limitedArg=''
        Assert-MrProtectedObject $c.inner $false
        $r=@($c.manifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq ([IO.Path]::GetFileName($c.inner))})
        Require-Mra ($r.Count -eq 1 -and (Hash-Mra $c.inner) -ceq $r[0].sha256) 'Inner installer digest differs.'
        $si=[Diagnostics.ProcessStartInfo]::new();$si.FileName=$c.inner;$si.UseShellExecute=$false;$si.WorkingDirectory=$PSScriptRoot
        $si.Arguments='/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /MRAPPSTAGE=1 /MRTRANSACTION='+$c.p.id+$limitedArg+' /MRAPPDEST="'+$innerRoot+'" /DIR="'+$innerRoot+'" /LOG="'+(Join-Path $PSScriptRoot 'inner-setup.log')+'"'
        $proc=[Diagnostics.Process]::Start($si);try{$proc.WaitForExit();Require-Mra ($proc.ExitCode -eq 0) ('Inner installer failed: '+$proc.ExitCode)}finally{$proc.Dispose()}
        $front=Join-Path $PSScriptRoot 'MoonRoad-Uninstall.exe';Assert-MrProtectedObject $front $false
        $pin=@($c.manifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq 'MoonRoad-Uninstall.exe'})
        Require-Mra ($pin.Count -eq 1 -and (Hash-Mra $front) -ceq $pin[0].sha256) 'Removal frontend digest differs.'
        $dest=Join-Path $c.uninstall 'MoonRoad-Uninstall.exe';[IO.File]::Copy($front,$dest,$false)
        $acl=[Security.AccessControl.FileSecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;BU)')
        [IO.File]::SetAccessControl($dest,$acl)
        Assert-MraAppObject $dest $false
        $workerName='MoonRoadRemovalWorker.ps1';$source=Join-Path $PSScriptRoot $workerName
        Assert-MrProtectedObject $source $false
        $pin=@($c.manifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq $workerName})
        Require-Mra ($pin.Count -eq 1 -and (Hash-Mra $source) -ceq $pin[0].sha256) 'Removal worker digest differs.'
        $dest=Join-Path $c.uninstall $workerName;[IO.File]::Copy($source,$dest,$false)
        [IO.File]::SetAccessControl($dest,$acl);Assert-MraAppObject $dest $false
        Write-MraReceipt $c.after (Get-MraNewReceipt $c)
      }
      'verify' {$r=Read-MraReceipt $c.after $c.p.id $c.h;Assert-MraPublished $c $r}
      'registration-receipt' {$r=Read-MraReceipt $c.after $c.p.id $c.h;Assert-MraPublished $c $r;return [pscustomobject]@{path=$r.path;sha256=$r.sha256}}
      'undo' {
        Require-Mra (@(Get-Process -Name MoonRoad-AppPayload,MoonRoad-RemovalPayload -ErrorAction SilentlyContinue).Count -eq 0) 'Inner installer is still running; recovery refused.'
        $b=Read-MraReceipt $c.before $c.p.id $c.h
        if(Test-Path -LiteralPath $c.uninstall){
            Require-Mra (!(Test-Path -LiteralPath $c.uninstallRejected)) 'Rejected uninstaller already exists.'
            $null=@(Get-MraTree $c.uninstall $c.uninstall);[IO.Directory]::Move($c.uninstall,$c.uninstallRejected)
        }
        if($c.limited){return $true}
        if($c.p.mode -ceq 'update' -and !(Test-Path -LiteralPath $c.old)){
            Assert-MraTree $c.root $b.tree
        }else{
            if(Test-Path -LiteralPath $c.root){
                # Preserve a partial inner install without executing its uninstaller.
                Require-Mra (!(Test-Path -LiteralPath $c.rejected)) 'Existing rejected application tree.'
                $null=@(Get-MraTree $c.root $c.root);[IO.Directory]::Move($c.root,$c.rejected)
            }
            if($c.p.mode -ceq 'update'){Assert-MraTree $c.old $b.tree;[IO.Directory]::Move($c.old,$c.root);Assert-MraTree $c.root $b.tree}
        }
      }
      'undo-backup' {if(Test-Path -LiteralPath $c.before){$null=Read-MraReceipt $c.before $c.p.id $c.h};if(!$c.limited){Require-Mra (!(Test-Path -LiteralPath $c.old)) 'Previous app remains after rollback.'}}
      'finish-rollback' {Require-Mra (!(Test-Path -LiteralPath $c.uninstall)) 'Uninstaller remains after rollback.';if(!$c.limited){Require-Mra (!(Test-Path -LiteralPath $c.old)) 'Previous app remains after rollback.'}}
      'finish-commit' {
        $r=Read-MraReceipt $c.after $c.p.id $c.h;Assert-MraPublished $c $r
        if(!(Test-Path -LiteralPath $c.current)){Write-MraReceipt $c.current $r}else{$null=Read-MraReceipt $c.current $c.p.id $c.h}
        if(!$c.limited -and $c.p.mode -ceq 'update'){
            try{Remove-MraCommittedPrevious $c}catch{Write-Warning ('MoonRoad previous protected app retained: '+$_.Exception.Message)}
        }
      }
    }
    return $true
}
Export-ModuleMember -Function Invoke-MrAppPayloadOperation
