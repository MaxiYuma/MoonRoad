# Build NovaLink on Windows x64

[Русский](BUILD.md)

## Requirements

- Windows x64, Git, Flutter with Windows desktop support and a Dart SDK compatible with `pubspec.yaml` (`^3.14.0`).
- Visual Studio with Desktop development with C++, CMake tools and Windows SDK.
- Python 3 (Windows `py -3` launcher), used for core preparation and third-party notices.
- Internet access to the official upstream dependency sources.

Keep `pubspec.lock` tracked. Use the Flutter SDK version validated on the release machine; record `flutter --version` in release evidence. The `.metadata` revision is template metadata, not proof of the current SDK version.

## Prepare the pinned core

Close NovaLink and run from the project root:

```powershell
py -3 tools/prepare_core.py --check
```

If missing or not clean, prepare a fresh verified copy:

```powershell
py -3 tools/prepare_core.py
```

The PowerShell wrapper `tools/prepare_core.ps1` also works. The tool downloads the exact archive named in `tools/core.lock.json`, verifies the pinned archive SHA-256 and the two recorded executable hashes, checks required licenses and stages only the required files. The existing directory is preserved as a local backup if replaced. No CMake edits, application launch, or changes to user data. An offline archive can be provided with `--archive PATH` (the same SHA-256 checks apply).

The archive digest was recorded from the GitHub release API output provided by the maintainer. The executable hashes were measured locally by the maintainer. Preparation must succeed against the original archive before they can be treated as a consistent set.

## Analyze, test and build

```powershell
flutter clean
flutter pub get
flutter analyze
flutter test
flutter build windows --release --build-name 0.9.7 --build-number 77
```

Output: `build/windows/x64/runner/Release/`. Use the entire runtime bundle, not just `NovaLink.exe`. Check that `core/` contains the pinned files and `THIRD_PARTY_LICENSES.txt` exists. Do not copy local logs, profiles, source archives or SDK files into a distribution.

For local debugging use `flutter build windows --debug --build-name 0.9.7 --build-number 77`. The updater checks `MaxiYuma/NovaLink` anonymously on demand; the private repository returns unavailable until it becomes public and has a stable release. No credentials are required in the client.

## Release packaging (not implemented yet)

The intended primary distribution is a branded Windows installer. It must include all required runtime dependencies, be tested on clean Windows, and preserve user settings. Download-and-install updates require a signed manifest and a separately verified installer path. See [release checklist](docs/release-checklist.en.md). Do not publish the debug bundle as a release.
