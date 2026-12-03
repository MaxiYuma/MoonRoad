# MR-09: launch through Inno ExecAsOriginalUser after staging and verification.
# No elevated execution; no invocation from the live NovaLink process.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][string]$Sid)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
try{
    $i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
    if($a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or $i.User.Value -cne $Sid -or ![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -cne 'Desktop'){throw 'Original limited user required.'}
    # Only the host's read-only worker tree may be used. The embedded host
    # must create and pin this tree; do not run directly from a writable repo.
    $expected=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) ('MoonRoad-InstallerUserRuntime-'+$Id)
    if($Id -cnotmatch '^[0-9a-f]{32}$' -or $PSScriptRoot -ine $expected){throw 'Unexpected original-user runtime.'}
    $env:PSModulePath=$PSHOME+'\Modules;'+(Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
    $env:PATH=[Environment]::SystemDirectory+';'+[Environment]::GetFolderPath('Windows')
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadOriginalUserTransport.psm1') -ErrorAction Stop
    . (Join-Path $PSScriptRoot 'MoonRoadOriginalUserParticipant.ps1')
    Invoke-MrOriginalUserClient -Id $Id -Sid $Sid -OperationHandler {param($op,$json) Invoke-MrOriginalUserOperation -Operation $op -PlanJson $json}
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}
