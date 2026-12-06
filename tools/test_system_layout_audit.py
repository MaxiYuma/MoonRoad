import tempfile
import unittest
from pathlib import Path
from audit_system_layout import inventory, verify_baseline, normalized_hash, classify, is_historical_note


class InventoryTests(unittest.TestCase):
    def test_patterns_and_lines(self):
        with tempfile.TemporaryDirectory() as t:
            p = Path(t) / 'worker.ps1'
            p.write_text("first\nJoin-Path $pf 'MoonRoad-InstallCoordinator'\nMoonRoad-RemovalUserRuntime-\nMoonRoad-InstallerUserRuntime-history-\n", encoding='utf-8')
            rows = inventory(Path(t))
            self.assertEqual(len(rows), 1)
            self.assertEqual([x['line'] for x in rows[0]['matches']], [2, 3, 4])

    def test_excludes_generated_and_own(self):
        with tempfile.TemporaryDirectory() as t:
            for name in ['build/worker.ps1', 'tools/audit_system_layout.py', 'worker.bin']:
                p = Path(t) / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text('MoonRoad-Service')
            self.assertEqual(inventory(Path(t)), [])

    def test_baseline_changes(self):
        base = {'files': [{'path': 'a', 'normalized_sha256': 'x'}, {'path': 'b', 'normalized_sha256': 'y'}]}
        rows = [{'path': 'a', 'normalized_sha256': 'z'}, {'path': 'c', 'normalized_sha256': 'q'}]
        self.assertEqual(verify_baseline(rows, base), {'added': ['c'], 'missing': ['b'], 'changed': ['a']})
        self.assertEqual(verify_baseline(base['files'], base), {'added': [], 'missing': [], 'changed': []})

    def test_history_scope(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            names = ['MR06B2.md', 'MR08_ProtectedCommit.md', 'docs/MR08.md',
                     'BUILD.md', 'MR08.ps1', 'MRnote.md']
            for name in names:
                p = root / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text('MoonRoad-Service', encoding='utf-8')
            self.assertEqual({r['path'] for r in inventory(root)}, set(names))
            strict = inventory(root, include_history=False)
            self.assertEqual({r['path'] for r in strict}, set(names[2:]))
            base = {'files': strict}
            (root / names[0]).unlink()
            (root / names[1]).write_text('MoonRoad-InstallerRuntime', encoding='utf-8')
            (root / 'MR99.md').write_text('MoonRoad-Uninstall-', encoding='utf-8')
            self.assertFalse(any(verify_baseline(inventory(root, include_history=False), base).values()))
            (root / 'BUILD.md').write_text('MoonRoad-InstallerRuntime', encoding='utf-8')
            (root / 'MR08.ps1').unlink()
            (root / 'new.ps1').write_text('MoonRoad-Service', encoding='utf-8')
            self.assertEqual(verify_baseline(inventory(root, include_history=False), base),
                             {'added': ['new.ps1'], 'missing': ['MR08.ps1'], 'changed': ['BUILD.md']})

    def test_history_rule_is_root_only(self):
        self.assertTrue(is_historical_note('MR06C6E_ServiceParticipant.md'))
        for name in ['docs/MR06.md', 'MR06.ps1', 'MRnotes.md', 'SECURITY.md']:
            self.assertFalse(is_historical_note(name))

    def test_unreadable_history_does_not_block_strict_check(self):
        with tempfile.TemporaryDirectory() as t:
            p = Path(t) / 'MR99.md'
            p.write_bytes(b'\x80\xff')
            self.assertEqual(inventory(Path(t), include_history=False), [])
            with self.assertRaises(ValueError):
                inventory(Path(t))

    def test_crlf_normalization(self):
        self.assertEqual(normalized_hash(b'a\r\nb\r\n'), normalized_hash(b'a\nb\n'))
        self.assertNotEqual(normalized_hash(b'a\nb\n'), normalized_hash(b'a\nc\n'))

    def test_categories(self):
        self.assertEqual(classify('BUILD.md', 'MoonRoad-Service'), 'documentation')
        self.assertEqual(classify('tools/Test-MoonRoadServiceMigration.ps1', 'MoonRoad-Service'), 'fixture-or-developer-tool')
        self.assertEqual(classify('tools/worker.ps1', 'MoonRoad-Uninstall.exe'), 'filename-or-mixed-review')
        self.assertEqual(classify('tools/worker.ps1', 'MoonRoad-Uninstall-'), 'runtime-or-build-review')

    def test_unreadable_source_refused(self):
        with tempfile.TemporaryDirectory() as t:
            (Path(t) / 'worker.ps1').write_bytes(b'\x80\xff')
            with self.assertRaises(ValueError):
                inventory(Path(t))


if __name__ == '__main__':
    unittest.main(verbosity=2)
