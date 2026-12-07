# Direct Inno lifecycle. Generated payload inventory and existing path policy
# are compiled into this one script. Never execute old runtime files.
[CmdletBinding()]param([Parameter(Mandatory)][ValidateSet('prepare','finish','remove','finalize')][string]$Mode)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$env:PSModulePath=$PSHOME+'\Modules'
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
# @MR_PATH_POLICY@
# @MR_PAYLOAD_INVENTORY@
function Need([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Exists([string]$Path){
    try{[void][IO.File]::GetAttributes($Path);return $true}
    catch [IO.FileNotFoundException]{return $false}
    catch [IO.DirectoryNotFoundException]{return $false}
}
function Plain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Need ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) ('Unexpected object: '+$Path)
    if(!$Directory){
        $links=@(& (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') hardlink list $Path)
        Need ($LASTEXITCODE -eq 0 -and @($links | Where-Object {![string]::IsNullOrWhiteSpace($_)}).Count -eq 1) ('File link count differs: '+$Path)
    }
}
function Assert-ProductObject([string]$Path,[bool]$Directory,[bool]$Client){
    Plain $Path $Directory
    $a=Get-Acl -LiteralPath $Path
    $raw=[Security.AccessControl.RawSecurityDescriptor]::new($a.GetSecurityDescriptorBinaryForm(),0)
    Need ($null -ne $raw.Owner -and $raw.Owner.Value -in @('S-1-5-18','S-1-5-32-544') -and $null -ne $raw.DiscretionaryAcl) ('Unsafe owner or DACL: '+$Path)
    # Directory inheritance is normal; check effective rules, not a byte-for-byte
    # descriptor. Service files must still meet the unchanged engine SafeAcl.
    $full=@{};$read=$false
    foreach($ace in $raw.DiscretionaryAcl){
        Need ($ace -is [Security.AccessControl.CommonAce] -and !$ace.IsCallback -and $ace.AceQualifier -eq [Security.AccessControl.AceQualifier]::AccessAllowed) ('Unexpected access rule: '+$Path)
        $s=$ace.SecurityIdentifier.Value
        if($s -in @('S-1-5-18','S-1-5-32-544')){
            if(!([int]$ace.AceFlags -band 8) -and (($ace.AccessMask -band 0x1f01ff) -eq 0x1f01ff -or ($ace.AccessMask -band 0x10000000))){$full[$s]=$true}
        }elseif($Client -and $s -ceq 'S-1-5-32-545'){
            $mask=[int]$ace.AccessMask
            if($mask -band [int]::MinValue){$mask=($mask -band 0x7fffffff) -bor 0x120089}
            if($mask -band 0x20000000){$mask=($mask -band (-bnot 0x20000000)) -bor 0x1200a0}
            Need (($mask -band (-bnot 0x1200a9)) -eq 0) ('Ordinary user write access: '+$Path)
            if(!([int]$ace.AceFlags -band 8) -and ($mask -band 0x1200a9) -eq 0x1200a9){$read=$true}
        }else{throw ('Unexpected account on product object: '+$Path)}
    }
    Need ($full.Count -eq 2 -and (!$Client -or $read)) ('Missing product access: '+$Path)
}
function Ensure-ProductDirectory([string]$Path,[bool]$Client){
    if(!(Exists $Path)){
        $acl=[Security.AccessControl.DirectorySecurity]::new()
        $sddl='O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'
        if($Client){$sddl+='(A;OICI;0x1200a9;;;BU)'}
        $acl.SetSecurityDescriptorSddlForm($sddl)
        [void][IO.Directory]::CreateDirectory($Path,$acl)
    }
    Assert-ProductObject $Path $true $Client
}
function Get-InteractiveSid {
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    Need ($session -gt 0) 'Interactive Windows session required.'
    $shell=Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    $owners=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Where-Object ExecutablePath -ieq $shell | ForEach-Object {
        $r=Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid
        Need ($r.ReturnValue -eq 0) 'Cannot identify interactive user.'
        $r.Sid
    } | Sort-Object -Unique)
    Need ($owners.Count -eq 1 -and $owners[0] -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Exactly one interactive user required.'
    return $owners[0]
}
function Read-Registration {
    $key=$hklm.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1')
    if($null -eq $key){return $null}
    try{
        return [pscustomobject]@{Name=[string]$key.GetValue('DisplayName','');Publisher=[string]$key.GetValue('Publisher','');Version=[string]$key.GetValue('DisplayVersion','');Location=[string]$key.GetValue('InstallLocation','');Uninstall=[string]$key.GetValue('UninstallString','');Legacy=[string]$key.GetValue('MoonRoadNativeUninstaller','')}
    }finally{$key.Dispose()}
}
function Assert-NativeRegistration($R){
    if($null -eq $R){return}
    Need ($R.Name -ceq 'MoonRoad' -and $R.Publisher -ceq 'MoonRoad' -and $R.Version -ceq '1.0.1' -and $R.Location.TrimEnd('\') -ieq $app -and !$R.Legacy) 'An earlier installation requires a verified migration; no changes made.'
    $prefix='"'+$app+'\'
    Need ($R.Uninstall.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and $R.Uninstall.Substring($prefix.Length) -cmatch '^unins[0-9]{3}\.exe"$') 'Unexpected native uninstaller registration.'
}
function Open-Marker([bool]$Create){
    $key=$hklm.OpenSubKey('SOFTWARE\MoonRoad.DirectInstaller',$true)
    if($null -eq $key -and $Create){
        $acl=[Security.AccessControl.RegistrySecurity]::new()
        $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;CI;KA;;;SY)(A;CI;KA;;;BA)(A;CI;KR;;;BU)')
        $key=$hklm.CreateSubKey('SOFTWARE\MoonRoad.DirectInstaller',[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[Microsoft.Win32.RegistryOptions]::None,$acl)
    }
    if($null -eq $key){return $null}
    try{
        $acl=$key.GetAccessControl();$owner=$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
        Need ($owner -in @('S-1-5-18','S-1-5-32-544') -and $acl.AreAccessRulesProtected) 'Unsafe direct installation marker.'
        $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
        Need ($rules.Count -eq 3) 'Unexpected marker DACL.'
        foreach($s in @('S-1-5-18','S-1-5-32-544','S-1-5-32-545')){
            $r=@($rules | Where-Object {$_.IdentityReference.Value -ceq $s})
            $rights=if($s -ceq 'S-1-5-32-545'){[Security.AccessControl.RegistryRights]::ReadKey}else{[Security.AccessControl.RegistryRights]::FullControl}
            Need ($r.Count -eq 1 -and !$r[0].IsInherited -and $r[0].AccessControlType -eq 'Allow' -and $r[0].RegistryRights -eq $rights) 'Unexpected marker rights.'
        }
        Need ($key.SubKeyCount -eq 0 -and @($key.GetValueNames() | Where-Object {$_ -cnotin @('Identity')}).Count -eq 0) 'Unexpected marker content.'
        return $key
    }catch{$key.Dispose();throw}
}
function Get-MarkerState($Key){
    if($null -eq $Key){return ''}
    $identity=[string]$Key.GetValue('Identity','')
    if(!$identity){return ''}
    $prefix='1|'+$sid+'|'
    Need ($identity.StartsWith($prefix,[StringComparison]::Ordinal)) 'Direct install identity differs; preserve the existing installation.'
    $state=$identity.Substring($prefix.Length)
    Need ($state -cin @('preparing','installed','removing')) 'Unexpected direct installer state.'
    return $state
}
function Set-MarkerState($Key,[string]$State){
    Need ($State -cin @('preparing','installed','removing')) 'Invalid direct installer state.'
    $Key.SetValue('Identity',('1|'+$sid+'|'+$State),[Microsoft.Win32.RegistryValueKind]::String);$Key.Flush()
}
function Get-ServiceRow {Get-CimInstance Win32_Service -Filter "Name='MoonRoad.Service'" -ErrorAction Stop}
function Assert-ServiceIdentity($Row){
    if($null -eq $Row){return}
    Need ($Row.StartName -in @('LocalSystem','NT AUTHORITY\SYSTEM') -and $Row.PathName -ceq ('"'+$serviceExe+'" '+$sid)) 'Unexpected registered service identity.'
}
function Assert-NoOldActivity {
    # Do NOT inspect descendants of abandoned staging, do not adopt, move,
    # execute or delete them. The system-wide mutex is held by Inno.
    $runtime=Join-Path $system 'Runtime';$coordinator=Join-Path $system 'Installer';$removal=Join-Path $system 'Uninstall'
    if(!(Exists $system)){return}
    Assert-MrSystemContainerAcl $system
    foreach($entry in @(Get-ChildItem -LiteralPath $system -Force)){
        Need ($entry.PSIsContainer -and $entry.Name -cin @('Service','Runtime','Installer','Uninstall') -and !($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) ('Unrecognized system entry: '+$entry.Name)
    }
    if(Exists $coordinator){
        Assert-ProductObject $coordinator $true $false
        foreach($entry in @(Get-ChildItem -LiteralPath $coordinator -Force)){
            Need ($entry.Name -ceq 'transaction.lock' -and !$entry.PSIsContainer) 'Old transaction evidence exists; preserve it.'
            Assert-ProductObject $entry.FullName $false $false
            $f=[IO.File]::Open($entry.FullName,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$f.Dispose()
        }
    }
    if(Exists $removal){Assert-MrSystemContainerAcl $removal;Need (@(Get-ChildItem -LiteralPath $removal -Force).Count -eq 0) 'Old uninstaller evidence exists; preserve it.'}
    if(Exists $runtime){
        Assert-MrSystemContainerAcl $runtime
        foreach($entry in @(Get-ChildItem -LiteralPath $runtime -Force)){
            Need ($entry.PSIsContainer -and !($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $entry.Name -cmatch '^(?:machine|user-[0-9a-f]{32}|(?:machine|user)-history-[0-9a-f]{32})$') 'Unknown or active runtime namespace; preserve it.'
        }
    }
    if((Exists $runtime) -or (Exists $coordinator) -or (Exists $removal)){
        foreach($p in @(Get-CimInstance Win32_Process)){
            if($p.ProcessId -eq $PID){continue}
            $line=([string]$p.ExecutablePath)+' '+([string]$p.CommandLine)
            foreach($old in @($runtime,$coordinator,$removal)){Need ($line.IndexOf($old,[StringComparison]::OrdinalIgnoreCase) -lt 0) 'An old installation process is active.'}
        }
        foreach($r in @(Get-CimInstance Win32_Service)){
            foreach($old in @($runtime,$coordinator,$removal)){Need (([string]$r.PathName).IndexOf($old,[StringComparison]::OrdinalIgnoreCase) -lt 0) 'A service still references old installation files.'}
        }
        foreach($task in @(Get-ScheduledTask -ErrorAction Stop)){
            Need ($task.TaskName -notlike 'MoonRoad-*') 'An old MoonRoad scheduled task remains.'
            foreach($a in @($task.Actions)){
                $line=''
                foreach($prop in @('Execute','Arguments','Data')){if($null -ne $a.PSObject.Properties[$prop]){$line+=' '+[string]$a.PSObject.Properties[$prop].Value}}
                foreach($old in @($runtime,$coordinator,$removal)){Need ($line.IndexOf($old,[StringComparison]::OrdinalIgnoreCase) -lt 0) 'A task still references old installation files.'}
            }
        }
        Write-Host 'MoonRoad: inert staging namespace left untouched; no old runtime files used.'
    }
}
function Assert-Tree([string]$Root,[hashtable]$Inventory,[bool]$Client,[bool]$Complete){
    if(!(Exists $Root)){Need (!$Complete) ('Missing directory: '+$Root);return}
    Assert-ProductObject $Root $true $Client
    $dirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($relative in $Inventory.Keys){$d=[IO.Path]::GetDirectoryName([string]$relative);while($d){[void]$dirs.Add($d);$d=[IO.Path]::GetDirectoryName($d)}}
    if(!$Client){[void]$dirs.Add('temp')}
    $queue=[Collections.Generic.Queue[string]]::new();$queue.Enqueue($Root)
    while($queue.Count){
        $dir=$queue.Dequeue()
        foreach($entry in @(Get-ChildItem -LiteralPath $dir -Force)){
            $rel=$entry.FullName.Substring($Root.Length+1)
            Assert-ProductObject $entry.FullName $entry.PSIsContainer $Client
            if($entry.PSIsContainer){Need ($dirs.Contains($rel)) ('Unexpected product directory: '+$rel);$queue.Enqueue($entry.FullName)}
            elseif($Inventory.ContainsKey($rel)){
                if($Complete){Need ((Get-FileHash -LiteralPath $entry.FullName -Algorithm SHA256).Hash -ieq $Inventory[$rel]) ('Installed payload digest differs: '+$rel)}
            }else{
                Need ($Client -and ($rel -ceq 'MoonRoadDirectLifecycle.ps1' -or $rel -cmatch '^unins[0-9]{3}\.(?:exe|dat|msg)$')) ('Unexpected product file: '+$rel)
            }
        }
    }
    if($Complete){
        foreach($relative in $Inventory.Keys){Need (Exists (Join-Path $Root $relative)) ('Missing installed file: '+$relative)}
        if(!$Client){Need (Exists (Join-Path $Root 'temp')) 'Missing service temp directory.'}
        else{Need (Exists (Join-Path $Root 'MoonRoadDirectLifecycle.ps1')) 'Missing lifecycle helper.'}
    }
}
function Assert-ClientsClosed {
    Need (@(Get-Process -Name MoonRoad -ErrorAction SilentlyContinue).Count -eq 0) 'Disconnect VPN and exit MoonRoad through the tray.'
    foreach($p in @(Get-CimInstance Win32_Process -Filter "Name='xray.exe'")){
        Need (![string]::IsNullOrWhiteSpace($p.ExecutablePath)) 'Cannot determine running Xray path.'
        Need (!$p.ExecutablePath.StartsWith($service+'\',[StringComparison]::OrdinalIgnoreCase)) 'MoonRoad Xray still running.'
    }
}
function Assert-NetworkIdle {
    $alias='MoonRoad-TUN'
    $ad=@(Get-NetAdapter -IncludeHidden | Where-Object Name -eq $alias)
    $routes=@(Get-NetRoute -PolicyStore ActiveStore);$addresses=@(Get-NetIPAddress -PolicyStore ActiveStore);$dns=@(Get-DnsClientServerAddress)
    foreach($a in $ad){
        Need ($a.Status -in @('Not Present','Disconnected','Disabled')) 'MoonRoad TUN is still active.'
        Need (@($routes | Where-Object InterfaceIndex -eq $a.ifIndex).Count -eq 0) 'MoonRoad TUN routes remain.'
        Need (@($addresses | Where-Object InterfaceIndex -eq $a.ifIndex).Count -eq 0) 'MoonRoad TUN addresses remain.'
        Need (@($dns | Where-Object {$_.InterfaceIndex -eq $a.ifIndex -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'MoonRoad TUN DNS remains.'
    }
    Need (@($routes | Where-Object InterfaceAlias -eq $alias).Count -eq 0 -and @($addresses | Where-Object InterfaceAlias -eq $alias).Count -eq 0 -and @($dns | Where-Object {$_.InterfaceAlias -eq $alias -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'MoonRoad network resources remain.'
}
function Stop-OwnService {
    $r=Get-ServiceRow;Assert-ServiceIdentity $r
    if($null -ne $r){
        Set-Service -Name 'MoonRoad.Service' -StartupType Manual
        $wasStopped=$r.State -eq 'Stopped'
        if(!$wasStopped){Stop-Service -Name 'MoonRoad.Service' -ErrorAction Stop;(Get-Service -Name 'MoonRoad.Service').WaitForStatus('Stopped',[TimeSpan]::FromSeconds(60))}
        $r=Get-ServiceRow;Assert-ServiceIdentity $r
        Need ($r.State -eq 'Stopped' -and $r.ProcessId -eq 0 -and ($wasStopped -or $r.ExitCode -eq 0)) 'Service did not stop cleanly.'
    }
}
$hklm=$null;$marker=$null
try{
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($id)
    Need ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -ceq 'Desktop') 'Elevated Windows PowerShell x64 required.'
    Need ($id.Owner.Value -in @('S-1-5-18','S-1-5-32-544')) 'Unexpected elevated default owner.'
    $sid=Get-InteractiveSid
    $pf=[Environment]::GetFolderPath('ProgramFiles');$app=Join-Path $pf 'MoonRoad';$system=Join-Path $pf 'MoonRoad-System';$service=Join-Path $system 'Service';$serviceExe=Join-Path $service 'MoonRoad.Service.exe'
    Assert-MrNativeProgramFiles $pf
    $hklm=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
    Assert-MrNoFlatLayout $pf
    $marker=Open-Marker $false
    $state=Get-MarkerState $marker
    $reg=Read-Registration
    $row=Get-ServiceRow
    # Do not silently overwrite an installation made by the former coordinator.
    if(!$state){
        Need ($Mode -ceq 'prepare' -and $null -eq $reg -and $null -eq $row -and !(Exists $app) -and !(Exists $service)) 'Existing installation or unowned product files require a separate verified migration.'
    }else{Assert-NativeRegistration $reg;Assert-ServiceIdentity $row}
    Assert-NoOldActivity
    Assert-ClientsClosed
    if($Mode -ceq 'finalize'){
        Need ($state -ceq 'removing' -and $null -eq $row -and $null -eq $reg) 'Removal registration remains.'
        foreach($rel in $MrAppInventory.Keys){Need (!(Exists (Join-Path $app $rel))) 'Application payload remains.'}
        foreach($rel in $MrServiceInventory.Keys){Need (!(Exists (Join-Path $service $rel))) 'Service payload remains.'}
        $marker.Dispose();$marker=$null;$hklm.DeleteSubKey('SOFTWARE\MoonRoad.DirectInstaller',$false)
        Write-Host 'PASS: DIRECT REMOVAL FINALIZED; user settings preserved.';exit 0
    }
    if($Mode -ceq 'prepare'){
        # Validate all existing files before Inno can overwrite them.
        Assert-Tree $app $MrAppInventory $true $false
        Assert-Tree $service $MrServiceInventory $false $false
        Assert-NetworkIdle
        if($null -eq $marker){$marker=Open-Marker $true}
        Set-MarkerState $marker 'preparing'
        Stop-OwnService
        Ensure-MrSystemContainer $system
        Ensure-ProductDirectory $app $true
        Ensure-ProductDirectory $service $false
        Ensure-ProductDirectory (Join-Path $service 'core') $false
        Ensure-ProductDirectory (Join-Path $service 'temp') $false
        Write-Host 'PASS: DIRECT DESTINATIONS READY FOR NATIVE INNO FILES'
    }elseif($Mode -ceq 'finish'){
        Need ($null -ne $reg -and $state -ceq 'preparing') 'Native registration or preparation missing.'
        Assert-Tree $app $MrAppInventory $true $true
        Assert-Tree $service $MrServiceInventory $false $true
        Assert-NetworkIdle
        try{
            if($null -eq $row){New-Service -Name 'MoonRoad.Service' -BinaryPathName ('"'+$serviceExe+'" '+$sid) -DisplayName 'MoonRoad Service' -StartupType Manual | Out-Null}
            Assert-ServiceIdentity (Get-ServiceRow)
            Start-Service -Name 'MoonRoad.Service'
            (Get-Service -Name 'MoonRoad.Service').WaitForStatus('Running',[TimeSpan]::FromSeconds(60))
            $r=Get-ServiceRow;Assert-ServiceIdentity $r
            Need ($r.State -ceq 'Running' -and $r.ExitCode -eq 0 -and $r.ProcessId -gt 0) 'Service did not start.'
            Set-Service -Name 'MoonRoad.Service' -StartupType Automatic
            Set-MarkerState $marker 'installed'
        }catch{
            try{Stop-OwnService}catch{Write-Warning ('Service stop after failed setup: '+$_.Exception.Message)}
            throw
        }
        Write-Host 'PASS: DIRECT SERVICE INSTALLED; original-user IPC verification follows in frontend.'
    }elseif($Mode -ceq 'remove'){
        Need ($null -ne $reg) 'Native registration missing.'
        Assert-Tree $app $MrAppInventory $true $false
        Assert-Tree $service $MrServiceInventory $false $false
        Assert-NetworkIdle
        Set-MarkerState $marker 'removing'
        Stop-OwnService
        Assert-NetworkIdle
        if($null -ne (Get-ServiceRow)){
            & (Join-Path ([Environment]::SystemDirectory) 'sc.exe') delete 'MoonRoad.Service' | Out-Host
            Need ($LASTEXITCODE -eq 0) 'SCM deletion failed.'
            $deadline=[DateTime]::UtcNow.AddSeconds(30)
            while($null -ne (Get-ServiceRow)){Need ([DateTime]::UtcNow -lt $deadline) 'Service remains registered.';Start-Sleep -Milliseconds 250}
        }
        Write-Host 'PASS: DIRECT SERVICE REMOVED; Inno will remove its own files only.'
    }
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}
finally{if($null -ne $marker){$marker.Dispose()};if($null -ne $hklm){$hklm.Dispose()}}
