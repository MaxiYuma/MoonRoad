/// Production installation UI contract. No privileged operations are implemented
/// here. In particular a successful developer Trial is NOT an install receipt.
enum InstallKind { clean, migration, update }
enum InstallPhase { preflight, backup, payload, data, service, registration, verify, commit, rollback }
enum InstallOutcome { committed, cancelledBeforeChanges, rolledBack, recoveryRequired }

/// The pinned outer installer returns 42 only after protected rollback finalization.
/// No other nonzero exit code establishes rollback or success.
InstallOutcome classifyInstallExit(int code, bool verified) {
  if (code == 0 && verified) return InstallOutcome.committed;
  if (code == 42 && !verified) return InstallOutcome.rolledBack;
  return InstallOutcome.recoveryRequired;
}

class InstallRequest {
  const InstallRequest({required this.folder, required this.desktopShortcut, required this.english});
  final String folder;
  final bool desktopShortcut, english;
}

class InstallPlan {
  const InstallPlan({required this.request, required this.kind, required this.destination});
  final InstallRequest request;
  final InstallKind kind;
  /// Authoritative path from the backend, including legacy install location.
  final String destination;
}

class InstallReceipt {
  const InstallReceipt({required this.outcome, required this.exitCode, this.verified = false, this.logPath = '', this.diagnostic = '', this.aclRejected = false});
  final InstallOutcome outcome;
  final int exitCode;
  /// Backend must verify installed files, normal-user IPC, data and registration,
  /// and durably commit the transaction before setting this flag.
  final bool verified;
  final String logPath, diagnostic;
  /// Dedicated nonzero result from the elevated pre-staging path guard.
  /// A positive advisory access probe alone must never set this flag.
  final bool aclRejected;
  bool get ok => outcome == InstallOutcome.committed && exitCode == 0 && verified;
}

abstract interface class InstallBackend {
  /// Read-only preparation. No service, registry or AppData writes.
  Future<InstallPlan> prepare(InstallRequest request);
  /// Revalidate the exact approved plan before any changes. Only return after
  /// commit, verified rollback, or a recovery-required result. On UAC denial
  /// return cancelledBeforeChanges only if nothing was changed.
  Future<InstallReceipt> execute(InstallPlan plan, void Function(InstallPhase) progress);
}

/// Optional read-only mode discovery, for the initial installer screen.
abstract interface class InstallModeProbe {
  Future<InstallPlan> preview(InstallRequest request);
}
