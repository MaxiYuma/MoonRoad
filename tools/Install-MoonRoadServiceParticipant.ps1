# MR-06C6E.2: install service participant; Windows PowerShell 5.1 x64.
[CmdletBinding()]
param(
 [ValidateSet('SelfTest','Preflight','Library')][string]$Mode='SelfTest',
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
    $root=Join-Path $pf 'NovaLink-Service';$newRoot=Join-Path $pf 'MoonRoad-System\Service'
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
    $script:oldRoot=Join-Path $pf 'NovaLink-Service'; $script:newRoot=Join-Path $pf 'MoonRoad-System\Service'
    $script:oldExe=Join-Path $oldRoot 'NovaLink.Service.exe'; $script:newExe=Join-Path $newRoot 'MoonRoad.Service.exe'
    $script:journalRoot=Join-Path $pf 'MoonRoad-System\Runtime\migration-trial'; $script:journal=Join-Path $journalRoot 'trial.json'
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
# MR-06C6E.2 service participant. The enclosing elevated installer must
# serialize the installation, hold its recovery journal and own the final commit.
# Direct execution exposes only SelfTest and Preflight. No live commit CLI.
function Init-InstallPaths {
    Init-Paths
    $script:installJournalRoot=Join-Path $pf 'MoonRoad-System\Runtime\install-service'
    $script:installJournal=Join-Path $installJournalRoot 'participant.json'
}
function Assert-InstallLegacy($J) {
    foreach($d in @($oldRoot,(Join-Path $oldRoot 'core'),(Join-Path $oldRoot 'temp'))){Assert-Protected $d $true}
    Assert-Entries $oldRoot @('NovaLink.Service.exe','core','temp')
    Assert-Entries (Join-Path $oldRoot 'core') @('xray.exe','wintun.dll')
    Assert-Entries (Join-Path $oldRoot 'temp') @()
    Assert-Protected $oldExe $false
    Require ((Get-FileHash -LiteralPath $oldExe -Algorithm SHA256).Hash -ieq $J.legacyHash) 'Legacy service binary changed.'
    foreach($n in $hashes.Keys){
        $p=Join-Path $oldRoot ('core\'+$n);Assert-Protected $p $false
        Require ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $hashes[$n]) 'Legacy core changed.'
    }
    $r=Get-ServiceRow $oldName
    Require ($null -ne $r -and $r.StartMode -in @('Auto','Disabled')) 'Unexpected legacy startup mode.'
    Assert-Identity $r $oldExe $J.sid $r.StartMode
    return $r
}
function Read-InstallJournal {
    Assert-Protected $installJournalRoot $true;Assert-Entries $installJournalRoot @('participant.json')
    Assert-Protected $installJournal $false
    $j=Get-Content -LiteralPath $installJournal -Raw | ConvertFrom-Json
    Require ($j.version -eq 2 -and $j.hash -cmatch '^[0-9a-f]{64}$' -and $j.legacyHash -cmatch '^[0-9a-f]{64}$') 'Invalid install service journal.'
    Require ($j.sid -match '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Invalid install SID.'
    Require ($j.legacyApp -match '^[A-Za-z]:\\.+') 'Invalid legacy app path in journal.'
    return $j
}
function Assert-InstallPayload($J) {
    foreach($d in @($newRoot,(Join-Path $newRoot 'core'),(Join-Path $newRoot 'temp'))){Assert-Protected $d $true}
    Assert-Entries $newRoot @('MoonRoad.Service.exe','core','temp');Assert-Entries (Join-Path $newRoot 'core') @('xray.exe','wintun.dll');Assert-Entries (Join-Path $newRoot 'temp') @()
    Assert-Protected $newExe $false
    Require ((Get-FileHash -LiteralPath $newExe -Algorithm SHA256).Hash -ieq $J.hash) 'New service binary changed.'
    foreach($n in $hashes.Keys){
        $p=Join-Path $newRoot ('core\'+$n);Assert-Protected $p $false
        Require ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $hashes[$n]) 'New core changed.'
    }
}
function Assert-InstallNetworkClear($J) {
    Assert-ClientsClosed;Assert-NetworkClear
    foreach($p in @(Get-CimInstance Win32_Process -Filter "Name='xray.exe'")){
        Require (![string]::IsNullOrWhiteSpace($p.ExecutablePath)) 'Unknown Xray path.'
        foreach($prefix in @($oldRoot,$newRoot,$J.legacyApp)){
            Require (!$p.ExecutablePath.StartsWith($prefix+'\',[StringComparison]::OrdinalIgnoreCase)) 'Owned Xray remains.'
        }
    }
}
function InstallService-Preflight {
    Require (Is-Admin) 'Administrator required for service preflight.'
    Require (!(Test-Path -LiteralPath $installJournalRoot)) 'Previous install participant journal exists.'
    Run-Preflight
    Write-Output 'PASS: MR-06C6E.2 SERVICE PREFLIGHT (read-only)'
}
function Prepare-InstallService {
    # Requires an already authenticated idle legacy client and the outer journal.
    Require (Is-Admin) 'Administrator required.'
    InstallService-Preflight
    $p=Get-Payload;$sid=Get-OldSid;$legacyApp=Get-LegacyInstall
    $j=[pscustomobject]@{version=2;sid=$sid;hash=$ServiceHash.ToLowerInvariant();legacyHash=(Get-FileHash -LiteralPath $oldExe -Algorithm SHA256).Hash.ToLowerInvariant();legacyApp=$legacyApp}
    # Write recovery information before changing any service files or SCM state.
    New-PrivateDir $installJournalRoot
    Write-Private $installJournal ([Text.Encoding]::UTF8.GetBytes(($j | ConvertTo-Json -Compress)))
    New-PrivateDir $newRoot;New-PrivateDir (Join-Path $newRoot 'core');New-PrivateDir (Join-Path $newRoot 'temp')
    Write-Private $newExe $p['MoonRoad.Service.exe']
    foreach($n in $hashes.Keys){Write-Private (Join-Path $newRoot ('core\'+$n)) $p[$n]}
    Assert-InstallPayload $j
    Write-Output 'PASS: MR-06C6E.2 SERVICE PREPARED'
}
function Invoke-InstallPublishPlan([scriptblock]$Action) {
    # Single ordered plan for real adapter and fixture. Any throw aborts immediately.
    foreach($step in @('disable-legacy','stop-legacy','create-new','start-new','verify-ipc','promote-new','verify-state')){& $Action $step}
}
function Assert-InstallPublished($J) {
    $old=Assert-InstallLegacy $J
    Require ($old.StartMode -eq 'Disabled' -and $old.State -eq 'Stopped' -and $old.ExitCode -eq 0) 'Legacy service not safely disabled.'
    $new=Get-ServiceRow $newName;Assert-Identity $new $newExe $J.sid 'Auto'
    Require ($new.State -eq 'Running' -and $new.ProcessId -gt 0 -and $new.ExitCode -eq 0) 'New service not healthy.'
    Assert-InstallPayload $J;Assert-InstallNetworkClear $J
}
function Publish-InstallService([scriptblock]$VerifyOriginalUserIpc) {
    # The outer elevated coordinator supplies a trusted callback that authenticates
    # the normal-user peer SID and performs actual STATUS/OWNER/READY checks.
    # It MUST return exactly $true on success and throw on timeout/mismatch.
    # This API is not a CLI.
    Require (Is-Admin) 'Administrator required.'
    Require ($null -ne $VerifyOriginalUserIpc) 'Authenticated IPC callback required.'
    $j=Read-InstallJournal
    $old=Assert-InstallLegacy $j;Check-Registration $old $oldExe $j.sid
    Assert-InstallPayload $j;Assert-InstallNetworkClear $j
    Require ($null -eq (Get-ServiceRow $newName)) 'Unexpected new service registration.'
    Invoke-InstallPublishPlan {
        param($step)
        switch($step){
            'disable-legacy' {
                Invoke-Sc @('config',$oldName,'start=','disabled')
                Assert-Identity (Get-ServiceRow $oldName) $oldExe $j.sid 'Disabled'
            }
            'stop-legacy' {
                Invoke-Sc @('stop',$oldName);Wait-State $oldName 'Stopped';Assert-InstallNetworkClear $j
            }
            'create-new' {
                New-Service -Name $newName -BinaryPathName ('"'+$newExe+'" '+$j.sid) -DisplayName 'MoonRoad Service' -StartupType Manual | Out-Null
                Assert-Identity (Get-ServiceRow $newName) $newExe $j.sid 'Manual'
            }
            'start-new' {
                Invoke-Sc @('start',$newName);Wait-State $newName 'Running'
            }
            'verify-ipc' {
                $ack=@(& $VerifyOriginalUserIpc $j.sid)
                Require ($ack.Count -eq 1 -and $ack[0] -is [bool] -and $ack[0]) 'Authenticated IPC acknowledgement missing.'
                $r=Get-ServiceRow $oldName
                Assert-Identity $r $oldExe $j.sid 'Disabled'
                Require ($r.State -eq 'Stopped') 'Legacy service restarted unexpectedly.'
                $n=Get-ServiceRow $newName;Assert-Identity $n $newExe $j.sid 'Manual'
                Require ($n.State -eq 'Running' -and $n.ExitCode -eq 0) 'New service not healthy after IPC.'
                Assert-InstallNetworkClear $j
            }
            'promote-new' {
                Invoke-Sc @('config',$newName,'start=','auto')
            }
            'verify-state' {Assert-InstallPublished $j}
        }
    }
    Write-Output 'PASS: MR-06C6E.2 SERVICE PUBLISHED (rollback journal retained)'
}
function Undo-InstallService {
    Require (Is-Admin) 'Administrator required.'
    $j=Read-InstallJournal
    Assert-ClientsClosed
    $old=Assert-InstallLegacy $j
    $new=Get-ServiceRow $newName
    if($null -ne $new){
        Require ($new.StartMode -in @('Manual','Auto','Disabled')) 'Unexpected new startup mode.'
        Assert-Identity $new $newExe $j.sid $new.StartMode
        Assert-Protected $newRoot $true;Assert-Protected $newExe $false
        Require ((Get-FileHash -LiteralPath $newExe -Algorithm SHA256).Hash -ieq $j.hash) 'Unexpected new service binary.'
        if($new.StartMode -ne 'Disabled'){Invoke-Sc @('config',$newName,'start=','disabled')}
        $new=Get-ServiceRow $newName;Assert-Identity $new $newExe $j.sid 'Disabled'
        if($new.State -eq 'Stop Pending'){Wait-State $newName 'Stopped'}
        elseif($new.State -ne 'Stopped'){Invoke-Sc @('stop',$newName);Wait-State $newName 'Stopped'}
        else{Require ($new.ExitCode -eq 0) 'New service stop error; manual recovery required.'}
    }
    Assert-InstallNetworkClear $j
    $old=Assert-InstallLegacy $j
    if($old.State -eq 'Stop Pending'){Wait-State $oldName 'Stopped';$old=Assert-InstallLegacy $j}
    Require ($old.State -in @('Stopped','Running') -and $old.ExitCode -eq 0) 'Unexpected legacy service state.'
    if($old.StartMode -ne 'Auto'){Invoke-Sc @('config',$oldName,'start=','auto')}
    if((Get-ServiceRow $oldName).State -ne 'Running'){Invoke-Sc @('start',$oldName);Wait-State $oldName 'Running'}
    Check-Registration (Get-ServiceRow $oldName) $oldExe $j.sid
    if($null -ne (Get-ServiceRow $newName)){
        $new=Get-ServiceRow $newName;Assert-Identity $new $newExe $j.sid 'Disabled'
        Require ($new.State -eq 'Stopped' -and $new.ExitCode -eq 0) 'New service not safely stopped.'
        Invoke-Sc @('delete',$newName)
        $deadline=[DateTime]::UtcNow.AddSeconds(20)
        while($null -ne (Get-ServiceRow $newName)){Require ([DateTime]::UtcNow -lt $deadline) 'New registration still exists.';Start-Sleep -Milliseconds 500}
    }
    Remove-TrialFiles $j
    # Keep the journal until the outer rollback has been confirmed.
    Write-Output 'PASS: MR-06C6E.2 SERVICE ROLLED BACK (journal retained)'
}
function Confirm-InstallService {
    Require (Is-Admin) 'Administrator required.'
    $j=Read-InstallJournal;Assert-InstallPublished $j
    # No removal of legacy registration or binaries here. Outer commit owns cleanup.
    Write-Output 'PASS: MR-06C6E.2 SERVICE COMMIT READY (legacy retained disabled)'
}
function Finish-InstallServiceRollback {
    Require (Is-Admin) 'Administrator required.'
    $j=Read-InstallJournal
    Check-Registration (Assert-InstallLegacy $j) $oldExe $j.sid
    Require ($null -eq (Get-ServiceRow $newName) -and !(Test-Path -LiteralPath $newRoot)) 'Rollback incomplete; retain journal.'
    Remove-Item -LiteralPath $installJournal -Force;Remove-Item -LiteralPath $installJournalRoot
    Write-Output 'PASS: MR-06C6E.2 SERVICE ROLLBACK JOURNAL FINALIZED'
}
function ServiceParticipant-SelfTest {
    # No SCM, file changes or elevated operations: exercise the exact publish
    # dispatch plan with a fixture and injected faults before each step.
    $steps=@('disable-legacy','stop-legacy','create-new','start-new','verify-ipc','promote-new','verify-state')
    foreach($failAt in (@('none')+$steps)){
        $s=@{oldMode='Auto';oldState='Running';newMode='Absent';newState='Absent';verified=$false;done=$false;events=[Collections.Generic.List[string]]::new()}
        $failed=$false
        try{
            Invoke-InstallPublishPlan {
                param($step)
                $s.events.Add($step)
                if($step -eq $failAt){throw 'injected fixture failure'}
                switch($step){
                    'disable-legacy' {$s.oldMode='Disabled'}
                    'stop-legacy' {Require ($s.oldMode -eq 'Disabled') 'Legacy must be disabled before stopping.';$s.oldState='Stopped'}
                    'create-new' {Require ($s.oldState -eq 'Stopped') 'Legacy still running.';$s.newMode='Manual';$s.newState='Stopped'}
                    'start-new' {Require ($s.newMode -eq 'Manual') 'New service not staged.';$s.newState='Running'}
                    'verify-ipc' {Require ($s.newState -eq 'Running' -and $s.oldState -eq 'Stopped') 'Invalid IPC phase.';$s.verified=$true}
                    'promote-new' {Require ($s.verified -and $s.oldMode -eq 'Disabled') 'Promotion before audit.';$s.newMode='Auto'}
                    'verify-state' {Require ($s.verified -and $s.newMode -eq 'Auto' -and $s.oldMode -eq 'Disabled') 'Invalid commit-ready state.';$s.done=$true}
                }
            }
        }catch{if($_.Exception.Message -ne 'injected fixture failure'){throw};$failed=$true}
        if($failAt -eq 'none'){
            Require (!$failed -and $s.done -and ($s.events -join ',') -ceq ($steps -join ',')) 'Successful fixture plan failed.'
            Write-Output 'PASS: publish order; legacy disabled before new auto-start; IPC before promotion'
        }else{
            $index=[Array]::IndexOf($steps,$failAt)
            Require ($failed -and !$s.done -and $s.events.Count -eq ($index+1) -and $s.events[$index] -ceq $failAt) 'Publish continued after failure.'
            Write-Output ('PASS: publish halted at '+$failAt)
        }
    }
    Write-Output 'PASS: MR-06C6E.2 SERVICE PARTICIPANT SELFTEST (dispatch fixtures only)'
}
try {
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Use 64-bit Windows PowerShell 5.1.'
    if ([string]::IsNullOrWhiteSpace($Bundle)) {$Bundle=Join-Path $PSScriptRoot '..\build\windows\x64\runner\Release'}
    if ($Mode -eq 'Library') {
        # Must be dot-sourced by an elevated, reviewed coordinator. No mutation here.
        Require ($MyInvocation.InvocationName -eq '.') 'Library mode must be dot-sourced.'
        Require (Is-Admin) 'Elevated coordinator required.'
        Init-InstallPaths
        return
    }
    $env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
    $env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
    Init-InstallPaths
    switch($Mode){'SelfTest'{ServiceParticipant-SelfTest};'Preflight'{InstallService-Preflight}}
    exit 0
}catch{if($Mode -eq 'Library'){throw};Write-Error ('MR-06C6E.2 '+$Mode+' failed: '+$_.Exception.Message) -ErrorAction Continue;exit 1}
