# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Development-only deployment. Never registers directly from the build tree.
# Does not start the service, touch NovaLink settings, or alter the installer.
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run from an elevated PowerShell.' }
$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c1-Test'
$name = 'NovaLink.WS05c1'
if ((Test-Path -LiteralPath $root) -or (Get-Service -Name $name -ErrorAction SilentlyContinue)) { throw 'Test directory or service already exists. Inspect it before retrying.' }
$parent = Get-Item -LiteralPath (Split-Path -Parent $root)
if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected Program Files reparse point.' }
$service = Join-Path $repo 'build\windows\x64\service\Debug\NovaLink.Service.exe'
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
    # Only SYSTEM and Administrators can modify; LocalService gets read/execute.
    # Owner is Administrators, not the individual installing user's SID.
    if ($Directory) {
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $sddl = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;LS)'
    } else {
        $acl = [Security.AccessControl.FileSecurity]::new()
        $sddl = 'O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;LS)'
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
$target = Join-Path $root 'NovaLink.Service.exe'
Copy-Item -LiteralPath $service -Destination $target
Protect-TestObject $target $false
foreach ($file in $expected.Keys) {
    $dest = Join-Path $core $file
    Copy-Item -LiteralPath (Join-Path $vendor $file) -Destination $dest
    Protect-TestObject $dest $false
    if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $expected[$file]) { throw "Copied hash mismatch: $file" }
}
# Test-only fixed log: no user profiles or credentials. LocalService may write
# this file, but cannot create files or modify executables in the directory.
$log = Join-Path $root 'tun-probe.log'
New-Item -ItemType File -Path $log | Out-Null
$logAcl = [Security.AccessControl.FileSecurity]::new()
$logAcl.SetSecurityDescriptorSddlForm('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x12019f;;;LS)', ([Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access))
Set-Acl -LiteralPath $log -AclObject $logAcl
$binary = '"' + $target + '"'
# Manual startup only. Never start until the LocalService configuration is verified.
New-Service -Name $name -BinaryPathName $binary -DisplayName 'NovaLink Service (WS-05c1 Test)' -StartupType Manual | Out-Null
sc.exe config $name obj= 'NT AUTHORITY\LocalService'
if ($LASTEXITCODE -ne 0) { throw 'Service account configuration failed. Do not start the service.' }
$registered = Get-CimInstance Win32_Service -Filter "Name='$name'"
if ($registered.StartName -ne 'NT AUTHORITY\LocalService' -or $registered.PathName -ne $binary -or $registered.StartMode -ne 'Manual' -or $registered.State -ne 'Stopped') { throw 'Service configuration mismatch. Do not start.' }
$registered | Select-Object Name, State, StartMode, StartName, PathName | Format-List
Write-Host 'PASS WS-05c1 preparation; service is not started.'
