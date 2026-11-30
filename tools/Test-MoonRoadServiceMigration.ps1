# MR-06B1: read-only migration preflight. No SCM, network or filesystem writes.
[CmdletBinding()]
param([ValidateSet('SelfTest','ClientAudit','ServiceAudit')][string]$Mode='ClientAudit')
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
function Expect-Refusal([scriptblock]$Action){$refused=$false;try{& $Action}catch{$refused=$true};Require $refused 'Self-test expected refusal.'}
function Self-Test {
    $sid='S-1-5-21-1-2-3-1001';$exe='C:\Program Files\NovaLink-Service\NovaLink.Service.exe'
    $row=[pscustomobject]@{StartName='LocalSystem';PathName=('"'+$exe+'" '+$sid);StartMode='Auto';State='Running';ProcessId=123;ExitCode=0}
    Check-Registration $row $exe $sid
    Expect-Refusal {Check-Registration $row $exe 'S-1-5-21-1-2-3-1002'}
    $row.State='Stopped';Expect-Refusal {Check-Registration $row $exe $sid};$row.State='Running'
    $row.StartName='Other';Expect-Refusal {Check-Registration $row $exe $sid}
    Check-IdleReply 'OK STATUS 1 DISCONNECTED' 'OK OWNER 1 FREE' 'OK READY 1'
    Check-IdleReply 'OK STATUS 1 DISCONNECTED CHANGED' 'OK OWNER 1 FREE' 'OK READY 1'
    Expect-Refusal {Check-IdleReply 'OK STATUS 1 CONNECTED' 'OK OWNER 1 FREE' 'OK READY 1'}
    Expect-Refusal {Check-IdleReply 'OK STATUS 1 ERROR' 'OK OWNER 1 FREE' 'OK READY 1'}
    Expect-Refusal {Check-IdleReply 'OK STATUS 1 DISCONNECTED' 'OK OWNER 1 OTHER' 'OK READY 1'}
    Expect-Refusal {Check-IdleReply 'OK STATUS 1 DISCONNECTED' 'OK OWNER 1 FREE' 'ERR LIVE 170'}
    Write-Output 'PASS: MR-06B1 SELFTEST (registration and IPC decision rules only)'
}
try{
    Require ([Environment]::Is64BitProcess) 'Use 64-bit Windows PowerShell.'
    switch($Mode){'SelfTest'{Self-Test};'ClientAudit'{Client-Audit};'ServiceAudit'{Service-Audit}}
    exit 0
}catch{Write-Error ("MR-06B1 $Mode refused at $script:phase : "+$_.Exception.Message) -ErrorAction Continue;exit 1}
