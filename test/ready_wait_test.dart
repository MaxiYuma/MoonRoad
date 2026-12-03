import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/core/ready_wait.dart';

void main() {
  test('ready immediately, no wait callback', () async {
    var calls = 0;
    expect(await waitForServiceReady(
      request: (_) async { calls++; return 'OK READY 1'; },
      cancelled: () => false,
      onWaiting: () => fail('unexpected waiting'),
    ), 'OK READY 1');
    expect(calls, 1);
  });

  test('retired row clears after more than the old retry count', () async {
    var calls = 0;
    var notices = 0;
    var elapsed = Duration.zero;
    expect(await waitForServiceReady(
      request: (_) async => ++calls == 21 ? 'OK READY 1' : 'ERR RETIRED',
      cancelled: () => false,
      onWaiting: () => notices++,
      elapsed: () => elapsed,
      pause: (d) async { elapsed += d; },
    ), 'OK READY 1');
    expect(calls, 21);
    expect(notices, 1);
    expect(elapsed, const Duration(seconds: 10));
  });

  test('deadline is bounded; never returns false READY', () async {
    var calls = 0;
    var elapsed = Duration.zero;
    expect(await waitForServiceReady(
      request: (timeout) async {
        expect(timeout, lessThanOrEqualTo(const Duration(seconds: 2)));
        calls++;
        return 'ERR RETIRED';
      },
      cancelled: () => false,
      onWaiting: () {},
      elapsed: () => elapsed,
      pause: (d) async { elapsed += d; },
      budget: const Duration(seconds: 2),
    ), 'ERR RETIRED');
    expect(calls, 4);
    expect(elapsed, const Duration(seconds: 2));
  });

  test('cancel before request', () async {
    expect(await waitForServiceReady(
      request: (_) async => throw StateError('unexpected request'),
      cancelled: () => true,
      onWaiting: () {},
    ), isNull);
  });

  test('cancel while waiting, no new request', () async {
    var calls = 0;
    var cancelled = false;
    expect(await waitForServiceReady(
      request: (_) async { calls++; return 'ERR RETIRED'; },
      cancelled: () => cancelled,
      onWaiting: () {},
      pause: (_) async { cancelled = true; },
    ), isNull);
    expect(calls, 1);
  });

  test('cancel even if pending READY succeeds', () async {
    var calls = 0;
    var cancelled = false;
    expect(await waitForServiceReady(
      request: (_) async {
        if (++calls == 1) return 'ERR RETIRED';
        cancelled = true;
        return 'OK READY 1';
      },
      cancelled: () => cancelled,
      onWaiting: () {},
      pause: (_) async {},
    ), isNull);
    expect(calls, 2);
  });

  test('cancel while pending READY fails', () async {
    var cancelled = false;
    expect(await waitForServiceReady(
      request: (_) async { cancelled = true; throw StateError('IPC'); },
      cancelled: () => cancelled,
      onWaiting: () {},
    ), isNull);
  });

  test('READY received after deadline cannot start a connection', () async {
    var elapsed = Duration.zero;
    await expectLater(waitForServiceReady(
      request: (_) async {
        elapsed = const Duration(seconds: 46);
        return 'OK READY 1';
      },
      cancelled: () => false,
      onWaiting: () {},
      elapsed: () => elapsed,
    ), throwsA(isA<TimeoutException>()));
  });

  test('unexpected or denied READY is not retried', () async {
    for (final error in ['ERR LIVE 5', 'ERR LIVE 170', 'ERR OWNER', 'ERR REQUEST']) {
      var calls = 0;
      expect(await waitForServiceReady(
        request: (_) async { calls++; return error; },
        cancelled: () => false,
        onWaiting: () => fail('unexpected waiting'),
      ), error);
      expect(calls, 1);
    }
  });

  test('IPC exception is not retried', () async {
    var calls = 0;
    await expectLater(waitForServiceReady(
      request: (_) async { calls++; throw StateError('IPC'); },
      cancelled: () => false,
      onWaiting: () {},
    ), throwsStateError);
    expect(calls, 1);
  });
}
