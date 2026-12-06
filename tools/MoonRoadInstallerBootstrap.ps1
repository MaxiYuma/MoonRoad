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
# Only used on the two freshly staged, protected runtime trees after commit.
# Collect the whole tree and validate every ACL before any deletion; never follow links.
function Get-MrCompletedStageItems([string]$Root,[string]$ReaderSid=''){
    Assert-MrExistingRuntimeObject $Root $true $ReaderSid
    foreach($child in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop)){
        Assert-MrExistingRuntimeObject $child.FullName $child.PSIsContainer $ReaderSid
        if($child.PSIsContainer){Get-MrCompletedStageItems $child.FullName $ReaderSid}else{$child.FullName}
    }
    $Root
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
    Assert-MrNativeProgramFiles $pf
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
