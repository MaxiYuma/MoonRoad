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

## Getting started

The supported target is Windows x64. When a tested release is available, download the installer from [GitHub Releases](https://github.com/MaxiYuma/NovaLink/releases). Launch NovaLink, import a compatible VLESS profile, select routing rules if needed and connect. Administrator privileges are required for the virtual network adapter.

## Development status

Current development version: **0.9.7**. Publication, the installer, authenticated automatic installation of updates and clean-system testing are not complete. The current implementation only checks for newer stable releases. No claim of a kill switch, audited anonymity or universal DNS leak protection is made.

## Development and legal information

See [BUILD.md](BUILD.en.md), [CHANGELOG.md](CHANGELOG.en.md), [SECURITY.md](SECURITY.en.md) and [THIRD_PARTY.md](THIRD_PARTY.en.md). Third-party components retain their own licenses. NovaLink's own distribution license is not yet selected; source availability alone does not grant a general license to redistribute or modify it.
