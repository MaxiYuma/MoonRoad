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

  static Future<NetworkSnapshot> read() async {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final exe = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    final result = await Process.run(
      exe,
      ['-NoProfile', '-NonInteractive', '-Command', _script],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      runInShell: false,
    ).timeout(const Duration(seconds: 15));
    if (result.exitCode != 0) throw StateError('network snapshot failed');
    return NetworkSnapshot.fromJson(
      jsonDecode(result.stdout as String) as Map<String, dynamic>,
    );
  }

  static const _script = r'''
$ErrorActionPreference = 'Stop'
$WarningPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$adapters = @(Get-NetAdapter -IncludeHidden)
$physical = @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up')
$routes = @(Get-NetRoute -PolicyStore ActiveStore)
$dns = @(Get-DnsClientServerAddress)
$wide = @('0.0.0.0/0','0.0.0.0/1','128.0.0.0/1','::/0','::/1','8000::/1')
$own = @($adapters | Where-Object Name -eq 'NovaLink-TUN')
$ownRoutes = @($routes | Where-Object { $_.InterfaceAlias -eq 'NovaLink-TUN' -and ($_.DestinationPrefix -in $wide -or $_.Protocol -eq 'NetMgmt') } | ForEach-Object DestinationPrefix | Sort-Object -Unique)
$conflicts = @($adapters | Where-Object {
  $_.Status -eq 'Up' -and $_.Name -ne 'NovaLink-TUN' -and
  (($_.Name + ' ' + $_.InterfaceDescription) -match 'happ|wintun|wireguard|amnezia|openvpn|tap-windows|ovpn-dco|hiddify|v2ray|sing-box|clash|mihomo|tailscale|zerotier|outline|fortinet|anyconnect|globalprotect|\btun\b' -or
    (!$_.HardwareInterface -and $_.ifIndex -in @($routes | Where-Object DestinationPrefix -in $wide | ForEach-Object InterfaceIndex)))
} | ForEach-Object Name)
if (Get-Command Get-VpnConnection -ErrorAction SilentlyContinue) {
  $connections = @(Get-VpnConnection -ErrorAction SilentlyContinue) + @(Get-VpnConnection -AllUserConnection -ErrorAction SilentlyContinue)
  $conflicts += @($connections | Where-Object ConnectionStatus -eq 'Connected' | ForEach-Object Name)
}
$physicalDns = @(foreach ($a in $physical) {
  foreach ($d in @($dns | Where-Object InterfaceIndex -eq $a.ifIndex)) {
    "$($a.ifIndex):$($d.AddressFamily):$($d.ServerAddresses -join ',')"
  }
})
$physicalRoutes = @($routes | Where-Object { $_.InterfaceIndex -in $physical.ifIndex -and $_.DestinationPrefix -in $wide } | ForEach-Object { "$($_.InterfaceIndex):$($_.DestinationPrefix):$($_.NextHop):$($_.RouteMetric)" })
$proxy = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable -ErrorAction SilentlyContinue
[pscustomobject]@{
  ownUp = [bool](@($own | Where-Object Status -eq 'Up').Count -gt 0)
  ownRoutes = @($ownRoutes)
  conflicts = @($conflicts | Sort-Object -Unique)
  physicalDns = @($physicalDns | Sort-Object -Unique)
  physicalRoutes = @($physicalRoutes | Sort-Object -Unique)
  manualProxy = [bool]($proxy.ProxyEnable -eq 1)
} | ConvertTo-Json -Compress
''';
}
