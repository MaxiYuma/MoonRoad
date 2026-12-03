# Packaging MoonRoad 1.0.0

[Русский](README.md)

The current entry point is `tools/Build-MoonRoadFlutterSetup.ps1 -SingleExe`. First complete a clean client Release build using [BUILD.en.md](../BUILD.en.md). Specify the installed Inno Setup 7 compiler:

```powershell
powershell.exe -NoProfile -File tools/Build-MoonRoadFlutterSetup.ps1 -Compiler "C:\Program Files\Inno Setup 7\ISCC.exe" -SingleExe
```

Run from the repository root in ordinary Windows PowerShell 5.1 x64, not elevated. Packaging creates separate workspaces in the adjacent `builds` directory; it does not install the application. The publication asset is `MoonRoad-Setup-1.0.0-x64.exe` printed on the `Setup:` line. Retain the matching SHA-256.

The Flutter frontends are in `setup_ui/`. The internal engine and removal use transactional scripts in `tools/` and `MoonRoad*.iss` templates. Do not compile templates directly for a public release. `NovaLink.iss`, `Lifecycle.inc`, `ServiceLifecycle.ps1` and historical Check projects belong to older layouts or test workflows; they are not the release entry point. Do not remove them without migration and test verification.

Do not weaken pinned source or core SHA-256 checks. Before distribution verify compiler license terms, notices and the final installer on clean Windows. No portable edition is provided.
