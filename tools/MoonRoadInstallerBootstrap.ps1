# Loaded from verified embedded bytes by the outer Inno setup. No repo execution.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SourceRoot,[Parameter(Mandatory)][string]$Destination,[Parameter(Mandatory)][string]$ManifestHash,[Parameter(Mandatory)][string]$StageAlias,[Parameter(Mandatory)][string]$StageHash,[ValidateSet('yes','no')][string]$DesktopShortcut='no',[Parameter(Mandatory)][ValidateSet('clean','migration','update')][string]$ExpectedMode)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
function Need([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Hash([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function HashBytes([byte[]]$Bytes){$h=[Security.Cryptography.SHA256]::Create();try{[BitConverter]::ToString($h.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
# Collect the whole protected staging tree, validating every ACL without following links.
# Used for read-only orphan inspection and for completed-stage retirement.
function Get-MrCompletedStageItems([string]$Root,[string]$ReaderSid=''){
    Assert-MrExistingRuntimeObject $Root $true $ReaderSid
    foreach($child in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop)){
        Assert-MrExistingRuntimeObject $child.FullName $child.PSIsContainer $ReaderSid
        if($child.PSIsContainer){Get-MrCompletedStageItems $child.FullName $ReaderSid}else{$child.FullName}
    }
    $Root
}
# Recovery is restricted to interrupted clean-install staging. The previous
# package is never executed, parsed as an authority, or recursively deleted.
# A protected, same-volume rename frees only the staging namespace.
function Get-MrInterruptedStageEntries([object[]]$Entries){
    foreach($entry in $Entries){
        Need ($entry.PSIsContainer -and !($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Pending runtime is not a plain directory; preserve evidence.'
        if($entry.Name -cmatch '^(?:machine|user)-history-[0-9a-f]{32}$'){continue}
        Need ($entry.Name -ceq 'machine' -or $entry.Name -cmatch '^user-[0-9a-f]{32}$') 'Unrecognized runtime; preserve evidence.'
        $entry
    }
}
function Move-MrInterruptedStageDirectory([string]$Source,[string]$Target){
    [IO.Directory]::Move($Source,$Target)
}
function Repair-MrInterruptedCleanStage([string]$Pf,[string]$Sid,[string]$Destination,[string]$ExpectedMode){
    $system=Join-Path $Pf 'MoonRoad-System'
    $runtime=Join-Path $system 'Runtime'
    if(!(Test-Path -LiteralPath $runtime)){return}
    Assert-MrSystemContainerAcl $system
    Assert-MrSystemContainerAcl $runtime
    $pending=@(Get-MrInterruptedStageEntries @(Get-ChildItem -LiteralPath $runtime -Force -ErrorAction Stop))
    if(!$pending.Count){return}
    # A prior transaction or registered installation requires its own recovery.
    Need ($ExpectedMode -ceq 'clean') 'Existing runtime requires transaction recovery; preserve evidence.'
    $base=Join-Path $system 'Installer'
    if(Test-Path -LiteralPath $base){
        Assert-MrExistingRuntimeRoot $base
        $lockPath=Join-Path $base 'transaction.lock'
        Assert-MrExistingRuntimeFile $lockPath
        Need (@(Get-ChildItem -LiteralPath $base -Force -ErrorAction Stop | Where-Object {$_.Name -cne 'transaction.lock'}).Count -eq 0) 'Coordinator evidence exists; preserve runtime.'
        # Independently exclude a surviving coordinator holding its journal lock.
        $journalLock=[IO.File]::Open($lockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    }else{$journalLock=$null}
    try{
        $registration='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
        Need (!(Test-Path -LiteralPath $registration)) 'Registered installation exists; preserve runtime.'
        Need (!(Test-Path -LiteralPath $Destination)) 'Application destination exists; preserve runtime.'
        Need (!(Test-Path -LiteralPath (Join-Path $system 'Service'))) 'Service files exist; preserve runtime.'
        $uninstall=Join-Path $system 'Uninstall'
        if(Test-Path -LiteralPath $uninstall){
            Assert-MrSystemContainerAcl $uninstall
            Need (@(Get-ChildItem -LiteralPath $uninstall -Force -ErrorAction Stop).Count -eq 0) 'Uninstaller evidence exists; preserve runtime.'
        }
        Need (@(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object {$_.Name -ieq 'MoonRoad.Service' -or ([string]$_.PathName).IndexOf($runtime,[StringComparison]::OrdinalIgnoreCase) -ge 0}).Count -eq 0) 'Existing service references runtime; preserve evidence.'
        Need (@(Get-ScheduledTask -ErrorAction Stop | Where-Object {$_.TaskName -like 'MoonRoad-*'}).Count -eq 0) 'MoonRoad task exists; preserve runtime.'
        Need (@(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {$_.ProcessId -ne $PID -and ($_.Name -in @('MoonRoad.OriginalUserLauncher.exe','MoonRoad.Service.exe','MoonRoad-AppPayload.exe','MoonRoad-RemovalPayload.exe') -or ([string]$_.ExecutablePath).IndexOf($runtime,[StringComparison]::OrdinalIgnoreCase) -ge 0 -or ([string]$_.CommandLine).IndexOf($runtime,[StringComparison]::OrdinalIgnoreCase) -ge 0)}).Count -eq 0) 'A previous runtime process remains; preserve evidence.'
        # Validate all candidates, including descendants, before the first move.
        # Old user staging must belong to this interactive user. No file contents
        # are trusted, and no directory junction or symbolic link is followed.
        $moves=@(foreach($entry in $pending){
            $reader=if($entry.Name -ceq 'machine'){''}else{$Sid}
            $prefix=if($entry.Name -ceq 'machine'){'machine-history-'}else{'user-history-'}
            $source=Join-Path $runtime $entry.Name
            Need ($entry.FullName -ieq $source) 'Unexpected runtime path.'
            $null=@(Get-MrCompletedStageItems $source $reader)
            # New independent archive ID: not a claim that the old transaction
            # committed or rolled back; retirement requires matching journal proof.
            $target=Join-Path $runtime ($prefix+[Guid]::NewGuid().ToString('N'))
            Need (!(Test-Path -LiteralPath $target)) 'Runtime archive path exists.'
            [pscustomobject]@{Source=$source;Target=$target;Reader=$reader}
        })
        foreach($move in $moves){
            Assert-MrSystemContainerAcl $runtime
            Assert-MrExistingRuntimeObject $move.Source $true $move.Reader
            Need (!(Test-Path -LiteralPath $move.Target)) 'Runtime archive path exists.'
            Move-MrInterruptedStageDirectory $move.Source $move.Target
            Assert-MrExistingRuntimeObject $move.Target $true $move.Reader
            Need (!(Test-Path -LiteralPath $move.Source)) 'Interrupted runtime was not archived.'
            Write-Host ('MoonRoad: interrupted clean stage archived: '+$move.Target)
        }
    }finally{if($null -ne $journalLock){$journalLock.Dispose()}}
}
$operation=$null
try{
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    Need ($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Elevated Windows PowerShell required.'
    Need ($ManifestHash -cmatch '^[0-9a-f]{64}$' -and $StageHash -cmatch '^[0-9a-f]{64}$' -and $StageAlias -cmatch '^mr-[0-9]{6}\.bin$') 'Missing compiled pins.'
    Need ($Destination -match '^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*MoonRoad$' -and $Destination.Length -le 180) 'Invalid destination.'
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId;$shell=Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    Need ($session -ne 0) 'Interactive session required.'
    $owners=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Where-Object ExecutablePath -ieq $shell | ForEach-Object {$r=Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid;Need ($r.ReturnValue -eq 0) 'Cannot identify shell SID.';$r.Sid} | Sort-Object -Unique)
    Need ($owners.Count -eq 1 -and $owners[0] -cmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$') 'Exactly one interactive shell owner required.'
    $sid=$owners[0];$pf=[Environment]::GetFolderPath('ProgramFiles');$machine=Join-Path $pf 'MoonRoad-System\Runtime\machine';$base=Join-Path $pf 'MoonRoad-System\Installer';$active=Join-Path $base 'active'
    Need (@(Get-Process -Name NovaLink,MoonRoad,MoonRoad-AppPayload,MoonRoad-RemovalPayload -ErrorAction SilentlyContinue).Count -eq 0) 'Disconnect VPN and close both clients through tray.'
    $stageBytes=[IO.File]::ReadAllBytes((Join-Path $SourceRoot $StageAlias));Need ((HashBytes $stageBytes) -ceq $StageHash) 'Staging implementation differs from compiled digest.'
    . ([scriptblock]::Create([Text.UTF8Encoding]::new($false,$true).GetString($stageBytes)))
    $operation=Enter-MrSystemOperation
    # Only a rejection of the first, read-only path guard may produce 73.
    # The outer Inno shell translates it to 43; never derive it from a GUI probe.
    try{Assert-MrNativeProgramFiles $pf}catch{
        $message=$_.Exception.Message
        if($message.StartsWith('Untrusted Program Files modification rights.',[StringComparison]::Ordinal) -or $message.StartsWith('Untrusted Program Files ancestor:',[StringComparison]::Ordinal) -or $message.StartsWith('Unsupported Program Files ACL:',[StringComparison]::Ordinal)){
            Write-Error ('MoonRoad: protected path rejected before staging: '+$message) -ErrorAction Continue
            exit 73
        }
        throw
    }
    Assert-MrNoFlatLayout $pf
    $system=Join-Path $pf 'MoonRoad-System'
    if(Test-Path -LiteralPath $system){Assert-MrSystemContainerAcl $system}
    # Fail before creating any new runtime directories when the existing
    # coordinator has lost its protected ACL. Do not repair or adopt it.
    if(Test-Path -LiteralPath $base){
        try{Assert-MrExistingRuntimeRoot $base}catch{throw ('Protected coordinator preflight failed ['+$base+']: '+$_.Exception.Message)}
        $lockPath=Join-Path $base 'transaction.lock'
        try{Assert-MrExistingRuntimeFile $lockPath}catch{throw ('Protected coordinator preflight failed ['+$lockPath+']: '+$_.Exception.Message)}
    }
    $recover=Test-Path -LiteralPath $active
    Need (!$recover) 'Pending transaction requires recovery with its original package. New setup did not change it.'
    Repair-MrInterruptedCleanStage -Pf $pf -Sid $sid -Destination $Destination -ExpectedMode $ExpectedMode
    Initialize-MrUnifiedContainers $pf
    if($recover){
        # Never load an existing protected executable before validating the
        # runtime and its pinned worker bytes against this compiled package.
        Assert-MrExistingRuntimeRoot $machine
        Assert-MrExistingRuntimeRoot $base
        Assert-MrExistingRuntimeRoot $active
        $planFile=Join-Path $active 'plan.json';Assert-MrExistingRuntimeFile $planFile
        $p=Get-Content -LiteralPath $planFile -Raw | ConvertFrom-Json
        Need ($p.id -cmatch '^[0-9a-f]{32}$' -and $p.service.sid -ceq $sid -and $p.payloadManifestHash -ceq $ManifestHash) 'Pending transaction requires the original setup package and user.'
        $id=$p.id
        $mf=Join-Path $machine 'MoonRoadPayloadManifest.json';Assert-MrExistingRuntimeFile $mf;Need ((Hash $mf) -ceq $ManifestHash) 'Existing manifest differs.'
        $m=Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json
        foreach($r in $m.files | Where-Object group -ceq 'worker'){$f=Join-Path $machine $r.relative;Assert-MrExistingRuntimeFile $f;Need ((Hash $f) -ceq $r.sha256) 'Existing worker differs.'}
        $user=Join-Path $pf ('MoonRoad-System\Runtime\user-'+$id);Assert-MrExistingUserRuntime -Root $user -Sid $sid -Manifest $m -ManifestHash $ManifestHash
    }else{
        Need (!(Test-Path -LiteralPath $machine)) 'An interrupted pre-transaction stage requires manual recovery. No state was adopted.'
        $id=[Guid]::NewGuid().ToString('N');$stage=Initialize-MrInstallerRuntime -SourceRoot $SourceRoot -ManifestPath (Join-Path $SourceRoot 'MoonRoadPayloadManifest.json') -ManifestHash $ManifestHash -Id $id -OriginalSid $sid
        $user=$stage.user
    }
    $ps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe';$hostPath=Join-Path $machine 'Invoke-MoonRoadInstallerHost.ps1'
    $args=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$hostPath,'-Id',$id,'-Sid',$sid,'-ManifestHash',$ManifestHash,'-Destination',$Destination,'-DesktopShortcut',$DesktopShortcut,'-ExpectedMode',$ExpectedMode);if($recover){$args+='-Recover'}
    & $ps @args | Out-Host;$code=$LASTEXITCODE
    # 73 is reserved for the bootstrap preflight, never a downstream result.
    if($code -notin @(0,1,2)){throw ('Unexpected protected installer host exit: '+$code)}
    # Keep evidence for pending/failed operations; only archive the runtime
    # when the protected transaction reached a terminal state or no state began.
    if(!(Test-Path -LiteralPath $active)){
        Assert-MrExistingRuntimeRoot $machine
        $task=Get-ScheduledTask -TaskName ('MoonRoad-InstallerUser-'+$id) -ErrorAction SilentlyContinue
        Need ($null -eq $task) 'Original-user task remains; preserve runtime.'
        $machineHistory=Join-Path $pf ('MoonRoad-System\Runtime\machine-history-'+$id);$userHistory=Join-Path $pf ('MoonRoad-System\Runtime\user-history-'+$id)
        Need (!(Test-Path -LiteralPath $machineHistory) -and !(Test-Path -LiteralPath $userHistory)) 'Runtime archive already exists.'
        $retirementLoaded=$false
        if($code -in @(0,2)){
            try{
                $manifestFile=Join-Path $machine 'MoonRoadPayloadManifest.json';Assert-MrExistingRuntimeFile $manifestFile
                Need ((Hash $manifestFile) -ceq $ManifestHash) 'Retirement manifest differs.'
                $retirementManifest=Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json
                foreach($name in @('MoonRoadRuntimeRetirement.psm1','MoonRoadProtectedInstallJournal.psm1')){
                    $path=Join-Path $machine $name;Assert-MrExistingRuntimeFile $path
                    $record=@($retirementManifest.files | Where-Object {$_.group -ceq 'worker' -and $_.relative -ceq $name})
                    Need ($record.Count -eq 1 -and (Hash $path) -ceq $record[0].sha256) 'Retirement worker differs.'
                }
                Import-Module (Join-Path $machine 'MoonRoadRuntimeRetirement.psm1') -ErrorAction Stop
                $retirementLoaded=$true
            }catch{Write-Warning 'MoonRoad: historical runtime cleanup unavailable.'}
        }
        [IO.Directory]::Move($user,$userHistory);[IO.Directory]::Move($machine,$machineHistory)
        if($code -in @(0,2) -and $retirementLoaded){
            try{Invoke-MrRuntimeRetirement}catch{Write-Warning ('MoonRoad: historical runtime cleanup incomplete: '+$_.Exception.Message)}
            if($code -eq 0){try{Invoke-MrSupersededUninstallerRetirement -CurrentId $id -Sid $sid}catch{Write-Warning ('MoonRoad: predecessor uninstaller retained: '+$_.Exception.Message)}}
        }elseif($code -eq 0){
            try{
                # Preserve the protected coordinator journal and ownership receipts.
                # Old archives and failed operations are deliberately not touched.
                $userItems=@(Get-MrCompletedStageItems $userHistory $sid)
                $machineItems=@(Get-MrCompletedStageItems $machineHistory)
                foreach($entry in (@($userItems)+@($machineItems))){
                    $item=Get-Item -LiteralPath $entry -Force -ErrorAction Stop
                    $reader=if($entry -ieq $userHistory -or $entry.StartsWith($userHistory+'\',[StringComparison]::OrdinalIgnoreCase)){$sid}else{''}
                    Assert-MrExistingRuntimeObject $entry $item.PSIsContainer $reader
                    if($item.PSIsContainer){[IO.Directory]::Delete($entry,$false)}else{[IO.File]::Delete($entry)}
                }
                Write-Host 'MoonRoad: completed temporary runtime removed.'
            }catch{Write-Warning 'MoonRoad installed; temporary runtime cleanup incomplete. Protected evidence retained.'}
        }
    }
    if($code -eq 2 -and (Test-Path -LiteralPath $active)){throw 'Rollback remains active; cannot confirm completion.'}
    if($code -in @(0,2) -and !(Test-Path -LiteralPath $active)){
        $runtime=Join-Path $pf 'MoonRoad-System\Runtime'
        try{Assert-MrSystemContainerAcl $runtime;if(@(Get-ChildItem -LiteralPath $runtime -Force -ErrorAction Stop).Count -eq 0){[IO.Directory]::Delete($runtime,$false)}}catch{Write-Warning ('MoonRoad: temporary container retained: '+$_.Exception.Message)}
    }
    exit $code
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}finally{if($null -ne $operation){$operation.ReleaseMutex();$operation.Dispose()}}
