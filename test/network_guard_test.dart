import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/core/network_engine.dart';
import 'package:moonroad/core/network_guard.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/models/split_rules.dart';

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

Map<String, dynamic> wideRoute({
  String name = 'Radmin VPN',
  bool physical = false,
  String prefix = '0.0.0.0/0',
  int? routeMetric = 9256,
  int? interfaceMetric = 1,
}) => {
  'name': name,
  'physical': physical,
  'prefix': prefix,
  'routeMetric': routeMetric,
  'interfaceMetric': interfaceMetric,
};

Map<String, dynamic> physicalDefault({
  String prefix = '0.0.0.0/0',
  int? routeMetric = 0,
  int? interfaceMetric = 25,
}) => wideRoute(
  name: 'Ethernet',
  physical: true,
  prefix: prefix,
  routeMetric: routeMetric,
  interfaceMetric: interfaceMetric,
);

Map<String, dynamic> windowsEvidence(
  List<Map<String, dynamic>> routes, {
  List<String> named = const [],
}) => {
  'ownUp': false,
  'ownRoutes': <String>[],
  'conflicts': named,
  'physicalDns': <String>[],
  'physicalRoutes': <String>[],
  'manualProxy': false,
  'wideRoutes': routes,
};

List<String> conflicts(
  List<Map<String, dynamic>> routes, {
  List<String> named = const [],
}) => NetworkSnapshot.fromWindowsJson(
  windowsEvidence(routes, named: named),
).conflicts;

void main() {
  test('empty include is blocked before any Windows operation', () async {
    final engine = WindowsXrayEngine();
    final profile = MoonRoadProfile.parse(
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
  group('WS-10 wide route conflicts', () {
    test('Radmin observed 9256 + 1 loses to a physical default', () {
      expect(conflicts([wideRoute(), physicalDefault()]), isEmpty);
      expect(
        conflicts([wideRoute(name: 'Other virtual LAN'), physicalDefault()]),
        isEmpty,
      );
    });
    test('uses the sum of route and interface metrics, not either alone', () {
      expect(
        conflicts([
          wideRoute(routeMetric: 1, interfaceMetric: 100),
          physicalDefault(routeMetric: 10, interfaceMetric: 10),
        ]),
        isEmpty,
      );
      expect(
        conflicts([
          wideRoute(routeMetric: 10, interfaceMetric: 1),
          physicalDefault(routeMetric: 1, interfaceMetric: 100),
        ]),
        ['Radmin VPN'],
      );
    });
    test('equal metric or a preferred virtual route stays blocked', () {
      for (final metric in [25, 24]) {
        expect(
          conflicts([
            wideRoute(routeMetric: metric, interfaceMetric: 0),
            physicalDefault(),
          ]),
          ['Radmin VPN'],
        );
      }
    });
    test('requires a physical default from the same address family', () {
      expect(conflicts([wideRoute()]), ['Radmin VPN']);
      expect(
        conflicts([wideRoute(), physicalDefault(prefix: '::/0')]),
        ['Radmin VPN'],
      );
      expect(
        conflicts([wideRoute(prefix: '::/0'), physicalDefault()]),
        ['Radmin VPN'],
      );
      expect(
        conflicts([wideRoute(prefix: '::/0'), physicalDefault(prefix: '::/0')]),
        isEmpty,
      );
    });
    test('any single IPv4 or IPv6 half-default stays blocked', () {
      for (final prefix in ['0.0.0.0/1', '128.0.0.0/1', '::/1', '8000::/1']) {
        expect(
          conflicts([
            wideRoute(prefix: prefix),
            physicalDefault(),
            physicalDefault(prefix: '::/0'),
          ]),
          ['Radmin VPN'],
        );
      }
    });
    test('unknown, negative or out-of-range metrics stay blocked', () {
      for (final metric in <int?>[null, -1, 0x100000000]) {
        expect(
          conflicts([wideRoute(interfaceMetric: metric), physicalDefault()]),
          ['Radmin VPN'],
        );
        expect(
          conflicts([wideRoute(), physicalDefault(routeMetric: metric)]),
          ['Radmin VPN'],
        );
      }
    });
    test('best connected physical default is used', () {
      expect(
        conflicts([
          wideRoute(),
          physicalDefault(routeMetric: 20000),
          physicalDefault(),
        ]),
        isEmpty,
      );
    });
    test('a virtual competitor cannot qualify as physical', () {
      expect(
        conflicts([
          wideRoute(),
          wideRoute(name: 'Other tunnel', routeMetric: 1),
        ]),
        ['Other tunnel', 'Radmin VPN'],
      );
    });
    test('one conflicting route blocks even with another safe route', () {
      expect(
        conflicts([
          wideRoute(),
          wideRoute(prefix: '::/0', routeMetric: 0),
          physicalDefault(),
          physicalDefault(prefix: '::/0'),
        ]),
        ['Radmin VPN'],
      );
    });
    test('named and native VPN checks are preserved and deduplicated', () {
      expect(
        conflicts([
          wideRoute(),
          physicalDefault(),
          wideRoute(name: 'Happ', prefix: '0.0.0.0/1'),
        ], named: ['Radmin VPN', 'Happ', 'Native VPN']),
        ['Happ', 'Native VPN', 'Radmin VPN'],
      );
    });
    test('no virtual wide routes and ordinary physical routes are allowed', () {
      expect(conflicts([]), isEmpty);
      expect(conflicts([physicalDefault()]), isEmpty);
    });
    test('missing or malformed Windows evidence fails closed', () {
      expect(
        () => NetworkSnapshot.fromWindowsJson(
          windowsEvidence([])..remove('wideRoutes'),
        ),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => conflicts([wideRoute(prefix: '192.0.2.0/24')]),
        throwsFormatException,
      );
    });
  });
  test('Windows probe collects Radmin metrics and retains named VPN guard', () async {
    // Stub only the Windows cmdlets. Execute the exact production script in
    // Windows PowerShell, including the JSON serialization and family join.
    const fixture = r"""
function Get-NetAdapter {
  param([switch]$IncludeHidden, [switch]$Physical)
  $rows = @(
    [pscustomobject]@{ Name='Ethernet'; InterfaceDescription='NIC'; Status='Up'; HardwareInterface=$true; ifIndex=2 },
    [pscustomobject]@{ Name='Radmin VPN'; InterfaceDescription='Famatech Radmin VPN Ethernet Adapter'; Status='Up'; HardwareInterface=$false; ifIndex=19 },
    [pscustomobject]@{ Name='Happ'; InterfaceDescription='Wintun'; Status='Up'; HardwareInterface=$false; ifIndex=20 },
    [pscustomobject]@{ Name='Disabled LAN'; InterfaceDescription='Virtual LAN'; Status='Disabled'; HardwareInterface=$false; ifIndex=21 }
  )
  if ($Physical) { $rows | Where-Object HardwareInterface } else { $rows }
}
function Get-NetRoute {
  param($PolicyStore)
  [pscustomobject]@{ InterfaceIndex=2; InterfaceAlias='Ethernet'; AddressFamily=2; DestinationPrefix='0.0.0.0/0'; RouteMetric=0; NextHop='192.0.2.1' }
  [pscustomobject]@{ InterfaceIndex=19; InterfaceAlias='Radmin VPN'; AddressFamily=2; DestinationPrefix='0.0.0.0/0'; RouteMetric=9256; NextHop='26.0.0.1' }
  [pscustomobject]@{ InterfaceIndex=19; InterfaceAlias='Radmin VPN'; AddressFamily=2; DestinationPrefix='26.0.0.0/8'; RouteMetric=256; NextHop='0.0.0.0' }
  [pscustomobject]@{ InterfaceIndex=21; InterfaceAlias='Disabled LAN'; AddressFamily=2; DestinationPrefix='0.0.0.0/0'; RouteMetric=0; NextHop='192.0.2.1' }
}
function Get-NetIPInterface {
  param($PolicyStore)
  [pscustomobject]@{ InterfaceIndex=2; AddressFamily=2; ConnectionState='Connected'; InterfaceMetric=25 }
  [pscustomobject]@{ InterfaceIndex=19; AddressFamily=23; ConnectionState='Connected'; InterfaceMetric=35 }
  [pscustomobject]@{ InterfaceIndex=19; AddressFamily=2; ConnectionState='Connected'; InterfaceMetric=1 }
}
function Get-DnsClientServerAddress { if ($mrConnectOnly) { throw "Connect guard must not query DNS" } }
function Get-VpnConnection { param([switch]$AllUserConnection) }
function Get-ItemProperty { param($Path, $Name) if ($mrConnectOnly) { throw "Connect guard must not query proxy" }; [pscustomobject]@{ ProxyEnable=0 } }
""";
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final result = await Process.run(
      '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        '$fixture\n${NetworkSnapshot.windowsSnapshotScript}',
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 15));
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final routes = json['wideRoutes'] as List;
    expect(routes, hasLength(2));
    final radmin = routes.singleWhere((row) => row['name'] == 'Radmin VPN');
    expect(radmin['interfaceMetric'], 1);
    expect(radmin['routeMetric'], 9256);
    expect(NetworkSnapshot.fromWindowsJson(json).conflicts, ['Happ']);
    final fast = await Process.run(
      '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', '$fixture\n${NetworkSnapshot.windowsConnectGuardScript}'],
      stdoutEncoding: utf8, stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 15));
    expect(fast.exitCode, 0, reason: fast.stderr.toString());
    final fastJson = jsonDecode(fast.stdout as String) as Map<String, dynamic>;
    expect(fastJson['wideRoutes'], json['wideRoutes']);
    expect(fastJson['ownRoutes'], json['ownRoutes']);
    expect(fastJson['ownUp'], json['ownUp']);
    expect(NetworkSnapshot.fromWindowsJson(fastJson).conflicts, ['Happ']);
    expect(fastJson['physicalDns'], isEmpty);
    expect(fastJson['physicalRoutes'], isEmpty);
  }, skip: !Platform.isWindows);
}
