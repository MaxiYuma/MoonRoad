# Read-only ownership adapter for the reviewed NovaLink 0.9.9 installer.
# These records are NOT permission to delete or an authenticated transaction.
# Only a future protected coordinator may construct a live plan, binding the
# exact roots, successor and commit to its own trusted persistent state.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:inventoryHash='511ec93befb210283844840e8cb1f8f66ff5d9572922a64ae6c7c1446d569c81'
function Require-Mrl([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Get-MrKnownLegacyInventory {
    [CmdletBinding()]
    param()
    $path=Join-Path $PSScriptRoot 'NovaLink_0.9.9_PayloadInventory.json'
    $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
    Require-Mrl (!$item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected legacy inventory object.'
    $bytes=[IO.File]::ReadAllBytes($path)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
    Require-Mrl ($digest -ceq $script:inventoryHash) 'Legacy inventory pin mismatch.'
    $m=ConvertFrom-Json -InputObject ([Text.UTF8Encoding]::new($false,$true).GetString($bytes))
    Require-Mrl ($m.schema -eq 1 -and $m.product -ceq 'NovaLink' -and $m.version -ceq '0.9.9' -and $m.setupSha256 -ceq '7a7cf0c856010218c0c0706139ef171006f3ca62bead79c35d12f18fd1d26c86') 'Legacy identity mismatch.'
    Require-Mrl (@($m.applicationFiles).Count -eq 28 -and @($m.serviceFiles).Count -eq 3) 'Legacy inventory count mismatch.'
    return $m
}
# Translate the pinned old manifest and a previously verified staged successor
# into the existing retirement group's record shape. No filesystem mutation.
# Roots MUST originate from the trusted installation transaction, never from
# a user-supplied cleanup plan. The retirement library must recheck the actual
# live successor before any deletion. Generated uninstaller files are excluded.
function Get-MrLegacyRetirementGroups {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LegacyAppRoot,[Parameter(Mandatory)][string]$NewAppRoot,[Parameter(Mandatory)][string]$StagedPayloadRoot,[Parameter(Mandatory)]$SuccessorManifest)
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadPayloadManifest.psm1') -ErrorAction Stop
    $m=Get-MrKnownLegacyInventory
    $pf=[Environment]::GetFolderPath('ProgramFiles')
    $oldService=Join-Path $pf 'NovaLink-Service';$newService=Join-Path $pf 'MoonRoad-System\Service'
    $app=@(Get-MrVerifiedSuccessorInventory -Root (Join-Path $StagedPayloadRoot 'app') -Manifest $SuccessorManifest -Group app)
    $machine=@(Get-MrVerifiedSuccessorInventory -Root (Join-Path $StagedPayloadRoot 'machine') -Manifest $SuccessorManifest -Group machine)
    Require-Mrl ($app.Count -gt 0 -and $machine.Count -eq 3) 'Incomplete successor inventory.'
    $oldApp=@($m.applicationFiles | ForEach-Object {[pscustomobject]@{relative=$_.relative;sha256=$_.sha256}})
    $oldMachine=@($m.serviceFiles | ForEach-Object {[pscustomobject]@{relative=$_.relative;sha256=$_.sha256}})
    [pscustomobject]@{oldRoot=$LegacyAppRoot;newRoot=$NewAppRoot;retire=$oldApp;successor=$app}
    [pscustomobject]@{oldRoot=$oldService;newRoot=$newService;retire=$oldMachine;successor=$machine}
}
Export-ModuleMember -Function Get-MrKnownLegacyInventory,Get-MrLegacyRetirementGroups
