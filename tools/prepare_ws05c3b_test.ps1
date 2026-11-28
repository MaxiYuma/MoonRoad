# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Manual LocalSystem profile IPC-only test. No network changes, no core, no secrets.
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
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c3b-Test'
$name = 'NovaLink.WS05c3b'
if ((Test-Path -LiteralPath $root) -or (Get-Service -Name $name -ErrorAction SilentlyContinue)) { throw 'Test directory or service already exists. Inspect it before retrying.' }
$parent = Get-Item -LiteralPath (Split-Path -Parent $root)
if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected Program Files reparse point.' }
$source = Join-Path $repo 'build\windows\x64\service\Debug\NovaLink.Service.ProfileSmoke.exe'
if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Build the profile IPC service first.' }
function Protect-TestObject([string]$Path, [bool]$Directory) {
    if ($Directory) { $acl = [Security.AccessControl.DirectorySecurity]::new(); $sddl = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)' }
    else { $acl = [Security.AccessControl.FileSecurity]::new(); $sddl = 'O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)' }
    $sections = [Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access
    $acl.SetSecurityDescriptorSddlForm($sddl, $sections)
    Set-Acl -LiteralPath $Path -AclObject $acl
}
New-Item -ItemType Directory -Path $root | Out-Null
Protect-TestObject $root $true
$target = Join-Path $root 'NovaLink.Service.ProfileSmoke.exe'
Copy-Item -LiteralPath $source -Destination $target
Protect-TestObject $target $false
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash) { throw 'Service copy hash mismatch.' }
$binary = '"' + $target + '" ' + $sid.Value
New-Service -Name $name -BinaryPathName $binary -DisplayName 'NovaLink Service (WS-05c3b Profile IPC Test)' -StartupType Manual | Out-Null
$registered = Get-CimInstance Win32_Service -Filter "Name='$name'"
if (($registered.StartName -notin @('LocalSystem','NT AUTHORITY\SYSTEM')) -or $registered.PathName -ne $binary -or $registered.StartMode -ne 'Manual' -or $registered.State -ne 'Stopped') { throw 'Service configuration mismatch. Do not start.' }
$registered | Select-Object Name, State, StartMode, StartName, PathName | Format-List
Write-Host 'PASS WS-05c3b preparation; service is not started.'
