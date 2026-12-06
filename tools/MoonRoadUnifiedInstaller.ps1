# MR-09 development source. Trusted host integration only; not a standalone CLI.
# The host must implement durable application publication and authenticated original-user dispatch.
# No live invocation on dot-source. No setup gate is enabled by this source.
if($MyInvocation.InvocationName -ne '.'){throw 'Load from the protected installer host only.'}
$script:mrUnifiedRoot=$PSScriptRoot
function Invoke-MrUnifiedInstaller {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$PlanJson,
        [Parameter(Mandatory)][string]$PlanHash,
        [Parameter(Mandatory)][scriptblock]$PayloadHost,
        [Parameter(Mandatory)][scriptblock]$OriginalUserHost,
        [switch]$Recover
    )
    Set-StrictMode -Version Latest
    $ErrorActionPreference='Stop'
    $i=[Security.Principal.WindowsIdentity]::GetCurrent()
    $a=[Security.Principal.WindowsPrincipal]::new($i)
    if(!$a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Protected Windows PowerShell 5.1 x64 host required.'}
    # The caller is trusted executable code, not a command line or a pipe peer.
    # Require the fixed, already staged library tree before any callback runs.
    $root=$script:mrUnifiedRoot
    $pf=[Environment]::GetFolderPath('ProgramFiles')
    $expectedRoot=Join-Path $pf 'MoonRoad-System\Runtime\machine'
    if($root -ine $expectedRoot){throw 'Unexpected installer runtime directory.'}
    # The authenticated bootstrap must establish the ACL and verify pins BEFORE loading this script.
    Import-Module (Join-Path $root 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
    Assert-MrProtectedObject $root $true
    foreach($n in @('MoonRoadUnifiedInstaller.ps1','MoonRoadProtectedInstallJournal.psm1','MoonRoadProtectedInstallCoordinator.psm1','MoonRoadRegistrationParticipant.psm1','MoonRoadPermanentService.ps1','Install-MoonRoadServiceParticipant.ps1','MoonRoadPayloadManifest.psm1')){Assert-MrProtectedObject (Join-Path $root $n) $false}
    Import-Module (Join-Path $root 'MoonRoadProtectedInstallCoordinator.psm1') -ErrorAction Stop
    Import-Module (Join-Path $root 'MoonRoadRegistrationParticipant.psm1') -ErrorAction Stop
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.UTF8Encoding]::new($false,$true).GetBytes($PlanJson))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
    if($digest -cne $PlanHash){throw 'Unexpected plan digest.'}
    $p=ConvertFrom-Json -InputObject $PlanJson
    if($p.version -ne 1 -or $p.id -cnotmatch '^[0-9a-f]{32}$' -or $p.mode -cnotin @('migration','clean','update')){throw 'Unexpected unified plan.'}
    if($p.service.newHash -cnotmatch '^[0-9a-f]{64}$' -or $p.bridgeHash -cnotmatch '^[0-9a-f]{64}$' -or $p.service.sid -notmatch '^S-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)$'){throw 'Invalid service/bridge identity.'}
    # Service participant expects service/core/bridge layout. The bootstrap stages
    # it in the fixed protected runtime directory, not the user-selected app root.
    $bundle=Join-Path $root 'bundle'
    Assert-MrProtectedObject $bundle $true
    # Use a fixed transaction-specific channel identity, not peer-selected paths.
    . (Join-Path $root 'Install-MoonRoadServiceParticipant.ps1') -Mode Library -Bundle $bundle -ServiceHash $p.service.newHash -BridgeHash $p.bridgeHash -PipeId $p.id
    . (Join-Path $root 'MoonRoadPermanentService.ps1')
    # Contract: every dispatch either completes durably and returns exactly True,
    # or throws. No host error/status strings are interpreted as success.
    # Payload receipt is the exception: a trusted immutable record containing
    # uninstall exe path and SHA256, checked against protected publication evidence.
    $callHost={param([scriptblock]$HostCall,[string]$Operation,[string]$Json,[string]$Journal)
        $answer=@(& $HostCall $Operation $Json $Journal)
        if($answer.Count -ne 1 -or $answer[0] -isnot [bool] -or !$answer[0]){throw ('Participant did not acknowledge '+$Operation)}
    }
    # Narrow recovery of the observed MR-14 idle-state error. Called only
    # under the protected coordinator's transaction lock. No adapter, route,
    # DNS, process or SCM configuration is removed or forcibly changed.
    $restartLegacyIdle={
        if($Recover -or $p.mode -cne 'update' -or $p.service.legacyHash -cne 'f54b6496df5944b98574698a38e5424e8759e65a3f1b378d4a801d737f3ac7a6'){throw 'MR_LEGACY_RECOVERY_NOT_ALLOWED'}
        $c=[pscustomobject]@{plan=$p;service=$p.service}
        $guard={
            Assert-MrNativeServiceNetwork $c
            Assert-MrNativeServiceLayout $newRoot $p.service.legacyHash $true
            # More conservative than ordinary installation: even hidden or
            # disabled branded adapters must be absent before forgetting state.
            Require (@(Get-NetAdapter -IncludeHidden | Where-Object Name -match '^(MoonRoad|NovaLink)').Count -eq 0) 'MR_LEGACY_RECOVERY_ADAPTER'
            Require (@(Get-NetRoute -PolicyStore ActiveStore | Where-Object InterfaceAlias -match '^(MoonRoad|NovaLink)').Count -eq 0) 'MR_LEGACY_RECOVERY_ROUTE'
            Require (@(Get-NetIPAddress -PolicyStore ActiveStore | Where-Object InterfaceAlias -match '^(MoonRoad|NovaLink)').Count -eq 0) 'MR_LEGACY_RECOVERY_ADDRESS'
            Require (@(Get-DnsClientServerAddress | Where-Object {$_.InterfaceAlias -match '^(MoonRoad|NovaLink)' -and @($_.ServerAddresses).Count -gt 0}).Count -eq 0) 'MR_LEGACY_RECOVERY_DNS'
            $row=Get-ServiceRow $newName;Assert-Identity $row $newExe $p.service.sid 'Auto'
            return $row
        }
        $row=& $guard
        Require ($row.State -ceq 'Running' -and $row.ProcessId -gt 0 -and $row.ExitCode -eq 0) 'MR_LEGACY_RECOVERY_SERVICE_STATE'
        $pidBefore=$row.ProcessId
        $proc=Get-CimInstance Win32_Process -Filter ('ProcessId='+$pidBefore)
        Require ($null -ne $proc -and $proc.ExecutablePath -ieq $newExe) 'MR_LEGACY_RECOVERY_PROCESS_IDENTITY'
        $children=@(Get-CimInstance Win32_Process -Filter ('ParentProcessId='+$pidBefore))
        Require ($children.Count -eq 0) 'MR_LEGACY_RECOVERY_CHILD_PROCESS'
        $svc=Get-Service -Name $newName -ErrorAction Stop
        try{
            Require ($svc.CanStop -and @($svc.DependentServices | Where-Object Status -ne 'Stopped').Count -eq 0) 'MR_LEGACY_RECOVERY_DEPENDENTS'
            $row=& $guard
            Require ($row.State -ceq 'Running' -and $row.ProcessId -eq $pidBefore) 'MR_LEGACY_RECOVERY_CHANGED'
            Require (@(Get-CimInstance Win32_Process -Filter ('ParentProcessId='+$pidBefore)).Count -eq 0) 'MR_LEGACY_RECOVERY_CHILD_PROCESS'
            Write-Host 'MR-15C4: attempting one guarded legacy idle service restart.'
            $svc.Stop()
            $svc.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Stopped,[TimeSpan]::FromSeconds(45))
            $row=& $guard
            # The old service reports its stale ERROR_DUP_NAME on shutdown.
            # No other stop error is accepted.
            Require ($row.State -ceq 'Stopped' -and $row.ExitCode -in @(0,52)) 'MR_LEGACY_RECOVERY_STOP_FAILED'
            $svc.Start()
            $svc.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Running,[TimeSpan]::FromSeconds(45))
            Assert-MrNativeServiceRunning $c $p.service.legacyHash
            Write-Host 'MR-15C4: legacy service restarted; authenticated preflight must now pass.'
        }finally{$svc.Dispose()}
    }
    $ipc={param([string]$Sid)
        if($Sid -cne $p.service.sid){throw 'Service IPC owner differs from protected plan.'}
        & $callHost $OriginalUserHost 'verify-service-ipc' $PlanJson (Join-Path $pf 'MoonRoad-System\Installer\active\journal')
        return $true
    }
    $apply={param($Step,$Json,$Journal)
        switch -CaseSensitive ($Step){
            'backup' {
                Save-MrRegistrationBefore $Json $Journal
                & $callHost $PayloadHost 'backup' $Json $Journal
                try{& $callHost $OriginalUserHost 'preflight' $Json $Journal}
                catch{
                    if($Recover -or $p.mode -cne 'update' -or $p.service.legacyHash -cne 'f54b6496df5944b98574698a38e5424e8759e65a3f1b378d4a801d737f3ac7a6' -or $_.Exception.Message -cne 'Original-user operation failed: preflight [MR_STATUS_DUP_NAME]'){throw}
                    & $restartLegacyIdle
                    # Always re-run the full authenticated STATUS/OWNER/READY
                    # and data preflight. Do not retry recovery recursively.
                    & $callHost $OriginalUserHost 'preflight' $Json $Journal
                }
                if($p.placement -ceq 'limited'){& $callHost $OriginalUserHost 'preflight-app' $Json $Journal}
            }
            'payload' {if($p.placement -ceq 'limited'){& $callHost $OriginalUserHost 'publish-app' $Json $Journal};& $callHost $PayloadHost 'publish' $Json $Journal}
            'data' {
                if($p.mode -ceq 'migration'){
                    & $callHost $OriginalUserHost 'prepare-data' $Json $Journal
                    & $callHost $OriginalUserHost 'publish-data' $Json $Journal
                }else{& $callHost $OriginalUserHost 'preserve-data' $Json $Journal}
            }
            'service' {Apply-MrPermanentService $Json $Journal $ipc}
            'registration' {
                if($p.placement -ceq 'limited'){& $callHost $OriginalUserHost 'verify-app' $Json $Journal}
                & $callHost $PayloadHost 'verify' $Json $Journal
                $r=@(& $PayloadHost 'registration-receipt' $Json $Journal)
                if($r.Count -ne 1 -or $r[0].sha256 -cnotmatch '^[0-9a-f]{64}$' -or [string]::IsNullOrWhiteSpace([string]$r[0].path)){throw 'Invalid protected uninstall receipt.'}
                Publish-MrRegistration $Json $Journal $r[0].path $r[0].sha256
            }
            'verify' {
                if($p.placement -ceq 'limited'){& $callHost $OriginalUserHost 'verify-app' $Json $Journal}
                & $callHost $PayloadHost 'verify' $Json $Journal
                & $callHost $OriginalUserHost 'verify-data' $Json $Journal
                Confirm-MrPermanentService $Json $Journal
                Confirm-MrRegistration $Json $Journal
                & $callHost $OriginalUserHost 'verify-service-ipc' $Json $Journal
            }
            default {throw 'Unknown apply step.'}
        }
    }
    $undo={param($Step,$Json,$Journal)
        switch -CaseSensitive ($Step){
            'verify' {} # read-only verification
            'registration' {Undo-MrRegistration $Json $Journal}
            'service' {Undo-MrPermanentService $Json $Journal}
            'data' {if($p.mode -ceq 'migration'){& $callHost $OriginalUserHost 'undo-data' $Json $Journal}}
            'payload' {& $callHost $PayloadHost 'undo' $Json $Journal;if($p.placement -ceq 'limited'){& $callHost $OriginalUserHost 'undo-app' $Json $Journal}}
            'backup' {& $callHost $PayloadHost 'undo-backup' $Json $Journal}
            default {throw 'Unknown rollback step.'}
        }
    }
    $commit={param($Json,$Journal)
        Confirm-MrRegistration $Json $Journal -Committed
        # All finalizers must be replay-safe. No rollback after this point.
        Finish-MrPermanentServiceCommit $Json $Journal
        if($p.mode -ceq 'migration'){
            & $callHost $OriginalUserHost 'finish-data-commit' $Json $Journal
            & $callHost $OriginalUserHost 'retire-legacy-app' $Json $Journal
        }
        if($p.placement -ceq 'limited'){& $callHost $OriginalUserHost 'verify-app' $Json $Journal}
        & $callHost $PayloadHost 'finish-commit' $Json $Journal
        if($p.mode -ceq 'update' -and $p.placement -ceq 'limited'){
            try{& $callHost $OriginalUserHost 'retire-app' $Json $Journal}catch{Write-Warning 'MoonRoad previous client retained: retirement incomplete.'}
        }
        # Convenience items are post-commit and cannot invalidate a working VPN.
        try{& $callHost $OriginalUserHost 'finish-shortcuts' $Json $Journal}catch{Write-Warning 'MoonRoad shortcut creation failed; installed application remains committed.'}
    }
    $rollback={param($Json,$Journal)
        $state=Read-MrProtectedJournal $Journal
        if($state.undone -ccontains 'service'){Finish-MrPermanentServiceRollback $Json $Journal}
        if($p.mode -ceq 'migration' -and $state.undone -ccontains 'data'){& $callHost $OriginalUserHost 'finish-data-rollback' $Json $Journal}
        if($state.undone -ccontains 'backup'){& $callHost $PayloadHost 'finish-rollback' $Json $Journal}
    }
    # The participant libraries are dot-sourced above in this function's scope.
    # The coordinator calls these blocks synchronously while that scope is alive.
    # Do not export them, serialize them, or accept them from the user side.
    Invoke-MrProtectedInstallCoordinator -PlanJson $PlanJson -ExpectedPlanHash $PlanHash -Apply $apply -Undo $undo -FinalizeCommit $commit -FinalizeRollback $rollback -Recover:$Recover
}

# Entry for the protected bootstrap: establish the SID-bound pipe before calling
# the coordinator. The bootstrap stages/launches the limited-user host separately.
# Keep the payload callback in trusted code; never deserialize a scriptblock.
function Invoke-MrUnifiedInstallerWithUserPipe {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$PlanJson,[Parameter(Mandatory)][string]$PlanHash,[Parameter(Mandatory)][scriptblock]$PayloadHost,[Parameter(Mandatory)][scriptblock]$LaunchOriginalUser,[switch]$Recover)
    $root=$script:mrUnifiedRoot
    Import-Module (Join-Path $root 'MoonRoadProtectedInstallJournal.psm1') -ErrorAction Stop
    Assert-MrProtectedObject $root $true
    Assert-MrProtectedObject (Join-Path $root 'MoonRoadOriginalUserTransport.psm1') $false
    Import-Module (Join-Path $root 'MoonRoadOriginalUserTransport.psm1') -ErrorAction Stop
    $p=ConvertFrom-Json -InputObject $PlanJson
    $session=New-MrOriginalUserServer -Id $p.id -Sid $p.service.sid -PlanJson $PlanJson -PlanHash $PlanHash
    try{
        # Launch must return promptly, before the client waits for the handshake.
        $ack=@(& $LaunchOriginalUser $p.id $p.service.sid)
        if($ack.Count -ne 1 -or $ack[0] -isnot [bool] -or !$ack[0]){throw 'Original-user launch not acknowledged.'}
        Connect-MrOriginalUserServer -Session $session
        $dispatch={param($op,$json,$journal) Invoke-MrOriginalUserServerOperation -Session $session -Operation $op -PlanJson $json}
        Invoke-MrUnifiedInstaller -PlanJson $PlanJson -PlanHash $PlanHash -PayloadHost $PayloadHost -OriginalUserHost $dispatch -Recover:$Recover
    }finally{try{Close-MrOriginalUserServer -Session $session}catch{Write-Warning 'Original-user transport did not close cleanly.'}}
}
