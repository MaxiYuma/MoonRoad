# MR-09 integration host. Invoked only after authenticated bootstrap stages all files.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][string]$Sid,[Parameter(Mandatory)][string]$ManifestHash,[Parameter(Mandatory)][string]$Destination,[ValidateSet('yes','no')][string]$DesktopShortcut='no',[switch]$Recover,[Parameter(Mandatory)][ValidateSet('clean','migration','update')][string]$ExpectedMode)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
function Need([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Hash([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function TextHash([string]$Text){$h=[Security.Cryptography.SHA256]::Create();try{[BitConverter]::ToString($h.ComputeHash([Text.UTF8Encoding]::new($false,$true).GetBytes($Text))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
$pf=[Environment]::GetFolderPath('ProgramFiles');$machine=Join-Path $pf 'MoonRoad-System\Runtime\machine';$user=Join-Path $pf ('MoonRoad-System\Runtime\user-'+$Id);$base=Join-Path $pf 'MoonRoad-System\Installer';$active=Join-Path $base 'active'
$task='MoonRoad-InstallerUser-'+$Id;$taskOwned=$false
try{
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Need ($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Elevated x64 Windows PowerShell required.'
    Need ($Id -cmatch '^[0-9a-f]{32}$' -and $Sid -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$' -and $ManifestHash -cmatch '^[0-9a-f]{64}$' -and $PSScriptRoot -ceq $machine) 'Unexpected host identity.'
    Import-Module (Join-Path $machine 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
    Assert-MrProtectedObject $machine $true;Assert-MrProtectedObject $PSCommandPath $false
    $manifestPath=Join-Path $machine 'MoonRoadPayloadManifest.json';Assert-MrProtectedObject $manifestPath $false
    Need ((Hash $manifestPath) -ceq $ManifestHash) 'Protected manifest differs.'
    $m=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    Import-Module (Join-Path $machine 'MoonRoadPayloadManifest.psm1') -ErrorAction Stop
    Assert-MrPayloadManifest -Root (Join-Path $machine 'payload') -Manifest $m
    foreach($r in $m.files | Where-Object group -ceq 'worker'){
        $f=Join-Path $machine $r.relative;Assert-MrProtectedObject $f $false;Need ((Hash $f) -ceq $r.sha256) 'Protected worker differs from manifest.'
    }
    Import-Module (Join-Path $machine 'MoonRoadInstallPath.psm1') -ErrorAction Stop
    $limited=Test-MrLimitedClientDestination $Destination
    $target=Assert-MrApplicationDestination -Path $Destination -LimitedClient:$limited
    function RecordHash([string]$Group,[string]$Relative){$r=@($m.files | Where-Object {$_.group -ceq $Group -and $_.relative -ceq $Relative});Need ($r.Count -eq 1) 'Missing required manifest file.';return [string]$r[0].sha256}
    # The SID is tied to the interactive shell in the calling session and to
    # the existing provisioned service where present. Never accept a pipe SID.
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    Need ($session -ne 0) 'Interactive setup session required.'
    $shell=Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    $owners=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Where-Object ExecutablePath -ieq $shell | ForEach-Object {$r=Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid;Need ($r.ReturnValue -eq 0) 'Cannot identify shell SID.';$r.Sid} | Sort-Object -Unique)
    Need ($owners.Count -eq 1 -and $owners[0] -ceq $Sid) 'Original interactive user differs.'
    Need (@(Get-Process -Name NovaLink,MoonRoad,MoonRoad-AppPayload,MoonRoad-RemovalPayload -ErrorAction SilentlyContinue).Count -eq 0) 'Disconnect VPN and close clients through tray before installation or recovery.'
    if($Recover){
        Assert-MrProtectedObject $base $true;Assert-MrProtectedObject $active $true
        $pfile=Join-Path $active 'plan.json';Assert-MrProtectedObject $pfile $false
        $json=[IO.File]::ReadAllText($pfile,[Text.UTF8Encoding]::new($false,$true));$p=ConvertFrom-Json -InputObject $json
        Need ($p.id -ceq $Id -and $p.service.sid -ceq $Sid -and $p.payloadManifestHash -ceq $ManifestHash -and $p.registration.newApp -ieq $target -and ($p.placement -ceq 'limited') -eq $limited) 'Recovery plan does not match package or user.'
    }else{
        Need (!(Test-Path -LiteralPath $active)) 'Existing transaction requires explicit recovery.'
        $key='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
        $reg=Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        $oldSvc=Get-CimInstance Win32_Service -Filter "Name='NovaLink.Service'";$newSvc=Get-CimInstance Win32_Service -Filter "Name='MoonRoad.Service'"
        $legacyApp='';$legacyHash='';$previousBridgeHash='';$previousAppId='';$previousVersion='';$previousLimited=$null;$legacyUninstaller=''
        $mode='clean'
        if($null -eq $reg){Need ($null -eq $oldSvc -and $null -eq $newSvc -and !(Test-Path -LiteralPath $target)) 'Unregistered app or service exists.'}
        elseif($reg.DisplayName -ceq 'NovaLink' -and $reg.DisplayVersion -ceq '0.9.9'){
            $mode='migration';$legacyApp=[IO.Path]::GetFullPath([string]$reg.InstallLocation).TrimEnd('\');$previousVersion='0.9.9'
            $oldCommand=[string]$reg.UninstallString
            Need ($oldCommand -imatch ('^"'+[regex]::Escape($legacyApp)+'\\unins[0-9]{3}\.exe"$')) 'Unexpected legacy uninstaller registration.'
            $legacyUninstaller=$oldCommand.Trim('"')
            Need (!(($legacyApp+'\').StartsWith($target+'\',[StringComparison]::OrdinalIgnoreCase)) -and !(($target+'\').StartsWith($legacyApp+'\',[StringComparison]::OrdinalIgnoreCase))) 'Legacy and destination directories overlap.'
            $legacyExe=Join-Path $pf 'NovaLink-Service\NovaLink.Service.exe'
            Need ($null -ne $oldSvc -and $null -eq $newSvc -and $oldSvc.PathName -ceq ('"'+$legacyExe+'" '+$Sid) -and !(Test-Path -LiteralPath $target)) 'Legacy service, user or target differs.'
            $legacyHash='f0f2ae7abb8969ebce9fac6616bb4c5078a79b034449efb0f9184137be42aa6b';Need ((Hash $legacyExe) -ceq $legacyHash) 'Unsupported legacy service build.'
        }elseif($reg.DisplayName -ceq 'MoonRoad' -and $reg.DisplayVersion -cin @('1.0.0','1.0.1')){
            $mode='update';$legacyApp=[IO.Path]::GetFullPath([string]$reg.InstallLocation).TrimEnd('\');$previousVersion=[string]$reg.DisplayVersion;$newExe=Join-Path $pf 'MoonRoad-System\Service\MoonRoad.Service.exe'
            Need ($legacyApp -ceq $target -and $null -eq $oldSvc -and $null -ne $newSvc -and $newSvc.PathName -ceq ('"'+$newExe+'" '+$Sid)) 'Unsupported repair baseline.'
            Assert-MrProtectedObject $base $true;Assert-MrProtectedObject $newExe $false;$legacyHash=Hash $newExe
            $matches=@(foreach($f in Get-ChildItem -LiteralPath $base -File -Filter 'app-committed-*.json'){
                Assert-MrProtectedObject $f.FullName $false;$r=Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
                if($r.id -cnotmatch '^[0-9a-f]{32}$' -or $r.root -cne $target -or $r.serviceHash -cne $legacyHash -or $reg.UninstallString -cne ('"'+$(if($r.PSObject.Properties.Name -contains 'frontendPath'){$r.frontendPath}else{$r.path})+'"')){continue}
                $history=Join-Path $base ('history-'+$r.id);if(!(Test-Path -LiteralPath $history)){continue}
                Assert-MrProtectedObject $history $true;$state=Read-MrProtectedJournal (Join-Path $history 'journal')
                if($state.status -ceq 'finalized-committed' -and $state.id -ceq $r.id -and $state.planHash -ceq $r.planHash -and (Hash $r.path) -ceq $r.sha256){$r}
            })
            Need ($matches.Count -eq 1) 'No unique finalized application ownership receipt.';$previousAppId=$matches[0].id;$previousBridgeHash=$matches[0].bridgeHash
            $wasLimited=($matches[0].PSObject.Properties.Name -contains 'placement' -and $matches[0].placement -ceq 'limited')
            Need ($wasLimited -eq $limited) 'Previous installation uses a different placement policy.'
            if($limited){Need ($matches[0].sid -ceq $Sid -and $matches[0].marker -ceq ($matches[0].id+':'+$matches[0].planHash)) 'Previous limited receipt differs.';$previousLimited=[ordered]@{marker=$matches[0].marker;tree=@($matches[0].tree)}}
        }else{throw 'Unsupported installed version. No changes made.'}
        Need ($mode -ceq $ExpectedMode) 'Installed product changed after approval. No transaction started.'
        $placement=if($limited){'limited'}else{'protected'}
        $p=[ordered]@{version=1;id=$Id;mode=$mode;placement=$placement;previousLimited=$previousLimited;desktopShortcut=$DesktopShortcut;payloadManifestHash=$ManifestHash;bridgeHash=(RecordHash 'app' 'MoonRoad.Service.DesktopBridge.exe');previousBridgeHash=$previousBridgeHash;previousAppId=$previousAppId;service=[ordered]@{sid=$Sid;newHash=(RecordHash 'machine' 'MoonRoad.Service.exe');legacyHash=$legacyHash;legacyApp=$legacyApp};registration=[ordered]@{legacyApp=$legacyApp;newApp=$target;previousVersion=$previousVersion;legacyUninstaller=$legacyUninstaller}}
        $json=ConvertTo-Json -InputObject $p -Depth 8 -Compress
    }
    $digest=TextHash $json
    Import-Module (Join-Path $machine 'MoonRoadAppPayloadParticipant.psm1') -ErrorAction Stop
    . (Join-Path $machine 'MoonRoadUnifiedInstaller.ps1')
    $payload={param($op,$plan,$journal) Invoke-MrAppPayloadOperation -Operation $op -PlanJson $plan -JournalDirectory $journal}
    $launch={param($id,$sid)
        Need ($id -ceq $Id -and $sid -ceq $Sid) 'Task identity differs.'
        $ps=Join-Path $user 'MoonRoad.OriginalUserLauncher.exe'
        $record=@($m.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq 'MoonRoad.OriginalUserLauncher.exe'})
        Need ($record.Count -eq 1 -and (Hash $ps) -ceq $record[0].sha256) 'Original-user launcher differs.'
        $args=$Id+' '+$Sid
        $existing=Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
        if($null -ne $existing){
            Need ($Recover -and @($existing.Actions).Count -eq 1 -and $existing.Actions[0].Execute -ceq $ps -and $existing.Actions[0].Arguments -ceq $args -and $existing.Actions[0].WorkingDirectory -ceq $user -and $existing.Principal.UserId -ceq $Sid -and $existing.Principal.RunLevel -eq 'Limited' -and $existing.Principal.LogonType -eq 'Interactive') 'Unexpected existing original-user task.'
            Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $task -Confirm:$false
        }
        $action=New-ScheduledTaskAction -Execute $ps -Argument $args -WorkingDirectory $user
        $principal=New-ScheduledTaskPrincipal -UserId $Sid -LogonType Interactive -RunLevel Limited
        $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 60) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Settings $settings | Out-Null
        $script:taskOwned=$true;Start-ScheduledTask -TaskName $task;return $true
    }
    try {
        $state=Invoke-MrUnifiedInstallerWithUserPipe -PlanJson $json -PlanHash $digest -PayloadHost $payload -LaunchOriginalUser $launch -Recover:$Recover
    }catch{
        $failure=$_
        $rolledBack=$false
        try{
            Assert-MrProtectedObject $base $true
            $history=Join-Path $base ('history-'+$Id)
            Assert-MrProtectedObject $history $true
            $savedPlan=Join-Path $history 'plan.json';Assert-MrProtectedObject $savedPlan $false
            $saved=Read-MrProtectedJournal (Join-Path $history 'journal')
            $rolledBack=(!(Test-Path -LiteralPath $active) -and (Hash $savedPlan) -ceq $digest -and $saved.id -ceq $Id -and $saved.planHash -ceq $digest -and $saved.status -ceq 'finalized-rolled-back')
        }catch{$rolledBack=$false}
        # A completed filesystem journal alone does not establish that the
        # old service is running after a failed guarded restart.
        if($rolledBack -and $p.mode -ceq 'update' -and $p.service.legacyHash -ceq 'f54b6496df5944b98574698a38e5424e8759e65a3f1b378d4a801d737f3ac7a6'){
            try{
                $exe=Join-Path $pf 'MoonRoad-System\Service\MoonRoad.Service.exe'
                Assert-MrProtectedObject $exe $false
                $svc=Get-CimInstance Win32_Service -Filter "Name='MoonRoad.Service'"
                $rolledBack=($null -ne $svc -and $svc.State -ceq 'Running' -and $svc.ProcessId -gt 0 -and $svc.ExitCode -eq 0 -and $svc.StartMode -eq 'Auto' -and $svc.StartName -in @('LocalSystem','NT AUTHORITY\SYSTEM') -and $svc.PathName -ceq ('"'+$exe+'" '+$p.service.sid) -and (Hash $exe) -ceq $p.service.legacyHash)
            }catch{$rolledBack=$false}
        }
        if(!$rolledBack){throw $failure}
        Write-Warning ('MoonRoad transaction failed and was rolled back: '+$failure.Exception.Message)
        $state=$saved
    }
    Need ($state.status -cin @('finalized-committed','finalized-rolled-back')) 'Transaction not finalized.'
    Write-Host ('MoonRoad transaction: '+$state.status)
    if($state.status -ceq 'finalized-committed'){exit 0}else{exit 2}
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}finally{
    if($taskOwned){Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue;Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue}
}
