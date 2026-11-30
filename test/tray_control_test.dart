import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/models/split_rules.dart';
import 'package:moonroad/services/tray_control.dart';

MoonRoadProfile profile(String name, int port) => MoonRoadProfile.parse(
  'vless://00000000-0000-0000-0000-000000000001@example.org:$port#$name',
);

void main() {
  test('native snapshot contains opaque IDs and display names, no links', () {
    final a = profile('Same', 443), b = profile('Same', 8443);
    final choices = TrayProfileChoices();
    final data = choices.snapshot([a, b], b.link);
    final ids = data['profileIds'] as List<String>;
    expect(ids.toSet().length, 2);
    expect(data['selectedProfileId'], ids[1]);
    expect(data['profileNames'], ['Same', 'Same']);
    expect(data.toString(), isNot(contains('vless://')));
    expect(choices.resolve(ids[1], [a, b]), same(b));
    expect(choices.snapshot([a, b], a.link)['profileIds'], ids);
  });
  test('stale, reordered and forged choices rejected', () {
    final a = profile('A', 443), b = profile('B', 8443);
    final choices = TrayProfileChoices();
    final id =
        (choices.snapshot([a, b], a.link)['profileIds'] as List<String>).first;
    expect(choices.resolve(id, [b, a]), isNull);
    expect(choices.resolve(id, [b]), isNull);
    expect(choices.resolve('forged', [a, b]), isNull);
    choices.reset();
    choices.snapshot([a, b], a.link);
    expect(choices.resolve(id, [a, b]), isNull);
  });
  test('all routing changes preserve IPv4, IPv6 and domains', () {
    final old = SplitRules(
      enabled: true,
      mode: SplitMode.include,
      addresses: ['192.0.2.0/24', '2001:db8::/32'],
      domains: ['example.org'],
    );
    var current = old;
    for (final mode in ['full', 'exclude', 'include']) {
      current = trayRoutingSelection(current, mode)!;
      expect(trayRoutingMode(current), mode);
      expect(current.addresses, old.addresses);
      expect(current.domains, old.domains);
    }
    expect(trayRoutingSelection(current, 'unknown'), isNull);
    expect(trayRoutingSelection(current, 'include'), same(current));
  });
  test('empty include is still blocked by existing connection invariant', () {
    final next = trayRoutingSelection(SplitRules(), 'include')!;
    expect(next.emptyInclude, isTrue);
    expect(trayRoutingSelection(next, 'full')!.emptyInclude, isFalse);
  });
}
