# Release gate

[Русский](release-checklist.md)

Use the current tested version; do not renumber to 1.0.0 just to publish.

- [ ] Review source files, dependencies, test fixtures, assets and Git staged changes for sensitive information; run a dedicated secret scan.
- [ ] Select NovaLink's own license and verify rights to branding and all third-party components, including data files and native runtimes.
- [ ] Prepare the pinned Xray archive and compare hashes; confirm complete license notices.
- [ ] Record Flutter/Dart and Windows build tool versions; run `flutter analyze`, `flutter test`, clean Release build.
- [ ] Create the branded installer (RU/EN) and clean-install test on supported Windows; verify required runtime dependencies and administrator behavior.
- [ ] Test full/include/exclude routing, IPv4/IPv6, DNS behavior, reconnect, crash/exit cleanup, profile persistence, language/themes and tray.
- [ ] Implement signed update metadata, verified download, safe install/rollback and restart. Test successful update, interrupted update, corrupted/tampered package, downgrade rejection and settings retention.
- [ ] Verify upgrade/uninstall paths and obsolete application file removal; never delete profile data during upgrade.
- [ ] Verify distributable SHA-256 and publish only checked assets. Do not commit private signing keys.
- [ ] Capture real sanitized screenshots and update README to reflect shipped functionality only.
- [ ] Enable private vulnerability reporting, verify repository visibility and publish the actual tested version as a regular GitHub Release.

Suggested release asset names: `NovaLink-Setup-<version>-x64.exe`, `SHA256SUMS.txt`, and signed update metadata once implemented. A ZIP without installation may be added after its own testing; automatic update for that format is not yet planned for the first implementation.
