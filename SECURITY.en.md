# Security policy

[Русский](SECURITY.md)

NovaLink is currently under development. No externally audited release or security support lifetime is claimed.

## Report a vulnerability

Use GitHub's private vulnerability reporting for this repository when enabled. If it is not available, request a private reporting channel from the maintainer without posting technical exploit details publicly. Do not include VPN links, UUIDs, subscription URLs, private keys, tokens, IP addresses of private servers, or unredacted logs in public issues.

Include the NovaLink version, Windows version, reproduction conditions and expected/observed behavior. Use synthetic profiles where possible.

## Security boundaries

- The Windows app runs with administrator privileges for TUN operations. Do not run unverified builds or bypass Windows security warnings.
- Profiles and split rules use `flutter_secure_storage`; ordinary UI preferences use a separate local settings file. This is not a guarantee against a compromised Windows account or administrator.
- Diagnostic information is intended to avoid raw profile secrets, but review any copied report before sharing.
- Direct routes and DNS may bypass the tunnel depending on mode. Connection status is not an anonymity or leak-protection guarantee.
- Release discovery uses HTTPS and accepts only stable version tags. Automatic installation is not implemented yet; any future updater must authenticate packages independently of a download hash and refuse unsafe or older versions.
