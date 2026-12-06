"""Read-only inventory of legacy and unified layout references and source baseline verification.
"""
from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
# Match paths, path prefixes, regexes and wildcard forms; filename-only
# references are retained for review, not blindly classified as paths.
OLD = re.compile(r'MoonRoad-(?:System|InstallCoordinator|Installer(?:User)?Runtime|Service|Uninstall(?:Rejected)?|RemovalUserRuntime|InstallService|MigrationTrial)', re.I)
SUFFIXES = {'.ps1', '.psm1', '.cs', '.cpp', '.h', '.iss', '.inc', '.dart', '.py', '.json', '.md', '.yml', '.yaml', '.cmake', '.txt', '.manifest', '.rc'}
EXCLUDED = {'.git', 'build', '.dart_tool', '__pycache__', 'ephemeral', 'node_modules'}
OWN = {'tools/audit_system_layout.py', 'tools/test_system_layout_audit.py', 'tools/MoonRoadSystemLayout.psm1', 'tools/Test-MoonRoadSystemLayout.ps1', 'docs/USR-01-SystemLayout.md', 'tools/system_layout_baseline.json'}


def normalized_hash(data):
    return hashlib.sha256(data.replace(b'\r\n', b'\n')).hexdigest()


def classify(path, line):
    if path.endswith('.md'):
        return 'documentation'
    if re.search(r'(?:^|/)(?:test|tests)/|(?:^|/)(?:Test-|test_|prepare_ws|Invoke-MoonRoad(?:Auto|Service|Participant)Trial|Start-MoonRoad(?:Service|Auto|Participant)Check)', path, re.I) or 'Check.iss' in path:
        return 'fixture-or-developer-tool'
    if re.search(r'MoonRoad-Uninstall\.exe|MoonRoad-ServiceCheck-', line, re.I) and not re.search(r'MoonRoad-Uninstall(?:Rejected)?-', line, re.I) and not re.search(r'MoonRoad-(?:System|InstallCoordinator|Installer(?:User)?Runtime|Service\\|RemovalUserRuntime|InstallService|MigrationTrial)', line, re.I):
        return 'filename-or-mixed-review'
    return 'runtime-or-build-review'


def is_historical_note(path):
    """Root milestone notes matching the existing /MR[0-9]*.md rule only."""
    return re.fullmatch(r'MR[0-9][^/]*\.md', path) is not None


def inventory(root, *, include_history=True):
    rows = []
    paths = []
    for directory, dirs, files in os.walk(root, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in EXCLUDED and not (Path(directory) / d).is_symlink())
        paths.extend(Path(directory) / f for f in files)
    for p in sorted(paths):
        if p.is_symlink() or not p.is_file():
            continue
        rel = p.relative_to(root).as_posix()
        if EXCLUDED.intersection(p.relative_to(root).parts) or rel in OWN or p.suffix.lower() not in SUFFIXES:
            continue
        if not include_history and is_historical_note(rel):
            continue
        try:
            raw = p.read_bytes()
            source = raw.decode('utf-8-sig')
        except UnicodeDecodeError:
            # Known text with a BOM must not be silently skipped.
            if raw.startswith((b'\xff\xfe', b'\xfe\xff')):
                source = raw.decode('utf-16')
            else:
                raise ValueError(f'Cannot decode source: {rel}')
        matches = [{'line': n, 'category': classify(rel, line), 'text': line.strip()} for n, line in enumerate(source.splitlines(), 1) if OLD.search(line)]
        if matches:
            rows.append({'path': rel, 'normalized_sha256': normalized_hash(raw), 'matches': matches})
    return rows


def verify_baseline(rows, expected):
    actual = {r['path']: r['normalized_sha256'] for r in rows}
    pinned = {r['path']: r['normalized_sha256'] for r in expected['files']}
    added = sorted(actual.keys() - pinned.keys())
    missing = sorted(pinned.keys() - actual.keys())
    changed = sorted(k for k in actual.keys() & pinned.keys() if actual[k] != pinned[k])
    return {'added': added, 'missing': missing, 'changed': changed}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--repo', type=Path, default=ROOT)
    ap.add_argument('--report', type=Path, help='optional new JSON report; refuses overwrite')
    ap.add_argument('--verify-baseline', action='store_true')
    args = ap.parse_args()
    root = args.repo.resolve()
    if not (root / 'tools/Build-MoonRoadInstaller.ps1').is_file():
        raise ValueError('MoonRoad source root required')
    if args.verify_baseline:
        baseline = json.loads((Path(__file__).parent / 'system_layout_baseline.json').read_text(encoding='utf-8'))
        strict_rows = inventory(root, include_history=False)
        diff = verify_baseline(strict_rows, baseline)
        if any(diff.values()):
            print('FAIL: source baseline differs:', json.dumps(diff, ensure_ascii=False))
            return 1
        print(f'PASS: USR-01 STRICT BASELINE ({len(strict_rows)} files; root milestone notes informational)')
    # Full inventory is the default and is used for all exported reports.
    # A strict-only check does not require historical notes to exist or decode.
    full = not args.verify_baseline or bool(args.report)
    rows = inventory(root) if full else strict_rows
    result = {'schema': 1, 'scope': 'full' if full else 'strict', 'files': rows, 'references': sum(len(r['matches']) for r in rows)}
    if args.report:
        with args.report.open('x', encoding='utf-8', newline='\n') as f:
            json.dump(result, f, ensure_ascii=False, indent=2)
    print(f"PASS: USR-01 INVENTORY {len(rows)} FILES / {result['references']} MATCHING LINES (not migration approval)")
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError) as exc:
        print('FAIL:', exc, file=sys.stderr)
        sys.exit(1)
