# MR-08 candidate uninstall worker. Embedded in the compiled uninstaller.
param([string]$AppDir,[string]$Uninstaller,[string]$ServiceHash,[string]$AppHash,[ValidateSet('yes','no','cleanup')][string]$Purge,[int]$BrokerPid=0,[long]$BrokerStart=0)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
try{[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)}catch{}
$env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
$pf=[Environment]::GetFolderPath('ProgramFiles')
$root=Join-Path $pf 'MoonRoad-System\Service';$name='MoonRoad.Service';$exe=Join-Path $root 'MoonRoad.Service.exe';$core=Join-Path $root 'core';$tmp=Join-Path $root 'temp'
$sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe';$ba='S-1-5-32-544';$sy='S-1-5-18'
$hashes=@{'MoonRoad.Service.exe'=$ServiceHash;'core\xray.exe'='1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185';'core\wintun.dll'='e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'}
function Require([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Svc { Get-CimInstance Win32_Service -Filter "Name='MoonRoad.Service'" }
function AccountSid {
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    if($session -eq 0){throw 'Interactive desktop session required.'}
    $shell=Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    $ids=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" |
      Where-Object {$_.ExecutablePath -ieq $shell} | ForEach-Object {
        $r=Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid
        if($r.ReturnValue -ne 0){throw 'Cannot identify interactive shell owner.'}; $r.Sid
      } | Sort-Object -Unique)
    if($ids.Count -ne 1 -or $ids[0] -notmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$'){throw 'Cannot identify one interactive account.'}
    return [string]$ids[0]
}
function AssertPlain([string]$path,[bool]$directory) {
    $i=Get-Item -LiteralPath $path -Force
    if(($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $i.PSIsContainer -ne $directory){throw 'Unexpected file type or reparse point.'}
}
function AssertAcl([string]$path,[bool]$directory) {
    AssertPlain $path $directory
    $a=Get-Acl -LiteralPath $path
    if($a.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin @($ba,$sy)){throw 'Unsafe service object owner.'}
    $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    if(!$rules.Count -or @($rules | Where-Object {$_.IdentityReference.Value -notin @($ba,$sy) -or $_.AccessControlType -ne 'Allow'}).Count){throw 'Unsafe service ACL.'}
}
function Entries([string]$path,[string[]]$expected) {
    $actual=@(Get-ChildItem -LiteralPath $path -Force | ForEach-Object {$_.Name})
    if($actual.Count -ne $expected.Count -or @($actual | Where-Object {$_ -cnotin $expected}).Count){throw 'Unexpected contents of service directory.'}
}
function Layout {
    AssertAcl $root $true; AssertAcl $core $true; AssertAcl $tmp $true
    Entries $root @('MoonRoad.Service.exe','core','temp'); Entries $core @('xray.exe','wintun.dll'); Entries $tmp @()
    AssertAcl $exe $false
    foreach($n in @('xray.exe','wintun.dll')){AssertAcl (Join-Path $core $n) $false}
}
function PurgeUserData([string]$sid) {
    # Run the application as the interactive account, never as SYSTEM/admin.
    $app=Join-Path $AppDir 'MoonRoad.exe'
    if(!(Test-Path -LiteralPath $app -PathType Leaf)){throw 'Application required for optional data cleanup.'}
    $task='MoonRoad-RemoveData-'+[Guid]::NewGuid().ToString('N')
    $principal=New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Limited
    $action=New-ScheduledTaskAction -Execute $app -Argument '--remove-user-data' -WorkingDirectory $AppDir
    $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    try{
        Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Settings $settings | Out-Null
        $before=(Get-ScheduledTaskInfo -TaskName $task).LastRunTime
        Start-ScheduledTask -TaskName $task
        for($i=0;$i -lt 80;$i++){
            Start-Sleep -Milliseconds 500
            $info=Get-ScheduledTaskInfo -TaskName $task
            $state=(Get-ScheduledTask -TaskName $task).State
            if($info.LastRunTime -ne $before -and $state -notin @('Running','Queued')){
                if($info.LastTaskResult -ne 0){throw 'User data cleanup failed.'};return
            }
        }
        throw 'User data cleanup timed out.'
    }finally{
        if(Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue){
            Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
        }
    }
}

# Run only a fixed, protected, per-task script, under the provisioned limited SID.
function Assert-MrRemovalTaskAcl([string]$Path,[bool]$Directory,[string]$Sid){
    AssertPlain $Path $Directory
    $acl=Get-Acl -LiteralPath $Path
    Require ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @($ba,$sy)) 'Unexpected removal task owner.'
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    Require ($rules.Count -gt 0) 'Missing removal task ACL.'
    foreach($r in $rules){
        $who=$r.IdentityReference.Value
        Require ($r.AccessControlType -eq 'Allow' -and $who -in @($ba,$sy,$Sid)) 'Unexpected removal task ACL.'
        if($who -ceq $Sid){Require (([int]$r.FileSystemRights -band (-bnot 0x1200a9)) -eq 0) 'Untrusted removal task write access.'}
    }
}
function Resolve-MrTaskSid([string]$UserId){
    Require (![string]::IsNullOrWhiteSpace($UserId)) 'Scheduled task principal is missing.'
    try{
        if($UserId -match '^S-1-'){return [Security.Principal.SecurityIdentifier]::new($UserId).Value}
        return [Security.Principal.NTAccount]::new($UserId).Translate([Security.Principal.SecurityIdentifier]).Value
    }catch{throw 'Scheduled task principal cannot be resolved to a SID.'}
}
function Assert-MrRemovalTaskIdentity($Task,[string]$Name,[string]$Sid,[string]$Execute,[string]$Arguments,[string]$Directory){
    Require ($null -ne $Task) 'Removal task is missing; preserve runtime.'
    Require ($Task.TaskName -ceq $Name -and $Task.TaskPath -ceq '\') 'Removal task name or path changed; preserve runtime.'
    Require (@($Task.Actions).Count -eq 1) 'Removal task action count changed; preserve runtime.'
    Require ($Task.Actions[0].Execute -ieq $Execute) 'Removal task executable changed; preserve runtime.'
    Require ([string]$Task.Actions[0].Arguments -ceq $Arguments) 'Removal task arguments changed; preserve runtime.'
    Require ($Task.Actions[0].WorkingDirectory -ieq $Directory) 'Removal task working directory changed; preserve runtime.'
    Require ((Resolve-MrTaskSid ([string]$Task.Principal.UserId)) -ceq $Sid) 'Removal task principal SID changed; preserve runtime.'
    Require ([string]$Task.Principal.LogonType -ceq 'Interactive') 'Removal task logon type changed; preserve runtime.'
    Require ([string]$Task.Principal.RunLevel -ceq 'Limited') 'Removal task run level changed; preserve runtime.'
    Require (@($Task.Triggers | Where-Object {$null -ne $_}).Count -eq 0) 'Removal task triggers changed; preserve runtime.'
}
function Invoke-MrRemovalUserTask([string]$Sid,[string]$Code,[ValidateSet('Links','Client')][string]$Kind,[int]$Seconds){
    Require ((AccountSid) -ceq $Sid -and $Sid -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Original removal user differs.'
    Require ($Seconds -in @(30,300) -and $Code.Length -le 24000) 'Invalid removal task request.'
    Assert-Chain $pf
    Ensure-MrSystemContainer (Join-Path $pf 'MoonRoad-System\Runtime')
    $id=[Guid]::NewGuid().ToString('N');$dir=Join-Path $pf ('MoonRoad-System\Runtime\removal-user-'+$id)
    $task='MoonRoad-RemovalUser-'+$id;$launcher=Join-Path $dir 'MoonRoad.RemovalUserLauncher.exe';$scriptFile=Join-Path $dir 'Run.ps1'
    $binary=[Convert]::FromBase64String('__MR_REMOVAL_HELPER_BASE64__');$expectedHash='__MR_REMOVAL_HELPER_SHA256__'
    Require ($expectedHash -cmatch '^[0-9a-f]{64}$' -and $binary.Length -gt 0) 'Missing compiled removal helper.'
    $security=[Security.AccessControl.DirectorySecurity]::new();$security.SetAccessRuleProtection($true,$false)
    $security.SetOwner([Security.Principal.SecurityIdentifier]::new($ba))
    $inherit=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
    foreach($who in @($ba,$sy,$Sid)){
        $rights=if($who -ceq $Sid){[Security.AccessControl.FileSystemRights]::ReadAndExecute}else{[Security.AccessControl.FileSystemRights]::FullControl}
        $rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($who),$rights,$inherit,[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
        $security.AddAccessRule($rule)
    }
    Require (!(Test-Path -LiteralPath $dir) -and @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskPath -ceq '\' -and $_.TaskName -ceq $task }).Count -eq 0) 'Unexpected removal task identity.'
    $created=$false;$registered=$false;$primaryFailure=$null
    try{
        [void][IO.Directory]::CreateDirectory($dir,$security);$created=$true
        Assert-MrRemovalTaskAcl $dir $true $Sid;Entries $dir @()
        [IO.File]::WriteAllBytes($launcher,$binary)
        [IO.File]::WriteAllText($scriptFile,$Code,[Text.UTF8Encoding]::new($true))
        foreach($file in @($launcher,$scriptFile)){
            $acl=Get-Acl -LiteralPath $file;$acl.SetOwner([Security.Principal.SecurityIdentifier]::new($ba));Set-Acl -LiteralPath $file -AclObject $acl
            Assert-MrRemovalTaskAcl $file $false $Sid
        }
        Require ((Get-FileHash -LiteralPath $launcher -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $expectedHash) 'Removal helper digest differs.'
        $principal=New-ScheduledTaskPrincipal -UserId $Sid -LogonType Interactive -RunLevel Limited
        $action=New-ScheduledTaskAction -Execute $launcher -Argument ($id+' '+$Sid) -WorkingDirectory $dir
        $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Seconds ($Seconds+30)) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskPath '\' -TaskName $task -Action $action -Principal $principal -Settings $settings | Out-Null;$registered=$true
        Assert-MrRemovalTaskIdentity (Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop) $task $Sid $launcher ($id+' '+$Sid) $dir
        $before=(Get-ScheduledTaskInfo -TaskPath '\' -TaskName $task -ErrorAction Stop).LastRunTime;Start-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop
        $clock=[Diagnostics.Stopwatch]::StartNew()
        while($clock.Elapsed.TotalSeconds -lt $Seconds){
            Start-Sleep -Milliseconds 500;$info=Get-ScheduledTaskInfo -TaskPath '\' -TaskName $task -ErrorAction Stop;$state=(Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop).State
            if($info.LastRunTime -ne $before -and $state -notin @('Running','Queued')){Write-Output ('Removal task result: '+$Kind+' (exit '+$info.LastTaskResult+')');Require ($info.LastTaskResult -eq 0) ('Removal task failed: '+$Kind+' (exit '+$info.LastTaskResult+')');return}
        }
        throw ('Removal task timed out: '+$Kind)
    }catch{
        $primaryFailure=$_;throw
    }finally{
        try{
            if($registered){
                $existing=Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop
                Assert-MrRemovalTaskIdentity $existing $task $Sid $launcher ($id+' '+$Sid) $dir
                if($existing.State -in @('Running','Queued')){Stop-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop}
                for($i=0;$i -lt 20 -and (Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop).State -in @('Running','Queued');$i++){Start-Sleep -Milliseconds 250}
                $existing=Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop
                Assert-MrRemovalTaskIdentity $existing $task $Sid $launcher ($id+' '+$Sid) $dir
                Require ($existing.State -notin @('Running','Queued')) 'Removal task did not stop; preserve runtime.'
                Unregister-ScheduledTask -TaskPath '\' -TaskName $task -Confirm:$false -ErrorAction Stop
            }
            if($created){
                # Enumerate the folder with terminating errors; absence must not mean access denied.
                Require (@(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskPath -ceq '\' -and $_.TaskName -ceq $task }).Count -eq 0) 'Removal task remains; preserve runtime.'
                Assert-MrRemovalTaskAcl $dir $true $Sid
                foreach($file in @($scriptFile,$launcher)){if(Test-Path -LiteralPath $file){Assert-MrRemovalTaskAcl $file $false $Sid;[IO.File]::Delete($file)}}
                Entries $dir @();[IO.Directory]::Delete($dir,$false)
            }
        }catch{
            if($null -eq $primaryFailure){throw}
            Write-Warning ('Secondary removal task cleanup error: '+$_.Exception.Message+'; primary error retained.')
        }
    }
}

function Remove-MrUserLinks([string]$sid) {
    if((AccountSid) -cne $sid){return}
    $code=@'
$ErrorActionPreference='Stop'
function Set-MrUserLinks([string]$AppRoot,[string]$Mode,[bool]$Desktop) {
    $i=[Security.Principal.WindowsIdentity]::GetCurrent()
    $a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or $i.IsSystem){throw 'Limited interactive user required.'}
    $target=Join-Path $AppRoot 'MoonRoad.exe'
    if($Mode -eq 'create' -and !(Test-Path -LiteralPath $target -PathType Leaf)){throw 'Missing committed application.'}
    $shell=New-Object -ComObject WScript.Shell
    try{
        $folders=@([Environment]::GetFolderPath('Programs'))
        if($Desktop -or $Mode -eq 'remove'){$folders+=@([Environment]::GetFolderPath('DesktopDirectory'))}
        foreach($folder in $folders){
            if([string]::IsNullOrWhiteSpace($folder) -or !(Test-Path -LiteralPath $folder -PathType Container)){continue}
            $link=Join-Path $folder 'MoonRoad.lnk'
            if(Test-Path -LiteralPath $link){
                $item=Get-Item -LiteralPath $link -Force
                if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
                $old=$shell.CreateShortcut($link)
                $owned=($old.TargetPath -ieq $target -and [string]::IsNullOrEmpty($old.Arguments) -and $old.Description -ceq 'MoonRoad client')
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($old)
                if(!$owned){continue}
                if($Mode -eq 'remove'){[IO.File]::Delete($link)}
                continue
            }
            if($Mode -ne 'create'){continue}
            $shortcut=$shell.CreateShortcut($link)
            try{$shortcut.TargetPath=$target;$shortcut.WorkingDirectory=$AppRoot;$shortcut.IconLocation=$target+',0';$shortcut.Description='MoonRoad client';$shortcut.Save()}finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut)}
        }
    }finally{[void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}
}
'@
    $code += "`nSet-MrUserLinks -AppRoot '"+$AppDir.Replace("'","''")+"' -Mode remove -Desktop `$true"
    Invoke-MrRemovalUserTask -Sid $sid -Code $code -Kind Links -Seconds 30
}

function Assert-Chain([string]$Path){
    $i=Get-Item -LiteralPath $Path -Force
    AssertPlain $i.FullName $true
    $p=[IO.Directory]::GetParent($i.FullName)
    while($null -ne $p){AssertPlain $p.FullName $true;$p=$p.Parent}
}
function Assert-MrRemovalAcl([string]$Path,[bool]$Directory){
    AssertPlain $Path $Directory
    $acl=Get-Acl -LiteralPath $Path
    Require ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @($ba,$sy)) 'Unexpected removal object owner.'
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    Require ($rules.Count -gt 0) 'Missing removal ACL.'
    foreach($r in $rules){$sid=$r.IdentityReference.Value;Require ($r.AccessControlType -eq 'Allow' -and $sid -in @($ba,$sy,'S-1-5-32-545')) 'Unexpected removal ACL.';if($sid -ceq 'S-1-5-32-545'){Require (([int]$r.FileSystemRights -band (-bnot 0x1200a9)) -eq 0) 'Untrusted removal write access.'}}
}
$script:limitedRemoval=$false;$script:removalReceipt=$null
function Assert-MrRemovalReceipt([switch]$Cleanup) {
    $pattern='^'+[regex]::Escape($pf)+'\\MoonRoad-System\\Uninstall\\([0-9a-f]{32})\\unins[0-9]{3}\.exe$'
    $m=[regex]::Match($Uninstaller,$pattern,[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    Require $m.Success 'Uninstaller is not in the protected removal directory.'
    $id=$m.Groups[1].Value.ToLowerInvariant()
    $receipt=Join-Path $base ('app-committed-'+$id+'.json');AssertAcl $receipt $false
    $r=Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json
    Require ($r.id -ceq $id -and $r.planHash -cmatch '^[0-9a-f]{64}$' -and $r.path -ieq $Uninstaller -and $r.serviceHash -ceq $ServiceHash -and $r.sid -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Removal receipt does not match installed product.'
    Require ((AccountSid) -ceq $r.sid -and [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ceq $r.sid) 'Removal user differs.'
    Require ($r.placement -cin @('protected','limited') -and $r.marker -ceq ($id+':'+$r.planHash)) 'Invalid placement receipt.'
    $script:limitedRemoval=($r.placement -ceq 'limited')
    if($script:limitedRemoval){
        Require ($AppDir -ieq $r.root -and $r.root -match '^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*MoonRoad$' -and [IO.Path]::GetFullPath([string]$r.root) -ieq $r.root -and [IO.Path]::GetPathRoot([string]$r.root) -ine [IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows'))) 'Invalid limited removal identity.'
    }else{Require ($r.root -ieq $AppDir) 'Protected application directory differs.'}
    $script:removalReceipt=$r
    $history=Join-Path $base ('history-'+$id);$journal=Join-Path $history 'journal';AssertAcl $history $true;AssertAcl $journal $true
    $events=@(Get-ChildItem -LiteralPath $journal -Force | Sort-Object Name);Require ($events.Count -gt 2) 'Missing commit evidence.'
    $previous='0'*64;$seq=0;$committed=$false;$last=''
    foreach($f in $events){
        $seq++;AssertAcl $f.FullName $false;Require ($f.Name -ceq ('{0:D6}.json' -f $seq) -and $f.Length -le 16384) 'Unexpected journal entry.'
        $e=Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
        Require ($e.version -eq 1 -and $e.seq -eq $seq -and $e.id -ceq $id -and $e.planHash -ceq $r.planHash -and $e.previous -ceq $previous) 'Removal journal identity differs.'
        Require ($e.event -cnotin @('rollback','rolled-back','undo-intent','undo-done')) 'Installation did not commit.'
        if($e.event -ceq 'commit'){$committed=$true}
        $last=$e.event;$previous=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    }
    Require ($committed -and $last -ceq 'finalized') 'Installation is not finalized.'
    $removalRoot=[IO.Path]::GetDirectoryName($Uninstaller);Assert-MrRemovalAcl $removalRoot $true
    $entries=@(Get-ChildItem -LiteralPath $removalRoot -Force);$known=@($r.uninstallTree | ForEach-Object relative)
    Require (@($entries | Where-Object {$_.Name -cnotin $known}).Count -eq 0 -and ($Cleanup -or $entries.Count -eq $known.Count)) 'Removal file set differs.'
    $stem=[IO.Path]::GetFileNameWithoutExtension($Uninstaller);$expected=@($r.uninstallTree)
    Require (@($known | Sort-Object -Unique).Count -eq $known.Count) 'Duplicate removal inventory.'
    Require (@($expected | Where-Object relative -ceq ($stem+'.exe')).Count -eq 1 -and @($expected | Where-Object relative -ceq ($stem+'.dat')).Count -eq 1) 'Missing native uninstall log or executable.'
    foreach($record in $expected){
        Require ($record.relative -cin @(($stem+'.exe'),($stem+'.dat'),($stem+'.msg'),'MoonRoad-Uninstall.exe','MoonRoadRemovalWorker.ps1') -and $record.sha256 -cmatch '^[0-9a-f]{64}$') 'Unexpected removal record.'
        $file=Join-Path $removalRoot $record.relative
        if($Cleanup -and !(Test-Path -LiteralPath $file)){continue}
        Assert-MrRemovalAcl $file $false
        Require ((Get-Item -LiteralPath $file).Length -eq [long]$record.length -and (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $record.sha256) 'Native removal payload differs.'
    }
    Require (@($expected | Where-Object relative -ceq 'MoonRoadRemovalWorker.ps1').Count -eq 1 -and @($expected | Where-Object relative -ceq 'MoonRoad-Uninstall.exe').Count -eq 1) 'Missing standalone removal components.'
    Require ($PSCommandPath -ieq (Join-Path $removalRoot 'MoonRoadRemovalWorker.ps1')) 'Use the protected MoonRoad removal broker.'
    if($Cleanup){return $r}
    Require ((Get-FileHash -LiteralPath $Uninstaller -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $r.sha256) 'Uninstaller digest differs from committed receipt.'
    if($script:limitedRemoval -or !(Test-Path -LiteralPath $AppDir)){return $r}
    Assert-MrRemovalAcl $AppDir $true
    # Verify existing known client files before native Inno deletion. A partial
    # native removal is retryable; unknown files are never recursively removed.
    foreach($record in $r.tree){
        Require ($record.relative -is [string] -and $record.relative -match '^[^\\/:*?"<>|]+(?:\\[^\\/:*?"<>|]+)*$' -and $record.sha256 -cmatch '^[0-9a-f]{64}$') 'Invalid app removal record.'
        foreach($part in $record.relative.Split('\')){Require ($part -notin @('.','..') -and !$part.EndsWith('.') -and !$part.EndsWith(' ')) 'Unsafe app removal path.'}
        $file=Join-Path $AppDir $record.relative;$parent=[IO.Directory]::GetParent($file)
        while($null -ne $parent -and $parent.FullName -ine $AppDir){if(Test-Path -LiteralPath $parent.FullName){Assert-MrRemovalAcl $parent.FullName $true};$parent=$parent.Parent}
        Require ($null -ne $parent) 'Removal record escapes application.'
        if(Test-Path -LiteralPath $file){Assert-MrRemovalAcl $file $false;Require ((Get-Item -LiteralPath $file).Length -eq [long]$record.length -and (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $record.sha256) 'A client file changed; preserve it and stop removal.'}
    }
    return $r
}
function Invoke-MrLimitedClientRemoval([string]$Sid,[ValidateSet('check','remove','finalize')][string]$Operation){
    Require ($script:limitedRemoval -and $script:removalReceipt.sid -ceq $Sid -and (AccountSid) -ceq $Sid) 'Original user must perform limited client removal.'
    $data=[ordered]@{sid=$Sid;root=$AppDir;marker=$script:removalReceipt.marker;tree=@($script:removalReceipt.tree);op=$Operation}
    $json=ConvertTo-Json -InputObject $data -Depth 8 -Compress
    $bytes=[Text.Encoding]::UTF8.GetBytes($json);$ms=[IO.MemoryStream]::new()
    try{$gz=[IO.Compression.GZipStream]::new($ms,[IO.Compression.CompressionMode]::Compress,$true);try{$gz.Write($bytes,0,$bytes.Length)}finally{$gz.Dispose()};$packed=[Convert]::ToBase64String($ms.ToArray())}finally{$ms.Dispose()}
    $code='$encoded='+[char]39+$packed+[char]39+"`n"
    $code+=@'
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$stage=10
try{
    $ms=[IO.MemoryStream]::new([Convert]::FromBase64String($encoded));$gz=[IO.Compression.GZipStream]::new($ms,[IO.Compression.CompressionMode]::Decompress);$sr=[IO.StreamReader]::new($gz,[Text.Encoding]::UTF8)
    try{$p=ConvertFrom-Json -InputObject ($sr.ReadToEnd())}finally{$sr.Dispose();$gz.Dispose();$ms.Dispose()}
    function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
    $stage=11
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Need (!$a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and !$i.IsSystem -and $i.User.Value -ceq $p.sid -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -ceq 'Desktop') 'Limited original user required.'
    Need ($p.op -cin @('check','remove','finalize') -and $p.marker -cmatch '^[0-9a-f]{32}:[0-9a-f]{64}$' -and $p.root -match '^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*MoonRoad$' -and [IO.Path]::GetFullPath([string]$p.root) -ieq $p.root) 'Invalid client removal request.'
    $stage=12
    $drive=[IO.Path]::GetPathRoot([string]$p.root);$di=[IO.DriveInfo]::new($drive)
    Need ($drive -ine [IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows')) -and $di.IsReady -and $di.DriveType -eq 'Fixed' -and $di.DriveFormat -eq 'NTFS') 'Client drive unavailable.'
    $stage=13
    Need (@(Get-Process -Name MoonRoad,NovaLink -ErrorAction SilentlyContinue).Count -eq 0) 'Close clients first.'
    function Plain([string]$path,[bool]$directory){$f=Get-Item -LiteralPath $path -Force;Need ($f.PSIsContainer -eq $directory -and !($f.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected removal object.'}
    function Chain([string]$path){$d=[IO.DirectoryInfo]::new($path);while($null -ne $d){Plain $d.FullName $true;$d=$d.Parent}}
    function Matches([string]$path,$record){Plain $path $false;Need ((Get-Item -LiteralPath $path).Length -eq [long]$record.length -and (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $record.sha256) 'Changed client file; preserve it.'}
    $stage=14
    $root=[string]$p.root;Chain ([IO.Path]::GetDirectoryName($root))
    if(!(Test-Path -LiteralPath $root)){exit 0}
    Chain $root
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase);$dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase);$pending=[Collections.Generic.List[object]]::new()
    $stage=15
    foreach($r in $p.tree){
        Need ($r.relative -is [string] -and $r.relative -match '^[^\\/:*?"<>|]+(?:\\[^\\/:*?"<>|]+)*$' -and $r.relative -ine '.moonroad-install.json' -and $r.sha256 -cmatch '^[0-9a-f]{64}$' -and $r.length -ge 0 -and $seen.Add($r.relative)) 'Invalid client inventory.'
        foreach($part in $r.relative.Split('\')){Need ($part -notin @('.','..') -and !$part.EndsWith('.') -and !$part.EndsWith(' ') -and $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') 'Unsafe client inventory.'}
        $file=Join-Path $root $r.relative;$d=[IO.Path]::GetDirectoryName($file)
        while($d -ine $root){Need ($d.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) 'Client path escapes root.';[void]$dirs.Add($d);$d=[IO.Path]::GetDirectoryName($d)}
        foreach($d in @([IO.Path]::GetDirectoryName($file))){if(Test-Path -LiteralPath $d){Chain $d}}
        if(Test-Path -LiteralPath $file){Chain ([IO.Path]::GetDirectoryName($file));Matches $file $r;$pending.Add([pscustomobject]@{path=$file;record=$r})}
    }
    Need ($seen.Contains('MoonRoad.exe') -and $seen.Contains('MoonRoad.Service.DesktopBridge.exe')) 'Missing client inventory.'
    $stage=16
    $marker=Join-Path $root '.moonroad-install.json'
    if(Test-Path -LiteralPath $marker){Plain $marker $false;Need ((Get-Item -LiteralPath $marker).Length -le 128 -and [IO.File]::ReadAllText($marker) -ceq $p.marker) 'Client ownership marker differs.'}else{Need ($pending.Count -eq 0) 'Client ownership marker missing.'}
    if($p.op -ceq 'check'){exit 0}
    $stage=17
    if($p.op -ceq 'finalize'){Need ($pending.Count -eq 0 -and !(Test-Path -LiteralPath $marker)) 'Limited client removal incomplete.';exit 0}
    $stage=18
    foreach($entry in $pending){Chain ([IO.Path]::GetDirectoryName($entry.path));Matches $entry.path $entry.record;[IO.File]::Delete($entry.path)}
    $stage=19
    foreach($d in @($dirs | Sort-Object Length -Descending)){if(Test-Path -LiteralPath $d){Chain $d;if(@(Get-ChildItem -LiteralPath $d -Force).Count -eq 0){[IO.Directory]::Delete($d,$false)}}}
    Chain $root
    if(Test-Path -LiteralPath $marker){Plain $marker $false;Need ([IO.File]::ReadAllText($marker) -ceq $p.marker) 'Client ownership marker changed.';[IO.File]::Delete($marker)}
    if(@(Get-ChildItem -LiteralPath $root -Force).Count -eq 0){[IO.Directory]::Delete($root,$false)}
    exit 0
}catch{exit $stage}
'@
    Invoke-MrRemovalUserTask -Sid $Sid -Code $code -Kind Client -Seconds 300
}
function Get-MrRegisteredRemovalCommand {
    if($script:removalReceipt.PSObject.Properties.Name -contains 'frontendPath'){
        $front=Join-Path ([IO.Path]::GetDirectoryName($Uninstaller)) 'MoonRoad-Uninstall.exe'
        Require ($script:removalReceipt.frontendPath -ieq $front -and $script:removalReceipt.frontendHash -cmatch '^[0-9a-f]{64}$') 'Invalid branded removal identity.'
        return ('"'+$front+'"')
    }
    return ('"'+$Uninstaller+'"')
}
function Assert-Registration {
    $k=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
    Require ($k.DisplayName -ceq 'MoonRoad' -and $k.DisplayVersion -ceq '1.0.1' -and $k.Publisher -ceq 'MoonRoad') 'Not the current MoonRoad registration.'
    Require ([IO.Path]::GetFullPath([string]$k.InstallLocation).TrimEnd('\') -ieq $AppDir) 'Registration directory differs.'
    Require ($k.UninstallString -ieq (Get-MrRegisteredRemovalCommand)) 'Not the registered uninstaller.'
    AssertPlain $Uninstaller $false
}
function Assert-Idle {
    Require (@(Get-Process -Name MoonRoad,NovaLink -ErrorAction SilentlyContinue).Count -eq 0) 'Exit both clients via tray first.'
    Require ($null -eq (Get-CimInstance Win32_Service -Filter "Name='NovaLink.Service'")) 'Legacy service is still registered; finish migration first.'
    Require (@(Get-Service -Name 'MoonRoad.WS*','NovaLink.WS*' -ErrorAction SilentlyContinue | Where-Object Status -ne 'Stopped').Count -eq 0) 'Developer test services remain active.'
}
function Assert-NetworkClear {
    $aliases=@('MoonRoad-TUN','NovaLink-TUN')
    $ad=@(Get-NetAdapter -IncludeHidden | Where-Object Name -in $aliases)
    $routes=@(Get-NetRoute -PolicyStore ActiveStore);$addresses=@(Get-NetIPAddress -PolicyStore ActiveStore);$dns=@(Get-DnsClientServerAddress)
    foreach($a in $ad){
        Require ($a.Status -in @('Not Present','Disconnected','Disabled')) 'Owned TUN is still active.'
        Require (@($routes | Where-Object InterfaceIndex -eq $a.ifIndex).Count -eq 0) 'Routes remain on owned TUN.'
        Require (@($addresses | Where-Object InterfaceIndex -eq $a.ifIndex).Count -eq 0) 'Addresses remain on owned TUN.'
        Require (@($dns | Where-Object {$_.InterfaceIndex -eq $a.ifIndex -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'DNS remains on owned TUN.'
    }
    Require (@($routes | Where-Object InterfaceAlias -in $aliases).Count -eq 0) 'Owned route alias remains.'
    Require (@($addresses | Where-Object InterfaceAlias -in $aliases).Count -eq 0) 'Owned address alias remains.'
    Require (@($dns | Where-Object {$_.InterfaceAlias -in $aliases -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'Owned DNS alias remains.'
}
function Assert-Layout([bool]$Complete){
    if(!(Test-Path -LiteralPath $root)){Require (!$Complete) 'Service directory missing.';return}
    AssertAcl $root $true
    foreach($i in @(Get-ChildItem -LiteralPath $root -Force)){
        Require ($i.Name -cin @('MoonRoad.Service.exe','core','temp')) 'Unexpected service root entry.'
    }
    foreach($d in @($core,$tmp)){
        if(Test-Path -LiteralPath $d){AssertAcl $d $true}else{Require (!$Complete) 'Service subdirectory missing.'}
    }
    if(Test-Path -LiteralPath $core){foreach($i in @(Get-ChildItem -LiteralPath $core -Force)){Require ($i.Name -cin @('xray.exe','wintun.dll')) 'Unexpected core entry.'}}
    if(Test-Path -LiteralPath $tmp){Entries $tmp @()}
    foreach($n in $hashes.Keys){
        $p=Join-Path $root $n
        if(Test-Path -LiteralPath $p){AssertAcl $p $false;Require ((Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $hashes[$n]) 'Service payload differs.'}
        else{Require (!$Complete) 'Service file missing.'}
    }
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
$script:steps = @('backup','payload','data','service','registration','verify')
$script:utf8 = [Text.UTF8Encoding]::new($false,$true)
function Assert-Mr([bool]$Condition,[string]$Message) { if(!$Condition){throw $Message} }
function Get-MrDigest([byte[]]$Bytes) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant() } finally { $sha.Dispose() }
}
function Assert-MrProtectedObject([string]$Path,[bool]$Directory) {
    try{
        $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        Assert-Mr ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected protected object.'
        $a=Get-Acl -LiteralPath $Path -ErrorAction Stop
        Assert-Mr ($a.AreAccessRulesProtected -and $a.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @('S-1-5-32-544','S-1-5-18')) 'Protected owner or DACL invalid.'
        $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
        Assert-Mr ($rules.Count -eq 2) 'Expected exactly two protected access rules.'
        foreach($sid in @('S-1-5-32-544','S-1-5-18')){
            $r=@($rules | Where-Object {$_.IdentityReference.Value -ceq $sid})
            Assert-Mr ($r.Count -eq 1) 'Protected access identity missing.'
            Assert-Mr ($r[0].AccessControlType -eq 'Allow' -and !$r[0].IsInherited -and $r[0].FileSystemRights -eq [Security.AccessControl.FileSystemRights]::FullControl -and $r[0].PropagationFlags -eq 'None') 'Unexpected protected access rights.'
            $inherit=if($Directory){[Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit}else{[Security.AccessControl.InheritanceFlags]::None}
            Assert-Mr ($r[0].InheritanceFlags -eq $inherit) 'Unexpected protected inheritance.'
        }
    }catch{throw ('Protected object validation failed ['+$Path+']: '+$_.Exception.Message)}
}
function Assert-MrDirectory([string]$Directory) {
    Assert-MrProtectedObject $Directory $true
    $p=[IO.Path]::GetFullPath($Directory)
    while($p){
        $i=Get-Item -LiteralPath $p -Force
        Assert-Mr ($i.PSIsContainer -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Journal path must be a plain directory.'
        $parent=[IO.Directory]::GetParent($p)
        if($null -eq $parent){break};$p=$parent.FullName
    }
}
function New-MrJournalState {
    return @{id='';planHash='';status='new';attempted=@();completed=@();pending='';undoPending='';undone=@();seq=0;lastHash=('0'*64)}
}
function Update-MrJournalState($S,$E) {
    Assert-Mr ($E.version -eq 1 -and $E.seq -eq ($S.seq+1) -and $E.previous -ceq $S.lastHash) 'Journal sequence or hash chain invalid.'
    Assert-Mr ($E.id -cmatch '^[0-9a-f]{32}$' -and $E.planHash -cmatch '^[0-9a-f]{64}$') 'Invalid journal identity.'
    if($S.seq -gt 0){Assert-Mr ($E.id -ceq $S.id -and $E.planHash -ceq $S.planHash) 'Journal identity changed.'}
    switch -CaseSensitive ($E.event) {
        'begin' {
            Assert-Mr ($S.status -eq 'new' -and $E.step -ceq '') 'Invalid begin.'
            $S.id=$E.id;$S.planHash=$E.planHash;$S.status='active'
        }
        'intent' {
            Assert-Mr ($S.status -eq 'active' -and $S.pending -eq '' -and $S.completed.Count -lt $script:steps.Count) 'Invalid participant intent.'
            Assert-Mr ($E.step -ceq $script:steps[$S.completed.Count]) 'Unexpected participant order.'
            $S.attempted+=@($E.step);$S.pending=$E.step
        }
        'done' {
            Assert-Mr ($S.status -eq 'active' -and $S.pending -ne '' -and $E.step -ceq $S.pending) 'Completion without matching intent.'
            $S.completed+=@($E.step);$S.pending=''
        }
        'commit' {
            Assert-Mr ($S.status -eq 'active' -and $E.step -ceq '' -and $S.pending -eq '' -and $S.completed.Count -eq $script:steps.Count) 'Commit refused: participants or verification incomplete.'
            $S.status='committed'
        }
        'rollback' {
            Assert-Mr ($S.status -eq 'active' -and $E.step -ceq '') 'Rollback is not allowed after commit.'
            $S.status='rolling-back'
        }
        'undo-intent' {
            Assert-Mr ($S.status -eq 'rolling-back' -and $S.undoPending -eq '' -and $S.undone.Count -lt $S.attempted.Count) 'Unexpected rollback intent.'
            Assert-Mr ($E.step -ceq $S.attempted[$S.attempted.Count-1-$S.undone.Count]) 'Rollback must follow reverse attempted order.'
            $S.undoPending=$E.step
        }
        'undo-done' {
            Assert-Mr ($S.status -eq 'rolling-back' -and $S.undoPending -ne '' -and $E.step -ceq $S.undoPending) 'Rollback completion without intent.'
            $S.undone+=@($E.step);$S.undoPending=''
        }
        'rolled-back' {
            Assert-Mr ($S.status -eq 'rolling-back' -and $E.step -ceq '' -and $S.undoPending -eq '' -and $S.undone.Count -eq $S.attempted.Count) 'Rollback incomplete.'
            $S.status='rolled-back'
        }
        'finalized' {
            Assert-Mr ($S.status -in @('committed','rolled-back') -and $E.step -ceq '') 'Finalization requires a terminal outcome.'
            $S.status='finalized-'+$S.status
        }
        default { throw 'Unknown journal event.' }
    }
    $S.seq=$E.seq
}
function Read-MrProtectedJournal([string]$Directory) {
    Assert-MrDirectory $Directory
    $s=New-MrJournalState
    $entries=@(Get-ChildItem -LiteralPath $Directory -Force | Sort-Object Name)
    foreach($item in $entries){
        Assert-MrProtectedObject $item.FullName $false
        Assert-Mr (!$item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $item.Name -cmatch '^\d{6}\.json$' -and $item.Length -gt 0 -and $item.Length -le 16384) 'Unexpected or interrupted journal entry; preserve for recovery.'
        Assert-Mr ($item.Name -ceq ('{0:D6}.json' -f ($s.seq+1))) 'Missing journal event.'
        $bytes=[IO.File]::ReadAllBytes($item.FullName)
        $e=ConvertFrom-Json -InputObject ($script:utf8.GetString($bytes))
        Assert-Mr (@($e.PSObject.Properties).Count -eq 7) 'Invalid event schema.'
        Update-MrJournalState $s $e
        $s.lastHash=Get-MrDigest $bytes
    }
    return $s
}
# Called after registration, service, client and the current broker are gone.
# The named operation mutex remains held, even after the journal lock closes.
# Unknown or unfinished evidence is kept rather than recursively deleted.
function Get-MrTerminalTree([string]$Path){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Assert-MrRemovalAcl $Path $i.PSIsContainer
    if($i.PSIsContainer){foreach($c in Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop){Get-MrTerminalTree $c.FullName}}
    [pscustomobject]@{path=$Path;directory=$i.PSIsContainer}
}
function Get-MrRootRetirementPlan([string]$Base,[string]$CurrentId){
    $system=Join-Path $pf 'MoonRoad-System';$u=Join-Path $system 'Uninstall';$rt=Join-Path $system 'Runtime'
    Assert-MrSystemContainerAcl $system;Assert-MrSystemContainerAcl $u
    Require ($null -eq (Svc) -and !(Test-Path -LiteralPath (Join-Path $system 'Service'))) 'Service still present.'
    Require (!(Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1')) 'Registration remains.'
    Require (!(Test-Path -LiteralPath (Join-Path $AppDir 'MoonRoad.exe'))) 'Client still present.'
    Require (!(Test-Path -LiteralPath $rt) -and @(Get-ChildItem -LiteralPath $u -Force -ErrorAction Stop).Count -eq 0) 'Runtime or predecessor uninstaller remains.'
    Require (@(Get-ChildItem -LiteralPath $system -Force -ErrorAction Stop | Where-Object {$_.Name -cnotin @('Installer','Uninstall')}).Count -eq 0) 'Unknown system root evidence.'
    Assert-MrProtectedObject $Base $true
    $entries=@(Get-ChildItem -LiteralPath $Base -Force -ErrorAction Stop)
    $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($h in $entries | Where-Object {$_.Name -cmatch '^history-[0-9a-f]{32}$'}){
        Assert-MrProtectedObject $h.FullName $true;Entries $h.FullName @('plan.json','journal')
        $id=$h.Name.Substring(8);$p=Join-Path $h.FullName 'plan.json';Assert-MrProtectedObject $p $false
        Require ((Get-Item -LiteralPath $p).Length -le 1048576) 'Historical plan too large.'
        $s=Read-MrProtectedJournal (Join-Path $h.FullName 'journal')
        $plan=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
        Require ($s.id -ceq $id -and $plan.id -ceq $id -and $s.status -cin @('finalized-committed','finalized-rolled-back') -and (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $s.planHash) 'Unverified terminal history.'
        [void]$ids.Add($id)
    }
    Require ($ids.Contains($CurrentId)) 'Current removal history missing.'
    foreach($e in $entries){
        if($e.Name -ceq 'transaction.lock'){Assert-MrProtectedObject $e.FullName $false;continue}
        if($e.Name -cmatch '^removal-cleanup-[0-9a-f]{32}\.log$'){Require (!$e.PSIsContainer) 'Unexpected cleanup log type.';continue}
        if($e.Name -cmatch '^(?:history|service-binding|service-history|retired-uninstaller)-([0-9a-f]{32})$'){Require ($e.PSIsContainer -and $ids.Contains($Matches[1])) 'Unbound terminal directory.';continue}
        if($e.Name -cmatch '^(?:app-(?:before|after|committed)|registration-(?:before|after|undo))-([0-9a-f]{32})\.json$' -or $e.Name -cmatch '^runtime-log-([0-9a-f]{32})\.log$' -or $e.Name -cmatch '^removal-([0-9a-f]{32})-[0-9a-f]{32}\.log$'){Require (!$e.PSIsContainer -and $ids.Contains($Matches[1])) 'Unbound terminal file.';continue}
        throw ('Unrecognized or deliberately preserved evidence: '+$e.Name)
    }
    # First enumerate and validate everything without modifying it.
    return @(Get-MrTerminalTree $Base)
}
function Remove-MrTerminalRoot($Plan,[string]$Base){
    foreach($entry in $Plan){
        $path=[string]$entry.path
        Require ($path -ieq $Base -or $path.StartsWith($Base+'\',[StringComparison]::OrdinalIgnoreCase)) 'Retirement path escapes coordinator.'
        Assert-MrRemovalAcl $path ([bool]$entry.directory)
        if($entry.directory){[IO.Directory]::Delete($path,$false)}else{[IO.File]::Delete($path)}
    }
    $system=Join-Path $pf 'MoonRoad-System';$u=Join-Path $system 'Uninstall'
    Assert-MrSystemContainerAcl $u;[IO.Directory]::Delete($u,$false)
    Assert-MrSystemContainerAcl $system;[IO.Directory]::Delete($system,$false)
}
$lock=$null;$cleanupLog=$null;$operation=$null
try{
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Elevated Windows PowerShell 5.1 x64 required.'
    $operation=Enter-MrSystemOperation
    Assert-MrNativeProgramFiles $pf
    Assert-MrSystemContainerAcl (Join-Path $pf 'MoonRoad-System')
    Assert-MrSystemContainerAcl (Join-Path $pf 'MoonRoad-System\Uninstall')
    if(Test-Path -LiteralPath (Join-Path $pf 'MoonRoad-System\Runtime')){Assert-MrSystemContainerAcl (Join-Path $pf 'MoonRoad-System\Runtime')}
    Require ($ServiceHash -cmatch '^[0-9a-f]{64}$' -and $AppHash -cmatch '^[0-9a-f]{64}$') 'Invalid embedded hashes.'
    $AppDir=[IO.Path]::GetFullPath($AppDir).TrimEnd('\');Require ($AppDir -match '^[A-Za-z]:\\.+' -and $AppDir.Length -gt 3) 'Invalid app directory.'
    Require (!($AppDir+'\').StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -and !($root+'\').StartsWith($AppDir+'\',[StringComparison]::OrdinalIgnoreCase)) 'App and service paths overlap.'
    if(Test-Path -LiteralPath $AppDir){Assert-Chain $AppDir}else{Assert-Chain ([IO.Path]::GetDirectoryName($AppDir))};Assert-Chain $pf
    # The migration coordinator must exist and all transactions must be finalized.
    $base=Join-Path $pf 'MoonRoad-System\Installer';AssertAcl $base $true
    $lockPath=Join-Path $base 'transaction.lock';AssertAcl $lockPath $false
    $lock=[IO.File]::Open($lockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    Require (!(Test-Path -LiteralPath (Join-Path $base 'active'))) 'Pending install transaction; recover before uninstall.'
    foreach($pending in @('MoonRoad-InstallService','MoonRoad-MigrationTrial','MoonRoad-ServiceCoordinator\active','MoonRoad-System\Runtime\install-service','MoonRoad-System\Runtime\migration-trial')){Require (!(Test-Path -LiteralPath (Join-Path $pf $pending))) 'Pending service transaction.'}
    if($Purge -ceq 'cleanup'){
        $cleanupLog=Join-Path $base ('removal-cleanup-'+[Guid]::NewGuid().ToString('N')+'.log')
        Start-Transcript -LiteralPath $cleanupLog -ErrorAction Stop | Out-Null
        Require ($BrokerPid -gt 0 -and $BrokerStart -gt 0) 'Invalid broker identity.'
        # The cleanup invocation is already outside the broker process. Its
        # caller must exit before the executable can be deleted.
        $broker=Get-Process -Id $BrokerPid -ErrorAction SilentlyContinue
        if($null -ne $broker -and $broker.StartTime.ToUniversalTime().Ticks -eq $BrokerStart){
            Require ($broker.Path -ieq (Join-Path ([IO.Path]::GetDirectoryName($Uninstaller)) 'MoonRoad-Uninstall.exe')) 'Cleanup broker identity differs.'
            Require ($broker.WaitForExit(30000)) 'Removal broker still running.'
        }
        $binding=Assert-MrRemovalReceipt -Cleanup
        Require ($null -eq (Svc) -and !(Test-Path -LiteralPath (Join-Path $AppDir 'MoonRoad.exe'))) 'Removal is incomplete.'
        Require (!(Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1')) 'Removal registration remains.'
        $dir=[IO.Path]::GetDirectoryName($Uninstaller)
        foreach($record in @($binding.uninstallTree | Sort-Object @{Expression={if($_.relative -ceq 'MoonRoadRemovalWorker.ps1'){1}else{0}}})){
            $file=Join-Path $dir $record.relative
            if(Test-Path -LiteralPath $file){Assert-MrRemovalAcl $file $false;Require ((Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $record.sha256) 'Removal artifact changed.';[IO.File]::Delete($file)}
        }
        Entries $dir @();[IO.Directory]::Delete($dir,$false)
        $runtime=Join-Path $pf 'MoonRoad-System\Runtime'
        if(Test-Path -LiteralPath $runtime){Assert-MrSystemContainerAcl $runtime;if(@(Get-ChildItem -LiteralPath $runtime -Force -ErrorAction Stop).Count -eq 0){[IO.Directory]::Delete($runtime,$false)}}
        # No recursive deletion of unknown archives. The legacy transition
        # intentionally preserves its old receipts under Installer\LegacyEvidence.
        try{
            Stop-Transcript | Out-Null;$cleanupLog=$null
            $lock.Dispose();$lock=$null
            $retirement=@(Get-MrRootRetirementPlan $base ([string]$binding.id))
            Remove-MrTerminalRoot $retirement $base
            Write-Output 'PASS: MOONROAD UNIFIED SYSTEM ROOT REMOVED'
        }catch{Write-Warning ('MoonRoad: terminal evidence retained or cleanup incomplete: '+$_.Exception.Message)}
        Write-Output 'PASS: MOONROAD REMOVAL ARTIFACTS CLEANED';exit 0
    }
    $binding=Assert-MrRemovalReceipt;$receiptSid=[string]$binding.sid
    if($script:limitedRemoval){$AppDir=[string]$binding.root}
    Assert-Registration;Assert-Idle;Assert-NetworkClear
    if($script:limitedRemoval){Invoke-MrLimitedClientRemoval $receiptSid 'check'}
    $s=Svc;Assert-Layout ($null -ne $s)
    if($null -ne $s){
        Require ($s.StartName -in @('LocalSystem','NT AUTHORITY\SYSTEM')) 'Unexpected service account.'
        $match=[regex]::Match($s.PathName,('^"'+[regex]::Escape($exe)+'" (S-1-(?:5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+))$'))
        Require $match.Success 'Unexpected service path or SID.'
        $sid=$match.Groups[1].Value
        Require ($sid -ceq $receiptSid) 'Service SID differs from committed removal receipt.'
        if($Purge -ceq 'yes'){
            Require ((AccountSid) -ceq $sid) 'Settings can only be removed by the provisioned interactive user.'
            if(!$script:limitedRemoval){$app=Join-Path $AppDir 'MoonRoad.exe';AssertPlain $app $false;Require ((Get-FileHash -LiteralPath $app -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $AppHash) 'Application payload differs.'}
        }
        if($s.State -ne 'Stopped'){Stop-Service -Name $name -ErrorAction Stop}
        $after=Svc;Require ($null -ne $after -and $after.PathName -ceq $s.PathName -and $after.State -eq 'Stopped' -and $after.ExitCode -eq 0) 'Service stop not confirmed.'
        Assert-Idle;Assert-NetworkClear;Assert-Layout $true
        # Run user opt-in cleanup BEFORE deleting the service identity. Never elevate the app.
        if($Purge -ceq 'yes'){PurgeUserData $sid}
        try{Remove-MrUserLinks $sid}catch{Write-Warning 'MoonRoad shortcut cleanup was not completed.'}
        Assert-Registration;Assert-Idle;Assert-NetworkClear
        & $sc delete $name | Out-Null
        Require ($LASTEXITCODE -eq 0) 'Cannot remove service registration.'
        for($i=0;$i -lt 20 -and $null -ne (Svc);$i++){Start-Sleep -Milliseconds 500}
        Require ($null -eq (Svc)) 'Service remains registered.'
    }else{
        # Do not infer the original SID when no service exists. Retry without purge.
        Require ($Purge -ceq 'no') 'Service absent; original user cannot be verified. Retry without deleting settings.'
    }
    # Retry permits a subset of the pinned protected layout after SCM deletion.
    Assert-Layout $false
    foreach($n in $hashes.Keys){$p=Join-Path $root $n;if(Test-Path -LiteralPath $p){AssertAcl $p $false;Remove-Item -LiteralPath $p -Force}}
    foreach($d in @($tmp,$core,$root)){if(Test-Path -LiteralPath $d){AssertAcl $d $true;Entries $d @();[IO.Directory]::Delete($d,$false)}}
    if($script:limitedRemoval){
        Invoke-MrLimitedClientRemoval $receiptSid 'remove'
        Invoke-MrLimitedClientRemoval $receiptSid 'finalize'
    }elseif(Test-Path -LiteralPath $AppDir){
        # Protected placement: delete only files from the committed inventory.
        # Paths and hashes were verified above; recheck every file before removal.
        $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach($record in $binding.tree){
            $file=Join-Path $AppDir $record.relative;$d=[IO.Path]::GetDirectoryName($file)
            while($d -ine $AppDir){Require ($d.StartsWith($AppDir+'\',[StringComparison]::OrdinalIgnoreCase)) 'Client path escapes root.';[void]$dirs.Add($d);$d=[IO.Path]::GetDirectoryName($d)}
            if(Test-Path -LiteralPath $file){Assert-Chain ([IO.Path]::GetDirectoryName($file));Assert-MrRemovalAcl $file $false;Require ((Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ieq $record.sha256) 'Client file changed.';[IO.File]::Delete($file)}
        }
        foreach($d in @($dirs | Sort-Object Length -Descending)+@($AppDir)){if(Test-Path -LiteralPath $d){Assert-MrRemovalAcl $d $true;if(@(Get-ChildItem -LiteralPath $d -Force).Count -eq 0){[IO.Directory]::Delete($d,$false)}}}
    }
    Require ($null -eq (Svc) -and !(Test-Path -LiteralPath (Join-Path $AppDir 'MoonRoad.exe'))) 'Removal incomplete.'
    # Registration is the final commit, after service and client removal.
    Assert-Registration;Assert-Idle;Assert-NetworkClear
    $regPath='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
    Require ((Get-Item -LiteralPath $regPath).SubKeyCount -eq 0) 'Unexpected registration subkeys.'
    Remove-Item -LiteralPath $regPath -ErrorAction Stop
    Require (!(Test-Path -LiteralPath $regPath)) 'Registration removal failed.'
    Write-Output 'PASS: MOONROAD SERVICE AND APPLICATION REMOVED';exit 0
}catch{Write-Error ("{0}: {1}" -f $_.ScriptStackTrace,$_.Exception.Message) -ErrorAction Continue;exit 1}finally{if($null -ne $lock){$lock.Dispose()};if($null -ne $cleanupLog){try{Stop-Transcript | Out-Null}catch{}};if($null -ne $operation){$operation.ReleaseMutex();$operation.Dispose()}}
