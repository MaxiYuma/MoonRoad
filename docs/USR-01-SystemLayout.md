# MoonRoad 1.0.0 — Installer Unified System Root, USR-01

Status: development foundation only. Current installation and packaging behavior remain unchanged. Do not treat this stage as a release candidate for the unified layout.

## Paths and trust boundaries

Native 64-bit Program Files from the Windows known folder API, not an arbitrary environment or CLI path:

```
MoonRoad-System/
  Service/                    private machine service, core, temp
  InstallCoordinator/         private journal, transaction.lock, receipts
  Uninstall/                  shared traversal container
    <transaction-id>/         registered removal frontend and protected workers
  Runtime/                    shared traversal container, temporary children
    machine/                  private staged machine payload
    user-<id>/                pinned original-user payload, original SID RX
    machine-history-<id>/     evidence when required
    user-history-<id>/        evidence when required
    service-stage-<id>/       private new service staging
    service-previous-<id>/    private previous service for rollback
    uninstall-rejected-<id>/  protected rollback evidence
```

The default client is still `Program Files\MoonRoad`, or the existing allowed non-system-volume path. AppData is unchanged. IDs are exactly 32 lowercase hexadecimal characters. Root, Uninstall and Runtime container: explicit SYSTEM and Administrators full control, Builtin Users RX on *this directory only*, protected DACL, Administrators owner. Service and coordinator remain private with exactly two ACEs. The actual uninstaller and original-user runtime retain their own independently checked policies; shared parent RX must not grant access to private children. `Assert-MrSystemContainerAcl` checks the container itself and plain ancestors only. Production callers must also verify trusted ownership and absence of unsafe untrusted write/delete permissions on Program Files and all relevant ancestors; do not treat this function alone as authorization. No automatic ACL repair/adoption of an unexpected existing directory.

## Migration implementation requirements / open gates

1. A trusted installer must establish the common parent securely before staging; check both old and new active states before changes, never use a user-writable source as privileged worker. Extend the existing global transaction lock protocol so old uninstall/new setup cannot run concurrently during migration. Do not create two independent active coordinators.
2. Bind old layout identity in the new durable transaction plan (SCM command/owner, registration, finalized ownership receipt, journal and hashes, placement and SID). Treat historical receipts as immutable; do not edit paths in old signed/pinned bytes or hash chains. Do not copy an old coordinator blindly into the new root or treat its receipts as new-root receipts. The new receipt must bind actual newly installed paths and reference predecessor evidence.
3. Service participant: new service path and SCM command verified against new executable hash; old service remains available for rollback until durable commit. Original-user IPC verified before registration finalization. Native xray_controller.cpp must check the new common ancestor and service directory separately. Changing kTestDir alone is unsafe.
4. Removal participants: update both C# resolvers and C++ frontend, registration parser, Inno generated path and worker regex; accept exact new path and validate every new intermediate ancestor. Keep legacy registration validation separate and constrained to the migration mode. Never elevate arbitrary registered command strings. Keep transaction IDs in Uninstall children, not one shared executable overwritten on each update.
5. Runtime stage and cleanup: machine and original-user children carry existing strict per-object ACL and hash validation. Shared container is not equivalent to a private worker. Retirement discovery moves from Program Files to Runtime/Uninstall containers; explicit old cleanup uses old verified paths only. Validate reparse-point and ACL boundaries before every privileged deletion, preserve failed/pending evidence. Remove empty Runtime/Uninstall containers only after processes and original-user scheduled tasks are finished; retain coordinator receipts until removal is durably finalized. Recovery/diagnostic archives from previous failed installation are separate; no wildcard deletion.
6. Build pins, embedded bootstrap, C#/C++ build and scripts must switch together. Tests include same-layout update, legacy MoonRoad migration, NovaLink 0.9.9 migration, clean system/non-system destination, rollback after each participant, ACL tampering, foreign files, reparse points, both layouts pending, unprivileged removal, preserve/purge AppData and uninstall-reinstall.

## Known source dependencies

`tools/audit_system_layout.py` reports matched lines (including filenames and test/docs, not just paths) with a frozen reviewed source snapshot. It also checks for changed/new/missing files when `--verify-baseline` is supplied. This is a conservative inventory, not a proof of completeness or runtime security. Search for dynamic paths, registry usage, ACL checks, directory enumeration and journal schema separately when integrating.

## Tests in this stage

* Python inventory tests: positive, negative, changed/missing/extra refs, CRLF normalization, unreadable file and excluded generated dirs.
* `Test-MoonRoadSystemLayout.ps1`: Windows read-only path contract fixture; no ACL changes. Windows ACL and actual transaction tests remain open. No Windows compilation claimed in USR-01.

## USR-01 Fix1 — dependency scope

The strict baseline excludes only root milestone Markdown notes matching `/MR[0-9]*.md` in the repository ignore policy. All other original pinned layout references and all eight finalization hashes remain unchanged. The full inventory still includes readable historical notes. `--verify-baseline` runs the strict inventory; `--report` exports the full inventory (and fails visibly on unreadable text). A nested Markdown file or a source file named MR08.ps1 is not excluded by this rule. This is a source inventory, not a proof of complete dependency coverage or migration approval.
