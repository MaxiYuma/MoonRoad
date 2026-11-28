# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Development-only deployment. Never registers directly from the build tree.
# Does not start the service, touch NovaLink settings, or alter the installer.
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run from an elevated PowerShell.' }
foreach ($oldName in @('NovaLink.WS05c1','NovaLink.WS05c11','NovaLink.WS05c2a','NovaLink.WS05c2b1','NovaLink.WS05c2b23','NovaLink.WS05c2b4')) {
    $old = Get-Service -Name $oldName -ErrorAction SilentlyContinue
    if ($old -and $old.Status -ne 'Stopped') { throw 'Stop the previous test service first.' }
}
$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c2c-Test'
$name = 'NovaLink.WS05c2c'
if ((Test-Path -LiteralPath $root) -or (Get-Service -Name $name -ErrorAction SilentlyContinue)) { throw 'Test directory or service already exists. Inspect it before retrying.' }
$parent = Get-Item -LiteralPath (Split-Path -Parent $root)
if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected Program Files reparse point.' }
$service = Join-Path $repo 'build\windows\x64\service\Debug\NovaLink.Service.CrashSmoke.exe'
$vendor = Join-Path $repo 'vendor\xray\windows'
$expected = @{
    'xray.exe' = '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185'
    'wintun.dll' = 'e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'
}
if (-not (Test-Path -LiteralPath $service -PathType Leaf)) { throw 'Build the service first.' }
foreach ($file in $expected.Keys) {
    if ((Get-FileHash -LiteralPath (Join-Path $vendor $file) -Algorithm SHA256).Hash -ne $expected[$file]) { throw "Hash mismatch: $file" }
}
function Protect-TestObject([string]$Path, [bool]$Directory) {
    # Only SYSTEM and Administrators can access the isolated test.
    # Owner is Administrators, not the individual installing user's SID.
    if ($Directory) {
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $sddl = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'
    } else {
        $acl = [Security.AccessControl.FileSecurity]::new()
        $sddl = 'O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)'
    }
    $sections = [Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access
    $acl.SetSecurityDescriptorSddlForm($sddl, $sections)
    Set-Acl -LiteralPath $Path -AclObject $acl
}
New-Item -ItemType Directory -Path $root | Out-Null
Protect-TestObject $root $true
$core = Join-Path $root 'core'
New-Item -ItemType Directory -Path $core | Out-Null
Protect-TestObject $core $true
$target = Join-Path $root 'NovaLink.Service.CrashSmoke.exe'
Copy-Item -LiteralPath $service -Destination $target
Protect-TestObject $target $false
foreach ($file in $expected.Keys) {
    $dest = Join-Path $core $file
    Copy-Item -LiteralPath (Join-Path $vendor $file) -Destination $dest
    Protect-TestObject $dest $false
    if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $expected[$file]) { throw "Copied hash mismatch: $file" }
}
# Admin-provisioned diagnostic log and private temporary directory.
$log = Join-Path $root 'tun-probe.log'
New-Item -ItemType File -Path $log | Out-Null
Protect-TestObject $log $false
$state = Join-Path $root 'crash-state.log'
New-Item -ItemType File -Path $state | Out-Null
Protect-TestObject $state $false
$temp = Join-Path $root 'temp'
New-Item -ItemType Directory -Path $temp | Out-Null
Protect-TestObject $temp $true
if ((Get-FileHash -LiteralPath $service -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash) { throw 'Service copy hash mismatch.' }
$binary = '"' + $target + '"'
# Explicitly isolated Manual service; no client IPC. No automatic start.
New-Service -Name $name -BinaryPathName $binary -DisplayName 'NovaLink Service (WS-05c2c Crash Test)' -StartupType Manual | Out-Null
$registered = Get-CimInstance Win32_Service -Filter "Name='$name'"
if (($registered.StartName -notin @('LocalSystem','NT AUTHORITY\SYSTEM')) -or $registered.PathName -ne $binary -or $registered.StartMode -ne 'Manual' -or $registered.State -ne 'Stopped') { throw 'Service configuration mismatch. Do not start.' }
$registered | Select-Object Name, State, StartMode, StartName, PathName | Format-List
Write-Host 'PASS WS-05c2c preparation; service is not started.'
