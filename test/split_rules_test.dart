import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/split_rules.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/core/xray_config.dart';

const key =
    'vless://00000000-0000-4000-8000-000000000001@example.com:443?security=tls';
void main() {
  test('default mode is include, full tunnel preserved until enabled', () {
    final r = SplitRules();
    expect(r.enabled, false);
    expect(r.mode, SplitMode.include);
    expect(
      buildXrayConfig(MoonRoadProfile.parse(key), split: r)['outbounds'].length,
      1,
    );
  });
  test('normalize and deduplicate IPv4 and IPv6', () {
    expect(parseAddresses('192.0.2.5/24\n192.0.2.0/24\n2001:db8::1/32'), [
      '192.0.2.0/24',
      '2001:db8::/32',
    ]);
  });
  test('reject invalid address and prefix', () {
    for (final x in [
      'example.com',
      '192.0.2.1/33',
      '2001:db8::/129',
      '<html>',
    ]) {
      expect(() => parseAddresses(x), throwsFormatException);
    }
  });
  test('JSON round trip', () {
    final r = SplitRules(enabled: true, addresses: ['192.0.2.1']);
    expect(SplitRules.fromJson(r.toJson()).toJson(), r.toJson());
  });
  test('include rules route only selected IP to vpn', () {
    final c = buildXrayConfig(
      MoonRoadProfile.parse(key),
      split: SplitRules(enabled: true, addresses: ['192.0.2.0/24']),
    );
    expect(c['outbounds'][0]['tag'], 'direct');
    expect(c['outbounds'][0].containsKey('settings'), false);
    expect(c['routing']['rules'][0].containsKey('port'), false);
    expect(c['routing']['rules'][0]['outboundTag'], 'vpn');
    expect(c['routing']['rules'][1]['outboundTag'], 'direct');
  });
  test('empty include is refused by the config builder', () {
    expect(
      () => buildXrayConfig(
        MoonRoadProfile.parse(key),
        split: SplitRules(enabled: true),
      ),
      throwsFormatException,
    );
  });
  test('canonical domain byte budget agrees with native policy', () {
    final domains = List.generate(8192, (i) =>
        '${10000 + i}${List.filled(57, 'a').join()}.${List.filled(60, 'b').join()}.net');
    expect(domains.first.length, 127);
    expect(domains.join('\n').length, maxSplitBytes - 1);
    expect(SplitRules(domains: domains).domains.length, 8192);
    // Exactly 1 MiB remains valid in storage and the native service.
    domains[0] = 'a${domains[0]}';
    expect(domains.join('\n').length, maxSplitBytes);
    expect(SplitRules(domains: domains).domains.length, 8192);
    domains[1] = 'a${domains[1]}';
    expect(() => SplitRules(domains: domains), throwsFormatException);
  });
  test('exclude rules and fallback', () {
    final c = buildXrayConfig(
      MoonRoadProfile.parse(key),
      split: SplitRules(
        enabled: true,
        mode: SplitMode.exclude,
        addresses: ['192.0.2.0/24'],
      ),
    );
    expect(c['outbounds'][0]['tag'], 'vpn');
    expect(c['routing']['rules'][0]['port'], '53,853');
    expect(c['routing']['rules'][0]['outboundTag'], 'vpn');
    expect(c['routing']['rules'][1]['outboundTag'], 'direct');
    expect(c['routing']['rules'][2]['outboundTag'], 'vpn');
    expect(c['outbounds'][1]['settings']['finalRules'], [
      {'action': 'block', 'network': 'tcp,udp', 'port': '53,853'},
    ]);
  });
}
