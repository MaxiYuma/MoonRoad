# Read-only Windows PowerShell 5.1 regression test. Execute only the actual
# validator and administrator discovery function bodies, not the installer or uninstall worker entrypoints.
[CmdletBinding()]param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -cne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use Windows PowerShell 5.1 x64.'}
$pf=[Environment]::GetFolderPath('ProgramFiles')
$knownFile=Join-Path $PSHOME 'powershell.exe'
if(!(Test-Path -LiteralPath $knownFile -PathType Leaf)){throw 'Known test file missing.'}
$missing=Join-Path $pf ('__mr_missing_'+[guid]::NewGuid().ToString('N'))
if(Test-Path -LiteralPath $missing){throw 'Unexpected test path collision.'}
foreach($name in @('MoonRoadRuntimeStage.ps1','MoonRoadUninstallWorker.ps1')){
    $tokens=$null;$errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw ('Source syntax error: '+$name)}
    $defs=@($ast.FindAll({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -cin @('Get-MrRootAdministratorSids','Assert-MrNativeProgramFiles','Assert-MrProgramFilesDescriptor')},$true))
    if($defs.Count -ne 3 -or @($defs | Select-Object -ExpandProperty Name -Unique).Count -ne 3){throw ('Expected one validator: '+$name)}
    $definition=[scriptblock]::Create(($defs | ForEach-Object {$_.Extent.Text}) -join "`n")
    & {
        . $definition
        $cases=@(
            @{Name='root create folders';Root=$true;Ace='(A;;0x4;;;AU)';Ok=$true},
            @{Name='root create files and folders';Root=$true;Ace='(A;;0x6;;;AU)';Ok=$true},
            @{Name='Program Files create files';Root=$false;Ace='(A;;0x2;;;AU)';Ok=$false},
            @{Name='Program Files create folders';Root=$false;Ace='(A;;0x4;;;AU)';Ok=$false},
            @{Name='root delete child';Root=$true;Ace='(A;;0x46;;;AU)';Ok=$false},
            @{Name='root write attributes';Root=$true;Ace='(A;;0x100;;;AU)';Ok=$false},
            @{Name='root write EA';Root=$true;Ace='(A;;0x10;;;AU)';Ok=$false},
            @{Name='root delete';Root=$true;Ace='(A;;SD;;;AU)';Ok=$false},
            @{Name='root write DAC';Root=$true;Ace='(A;;WD;;;AU)';Ok=$false},
            @{Name='root write owner';Root=$true;Ace='(A;;WO;;;AU)';Ok=$false},
            @{Name='root generic write';Root=$true;Ace='(A;;GW;;;AU)';Ok=$false},
            @{Name='root generic all';Root=$true;Ace='(A;;GA;;;AU)';Ok=$false},
            @{Name='inherit-only modify';Root=$false;Ace='(A;OICIIO;FA;;;AU)';Ok=$true},
            @{Name='read execute';Root=$false;Ace='(A;;FRFX;;;BU)';Ok=$true},
            @{Name='incident full control';Root=$true;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='administrator incident full control';Root=$true;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)';Admins=@('S-1-5-21-1-2-3-1001');Ok=$true},
            @{Name='administrator multiple root grants';Root=$true;Ace='(A;;WDWO;;;S-1-5-21-1-2-3-1001)(A;;0x40;;;S-1-5-21-1-2-3-1002)';Admins=@('S-1-5-21-1-2-3-1001','S-1-5-21-1-2-3-1002');Ok=$true},
            @{Name='different administrator is not the grantee';Root=$true;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)';Admins=@('S-1-5-21-1-2-3-1002');Ok=$false},
            @{Name='administrator grant does not excuse a different user';Root=$true;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)(A;;0x40;;;S-1-5-21-1-2-3-1002)';Admins=@('S-1-5-21-1-2-3-1001');Ok=$false},
            @{Name='administrator grant does not excuse broad group';Root=$true;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)(A;;WD;;;AU)';Admins=@('S-1-5-21-1-2-3-1001','S-1-5-11');Ok=$false},
            @{Name='administrator grant in Program Files remains blocked';Root=$false;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)';Admins=@('S-1-5-21-1-2-3-1001');Ok=$false},
            @{Name='administrator grant in root generic allow';Root=$true;Ace='(A;;GA;;;S-1-5-21-1-2-3-1001)';Admins=@('S-1-5-21-1-2-3-1001');Ok=$true},
            @{Name='broad group cannot be treated as an account';Root=$true;Ace='(A;;FA;;;BU)';Admins=@('S-1-5-32-545');Ok=$false},
            @{Name='same SID earlier deny';Root=$true;Ace='(D;;0x000D0150;;;S-1-5-21-1-2-3-1001)(A;OICI;FA;;;S-1-5-21-1-2-3-1001)';Ok=$true},
            @{Name='same SID later deny';Root=$true;Ace='(A;OICI;FA;;;S-1-5-21-1-2-3-1001)(D;;0x000D0150;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='different SID deny';Root=$true;Ace='(D;;0x000D0150;;;S-1-5-21-1-2-3-1002)(A;;FA;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='inherit only deny';Root=$true;Ace='(D;OICIIO;0x000D0150;;;S-1-5-21-1-2-3-1001)(A;;FA;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='partial deny';Root=$true;Ace='(D;;0x000C0150;;;S-1-5-21-1-2-3-1001)(A;;FA;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='Program Files creation remains blocked';Root=$false;Ace='(D;;0x000D0150;;;S-1-5-21-1-2-3-1001)(A;;FA;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='generic allow not exempted';Root=$true;Ace='(D;;0x000D0150;;;S-1-5-21-1-2-3-1001)(A;;GA;;;S-1-5-21-1-2-3-1001)';Ok=$false},
            @{Name='same SID split denies';Root=$true;Ace='(D;;0x000C0000;;;S-1-5-21-1-2-3-1001)(D;;0x00010150;;;S-1-5-21-1-2-3-1001)(A;;FA;;;S-1-5-21-1-2-3-1001)';Ok=$true},
            @{Name='same SID later independent grant';Root=$true;Ace='(D;;0x000D0150;;;S-1-5-21-1-2-3-1001)(A;;FA;;;S-1-5-21-1-2-3-1001)(A;;0x40;;;S-1-5-21-1-2-3-1002)';Ok=$false}
        )
        foreach($c in $cases){
            $raw=[Security.AccessControl.RawSecurityDescriptor]::new(('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)'+$c.Ace))
            $accepted=$true
            $admins=@();if($c.ContainsKey('Admins')){$admins=@($c.Admins)}
            try{Assert-MrProgramFilesDescriptor $raw $c.Root 'fixture' $admins}catch{if($_.Exception.Message -notlike 'Untrusted Program Files modification rights.*'){throw};$accepted=$false}
            if($accepted -ne $c.Ok){throw ('ACL fixture failed: '+$c.Name)}
            Write-Host ('PASS: '+$name+' / '+$c.Name)
        }
        $badOwner=[Security.AccessControl.RawSecurityDescriptor]::new('O:BUD:P(A;;FA;;;BA)')
        $admin=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
        $nullDacl=[Security.AccessControl.RawSecurityDescriptor]::new([Security.AccessControl.ControlFlags]::DiscretionaryAclPresent,$admin,$admin,$null,$null)
        foreach($raw in @($badOwner,$nullDacl)){
            try{Assert-MrProgramFilesDescriptor $raw $false 'fixture';throw 'Unexpected acceptance of unsafe owner or null DACL.'}catch{if($_.Exception.Message -notlike 'Untrusted Program Files ancestor:*'){throw}}
        }
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
        try{
            $principal=[Security.Principal.WindowsPrincipal]::new($identity)
            $resolved=@(Get-MrRootAdministratorSids)
            if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and $resolved.Count){throw 'Non-elevated token acquired administrator trust.'}
        }finally{$identity.Dispose()}
        Write-Host ('PASS: '+$name+' administrator trust is not available to a non-elevated token')
        Assert-MrNativeProgramFiles $pf
        Write-Host ('PASS: '+$name+' real Program Files and all ancestors')
        try{Assert-MrNativeProgramFiles $knownFile;throw 'Unexpected acceptance of a file.'}catch{if($_.Exception.Message -cne 'Invalid Program Files ancestor.'){throw}}
        Write-Host ('PASS: '+$name+' rejects non-directory')
        try{Assert-MrNativeProgramFiles $missing;throw 'Unexpected acceptance of a missing path.'}catch{if($_.CategoryInfo.Category -ne [System.Management.Automation.ErrorCategory]::ObjectNotFound){throw}}
        Write-Host ('PASS: '+$name+' rejects missing path')
    }
}
$pathModule=Import-Module (Join-Path $PSScriptRoot 'MoonRoadInstallPath.psm1') -Scope Local -Force -PassThru -ErrorAction Stop
try{
    $expected=Join-Path $pf 'MoonRoad'
    $actual=Assert-MrApplicationDestination -Path $expected
    if($actual -ine $expected){throw 'Default application destination differs.'}
    Write-Host 'PASS: DEFAULT APPLICATION DESTINATION (real read-only path)'
    & $pathModule {
        $sid='S-1-5-21-1-2-3-1001'
        $raw=[Security.AccessControl.RawSecurityDescriptor]::new(('O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;OICI;FA;;;'+$sid+')'))
        Assert-MrProgramFilesDescriptor $raw $true 'fixture' @($sid)
        $refused=$false
        try{Assert-MrProgramFilesDescriptor $raw $true 'fixture' @()}catch{if($_.Exception.Message -notlike 'Untrusted Program Files modification rights.*'){throw};$refused=$true}
        if(!$refused){throw 'Standard placement policy accepted an unverified root account.'}
        $refused=$false
        try{Assert-MrProgramFilesDescriptor $raw $false 'fixture' @($sid)}catch{if($_.Exception.Message -notlike 'Untrusted Program Files modification rights.*'){throw};$refused=$true}
        if(!$refused){throw 'Standard placement policy accepted unsafe non-root ACL.'}
    }
    Write-Host 'PASS: APPLICATION PLACEMENT SHARED DESCRIPTOR FIXTURES'
}finally{Remove-Module -ModuleInfo $pathModule -ErrorAction Stop}
Write-Host 'PASS: NATIVE PROGRAM FILES VALIDATORS (read only)'

# Read-only recovery contract tests: exercise the exact embedded bootstrap
# functions with mocked filesystem, process, service and task operations.
# No system paths, locks, or ACLs are actually written.
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'MoonRoadInstallerBootstrap.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw ('Bootstrap syntax error: '+($errors | ForEach-Object Message | Out-String))}
$names=@('Need','Get-MrInterruptedStageEntries','Repair-MrInterruptedCleanStage')
$defs=@($ast.FindAll({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -cin $names},$true))
if($defs.Count -ne $names.Count){throw 'Expected one embedded recovery implementation.'}
$definition=[scriptblock]::Create(($defs | ForEach-Object {$_.Extent.Text}) -join "`n")
& {
    . $definition
    $fakePf=Join-Path $pf '__mr_read_only_fixture'
    $system=Join-Path $fakePf 'MoonRoad-System';$runtime=Join-Path $system 'Runtime';$base=Join-Path $system 'Installer';$destination=Join-Path $fakePf 'MoonRoad'
    $uninstall=Join-Path $system 'Uninstall';$registration='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1'
    $sid='S-1-5-21-1-2-3-1001';$userName='user-'+('a'*32);$history='machine-history-'+('b'*32)
    function Item([string]$Parent,[string]$Name,[bool]$Directory=$true,[bool]$Reparse=$false){
        $attr=if($Reparse){[IO.FileAttributes]::ReparsePoint}elseif($Directory){[IO.FileAttributes]::Directory}else{[IO.FileAttributes]::Normal}
        [pscustomobject]@{Name=$Name;FullName=(Join-Path $Parent $Name);PSIsContainer=$Directory;Attributes=$attr}
    }
    function Test-Path {param([string]$LiteralPath) return $state.Paths.ContainsKey($LiteralPath)}
    function Get-ChildItem {
        [CmdletBinding()]param([string]$LiteralPath,[switch]$Force)
        if(!$state.Children.ContainsKey($LiteralPath)){throw 'Unexpected filesystem enumeration in recovery fixture.'}
        $state.Children[$LiteralPath]
    }
    function Assert-MrSystemContainerAcl([string]$Path){if(!$state.Paths.ContainsKey($Path) -or $state.BadContainer -ieq $Path){throw 'Fixture invalid system container.'}}
    function Assert-MrExistingRuntimeRoot([string]$Path){if(!$state.Paths.ContainsKey($Path)){throw 'Fixture missing coordinator.'}}
    function Assert-MrExistingRuntimeFile([string]$Path){if(!$state.Paths.ContainsKey($Path)){throw 'Fixture missing lock.'}}
    function Assert-MrExistingRuntimeObject([string]$Path,[bool]$Directory,[string]$Reader=''){
        if(!$state.Paths.ContainsKey($Path) -or !$Directory -or ($Reader -cne '' -and $Reader -cne $sid)){throw 'Fixture invalid protected runtime.'}
    }
    function Get-MrCompletedStageItems([string]$Path,[string]$Reader=''){
        if($state.BadTree -ieq $Path){throw 'Fixture invalid staged descendant.'}
        Assert-MrExistingRuntimeObject $Path $true $Reader
        [void]$state.Validated.Add($Path)
        $Path
    }
    function Get-CimInstance {
        [CmdletBinding()]param([string]$ClassName)
        if($ClassName -ceq 'Win32_Service'){$state.Services}
        elseif($ClassName -ceq 'Win32_Process'){$state.Processes}
        else{throw 'Unexpected CIM query.'}
    }
    function Get-ScheduledTask {[CmdletBinding()]param() $state.Tasks}
    function Move-MrInterruptedStageDirectory([string]$Source,[string]$Target){
        if($state.Validated.Count -ne $state.ExpectedMoves -or !$state.Paths.ContainsKey($Source) -or $state.Paths.ContainsKey($Target)){throw 'Recovery moved before full validation or collided.'}
        if($Target -cnotmatch '\\(?:machine|user)-history-[0-9a-f]{32}$'){throw 'Invalid independent history name.'}
        $state.Paths.Remove($Source);$state.Paths[$Target]=$true
        [void]$state.Moves.Add([pscustomobject]@{Source=$Source;Target=$Target})
    }
    $cases=@(
        @{Name='clean machine and user stage';Kind='pair';Ok=$true;Moves=2},
        @{Name='clean machine only';Kind='machine';Ok=$true;Moves=1},
        @{Name='clean user only';Kind='user';Ok=$true;Moves=1},
        @{Name='history only no action';Kind='history';Ok=$true;Moves=0},
        @{Name='update untouched with orphan';Kind='update';Ok=$false;Moves=0},
        @{Name='migration untouched with orphan';Kind='migration';Ok=$false;Moves=0},
        @{Name='unknown runtime refused';Kind='unknown';Ok=$false;Moves=0},
        @{Name='file masquerading as runtime refused';Kind='file';Ok=$false;Moves=0},
        @{Name='reparse runtime refused';Kind='reparse';Ok=$false;Moves=0},
        @{Name='unsafe runtime container refused';Kind='container';Ok=$false;Moves=0},
        @{Name='coordinator active refused';Kind='active';Ok=$false;Moves=0},
        @{Name='registered product refused';Kind='registration';Ok=$false;Moves=0},
        @{Name='application files refused';Kind='destination';Ok=$false;Moves=0},
        @{Name='service files refused';Kind='servicefiles';Ok=$false;Moves=0},
        @{Name='uninstaller artifacts refused';Kind='uninstall';Ok=$false;Moves=0},
        @{Name='registered service refused';Kind='service';Ok=$false;Moves=0},
        @{Name='scheduled task refused';Kind='task';Ok=$false;Moves=0},
        @{Name='old worker refused';Kind='process';Ok=$false;Moves=0},
        @{Name='runtime command line refused';Kind='command';Ok=$false;Moves=0},
        @{Name='invalid descendant prevents all moves';Kind='tree';Ok=$false;Moves=0}
    )
    foreach($c in $cases){
        $state=@{Paths=@{};Children=@{};Services=@();Processes=@();Tasks=@();Validated=[Collections.Generic.List[string]]::new();Moves=[Collections.Generic.List[object]]::new();ExpectedMoves=$c.Moves;BadContainer='';BadTree=''}
        foreach($p in @($system,$runtime,$uninstall)){$state.Paths[$p]=$true}
        $state.Children[$uninstall]=@()
        $items=@(Item $runtime $history)
        if($c.Kind -ne 'history' -and $c.Kind -ne 'user'){$items+=@(Item $runtime 'machine')}
        if($c.Kind -ne 'history' -and $c.Kind -ne 'machine'){$items+=@(Item $runtime $userName)}
        $mode='clean'
        switch($c.Kind){
            'update' {$mode='update'}
            'migration' {$mode='migration'}
            'unknown' {$items+=@(Item $runtime 'service-stage-unrecognized')}
            'file' {$items=@(Item $runtime 'machine' $false)}
            'reparse' {$items=@(Item $runtime 'machine' $true $true)}
            'container' {$state.BadContainer=$runtime}
            'active' {$state.Paths[$base]=$true;$state.Paths[(Join-Path $base 'transaction.lock')]=$true;$state.Children[$base]=@((Item $base 'transaction.lock' $false),(Item $base 'active'))}
            'registration' {$state.Paths[$registration]=$true}
            'destination' {$state.Paths[$destination]=$true}
            'servicefiles' {$state.Paths[(Join-Path $system 'Service')]=$true}
            'uninstall' {$state.Children[$uninstall]=@(Item $uninstall 'evidence')}
            'service' {$state.Services=@([pscustomobject]@{Name='MoonRoad.Service';PathName='unrelated'})}
            'task' {$state.Tasks=@([pscustomobject]@{TaskName='MoonRoad-InstallerUser-test'})}
            'process' {$state.Processes=@([pscustomobject]@{Name='MoonRoad.OriginalUserLauncher.exe';ProcessId=($PID+1);ExecutablePath='';CommandLine=''})}
            'command' {$state.Processes=@([pscustomobject]@{Name='powershell.exe';ProcessId=($PID+1);ExecutablePath='';CommandLine=($runtime+'\machine\Invoke-MoonRoadInstallerHost.ps1')})}
            'tree' {$state.BadTree=Join-Path $runtime $userName}
        }
        foreach($entry in $items){$state.Paths[$entry.FullName]=$true}
        $state.Children[$runtime]=$items
        $ok=$true;$failure=''
        try{Repair-MrInterruptedCleanStage -Pf $fakePf -Sid $sid -Destination $destination -ExpectedMode $mode}catch{$ok=$false;$failure=$_.Exception.Message}
        if($ok -ne $c.Ok -or $state.Moves.Count -ne $c.Moves){throw ('Interrupted staging fixture failed: '+$c.Name+' / '+$failure)}
        Write-Host ('PASS: interrupted stage / '+$c.Name)
    }
}
Write-Host 'PASS: INTERRUPTED CLEAN STAGE RECOVERY (mocked, no filesystem changes)'
