# MoonRoad DNS release acceptance. Windows PowerShell 5.1 x64, admin.
# Packet Monitor is a system-wide diagnostics session. Use only if idle and
# no pre-existing filters are configured. All evidence stays local initially.
[CmdletBinding()]param([string]$OutputRoot='S:\MoonRoad')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$i=[Security.Principal.WindowsIdentity]::GetCurrent();$a=[Security.Principal.WindowsPrincipal]::new($i)
if(!$a.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or ![Environment]::Is64BitProcess){throw 'Use elevated 64-bit Windows PowerShell.'}
$pkt=Join-Path ([Environment]::SystemDirectory) 'pktmon.exe';if(!(Test-Path -LiteralPath $pkt -PathType Leaf)){throw 'Packet Monitor is unavailable.'}
function Run-Pkt([string[]]$Arguments){& $pkt @Arguments | Out-Host;if($LASTEXITCODE -ne 0){throw ('pktmon failed: '+($Arguments -join ' '))}}
Run-Pkt @('status');Run-Pkt @('filter','list')
Write-Host 'Continue only if no existing capture is running and there are no existing packet filters. Close browser and other apps to avoid capturing unrelated DNS.'
if((Read-Host 'Type EMPTY to confirm') -cne 'EMPTY'){throw 'Capture cancelled without change.'}
$dir=Join-Path $OutputRoot ('DNS_Acceptance_'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'_'+[Guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory($dir)
$filter=$false;$started=$false
function Test-Phase([string]$Name,[string]$Instruction){
    Write-Host "`n=== $Name ===";Write-Host $Instruction
    if((Read-Host 'Type READY once the mode is stable') -cne 'READY'){throw 'Capture cancelled.'}
    $prefix=Join-Path $dir $Name
    Get-NetAdapter -IncludeHidden | Select-Object Name,InterfaceDescription,ifIndex,Status | Format-Table -AutoSize | Out-String -Width 200 | Set-Content -LiteralPath ($prefix+'-adapters.txt') -Encoding UTF8
    Get-DnsClientServerAddress | Select-Object InterfaceAlias,InterfaceIndex,AddressFamily,ServerAddresses | Format-List | Out-String -Width 200 | Set-Content -LiteralPath ($prefix+'-dns.txt') -Encoding UTF8
    & $pkt list | Set-Content -LiteralPath ($prefix+'-components.txt') -Encoding UTF8;if($LASTEXITCODE -ne 0){throw 'Cannot list packet monitor components.'}
    $etl=$prefix+'.etl'
    Run-Pkt @('start','--capture','--comp','nics','--pkt-size','0','--file-name',$etl,'--file-size','32');$script:started=$true
    try{
        # Unique names prevent a cached answer from being mistaken for no leak.
        # NXDOMAIN is an expected response for these randomized subdomains.
        foreach($domain in @('example.com','example.net')){
            foreach($rr in @('A','AAAA')){
                $q='mr-'+[Guid]::NewGuid().ToString('N').Substring(0,12)+'.'+$domain
                Add-Content -LiteralPath ($prefix+'-queries.txt') -Value ($q+' '+$rr) -Encoding UTF8
                try{Resolve-DnsName -Name ($q+'.') -Type $rr -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop | Out-Null;Add-Content -LiteralPath ($prefix+'-queries.txt') -Value 'ANSWER'}catch{Add-Content -LiteralPath ($prefix+'-queries.txt') -Value ('RESULT: '+$_.Exception.Message)}
            }
        }
        Start-Sleep -Seconds 2
    }finally{if($script:started){Run-Pkt @('stop');$script:started=$false}}
    Run-Pkt @('etl2txt',$etl,'--out',($prefix+'.txt'))
    Run-Pkt @('etl2pcap',$etl,'--out',($prefix+'.pcapng'))
    Write-Host ('CAPTURED: '+$Name+' (analysis required)')
}
try{
    Run-Pkt @('filter','add','MR-DNS53','-p','53');$filter=$true
    Run-Pkt @('filter','add','MR-DNS853','-p','853')
    Test-Phase '01-before' 'Disconnect MoonRoad; keep the normal network configuration.'
    Test-Phase '02-full' 'Connect MoonRoad in full-tunnel mode; wait for stable connection.'
    Test-Phase '03-include-domain' 'Disconnect, select include-only split tunneling with example.com as the only domain, no IP rules; connect. example.net is the DIRECT control.'
    Test-Phase '04-exclude-domain' 'Disconnect, select exclude split tunneling with example.net as the only domain, no IP rules; connect. example.com is the VPN control.'
    Test-Phase '05-after' 'Disconnect MoonRoad and restore your original split tunneling settings; do not reconnect.'
    Write-Host ('DNS EVIDENCE: '+$dir)
    Write-Host 'CAPTURE COMPLETE - NOT A DNS LEAK PASS. Inspect the NIC and query name in each PCAPNG; DoH on 443 is not covered.'
}finally{
    if($started){try{Run-Pkt @('stop')}catch{Write-Warning 'Packet Monitor stop failed; use pktmon stop manually.'}}
    if($filter){try{Run-Pkt @('filter','remove')}catch{Write-Warning 'Packet Monitor filter cleanup failed; use pktmon filter remove manually.'}}
}
