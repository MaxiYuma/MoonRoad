#!/usr/bin/env python3
"""Prepare only the pinned upstream core; no application or CMake changes."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import urllib.request
import uuid
import zipfile

MAX_ARCHIVE = 128 * 1024 * 1024
MAX_UNPACKED = 256 * 1024 * 1024
VERSION_FILE = 'NOVALINK_CORE_VERSION.txt'


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def check_core(directory, lock):
    expected = set(lock['required_files']) | {VERSION_FILE}
    if not directory.is_dir():
        raise ValueError('Core directory missing; run preparation.')
    if {p.name for p in directory.iterdir()} != expected:
        raise ValueError('Core directory has missing or extra files; prepare a clean copy.')
    for name in expected:
        path = directory / name
        if path.is_symlink() or not path.is_file() or not path.stat().st_size:
            raise ValueError(f'Invalid core file: {name}')
    if (directory / VERSION_FILE).read_text(encoding='ascii').strip() != lock['version']:
        raise ValueError('Core version mismatch.')
    for name, sha in lock['binary_sha256'].items():
        if digest(directory / name) != sha.lower():
            raise ValueError(f'Binary hash mismatch: {name}')


def download(url, archive):
    request = urllib.request.Request(url, headers={'User-Agent': 'NovaLink-build'})
    with urllib.request.urlopen(request, timeout=60) as response, archive.open('wb') as out:
        if not response.geturl().startswith('https://'):
            raise ValueError('Non-HTTPS response refused.')
        total = 0
        while chunk := response.read(1024 * 1024):
            total += len(chunk)
            if total > MAX_ARCHIVE:
                raise ValueError('Archive exceeds size limit.')
            out.write(chunk)


def extract_verified(archive, stage, lock):
    if archive.stat().st_size > MAX_ARCHIVE or digest(archive) != lock['archive_sha256'].lower():
        raise ValueError('Pinned archive SHA-256 mismatch or size limit exceeded.')
    with zipfile.ZipFile(archive) as z:
        selected = []
        for name in lock['required_files']:
            entries = [i for i in z.infolist() if i.filename == name]
            if len(entries) != 1 or entries[0].is_dir() or not entries[0].file_size:
                raise ValueError(f'Missing, empty or duplicate archive member: {name}')
            selected.append(entries[0])
        if sum(i.file_size for i in selected) > MAX_UNPACKED:
            raise ValueError('Unpacked core exceeds size limit.')
        # Exact root filenames only, never extractall or execute archive scripts.
        for entry in selected:
            with z.open(entry) as source, (stage / entry.filename).open('xb') as dest:
                shutil.copyfileobj(source, dest)
    (stage / VERSION_FILE).write_text(lock['version'] + '\n', encoding='ascii')
    check_core(stage, lock)


def prepare(destination, lock, archive=None):
    parent = destination.parent
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.core-stage-', dir=parent) as temporary:
        temp = Path(temporary)
        if archive is None:
            archive = temp / 'core.zip'
            download(lock['url'], archive)
        stage = temp / 'verified'
        stage.mkdir()
        extract_verified(archive, stage, lock)
        backup = None
        if destination.exists():
            if destination.is_symlink() or not destination.is_dir():
                raise ValueError('Unexpected core destination.')
            backup = parent / ('.core-backup-' + uuid.uuid4().hex)
            os.replace(destination, backup)
        try:
            os.replace(stage, destination)
        except BaseException:
            if backup is not None:
                os.replace(backup, destination)
            raise
        return backup


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--check', action='store_true')
    modes.add_argument('--archive', type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    lock = json.loads((root / 'tools/core.lock.json').read_text(encoding='utf-8'))
    destination = root / 'vendor/xray/windows'
    try:
        if args.check:
            check_core(destination, lock)
        else:
            backup = prepare(destination, lock, args.archive)
            if backup is not None:
                print('Previous core preserved:', backup)
        print('CORE CHECK PASSED:', lock['version'])
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(1, f'CORE STOPPED: {error}\n')


if __name__ == '__main__':
    main()
