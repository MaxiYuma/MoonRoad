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
            self.assertIn('Untrusted Program Files modification rights.',body)
            bodies.append(body)
        self.assertEqual(*bodies)
    def test_dns_scope(self):
        s=read('tools/Test-MoonRoadDnsAcceptance.ps1')
        for phase in ['01-before','02-full','03-include-domain','04-exclude-domain','05-after']:
            self.assertIn(phase,s)
        self.assertIn('DoH on 443 is not covered',s)
        self.assertNotIn('Set-DnsClientServerAddress',s)
if __name__=='__main__': unittest.main()
