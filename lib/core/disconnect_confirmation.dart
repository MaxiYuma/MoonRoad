/// Read-only retry policy; true must mean an authenticated DISCONNECTED status.
/// No retry of a privileged command and no acceptance of UNKNOWN or ERROR.
Future<bool> confirmDisconnect(Future<bool> Function() sample, {
  int attempts = 6, Duration interval = const Duration(seconds: 1),
}) async {
  for (var i = 0; i < attempts; i++) {
    if (await sample()) return true;
    if (i + 1 < attempts) await Future<void>.delayed(interval);
  }
  return false;
}
