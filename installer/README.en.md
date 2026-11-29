# Building the NovaLink installer (Windows x64)

Flutter/Visual Studio and Inno Setup 7.1.1 or a verified compatible version are required. Prepare the verified core and Release build using [BUILD.en.md](../BUILD.en.md). The Inno Setup compiler, private keys and generated executables are not included in source control. Check the compiler's license terms before distribution.

From the repository root in a normal PowerShell session (adjust the ISCC.exe path):

```powershell
& "C:\Program Files\Inno Setup 7\ISCC.exe" ".\installer\NovaLink.iss"
```

The default output is `releases/`; `-o<path>` overrides it. Installation requires elevation; normal NovaLink UI launch does not. Never register the service from the build tree.

`Lifecycle.inc` embeds a UTF-8/Base64 copy of `ServiceLifecycle.ps1`. Whenever the script changes, regenerate the payload and verify equality before compiling. Do not edit the Base64 by hand. `InstallerSymbol.png` is a branding asset. `NovaLink.iss` calculates the built service SHA-256 at compile time. Do not change Xray/Wintun hashes without verifying the upstream distributions.

Publish only a verified x64 installer, corresponding source and required licenses; exclude personal data and local files.
