# MR-06C5: reversible, developer-only automated service trial. Windows PowerShell 5.1 x64.
[CmdletBinding()]
param(
 [ValidateSet('SelfTest','Preflight','AutoTrial','Recover','ClientAudit','LegacyClientAudit')][string]$Mode='Preflight',
 [string]$Bundle,
 [string]$ServiceHash,
 [string]$BridgeHash,
 [string]$PipeId
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$script:phase='initialization'
$oldName='NovaLink.Service'; $newName='MoonRoad.Service'
$legacyId='{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
$adminSid='S-1-5-32-544'; $systemSid='S-1-5-18'
$hashes=@{'xray.exe'='1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185';'wintun.dll'='e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'}
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Is-Admin {
    $p=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Get-ServiceRow([string]$Name){Get-CimInstance Win32_Service -Filter "Name='$Name'" -ErrorAction Stop}
function Assert-Plain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Require ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected file type or reparse point.'
}
function Assert-Protected([string]$Path,[bool]$Directory){
    Assert-Plain $Path $Directory
    $a=Get-Acl -LiteralPath $Path
    Require ($a.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @($adminSid,$systemSid)) 'Unsafe service object owner.'
    $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    Require ($rules.Count -gt 0) 'Missing service ACL.'
    foreach($r in $rules){Require ($r.IdentityReference.Value -in @($adminSid,$systemSid) -and $r.AccessControlType -eq 'Allow') 'Unexpected service ACL entry.'}
}
function Assert-Entries([string]$Path,[string[]]$Expected){
    $actual=@(Get-ChildItem -LiteralPath $Path -Force | ForEach-Object Name)
    Require ($actual.Count -eq $Expected.Count -and @($actual | Where-Object {$_ -cnotin $Expected}).Count -eq 0) 'Unexpected service directory contents.'
}
function Get-LegacyInstall {
    $key="HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$legacyId"
    $entry=Get-ItemProperty -LiteralPath $key
    Require ($entry.DisplayName -ceq 'NovaLink' -and $entry.DisplayVersion -eq '0.9.9') 'Expected installed NovaLink 0.9.9.'
    $path=[IO.Path]::GetFullPath([string]$entry.InstallLocation).TrimEnd('\')
    Require ([IO.Path]::IsPathRooted($path) -and $path -match '^[A-Za-z]:\\.+') 'Unexpected installation path.'
    Assert-Plain $path $true
    return $path
}
function Assert-ClientsClosed {
    Require (@(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue).Count -eq 0) 'Close NovaLink and MoonRoad using the tray first.'
}
function Check-Registration($Row,[string]$Exe,[string]$Sid){
    Require ($null -ne $Row) 'Legacy service missing.'
    Require ($Sid -match '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Unsupported service owner SID.'
    Require ($Row.StartName -in @('LocalSystem','NT AUTHORITY\SYSTEM')) 'Unexpected service account.'
    Require ($Row.PathName -ceq ('"'+$Exe+'" '+$Sid)) 'Unexpected service ImagePath or provisioned SID.'
    Require ($Row.StartMode -eq 'Auto' -and $Row.State -eq 'Running' -and $Row.ProcessId -gt 0 -and $Row.ExitCode -eq 0) 'Legacy service is not in the expected healthy auto-start state.'
}
function Invoke-Status([string]$Bridge,[string]$Command){
    # The production bridge authenticates the pipe server against the SCM PID.
    # Never run binaries from the application directory with elevated rights.
    Require (!(Is-Admin)) 'ClientAudit must run without elevation.'
    Require ($Command -in @('STATUS 1','OWNER 1','READY 1')) 'Only read-only requests permitted.'
    $psi=[Diagnostics.ProcessStartInfo]::new(); $psi.FileName=$Bridge
    $psi.WorkingDirectory=Split-Path -Parent $Bridge
    $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
    $psi.RedirectStandardInput=$true; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $p=[Diagnostics.Process]::new();$p.StartInfo=$psi
    try{
        Require ($p.Start()) 'Cannot start desktop bridge.'
        $out=$p.StandardOutput.ReadToEndAsync();$err=$p.StandardError.ReadToEndAsync()
        $p.StandardInput.Write($Command+"`n");$p.StandardInput.Close()
        if(!$p.WaitForExit(90000)){try{$p.Kill()}catch{};throw 'IPC probe timed out.'}
        Require ($p.ExitCode -eq 0) ('IPC request failed: '+$Command)
        $reply=$out.GetAwaiter().GetResult().TrimEnd("`r","`n")
        [void]$err.GetAwaiter().GetResult()
        return $reply
    }finally{$p.Dispose()}
}
function Check-IdleReply([string]$Status,[string]$Owner,[string]$Ready){
    Require ($Status -cin @('OK STATUS 1 DISCONNECTED','OK STATUS 1 DISCONNECTED CHANGED')) 'Service does not confirm DISCONNECTED.'
    Require ($Owner -ceq 'OK OWNER 1 FREE') 'Service has a current owner or reservation.'
    Require ($Ready -ceq 'OK READY 1') 'Service network preflight failed.'
}
function Assert-NetworkClear {
    $aliases=@('NovaLink-TUN','MoonRoad-TUN')
    $ad=@(Get-NetAdapter -IncludeHidden | Where-Object {$_.Name -in $aliases})
    $routes=@(Get-NetRoute -PolicyStore ActiveStore);$addresses=@(Get-NetIPAddress -PolicyStore ActiveStore);$dns=@(Get-DnsClientServerAddress)
    foreach($a in $ad){
        Require ($a.Status -in @('Not Present','Disconnected','Disabled')) 'Owned TUN is still active.'
        Require (@($routes | Where-Object InterfaceIndex -eq $a.ifIndex).Count -eq 0) 'Routes remain on owned TUN.'
        Require (@($addresses | Where-Object InterfaceIndex -eq $a.ifIndex).Count -eq 0) 'Addresses remain on owned TUN.'
        Require (@($dns | Where-Object {$_.InterfaceIndex -eq $a.ifIndex -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'DNS remains on owned TUN.'
    }
    # A missing adapter does not prove that every possible historical resource is absent.
    # Also inspect rows explicitly labelled with either known alias.
    Require (@($routes | Where-Object {$_.InterfaceAlias -in $aliases}).Count -eq 0) 'Owned route alias remains.'
    Require (@($addresses | Where-Object {$_.InterfaceAlias -in $aliases}).Count -eq 0) 'Owned address alias remains.'
    Require (@($dns | Where-Object {$_.InterfaceAlias -in $aliases -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'Owned DNS alias remains.'
}
function Client-Audit {
    Require (!(Is-Admin)) 'Run ClientAudit from a normal terminal.'
    Assert-ClientsClosed
    $app=Get-LegacyInstall;$bridge=Join-Path $app 'NovaLink.Service.DesktopBridge.exe'
    Assert-Plain $bridge $false
    $script:phase='legacy IPC'
    $s=Invoke-Status $bridge 'STATUS 1';$o=Invoke-Status $bridge 'OWNER 1';$r=Invoke-Status $bridge 'READY 1'
    Check-IdleReply $s $o $r
    Write-Output "PASS: $s";Write-Output "PASS: $o";Write-Output "PASS: $r"
    Write-Output 'PASS: MR-06B1 CLIENT AUDIT (read-only requests)'
}
function Service-Audit {
    Require (Is-Admin) 'Run ServiceAudit in an administrator PowerShell.'
    Assert-ClientsClosed
    $script:phase='registration and owner'
    $app=Get-LegacyInstall
    $pf=[Environment]::GetFolderPath('ProgramFiles');Assert-Plain $pf $true
    $root=Join-Path $pf 'NovaLink-Service';$newRoot=Join-Path $pf 'MoonRoad-Service'
    $exe=Join-Path $root 'NovaLink.Service.exe';$core=Join-Path $root 'core';$temp=Join-Path $root 'temp'
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    Require ($session -gt 0) 'Interactive session required.'
    $shell=Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    $ids=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Where-Object {$_.ExecutablePath -ieq $shell} | ForEach-Object { $r=Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid;Require ($r.ReturnValue -eq 0) 'Cannot identify shell owner.';$r.Sid } | Sort-Object -Unique)
    Require ($ids.Count -eq 1) 'Cannot identify one interactive account.'
    $old=Get-ServiceRow $oldName;Check-Registration $old $exe $ids[0]
    Require ($null -eq (Get-ServiceRow $newName)) 'MoonRoad service already exists.'
    Require (!(Test-Path -LiteralPath $newRoot)) 'MoonRoad service directory already exists.'
    Require (@(Get-CimInstance Win32_Service | Where-Object {$_.Name -like 'NovaLink.WS*' -or $_.Name -like 'MoonRoad.WS*'} | Where-Object State -ne 'Stopped').Count -eq 0) 'A test service is still active.'
    Write-Output 'PASS: legacy service identity, interactive SID, account and startup mode'
    $script:phase='protected service files'
    foreach($dir in @($root,$core,$temp)){Assert-Protected $dir $true}
    Assert-Entries $root @('NovaLink.Service.exe','core','temp');Assert-Entries $core @('xray.exe','wintun.dll');Assert-Entries $temp @()
    Assert-Protected $exe $false
    foreach($n in $hashes.Keys){$p=Join-Path $core $n;Assert-Protected $p $false;Require ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $hashes[$n]) 'Legacy core hash mismatch.'}
    Write-Output 'PASS: legacy protected layout and core hashes'
    $script:phase='owned processes'
    foreach($p in @(Get-CimInstance Win32_Process -Filter "Name='xray.exe'")){
        Require (![string]::IsNullOrWhiteSpace($p.ExecutablePath)) 'Cannot determine an Xray process path.'
        foreach($prefix in @($root,$app,$newRoot)){Require (!$p.ExecutablePath.StartsWith($prefix+'\',[StringComparison]::OrdinalIgnoreCase)) 'An owned Xray process still exists.'}
    }
    Write-Output 'PASS: no owned Xray process'
    $script:phase='network snapshot'
    Assert-NetworkClear
    Write-Output 'PASS: no visible owned TUN resources'
    Assert-ClientsClosed
    $after=Get-ServiceRow $oldName;Check-Registration $after $exe $ids[0]
    Require ($after.ProcessId -eq $old.ProcessId) 'Legacy service changed during audit.'
    Write-Output 'PASS: MR-06B1 SERVICE AUDIT (read-only snapshot)'
}
# Fixed system paths; no elevated execution of a binary in the build bundle.
function Init-Paths {
    $script:pf=[Environment]::GetFolderPath('ProgramFiles')
    $script:oldRoot=Join-Path $pf 'NovaLink-Service'; $script:newRoot=Join-Path $pf 'MoonRoad-Service'
    $script:oldExe=Join-Path $oldRoot 'NovaLink.Service.exe'; $script:newExe=Join-Path $newRoot 'MoonRoad.Service.exe'
    $script:journalRoot=Join-Path $pf 'MoonRoad-MigrationTrial'; $script:journal=Join-Path $journalRoot 'trial.json'
    $script:sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe'
}
function Hash-Bytes([byte[]]$Bytes){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}
function Read-Verified([string]$Path,[string]$Hash){
    Assert-Plain $Path $false
    $bytes=[IO.File]::ReadAllBytes($Path)
    Require ((Hash-Bytes $bytes) -ieq $Hash) 'Payload hash mismatch.'
    return ,$bytes
}
function New-PrivateDir([string]$Path){
    Require (!(Test-Path -LiteralPath $Path)) 'Target directory exists.'
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
    [void][IO.Directory]::CreateDirectory($Path,$acl)
    Assert-Protected $Path $true
}
function Write-Private([string]$Path,[byte[]]$Bytes){
    $f=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$f.Write($Bytes,0,$Bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
    # The protected parent grants only SYSTEM and Administrators. Set owner explicitly.
    $acl=[Security.AccessControl.FileSecurity]::new()
    $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)',([Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access))
    Set-Acl -LiteralPath $Path -AclObject $acl
    Assert-Protected $Path $false
}
function Assert-Identity($Row,[string]$Exe,[string]$Sid,[string]$StartMode){
    Require ($null -ne $Row) 'Expected service missing.'
    Require ($Sid -match '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Invalid owner SID.'
    Require ($Row.PathName -ceq ('"'+$Exe+'" '+$Sid) -and $Row.StartName -in @('LocalSystem','NT AUTHORITY\SYSTEM') -and $Row.StartMode -eq $StartMode) 'Service identity or startup mode differs.'
}
function Get-OldSid {
    $row=Get-ServiceRow $oldName
    Require ($null -ne $row) 'Legacy service missing.'
    $prefix='"'+$oldExe+'" '
    Require ($row.PathName.StartsWith($prefix,[StringComparison]::Ordinal)) 'Legacy ImagePath differs.'
    $sid=$row.PathName.Substring($prefix.Length)
    Assert-Identity $row $oldExe $sid 'Auto'
    return $sid
}
function Invoke-Sc([string[]]$ScArgs){
    & $sc @ScArgs | Out-Host
    Require ($LASTEXITCODE -eq 0) ('SCM command failed: '+$ScArgs[0])
}
function Wait-State([string]$Name,[string]$State){
    $deadline=[DateTime]::UtcNow.AddSeconds(150)
    do{
        $r=Get-ServiceRow $Name
        Require ($null -ne $r) 'Service vanished during wait.'
        if($r.State -eq $State){Require ($r.ExitCode -eq 0) 'Service reported an error.';return}
        if($State -eq 'Running' -and $r.State -eq 'Stopped' -and $r.ExitCode -ne 0){throw 'Service startup failed.'}
        Start-Sleep -Milliseconds 500
    }while([DateTime]::UtcNow -lt $deadline)
    throw ('Service state timeout: '+$Name+' '+$State)
}
function Assert-NoOwnedXray {
    $app=Get-LegacyInstall
    foreach($p in @(Get-CimInstance Win32_Process -Filter "Name='xray.exe'")){
        Require (![string]::IsNullOrWhiteSpace($p.ExecutablePath)) 'Unknown Xray path.'
        foreach($prefix in @($oldRoot,$newRoot,$app)){
            Require (!$p.ExecutablePath.StartsWith($prefix+'\',[StringComparison]::OrdinalIgnoreCase)) 'Owned Xray remains.'
        }
    }
}
function Assert-Clean {Assert-ClientsClosed;Assert-NoOwnedXray;Assert-NetworkClear}
function Get-Payload {
    Require ($ServiceHash -match '^[0-9a-fA-F]{64}$') 'Supply SHA256 of the freshly built service.'
    $base=[IO.Path]::GetFullPath($Bundle)
    foreach($dir in @($base,(Join-Path $base 'service'),(Join-Path $base 'core'))){Assert-Plain $dir $true}
    $p=@{}
    $p['MoonRoad.Service.exe']=Read-Verified (Join-Path $base 'service\MoonRoad.Service.exe') $ServiceHash
    foreach($n in $hashes.Keys){$p[$n]=Read-Verified (Join-Path $base ('core\'+$n)) $hashes[$n]}
    Assert-Plain (Join-Path $base 'MoonRoad.Service.DesktopBridge.exe') $false
    return $p
}
function Run-Preflight {
    Require (Is-Admin) 'Administrator terminal required.'
    Require (!(Test-Path -LiteralPath $journalRoot)) 'Previous trial journal exists; recover first.'
    Service-Audit
    $p=Get-Payload
    Write-Output 'PASS: build payload hashes and bridge presence'
    Write-Output 'PASS: MR-06B2 PREFLIGHT (read-only)'
}
function Audit-NewClient {
    Require (!(Is-Admin)) 'Use the normal terminal for ClientAudit.'
    Assert-ClientsClosed
    $bridge=Join-Path ([IO.Path]::GetFullPath($Bundle)) 'MoonRoad.Service.DesktopBridge.exe'
    Assert-Plain $bridge $false
    Require ($BridgeHash -match '^[0-9a-fA-F]{64}$') 'Expected bridge hash required.'
    Require ((Get-FileHash -LiteralPath $bridge -Algorithm SHA256).Hash -ieq $BridgeHash) 'Normal-user bridge hash mismatch.'
    $s=Invoke-Status $bridge 'STATUS 1';$o=Invoke-Status $bridge 'OWNER 1';$r=Invoke-Status $bridge 'READY 1'
    Check-IdleReply $s $o $r
    Write-Output "PASS: $s";Write-Output "PASS: $o";Write-Output "PASS: $r"
    Write-Output 'PASS: MR-06B2 NEW CLIENT AUDIT'
}
function Read-Journal {
    Assert-Protected $journalRoot $true;Assert-Entries $journalRoot @('trial.json');Assert-Protected $journal $false
    $j=Get-Content -LiteralPath $journal -Raw | ConvertFrom-Json
    Require ($j.version -eq 1 -and $j.hash -match '^[0-9a-fA-F]{64}$' -and $j.sid -eq (Get-OldSid)) 'Unexpected trial journal.'
    return $j
}
function Remove-TrialFiles($J){
    if(!(Test-Path -LiteralPath $newRoot)){return}
    Assert-Protected $newRoot $true
    $items=@(Get-ChildItem -LiteralPath $newRoot -Force)
    Require (@($items | Where-Object {$_.Name -cnotin @('MoonRoad.Service.exe','core','temp')}).Count -eq 0) 'Unexpected trial root contents.'
    foreach($d in @('core','temp')){
        $dir=Join-Path $newRoot $d
        if(Test-Path -LiteralPath $dir){
            Assert-Protected $dir $true
            $allowed=@();if($d -eq 'core'){$allowed=@('xray.exe','wintun.dll')}
            foreach($item in @(Get-ChildItem -LiteralPath $dir -Force)){
                Require ($item.Name -cin $allowed) 'Unexpected trial directory contents.'
                Assert-Protected $item.FullName $false
                Require ((Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ieq $hashes[$item.Name]) 'Unexpected trial core hash.'
            }
        }
    }
    if(Test-Path -LiteralPath $newExe){Assert-Protected $newExe $false;Require ((Get-FileHash -LiteralPath $newExe -Algorithm SHA256).Hash -ieq $J.hash) 'Unexpected trial service hash.'}
    # Validate everything before deleting any file; never recurse.
    foreach($n in @('core\xray.exe','core\wintun.dll','MoonRoad.Service.exe','temp','core')){
        $path=Join-Path $newRoot $n;if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}
    }
    Remove-Item -LiteralPath $newRoot
}
function Restore-Legacy {
    Require (Is-Admin) 'Administrator terminal required.'
    Assert-ClientsClosed
    $j=Read-Journal
    Assert-Plain $pf $true
    foreach($d in @($oldRoot,(Join-Path $oldRoot 'core'),(Join-Path $oldRoot 'temp'))){Assert-Protected $d $true}
    Assert-Entries $oldRoot @('NovaLink.Service.exe','core','temp');Assert-Entries (Join-Path $oldRoot 'core') @('xray.exe','wintun.dll');Assert-Entries (Join-Path $oldRoot 'temp') @()
    Assert-Protected $oldExe $false
    foreach($n in $hashes.Keys){$path=Join-Path $oldRoot ('core\'+$n);Assert-Protected $path $false;Require ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ieq $hashes[$n]) 'Legacy core changed.'}
    $old=Get-ServiceRow $oldName;Assert-Identity $old $oldExe $j.sid 'Auto'
    $new=Get-ServiceRow $newName
    if($null -ne $new){
        Assert-Identity $new $newExe $j.sid 'Manual'
        Assert-Protected $newRoot $true;Assert-Protected $newExe $false
        Require ((Get-FileHash -LiteralPath $newExe -Algorithm SHA256).Hash -ieq $j.hash) 'Trial service hash changed.'
        if($new.State -ne 'Stopped'){Invoke-Sc @('stop',$newName);Wait-State $newName 'Stopped'}
        else{Require ($new.ExitCode -eq 0) 'New service stopped with error; inspect network cleanup.'}
    }
    Assert-Clean
    # Start legacy before deleting trial files, so file-cleanup errors cannot prevent restoration.
    $old=Get-ServiceRow $oldName;Assert-Identity $old $oldExe $j.sid 'Auto'
    if($old.State -ne 'Running'){Require ($old.State -eq 'Stopped' -and $old.ExitCode -eq 0) 'Unexpected legacy state or stop error.';Invoke-Sc @('start',$oldName);Wait-State $oldName 'Running'}
    Check-Registration (Get-ServiceRow $oldName) $oldExe $j.sid
    if($null -ne (Get-ServiceRow $newName)){
        Invoke-Sc @('delete',$newName)
        $deadline=[DateTime]::UtcNow.AddSeconds(20)
        while($null -ne (Get-ServiceRow $newName)){Require ([DateTime]::UtcNow -lt $deadline) 'Trial registration still present.';Start-Sleep -Milliseconds 500}
    }
    Remove-TrialFiles $j
    Remove-Item -LiteralPath $journal -Force;Remove-Item -LiteralPath $journalRoot
    Write-Output 'PASS: legacy service restored; trial registration and files removed'
}
function Invoke-Transaction([scriptblock]$Work,[scriptblock]$Rollback){
    # Rollback also on successful trial. Never commit from this developer package.
    try{& $Work}finally{& $Rollback}
}
function Read-PipeByte($Pipe,[int]$TimeoutMs){
    $buf=New-Object byte[] 1
    $ar=$Pipe.BeginRead($buf,0,1,$null,$null)
    try{
        Require ($ar.AsyncWaitHandle.WaitOne($TimeoutMs)) 'IPC acknowledgement timed out.'
        Require ($Pipe.EndRead($ar) -eq 1) 'IPC channel closed.'
        return [int]$buf[0]
    }finally{$ar.AsyncWaitHandle.Close()}
}
function New-AuditPipe([string]$Sid){
    Require ($PipeId -cmatch '^[0-9a-f]{32}$') 'Invalid trial channel ID.'
    $acl=[IO.Pipes.PipeSecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    foreach($entry in @($systemSid,$adminSid,$Sid)){
        $identity=[Security.Principal.SecurityIdentifier]::new($entry)
        $rights=[IO.Pipes.PipeAccessRights]::ReadWrite
        if($entry -ne $Sid){$rights=[IO.Pipes.PipeAccessRights]::FullControl}
        $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new($identity,$rights,[Security.AccessControl.AccessControlType]::Allow))
    }
    return [IO.Pipes.NamedPipeServerStream]::new(('MoonRoad.MR06C5.'+$PipeId),[IO.Pipes.PipeDirection]::InOut,1,[IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous,256,256,$acl)
}
function Run-Trial {
    Require (Is-Admin) 'Administrator terminal required.'
    Require (!(Test-Path -LiteralPath $journalRoot)) 'Previous trial journal exists; recover first.'
    Service-Audit
    $p=Get-Payload;$sid=Get-OldSid
    $pipe=New-AuditPipe $sid
    try{
        $wait=$pipe.BeginWaitForConnection($null,$null)
        try{
            Require ($wait.AsyncWaitHandle.WaitOne(120000)) 'Original-user audit client did not connect.'
            $pipe.EndWaitForConnection($wait)
        }finally{$wait.AsyncWaitHandle.Close()}
        Require ((Read-PipeByte $pipe 15000) -eq 72) 'Legacy audit not acknowledged.'
        $peer=[Security.Principal.NTAccount]::new($pipe.GetImpersonationUserName())
        Require ($peer.Translate([Security.Principal.SecurityIdentifier]).Value -eq $sid) 'Unexpected audit client SID.'
    # Keep old service registration, auto-start, binaries and user files unchanged.
    New-PrivateDir $journalRoot
    $record=@{version=1;sid=$sid;hash=$ServiceHash.ToLowerInvariant()} | ConvertTo-Json -Compress
    Write-Private $journal ([Text.Encoding]::UTF8.GetBytes($record))
    Invoke-Transaction {
        New-PrivateDir $newRoot;New-PrivateDir (Join-Path $newRoot 'core');New-PrivateDir (Join-Path $newRoot 'temp')
        Write-Private $newExe $p['MoonRoad.Service.exe']
        foreach($n in $hashes.Keys){Write-Private (Join-Path $newRoot ('core\'+$n)) $p[$n]}
        Assert-Entries $newRoot @('MoonRoad.Service.exe','core','temp');Assert-Entries (Join-Path $newRoot 'core') @('xray.exe','wintun.dll');Assert-Entries (Join-Path $newRoot 'temp') @()
        Require ((Get-FileHash -LiteralPath $newExe -Algorithm SHA256).Hash -ieq $ServiceHash) 'Installed service hash differs.'
        foreach($n in $hashes.Keys){Require ((Get-FileHash -LiteralPath (Join-Path $newRoot ('core\'+$n)) -Algorithm SHA256).Hash -ieq $hashes[$n]) 'Installed core hash differs.'}
        Assert-Clean;Check-Registration (Get-ServiceRow $oldName) $oldExe $sid
        Require ($null -eq (Get-ServiceRow $newName)) 'Trial service already exists.'
        Invoke-Sc @('stop',$oldName);Wait-State $oldName 'Stopped';Assert-Clean
        New-Service -Name $newName -BinaryPathName ('"'+$newExe+'" '+$sid) -DisplayName 'MoonRoad Service' -StartupType Manual | Out-Null
        Assert-Identity (Get-ServiceRow $newName) $newExe $sid 'Manual'
        Invoke-Sc @('start',$newName);Wait-State $newName 'Running'
        Require ((Get-ServiceRow $oldName).State -eq 'Stopped') 'Legacy service restarted unexpectedly.'
        $pipe.WriteByte(82);$pipe.Flush()
        Require ((Read-PipeByte $pipe 300000) -eq 80) 'New normal-user IPC audit failed or was rejected.'
        Require ((Get-ServiceRow $newName).State -eq 'Running' -and (Get-ServiceRow $oldName).State -eq 'Stopped') 'Unexpected service state after IPC.'
        Assert-Clean
        Write-Output 'PASS: MR-06C5 original-user IPC acknowledged'
    } {Restore-Legacy}
    Write-Output 'PASS: MR-06C5 AUTO TRIAL AND ROLLBACK'
    }finally{$pipe.Dispose()}
}
function Trial-SelfTest {
    $sid='S-1-5-21-1-2-3-1001';$exe='C:\Program Files\MoonRoad-Service\MoonRoad.Service.exe'
    $row=[pscustomobject]@{StartName='LocalSystem';PathName=('"'+$exe+'" '+$sid);StartMode='Manual'}
    Assert-Identity $row $exe $sid 'Manual'
    $failed=$false;try{Assert-Identity $row $exe $sid 'Auto'}catch{$failed=$true};Require $failed 'Identity mismatch accepted.'
    Require ((Hash-Bytes ([Text.Encoding]::ASCII.GetBytes('abc'))) -eq 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad') 'SHA256 test failed.'
    $events=[Collections.Generic.List[string]]::new()
    Invoke-Transaction {$events.Add('work')} {$events.Add('rollback')}
    Require (($events -join ',') -eq 'work,rollback') 'Successful trial did not roll back.'
    $events.Clear();$failed=$false
    try{Invoke-Transaction {$events.Add('work');throw 'injected'} {$events.Add('rollback')}}catch{$failed=$true}
    Require ($failed -and ($events -join ',') -eq 'work,rollback') 'Failed trial did not roll back.'
    $events.Clear();$failed=$false
    try{Invoke-Transaction {$events.Add('work')} {$events.Add('rollback');throw 'injected rollback failure'}}catch{$failed=$true}
    Require ($failed -and ($events -join ',') -eq 'work,rollback') 'Rollback failure was swallowed.'
    Write-Output 'PASS: MR-06B2 SELFTEST (identity, SHA256, transaction dispatch only)'
    # Exercise the actual .NET Framework pipe constructors and SID check locally.
    $PipeId=[Guid]::NewGuid().ToString('N')
    $localSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $server=New-AuditPipe $localSid;$client=$null
    try{
        $pending=$server.BeginWaitForConnection($null,$null)
        try{
            $rights=[IO.Pipes.PipeAccessRights]::ReadWrite -bor [IO.Pipes.PipeAccessRights]::Synchronize
            $client=[IO.Pipes.NamedPipeClientStream]::new('.',('MoonRoad.MR06C5.'+$PipeId),$rights,[IO.Pipes.PipeOptions]::Asynchronous,[Security.Principal.TokenImpersonationLevel]::Identification,[IO.HandleInheritability]::None)
            $client.Connect(5000)
            Require ($pending.AsyncWaitHandle.WaitOne(5000)) 'SelfTest pipe connection failed.'
            $server.EndWaitForConnection($pending)
        }finally{$pending.AsyncWaitHandle.Close()}
        $client.WriteByte(72);$client.Flush()
        Require ((Read-PipeByte $server 5000) -eq 72) 'SelfTest hello failed.'
        $peer=[Security.Principal.NTAccount]::new($server.GetImpersonationUserName())
        Require ($peer.Translate([Security.Principal.SecurityIdentifier]).Value -eq $localSid) 'SelfTest peer SID mismatch.'
        $server.WriteByte(82);$server.Flush()
        Require ((Read-PipeByte $client 5000) -eq 82) 'SelfTest ready failed.'
        $client.WriteByte(70);$client.Flush()
        Require ((Read-PipeByte $server 5000) -eq 70) 'SelfTest negative acknowledgement failed.'
        $client.WriteByte(80);$client.Flush()
        Require ((Read-PipeByte $server 5000) -eq 80) 'SelfTest positive acknowledgement failed.'
    }finally{if($null -ne $client){$client.Dispose()};$server.Dispose()}
    Write-Output 'PASS: MR-06C5 PIPE SELFTEST (local channel, SID, byte protocol)'
}
try{
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Use 64-bit Windows PowerShell 5.1.'
    $env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
    $env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
    if ([string]::IsNullOrWhiteSpace($Bundle)) {
        $Bundle = Join-Path -Path $PSScriptRoot -ChildPath '..\build\windows\x64\runner\Release'
    }
    Init-Paths
    switch($Mode){'SelfTest'{Trial-SelfTest};'Preflight'{Run-Preflight};'AutoTrial'{Run-Trial};'Recover'{Restore-Legacy};'ClientAudit'{Audit-NewClient};'LegacyClientAudit'{Client-Audit}}
    exit 0
}catch{Write-Error ('MR-06C5 '+$Mode+' failed: '+$_.Exception.Message) -ErrorAction Continue;exit 1}
