# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Manual LocalSystem verified Xray config-test only. No live VPN or credentials.
param([Parameter(Mandatory=$true)][string]$AllowedSid)
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run from elevated PowerShell.' }
# Accept only canonical account SIDs, never arbitrary ImagePath arguments or SDDL.
if ($AllowedSid -notmatch '^S-1-(5-21-[0-9]+-[0-9]+-[0-9]+-[0-9]+|12-1-[0-9]+-[0-9]+-[0-9]+-[0-9]+)$') { throw 'Use the account SID from the non-elevated terminal.' }
$sid = [Security.Principal.SecurityIdentifier]::new($AllowedSid)
if ($sid.Value -cne $AllowedSid) { throw 'Noncanonical SID.' }
$account = $sid.Translate([Security.Principal.NTAccount]).Value
Write-Host "Allowed account: $account ($AllowedSid)"
$old = @(Get-Service -Name 'NovaLink.WS*' -ErrorAction SilentlyContinue | Where-Object {$_.Status -ne 'Stopped'})
if ($old.Count) { throw 'Stop previous test services first.' }
$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c3c1-Test'
$name = 'NovaLink.WS05c3c1'
if ((Test-Path -LiteralPath $root) -or (Get-Service -Name $name -ErrorAction SilentlyContinue)) { throw 'Test directory or service already exists. Inspect it before retrying.' }
$parent = Get-Item -LiteralPath (Split-Path -Parent $root)
if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected Program Files reparse point.' }
$source = Join-Path $repo 'build\windows\x64\service\Debug\NovaLink.Service.CoreConfigSmoke.exe'
if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Build the core config service first.' }
$vendor = Join-Path $repo 'vendor\xray\windows'
$expected = @{
    'xray.exe' = '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185'
    'wintun.dll' = 'e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'
}
foreach ($file in $expected.Keys) {
    if ((Get-FileHash -LiteralPath (Join-Path $vendor $file) -Algorithm SHA256).Hash -ne $expected[$file]) { throw "Hash mismatch: $file" }
}
function Protect-TestObject([string]$Path, [bool]$Directory) {
    if ($Directory) { $acl = [Security.AccessControl.DirectorySecurity]::new(); $sddl = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)' }
    else { $acl = [Security.AccessControl.FileSecurity]::new(); $sddl = 'O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)' }
    $sections = [Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access
    $acl.SetSecurityDescriptorSddlForm($sddl, $sections)
    Set-Acl -LiteralPath $Path -AclObject $acl
}
New-Item -ItemType Directory -Path $root | Out-Null
Protect-TestObject $root $true
$target = Join-Path $root 'NovaLink.Service.CoreConfigSmoke.exe'
Copy-Item -LiteralPath $source -Destination $target
Protect-TestObject $target $false
$core = Join-Path $root 'core'
$temp = Join-Path $root 'temp'
foreach ($directory in @($core,$temp)) {
    New-Item -ItemType Directory -Path $directory | Out-Null
    Protect-TestObject $directory $true
}
foreach ($file in $expected.Keys) {
    $dest = Join-Path $core $file
    Copy-Item -LiteralPath (Join-Path $vendor $file) -Destination $dest
    Protect-TestObject $dest $false
    if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $expected[$file]) { throw "Copied hash mismatch: $file" }
}
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash) { throw 'Service copy hash mismatch.' }
$binary = '"' + $target + '" ' + $sid.Value
New-Service -Name $name -BinaryPathName $binary -DisplayName 'NovaLink Service (WS-05c3c1 Core Config Test)' -StartupType Manual | Out-Null
$registered = Get-CimInstance Win32_Service -Filter "Name='$name'"
if (($registered.StartName -notin @('LocalSystem','NT AUTHORITY\SYSTEM')) -or $registered.PathName -ne $binary -or $registered.StartMode -ne 'Manual' -or $registered.State -ne 'Stopped') { throw 'Service configuration mismatch. Do not start.' }
$registered | Select-Object Name, State, StartMode, StartName, PathName | Format-List
Write-Host 'PASS WS-05c3c1 preparation; service is not started.'
