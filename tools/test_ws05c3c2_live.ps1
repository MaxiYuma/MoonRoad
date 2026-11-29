# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Run unprivileged in a disposable VM with no other VPN. No secrets in output.
param([switch]$ConfirmIsolation)
$ErrorActionPreference = 'Stop'
if (!$ConfirmIsolation) { throw 'First live test requires isolated Windows VM, other VPNs off, elevated emergency console ready.' }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run from ordinary terminal.' }
$probe = Join-Path (Split-Path -Parent $PSScriptRoot) 'build\windows\x64\service\Debug\NovaLink.Service.LiveProbe.exe'
function Probe([string]$mode) {
    & $probe $mode
    if ($LASTEXITCODE -ne 0) { throw "FAILED: $mode" }
}
function PublicIp([int]$family) {
    # Explicit test requests to ipify, no system proxy, no headers or raw address output.
    $url = if ($family -eq 4) { 'https://api.ipify.org' } else { 'https://api6.ipify.org' }
    $response = & curl.exe --noproxy '*' "-$family" --silent --max-time 12 $url 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    $ip = $null
    if (![Net.IPAddress]::TryParse(($response -join '').Trim(),[ref]$ip)) { return $null }
    if (($family -eq 4 -and $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) -or ($family -eq 6 -and $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetworkV6)) { return $null }
    return $ip.ToString()
}
Probe 'hello'; Probe 'status'; Probe 'owner-free'; Probe 'connect-denied'; Probe 'disconnect-idle'; Probe 'write-denied'; Probe 'ready'
# Do not assert leak protection or IPv6 internet reachability solely from routes.
$before4 = PublicIp 4; $before6 = PublicIp 6
Probe 'claim'
$attempted = $false
try {
    $attempted = $true
    Probe 'connect'; Probe 'connected'; Probe 'owner-self'; Probe 'connect-busy'; Probe 'release-busy'
    $after4 = PublicIp 4; $after6 = PublicIp 6
    Write-Host ('IPv4: baseline_reachable={0}; tunnel_reachable={1}; changed={2}' -f [bool]$before4,[bool]$after4,[bool]($before4 -and $after4 -and $before4 -ne $after4))
    Write-Host ('IPv6: baseline_reachable={0}; tunnel_reachable={1}; changed={2}' -f [bool]$before6,[bool]$after6,[bool]($before6 -and $after6 -and $before6 -ne $after6))
    Probe 'connected'
    if (!$after4 -and !$after6) { throw 'No remote HTTPS transfer confirmed.' }
} finally {
    if ($attempted) {
        & $probe disconnect
        if ($LASTEXITCODE -ne 0) {
            & $probe status
            if ($LASTEXITCODE -ne 0) { Write-Warning 'Disconnect not confirmed. Stop NovaLink.WS05c3c2 from elevated console; verify network recovery.'; throw 'Cleanup not confirmed.' }
        }
    }
}
Probe 'status'; Probe 'owner-free'
$restored4 = PublicIp 4; $restored6 = PublicIp 6
Write-Host ('IPv4 restored: {0}; IPv6 restored: {1}' -f [bool]($before4 -and $before4 -eq $restored4),[bool]($before6 -and $before6 -eq $restored6))
if (($before4 -and !$restored4) -or ($before6 -and !$restored6)) { throw 'Baseline internet reachability not restored.' }
Write-Host 'PASS: LIVE CONNECT/DISCONNECT; inspect IP results separately. NOT a leak or reconnect test.'
# Bounded strict reconnect preflight only; no retry over an active or stale row.
$clock = [Diagnostics.Stopwatch]::StartNew()
do {
    $message = & $probe ready
    $code = $LASTEXITCODE
    if ($code -eq 0) { Write-Host "PASS: RECONNECT PREFLIGHT; elapsed_ms=$($clock.ElapsedMilliseconds)"; break }
    if ($code -ne 183 -or ($message -join ' ') -notmatch 'ERR LIVE 183') { throw 'Unexpected reconnect preflight failure.' }
    Start-Sleep -Milliseconds 1000
} while ($clock.Elapsed.TotalSeconds -lt 60)
if ($code -ne 0) { throw 'Strict reconnect preflight timed out. No second connection attempted.' }
Probe 'claim'
$secondConnected = $false
try { Probe 'connect'; Probe 'connected'; $secondConnected = $true }
finally {
    & $probe disconnect
    if ($LASTEXITCODE -ne 0) { & $probe status; if ($LASTEXITCODE -ne 0) { throw 'Second cleanup not confirmed; stop test service.' } }
}
Probe 'status'; Probe 'owner-free'
if (!$secondConnected) { throw 'Second connection not confirmed.' }
Write-Host 'PASS: LIVE RECONNECT LIFECYCLE'
