<div align="center">
  <img src="assets/branding/symbol.png" width="112" alt="NovaLink logo">
  <h1>NovaLink</h1>
  <p>A modern VPN client with flexible traffic routing and an intuitive interface.</p>
  <p><a href="https://github.com/MaxiYuma/NovaLink/releases">Releases</a> · <a href="README.md">Русский</a> · <a href="BUILD.en.md">Build guide</a></p>
  <p>Windows x64 · VLESS · IPv4 / IPv6</p>
</div>

## About

NovaLink is a Windows VPN client built around Xray-core. It connects to your existing compatible server; it does not provide a VPN subscription or a server.

## Features

- VLESS profiles with TLS or REALITY; import individual links or HTTPS subscriptions.
- Full tunnel and split routing (include/exclude rules for IPv4, IPv6 and domains).
- Profile and routing-rule storage through Windows secure storage.
- Compact and adaptive desktop layouts, dark/light themes and English/Russian UI.
- System tray controls for connection, profile and routing mode while disconnected.
- Network activity, local diagnostics and manual release checks.
- Optional automatic connection to the selected profile and start in tray.

## Getting started

NovaLink is available for Windows x64.

1. Download the latest version from [GitHub Releases](https://github.com/MaxiYuma/NovaLink/releases).
2. Install and launch NovaLink.
3. Import a compatible VLESS profile or subscription.
4. Configure traffic routing rules if needed.
5. Connect to your server.

Administrator privileges are required for installation and uninstallation. Once installed, NovaLink launches and connects without an elevation prompt. Updates retain settings; uninstalling offers an optional settings removal checkbox (unchecked by default).

## Project development

NovaLink is under active development, with a focus on connection stability, performance, usability, and flexible network traffic management.

**Current version: 0.9.8**

### Implemented

- VLESS support with TLS and REALITY.
- Profile and subscription import.
- Full and split tunneling.
- IPv4, IPv6, and domain-based routing.
- Secure connection profile storage.
- Network activity monitoring.
- System tray connection controls.
- Adaptive interface, light and dark themes.
- Russian and English localization.
- Update availability checks.
- Branded Windows installer, in-place upgrade and uninstall with optional settings removal.
- Non-elevated launch, auto-connect and start in tray.

### Planned

- Verified automatic download and installation of updates.
- Backup export and import for settings, profiles and rules.
- Extended traffic routing capabilities.
- Stability and performance improvements.
- Enhanced network diagnostic tools.
- Additional language support.

The development roadmap may evolve as the project progresses.

## License

NovaLink is licensed under the [GNU General Public License v3.0](LICENSE).

Copyright © 2026 MaxiYuma.

- [Copyright](COPYRIGHT.md)
- [Branding Guidelines](BRANDING.md)
- [Third-party Components](THIRD_PARTY.en.md)

## Documentation

- [Build Guide](BUILD.en.md)
- [Changelog](CHANGELOG.en.md)
- [Security Policy](SECURITY.en.md)
