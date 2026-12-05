import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/core/route_plan.dart';
import 'package:moonroad/core/xray_config.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/models/split_rules.dart';

final profile = MoonRoadProfile.parse(
  'vless://00000000-0000-4000-8000-000000000001@example.org:443?security=tls',
);
Map settings(SplitRules rules) =>
    buildXrayConfig(profile, split: rules)['inbounds'][0]['settings'] as Map;
void main() {
  test('IPv4 only installs only selected IPv4 routes', () {
    final r = SplitRules(enabled: true, addresses: ['192.0.2.0/24']);
    final s = settings(r);
    expect(s['autoSystemRoutingTable'], ['192.0.2.0/24']);
    expect(s.containsKey('dns'), false);
    expect(s.containsKey('autoSystemWfpBlockLeak'), false);
    expect(s['autoOutboundsInterface'], 'auto');
  });
  test('IPv6 only does not require an IPv4 route', () {
    final p = RoutePlan.fromRules(
      SplitRules(enabled: true, addresses: ['2001:db8::/32']),
    );
    expect(p.selective, true);
    expect(p.confirms(['2001:0db8:0:0::/32']), true);
    expect(p.confirms(['0.0.0.0/0']), false);
  });
  test('mixed lists require every selected prefix', () {
    final p = RoutePlan.fromRules(
      SplitRules(enabled: true, addresses: ['192.0.2.0/24', '2001:db8::/32']),
    );
    expect(p.confirms(['192.0.2.0/24']), false);
    expect(p.confirms(['192.0.2.0/24', '2001:db8::/32']), true);
  });
  test('full, exclude, mixed domain and IP retain original DNS and WFP', () {
    for (final r in [
      SplitRules(),
      SplitRules(
        enabled: true,
        mode: SplitMode.exclude,
        addresses: ['192.0.2.0/24'],
      ),
      SplitRules(
        enabled: true,
        domains: ['example.org'],
        addresses: ['192.0.2.0/24'],
      ),
    ]) {
      final s = settings(r);
      expect(s['autoSystemRoutingTable'], ['0.0.0.0/0', '::/0']);
      expect(s['dns'], ['1.1.1.1', '9.9.9.9']);
      expect(s['autoSystemWfpBlockLeak'], ['dns', 'misconfigtun']);
    }
  });
  test('wide explicit default and two halves use legacy routing', () {
    for (final list in [
      ['0.0.0.0/0'],
      ['::/0'],
      ['0.0.0.0/1', '128.0.0.0/1'],
      ['::/1', '8000::/1'],
    ]) {
      expect(
        RoutePlan.fromRules(SplitRules(enabled: true, addresses: list))
            .selective,
        false,
      );
    }
  });
  test('selective confirmation rejects unintended broad routes', () {
    final p = RoutePlan.fromRules(
      SplitRules(enabled: true, addresses: ['192.0.2.0/24']),
    );
    for (final wide in ['0.0.0.0/0', '::/0', '0.0.0.0/1', '128.0.0.0/1', '::/1', '8000::/1']) {
      expect(p.confirms(['192.0.2.0/24', wide]), false, reason: wide);
    }
    final half = RoutePlan.fromRules(
      SplitRules(enabled: true, addresses: ['0.0.0.0/1']),
    );
    expect(half.confirms(['0.0.0.0/1']), true);
    expect(half.confirms(['0.0.0.0/1', '128.0.0.0/1']), false);
  });
  test('route confirmation supports split default routes', () {
    final p = RoutePlan.fromRules(SplitRules());
    expect(p.confirms(['0.0.0.0/1', '128.0.0.0/1', '::/1', '8000::/1']), true);
    expect(p.confirms(['0.0.0.0/0']), false);
  });
}
