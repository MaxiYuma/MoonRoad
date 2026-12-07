"""Static source regression checks only; not Windows runtime tests."""
import hashlib
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parent.parent

def read(name):
    return (ROOT/name).read_text(encoding='utf-8-sig')

class Consolidation(unittest.TestCase):
    def test_service_paths(self):
        for name in ['tools/MoonRoadPermanentService.ps1','tools/MoonRoadUninstallWorker.ps1','windows/service/xray_controller.cpp']:
            self.assertIn('MoonRoad-System',read(name),name)
    def test_layout_contract(self):
        s=read('tools/MoonRoadSystemLayout.psm1')
        self.assertIn("$coordinator=Join-Path $root 'Installer'",s)
        self.assertIn("$service=Join-Path $root 'Service'",s)
    def test_gate_identity(self):
        for name in ['tools/MoonRoadRuntimeStage.ps1','tools/MoonRoadUninstallWorker.ps1']:
            self.assertIn(r'Global\MoonRoad.SystemOperation.v1',read(name))
    def test_bootstrap_guard(self):
        s=read('tools/MoonRoadInstallerBootstrap.ps1')
        self.assertLess(s.index('$operation=Enter-MrSystemOperation'),s.index('Initialize-MrUnifiedContainers $pf'))
        self.assertLess(s.index('Assert-MrNoFlatLayout $pf'),s.index('Initialize-MrUnifiedContainers $pf'))
    def test_native_uninstall(self):
        self.assertIn(r'MoonRoad-System\Uninstall',read('tools/MoonRoadUninstallEntry.cs'))
    def test_archive_pins(self):
        s=read('tools/Archive-MoonRoadPreReleaseLayout.ps1')
        for name in ['MoonRoadRuntimeStage.ps1','MoonRoadProtectedInstallJournal.psm1']:
            self.assertIn(hashlib.sha256((ROOT/'tools'/name).read_bytes()).hexdigest(),s)
    def test_terminal_preservation(self):
        s=read('tools/MoonRoadUninstallWorker.ps1')
        self.assertIn('Unrecognized or deliberately preserved evidence',s)
        self.assertIn('Get-MrRootRetirementPlan',s)
    def test_acl_flag_numeric_conversion(self):
        expected = '(([int]$ace.AceFlags) -band ([int][Security.AccessControl.AceFlags]::InheritOnly)) -ne 0'
        unsafe = '$ace.AceFlags -band [Security.AccessControl.AceFlags]::InheritOnly'
        for name in ['tools/MoonRoadRuntimeStage.ps1','tools/MoonRoadUninstallWorker.ps1']:
            source = read(name)
            self.assertEqual(source.count(expected),1,name)
            self.assertNotIn(unsafe,source,name)
    def test_native_program_files_parent_contract(self):
        bodies = []
        for name in ['tools/MoonRoadRuntimeStage.ps1','tools/MoonRoadUninstallWorker.ps1']:
            source = read(name)
            body = source.split('function Assert-MrNativeProgramFiles([string]$Path){',1)[1].split('\n}',1)[0]
            self.assertIn('$i=$i.Parent',body)
            self.assertIn('$i -isnot [IO.DirectoryInfo] -or !$i.Exists',body)
            self.assertNotIn('PSIsContainer',body)
            self.assertIn('[int][IO.FileAttributes]::ReparsePoint',body)
            descriptor = source.split('function Assert-MrProgramFilesDescriptor(',1)[1].split('\n}',1)[0]
            self.assertIn('Untrusted Program Files modification rights.',descriptor)
            self.assertIn('(-bnot 0x6)',descriptor)
            self.assertIn('0x520D0156',descriptor)
            self.assertIn('Assert-MrProgramFilesDescriptor $raw $volumeRoot $i.FullName $rootAdministrators',body)
            self.assertIn('$rootAdministrators=@(Get-MrRootAdministratorSids)',body)
            self.assertIn('$blocked -and $VolumeRoot -and $ordinary -and $sid -cin $RootAdministratorSids',descriptor)
            self.assertIn('$sid -in $trusted',descriptor)
            discovery=source.split('function Get-MrRootAdministratorSids {',1)[1].split('\n}',1)[0]
            self.assertIn('WindowsIdentity]::GetCurrent()',discovery)
            self.assertIn('if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){return}',discovery)
            self.assertIn("$member.ObjectClass -ceq 'User'",discovery)
            self.assertIn("S-1-5-32-544",discovery)
            self.assertNotIn('Set-Acl',discovery)
            self.assertNotIn('Set-Acl',descriptor)
            body += discovery
            body += descriptor
            bodies.append(body)
        self.assertEqual(*bodies)
    def test_diagnostic_advisory_only(self):
        s=read('setup_ui/windows/runner/install_engine.h')
        self.assertIn('if(exited && !committed_ && (code==7 || code==43))',s)
        body=s.split('static std::string AclDiagnostic(bool* risk = nullptr) {',1)[1].split('static std::wstring RegistryValue',1)[0]
        self.assertIn('if(!NormalUser())',body)
        self.assertIn('OPEN_EXISTING',body)
        self.assertNotIn('CREATE_ALWAYS',body)
        self.assertNotIn('SetFileSecurity',body)
        self.assertNotIn('SetNamedSecurityInfo',body)
        self.assertIn("key: const Key('saveInstallDiagnostic')",read('setup_ui/lib/install_main.dart'))
    def test_gui_does_not_duplicate_elevated_acl_policy(self):
        s=read('setup_ui/windows/runner/install_engine.h')
        start=s.split('Map Start(HWND hwnd,const Map& m){',1)[1].split('Map StartRemoval',1)[0]
        self.assertNotIn('AclDiagnostic(',start)
        self.assertNotIn('acl_risk',start)
        self.assertNotIn('aclRisk',start)
        self.assertLess(start.index('VerifyHash(file_)'),start.index('ShellExecuteExW'))
        self.assertIn('L"runas"',start)
        self.assertIn('if(process_ || committed_ || !NormalUser())',start)
        policy=s.split('static bool DangerousAclGrant',1)[1].split('static std::string AclDiagnostic',1)[0]
        self.assertIn('dangerous & ~(FILE_ADD_FILE | FILE_ADD_SUBDIRECTORY)',policy)
        self.assertIn('error == ERROR_SUCCESS',policy)
        self.assertIn('FILE_DELETE_CHILD | DELETE | WRITE_DAC | WRITE_OWNER',policy)
        self.assertIn('NO_POSITIVE_RISK_OBSERVED (not security approval)',s)
        self.assertIn('UNSAFE_PATH_ACCESS_OBSERVED',s)
        backend=read('setup_ui/lib/local_install_backend.dart')
        self.assertNotIn("started['aclRisk']",backend)
        self.assertIn("!verified && code == 43 && state['aclRejected'] == true",backend)
        self.assertIn('Value("aclRejected"),Value(code==43)',s)
        self.assertNotIn('Value("aclRisk"),Value(acl_risk)',s)
        ui=read('setup_ui/lib/install_main.dart')
        self.assertIn('unsafeWindowsPermissions',ui)
        self.assertNotIn('The elevated installer was not started.',ui)
    def test_elevated_path_guard_still_precedes_mutation(self):
        bootstrap=read('tools/MoonRoadInstallerBootstrap.ps1')
        self.assertLess(bootstrap.index('Assert-MrNativeProgramFiles $pf'),bootstrap.index('Initialize-MrUnifiedContainers $pf'))
        self.assertLess(bootstrap.index('Assert-MrNativeProgramFiles $pf'),bootstrap.index('Initialize-MrInstallerRuntime -SourceRoot'))
        stage=read('tools/MoonRoadRuntimeStage.ps1').split('function Initialize-MrUnifiedContainers([string]$Pf){',1)[1]
        self.assertLess(stage.index('Assert-MrNativeProgramFiles $Pf'),stage.index('Ensure-MrSystemContainer $root'))
        uninstall=read('tools/MoonRoadUninstallWorker.ps1')
        self.assertIn('Assert-MrNativeProgramFiles $pf',uninstall)
    def test_dedicated_acl_exit_and_current_log(self):
        bootstrap=read('tools/MoonRoadInstallerBootstrap.ps1')
        self.assertEqual(bootstrap.count('exit 73'),1)
        self.assertLess(bootstrap.index('exit 73'),bootstrap.index('Initialize-MrUnifiedContainers $pf'))
        self.assertIn('if($code -notin @(0,1,2))',bootstrap)
        outer=read('installer/MoonRoad.Bootstrap.iss')
        self.assertIn('if Code = 73 then',outer)
        self.assertIn('if MRAclRejected then Result := 43;',outer)
        self.assertIn('if MRConfirmedRollback then Result := 42;',outer)
        self.assertIn('Flags: dontcopy',read('tools/Build-MoonRoadInstaller.ps1'))
        backend=read('setup_ui/lib/local_install_backend.dart')
        self.assertIn('directory.list(followLinks: false)',backend)
        self.assertIn('collectInstallLog(Directory.systemTemp, attempt)',backend)
        self.assertIn('marker.hasMatch(line)',backend)
        self.assertIn('Random.secure()',backend)
        self.assertIn('candidates.take(64)',backend)
        self.assertIn('file.read(maxBytes + 1)',backend)
        self.assertIn('/MRATTEMPT=',read('setup_ui/windows/runner/install_engine.h'))
    def test_default_app_path_reuses_system_path_guard(self):
        source=read('tools/MoonRoadInstallPath.psm1')
        self.assertIn(". (Join-Path $PSScriptRoot 'MoonRoadRuntimeStage.ps1')",source)
        self.assertNotIn('function Assert-MrNativeProgramFiles',source)
        self.assertNotIn('function Get-MrRootAdministratorSids',source)
        self.assertNotIn('RootAdministratorSids',source)
        placement=source.split('function Assert-MrApplicationDestination(',1)[1]
        branch=placement.split('if($canonical -ieq $normal){',1)[1].split('\n    }',1)[0]
        self.assertEqual(branch.strip().splitlines(),['Assert-MrNativeProgramFiles $pf','        return $canonical'])
        self.assertLess(placement.index('if($LimitedClient)'),placement.index('if($canonical -ieq $normal){'))
        self.assertLess(placement.index('if($canonical -ieq $normal){'),placement.index('while($null -ne $parent)'))
        self.assertIn('Destination parent permits untrusted writes or deletion:',placement)
        self.assertIn('Unsafe destination ancestor.',placement)
        self.assertIn('Export-ModuleMember -Function Assert-MrApplicationDestination,Test-MrLimitedClientDestination',source)
        host=read('tools/Invoke-MoonRoadInstallerHost.ps1')
        self.assertLess(host.index('Protected worker differs from manifest.'),host.index("Import-Module (Join-Path $machine 'MoonRoadInstallPath.psm1')"))
        self.assertIn('Assert-MrApplicationDestination -Path $Destination',host)
        self.assertIn('Assert-MrApplicationDestination -Path ([string]$p.registration.newApp)',read('tools/MoonRoadAppPayloadParticipant.psm1'))
        native=read('tools/Test-MoonRoadNativeProgramFiles.ps1')
        self.assertIn('DEFAULT APPLICATION DESTINATION (real read-only path)',native)
        self.assertIn('Standard placement policy accepted an unverified root account.',native)
    def test_hotfix_release_identity(self):
        self.assertIn('version: 1.0.1+83',read('pubspec.yaml'))
        self.assertIn("const version = '1.0.1';",read('lib/main.dart'))
        host=read('tools/Invoke-MoonRoadInstallerHost.ps1')
        registration=read('tools/MoonRoadRegistrationParticipant.psm1')
        self.assertIn("$reg.DisplayVersion -cin @('1.0.0','1.0.1')",host)
        self.assertIn('$previousVersion=[string]$reg.DisplayVersion',host)
        self.assertIn("$p.registration.previousVersion -cin @('1.0.0','1.0.1')",registration)
        self.assertIn("Assert-MrrIdentity $Snapshot $C.old 'MoonRoad' $C.previousVersion",registration)
        self.assertIn("DisplayVersion='1.0.1'",registration)
        self.assertIn("'MoonRoad' '1.0.1'",registration)
        self.assertIn("('MoonRoad', '1.0.0') || ('MoonRoad', '1.0.1')",read('setup_ui/lib/local_install_backend.dart'))
        self.assertIn('MoonRoad-Setup-1.0.1-x64.exe',read('tools/Pack-MoonRoadFlutterSetup.ps1'))
    def test_dns_scope(self):
        s=read('tools/Test-MoonRoadDnsAcceptance.ps1')
        for phase in ['01-before','02-full','03-include-domain','04-exclude-domain','05-after']:
            self.assertIn(phase,s)
        self.assertIn('DoH on 443 is not covered',s)
        self.assertNotIn('Set-DnsClientServerAddress',s)
    def test_interrupted_clean_stage_recovery_guard(self):
        source=read('tools/MoonRoadInstallerBootstrap.ps1')
        call='Repair-MrInterruptedCleanStage -Pf $pf -Sid $sid -Destination $Destination -ExpectedMode $ExpectedMode'
        self.assertEqual(source.count(call),1)
        self.assertLess(source.index('$operation=Enter-MrSystemOperation'),source.index(call))
        self.assertLess(source.index('Assert-MrNativeProgramFiles $pf'),source.index(call))
        self.assertLess(source.index('Need (!$recover)'),source.index(call))
        self.assertLess(source.index(call),source.index('Initialize-MrUnifiedContainers $pf'))
        body=source.split('function Repair-MrInterruptedCleanStage(',1)[1].split('\n$operation=$null',1)[0]
        self.assertIn("$ExpectedMode -ceq 'clean'",body)
        self.assertIn('Assert-MrSystemContainerAcl $runtime',body)
        for guard in ['Coordinator evidence exists','Registered installation exists','Application destination exists','Service files exist','Uninstaller evidence exists','Existing service references runtime','MoonRoad task exists','A previous runtime process remains']:
            self.assertLess(body.index(guard),body.index('Move-MrInterruptedStageDirectory $move.Source $move.Target'))
        self.assertLess(body.index('Get-MrCompletedStageItems $source $reader'),body.index('foreach($move in $moves)'))
        self.assertIn('[Guid]::NewGuid().ToString',body)
        for forbidden in ('Remove-Item','::Delete','Set-Acl','Import-Module','Invoke-Expression','Start-Process'):
            self.assertNotIn(forbidden,body)
        classifier=source.split('function Get-MrInterruptedStageEntries(',1)[1].split('function Move-MrInterruptedStageDirectory',1)[0]
        self.assertIn('ReparsePoint',classifier)
        self.assertIn("entry.Name -ceq 'machine'",classifier)
        self.assertIn('Unrecognized runtime',classifier)
        self.assertIn('[IO.Directory]::Move($Source,$Target)',source)
        self.assertIn('Pending or unowned runtime; preserve evidence.',read('tools/MoonRoadRuntimeStage.ps1'))
    def test_interrupted_clean_stage_native_fixture_is_mocked(self):
        source=read('tools/Test-MoonRoadNativeProgramFiles.ps1')
        self.assertIn('Repair-MrInterruptedCleanStage -Pf $fakePf',source)
        self.assertIn('invalid descendant prevents all moves',source)
        self.assertIn('coordinator active refused',source)
        self.assertIn('INTERRUPTED CLEAN STAGE RECOVERY (mocked, no filesystem changes)',source)
if __name__=='__main__': unittest.main()
