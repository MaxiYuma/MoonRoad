# Changelog

[Русский](CHANGELOG.md)

Versions before 1.0.0 are development milestones; publication status for each version is shown in GitHub Releases.

## 1.0.0 — MoonRoad (release candidate)

- Rebranding from NovaLink to MoonRoad and user data migration from 0.9.9.
- Network Engine 2.0: native network checks, Windows event monitoring, asynchronous service operations, improved recovery and reconnection.
- Connection/disconnection timing and an explicit 50-cycle acceptance test mode.
- Branded single EXE installer and uninstaller; transactional updates, settings retention and verified cleanup of the previous copy.
- Automatic update discovery and notifications, SHA-256 download validation and user-confirmed installer launch.
- Tray controls, profiles, subscriptions, notifications and localization improvements.

## 0.9.9 — NovaLink

- Fixed conflicting VPN detection.

## 0.9.8

- Dedicated Windows network service; the UI launches without elevation.
- Typed profile and IPv4/IPv6/domain rule transport to the network component, with session owner checks.
- Removed the five-minute test-service cap from the normal runtime.
- Auto-connect and start in tray, virtual adapter statistics and localized diagnostics.
- Branded RU/EN installer, installation directory selection and in-place upgrades without intentional settings removal.
- Removal of the service and application; optional deletion of settings, profiles and rules (retained by default).
- Removed the duplicate network core from the UI installation directory.

## 0.9.7

- Manual check for stable GitHub releases, numeric version comparison and localized error states.
- Adaptive desktop scaling and height-aware network activity layout.
- Wide dashboard rule summary and local diagnostics entry point.
- Tray exit availability correction.
- Repository preparation and pinned Xray archive configuration.

## 0.9.6 (internal development series)

- IPv4/IPv6 routing plans and full/include/exclude modes, local diagnostics.
- Windows process lifetime protection and single-instance behavior.
- Tray controls, profile/mode selection while disconnected, compact popup.
- Persistent preferences, language/theme selection and optional suppression of the tray warning.
- Build-time generation of offline third-party notices.

## 0.9.5

- Earlier Windows VLESS/TUN client foundation.
