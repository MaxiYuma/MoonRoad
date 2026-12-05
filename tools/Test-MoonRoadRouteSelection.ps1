# Read-only local route-choice fixture. No network requests or routing changes.
# Test addresses from RFC 5737 and RFC 3849; not real service endpoints.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidateSet('Disconnected','Selective','FullCapture')][string]$Mode)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$selected=@('192.0.2.10','2001:db8:1::10')
$unselected=@('198.51.100.10','2001:db8:2::10')
$adapters=@(Get-NetAdapter -IncludeHidden -ErrorAction Stop | Where-Object {$_.Name -ieq 'MoonRoad-TUN'})
$up=@($adapters | Where-Object {$_.Status -eq 'Up'})
if($Mode -eq 'Disconnected') { if($up.Count -ne 0){throw 'STOP: MoonRoad TUN is still active.'} }
elseif($adapters.Count -ne 1 -or $up.Count -ne 1){throw 'STOP: expected exactly one active MoonRoad TUN.'}
$indices=@($adapters | ForEach-Object {$_.ifIndex})
$fail=0; $unavailable=0
foreach($ip in ($selected+$unselected)){
    $isV6=$ip.Contains(':')
    $expected=($Mode -eq 'FullCapture' -or ($Mode -eq 'Selective' -and $selected -contains $ip))
    $routes=@(); $problem=$false
    try{
        $routes=@(Find-NetRoute -RemoteIPAddress $ip -ErrorAction Stop | Where-Object {$_.CimClass.CimClassName -eq 'MSFT_NetRoute'})
    }catch{ $problem=$true }
    if($problem -or $routes.Count -ne 1){
        if($expected){$fail++;$result='FAIL_NO_ROUTE'}
        else{$unavailable++;$result='UNVERIFIED_NO_ROUTE'}
    }else{
        $actual=$indices -contains $routes[0].InterfaceIndex
        if($actual -eq $expected){$result='PASS'}else{$fail++;$result='FAIL_WRONG_INTERFACE'}
    }
    [pscustomobject]@{Target=$ip;Family=if($isV6){'IPv6'}else{'IPv4'};Expected=if($expected){'TUN'}else{'NON_TUN'};Result=$result} | Format-Table -AutoSize
}
Write-Output ('ROUTE_SELECTION: mode='+$Mode+' failed='+$fail+' unverified='+$unavailable)
if($fail -gt 0){exit 1}
if($unavailable -gt 0){Write-Output 'PARTIAL: one or more non-TUN routes unavailable; no traffic was sent.';exit 2}
Write-Output 'PASS: sampled Windows route choices only; no traffic was sent.'
