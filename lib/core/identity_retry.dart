/// Retry only a terminal result from an accepted operation, never an ambiguous
/// transport response, rejected admission, or a request that may still be live.
/// No check launches a tunnel or reserves ownership. All fail closed.
/// The caller must CLAIM again and
/// use a fresh typed payload. A fresh service preflight still runs on CONNECT.
Future<bool> canRetryIdentityConflict({
  required String reply,
  required bool terminal,
  required bool alreadyRetried,
  required bool Function() cancelled,
  required Future<bool> Function() disconnected,
  required Future<String> Function(String) request,
}) async {
  if (reply != 'ERR LIVE 52' || !terminal || alreadyRetried || cancelled()) {
    return false;
  }
  try {
    if (!await disconnected() || cancelled()) return false;
    if (await request('OWNER') != 'OK OWNER 1 FREE' || cancelled()) return false;
    if (await request('GUARD') != 'OK GUARD 1' || cancelled()) return false;
    if (await request('READY') != 'OK READY 1' || cancelled()) return false;
    return true;
  } catch (_) {
    return false;
  }
}
