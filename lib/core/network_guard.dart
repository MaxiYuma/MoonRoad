import 'dart:convert';
import 'dart:io';

/// Local read-only Windows snapshot. No network probes or adapter changes.
class NetworkSnapshot {
  final bool ownUp;
  final List<String> ownRoutes;
  final List<String> conflicts;
  final List<String> physicalDns;
  final List<String> physicalRoutes;
  final bool manualProxy;

  NetworkSnapshot.fromJson(Map<String, dynamic> json)
    : ownUp = json['ownUp'] as bool,
      ownRoutes = List<String>.from(json['ownRoutes'] as List),
      conflicts = List<String>.from(json['conflicts'] as List),
      physicalDns = List<String>.from(json['physicalDns'] as List),
      physicalRoutes = List<String>.from(json['physicalRoutes'] as List),
      manualProxy = json['manualProxy'] as bool;

  /// The Windows probe supplies route evidence separately from the existing
  /// named VPN checks. Missing or malformed evidence must not allow a session.
  factory NetworkSnapshot.fromWindowsJson(Map<String, dynamic> json) {
    final conflicts = <String>{...List<String>.from(json['conflicts'] as List)};
    final routes = (json['wideRoutes'] as List)
        .map((row) => _WideRoute.fromJson(row as Map<String, dynamic>))
        .toList();
    final bestPhysical = <String, int>{};
    for (final route in routes) {
      final metric = route.effectiveMetric;
      if (!route.physical || !route.isDefault || metric == null) continue;
      final best = bestPhysical[route.prefix];
      if (best == null || metric < best) {
        bestPhysical[route.prefix] = metric;
      }
    }
    for (final route in routes) {
      if (route.physical) continue;
      final metric = route.effectiveMetric;
      final physicalMetric = bestPhysical[route.prefix];
      // Longest-prefix match takes precedence over metrics. Only a strictly
      // less preferred /0 with a connected physical /0 of the same family is
      // eligible for the exception. A /1 or unknown metric stays blocked.
      if (!route.isDefault ||
          metric == null ||
          physicalMetric == null ||
          metric <= physicalMetric) {
        conflicts.add(route.name);
      }
    }
    return NetworkSnapshot.fromJson({
      ...json,
      'conflicts': conflicts.toList()..sort(),
    });
  }

  bool get residual => ownUp || ownRoutes.isNotEmpty;
  bool get ipv4 =>
      ownRoutes.contains('0.0.0.0/0') ||
      (ownRoutes.contains('0.0.0.0/1') && ownRoutes.contains('128.0.0.0/1'));
  bool get ipv6 =>
      ownRoutes.contains('::/0') ||
      (ownRoutes.contains('::/1') && ownRoutes.contains('8000::/1'));

  static bool sameEntries(List<String> a, List<String> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  List<String> changesFrom(NetworkSnapshot before) => [
    if (!sameEntries(physicalDns, before.physicalDns))
      'DNS физических адаптеров отличается от состояния до подключения.',
    if (!sameEntries(physicalRoutes, before.physicalRoutes))
      'Основные маршруты физических адаптеров изменились.',
  ];

  static Future<NetworkSnapshot> read({bool connectOnly = false}) async {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final exe = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    final result = await Process.run(
      exe,
      ['-NoProfile', '-NonInteractive', '-Command',
        connectOnly ? windowsConnectGuardScript : windowsSnapshotScript],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      runInShell: false,
    ).timeout(const Duration(seconds: 15));
    if (result.exitCode != 0) throw StateError('network snapshot failed');
    return NetworkSnapshot.fromWindowsJson(
      jsonDecode(result.stdout as String) as Map<String, dynamic>,
    );
  }

  /// Read-only probe source, also used by the Windows fixture test.
  static String get windowsConnectGuardScript =>
      r'$mrConnectOnly = $true' '\n' + windowsSnapshotScript;

  static const windowsSnapshotScript = r'''
$ErrorActionPreference = 'Stop'
$WarningPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$adapters = @(Get-NetAdapter -IncludeHidden)
$physical = @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up')
$routes = @(Get-NetRoute -PolicyStore ActiveStore)
$ipInterfaces = @(Get-NetIPInterface -PolicyStore ActiveStore)
$dns = @()
if (!$mrConnectOnly) { $dns = @(Get-DnsClientServerAddress) }
$wide = @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','::/0','::/1','8000::/1')
$own = @($adapters | Where-Object Name -eq 'MoonRoad-TUN')
$ownRoutes = @($routes | Where-Object { $_.InterfaceAlias -eq 'MoonRoad-TUN' -and ($_.DestinationPrefix -in $wide -or $_.Protocol -eq 'NetMgmt') } | ForEach-Object DestinationPrefix | Sort-Object -Unique)
# Keep existing named VPN checks, including native VPN connections.
$conflicts = @($adapters | Where-Object {
  $_.Status -eq 'Up' -and $_.Name -ne 'MoonRoad-TUN' -and
  (($_.Name + ' ' + $_.InterfaceDescription) -match 'happ|wintun|wireguard|amnezia|openvpn|tap-windows|ovpn-dco|hiddify|v2ray|sing-box|clash|mihomo|tailscale|zerotier|outline|fortinet|anyconnect|globalprotect|\btun\b')
} | ForEach-Object Name)
# Report all wide routes on active non-hardware adapters and physical
# comparators. Never use a virtual interface as a physical comparator.
$wideRoutes = @(foreach ($a in @($adapters | Where-Object { $_.Status -eq 'Up' -and $_.Name -ne 'MoonRoad-TUN' })) {
  $isPhysical = [bool]($a.HardwareInterface -and $a.ifIndex -in $physical.ifIndex)
  if ($a.HardwareInterface -and !$isPhysical) { continue }
  foreach ($r in @($routes | Where-Object { $_.InterfaceIndex -eq $a.ifIndex -and $_.DestinationPrefix -in $wide })) {
    $ip = @($ipInterfaces | Where-Object { $_.InterfaceIndex -eq $a.ifIndex -and $_.AddressFamily -eq $r.AddressFamily })
    $interfaceMetric = $null
    if ($ip.Count -eq 1 -and $ip[0].ConnectionState -eq 'Connected' -and $null -ne $ip[0].InterfaceMetric) {
      $interfaceMetric = [long]$ip[0].InterfaceMetric
    }
    $routeMetric = $null
    if ($null -ne $r.RouteMetric) { $routeMetric = [long]$r.RouteMetric }
    [pscustomobject]@{
      name = [string]$a.Name
      physical = $isPhysical
      prefix = [string]$r.DestinationPrefix
      routeMetric = $routeMetric
      interfaceMetric = $interfaceMetric
    }
  }
})
if (Get-Command Get-VpnConnection -ErrorAction SilentlyContinue) {
  $connections = @(Get-VpnConnection -ErrorAction SilentlyContinue) + @(Get-VpnConnection -AllUserConnection -ErrorAction SilentlyContinue)
  $conflicts += @($connections | Where-Object ConnectionStatus -eq 'Connected' | ForEach-Object Name)
}
$physicalDns = @(); $physicalRoutes = @(); $proxyEnabled = $false
if (!$mrConnectOnly) {
$physicalDns = @(foreach ($a in $physical) {
  foreach ($d in @($dns | Where-Object InterfaceIndex -eq $a.ifIndex)) {
    "$($a.ifIndex):$($d.AddressFamily):$($d.ServerAddresses -join ',')"
  }
})
$physicalRoutes = @($routes | Where-Object { $_.InterfaceIndex -in $physical.ifIndex -and $_.DestinationPrefix -in $wide } | ForEach-Object { "$($_.InterfaceIndex):$($_.DestinationPrefix):$($_.NextHop):$($_.RouteMetric)" })
$proxy = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable -ErrorAction SilentlyContinue
$proxyEnabled = [bool]($proxy.ProxyEnable -eq 1)
}
[pscustomobject]@{
  ownUp = [bool](@($own | Where-Object Status -eq 'Up').Count -gt 0)
  ownRoutes = @($ownRoutes)
  conflicts = @($conflicts | Sort-Object -Unique)
  wideRoutes = @($wideRoutes)
  physicalDns = @($physicalDns | Sort-Object -Unique)
  physicalRoutes = @($physicalRoutes | Sort-Object -Unique)
  manualProxy = $proxyEnabled
} | ConvertTo-Json -Depth 4 -Compress
''';
}

/// A local, active-store route with a metric from its own IP family.
class _WideRoute {
  static const _prefixes = {
    '0.0.0.0/0',
    '0.0.0.0/1',
    '128.0.0.0/1',
    '::/0',
    '::/1',
    '8000::/1',
  };
  final String name;
  final bool physical;
  final String prefix;
  final int? routeMetric;
  final int? interfaceMetric;

  _WideRoute.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String,
      physical = json['physical'] as bool,
      prefix = json['prefix'] as String,
      routeMetric = json['routeMetric'] as int?,
      interfaceMetric = json['interfaceMetric'] as int? {
    if (name.isEmpty || !_prefixes.contains(prefix)) {
      throw const FormatException('invalid wide route evidence');
    }
  }

  bool get isDefault => prefix == '0.0.0.0/0' || prefix == '::/0';

  int? get effectiveMetric {
    final route = routeMetric;
    final iface = interfaceMetric;
    // Both Windows metric fields are unsigned 32-bit values. Do not let
    // missing, negative or out-of-range evidence qualify for the exception.
    if (route == null ||
        iface == null ||
        route < 0 ||
        iface < 0 ||
        route > 0xffffffff ||
        iface > 0xffffffff) {
      return null;
    }
    return route + iface;
  }
}
