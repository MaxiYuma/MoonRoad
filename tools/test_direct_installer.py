from pathlib import Path
import hashlib
import tempfile
import unittest
import json
import os
import prepare_direct_payload as direct

ROOT = Path(__file__).resolve().parent.parent

class DirectInstaller(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name).resolve()
        self.release = self.root / 'release'
        self.work = self.root / 'workspace'
        for name in ('MoonRoad.exe', 'MoonRoad.Service.DesktopBridge.exe', 'THIRD_PARTY_LICENSES.txt', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin', 'service/MoonRoad.Service.exe', *direct.CORE):
            p = self.release / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(name.encode())
        self.pins = {name: direct.digest(self.release / name) for name in direct.CORE}

    def stage(self):
        return direct.stage(ROOT, self.release, self.work, self.pins)

    def test_exact_payload_and_generated_policy(self):
        groups = self.stage()
        self.assertEqual(set(groups['service']), {'MoonRoad.Service.exe', *direct.CORE})
        self.assertEqual(len(groups['app']), 9)
        for group, files in groups.items():
            for name, sha in files.items():
                self.assertEqual(direct.digest(self.work / 'payload' / group / name), sha)
        inc = (self.work / 'MoonRoad.DirectFiles.inc').read_text(encoding='utf-8-sig')
        self.assertEqual(inc.count('Source:'), 12)
        self.assertIn('DestDir: "{app}"', inc)
        self.assertIn(r'{autopf}\MoonRoad-System\Service\core', inc)
        script = self.work / 'MoonRoadDirectLifecycle.ps1'
        text = script.read_text(encoding='utf-8-sig')
        self.assertNotIn('# @MR_', text)
        self.assertIn('function Assert-MrNativeProgramFiles', text)
        self.assertNotIn('function Initialize-MrUnifiedContainers', text)
        self.assertNotIn('function Enter-MrSystemOperation', text)
        self.assertIn(direct.digest(script), (self.work / 'MoonRoad.DirectPins.inc').read_text())
        self.assertEqual(json.loads((self.work / 'payload-inventory.json').read_text()), groups)

    def test_core_mismatch_refused(self):
        self.pins['core/xray.exe'] = '0' * 64
        with self.assertRaisesRegex(ValueError, 'Pinned payload digest differs'):
            self.stage()

    def test_existing_workspace_refused(self):
        self.work.mkdir()
        with self.assertRaisesRegex(ValueError, 'Workspace already exists'):
            self.stage()

    def test_missing_flutter_runtime_refused(self):
        (self.release / 'flutter_windows.dll').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing Flutter runtime'):
            self.stage()

    def test_unsafe_payload_names_refused(self):
        for name in ('../escape', 'a:stream', 'CON.txt', 'a/{app}', 'foo.','a//b','a\\b'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                direct.path_parts(name)

    def test_hardlink_refused(self):
        try:
            os.link(self.release / 'MoonRoad.exe', self.root / 'other')
        except OSError:
            self.skipTest('Hardlinks unavailable')
        with self.assertRaisesRegex(ValueError, 'Hard-linked'):
            self.stage()

    def test_active_build_uses_direct_engine(self):
        text = (ROOT / 'tools/Build-MoonRoadFlutterSetup.ps1').read_text(encoding='utf-8-sig')
        self.assertIn('Build-MoonRoadDirectInstaller.ps1', text)
        self.assertNotIn('Build-MoonRoadInstaller.ps1', text)
        self.assertIn('MOONROAD_DIRECT_INSTALLER=true', text)
        setup = (ROOT / 'installer/MoonRoad.Direct.iss').read_text(encoding='utf-8-sig')
        for token in ('[Files]', '[Icons]', '[UninstallDelete]', 'Uninstallable=yes', 'PrepareToInstall', 'ssPostInstall', 'usUninstall', 'GetCustomSetupExitCode'):
            self.assertIn(token, setup)
        self.assertNotIn('filesandordirs', setup)
        self.assertNotIn('restartreplace', setup)
        self.assertNotIn('MoonRoad.Bootstrap', setup)

    def test_old_staging_not_executed_or_deleted(self):
        text = (ROOT / 'tools/MoonRoadDirectLifecycle.ps1').read_text(encoding='utf-8-sig')
        self.assertNotIn('Remove-Item', text)
        self.assertNotIn('Invoke-MoonRoadInstallerHost', text)
        self.assertNotIn('Initialize-MrUnifiedContainers', text)
        self.assertIn('Old transaction evidence exists; preserve it.', text)
        self.assertIn('Existing installation or unowned product files require a separate verified migration.', text)
        self.assertIn("Set-MarkerState $marker 'preparing'", text)
        self.assertIn("Set-MarkerState $marker 'installed'", text)
        self.assertLess(text.index('Assert-Tree $service $MrServiceInventory $false $true'), text.index('New-Service -Name'))

    def test_source_pins(self):
        self.assertEqual(direct.verify_pins(ROOT), len(direct.PINNED))

if __name__ == '__main__':
    unittest.main()
