import 'package:flutter_test/flutter_test.dart';
import 'package:novalink/core/network_engine.dart';
import 'package:novalink/core/network_guard.dart';
import 'package:novalink/models/profile.dart';
import 'package:novalink/models/split_rules.dart';

NetworkSnapshot snapshot({
  bool up = false,
  List<String> routes = const [],
  List<String> conflicts = const [],
  List<String> dns = const [],
  List<String> physical = const [],
  bool proxy = false,
}) => NetworkSnapshot.fromJson({
  'ownUp': up,
  'ownRoutes': routes,
  'conflicts': conflicts,
  'physicalDns': dns,
  'physicalRoutes': physical,
  'manualProxy': proxy,
});

void main() {
  test('empty include is blocked before any Windows operation', () async {
    final engine = WindowsXrayEngine();
    final profile = NovaProfile.parse(
      'vless://00000000-0000-4000-8000-000000000001@example.org:443?security=tls',
    );
    await expectLater(
      engine.connect(profile, split: SplitRules(enabled: true)),
      throwsA(
        isA<CoreException>().having(
          (e) => e.message,
          'message',
          contains('Список правил пуст'),
        ),
      ),
    );
    expect(engine.running, isFalse);
  });
  test('full, exclude and domains-only are not empty include', () {
    expect(SplitRules().emptyInclude, isFalse);
    expect(
      SplitRules(enabled: true, mode: SplitMode.exclude).emptyInclude,
      isFalse,
    );
    expect(
      SplitRules(enabled: true, domains: ['example.org']).emptyInclude,
      isFalse,
    );
  });
  test('separate IP family counters', () {
    final rules = SplitRules(addresses: ['192.0.2.1', '2001:db8::/32']);
    expect(rules.ipv4Count, 1);
    expect(rules.ipv6Count, 1);
  });
  test('even partial own route is residual', () {
    final state = snapshot(routes: ['128.0.0.0/1']);
    expect(state.residual, isTrue);
    expect(state.ipv4, isFalse);
    expect(snapshot(up: true).residual, isTrue);
    expect(snapshot().residual, isFalse);
  });
  test('both default route families recognized', () {
    final state = snapshot(routes: ['0.0.0.0/1', '128.0.0.0/1', '::/0']);
    expect(state.ipv4, isTrue);
    expect(state.ipv6, isTrue);
  });
  test('physical DNS and route differences are reported without mutation', () {
    final before = snapshot(dns: ['1:a', '2:b'], physical: ['old']);
    expect(
      snapshot(dns: ['2:b', '1:a'], physical: ['old']).changesFrom(before),
      isEmpty,
    );
    expect(
      snapshot(dns: ['1:c'], physical: ['new']).changesFrom(before),
      hasLength(2),
    );
  });
  test('conflict and manual proxy fields preserved', () {
    final state = snapshot(conflicts: ['happ-xray'], proxy: true);
    expect(state.conflicts, ['happ-xray']);
    expect(state.manualProxy, isTrue);
  });
}
