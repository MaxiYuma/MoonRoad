# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Deliberate crash injection for the isolated test binary only. Use a disposable VM.
param([Parameter(Mandatory=$true)][ValidateSet('Xray','Service')][string]$Scenario)
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run elevated.' }
$name = 'NovaLink.WS05c2c'
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c2c-Test'
$exe = Join-Path $root 'NovaLink.Service.CrashSmoke.exe'
$core = Join-Path $root 'core\xray.exe'
$state = Join-Path $root 'crash-state.log'
$log = Join-Path $root 'tun-probe.log'
function ServiceInfo { Get-CimInstance Win32_Service -Filter "Name='$name'" }
function DnsSnapshot {
    # Compare ordered DNS lists by interface index and family, without logging IPs.
    @(Get-DnsClientServerAddress -ErrorAction Stop | Where-Object {$_.ServerAddresses.Count -gt 0} | ForEach-Object { '{0}|{1}|{2}' -f $_.InterfaceIndex,$_.AddressFamily,($_.ServerAddresses -join ',') } | Sort-Object) -join "`n"
}
function Observe([string]$Mode,[string]$Luid='',[string]$Guid='') {
    if ($Luid) { if (-not $Guid) { throw 'Missing observer GUID.' }; $output = & $exe $Mode $Luid $Guid } else { $output = & $exe $Mode }
    $code = $LASTEXITCODE
    if ($Luid -or $code -ne 0) { Write-Host ($output -join ' ') }
    return ($code -eq 0)
}
# Diagnostic-only identity evidence. Never remove a device from this harness.
function CaptureTunIdentity([string]$Luid) {
    $alias = 'NovaLink-WS05c2c-TUN'
    $rows = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.Name -ieq $alias})
    if ($rows.Count -ne 1) { throw 'Expected one active test adapter in NetAdapter provider.' }
    $adapter = $rows[0]
    $guid = [guid]$adapter.InterfaceGuid
    if ($guid -eq [guid]::Empty) { throw 'Missing active test adapter GUID.' }
    $index = [uint32]$adapter.ifIndex
    $pnpId = ''
    $cim = @(Get-CimInstance Win32_NetworkAdapter -Filter "InterfaceIndex=$index" | Where-Object {$_.GUID -and ([string]$_.GUID).Trim('{}') -ieq $guid.ToString()})
    if ($cim.Count -eq 1 -and $cim[0].PNPDeviceID) { $pnpId = [string]$cim[0].PNPDeviceID }
    if ($pnpId -ine ('SWD\WINTUN\' + $guid.ToString('B'))) { throw 'Active Wintun device identity was not verified.' }
    # Exact ID is evidence, never permission to delete.
    Write-Host ("IDENTITY: luid={0} index={1} guid={2} pnp={3}" -f $Luid,$index,$guid,$pnpId)
    [pscustomobject]@{ Guid=$guid; Index=$index; PnpId=$pnpId; Alias=$alias }
}
function ReportTunIdentity($Identity,[long]$Elapsed) {
    if (-not $Identity) { return }
    try {
        $rows = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.InterfaceGuid -and ([string]$_.InterfaceGuid).Trim('{}') -ieq $Identity.Guid.ToString()})
        $state = if ($rows.Count -eq 1) { [string]$rows[0].Status } elseif ($rows.Count -eq 0) { 'not_returned' } else { 'ambiguous' }
        $pnp = 'unknown_identity'; $present = 'unknown'; $problem = 'unknown'
        if ($Identity.PnpId) {
            try {
                $devices = @(Get-PnpDevice -InstanceId $Identity.PnpId -ErrorAction Stop | Where-Object {$_.InstanceId -ieq $Identity.PnpId})
                if ($devices.Count -eq 1) { $pnp = [string]$devices[0].Status; $present = [string]$devices[0].Present; $problem = [string]$devices[0].Problem }
                elseif ($devices.Count -eq 0) { $pnp = 'not_returned' } else { $pnp = 'ambiguous' }
            } catch { $pnp = 'query_failed_or_not_returned' }
        }
        Write-Host ("IDENTITY OBSERVE: elapsed_ms={0} netadapter={1} pnp={2} pnp_present={3} pnp_problem={4}" -f $Elapsed,$state,$pnp,$present,$problem)
    } catch { Write-Host ("IDENTITY OBSERVE: elapsed_ms={0} query_failed" -f $Elapsed) }
}
function OwnedProcess([uint32]$Id,[string]$ExpectedPath) {
    if (-not $Id) { throw 'Missing PID.' }
    $process = Get-Process -Id $Id -ErrorAction Stop
    # Pin the process object before checking its executable, to avoid PID reuse.
    $null = $process.Handle
    if ($process.HasExited -or $process.MainModule.FileName -ine $ExpectedPath) { $process.Dispose(); throw 'Process identity mismatch.' }
    return $process
}
$svc = ServiceInfo
if (-not $svc -or $svc.State -ne 'Stopped' -or $svc.StartMode -ne 'Manual' -or $svc.StartName -notin @('LocalSystem','NT AUTHORITY\SYSTEM') -or $svc.PathName -ne ('"' + $exe + '"')) { throw 'Unexpected service configuration.' }
foreach ($file in @($exe,$core,$state,$log)) {
    $item = Get-Item -LiteralPath $file -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected reparse point.' }
}
if (@(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.Name -like 'NovaLink*'}).Count) { throw 'Existing NovaLink adapter; inspect before testing.' }
if (-not (Observe '--observe-wfp-absent')) { throw 'Existing crash WFP objects or observer failure.' }
if (@(Get-CimInstance Win32_Process -Filter "Name='xray.exe'" | Where-Object {$_.ExecutablePath -ieq $core}).Count) { throw 'Existing test Xray.' }
# The actual service retains the strict collision gate. Wait outside SCM only
# for a read-only, resource-free, nonpresent PnP row; no mutation or reuse.
$preflightTimer = [Diagnostics.Stopwatch]::StartNew()
$preflightStable = 0
while ($preflightTimer.Elapsed.TotalSeconds -lt 60) {
    $preflightOutput = & $exe --observe-preflight
    $preflightCode = $LASTEXITCODE
    Write-Host ($preflightOutput -join ' ')
    if ($preflightCode -eq 0) {
        $preflightStable++
        if ($preflightStable -ge 2) { break }
    } elseif ($preflightCode -eq 170) {
        $preflightStable = 0
        Write-Host ("PREFLIGHT: waiting for nonpresent TUN row; elapsed_ms={0}" -f $preflightTimer.ElapsedMilliseconds)
    } else { throw 'Preflight collision or observer error. No process started.' }
    Start-Sleep -Milliseconds 1000
}
if ($preflightStable -lt 2) { throw 'Preflight timed out waiting for full row removal. No process started.' }
Write-Host ("PASS: STRICT PREFLIGHT; elapsed_ms={0}" -f $preflightTimer.ElapsedMilliseconds)
# Recheck after waiting; service independently checks its own network snapshot.
if ((ServiceInfo).State -ne 'Stopped') { throw 'Service state changed during preflight.' }
if (@(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.Name -like 'NovaLink*'}).Count) { throw 'Existing NovaLink adapter after preflight.' }
if (-not (Observe '--observe-wfp-absent')) { throw 'Existing crash WFP objects after preflight.' }
if (@(Get-CimInstance Win32_Process -Filter "Name='xray.exe'" | Where-Object {$_.ExecutablePath -ieq $core}).Count) { throw 'Existing test Xray after preflight.' }
$baseline = DnsSnapshot
Clear-Content -LiteralPath $state
Clear-Content -LiteralPath $log
$serviceProcess = $null; $childProcess = $null; $tunIdentity = $null
try {
    & sc.exe start $name | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'SCM start failed.' }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $ready = $false
    while ($timer.Elapsed.TotalSeconds -lt 25) {
        $text = Get-Content -LiteralPath $state -Raw -ErrorAction SilentlyContinue
        if ($text -match '(?m)^NovaLink crash: READY\r?$' -and $text -match '(?m)^NovaLink crash-active: .*?\bluid=(\d+)\b') { $luid = $Matches[1]; $ready = $true; break }
        if ((ServiceInfo).State -eq 'Stopped') { break }
        Start-Sleep -Milliseconds 200
    }
    if (-not $ready) { throw 'Active crash fixture not ready. No process killed.' }
    $svc = ServiceInfo
    if ($svc.State -ne 'Start Pending' -or $svc.ProcessId -eq 0 -or $svc.PathName -ne ('"' + $exe + '"')) { throw 'Unexpected active SCM state.' }
    $serviceProcess = OwnedProcess $svc.ProcessId $exe
    $children = @(Get-CimInstance Win32_Process -Filter "Name='xray.exe'" | Where-Object {$_.ParentProcessId -eq $svc.ProcessId -and $_.ExecutablePath -ieq $core})
    if ($children.Count -ne 1) { throw 'Expected exactly one owned test Xray.' }
    $childProcess = OwnedProcess $children[0].ProcessId $core
    $tunIdentity = CaptureTunIdentity $luid
    if (-not (Observe '--observe-network-present' $luid ($tunIdentity.Guid.ToString())) -or -not (Observe '--observe-wfp-present')) { throw 'Independent active-state verification failed.' }
    ReportTunIdentity $tunIdentity 0
    if ($serviceProcess.HasExited -or $childProcess.HasExited -or (ServiceInfo).ProcessId -ne $serviceProcess.Id) { throw 'Fixture exited before injection.' }
    Write-Host "PASS: ACTIVE TUN AND WFP; scenario=$Scenario"
    if ($Scenario -eq 'Xray') {
        # Kill only the pinned child. Service must handle the observed exit.
        $childProcess.Kill()
        if (-not $childProcess.WaitForExit(5000)) { throw 'Test Xray did not exit.' }
    } else {
        # Do not kill the child here: prove that closing the Job kills it.
        $serviceProcess.Kill()
        if (-not $serviceProcess.WaitForExit(5000)) { throw 'Test service did not exit.' }
        if (-not $childProcess.WaitForExit(5000)) { throw 'Job did not terminate its child.' }
    }
    Write-Host 'PASS: EXPECTED PROCESS EXIT'
    # The pinned handles were needed for identity and exit verification, not for
    # network observation. Release them before polling to exclude observer effects.
    $childExitCode = $childProcess.ExitCode
    $childProcess.Dispose(); $childProcess = $null
    $serviceProcess.Dispose(); $serviceProcess = $null
    Write-Host ("PASS: RELEASED OBSERVER HANDLES; child_exit={0}" -f $childExitCode)
    $timer.Restart(); $stable = 0; $nextIdentitySample = 0
    while ($timer.Elapsed.TotalSeconds -lt 35) {
        $svc = ServiceInfo
        $settled = $svc.State -in @('Running','Stopped')
        $network = Observe '--observe-network-absent' $luid ($tunIdentity.Guid.ToString())
        $netRows = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.Name -ieq $tunIdentity.Alias -or ($_.InterfaceGuid -and ([string]$_.InterfaceGuid).Trim('{}') -ieq $tunIdentity.Guid.ToString())})
        $network = $network -and ($netRows.Count -eq 0)
        $wfp = Observe '--observe-wfp-absent'
        $ownedChildAbsent = @(Get-CimInstance Win32_Process -Filter "Name='xray.exe'" | Where-Object {$_.ExecutablePath -ieq $core}).Count -eq 0
        if ($settled -and $network -and $wfp -and (DnsSnapshot) -ceq $baseline -and $ownedChildAbsent) { $stable++ } else { $stable = 0 }
        Write-Host ("OBSERVE: elapsed_ms={0} service={1} network={2} wfp={3} child_absent={4} stable={5}" -f $timer.ElapsedMilliseconds,$svc.State,$network,$wfp,$ownedChildAbsent,$stable)
        if ($timer.ElapsedMilliseconds -ge $nextIdentitySample) {
            ReportTunIdentity $tunIdentity $timer.ElapsedMilliseconds
            $nextIdentitySample = $timer.ElapsedMilliseconds + 5000
        }
        if ($stable -ge 2) { break }
        Start-Sleep -Milliseconds 600
    }
    ReportTunIdentity $tunIdentity $timer.ElapsedMilliseconds
    if ($stable -lt 2) { throw 'Cleanup did not reach stable offline state. No forced device/route/filter deletion attempted.' }
    if ($Scenario -eq 'Xray') {
        $report = Get-Content -LiteralPath $state -Raw
        $run = Get-Content -LiteralPath $log -Raw
        if ((ServiceInfo).State -ne 'Running' -or $report -notmatch 'NovaLink crash WFP: result=0' -or $report -notmatch 'NovaLink crash: xray_exit=[1-9]\d* observed=1' -or $run -notmatch 'NovaLink cleanup: stable (absence|offline; residual_if_row=1); result=0') { throw 'Service did not confirm Xray crash recovery.' }
        Stop-Service -Name $name -ErrorAction Stop
    } elseif ((ServiceInfo).State -ne 'Stopped') { throw 'Service restarted unexpectedly.' }
    if ((ServiceInfo).State -ne 'Stopped') { throw 'Service not stopped.' }
    Write-Host "PASS: $Scenario CRASH OFFLINE RECOVERY" -ForegroundColor Green
} finally {
    # Read-only diagnostics. Keep the service registration and files on failure.
    if ($serviceProcess) { $serviceProcess.Dispose() }
    if ($childProcess) { $childProcess.Dispose() }
    Get-Content -LiteralPath $state -ErrorAction SilentlyContinue | Select-String '^NovaLink'
    Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Select-String '^NovaLink'
    ServiceInfo | Select-Object Name,State,ProcessId,ExitCode
}
