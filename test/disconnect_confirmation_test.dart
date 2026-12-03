import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/core/disconnect_confirmation.dart';

void main() {
  test('confirmed immediately', () async {
    var calls = 0;
    expect(await confirmDisconnect(() async { calls++; return true; },
      interval: Duration.zero), isTrue);
    expect(calls, 1);
  });
  test('transient failure then confirmed cleanup', () async {
    var calls = 0;
    expect(await confirmDisconnect(() async => ++calls == 3,
      interval: Duration.zero), isTrue);
    expect(calls, 3);
  });
  test('no false success when service never confirms', () async {
    var calls = 0;
    expect(await confirmDisconnect(() async { calls++; return false; },
      attempts: 4, interval: Duration.zero), isFalse);
    expect(calls, 4);
  });
}
