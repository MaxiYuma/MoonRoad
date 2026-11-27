# Third-party components

[Русский](THIRD_PARTY.md)

NovaLink includes or uses independently licensed software and resources. This file is an inventory starting point, not a substitute for full original notices or a completed legal audit.

| Component | Source | Notice / terms |
| --- | --- | --- |
| Flutter and Dart dependencies | [Flutter](https://github.com/flutter/flutter), package versions in `pubspec.lock` | Original build-generated `NOTICES.Z` (or `NOTICES`) |
| Xray-core | [Pinned upstream release](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9) | `core/LICENSE`; corresponding source: [v26.11.9](https://github.com/XTLS/Xray-core/tree/v26.11.9) |
| Wintun binary | Included in the pinned upstream archive | `core/LICENSE-Wintun`; see [Wintun](https://www.wintun.net/) |
| geoip.dat / geosite.dat | Included in the pinned archive | Confirm the precise source, data licenses and required attributions before publication |
| Native runtime, fonts and other resources | Flutter/Windows runtime and project assets | Confirm redistribution rights, notices and provenance before publication |

`tools/generate_third_party_notices.py` creates `THIRD_PARTY_LICENSES.txt` in the built bundle from the original Flutter notices and core license files. The application opens this file locally. Preserve the file and original core notices in the installer. Add any missing audited notices to the distribution before release; the generator supports a bundle-level `THIRD_PARTY_ADDITIONAL_NOTICES.txt` input if it is supplied before generation.

The repository intentionally does not store the downloaded binary core. See [BUILD.md](BUILD.en.md) for preparation. NovaLink's own license has not yet been selected. Do not infer an open-source grant from this inventory.
