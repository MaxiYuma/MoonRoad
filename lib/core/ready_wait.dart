import 'dart:async';

/// Only READY is retried, and only for the explicit retired-adapter response.
/// null means cancelled before any claim or connect. Other errors are returned
/// unmodified, and IPC errors are propagated. The clock is monotonic.
Future<String?> waitForServiceReady({
  required Future<String> Function(Duration timeout) request,
  required bool Function() cancelled,
  required void Function() onWaiting,
  Duration budget = const Duration(seconds: 45),
  Duration interval = const Duration(milliseconds: 500),
  Duration requestBudget = const Duration(seconds: 8),
  Duration Function()? elapsed,
  Future<void> Function(Duration)? pause,
}) async {
  if (budget <= Duration.zero || requestBudget <= Duration.zero ||
      interval < Duration.zero) {
    throw ArgumentError('Invalid READY wait timing');
  }
  final clock = Stopwatch()..start();
  final now = elapsed ?? (() => clock.elapsed);
  final delay = pause ?? ((duration) => Future<void>.delayed(duration));
  var waiting = false;
  while (true) {
    if (cancelled()) return null;
    final left = budget - now();
    if (left <= Duration.zero) {
      if (waiting) return 'ERR RETIRED';
      throw TimeoutException('READY deadline');
    }
    final String reply;
    try {
      reply = await request(left < requestBudget ? left : requestBudget);
    } catch (_) {
      if (cancelled()) return null;
      rethrow;
    }
    if (cancelled()) return null;
    if (now() >= budget) {
      if (waiting || reply == 'ERR RETIRED') return 'ERR RETIRED';
      throw TimeoutException('READY deadline');
    }
    if (reply != 'ERR RETIRED') return reply;
    if (!waiting) {
      waiting = true;
      onWaiting();
    }
    if (cancelled()) return null;
    final remaining = budget - now();
    if (remaining <= Duration.zero) return reply;
    await delay(remaining < interval ? remaining : interval);
  }
}
