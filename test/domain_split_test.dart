import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/split_rules.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/core/xray_config.dart';

const key =
    'vless://00000000-0000-4000-8000-000000000001@example.org:443?security=tls';
void main() {
  test('old storage loads without domains and preserves IPs', () {
    final r = SplitRules.fromJson({
      'schema': 1,
      'enabled': true,
      'mode': 'include',
      'addresses': ['192.0.2.1'],
    });
    expect(r.domains, isEmpty);
    expect(r.addresses, ['192.0.2.1/32']);
  });
  test('domains normalized and saved', () {
    final r = SplitRules(
      domains: ['EXAMPLE.org.', '*.example.org', 'test.example.net'],
    );
    expect(r.domains, ['example.org', 'test.example.net']);
    expect(SplitRules.fromJson(r.toJson()).domains, r.domains);
  });
  test('invalid domain rules rejected', () {
    for (final text in [
      'https://example.org',
      '192.0.2.1',
      'a..org',
      'regexp:.*',
      'example.org/path',
    ]) {
      expect(() => parseDomains(text), throwsFormatException);
    }
  });
  test('include mode matches domain OR IP and uses routeOnly', () {
    final c = buildXrayConfig(
      MoonRoadProfile.parse(key),
      split: SplitRules(
        enabled: true,
        domains: ['example.net'],
        addresses: ['192.0.2.1'],
      ),
    );
    expect(c['inbounds'][0]['sniffing']['routeOnly'], true);
    final rules = c['routing']['rules'];
    expect(rules[0]['domain'], ['domain:example.net']);
    expect(rules[0]['outboundTag'], 'vpn');
    expect(rules[1]['ip'], ['192.0.2.1/32']);
    expect(rules[1]['outboundTag'], 'vpn');
    expect(rules[2]['outboundTag'], 'direct');
  });
  test('exclude mode routes matched domains directly', () {
    final c = buildXrayConfig(
      MoonRoadProfile.parse(key),
      split: SplitRules(
        enabled: true,
        mode: SplitMode.exclude,
        domains: ['example.net'],
      ),
    );
    expect(c['routing']['rules'][0]['outboundTag'], 'direct');
    expect(c['routing']['rules'][1]['outboundTag'], 'vpn');
  });
  test('full tunnel ignores saved domains', () {
    final c = buildXrayConfig(
      MoonRoadProfile.parse(key),
      split: SplitRules(domains: ['example.net']),
    );
    expect(c['outbounds'].length, 1);
    expect(c.containsKey('routing'), false);
    expect(c['inbounds'][0].containsKey('sniffing'), false);
  });
}
