# Build the one production-layout integration candidate. No installer is run.
[CmdletBinding()]
param([string]$Compiler='S:\MoonRoad\installer\Inno Setup 7\ISCC.exe',[switch]$IntegrationCandidate,[string]$UninstallFrontend)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Plain([string]$Path,[bool]$Directory){
    $i=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    Require ($i.PSIsContainer -eq $Directory -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) ('Unexpected source object: '+$Path)
    $p=[IO.Directory]::GetParent($i.FullName)
    while($null -ne $p){$a=Get-Item -LiteralPath $p.FullName -Force -ErrorAction Stop;Require ($a.PSIsContainer -and !($a.Attributes -band [IO.FileAttributes]::ReparsePoint)) ('Unexpected source parent: '+$p.FullName);$p=$p.Parent}
}
function Hash([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()}
function Stage([string]$Source,[string]$Dest,[string]$Pin=''){
    Plain $Source $false
    $digest=Hash $Source
    if($Pin){Require ($digest -ceq $Pin) ('Reviewed hash mismatch: '+$Source)}
    $parent=[IO.Path]::GetDirectoryName($Dest)
    if(!(Test-Path -LiteralPath $parent)){[void][IO.Directory]::CreateDirectory($parent)}
    Plain $parent $true
    [IO.File]::Copy($Source,$Dest,$false)
    Require ((Hash $Dest) -ceq $digest -and (Hash $Source) -ceq $digest) ('Source changed during copy: '+$Source)
}
function StageTree([string]$Source,[string]$Dest){
    Plain $Source $true
    foreach($item in @(Get-ChildItem -LiteralPath $Source -Force -ErrorAction Stop)){
        Plain $item.FullName $item.PSIsContainer
        $target=Join-Path $Dest $item.Name
        if($item.PSIsContainer){StageTree $item.FullName $target}else{Stage $item.FullName $target}
    }
}
$workspace=$null
try{
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    Require (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Build from a normal terminal, not elevated.'
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Windows PowerShell 5.1 x64 required.'
    $repo=Split-Path -Parent $PSScriptRoot
    Plain $repo $true;Plain $Compiler $false
    $release=Join-Path $repo 'build\windows\x64\runner\Release'
    Plain $release $true
    $appExe=Join-Path $release 'MoonRoad.exe';Plain $appExe $false
    $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($appExe)
    Require ($v.ProductName -ceq 'MoonRoad' -and $v.OriginalFilename -ceq 'MoonRoad.exe' -and $v.ProductVersion -ceq '1.0.1' -and !$v.IsDebug) 'Incorrect runner metadata; rebuild Windows Release first.'
    $pins=[ordered]@{
        'MoonRoadLimitedAppPayload.psm1'='1c5ef552820d977ea4ae0296b1dfbf1ea730c2cec1f2641909b1e3728e632942'
        'MoonRoadRuntimeRetirement.psm1'='bb353317c56ae5caf04afb66edbfafd69ee1b889502adadec9c0a62106d7578a'
        'MoonRoadInstallPath.psm1'='d7e110e4649e5b1dfc032ff3f073e1eacada553b4a745eb94170dd01c124e546'
        'MoonRoadInstallerBootstrap.ps1'='75da6877f0f43d6e88f4a84811462e8a4c14b80c3c2bd5af9f5acb9f0005cb14'
        'Invoke-MoonRoadInstallerHost.ps1'='dbe919ea294957e76d6fcd8adaad3b1aed932a916370c5e20db1a0a19f89582d'
        'MoonRoadAppPayloadParticipant.psm1'='4e819d0ef9d4860279fda008d2cf92f853273e598dafc612e9588e0c573f08fb'
        'MoonRoadRuntimeStage.ps1'='895c23f578caaf08e05c8b2abacd80abb1ecd94a24417f16c581a426b25c3b2a'
        'Start-MoonRoadOriginalUserHost.ps1'='3c5ecc111c7c3bbdea8cfcc555a79115c4fdca1f124f99154b3bb1b9582be65b'
        'MoonRoadOriginalUserTransport.psm1'='fc274b37ede03e46b4d70d199b4b84e75f0f4a7d839231e7ba68ea70bb0200ae'
        'MoonRoadOriginalUserParticipant.ps1'='5c37e9cbb912f9477f75ec1b719c0780488296a52409e74e4fc841bf09a6ab6f'
        'MoonRoadUnifiedInstaller.ps1'='2cd9f1dc83909ff218840d6b1223e074dcff1a805beebd1108eadbc38c6d203d'
        'Migrate-MoonRoadUserData.ps1'='dab047ab04fc91633e04f08c7d7306d160a1fef4919ead50383d3dd73f6f2dfa'
        'MoonRoadInstallJournal.psm1'='9a4385c8e84d1ac819a39cd874745ea1cf1afd7c213446898841042d1b04b933'
        'MoonRoadLegacyRetirement.psm1'='8d41ab1bffe4f914429790884c57cdf8fc186a08336893758b1f9b4947685189'
        'MoonRoadInstallCoordinator.psm1'='4b6725c8f3ad8a7138abd72a94bc4904b29b8f55f058b7e8776400fd1aada4b6'
        'Install-MoonRoadServiceParticipant.ps1'='a186735bd60c26678ab75bf53bd62e0558ebca4932e12856be137aaf7685ee60'
        'Invoke-MoonRoadServiceCoordinatorTrial.ps1'='c195b2bdeec7f142b56c0106160050d9ce19514818d780aa97b64c0bf5b5ed3c'
        'MoonRoadServiceTrialJournal.psm1'='5efeb12a926d41f87b3bfb6d3a8556f996e9eb5e12aca6568d081a75a6781fc6'
        'MoonRoadProtectedInstallJournal.psm1'='4e256d20782e30516db5efb04fc58159234ec9276e71dc34a2b7dd01a0da3054'
        'MoonRoadRegistrationParticipant.psm1'='cd9c2a28f9c4c2216a52bdc4e39af03d721efd45eac7c93c5713da35eef84c6c'
        'MoonRoadUninstallWorker.ps1'='4b03f9a9371d3ca927a249377006ef650639f29f523004caf718d498ca0c7854'
        'MoonRoadPermanentService.ps1'='0d0e034c70619d74615488775c130d9f5ecb6e5ca044b4940580ea7700ada183'
        'MoonRoadLegacyAppRetirement.psm1'='c6e8081676f43426aa45b1d4093846cea9ce1be9690e83c76eede733ad40529d'
        'MoonRoadProtectedInstallCoordinator.psm1'='d1568cc4dce8624ada2496c38b6a8a8aef385e8573d9de822a81c0de5a3c0dee'
        'MoonRoadLegacyInventory.psm1'='0c79cd4cfe5de737a9ed13e5043d2b35fac945b6f4501d9e3e28c4b5ffbca231'
        'NovaLink_0.9.9_PayloadInventory.json'='511ec93befb210283844840e8cb1f8f66ff5d9572922a64ae6c7c1446d569c81'
    }
    foreach($n in $pins.Keys){$p=Join-Path $PSScriptRoot $n;Plain $p $false;Require ((Hash $p) -ceq $pins[$n]) ('Reviewed source mismatch: '+$n)}
    if($IntegrationCandidate){foreach($n in $pins.Keys | Where-Object {$_ -match '\.ps(m)?1$'}){$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $n),[ref]$tokens,[ref]$errors);Require (@($errors).Count -eq 0) ('PowerShell parse error in '+$n+': '+(($errors | ForEach-Object Message) -join '; '))}}
    foreach($n in @('data\app.so','data\icudtl.dat','flutter_windows.dll','MoonRoad.Service.DesktopBridge.exe','service\MoonRoad.Service.exe','core\xray.exe','core\wintun.dll','THIRD_PARTY_LICENSES.txt')){Plain (Join-Path $release $n) $false}
    Plain (Join-Path $release 'data\flutter_assets') $true
    # Existing successful build is an input, not a proof of fresh source build.
    $buildRoot=Join-Path (Split-Path -Parent $repo) 'builds'
    [void][IO.Directory]::CreateDirectory($buildRoot);Plain $buildRoot $true
    $workspace=Join-Path $buildRoot ('MoonRoad_InstallerCandidate_'+[Guid]::NewGuid().ToString('N'))
    Require (!(Test-Path -LiteralPath $workspace)) 'Candidate workspace already exists.'
    [void][IO.Directory]::CreateDirectory($workspace)
    $payload=Join-Path $workspace 'payload'
    $app=Join-Path $payload 'app';$machine=Join-Path $payload 'machine';$worker=Join-Path $payload 'worker'
    foreach($d in @($app,$machine,$worker)){[void][IO.Directory]::CreateDirectory($d);Plain $d $true}
    foreach($n in @('MoonRoad.exe','MoonRoad.Service.DesktopBridge.exe','THIRD_PARTY_LICENSES.txt')){Stage (Join-Path $release $n) (Join-Path $app $n)}
    foreach($f in @(Get-ChildItem -LiteralPath $release -File -Filter '*.dll' -Force -ErrorAction Stop)){Stage $f.FullName (Join-Path $app $f.Name)}
    StageTree (Join-Path $release 'data') (Join-Path $app 'data')
    foreach($n in @('LICENSE','COPYRIGHT.md')){Stage (Join-Path $repo $n) (Join-Path $app $n)}
    Stage (Join-Path $release 'service\MoonRoad.Service.exe') (Join-Path $machine 'MoonRoad.Service.exe')
    Stage (Join-Path $release 'core\xray.exe') (Join-Path $machine 'core\xray.exe') '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185'
    Stage (Join-Path $release 'core\wintun.dll') (Join-Path $machine 'core\wintun.dll') 'e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce'
    foreach($n in $pins.Keys){Stage (Join-Path $PSScriptRoot $n) (Join-Path $worker $n) $pins[$n]}
    if($IntegrationCandidate){
        # Compile a fixed-function windowless launcher into the payload. Its
        # exact binary is included in the manifest and protected SID-only tree.
        $framework=Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework64\v4.0.30319'
        $csc=Join-Path $framework 'csc.exe';Plain $csc $false
        $launcherSource=Join-Path $workspace 'MoonRoad.OriginalUserLauncher.cs'
        $launcher=Join-Path $workspace 'MoonRoad.OriginalUserLauncher.exe'
        $sourceText=@'
using System;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Security.Principal;
using System.Runtime.InteropServices;

internal static class OriginalUserLauncher {
    [StructLayout(LayoutKind.Sequential)] struct BasicLimits {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWorkingSet, MaxWorkingSet;
        public uint ActiveProcesses;
        public UIntPtr Affinity;
        public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] struct IoCounters {
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
    }
    [StructLayout(LayoutKind.Sequential)] struct ExtendedLimits {
        public BasicLimits Basic;
        public IoCounters Io;
        public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }
    [StructLayout(LayoutKind.Sequential)] struct StartupInfo {
        public uint Size;
        public IntPtr Reserved, Desktop, Title;
        public uint X,Y,XSize,YSize,XChars,YChars,Fill,Flags;
        public ushort ShowWindow, Reserved2Size;
        public IntPtr Reserved2, StdIn, StdOut, StdErr;
    }
    [StructLayout(LayoutKind.Sequential)] struct ProcessInfo {
        public IntPtr Process, Thread;
        public uint Pid, Tid;
    }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref ExtendedLimits limits, uint length);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern bool CreateProcess(string application, StringBuilder command, IntPtr processAttributes, IntPtr threadAttributes, bool inherit, uint flags, IntPtr environment, string directory, ref StartupInfo startup, out ProcessInfo process);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint WaitForSingleObject(IntPtr handle, uint timeout);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool TerminateProcess(IntPtr process, uint code);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool CloseHandle(IntPtr handle);
    private static int Main(string[] args) {
        IntPtr job=IntPtr.Zero;
        ProcessInfo child=new ProcessInfo();
        bool finished=false;
        try {
            if(args.Length!=2 || !Environment.Is64BitProcess || !Regex.IsMatch(args[0], @"\A[0-9a-f]{32}\z") || !Regex.IsMatch(args[1], @"\AS-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)\z")) return 1;
            using(WindowsIdentity identity=WindowsIdentity.GetCurrent()) {
                if(identity.IsSystem || identity.User==null || identity.User.Value!=args[1] || new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator)) return 1;
            }
            string root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"MoonRoad-System\Runtime\user-"+args[0]);
            string actual=Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory).TrimEnd('\\');
            if(!String.Equals(root,actual,StringComparison.OrdinalIgnoreCase)) return 1;
            string script=Path.Combine(root,"Start-MoonRoadOriginalUserHost.ps1");
            string ps=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
            if(!File.Exists(script) || !File.Exists(ps) || (File.GetAttributes(script)&FileAttributes.ReparsePoint)!=0) return 1;
            job=CreateJobObject(IntPtr.Zero,null); if(job==IntPtr.Zero) return 1;
            ExtendedLimits limits=new ExtendedLimits(); limits.Basic.Flags=0x2000; // KILL_ON_JOB_CLOSE
            if(!SetInformationJobObject(job,9,ref limits,(uint)Marshal.SizeOf(typeof(ExtendedLimits)))) return 1;
            StartupInfo startup=new StartupInfo(); startup.Size=(uint)Marshal.SizeOf(typeof(StartupInfo));
            var command=new StringBuilder("\""+ps+"\" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \""+script+"\" -Id "+args[0]+" -Sid "+args[1]);
            // No console is allocated. Bind the suspended process before running any script.
            if(!CreateProcess(ps,command,IntPtr.Zero,IntPtr.Zero,false,0x08000004,IntPtr.Zero,root,ref startup,out child)) return 1;
            if(!AssignProcessToJobObject(job,child.Process) || ResumeThread(child.Thread)==0xffffffff) return 1;
            if(WaitForSingleObject(child.Process,0xffffffff)!=0) return 1;
            uint code; if(!GetExitCodeProcess(child.Process,out code)) return 1;
            finished=true; return unchecked((int)code);
        } catch { return 1; }
        finally {
            if(child.Process!=IntPtr.Zero && !finished) { TerminateProcess(child.Process,1); WaitForSingleObject(child.Process,5000); }
            if(child.Thread!=IntPtr.Zero) CloseHandle(child.Thread);
            if(child.Process!=IntPtr.Zero) CloseHandle(child.Process);
            if(job!=IntPtr.Zero) CloseHandle(job);
        }
    }
}
'@
        [IO.File]::WriteAllText($launcherSource,$sourceText,[Text.UTF8Encoding]::new($false))
        & $csc /nologo /target:winexe /platform:x64 /optimize+ ('/out:'+$launcher) $launcherSource
        Require ($LASTEXITCODE -eq 0) 'Original-user launcher build failed.'
        Stage $launcher (Join-Path $worker 'MoonRoad.OriginalUserLauncher.exe')
        Write-Host 'PASS: MR-15C2 WINDOWLESS ORIGINAL-USER LAUNCHER BUILT'
    }
    if($IntegrationCandidate){
        # Include the limited, asInvoker uninstall entry in the app inventory.
        # The protected frontend and removal worker remain outside the app.
        $entrySource=Join-Path $PSScriptRoot 'MoonRoadUninstallEntry.cs';Plain $entrySource $false
        $entryManifest=Join-Path $PSScriptRoot 'MoonRoadUninstallEntry.manifest';Plain $entryManifest $false
        $entryIcon=Join-Path $repo 'setup_ui\assets\moonroad_uninstall.ico';Plain $entryIcon $false
        $entryTest=Join-Path $workspace 'MoonRoad.UninstallEntry.Test.exe'
        $entryExe=Join-Path $workspace 'Uninstall.exe'
        $entryArgs=@('/nologo','/platform:x64','/optimize+','/warnaserror+',('/reference:'+(Join-Path $framework 'System.Windows.Forms.dll')))
        & $csc @entryArgs /target:exe /define:MR_ENTRY_TEST /main:UninstallEntryTest ('/out:'+$entryTest) $entrySource
        Require ($LASTEXITCODE -eq 0) 'Uninstall entry policy test compilation failed.'
        & $entryTest
        Require ($LASTEXITCODE -eq 0) 'Uninstall entry policy test failed.'
        & $csc @entryArgs /target:winexe /main:UninstallEntry ('/out:'+$entryExe) ('/win32manifest:'+$entryManifest) ('/win32icon:'+$entryIcon) $entrySource
        Require ($LASTEXITCODE -eq 0) 'Uninstall entry compilation failed.'
        Stage $entryExe (Join-Path $app 'Uninstall.exe')
        Write-Host 'PASS: APP UNINSTALL ENTRY BUILT (asInvoker)'
    }
    if($IntegrationCandidate){Require (![string]::IsNullOrWhiteSpace($UninstallFrontend)) 'Branded removal frontend required; build via Build-MoonRoadFlutterSetup.ps1.';Plain $UninstallFrontend $false;Require ((Split-Path -Leaf $UninstallFrontend) -ceq 'MoonRoad-Uninstall.exe') 'Unexpected removal frontend filename.';Stage $UninstallFrontend (Join-Path $worker 'MoonRoad-Uninstall.exe')}
    Stage (Join-Path $PSScriptRoot 'MoonRoadPayloadManifest.psm1') (Join-Path $worker 'MoonRoadPayloadManifest.psm1')
    Stage (Join-Path $repo 'installer\MoonRoad.Identity.inc') (Join-Path $workspace 'MoonRoad.Identity.inc') 'f9dc3cdf0c0813f1fb356c381e34a4b5f916e7ee6e91594d957cb4631440ff95'
    Stage (Join-Path $repo 'windows\runner\resources\app_icon.ico') (Join-Path $workspace 'app_icon.ico')
    Stage (Join-Path $repo 'installer\InstallerSymbol.png') (Join-Path $workspace 'InstallerSymbol.png')
    Import-Module (Join-Path $worker 'MoonRoadPayloadManifest.psm1') -Force -ErrorAction Stop
    $manifest=Get-MrPayloadManifest $payload
    $manifestPath=Join-Path $workspace 'MoonRoadPayloadManifest.json'
    $utf8=[Text.UTF8Encoding]::new($false,$true)
    [IO.File]::WriteAllText($manifestPath,(ConvertTo-Json -InputObject $manifest -Depth 6),$utf8)
    $expected=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($manifestPath,$utf8))
    $manifestHash=Hash $manifestPath
    Assert-MrPayloadManifest -Root $payload -Manifest $expected
    Import-Module (Join-Path $worker 'MoonRoadLegacyInventory.psm1') -Force -ErrorAction Stop
    $legacy=Get-MrKnownLegacyInventory
    Write-Host ('PASS: MR-08 PINNED LEGACY INVENTORY EMBEDDED ('+(@($legacy.applicationFiles).Count+@($legacy.serviceFiles).Count)+' files)')
    $appInventory=@(Get-MrVerifiedSuccessorInventory -Root $app -Manifest $expected -Group app)
    $machineInventory=@(Get-MrVerifiedSuccessorInventory -Root $machine -Manifest $expected -Group machine)
    Require ($appInventory.Count -eq @($expected.files | Where-Object {$_.group -ceq 'app'}).Count -and $machineInventory.Count -eq 3) 'Incomplete successor inventory.'
    $lines=[Collections.Generic.List[string]]::new()
    $aliasSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($f in $expected.files){
        $source='payload\'+$f.group+'\'+$f.relative
        if($f.group -ceq 'app'){
            $sub=[IO.Path]::GetDirectoryName($f.relative)
            $dest='{app}';if($sub){$dest+='\'+$sub}
            $lines.Add(('Source: "{0}"; DestDir: "{1}"; Flags: ignoreversion' -f $source,$dest))
        }else{
            $alias='mr-'+$f.group+'-'+[IO.Path]::GetFileName($f.relative)
            Require ($aliasSet.Add($alias)) 'Duplicate embedded file name.'
            $lines.Add(('Source: "{0}"; DestName: "{1}"; Flags: dontcopy' -f $source,$alias))
        }
    }
    $lines.Add('Source: "MoonRoadPayloadManifest.json"; Flags: dontcopy')
    $template=Join-Path $repo 'installer\MoonRoad.iss';Plain $template $false
    $text=[IO.File]::ReadAllText($template)
    $marker='; @MR_PAYLOAD_ENTRIES@'
    Require ([regex]::Matches($text,[regex]::Escape($marker)).Count -eq 1) 'Installer payload marker is missing or duplicated.'
    # Never compile a modified project that could expose installation.
    Require ((Hash $template) -ceq '841e50aacb9da7775e164e98b9ea2faa46aea2d08e138ab72fa1ec39f0ec62e5') 'Installer project differs from reviewed blocked project.'
    # The uninstaller embeds the dedicated helper in its protected worker; it is never loaded from the client directory.
    $removalCsc=Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework64\v4.0.30319\csc.exe';Plain $removalCsc $false
    $removalSource=Join-Path $workspace 'MoonRoad.RemovalUserLauncher.cs';$removalLauncher=Join-Path $workspace 'MoonRoad.RemovalUserLauncher.exe'
    $removalSourceText=@'
using System;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Security.Principal;
using System.Runtime.InteropServices;

internal static class RemovalUserLauncher {
    [StructLayout(LayoutKind.Sequential)] struct BasicLimits {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWorkingSet, MaxWorkingSet;
        public uint ActiveProcesses;
        public UIntPtr Affinity;
        public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] struct IoCounters {
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
    }
    [StructLayout(LayoutKind.Sequential)] struct ExtendedLimits {
        public BasicLimits Basic;
        public IoCounters Io;
        public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }
    [StructLayout(LayoutKind.Sequential)] struct StartupInfo {
        public uint Size;
        public IntPtr Reserved, Desktop, Title;
        public uint X,Y,XSize,YSize,XChars,YChars,Fill,Flags;
        public ushort ShowWindow, Reserved2Size;
        public IntPtr Reserved2, StdIn, StdOut, StdErr;
    }
    [StructLayout(LayoutKind.Sequential)] struct ProcessInfo {
        public IntPtr Process, Thread;
        public uint Pid, Tid;
    }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref ExtendedLimits limits, uint length);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern bool CreateProcess(string application, StringBuilder command, IntPtr processAttributes, IntPtr threadAttributes, bool inherit, uint flags, IntPtr environment, string directory, ref StartupInfo startup, out ProcessInfo process);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint WaitForSingleObject(IntPtr handle, uint timeout);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool TerminateProcess(IntPtr process, uint code);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool CloseHandle(IntPtr handle);
    private static int Main(string[] args) {
        IntPtr job=IntPtr.Zero;
        ProcessInfo child=new ProcessInfo();
        bool finished=false;
        try {
            if(args.Length!=2 || !Environment.Is64BitProcess || !Regex.IsMatch(args[0], @"\A[0-9a-f]{32}\z") || !Regex.IsMatch(args[1], @"\AS-1-(5-21-\d+-\d+-\d+-\d+|12-1-\d+-\d+-\d+-\d+)\z")) return 1;
            using(WindowsIdentity identity=WindowsIdentity.GetCurrent()) {
                if(identity.IsSystem || identity.User==null || identity.User.Value!=args[1] || new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator)) return 1;
            }
            string root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"MoonRoad-System\Runtime\removal-user-"+args[0]);
            string actual=Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory).TrimEnd('\\');
            if(!String.Equals(root,actual,StringComparison.OrdinalIgnoreCase)) return 1;
            string script=Path.Combine(root,"Run.ps1");
            string ps=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
            if(!File.Exists(script) || !File.Exists(ps) || (File.GetAttributes(script)&FileAttributes.ReparsePoint)!=0) return 1;
            job=CreateJobObject(IntPtr.Zero,null); if(job==IntPtr.Zero) return 1;
            ExtendedLimits limits=new ExtendedLimits(); limits.Basic.Flags=0x2000; // KILL_ON_JOB_CLOSE
            if(!SetInformationJobObject(job,9,ref limits,(uint)Marshal.SizeOf(typeof(ExtendedLimits)))) return 1;
            StartupInfo startup=new StartupInfo(); startup.Size=(uint)Marshal.SizeOf(typeof(StartupInfo));
            var command=new StringBuilder("\""+ps+"\" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \""+script+"\"");
            // No console is allocated. Bind the suspended process before running any script.
            if(!CreateProcess(ps,command,IntPtr.Zero,IntPtr.Zero,false,0x08000004,IntPtr.Zero,root,ref startup,out child)) return 1;
            if(!AssignProcessToJobObject(job,child.Process) || ResumeThread(child.Thread)==0xffffffff) return 1;
            if(WaitForSingleObject(child.Process,0xffffffff)!=0) return 1;
            uint code; if(!GetExitCodeProcess(child.Process,out code)) return 1;
            finished=true; return unchecked((int)code);
        } catch { return 1; }
        finally {
            if(child.Process!=IntPtr.Zero && !finished) { TerminateProcess(child.Process,1); WaitForSingleObject(child.Process,5000); }
            if(child.Thread!=IntPtr.Zero) CloseHandle(child.Thread);
            if(child.Process!=IntPtr.Zero) CloseHandle(child.Process);
            if(job!=IntPtr.Zero) CloseHandle(job);
        }
    }
}
'@
    [IO.File]::WriteAllText($removalSource,$removalSourceText,[Text.UTF8Encoding]::new($false))
    & $removalCsc /nologo /target:winexe /platform:x64 /optimize+ ('/out:'+$removalLauncher) $removalSource
    Require ($LASTEXITCODE -eq 0) 'Removal-user launcher build failed.';Plain $removalLauncher $false
    $removalHash=Hash $removalLauncher;$removalBase64=[Convert]::ToBase64String([IO.File]::ReadAllBytes($removalLauncher))
    Require ($removalBase64.Length -lt 20000) 'Removal helper unexpectedly large.'
    Write-Host 'PASS: MR-15C3 WINDOWLESS REMOVAL LAUNCHER BUILT'
    # Embed the reviewed worker directly in Pascal code for the uninstaller.
    # Never execute a PowerShell script stored under the user-selected app path.
    $workerBytes=[IO.File]::ReadAllBytes((Join-Path $worker 'MoonRoadUninstallWorker.ps1'))
    Require ((Hash (Join-Path $worker 'MoonRoadUninstallWorker.ps1')) -ceq $pins['MoonRoadUninstallWorker.ps1']) 'Uninstall worker changed.'
    Require ($workerBytes.Length -gt 3 -and $workerBytes[0] -eq 239 -and $workerBytes[1] -eq 187 -and $workerBytes[2] -eq 191) 'Uninstall source encoding differs.'
    $workerText=[Text.UTF8Encoding]::new($false,$true).GetString($workerBytes,3,$workerBytes.Length-3)
    foreach($token in @('__MR_REMOVAL_HELPER_BASE64__','__MR_REMOVAL_HELPER_SHA256__')){Require ([regex]::Matches($workerText,[regex]::Escape($token)).Count -eq 1) 'Removal helper token missing or repeated.'}
    $workerText=$workerText.Replace('__MR_REMOVAL_HELPER_BASE64__',$removalBase64).Replace('__MR_REMOVAL_HELPER_SHA256__',$removalHash)
    $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseInput($workerText,[ref]$tokens,[ref]$errors)
    Require (@($errors).Count -eq 0) 'Generated removal worker has parse errors.'
    if($IntegrationCandidate){
        $direct=Join-Path $worker 'MoonRoadRemovalWorker.ps1'
        [IO.File]::WriteAllText($direct,$workerText,[Text.UTF8Encoding]::new($true));Plain $direct $false
        # The native Inno log is retained as a pinned artifact, not run for removal.
        # Direct launch of the old technical EXE must fail closed.
        $workerText="Write-Error 'Use the registered MoonRoad-Uninstall.exe.'; exit 1"
    }
    $workerBytes=[Text.UTF8Encoding]::new($false).GetBytes($workerText)
    $compressed=[IO.MemoryStream]::new()
    try{$gzip=[IO.Compression.GZipStream]::new($compressed,[IO.Compression.CompressionMode]::Compress,$true);try{$gzip.Write($workerBytes,0,$workerBytes.Length)}finally{$gzip.Dispose()};$encoded=[Convert]::ToBase64String($compressed.ToArray())}finally{$compressed.Dispose()}
    Require ($encoded.Length -lt 24000) 'Compressed uninstall command exceeds safe length.' 
    $inc=[Collections.Generic.List[string]]::new()
    $inc.Add('function MRUninstallPayload: String;');$inc.Add('begin');$inc.Add('  Result :=')
    for($i=0;$i -lt $encoded.Length;$i+=180){
        $chunk=$encoded.Substring($i,[Math]::Min(180,$encoded.Length-$i));$suffix=if($i+180 -lt $encoded.Length){' +'}else{';'}
        $inc.Add(('    '+[char]39+$chunk+[char]39+$suffix))
    }
    $inc.Add('end;')
    foreach($record in @(@{name='MRUninstallServiceHash';hash=(Hash (Join-Path $machine 'MoonRoad.Service.exe'))},@{name='MRUninstallAppHash';hash=(Hash (Join-Path $app 'MoonRoad.exe'))})){
        $inc.Add(('function '+$record.name+': String;'));$inc.Add('begin');$inc.Add(('  Result := '+[char]39+$record.hash+[char]39+';'));$inc.Add('end;')
    }
    $incPath=Join-Path $workspace 'MoonRoad.UninstallPayload.inc'
    [IO.File]::WriteAllLines($incPath,$inc,[Text.UTF8Encoding]::new($false))
    $incHash=Hash $incPath
    if($IntegrationCandidate){
        # Inner installer owns ONLY application files and the native uninstall
        # log. The outer host owns registration, service, and user data.
        $innerText=$text
        $innerText=$innerText.Replace('OutputBaseFilename=MoonRoad-Setup-Candidate-1.0.1-x64','OutputBaseFilename=MoonRoad-AppPayload')
        $innerText=$innerText.Replace('DisableProgramGroupPage=yes',"DisableProgramGroupPage=yes`r`nDisableDirPage=yes`r`nUninstallLogMode=overwrite`r`nUninstallFilesDir={autopf}\MoonRoad-System\Uninstall\{param:MRTRANSACTION|invalid}")
        $innerText=[regex]::Replace($innerText,'(?ms)^\[Tasks\]\s*.*?(?=^\[Files\])','')
        $innerText=[regex]::Replace($innerText,'(?ms)^\[Icons\]\s*.*?(?=^\[Code\])','')
        $blocked=[regex]::Match($innerText,'(?s)function InitializeSetup\(\): Boolean;\s*begin.*?\bend;')
        Require $blocked.Success 'Cannot find inner setup gate.'
        $innerGate=@'
function MRTransactionValid(): Boolean;
var S: String; I: Integer;
begin
  S := ExpandConstant('{param:MRTRANSACTION|}');
  Result := False;
  if Length(S) <> 32 then Exit;
  for I := 1 to Length(S) do
    if Pos(S[I], '0123456789abcdef') = 0 then Exit;
  Result := True;
end;
function InitializeSetup(): Boolean;
begin
  Result := MRTransactionValid() and (ExpandConstant('{param:MRAPPSTAGE|0}') = '1') and
    (CompareText(ExpandConstant('{srcexe}'), ExpandConstant('{autopf}\MoonRoad-System\Runtime\machine\MoonRoad-AppPayload.exe')) = 0);
end;
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if (ExpandConstant('{param:MRAPPDEST|}') = '') or
    (CompareText(ExpandConstant('{app}'), ExpandConstant('{param:MRAPPDEST|}')) <> 0) then
    Result := 'Unsupported application destination.';
end;
'@
        $innerText=$innerText.Replace($blocked.Value,$innerGate)
        $innerLines=@(foreach($f in $expected.files | Where-Object group -ceq 'app'){
            $sub=[IO.Path]::GetDirectoryName($f.relative);$dest='{app}';if($sub){$dest+='\'+$sub}
            'Source: "payload\app\{0}"; DestDir: "{1}"; Flags: ignoreversion' -f $f.relative,$dest
        })
        $innerFile=Join-Path $workspace 'MoonRoad.Inner.iss'
        [IO.File]::WriteAllText($innerFile,$innerText.Replace($marker,($innerLines -join "`r`n")),[Text.UTF8Encoding]::new($true))
        & $Compiler $innerFile;if($LASTEXITCODE -ne 0){throw 'Inner Inno compilation failed.'}
        $innerExe=Join-Path $workspace 'MoonRoad-AppPayload.exe';Plain $innerExe $false
        Stage $innerExe (Join-Path $worker 'MoonRoad-AppPayload.exe')
        $removalText=$innerText.Replace('MoonRoad-AppPayload','MoonRoad-RemovalPayload')
        $condition="(CompareText(ExpandConstant('{app}'), ExpandConstant('{param:MRAPPDEST|}')) <> 0) then"
        Require ($removalText.Contains($condition)) 'Missing removal shell destination gate.'
        $removalText=$removalText.Replace($condition,"(CompareText(ExpandConstant('{app}'), ExpandConstant('{param:MRAPPDEST|}')) <> 0) or (CompareText(ExpandConstant('{app}'), ExpandConstant('{autopf}\MoonRoad-System\Uninstall\{param:MRTRANSACTION|invalid}')) <> 0) then")
        $removalFile=Join-Path $workspace 'MoonRoad.Removal.iss'
        [IO.File]::WriteAllText($removalFile,$removalText.Replace($marker,'; No application files: limited user owns client placement.'),[Text.UTF8Encoding]::new($true))
        & $Compiler $removalFile;if($LASTEXITCODE -ne 0){throw 'Protected removal shell compilation failed.'}
        $removalExe=Join-Path $workspace 'MoonRoad-RemovalPayload.exe';Plain $removalExe $false
        Stage $removalExe (Join-Path $worker 'MoonRoad-RemovalPayload.exe')
        # The child executable is included in the outer manifest after its own
        # compilation. There is no self-referential digest.
        $manifest=Get-MrPayloadManifest $payload
        [IO.File]::WriteAllText($manifestPath,(ConvertTo-Json -InputObject $manifest -Depth 6),$utf8)
        $expected=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($manifestPath,$utf8));$manifestHash=Hash $manifestPath
        Assert-MrPayloadManifest -Root $payload -Manifest $expected
        $outerLines=[Collections.Generic.List[string]]::new();$extract=[Collections.Generic.List[string]]::new();$aliases=@{};$index=0
        foreach($f in $expected.files){
            $index++;$alias='mr-{0:D6}.bin' -f $index;$key=$f.group+'\'+$f.relative;$aliases[$key]=$alias
            $outerLines.Add(('Source: "payload\{0}"; DestName: "{1}"; Flags: dontcopy' -f $key,$alias))
            $extract.Add(('  ExtractTemporaryFile('+[char]39+$alias+[char]39+');'))
        }
        $outerLines.Add('Source: "MoonRoadPayloadManifest.json"; Flags: dontcopy')
        $extract.Add("  ExtractTemporaryFile('MoonRoadPayloadManifest.json');")
        $bootstrapInc=[Collections.Generic.List[string]]::new()
        $bootstrapInc.Add('procedure ExtractMRBootstrapPayload;');$bootstrapInc.Add('begin');foreach($l in $extract){$bootstrapInc.Add($l)};$bootstrapInc.Add('end;')
        $values=[ordered]@{MRBootstrapAlias=$aliases['worker\MoonRoadInstallerBootstrap.ps1'];MRBootstrapHash=$pins['MoonRoadInstallerBootstrap.ps1'];MRManifestHash=$manifestHash;MRStageAlias=$aliases['worker\MoonRoadRuntimeStage.ps1'];MRStageHash=$pins['MoonRoadRuntimeStage.ps1']}
        foreach($n in $values.Keys){$bootstrapInc.Add(('function '+$n+': String;'));$bootstrapInc.Add('begin');$bootstrapInc.Add(('  Result := '+[char]39+$values[$n]+[char]39+';'));$bootstrapInc.Add('end;')}
        $bootstrapIncPath=Join-Path $workspace 'MoonRoad.BootstrapPayload.inc';[IO.File]::WriteAllLines($bootstrapIncPath,$bootstrapInc,[Text.UTF8Encoding]::new($false))
        $outerTemplate=Join-Path $repo 'installer\MoonRoad.Bootstrap.iss';Plain $outerTemplate $false
        Require ((Hash $outerTemplate) -ceq '470ffc16646ad68969002b3c5af2856b45e714c20c27334bd28fe7ffcefacb58') 'Outer installer template differs.'
        $outerText=[IO.File]::ReadAllText($outerTemplate);$outerMarker='; @MR_BOOTSTRAP_ENTRIES@'
        Require ([regex]::Matches($outerText,[regex]::Escape($outerMarker)).Count -eq 1) 'Outer marker missing or duplicated.'
        $outerFile=Join-Path $workspace 'MoonRoad.Bootstrap.iss';[IO.File]::WriteAllText($outerFile,$outerText.Replace($outerMarker,($outerLines -join "`r`n")),[Text.UTF8Encoding]::new($true))
        & $Compiler $outerFile;if($LASTEXITCODE -ne 0){throw 'Outer Inno compilation failed.'}
        Assert-MrPayloadManifest -Root $payload -Manifest $expected
        Require ((Hash $manifestPath) -ceq $manifestHash) 'Outer manifest changed during compile.'
        $exe=Join-Path $workspace 'MoonRoad-Setup.exe';Plain $exe $false
        $engineVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
        Require (([string]$engineVersion.FileDescription).TrimEnd() -ceq 'MoonRoad Setup' -and ([string]$engineVersion.ProductName).TrimEnd() -ceq 'MoonRoad') 'Installer engine branding differs.'
        Write-Host 'PASS: INSTALLER ENGINE BRANDING' -ForegroundColor Green
        Write-Host 'PASS: MR-14 LIMITED CLIENT INTEGRATION BUILD (frontend only)' -ForegroundColor Green
        Write-Host ('Installer: '+$exe);Write-Host ('SHA256: '+(Hash $exe));Write-Host ('Manifest: '+$manifestPath);Write-Host ('Manifest SHA256: '+$manifestHash)
        exit 0
    }
    $generated=Join-Path $workspace 'MoonRoad.iss'
    [IO.File]::WriteAllText($generated,$text.Replace($marker,($lines -join "`r`n")),[Text.UTF8Encoding]::new($true))
    $generatedHash=Hash $generated
    Write-Host ('PASS: MR-06C6E.7 FULL PAYLOAD STAGED ('+$expected.files.Count+' files)')
    & $Compiler $generated
    if($LASTEXITCODE -ne 0){throw 'Inno Setup compilation failed.'}
    Assert-MrPayloadManifest -Root $payload -Manifest $expected
    Require ((Hash $manifestPath) -ceq $manifestHash -and (Hash $generated) -ceq $generatedHash -and (Hash $incPath) -ceq $incHash) 'Build inputs changed during compilation.'
    $exe=Join-Path $workspace 'MoonRoad-Setup-Candidate-1.0.1-x64.exe'
    Plain $exe $false;Require ((Get-Item -LiteralPath $exe).Length -gt 0) 'Empty installer output.'
    Write-Host 'PASS: MR-06C6E.7 INSTALLER CANDIDATE BUILT (installation disabled)' -ForegroundColor Green
    Write-Host ('Installer: '+$exe);Write-Host ('SHA256: '+(Hash $exe));Write-Host ('Manifest: '+$manifestPath);Write-Host ('Manifest SHA256: '+$manifestHash)
    exit 0
}catch{
    Write-Error $_.Exception.Message -ErrorAction Continue
    if($null -ne $workspace){Write-Host ('Build evidence: '+$workspace)}
    exit 1
}
