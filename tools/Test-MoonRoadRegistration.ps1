# Windows PowerShell 5.1. Run as the normal interactive user. No real product changes.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run this fixture as a normal user.' }
if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit Windows PowerShell.' }
$root = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $root 'build\mr06c6c\MoonRoad-RegistrationCheck-0.9.10-x64.exe'
if (-not (Test-Path -LiteralPath $engine -PathType Leaf)) { throw 'Compile RegistrationCheck first.' }
$name = 'MoonRoad MR06C6C Registration Fixture'
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MoonRoad.MR06C6C.RegistrationFixture_is1'
$legacyKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
$app = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) $name
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) $name
$desktop = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) ($name + '.lnk')
$menuLink = Join-Path $menu 'MoonRoad Registration Check.lnk'
$target = Join-Path $app 'RegistrationFixture.txt'
$icon = Join-Path $app 'moonroad.ico'
$uninstaller = Join-Path $app 'unins000.exe'
$expectedIconHash = (Get-FileHash -LiteralPath (Join-Path $root 'windows\runner\resources\app_icon.ico') -Algorithm SHA256).Hash
$logDir = Join-Path $root 'build\mr06c6c'
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Get-LegacySnapshot {
  if (-not (Test-Path -LiteralPath $legacyKey)) { return 'ABSENT' }
  $r = Get-ItemProperty -LiteralPath $legacyKey
  return (@($r.DisplayName,$r.DisplayVersion,$r.InstallLocation,$r.UninstallString) | ConvertTo-Json -Compress)
}
function Assert-Clean {
  foreach ($p in @($key,$app,$menu,$desktop)) { Assert-True (-not (Test-Path -LiteralPath $p)) ('Fixture path already exists or remains: ' + $p) }
}
function Assert-Link([string]$Path) {
  Assert-True (Test-Path -LiteralPath $Path -PathType Leaf) ('Missing shortcut: ' + $Path)
  $shell = New-Object -ComObject WScript.Shell
  try {
    $link = $shell.CreateShortcut($Path)
    try {
      Assert-True ($link.TargetPath -eq $target) 'Wrong shortcut target.'
      Assert-True ($link.WorkingDirectory -eq $app) 'Wrong shortcut working directory.'
      Assert-True (($link.IconLocation -replace ',\s*0$','') -eq $icon) 'Wrong shortcut icon.'
    } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($link) }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
}
$before = Get-LegacySnapshot
Assert-Clean
foreach ($withDesktop in @($false,$true)) {
  Assert-Clean
  $mode = if ($withDesktop) { 'desktop-on' } else { 'desktop-off' }
  $tasks = if ($withDesktop) { '/TASKS=desktopicon' } else { '/TASKS=""' }
  $log = Join-Path $logDir ('registration-' + $mode + '.log')
  $unlog = Join-Path $logDir ('unregistration-' + $mode + '.log')
  try {
    $p = Start-Process -FilePath $engine -ArgumentList ('/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MRCHECK=1 ' + $tasks + ' /LOG="' + $log + '"') -Wait -PassThru
    Assert-True ($p.ExitCode -eq 0) ('Fixture installation exit=' + $p.ExitCode)
    $r = Get-ItemProperty -LiteralPath $key
    Assert-True ($r.DisplayName -eq $name) 'Wrong display name.'
    Assert-True ($r.DisplayVersion -eq '0.9.10') 'Wrong display version.'
    Assert-True ($r.Publisher -eq 'MoonRoad') 'Wrong publisher.'
    Assert-True ($r.InstallLocation.TrimEnd('\') -eq $app) 'Wrong install location.'
    Assert-True ($r.UninstallString -eq ('"' + $uninstaller + '"')) 'Unexpected uninstall command.'
    Assert-True (($r.DisplayIcon -replace ',\s*0$','').Trim('"') -eq $icon) 'Wrong display icon.'
    Assert-True ((Get-FileHash -LiteralPath $icon -Algorithm SHA256).Hash -eq $expectedIconHash) 'Icon hash mismatch.'
    Assert-True (Test-Path -LiteralPath $target -PathType Leaf) 'Missing inert target.'
    Assert-Link $menuLink
    if ($withDesktop) { Assert-Link $desktop } else { Assert-True (-not (Test-Path -LiteralPath $desktop)) 'Unexpected desktop shortcut.' }
    Write-Host ('PASS: registration metadata and shortcuts (' + $mode + ')')
  } finally {
    if (Test-Path -LiteralPath $key) {
      $r = Get-ItemProperty -LiteralPath $key
      Assert-True ($r.InstallLocation.TrimEnd('\') -eq $app -and $r.UninstallString -eq ('"' + $uninstaller + '"')) 'Unsafe cleanup: unexpected uninstall registration.'
      Assert-True (Test-Path -LiteralPath $uninstaller -PathType Leaf) 'Fixture uninstaller missing; retain evidence.'
      $p = Start-Process -FilePath $uninstaller -ArgumentList ('/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="' + $unlog + '"') -Wait -PassThru
      Assert-True ($p.ExitCode -eq 0) ('Fixture uninstall exit=' + $p.ExitCode)
      # Inno's uninstaller may finish self-deletion asynchronously.
      for ($i=0; $i -lt 50 -and (Test-Path -LiteralPath $app); $i++) { Start-Sleep -Milliseconds 200 }
    }
  }
  Assert-Clean
  Assert-True ((Get-LegacySnapshot) -eq $before) 'Legacy uninstall metadata changed.'
  Write-Host ('PASS: fixture unregistered and shortcuts removed (' + $mode + ')')
}
Write-Host 'PASS: legacy uninstall metadata unchanged'
Write-Host 'PASS: MR-06C6C REGISTRATION FIXTURE (per-user, no VPN installed)'
