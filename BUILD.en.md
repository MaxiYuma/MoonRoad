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
flutter build windows --release --build-name 0.9.8 --build-number 78
```

Output: `build/windows/x64/runner/Release/`. This is an intermediate installer input, not a portable release. Check `NovaLink.exe`, `NovaLink.Service.DesktopBridge.exe`, `service/NovaLink.Service.exe`, pinned `core/xray.exe` and `core/wintun.dll`, `data/`, DLLs and `THIRD_PARTY_LICENSES.txt`. The EXE alone without dependencies and an installed service is not a working distribution. Exclude local logs, profiles, archives and SDK files.

For local debugging use `flutter build windows --debug --build-name 0.9.8 --build-number 78`. The updater checks `MaxiYuma/NovaLink` anonymously on demand; the private repository returns unavailable until it becomes public and has a stable release. No credentials are required in the client.

## Release packaging

NovaLink 0.9.8 is packaged for distribution through a Windows x64 installer (`NovaLink-Setup-0.9.8-x64.exe`). Packaging sources are in `installer/`; the Inno Setup 7 compiler is installed separately. Building Flutter alone does not produce the installer. See the [packaging instructions](installer/README.en.md). No portable distribution is planned.

The installer places the UI in the selected directory and the privileged service and single installed copy of Xray/Wintun in protected `%ProgramFiles%\\NovaLink-Service`. Installation and removal require elevation; ordinary UI launch does not. Do not register a service from the build tree or copy it to a user-writable directory.

Installation, service removal and removal of settings directories were confirmed on the development machine; the profile list was empty after reinstalling following data removal. This does not replace clean Windows and final release-package testing.

Update checks are manual; automatic download and installation are not implemented. See the [release checklist](docs/release-checklist.en.md) and [service architecture history](docs/windows-service.md). Do not publish the debug bundle as a release.
