<div align="center">
  <img src="assets/branding/symbol.png" width="96" alt="MoonRoad">
  <h1>MoonRoad</h1>
  <p>A Windows VPN client with fast connections and flexible traffic routing.</p>
  <p><a href="https://github.com/MaxiYuma/MoonRoad/releases">Download</a> · <a href="README.md">Русский</a> · <a href="BUILD.en.md">Build</a></p>
  <p>Windows x64 · VLESS · IPv4 / IPv6 · GPL-3.0</p>
</div>

![MoonRoad](docs/branding/github-banner.jpg)

## About

MoonRoad (formerly NovaLink) is an independent VPN client built around Xray-core. It connects to a compatible server using your own profile or subscription; servers and subscriptions are not included.

## Features

- VLESS with TLS or REALITY; individual profiles and HTTPS subscriptions.
- Full and split tunneling with IPv4, IPv6 and domain include/exclude rules.
- Network Engine 2.0: native network checks, event-driven monitoring, asynchronous IPC and faster reconnection.
- System tray controls, optional auto-connect and start in tray.
- Dark and light themes, adaptive desktop layout, English and Russian UI.
- Traffic counters, local diagnostics and connection/disconnection timing.
- Manual and automatic GitHub release checks; SHA-256 verified installer downloads and user-confirmed launch.
- Branded installer and uninstaller, with settings retained during upgrades.

## Installation

For Windows x64 (Windows 10/11; see acceptance results for the final compatibility matrix).

1. Open [Releases](https://github.com/MaxiYuma/MoonRoad/releases) and select an available stable MoonRoad release.
2. Download `MoonRoad-Setup-<version>-x64.exe` and compare its SHA-256 with the published checksum.
3. Install, import a VLESS profile or subscription, and connect.

Installation and removal require administrator privileges. Normal UI launch does not require elevation. No portable edition is provided.

**Migrating from NovaLink 0.9.9:** use the official MoonRoad installer over the existing installation; do not manually uninstall NovaLink first. MoonRoad retains settings on uninstall by default; optional user-settings removal must be selected explicitly.

## Network Engine 2.0

A dedicated Windows service handles tunnel operations. The controller uses native APIs and network-change notifications, checks session ownership and confirms tunnel readiness. Diagnostics expose timing for individual stages.

Initial development-machine measurements recorded connections of 881 and 927 ms. These are not guarantees for other machines or servers; final acceptance is separate.

## Version 1.0.0

Publication status is determined by Releases. The presence of 1.0.0 source code does not mean that a release has already been published or independently audited. See the [acceptance checklist](docs/release-checklist.en.md).

## Documentation

| Section | Link |
| --- | --- |
| Build from source | [BUILD.en.md](BUILD.en.md) |
| Service architecture | [Windows Service](docs/windows-service.md) |
| Changelog | [CHANGELOG.en.md](CHANGELOG.en.md) |
| Security | [SECURITY.en.md](SECURITY.en.md) |
| Third-party components | [THIRD_PARTY.en.md](THIRD_PARTY.en.md) |

## License

[GNU General Public License v3.0](LICENSE). Copyright © 2026 MaxiYuma.

[Copyright](COPYRIGHT.md) · [Branding](BRANDING.md)
