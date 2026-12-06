# Read-only path contract fixture; no administrator, no directory creation.
[CmdletBinding()]param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot 'MoonRoadSystemLayout.psm1') -Force
function Need([bool]$Ok,[string]$Message){if(!$Ok){throw $Message}}
function Refused([scriptblock]$Action){$bad=$false;try{& $Action | Out-Null}catch{$bad=$true};Need $bad 'Expected rejection.'}
$id='0123456789abcdef0123456789abcdef';$p=Get-MrSystemLayout -TransactionId $id
Need ($p.root -ceq (Join-Path $p.programFiles 'MoonRoad-System')) 'Root differs.'
foreach($name in @('service','coordinator','uninstall','runtime')){Need ([IO.Path]::GetDirectoryName($p.$name) -ceq $p.root) ('Non-direct child: '+$name)}
Need ($p.removal -ceq (Join-Path $p.uninstall $id)) 'Uninstall id differs.'
foreach($name in @('machineRuntime','userRuntime','machineHistory','userHistory','serviceStage','servicePrevious','removalRejected')){Need ([IO.Path]::GetDirectoryName($p.$name) -ceq $p.runtime) ('Invalid runtime child: '+$name)}
Need (!(Test-MrSystemPathOverlap $p.root $p.defaultApp)) 'Application conflicts with system root.'
Need (Test-MrSystemPathOverlap $p.root $p.service) 'Root overlap missed.'
Need (Test-MrSystemPathOverlap ($p.service.ToUpperInvariant()) $p.service) 'Case overlap missed.'
Need (!(Test-MrSystemPathOverlap $p.root ($p.root+'-Other'))) 'Prefix collision.'
foreach($bad in @('..','../x','x','ABCDEF0123456789ABCDEF0123456789','0123456789abcdef0123456789abcdef\',('0123456789abcdef0123456789abcdef' + "`n"))){Refused {Get-MrSystemLayout -TransactionId $bad}}
foreach($bad in @('relative','C:relative','C:\a\..\b','C:\a\CON','C:\a\b.','C:\a\b ','C:\a\x:y','\\server\share\x')){Refused {Test-MrSystemPathOverlap $p.root $bad}}
Need ((Get-MrSystemContainerSddl) -ceq 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;;0x1200a9;;;BU)') 'Container security contract differs.'
Write-Host 'PASS: USR-01 WINDOWS PATH CONTRACT (read only; ACL fixture and runtime not exercised)'
