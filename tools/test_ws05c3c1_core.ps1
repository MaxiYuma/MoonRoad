# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Ordinary user only; fixed synthetic fixtures, no live VPN credentials.
$ErrorActionPreference = 'Stop'
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Use non-elevated PowerShell.' }
$repo = Split-Path -Parent $PSScriptRoot
$probe = Join-Path $repo 'build\windows\x64\service\Debug\NovaLink.Service.CoreConfigProbe.exe'
function Invoke-Check([string]$Mode) {
    Write-Host "TEST: $Mode"
    & $probe $Mode
    if ($LASTEXITCODE -ne 0) { throw "FAILED: $Mode" }
}
# Baseline: no matching TUN or child from this isolated test directory.
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c3c1-Test'
$core = Join-Path $root 'core\xray.exe'
function Assert-NoResidual {
    if (@(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.Name -eq 'NovaLink-TUN'}).Count) { throw 'NovaLink-TUN detected; inspect before continuing.' }
    # PID and parent are visible even when another account's executable path is not.
    $svc = Get-CimInstance Win32_Service -Filter "Name='NovaLink.WS05c3c1'"
    if (-not $svc -or $svc.State -ne 'Running' -or -not $svc.ProcessId) { throw 'Test service is not running.' }
    if (@(Get-CimInstance Win32_Process -Filter "Name='xray.exe'" | Where-Object {$_.ParentProcessId -eq $svc.ProcessId -or $_.ExecutablePath -ieq $core}).Count) { throw 'Unexpected residual test child.' }
}
Assert-NoResidual
Invoke-Check 'hello'
Invoke-Check 'status'
Invoke-Check 'owner-free'
Invoke-Check 'profile-denied'
Invoke-Check 'claim'
Invoke-Check 'profile-invalid'
Invoke-Check 'profile-truncated'
Invoke-Check 'profile-extra'
Invoke-Check 'profile-unapproved'
Invoke-Check 'invalid'
Invoke-Check 'disconnect'
foreach ($name in @('tls','reality','raw','ws','xhttp','include','exclude','domains','large','huge')) {
    Invoke-Check 'claim'
    Invoke-Check "profile-$name"
    Assert-NoResidual
}
Invoke-Check 'claim'
Invoke-Check 'release'
Invoke-Check 'profile-denied'
Invoke-Check 'hello'
Assert-NoResidual
Write-Host 'PASS: ALL CORE CONFIG IPC TESTS' -ForegroundColor Green
