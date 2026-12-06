import '../models/profile.dart';
import '../models/split_rules.dart';
import 'route_plan.dart';

/// Converts a supported VLESS link into a Windows TUN configuration.
/// Unsupported transports/options are rejected rather than silently weakened.
Map<String, dynamic> buildXrayConfig(MoonRoadProfile profile, {SplitRules? split}) {
  if (split?.emptyInclude == true) {
    throw const FormatException('Список выбранных правил пуст.');
  }
  final uri = Uri.parse(profile.link);
  final q = uri.queryParameters;
  final security = q['security'] ?? 'none';
  final transport = q['type'] ?? 'tcp';
  if (!['tls', 'reality'].contains(security)) {
    throw const FormatException('Поддерживаются только TLS и REALITY.');
  }
  if (!['tcp', 'raw', 'ws', 'xhttp'].contains(transport)) {
    throw const FormatException('Этот транспорт пока не поддерживается.');
  }
  if ((q['encryption'] ?? 'none') != 'none' ||
      (q['allowInsecure'] ?? '0') != '0' ||
      (q['headerType'] ?? 'none') != 'none') {
    throw const FormatException('Неподдерживаемые параметры профиля.');
  }
  const supported = {
    'security',
    'type',
    'encryption',
    'flow',
    'sni',
    'fp',
    'alpn',
    'pbk',
    'sid',
    'spx',
    'path',
    'host',
    'mode',
    'headerType',
    'allowInsecure',
    'support-x25519mlkem768',
  };
  final unsupported = q.keys.where((k) => !supported.contains(k)).toList()
    ..sort();
  if (unsupported.isNotEmpty) {
    final names = unsupported
        .map(
          (k) => RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(k)
              ? k
              : '[неизвестный параметр]',
        )
        .join(', ');
    throw FormatException('Неподдерживаемые параметры ключа: $names.');
  }

  // 3X-UI share-link compatibility hint, not an Xray JSON field.
  // The actual ML-KEM handshake is implemented by Xray-core.
  // Do not silently accept requests to disable this capability.
  final mlkemHint = q['support-x25519mlkem768'];
  if (mlkemHint != null && (security != 'reality' || mlkemHint != 'true')) {
    throw const FormatException(
      'Неподдерживаемое значение support-x25519mlkem768.',
    );
  }
  final flow = q['flow'] ?? '';
  if (flow.isNotEmpty &&
      (flow != 'xtls-rprx-vision' || !['tcp', 'raw'].contains(transport))) {
    throw const FormatException('Неподдерживаемый flow.');
  }
  final stream = <String, dynamic>{
    'network': transport == 'raw' ? 'tcp' : transport,
    'security': security,
  };
  if (security == 'tls') {
    stream['tlsSettings'] = <String, dynamic>{
      'serverName': q['sni']?.isNotEmpty == true ? q['sni'] : profile.host,
      'allowInsecure': false,
      if (q['fp']?.isNotEmpty == true) 'fingerprint': q['fp'],
      if (q['alpn']?.isNotEmpty == true) 'alpn': q['alpn']!.split(','),
    };
  } else {
    if (q['sni']?.isNotEmpty != true ||
        q['pbk']?.isNotEmpty != true ||
        q['fp']?.isNotEmpty != true) {
      throw const FormatException(
        'В REALITY отсутствуют обязательные параметры.',
      );
    }
    stream['realitySettings'] = <String, dynamic>{
      'serverName': q['sni'],
      'fingerprint': q['fp'],
      'publicKey': q['pbk'],
      'shortId': q['sid'] ?? '',
      'spiderX': q['spx'] ?? '',
    };
  }
  if (transport == 'ws') {
    stream['wsSettings'] = <String, dynamic>{
      'path': q['path'] ?? '/',
      if (q['host']?.isNotEmpty == true) 'headers': {'Host': q['host']},
    };
  }
  if (transport == 'xhttp') {
    stream['xhttpSettings'] = <String, dynamic>{
      'path': q['path'] ?? '/',
      if (q['host']?.isNotEmpty == true) 'host': q['host'],
      if (q['mode']?.isNotEmpty == true) 'mode': q['mode'],
    };
  }
  final vpn = <String, dynamic>{
    'tag': 'vpn',
    'protocol': 'vless',
    'settings': {
      'vnext': [
        {
          'address': profile.host,
          'port': profile.port,
          'users': [
            {
              'id': uri.userInfo,
              'encryption': 'none',
              if (flow.isNotEmpty) 'flow': flow,
            },
          ],
        },
      ],
    },
    'streamSettings': stream,
  };
  final active = split != null && split.enabled;
  final include = split?.mode == SplitMode.include;
  final addresses = split?.addresses ?? const <String>[];
  final domains = split?.domains ?? const <String>[];
  final plan = RoutePlan.fromRules(split);
  // Full-capture split routes conventional DNS/DoT through VPN even for
  // DIRECT websites. The final guard also checks the actual direct exit.
  // Pure selective IP retains normal system DNS (outside TUN).
  final direct = <String, dynamic>{
    'tag': 'direct',
    'protocol': 'freedom',
    if (!plan.selective)
      'settings': {
        'finalRules': [
          {'action': 'block', 'network': 'tcp,udp', 'port': '53,853'},
        ],
      },
  };
  return {
    'log': {'loglevel': 'warning'},
    'inbounds': [
      {
        'port': 0,
        'tag': 'moonroad-tun',
        'protocol': 'tun',
        if (active && domains.isNotEmpty)
          'sniffing': {
            'enabled': true,
            'destOverride': ['http', 'tls', 'quic'],
            'routeOnly': true,
          },
        'settings': {
          'name': 'MoonRoad-TUN',
          'mtu': 1500,
          'gateway': ['10.254.253.1/30', 'fd42:6e6f:7661::1/64'],
          // Selective IP mode intentionally leaves unselected traffic and
          // normal system DNS outside TUN. Full/domain/exclude retain protection.
          if (!plan.selective) 'dns': ['1.1.1.1', '9.9.9.9'],
          'autoSystemRoutingTable': plan.prefixes,
          'autoOutboundsInterface': 'auto',
          if (!plan.selective)
            'autoSystemWfpBlockLeak': ['dns', 'misconfigtun'],
        },
      },
    ],
    'outbounds': !active
        ? [vpn]
        : plan.selective
        ? [direct, vpn]
        : [vpn, direct],
    if (active)
      'routing': {
        'domainStrategy': 'AsIs',
        'rules': [
          if (!plan.selective)
            {
              'type': 'field',
              'inboundTag': ['moonroad-tun'],
              'network': 'tcp,udp',
              'port': '53,853',
              'outboundTag': 'vpn',
            },
          if (domains.isNotEmpty)
            {
              'type': 'field',
              'inboundTag': ['moonroad-tun'],
              'domain': domains.map((name) => 'domain:$name').toList(),
              'outboundTag': include ? 'vpn' : 'direct',
            },
          if (addresses.isNotEmpty)
            {
              'type': 'field',
              'inboundTag': ['moonroad-tun'],
              'ip': addresses,
              'outboundTag': include ? 'vpn' : 'direct',
            },
          {
            'type': 'field',
            'inboundTag': ['moonroad-tun'],
            'network': 'tcp,udp',
            'outboundTag': include ? 'direct' : 'vpn',
          },
        ],
      },
  };
}
