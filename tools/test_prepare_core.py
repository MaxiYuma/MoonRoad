"""Synthetic archive tests; never download or execute binaries."""
import hashlib
from pathlib import Path
import tempfile
import unittest
import zipfile
from prepare_core import check_core, prepare, digest


class CoreTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.dest = self.root / 'windows'
        self.dest.mkdir()
        (self.dest / 'old.txt').write_text('old')
        self.archive = self.root / 'test.zip'
        self.files = {n: n.encode() for n in ['xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat', 'LICENSE', 'LICENSE-Wintun', 'README.md']}
        self.lock = {'version': 'v1.2.3', 'required_files': list(self.files), 'binary_sha256': {n: hashlib.sha256(self.files[n]).hexdigest() for n in ['xray.exe', 'wintun.dll']}}
        self.create_archive(self.files)

    def create_archive(self, files):
        with zipfile.ZipFile(self.archive, 'w') as z:
            for name, content in files.items():
                z.writestr(name, content)
            z.writestr('unused.cmd', 'not executed')
            z.writestr('../outside.txt', 'not extracted')
        self.lock['archive_sha256'] = digest(self.archive)

    def test_success_backup_and_allowlist(self):
        backup = prepare(self.dest, self.lock, self.archive)
        check_core(self.dest, self.lock)
        self.assertTrue((backup / 'old.txt').is_file())
        self.assertFalse((self.dest / 'unused.cmd').exists())
        self.assertFalse((self.root / 'outside.txt').exists())

    def test_archive_mismatch_preserves_old(self):
        self.lock['archive_sha256'] = '0' * 64
        with self.assertRaises(ValueError):
            prepare(self.dest, self.lock, self.archive)
        self.assertTrue((self.dest / 'old.txt').is_file())

    def test_binary_mismatch_preserves_old(self):
        self.lock['binary_sha256']['xray.exe'] = '0' * 64
        with self.assertRaises(ValueError):
            prepare(self.dest, self.lock, self.archive)
        self.assertTrue((self.dest / 'old.txt').is_file())

    def test_missing_license_preserves_old(self):
        self.create_archive({n: b for n, b in self.files.items() if n != 'LICENSE-Wintun'})
        with self.assertRaises(ValueError):
            prepare(self.dest, self.lock, self.archive)
        self.assertTrue((self.dest / 'old.txt').is_file())

    def test_check_rejects_extra(self):
        prepare(self.dest, self.lock, self.archive)
        (self.dest / 'extra.cmd').touch()
        with self.assertRaises(ValueError):
            check_core(self.dest, self.lock)


if __name__ == '__main__':
    unittest.main()
