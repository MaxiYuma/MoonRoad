"""Stage direct Inno inputs. No installers or system operations are executed."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import stat
import sys

ROOT = Path(__file__).resolve().parent.parent
CORE = {
    'core/xray.exe': '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185',
    'core/wintun.dll': 'e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce',
}
POLICY = (
    'Get-MrSystemContainerSddl', 'Assert-MrSystemContainerAcl', 'Ensure-MrSystemContainer',
    'Get-MrRootAdministratorSids', 'Assert-MrProgramFilesDescriptor', 'Assert-MrNativeProgramFiles', 'Assert-MrNoFlatLayout',
)
PINNED = {
    'installer/MoonRoad.Direct.iss', 'installer/MoonRoad.Identity.inc',
    'tools/MoonRoadDirectLifecycle.ps1', 'tools/MoonRoadRuntimeStage.ps1',
    'tools/prepare_direct_payload.py', 'tools/Build-MoonRoadDirectInstaller.ps1',
    'tools/Build-MoonRoadFlutterSetup.ps1',
}


def need(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def plain(path, directory=False):
    # Reject every reparse/symlink ancestor, including Windows junctions.
    for i, p in enumerate((path, *path.parents)):
        s = p.lstat()
        need(not stat.S_ISLNK(s.st_mode) and not (getattr(s, 'st_file_attributes', 0) & 0x400), f'Unsafe path: {p}')
        need(stat.S_ISDIR(s.st_mode) if i or directory else stat.S_ISREG(s.st_mode), f'Unexpected object: {p}')
        if not i and not directory:
            need(s.st_nlink == 1, f'Hard-linked build input: {p}')


def verify_pins(repo):
    p = repo / 'tools/direct_installer_pins.json'
    plain(p)
    pins = json.loads(p.read_bytes())
    need(pins.get('schema') == 1 and set(pins.get('files', {})) == PINNED, 'Unexpected direct installer pin inventory')
    for name, sha in pins['files'].items():
        path = repo / name
        plain(path)
        need(digest(path) == sha, f'Direct installer source digest differs: {name}')
    return len(PINNED)


def path_parts(relative):
    parts = relative.split('/')
    for part in parts:
        need(part and part not in ('.', '..') and not part.endswith(('.', ' ')) and
             not re.search(r'[\\/:*?"<>|{}\x00-\x1f]', part) and
             not re.match(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)', part, re.I),
             f'Unsafe payload name: {relative}')
    return parts


def copy(source, destination, expected=None):
    plain(source)
    sha = digest(source)
    need(expected is None or sha == expected, f'Pinned payload digest differs: {source}')
    destination.parent.mkdir(parents=True, exist_ok=True)
    plain(destination.parent, True)
    with source.open('rb') as src, destination.open('xb') as dst:
        shutil.copyfileobj(src, dst)
    need(digest(destination) == sha and digest(source) == sha, f'Payload changed during copy: {source}')
    return sha


def tree(source):
    plain(source, True)
    for p in sorted(source.iterdir(), key=lambda p: p.name.casefold()):
        s = p.lstat()
        if stat.S_ISDIR(s.st_mode):
            yield from tree(p)
        else:
            plain(p)
            yield p


def ps_quote(s):
    return "'" + s.replace("'", "''") + "'"


def extract_policy(source):
    definitions = []
    for name in POLICY:
        # Source is pinned. Only the exact top-level function definitions are
        # copied, not the staging entrypoint or any other executable statements.
        found = re.findall(r'^function ' + re.escape(name) + r'(?=[ (\r\n])[^\n]*\n.*?^}', source, re.M | re.S)
        # Regex above must not include multiple bodies; bounded by first top-level closing brace.
        need(len(found) == 1, f'Expected one top-level definition: {name}')
        definitions.append(found[0])
    return '\n'.join(definitions)


def stage(repo, release, workspace, core_pins=CORE):
    plain(repo, True)
    plain(release, True)
    need(not workspace.exists(), 'Workspace already exists')
    plain(workspace.parent, True)
    workspace.mkdir()
    plain(workspace, True)
    groups = {'app': {}, 'service': {}}
    seen = set()
    entries = []

    def add(group, relative, source, expected=None):
        parts = path_parts(relative)
        key = (group, relative.casefold())
        need(key not in seen, f'Duplicate payload name: {relative}')
        seen.add(key)
        sha = copy(source, workspace / 'payload' / group / Path(*parts), expected)
        groups[group][relative] = sha
        src = '\\'.join(['payload', group, *parts])
        dest = '{app}' if group == 'app' else r'{autopf}\MoonRoad-System\Service'
        if len(parts) > 1:
            dest += '\\' + '\\'.join(parts[:-1])
        entries.append(f'Source: "{src}"; DestDir: "{dest}"; Flags: ignoreversion')

    for n in ('MoonRoad.exe', 'MoonRoad.Service.DesktopBridge.exe', 'THIRD_PARTY_LICENSES.txt'):
        add('app', n, release / n)
    dlls = sorted(release.glob('*.dll'), key=lambda p: p.name.casefold())
    need(any(p.name.casefold() == 'flutter_windows.dll' for p in dlls), 'Missing Flutter runtime')
    for p in dlls:
        add('app', p.name, p)
    plain(release / 'data/app.so')
    plain(release / 'data/icudtl.dat')
    plain(release / 'data/flutter_assets', True)
    for p in tree(release / 'data'):
        add('app', p.relative_to(release).as_posix(), p)
    for n in ('LICENSE', 'COPYRIGHT.md'):
        add('app', n, repo / n)
    add('service', 'MoonRoad.Service.exe', release / 'service/MoonRoad.Service.exe')
    for n, sha in core_pins.items():
        add('service', n, release / n, sha)
    for n in ('MoonRoad.Direct.iss', 'MoonRoad.Identity.inc', 'InstallerSymbol.png'):
        copy(repo / 'installer' / n, workspace / n)
    copy(repo / 'windows/runner/resources/app_icon.ico', workspace / 'app_icon.ico')
    source = (repo / 'tools/MoonRoadRuntimeStage.ps1').read_text(encoding='utf-8-sig')
    policy = extract_policy(source)
    template = (repo / 'tools/MoonRoadDirectLifecycle.ps1').read_text(encoding='utf-8-sig')
    inventories = []
    for group, name in [('app', 'MrAppInventory'), ('service', 'MrServiceInventory')]:
        items = [f'    {ps_quote(k.replace("/", chr(92)))}={ps_quote(v)}' for k, v in groups[group].items()]
        inventories.append('$' + name + '=@{\n' + '\n'.join(items) + '\n}')
    for token, contents in [('# @MR_PATH_POLICY@', policy), ('# @MR_PAYLOAD_INVENTORY@', '\n'.join(inventories))]:
        need(template.count(token) == 1, f'Invalid lifecycle placeholder: {token}')
        template = template.replace(token, contents, 1)
    script = workspace / 'MoonRoadDirectLifecycle.ps1'
    script.write_bytes(template.replace('\n', '\r\n').encode('utf-8-sig'))
    (workspace / 'MoonRoad.DirectPins.inc').write_text('#define MRDirectLifecycleHash "' + digest(script) + '"\n', encoding='utf-8')
    (workspace / 'MoonRoad.DirectFiles.inc').write_bytes(('\ufeff' + '\r\n'.join(entries) + '\r\n').encode('utf-8'))
    (workspace / 'payload-inventory.json').write_text(json.dumps(groups, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    return groups


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--repo', type=Path, default=ROOT)
    p.add_argument('--workspace', type=Path)
    p.add_argument('--check-pins', action='store_true')
    args = p.parse_args()
    repo = args.repo.absolute()
    try:
        print(f'PASS: {verify_pins(repo)} DIRECT INSTALLER SOURCE PINS')
        if args.check_pins:
            need(args.workspace is None, 'No workspace for pin-only check')
            return 0
        need(args.workspace is not None, 'Workspace required')
        result = stage(repo, repo / 'build/windows/x64/runner/Release', args.workspace.absolute())
        print(f'PASS: DIRECT INNO PAYLOAD STAGED ({len(result["app"])} app files, {len(result["service"])} service files)')
        return 0
    except (OSError, ValueError, KeyError) as e:
        print('STOP:', e, file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
