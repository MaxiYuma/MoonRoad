# Release gate

[Русский](release-checklist.md)

Use the current tested version; do not renumber to 1.0.0 just to publish.

- [ ] Review source files, dependencies, test fixtures, assets and Git staged changes for sensitive information; run a dedicated secret scan.
- [ ] Verify `LICENSE` (GPLv3 per README), branding, third-party components and native runtime rights, and completeness of corresponding source and build/installation scripts.
- [ ] Prepare the pinned Xray archive and compare hashes; confirm complete license notices.
- [ ] Record Flutter/Dart and Windows build tool versions; run `flutter analyze`, `flutter test`, clean Release build.
- [ ] Test the final branded installer (RU/EN) on clean supported Windows; verify runtime dependencies, elevation for install/uninstall and non-elevated UI launch.
- [ ] Test full/include/exclude routing, IPv4/IPv6, DNS behavior, reconnect, crash/exit cleanup, profile persistence, language/themes and tray.
- [ ] Test manual stable release discovery. Automatic download/installation is absent; signed metadata, safe rollback and tampering checks belong to a separate gate before automatic updates are introduced.
- [ ] Verify upgrade/uninstall, service and protected directory removal, and obsolete file cleanup; never delete profile data during upgrade. Test both checkbox choices and cancellation retaining data.
- [ ] Verify distributable SHA-256 and publish only checked assets. Do not commit private signing keys.
- [ ] Capture real sanitized screenshots and update README to reflect shipped functionality only.
- [ ] Enable private vulnerability reporting, verify repository visibility and publish the actual tested version as a regular GitHub Release.

Suggested release asset names: `NovaLink-Setup-<version>-x64.exe`, `SHA256SUMS.txt`, and signed update metadata once implemented. No portable/ZIP distribution is planned.


## 0.9.8 development-machine evidence (2026-11-29)

- [x] Installed UI launched without elevation.
- [x] Uninstall without checkbox: SCM returned 1060, service directory and application EXE absent, `%APPDATA%\\NovaLink` retained.
- [x] Uninstall with checkbox: SCM returned 1060, both checked AppData directories, service directory and application EXE absent; profile list empty after reinstall.
- [x] Installer compiled from the primary local packaging directory; logo and background visual defects corrected and reviewed.
- [ ] Repeat targeted verification of the final branded package, including profile/rule retention during upgrades, reset of rules/preferences on purge, RU/EN and VPN behavior.
- [ ] Verify clean Windows, long-lived sessions, crash behavior, user-session switching, network recovery and DNS/routing.

These are intermediate results, not release authorization.
