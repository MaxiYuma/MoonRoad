# Building MoonRoad 1.0.0 for Windows x64

[Русский](BUILD.md)

## Requirements

- Windows x64, Git, Flutter with Windows Desktop support and a Dart SDK compatible with `^3.14.0` in `pubspec.yaml`.
- Visual Studio with Desktop development with C++, CMake and Windows SDK.
- Python 3 (`py -3`), Windows PowerShell 5.1 x64, .NET Framework 4.x and a tested compatible Inno Setup 7 version.

Record the actual tool versions before building. Keep both Flutter projects' lockfiles in Git. The installer compiler and Xray binaries are not stored in the repository.

## Core and source integrity

From the repository root in a normal terminal:

```powershell
py -3 tools/check_source_pins.py
py -3 tools/prepare_core.py --check
```

If the core is missing, run `py -3 tools/prepare_core.py` (or supply a verified local archive with `--archive PATH`). This prepares Xray `v26.11.9` according to `tools/core.lock.json`. Do not change pinned hashes to bypass verification. `.gitattributes` preserves the exact bytes of 29 pinned packaging inputs, including their original line endings.

## Analysis and clean client build

```powershell
flutter clean
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build windows --release
```

Also check `setup_ui`:

```powershell
Push-Location setup_ui
flutter pub get
flutter analyze --no-fatal-infos
flutter test
Pop-Location
```

The client version is `1.0.0+82` in `pubspec.yaml`. The intermediate package is in `build/windows/x64/runner/Release`. It is an installer input, not a portable distribution. Do not start or register a privileged service from a user-writable build directory.

## Single-file installer

See the [packaging guide](installer/README.en.md). For example, from ordinary Windows PowerShell 5.1 x64:

```powershell
powershell.exe -NoProfile -File tools/Build-MoonRoadFlutterSetup.ps1 -Compiler "C:\Program Files\Inno Setup 7\ISCC.exe" -SingleExe
```

Specify your actual ISCC.exe path. Packaging creates `MoonRoad-Setup-1.0.0-x64.exe` in the `builds` directory adjacent to the repository and prints its SHA-256. The service and core are installed in the protected `%ProgramFiles%\MoonRoad-System\Service` directory.

`tools/Test-MoonRoadReleaseGate.ps1 -Build` is an additional maintainer workflow. In this version it uses the local `S:\MoonRoad` layout for the compiler and cache backup directory. On other machines use the steps above; before release also run native tests and complete the [acceptance checklist](docs/release-checklist.en.md).

Publish only the tested single installer and matching source, license notices and SHA-256. Do not commit private profiles, server configurations, logs or keys.
