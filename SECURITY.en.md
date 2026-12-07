# Security policy

[Русский](SECURITY.md)

MoonRoad is currently under development. No externally audited release or security support lifetime is claimed.

## Report a vulnerability

Use GitHub's private vulnerability reporting for this repository when enabled. If it is not available, request a private reporting channel from the maintainer without posting technical exploit details publicly. Do not include VPN links, UUIDs, subscription URLs, private keys, tokens, IP addresses of private servers, or unredacted logs in public issues.

Include the MoonRoad version, Windows version, reproduction conditions and expected/observed behavior. Use synthetic profiles where possible.

## Security boundaries

- The MoonRoad UI runs without elevation. TUN operations are performed by a dedicated LocalSystem service, `MoonRoad.Service`, installed in protected `%ProgramFiles%\\MoonRoad-System\Service`. Installation and uninstallation require administrator privileges. Do not run unverified builds or bypass Windows warnings.
- The volume-root ACL policy trusts the elevated administrator and directly verified administrator user members of the local Administrators group. This does not trust ordinary users or change Windows ACLs. If such an administrator has explicit dangerous root rights, processes running under that account without elevation may compromise the privileged installation: UAC defense in depth is reduced. The protection of MoonRoad directories remains strict. Changes to administrator membership or system ACLs after installation can invalidate the original trust assumptions.
- Local IPC incorporates SID, session ownership and service PID checks, request format and size limits, configuration validation and core hash checks. These are design measures, not independently audited guarantees.
- Unconfirmed network or session ownership state does not count as a successful connection. Strict cleanup verification can leave an error state; do not alter unrelated routes or weaken ACLs to bypass checks.
- Profiles and split rules use `flutter_secure_storage`; ordinary UI preferences use a separate local settings file. This is not a guarantee against a compromised Windows account or administrator.
- Uninstall retains settings by default. Explicit data cleanup runs as the interactive user; it does not guarantee erasure of backups, dumps or all residual data from storage.
- Diagnostic information is intended to avoid raw profile secrets, but review any copied report before sharing.
- In full-capture split modes, captured conventional DNS/DoT (TCP/UDP 53 and 853) is routed through VPN before domain/IP exceptions; the direct outbound rejects those destination ports. DNS for DIRECT sites therefore also uses VPN. Pure selective IP mode retains system DNS. Resolving a VPN endpoint before or during a connection may use the underlying network; application DoH (HTTPS/443), other UDP, local name resolution and arbitrary nonstandard resolver ports are not covered by this policy. Connection status is not an anonymity or leak-protection guarantee.
- The pinned Xray 26.11.9 has an upstream report of stale UDP flows selecting the wrong outbound ([#7533](https://github.com/XTLS/Xray-core/issues/7533)). The DNS destination-port guard mitigates only the covered DIRECT exit, not the underlying UDP routing issue. Runtime acceptance remains required; no general no-leak guarantee is made.
- Release discovery uses HTTPS and stable tags. Official installer downloads are checked against the size and SHA-256 from GitHub metadata; installation is launched after user confirmation. Independent metadata signing and Authenticode are not implemented. A digest from the same repository cannot protect against repository compromise.
