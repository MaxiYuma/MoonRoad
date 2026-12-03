# Release gate

[Русский](release-checklist.md)

Current candidate: MoonRoad 1.0.0. The checklist records acceptance requirements, not completed tests.

- [ ] Review source files, dependencies, test fixtures, assets and Git staged changes for sensitive information; run a dedicated secret scan.
- [ ] Verify `LICENSE` (GPLv3 per README), branding, third-party components and native runtime rights, and completeness of corresponding source and build/installation scripts.
- [ ] Prepare the pinned Xray archive and compare hashes; confirm complete license notices.
- [ ] Record Flutter/Dart and Windows build tool versions; run `flutter analyze`, `flutter test`, clean Release build.
- [ ] Test the final branded installer (RU/EN) on clean supported Windows; verify runtime dependencies, elevation for install/uninstall and non-elevated UI launch.
- [ ] Test full/include/exclude routing, IPv4/IPv6, DNS behavior, reconnect, crash/exit cleanup, profile persistence, language/themes and tray.
- [ ] Test public stable GitHub release discovery, manual/automatic checks, size and SHA-256 verification, cancellation and user-confirmed installer launch. Signed metadata is not implemented. Verify manual migration from NovaLink if its old updater rejects the new filename or redirects.
- [ ] Verify upgrade/uninstall, service and protected directory removal, and obsolete file cleanup; never delete profile data during upgrade. Test both checkbox choices and cancellation retaining data.
- [ ] Verify distributable SHA-256 and publish only checked assets. Do not commit private signing keys.
- [ ] Capture real sanitized screenshots and update README to reflect shipped functionality only.
- [ ] Enable private vulnerability reporting, verify repository visibility and publish the actual tested version as a regular GitHub Release.

Suggested release asset names: `MoonRoad-Setup-<version>-x64.exe`, `SHA256SUMS.txt`, and signed update metadata once implemented. No portable/ZIP distribution is planned.


## 0.9.8 development-machine evidence (2026-11-29)

- [x] Installed UI launched without elevation.
- [x] Uninstall without checkbox: SCM returned 1060, service directory and application EXE absent, `%APPDATA%\\NovaLink` retained.
- [x] Uninstall with checkbox: SCM returned 1060, both checked AppData directories, service directory and application EXE absent; profile list empty after reinstall.
- [x] Installer compiled from the primary local packaging directory; logo and background visual defects corrected and reviewed.
- [ ] Repeat targeted verification of the final branded package, including profile/rule retention during upgrades, reset of rules/preferences on purge, RU/EN and VPN behavior.
- [ ] Verify clean Windows, long-lived sessions, crash behavior, user-session switching, network recovery and DNS/routing.

These are intermediate results, not release authorization.

## MoonRoad 1.0.0 — additional acceptance gates

- [ ] Rebuild the main client from current sources before packaging, then both setup wrappers; do not package a stale Release directory.
- [ ] Test upgrading to a subsequent version in an isolated Windows environment: the verified EXE starts with a limited token; the parent disconnects the VPN, commits a one-time marker and exits; the wrapper opens the ordinary wizard only after normal exit. Cancelling the wizard leaves the previous version installed, but the client is closed.
- [ ] Test handoff refusal for invalid markers, abnormal parent exit and timeout. Test cancelled downloads, wrong length, SHA-256 and untrusted redirects.
- [ ] Test once-per-version notifications across visible/hidden state and restart; Windows policy may suppress notifications.
- [ ] Test the expected UAC flow and verified previous-copy cleanup for the current transaction. Retain required recovery copies until acceptance.
- [ ] Before the next version, update all application, installer and registration/plan version contracts together. Do not retroactively alter a released 1.0.0.
- [ ] Verify a real public GitHub Release, its SHA-256 digest and exact EXE name. Authenticode and independent signed metadata are not implemented; a GitHub digest does not protect against a compromised repository.

## Network Engine 2.0 and repository acceptance

- [ ] Run `py -3 tools/check_source_pins.py` against the working tree and against a fresh checkout/archive of the candidate commit.
- [ ] Complete 50 consecutive cycles in `--validate-network-engine` mode; record P95 connection ≤ 1500 ms and P95 disconnection ≤ 1000 ms, no failed or ambiguous operations.
- [ ] Separately verify actual traffic, full/include/exclude routing, IPv4/IPv6, DNS and recovery; timings alone are not leak tests.
- [ ] Verify current-transaction previous-copy cleanup, failed-upgrade rollback, and one expected elevation flow on final install/removal.
- [ ] Verify canonical `MaxiYuma/MoonRoad` release metadata and the old NovaLink migration path before publishing.
