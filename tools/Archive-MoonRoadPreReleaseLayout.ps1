# Operator-only transition after the ORIGINAL registered uninstaller has finished.
# Default is inspection only. -Archive moves terminal pre-release evidence, not
# active installation state; it never deletes evidence or changes AppData/SCM.
[CmdletBinding()]param([switch]$Archive)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
$env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
function Need([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Assert-PlainTree([string]$Path){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Need (!($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Legacy evidence contains a reparse point.'
    $a=Get-Acl -LiteralPath $Path -ErrorAction Stop
    Need ($a.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @('S-1-5-18','S-1-5-32-544')) 'Untrusted legacy evidence owner.'
    $rules=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]));Need ($rules.Count -gt 0) 'Missing legacy evidence ACL.'
    foreach($x in $rules){
        Need ($x.AccessControlType -eq 'Allow') 'Unexpected legacy evidence ACL.'
        if($x.IdentityReference.Value -notin @('S-1-5-18','S-1-5-32-544')){Need (([int]$x.FileSystemRights -band (-bnot 0x1200a9)) -eq 0) 'Legacy evidence is writable by an untrusted SID.'}
    }
    if($i.PSIsContainer){foreach($c in Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop){Assert-PlainTree $c.FullName}}
}
function New-PrivateDir([string]$Path){
    Need (!(Test-Path -LiteralPath $Path)) 'Private destination already exists.'
    $a=[Security.AccessControl.DirectorySecurity]::new();$a.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
    [void][IO.Directory]::CreateDirectory($Path,$a);Assert-MrProtectedObject $Path $true
}
function Assert-Offline {
    Need (!(Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1')) 'Use the original registered uninstaller first; retain user settings.'
    Need (@(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object Name -in @('MoonRoad.Service','NovaLink.Service')).Count -eq 0) 'A product service is still registered.'
    Need (@(Get-ScheduledTask -ErrorAction Stop | Where-Object TaskName -match '^(MoonRoad|NovaLink)-(InstallerUser|RemovalUser|RemoveData)-').Count -eq 0) 'Product scheduled task remains.'
    foreach($p in Get-CimInstance Win32_Process -ErrorAction Stop){
        if($p.ProcessId -eq $PID){continue}
        Need ($p.Name -notmatch '^(?:MoonRoad(?:[._-].*)?|NovaLink(?:[._-].*)?|moonroad_setup)\.(?:exe|tmp)$') 'Close all old setup, client and removal processes.'
        foreach($v in @($p.ExecutablePath,$p.CommandLine)){if($v){Need ($v -notmatch 'MoonRoad-(?:InstallCoordinator|Installer(?:User)?Runtime|RemovalUserRuntime|Uninstall-[0-9a-f]{32})[\\/]') 'A process still references the flat layout.'}}
    }
}
$operation=$null;$oldLock=$null
try{
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Need ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -ceq 'Desktop') 'Elevated Windows PowerShell 5.1 x64 required.'
    $stage=Join-Path $PSScriptRoot 'MoonRoadRuntimeStage.ps1';$journal=Join-Path $PSScriptRoot 'MoonRoadProtectedInstallJournal.psm1'
    Need ((Get-FileHash -LiteralPath $stage -Algorithm SHA256).Hash -ieq '895c23f578caaf08e05c8b2abacd80abb1ecd94a24417f16c581a426b25c3b2a' -and (Get-FileHash -LiteralPath $journal -Algorithm SHA256).Hash -ieq '4e256d20782e30516db5efb04fc58159234ec9276e71dc34a2b7dd01a0da3054') 'Transition helper source hash differs.'
    . $stage
    Import-Module $journal -Force -ErrorAction Stop
    $operation=Enter-MrSystemOperation
    $pf=[Environment]::GetFolderPath('ProgramFiles');Assert-MrNativeProgramFiles $pf
    Assert-Offline
    $old=Join-Path $pf 'MoonRoad-InstallCoordinator';$root=Join-Path $pf 'MoonRoad-System'
    Need (!(Test-Path -LiteralPath $root)) 'Unified root already exists; preserve both layouts for review.'
    $legacy=@(Get-ChildItem -LiteralPath $pf -Force -ErrorAction Stop | Where-Object Name -match '^MoonRoad-(?:Service(?:$|-stage-|-previous-)|InstallCoordinator$|Installer(?:User)?Runtime(?:$|-)|Uninstall(?:Rejected)?-|RemovalUserRuntime-|RecoveryEvidence-|InstallService$|MigrationTrial$)')
    foreach($e in $legacy){Need ($e.PSIsContainer -and ($e.Name -ceq 'MoonRoad-InstallCoordinator' -or $e.Name -cmatch '^MoonRoad-RecoveryEvidence-[0-9a-f]{32}$')) ('Pending or unsupported legacy object: '+$e.Name);Assert-PlainTree $e.FullName}
    if(!$legacy.Count){Write-Host 'PASS: NO FLAT LAYOUT EVIDENCE (no change)';exit 0}
    Need (Test-Path -LiteralPath $old) 'Legacy coordinator missing; preserve evidence.'
    Assert-MrProtectedObject $old $true
    Need (!(Test-Path -LiteralPath (Join-Path $old 'active'))) 'Legacy transaction is active.'
    Need (!(Test-Path -LiteralPath (Join-Path $pf 'MoonRoad-ServiceCoordinator\active'))) 'Developer transaction is active.'
    $oldLockPath=Join-Path $old 'transaction.lock';Assert-MrProtectedObject $oldLockPath $false
    # Deny competing readers/writers; allow a same-volume directory rename.
    $oldLock=[IO.File]::Open($oldLockPath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::Delete)
    $histories=@(Get-ChildItem -LiteralPath $old -Directory -Force -ErrorAction Stop | Where-Object Name -cmatch '^history-[0-9a-f]{32}$')
    Need ($histories.Count -gt 0) 'No terminal legacy history.'
    foreach($h in $histories){
        Assert-MrProtectedObject $h.FullName $true
        $id=$h.Name.Substring(8);$p=Join-Path $h.FullName 'plan.json';Assert-MrProtectedObject $p $false
        $s=Read-MrProtectedJournal (Join-Path $h.FullName 'journal');$plan=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
        Need ($s.id -ceq $id -and $plan.id -ceq $id -and $s.status -cin @('finalized-committed','finalized-rolled-back') -and (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $s.planHash) 'Legacy history is not terminal and bound.'
    }
    $legacy | Select-Object Name,FullName | Format-Table -AutoSize
    if(!$Archive){Write-Host 'PASS: LEGACY ARCHIVE PREFLIGHT (no change)';exit 0}
    Assert-Offline
    Ensure-MrSystemContainer $root
    $base=Join-Path $root 'Installer';New-PrivateDir $base
    $evidence=Join-Path $base 'LegacyEvidence';New-PrivateDir $evidence
    $lock=Join-Path $base 'transaction.lock';$a=[Security.AccessControl.FileSecurity]::new();$a.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)')
    $f=[IO.FileStream]::new($lock,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$a);try{$f.Flush($true)}finally{$f.Dispose()}
    Assert-MrProtectedObject $lock $false
    # No legacy receipt becomes a live receipt of the new coordinator.
    foreach($e in @($legacy | Sort-Object @{Expression={if($_.Name -ceq 'MoonRoad-InstallCoordinator'){1}else{0}}})){
        Assert-PlainTree $e.FullName
        $target=Join-Path $evidence $e.Name;Need (!(Test-Path -LiteralPath $target)) 'Archive target already exists.'
        [IO.Directory]::Move($e.FullName,$target);Assert-PlainTree $target
        Write-Host ('ARCHIVED: '+$e.Name)
    }
    Assert-MrNoFlatLayout $pf
    Write-Host 'PASS: LEGACY TERMINAL EVIDENCE ARCHIVED (not imported; no data deleted)'
}catch{Write-Host ("EXCEPTION: "+$_.Exception.GetType().FullName);Write-Host $_.InvocationInfo.PositionMessage;Write-Host $_.ScriptStackTrace;Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}finally{if($null -ne $oldLock){$oldLock.Dispose()};if($null -ne $operation){$operation.ReleaseMutex();$operation.Dispose()}}
