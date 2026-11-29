# NovaLink WS-07.3 candidate. Embedded in Setup; not launched from {app}.
param([string]$Mode,[string]$Stage,[string]$ServiceHash,[string]$AppDir,[string]$Purge)
$ErrorActionPreference='Stop'
$env:PSModulePath=($PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules'))
$env:PATH=([Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows'))
$root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-Service'
$name='NovaLink.Service'
$exe=Join-Path $root 'NovaLink.Service.exe'
$core=Join-Path $root 'core'
$tmp=Join-Path $root 'temp'
$sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe'
$ba='S-1-5-32-544'; $sy='S-1-5-18'
$hashes=@{'NovaLink.Service.exe'=$ServiceHash;'xray.exe'='1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185';'wintun.dll'='e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'}
function Svc { Get-CimInstance Win32_Service -Filter "Name='NovaLink.Service'" }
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
    Entries $root @('NovaLink.Service.exe','core','temp'); Entries $core @('xray.exe','wintun.dll'); Entries $tmp @()
    AssertAcl $exe $false
    foreach($n in @('xray.exe','wintun.dll')){AssertAcl (Join-Path $core $n) $false}
}
function Protect([string]$path,[bool]$directory) {
    if($directory){$a=[Security.AccessControl.DirectorySecurity]::new();$s='O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'}
    else{$a=[Security.AccessControl.FileSecurity]::new();$s='O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)'}
    $a.SetSecurityDescriptorSddlForm($s,([Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access))
    Set-Acl -LiteralPath $path -AclObject $a
}
function NewProtectedDir([string]$path) {
    if(Test-Path -LiteralPath $path){throw 'Service directory already exists.'}
    $a=[Security.AccessControl.DirectorySecurity]::new()
    $a.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
    [IO.Directory]::CreateDirectory($path,$a)|Out-Null
    Protect $path $true
    AssertAcl $path $true
}
function AssertIdle {
    if(Get-Process -Name NovaLink -ErrorAction SilentlyContinue){throw 'Close NovaLink using the tray first.'}
    if(Get-Service -Name 'NovaLink.WS*' -ErrorAction SilentlyContinue | Where-Object {$_.Status -ne 'Stopped'}){throw 'Stop NovaLink test services first.'}
}
function AssertNetwork {
    if(Get-NetAdapter -IncludeHidden | Where-Object {$_.Name -ieq 'NovaLink-TUN' -and $_.Status -notin @('Not Present','Disconnected','Disabled')}){
      throw 'NovaLink TUN still active; cleanup not confirmed.'
    }
    $ad=@(Get-NetAdapter -IncludeHidden | Where-Object {$_.Name -ieq 'NovaLink-TUN'})
    foreach($a in $ad){
      if((Get-NetRoute -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue) -or (Get-NetIPAddress -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue) -or
         (Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue | Where-Object {$_.ServerAddresses.Count})){
         throw 'NovaLink network resources still present.'
      }
    }
}
function VerifyService($s,[string]$sid) {
    if(!$s){throw 'Service missing.'}
    if($s.StartName -notin @('LocalSystem','NT AUTHORITY\SYSTEM') -or $s.PathName -cne ('"'+$exe+'" '+$sid)){
      throw 'Unexpected service identity or account; refusing to modify it.'
    }
}
function StopOwned([string]$sid) {
    $s=Svc; VerifyService $s $sid
    if($s.State -ne 'Stopped'){Stop-Service -Name $name -ErrorAction Stop}
    $s=Svc; VerifyService $s $sid
    if($s.State -ne 'Stopped' -or $s.ExitCode -ne 0){throw 'Service stop or cleanup not confirmed.'}
    AssertNetwork
}
function WriteProtected([string]$path,[byte[]]$bytes) {
    if(Test-Path -LiteralPath $path){AssertAcl $path $false; Remove-Item -LiteralPath $path -Force}
    $f=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
    Protect $path $false
}
function ReadPayload([string]$n,[string]$file) {
    $bytes=[IO.File]::ReadAllBytes((Join-Path $Stage $file))
    $h=[Security.Cryptography.SHA256]::Create()
    try{$hex=[BitConverter]::ToString($h.ComputeHash($bytes)).Replace('-','')}finally{$h.Dispose()}
    if($hex -ine $hashes[$n]){throw 'Service payload hash mismatch.'}
    return ,$bytes
}
function DeleteRegistration {
    & $sc delete $name | Out-Null
    if($LASTEXITCODE -ne 0){throw 'Cannot delete service registration.'}
    for($i=0;$i -lt 20;$i++){if(!(Svc)){return};Start-Sleep -Milliseconds 500}
    throw 'Service remains registered.'
}
function RemoveLayout {
    Layout
    foreach($n in @('xray.exe','wintun.dll')){Remove-Item -LiteralPath (Join-Path $core $n) -Force}
    Remove-Item -LiteralPath $exe -Force
    foreach($d in @($tmp,$core,$root)){Remove-Item -LiteralPath $d}
}
function StartOwned([string]$sid) {
    Start-Service -Name $name
    $s=Svc; VerifyService $s $sid
    if($s.State -ne 'Running'){throw 'Service failed to start.'}
}
function PurgeUserData([string]$sid) {
    # Run the application as the interactive account, never as SYSTEM/admin.
    $app=Join-Path $AppDir 'NovaLink.exe'
    if(!(Test-Path -LiteralPath $app -PathType Leaf)){throw 'Application required for optional data cleanup.'}
    $task='NovaLink-RemoveData-'+[Guid]::NewGuid().ToString('N')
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
function RelaunchUserApp([string]$sid) {
    # The elevated setup must never launch a user-writable app as administrator.
    # Interactive-token scheduled task with LIMITED run level, removed after launch.
    $app=Join-Path $AppDir 'NovaLink.exe'
    AssertPlain $app $false
    $task='NovaLink-UpdateLaunch-'+[Guid]::NewGuid().ToString('N')
    $principal=New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Limited
    $action=New-ScheduledTaskAction -Execute $app -Argument '--updated' -WorkingDirectory $AppDir
    $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    try {
        Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Settings $settings | Out-Null
        Start-ScheduledTask -TaskName $task
        $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
        for($i=0;$i -lt 30;$i++){
            Start-Sleep -Milliseconds 500
            $running=@(Get-CimInstance Win32_Process -Filter "Name='NovaLink.exe' AND SessionId=$session" |
                Where-Object {$_.ExecutablePath -ieq $app} | Where-Object {
                    $owner=Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid
                    $owner.ReturnValue -eq 0 -and $owner.Sid -eq $sid
                })
            if($running.Count -eq 1){return}
        }
        throw 'Updated application did not start.'
    } finally {
        if(Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue){
            Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction Stop
        }
    }
}
try {
    if(![Environment]::Is64BitProcess){throw '64-bit installer required.'}
    AssertPlain (Split-Path -Parent $root) $true
    $sid=AccountSid
    AssertIdle
    $s=Svc
    $appFull=[IO.Path]::GetFullPath($AppDir).TrimEnd('\')
    if($appFull -ieq $root -or $appFull.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or $root.StartsWith($appFull+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Application and protected service paths must not overlap.'}
    $probePath=$appFull
    while($probePath){
        if(Test-Path -LiteralPath $probePath){AssertPlain $probePath $true}
        $next=Split-Path -Parent $probePath
        if(!$next -or $next -eq $probePath){break};$probePath=$next
    }
    if($s){VerifyService $s $sid;Layout}
    elseif(Test-Path -LiteralPath $root){throw 'Orphaned service directory; inspect before setup.'}
    if($Mode -eq 'relaunch'){
        VerifyService $s $sid
        if($s.State -ne 'Running'){throw 'Updated service not running.'}
        RelaunchUserApp $sid
        exit 0
    }
    if($Mode -eq 'remove'){
        if($s){StopOwned $sid}else{AssertNetwork}
        if($Purge -eq 'yes'){PurgeUserData $sid}
        if($s){DeleteRegistration;RemoveLayout}
        exit 0
    }
    if($Mode -ne 'install'){throw 'Unknown mode.'}
    $payload=@{
      'NovaLink.Service.exe'=(ReadPayload 'NovaLink.Service.exe' 'nl-service.exe')
      'xray.exe'=(ReadPayload 'xray.exe' 'nl-service-xray.exe')
      'wintun.dll'=(ReadPayload 'wintun.dll' 'nl-service-wintun.dll')
    }
    $paths=@{'NovaLink.Service.exe'=$exe;'xray.exe'=(Join-Path $core 'xray.exe');'wintun.dll'=(Join-Path $core 'wintun.dll')}
    $backup=@{}; $wasRunning=$false
    if($s){
        $wasRunning=$s.State -eq 'Running'
        StopOwned $sid
        foreach($n in $paths.Keys){$backup[$n]=[IO.File]::ReadAllBytes($paths[$n])}
    }else{
        AssertNetwork
        NewProtectedDir $root; NewProtectedDir $core; NewProtectedDir $tmp
    }
    try{
        foreach($n in $paths.Keys){
            WriteProtected $paths[$n] $payload[$n]
            if((Get-FileHash -LiteralPath $paths[$n] -Algorithm SHA256).Hash -ine $hashes[$n]){throw 'Installed payload hash mismatch.'}
        }
        Layout
        if(!$s){New-Service -Name $name -BinaryPathName ('"'+$exe+'" '+$sid) -DisplayName 'NovaLink Service' -StartupType Automatic | Out-Null}
        else{Set-Service -Name $name -StartupType Automatic}
        StartOwned $sid
    }catch{
        $original=$_
        if(Svc){StopOwned $sid}
        if($s){
            foreach($n in $paths.Keys){WriteProtected $paths[$n] $backup[$n]}
            Layout
            if($wasRunning){StartOwned $sid}
        }else{
            if(Svc){DeleteRegistration}
            # Only remove known files from a newly created, protected root.
            foreach($p in $paths.Values){if(Test-Path -LiteralPath $p){AssertAcl $p $false;Remove-Item -LiteralPath $p -Force}}
            foreach($d in @($tmp,$core,$root)){if(Test-Path -LiteralPath $d){AssertAcl $d $true;Remove-Item -LiteralPath $d}}
        }
        throw $original
    }
    exit 0
}catch{Write-Error $_ -ErrorAction Continue;exit 1}
