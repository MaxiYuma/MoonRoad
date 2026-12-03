# Fixture-only cleanup + read-only live path selection. Never elevate this script.
[CmdletBinding()]
param([switch]$FixtureOnly)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Refuse([scriptblock]$Action){$refused=$false;try{& $Action | Out-Null}catch{$refused=$true};Require $refused 'Unsafe action accepted.'}
function New-Dir([string]$p){[void][IO.Directory]::CreateDirectory($p)}
function Write-Text([string]$p,[string]$s){[IO.File]::WriteAllText($p,$s,[Text.UTF8Encoding]::new($false))}
function Entry([string]$root,[string]$relative){return @{relative=$relative;sha256=(Get-FileHash -LiteralPath (Join-Path $root $relative) -Algorithm SHA256).Hash.ToLowerInvariant()}}
try{
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Use 64-bit Windows PowerShell 5.1.'
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Use a normal terminal.'
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallJournal.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadLegacyRetirement.psm1') -Force
    $id=[Guid]::NewGuid().ToString('N')
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-retirement-fixture-'+$id)
    Require (!(Test-Path -LiteralPath $root)) 'Fixture collision.'
    $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false);$acl.SetOwner($identity.User)
    foreach($sid in @($identity.User.Value,'S-1-5-18','S-1-5-32-544')){
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    [void][IO.Directory]::CreateDirectory($root,$acl)
    try{
        $old=Join-Path $root 'NovaLink';New-Dir $old
        $new=Join-Path $root 'MoonRoad'
        Require ((Get-MrMigrationDestination -LegacyDirectory $old) -ieq $new) 'Default sibling path incorrect.'
        Refuse {Get-MrMigrationDestination -LegacyDirectory $old -RequestedDirectory $old}
        Refuse {Get-MrMigrationDestination -LegacyDirectory $old -RequestedDirectory (Join-Path $old 'MoonRoad')}
        Refuse {Get-MrMigrationDestination -LegacyDirectory $old -RequestedDirectory $root}
        New-Dir $new;Refuse {Get-MrMigrationDestination -LegacyDirectory $old}
        Write-Output 'PASS: automatic sibling destination; existing and overlapping targets refused'
        New-Dir (Join-Path $old 'data')
        Write-Text (Join-Path $old 'NovaLink.exe') 'old fixture app'
        Write-Text (Join-Path $old 'data\asset.bin') 'old fixture asset'
        Write-Text (Join-Path $old 'personal.txt') 'not owned by installer'
        Write-Text (Join-Path $new 'MoonRoad.exe') 'new fixture app'
        $oldDataRoot=Join-Path $root 'AppData\NovaLink';$newDataRoot=Join-Path $root 'AppData\MoonRoad'
        $oldData=Join-Path $oldDataRoot 'NovaLink';$newData=Join-Path $newDataRoot 'MoonRoad'
        New-Dir $oldData;New-Dir $newData
        foreach($d in @($oldData,$newData)){Write-Text (Join-Path $d 'settings.json') 'fixture settings';Write-Text (Join-Path $d 'flutter_secure_storage.dat') 'fixture bytes, not DPAPI'}
        $plan=[ordered]@{version=1;id=$id;retirements=@(
            @{oldRoot=$old;newRoot=$new;retire=@((Entry $old 'NovaLink.exe'),(Entry $old 'data\asset.bin'));successor=@((Entry $new 'MoonRoad.exe'))},
            @{oldRoot=$oldDataRoot;newRoot=$newDataRoot;retire=@((Entry $oldDataRoot 'NovaLink\settings.json'),(Entry $oldDataRoot 'NovaLink\flutter_secure_storage.dat'));successor=@((Entry $newDataRoot 'MoonRoad\settings.json'),(Entry $newDataRoot 'MoonRoad\flutter_secure_storage.dat'))}
        )}
        $json=ConvertTo-Json -InputObject $plan -Depth 10 -Compress;$digest=Get-MrPlanDigest $json
        $dir=Join-Path $root 'journal';New-Dir $dir
        function Add([string]$Event,[string]$Step=''){Add-MrJournalEvent -Directory $dir -Id $id -PlanHash $digest -Event $Event -Step $Step | Out-Null}
        Add 'begin';Refuse {Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson $json}
        Require (Test-Path -LiteralPath (Join-Path $old 'NovaLink.exe')) 'Early cleanup modified files.'
        foreach($step in @('backup','payload','data','service','registration','verify')){Add 'intent' $step;Add 'done' $step};Add 'commit'
        Refuse {Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson ($json+' ')}
        $vault=Join-Path $newData 'flutter_secure_storage.dat';Write-Text $vault 'unexpected changed successor'
        Refuse {Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson $json}
        Require (Test-Path -LiteralPath (Join-Path $old 'NovaLink.exe')) 'Successor check modified source.'
        Write-Text $vault 'fixture bytes, not DPAPI'
        $asset=Join-Path $old 'data\asset.bin';Write-Text $asset 'unexpected changed source'
        Refuse {Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson $json}
        Require (Test-Path -LiteralPath (Join-Path $old 'NovaLink.exe')) 'Prevalidation deleted another file.'
        Write-Text $asset 'old fixture asset'
        Write-Output 'PASS: pre-commit, unbound plan, changed destination and changed source refused'
        # Simulate interruption after one manifest entry was already retired.
        [IO.File]::Delete((Join-Path $old 'NovaLink.exe'))
        $r=Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson $json
        Require ($r.RemovedFiles -eq 3 -and @($r.RetainedLegacyRoots).Count -eq 1 -and $r.RetainedLegacyRoots[0] -ieq $old) 'Unexpected cleanup result.'
        Require ((Test-Path -LiteralPath (Join-Path $old 'personal.txt')) -and !(Test-Path -LiteralPath $oldDataRoot) -and (Test-Path -LiteralPath $vault)) 'Cleanup damaged unknown or successor file.'
        Require (([IO.File]::ReadAllText((Join-Path $old 'personal.txt'))) -ceq 'not owned by installer') 'Unknown file changed.'
        $r=Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson $json
        Require ($r.RemovedFiles -eq 0) 'Repeated cleanup was not idempotent.'
        Add 'finalized';Refuse {Invoke-MrLegacyRetirement -JournalDirectory $dir -PlanJson $json}
        Write-Output 'PASS: manifest-bound forward cleanup; foreign file preserved; retry succeeds'
    }finally{
        # All paths here are generated fixture paths; no live root is ever passed to the cleanup function.
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
    }
    if(!$FixtureOnly){
        $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
        try{
            $key=$base.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1',$false)
            Require ($null -ne $key) 'Legacy registration not found.'
            try{
                Require ($key.GetValue('DisplayName','') -ceq 'NovaLink' -and $key.GetValue('DisplayVersion','') -eq '0.9.9') 'Unexpected installed product.'
                $legacy=[string]$key.GetValue('InstallLocation','');$destination=Get-MrMigrationDestination -LegacyDirectory $legacy
                Write-Output ('PASS: installed path: '+$legacy+' -> '+$destination)
            }finally{$key.Dispose()}
        }finally{$base.Dispose()}
        $appData=[Environment]::GetFolderPath('ApplicationData')
        $legacyData=Join-Path $appData 'NovaLink\NovaLink';$destinationData=Join-Path $appData 'MoonRoad\MoonRoad'
        Require ((Test-Path -LiteralPath $legacyData -PathType Container) -and !(Test-Path -LiteralPath $destinationData)) 'Unexpected data layout; no cleanup authorized.'
        Write-Output 'PASS: live AppData migration paths; destination absent (read-only)'
    }
    Write-Output 'PASS: MR-06C6E.6 PATH AND RETIREMENT FIXTURES (live state unchanged)'
    exit 0
}catch{Write-Error ('MR-06C6E.6: '+$_.Exception.Message) -ErrorAction Continue;exit 1}
