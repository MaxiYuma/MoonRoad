"""Verify exact source bytes pinned by the MoonRoad installer builder. Read-only."""
import argparse
import hashlib
from pathlib import Path
import re
import sys
import zipfile

ROOT = Path(__file__).resolve().parent.parent


def verify(read):
    builder = read("tools/Build-MoonRoadInstaller.ps1").decode("utf-8-sig")
    items = re.findall(r"'([^']+\.(?:ps1|psm1|json))'='([0-9a-f]{64})'", builder)
    pins = {"tools/" + name: digest for name, digest in items}
    if len(items) != 26 or len(pins) != 26:
        raise ValueError("Expected 26 distinct worker pins")
    for name in ("MoonRoad.Identity.inc", "MoonRoad.iss", "MoonRoad.Bootstrap.iss"):
        # The builder binds these three templates to explicit hashes.
        lines = builder.splitlines()
        locations = [i for i, line in enumerate(lines) if "installer\\" + name + "'" in line]
        if len(locations) != 1:
            raise ValueError("Unexpected template reference: " + name)
        candidates = re.findall(r"'([0-9a-f]{64})'", "\n".join(lines[locations[0]:locations[0]+7]))
        if not candidates:
            raise ValueError("Missing template pin: " + name)
        pins["installer/" + name] = candidates[0]
    bad = []
    for name, expected in pins.items():
        actual = hashlib.sha256(read(name)).hexdigest()
        if actual != expected:
            bad.append(name)
            print("FAIL:", name)
    if bad:
        print(f"FAIL: {len(bad)} of {len(pins)} pinned files differ")
        return 1
    print(f"PASS: {len(pins)} EXACT INSTALLER SOURCE PINS")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="verify a root-level git archive ZIP")
    args = parser.parse_args()
    try:
        if args.archive:
            with zipfile.ZipFile(args.archive) as z:
                return verify(z.read)
        return verify(lambda name: (ROOT / name).read_bytes())
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as exc:
        print("FAIL:", exc, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
