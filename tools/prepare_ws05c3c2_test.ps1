# Copyright (C) 2026 MaxiYuma
# SPDX-License-Identifier: GPL-3.0-only
# Manual LocalSystem live VPN preview. Legacy console profile is optional.
param([Parameter(Mandatory=$true)][string]$AllowedSid, [switch]$LegacyApprovedProfile)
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
$root = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NovaLink-WS05c3c2-Test'
$name = 'NovaLink.WS05c3c2'
if ((Test-Path -LiteralPath $root) -or (Get-Service -Name $name -ErrorAction SilentlyContinue)) { throw 'Test directory or service already exists. Inspect it before retrying.' }
$parent = Get-Item -LiteralPath (Split-Path -Parent $root)
if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected Program Files reparse point.' }
$source = Join-Path $repo 'build\windows\x64\service\Debug\NovaLink.Service.LiveSmoke.exe'
if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Build the live service first.' }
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
$target = Join-Path $root 'NovaLink.Service.LiveSmoke.exe'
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
# The key is entered only locally in an elevated console, never in an argument,
# terminal history, JSON log, repo, or user-facing output. The binary uses machine-scope DPAPI and a SYSTEM/Admin-only ACL.
function Read-ApprovedProfile {
    $secret = Read-Host 'Paste VLESS link (hidden input)' -AsSecureString
    $ptr = [IntPtr]::Zero
    $memory = [IO.MemoryStream]::new()
    $writer = [IO.BinaryWriter]::new($memory)
    try {
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
        $link = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        if ($link.Length -gt 8192 -or $link -notmatch '^vless://') { throw 'Unsupported profile.' }
        $uri = [Uri]::new($link, [UriKind]::Absolute)
        if ($uri.Scheme -cne 'vless' -or $uri.Port -lt 1 -or $uri.Port -gt 65535 -or $uri.AbsolutePath -notin @('','/')) { throw 'Unsupported endpoint.' }
        $q = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        $supported = @('security','type','encryption','flow','sni','fp','alpn','pbk','sid','spx','path','host','mode','headerType','allowInsecure','support-x25519mlkem768')
        foreach ($part in $uri.Query.TrimStart('?').Split('&')) {
            if (!$part) { continue }
            $pair = $part.Split([char[]]'=',2)
            if ($pair.Count -ne 2) { throw 'Bad query.' }
            $key = [Uri]::UnescapeDataString($pair[0]); $value = [Uri]::UnescapeDataString($pair[1])
            if ($supported -cnotcontains $key -or $q.ContainsKey($key)) { throw 'Unknown or repeated query option.' }
            $q.Add($key,$value)
        }
        function Opt([string]$key,[string]$fallback='') { if ($q.ContainsKey($key)) { return $q[$key] }; return $fallback }
        $security = Opt 'security'
        if ($security -cnotin @('tls','reality') -or (Opt 'encryption' 'none') -cne 'none' -or (Opt 'headerType' 'none') -cne 'none' -or (Opt 'allowInsecure' '0') -cne '0') { throw 'Unsupported security options.' }
        if ($q.ContainsKey('support-x25519mlkem768') -and ($security -cne 'reality' -or (Opt 'support-x25519mlkem768') -cne 'true')) { throw 'Unsupported ML-KEM option.' }
        function Field([string]$value) {
            if ($value -match '[^\x21-\x7e]') { throw 'Non-ASCII or control characters.' }
            $bytes = [Text.Encoding]::ASCII.GetBytes($value)
            try { $writer.Write([uint32]$bytes.Length); $writer.Write([byte[]]$bytes) }
            finally { [Array]::Clear($bytes,0,$bytes.Length) }
        }
        $writer.Write([byte[]][Text.Encoding]::ASCII.GetBytes("PROFILE 1`n"))
        $writer.Write([uint32]$uri.Port)
        Field ($uri.DnsSafeHost.Trim([char[]]'[]'))
        Field ([Uri]::UnescapeDataString($uri.UserInfo))
        Field $security; Field (Opt 'type' 'tcp'); Field (Opt 'flow'); Field (Opt 'sni'); Field (Opt 'fp')
        Field (Opt 'pbk'); Field (Opt 'sid'); Field (Opt 'spx'); Field (Opt 'path'); Field (Opt 'host'); Field (Opt 'mode'); Field 'full'
        $alpn = @(if (Opt 'alpn') { (Opt 'alpn').Split(',') })
        $writer.Write([uint32]$alpn.Count); foreach ($item in $alpn) { Field $item }
        $writer.Write([uint32]0); $writer.Write([uint32]0)
        $writer.Flush()
        if ($memory.Length -gt 8192) { throw 'Profile too large.' }
        $file = Join-Path $root 'profile.bin'
        New-Item -ItemType File -Path $file | Out-Null
        Protect-TestObject $file $false
        $data = $memory.ToArray()
        try {
            Add-Type -AssemblyName System.Security
            $protected = [Security.Cryptography.ProtectedData]::Protect($data,$null,[Security.Cryptography.DataProtectionScope]::LocalMachine)
            if ($protected.Length -gt 16384) { throw 'Protected profile too large.' }
            [IO.File]::WriteAllBytes($file,$protected)
        } finally { [Array]::Clear($data,0,$data.Length) }
    } catch {
        throw 'Profile provisioning failed. No secret is included in this diagnostic. Inspect the test directory before retrying.'
    } finally {
        if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
        if ($secret) { $secret.Dispose() }
        $buffer = $memory.GetBuffer(); [Array]::Clear($buffer,0,$buffer.Length)
        $writer.Dispose(); $memory.Dispose()
    }
}
if ($LegacyApprovedProfile) { Read-ApprovedProfile }
$binary = '"' + $target + '" ' + $sid.Value
New-Service -Name $name -BinaryPathName $binary -DisplayName 'NovaLink Service (WS-05c3c2 Live Full Tunnel Test)' -StartupType Manual | Out-Null
$registered = Get-CimInstance Win32_Service -Filter "Name='$name'"
if (($registered.StartName -notin @('LocalSystem','NT AUTHORITY\SYSTEM')) -or $registered.PathName -ne $binary -or $registered.StartMode -ne 'Manual' -or $registered.State -ne 'Stopped') { throw 'Service configuration mismatch. Do not start.' }
$registered | Select-Object Name, State, StartMode, StartName, PathName | Format-List
Write-Host 'PASS WS-05c3c2 preparation; service is not started.'
