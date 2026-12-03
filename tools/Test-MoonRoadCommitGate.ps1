# MR-06C6E.5: exercise the durable journal, then inventory the actual release.
# No live installation or elevation. No secrets read or printed.
[CmdletBinding()]
param([switch]$JournalOnly)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Expect-Refused([scriptblock]$Action){$refused=$false;try{& $Action | Out-Null}catch{$refused=$true};Require $refused 'Invalid transition was accepted.'}
function Assert-Plain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force
    Require ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected file type or reparse point.'
}
try {
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Use 64-bit Windows PowerShell 5.1.'
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Use a normal terminal.'
    Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallJournal.psm1') -Force
    $id=[Guid]::NewGuid().ToString('N');$planHash='a'*64
    $root=Join-Path ([IO.Path]::GetTempPath()) ('MoonRoad-master-journal-'+$id)
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    $acl.SetOwner($identity.User)
    foreach($sid in @($identity.User.Value,'S-1-5-18','S-1-5-32-544')){
        $rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow')
        $acl.AddAccessRule($rule)
    }
    Require (!(Test-Path -LiteralPath $root)) 'Unexpected fixture root collision.'
    [void][IO.Directory]::CreateDirectory($root,$acl)
    Assert-Plain $root $true
    function Add([string]$Event,[string]$Step=''){Add-MrJournalEvent -Directory $dir -Id $id -PlanHash $planHash -Event $Event -Step $Step | Out-Null}
    $steps=@('backup','payload','data','service','registration','verify')
    try {
        $dir=Join-Path $root 'commit';[void][IO.Directory]::CreateDirectory($dir)
        Add 'begin';Expect-Refused {Add 'commit'};Expect-Refused {Add 'intent' 'service'}
        foreach($step in $steps){Add 'intent' $step;Expect-Refused {Add 'commit'};Add 'done' $step}
        Add 'commit';Require ((Get-MrRecoveryAction $dir) -ceq 'finish-commit-only') 'Commit recovery direction wrong.'
        Expect-Refused {Add 'rollback'};Add 'finalized'
        Require ((Get-MrRecoveryAction $dir) -ceq 'none') 'Finalized commit not recognized.'
        Write-Output 'PASS: master commit requires all participants and verification; committed state never rolls back'
        foreach($failedStep in $steps){
            $dir=Join-Path $root ('fail-'+$failedStep);[void][IO.Directory]::CreateDirectory($dir)
            Add 'begin'
            foreach($step in $steps){Add 'intent' $step;if($step -ceq $failedStep){break};Add 'done' $step}
            Require ((Get-MrRecoveryAction $dir) -ceq 'rollback-required') 'Interrupted intent not recognized.'
            Add 'rollback';Expect-Refused {Add 'rolled-back'}
            $s=Read-MrJournal $dir;$attempted=@($s.attempted);[Array]::Reverse($attempted)
            foreach($step in $attempted){Add 'undo-intent' $step;Expect-Refused {Add 'rolled-back'};Add 'undo-done' $step}
            Add 'rolled-back';Require ((Get-MrRecoveryAction $dir) -ceq 'finish-rollback-only') 'Rollback recovery direction wrong.'
            Add 'finalized';Require ((Get-MrRecoveryAction $dir) -ceq 'none') 'Finalized rollback not recognized.'
        }
        Write-Output 'PASS: all six interrupted participant intents included in reverse rollback'
        $dir=Join-Path $root 'pending';[void][IO.Directory]::CreateDirectory($dir);Add 'begin'
        [IO.File]::WriteAllText((Join-Path $dir '000002.json.pending'),'partial')
        Expect-Refused {Read-MrJournal $dir};Expect-Refused {Add 'intent' 'backup'}
        $dir=Join-Path $root 'tamper';[void][IO.Directory]::CreateDirectory($dir);Add 'begin';Add 'intent' 'backup'
        $eventPath=Join-Path $dir '000001.json';[IO.File]::AppendAllText($eventPath,' ')
        Expect-Refused {Read-MrJournal $dir}
        Write-Output 'PASS: interrupted journal write and altered hash chain refused'
    }finally{Remove-Item -LiteralPath $root -Recurse -Force}
    if($JournalOnly){Write-Output 'PASS: MR-06C6E.5 JOURNAL SELFTEST (fixture only)';exit 0}
    # Read the actual legacy uninstall registration through the same 64-bit view as the installer.
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
    try{
        $key=$base.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1',$false)
        Require ($null -ne $key) 'Legacy registration missing.'
        try{
            Require ($key.GetValue('DisplayName','') -ceq 'NovaLink' -and $key.GetValue('DisplayVersion','') -eq '0.9.9') 'Unexpected installed product.'
            $old=[IO.Path]::GetFullPath([string]$key.GetValue('InstallLocation','')).TrimEnd('\')
            Require ($old -match '^[A-Za-z]:\\.+') 'Unexpected old install path.'
            Assert-Plain $old $true
            $uninstall=[string]$key.GetValue('UninstallString','')
            Require ($uninstall -match '^"([^"]+\\unins\d+\.exe)"$') 'Unexpected uninstall command.'
            $uninstaller=$Matches[1];Require ((Split-Path -Parent $uninstaller) -ieq $old) 'Uninstaller is outside registered folder.'
            Assert-Plain $uninstaller $false;Assert-Plain ([IO.Path]::ChangeExtension($uninstaller,'.dat')) $false
            $valueCount=@($key.GetValueNames()).Count
        }finally{$key.Dispose()}
    }finally{$base.Dispose()}
    Write-Output ('PASS: legacy AppId, path, uninstaller and .dat located; registry values='+$valueCount)
    $repo=Split-Path -Parent $PSScriptRoot
    $release=Join-Path $repo 'build\windows\x64\runner\Release'
    Assert-Plain $release $true
    $required=@('MoonRoad.exe','MoonRoad.Service.DesktopBridge.exe','service\MoonRoad.Service.exe','core\xray.exe','core\wintun.dll','THIRD_PARTY_LICENSES.txt','flutter_windows.dll')
    foreach($name in $required){Assert-Plain (Join-Path $release $name) $false}
    $pinned=@{'core\xray.exe'='1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185';'core\wintun.dll'='e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'}
    foreach($name in $pinned.Keys){Require ((Get-FileHash -LiteralPath (Join-Path $release $name) -Algorithm SHA256).Hash -ieq $pinned[$name]) ('Unexpected pinned core hash: '+$name)}
    Assert-Plain (Join-Path $release 'data') $true
    foreach($name in @('LICENSE','COPYRIGHT.md')){Assert-Plain (Join-Path $repo $name) $false}
    # Enumerate without following directory reparse points. Capture every file
    # that the C1 installer ships, not arbitrary developer files in Release.
    $files=[Collections.Generic.List[object]]::new()
    foreach($name in $required){if($name -cne 'flutter_windows.dll'){$files.Add((Get-Item -LiteralPath (Join-Path $release $name)))}}
    foreach($f in @(Get-ChildItem -LiteralPath $release -File -Force -Filter '*.dll')){Assert-Plain $f.FullName $false;$files.Add($f)}
    $queue=[Collections.Generic.Queue[string]]::new();$queue.Enqueue((Join-Path $release 'data'))
    $dataCount=0
    while($queue.Count -gt 0){
        $dir=$queue.Dequeue();Assert-Plain $dir $true
        foreach($item in @(Get-ChildItem -LiteralPath $dir -Force)){
            Assert-Plain $item.FullName $item.PSIsContainer
            if($item.PSIsContainer){$queue.Enqueue($item.FullName)}else{$files.Add($item);$dataCount++}
        }
    }
    Require ($dataCount -gt 0) 'Empty Flutter data payload.'
    $lines=[Collections.Generic.List[string]]::new();$total=[long]0
    foreach($f in @($files | Sort-Object FullName)){
        $relative=$f.FullName.Substring($release.Length+1)
        Require ($relative -notmatch '[\r\n\t]') 'Unexpected payload filename.'
        $hash=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $lines.Add($relative+"`t"+$f.Length+"`t"+$hash);$total+=$f.Length
    }
    foreach($name in @('LICENSE','COPYRIGHT.md')){
        $f=Get-Item -LiteralPath (Join-Path $repo $name);$hash=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $lines.Add($name+"`t"+$f.Length+"`t"+$hash);$total+=$f.Length
    }
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($lines -join "`n")))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
    Write-Output ('PASS: full installer payload inventory; files='+$lines.Count+'; bytes='+$total+'; SHA256='+$digest)
    Write-Output 'PASS: MR-06C6E.5 MASTER JOURNAL AND PAYLOAD PREFLIGHT (read-only live state)'
    exit 0
}catch{Write-Error ('MR-06C6E.5: '+$_.Exception.Message) -ErrorAction Continue;exit 1}
