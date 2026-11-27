import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const maxSplitRules = 10000;
const maxSplitBytes = 1024 * 1024;

enum SplitMode { include, exclude }

class SplitRules {
  final bool enabled;
  final SplitMode mode;
  final List<String> addresses;
  final List<String> domains;
  int get ruleCount => addresses.length + domains.length;
  int get ipv6Count => addresses.where((a) => a.contains(':')).length;
  int get ipv4Count => addresses.length - ipv6Count;
  bool get emptyInclude =>
      enabled && mode == SplitMode.include && ruleCount == 0;
  SplitRules({
    this.enabled = false,
    this.mode = SplitMode.include,
    Iterable<String> addresses = const [],
    Iterable<String> domains = const [],
  }) : addresses = List.unmodifiable(parseAddresses(addresses.join('\n'))),
       domains = List.unmodifiable(parseDomains(domains.join('\n')));

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'enabled': enabled,
    'mode': mode.name,
    'addresses': addresses,
    'domains': domains,
  };
  factory SplitRules.fromJson(Map<String, dynamic> data) {
    if (data['schema'] != 1 ||
        data['enabled'] is! bool ||
        !['include', 'exclude'].contains(data['mode']) ||
        data['addresses'] is! List ||
        (data.containsKey('domains') && data['domains'] is! List)) {
      throw const FormatException('Некорректные сохранённые правила.');
    }
    return SplitRules(
      enabled: data['enabled'] as bool,
      mode: data['mode'] == 'include' ? SplitMode.include : SplitMode.exclude,
      addresses: (data['addresses'] as List).cast<String>(),
      domains: data.containsKey('domains')
          ? (data['domains'] as List).cast<String>()
          : const [],
    );
  }
}

/// Strict literal IP/CIDR input. No domains, scripts or arbitrary Xray rules.
List<String> parseAddresses(String source) {
  if (utf8.encode(source).length > maxSplitBytes) {
    throw const FormatException('Список превышает 1 МБ.');
  }
  var text = source.trim();
  if (text.startsWith('\ufeff')) text = text.substring(1).trim();
  if (text.startsWith('[') || text.startsWith('{')) {
    text = _decodeJsonAddresses(text).join('\n');
  }
  final result = <String>{};
  var lineNumber = 0;
  for (final line in const LineSplitter().convert(text)) {
    lineNumber++;
    final cleaned = line.split('#').first.trim();
    if (cleaned.isEmpty || cleaned.startsWith('//')) continue;
    for (final token in cleaned.split(RegExp(r'[\s,;]+'))) {
      if (token.isEmpty) continue;
      final parts = token.split('/');
      final address = InternetAddress.tryParse(parts.first);
      final v4 = address?.type == InternetAddressType.IPv4;
      final validSyntax = RegExp(r'^[0-9a-fA-F:.]+$').hasMatch(parts.first);
      final prefix = parts.length == 2
          ? int.tryParse(parts[1])
          : (v4 ? 32 : 128);
      if (parts.length > 2 ||
          !validSyntax ||
          address == null ||
          prefix == null ||
          prefix < 0 ||
          prefix > (v4 ? 32 : 128) ||
          (parts.length == 2 && !RegExp(r'^\d{1,3}$').hasMatch(parts[1]))) {
        throw FormatException('Неверный IP/CIDR в строке $lineNumber.');
      }
      // Normalize network bits and deduplicate equivalent prefixes.
      final bytes = address.rawAddress.toList();
      for (var i = 0; i < bytes.length; i++) {
        final keep = (prefix - i * 8).clamp(0, 8).toInt();
        bytes[i] &= (0xff << (8 - keep)) & 0xff;
      }
      final normalized = InternetAddress.fromRawAddress(
        Uint8List.fromList(bytes),
        type: address.type,
      ).address;
      result.add('$normalized/$prefix');
      if (result.length > maxSplitRules) {
        throw const FormatException('Максимум 10 000 уникальных подсетей.');
      }
    }
  }
  return result.toList(growable: false);
}

/// Supported JSON layouts: flat string array, IPList portal-to-array map,
/// and Amnezia-style array of objects containing an explicit `ip` field.
/// No recursive extraction from arbitrary configuration objects.
List<String> _decodeJsonAddresses(String text) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const FormatException('Некорректный JSON-файл.');
  }
  final values = <String>[];
  void addAddress(Object? value) {
    if (value is! String ||
        !RegExp(r'^[0-9a-fA-F:.]+(?:/[0-9]{1,3})?$').hasMatch(value.trim())) {
      throw const FormatException(
        'JSON содержит неверный IP/CIDR. Выберите IP-зоны, а не домены.',
      );
    }
    values.add(value.trim());
  }

  if (decoded is List) {
    if (decoded.every((v) => v is String)) {
      for (final value in decoded) {
        addAddress(value);
      }
    } else if (decoded.every((v) => v is Map && v.containsKey('ip'))) {
      for (final value in decoded) {
        addAddress((value as Map)['ip']);
      }
    } else {
      throw const FormatException('Неподдерживаемая структура массива JSON.');
    }
  } else if (decoded is Map<String, dynamic>) {
    for (final entry in decoded.entries) {
      final group = entry.value;
      if (group is! List) {
        throw const FormatException(
          'В JSON IPList ожидается список адресов для каждого сервиса.',
        );
      }
      for (final value in group) {
        addAddress(value);
      }
    }
  } else {
    throw const FormatException('Неподдерживаемая структура JSON.');
  }
  return values;
}

/// Domain suffixes only, not URLs, regular expressions, or Xray directives.
List<String> parseDomains(String source) {
  if (utf8.encode(source).length > maxSplitBytes) {
    throw const FormatException('Список доменов превышает 1 МБ.');
  }
  final result = <String>{};
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  var lineNumber = 0;
  for (final line in const LineSplitter().convert(
    source.replaceFirst(RegExp(r'^\uFEFF'), ''),
  )) {
    lineNumber++;
    final text = line.split('#').first.trim();
    if (text.isEmpty || text.startsWith('//')) continue;
    for (final raw in text.split(RegExp(r'[\s,;]+'))) {
      if (raw.isEmpty) continue;
      var name = raw.toLowerCase();
      if (name.startsWith('*.')) name = name.substring(2);
      if (name.endsWith('.')) name = name.substring(0, name.length - 1);
      final labels = name.split('.');
      if (name.length > 253 ||
          labels.length < 2 ||
          labels.any((part) => !label.hasMatch(part)) ||
          !RegExp(r'[a-z]').hasMatch(labels.last) ||
          InternetAddress.tryParse(name) != null) {
        throw FormatException(
          'Неверный домен в строке $lineNumber. Введите имя без https:// и пути.',
        );
      }
      result.add(name);
      if (result.length > maxSplitRules) {
        throw const FormatException('Максимум 10 000 уникальных доменов.');
      }
    }
  }
  return result.toList(growable: false);
}
