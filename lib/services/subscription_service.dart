import 'dart:convert';
import 'dart:io';

import '../models/profile.dart';
import '../core/xray_config.dart';

const maxSubscriptionBytes = 512 * 1024;
const maxProfiles = 100;

class ImportResult {
  final List<MoonRoadProfile> profiles;
  final int skipped;
  // An incomplete VLESS response is unsafe for replacing an existing group.
  final bool incomplete;
  const ImportResult(this.profiles, this.skipped, {this.incomplete = false});
}

ImportResult parseSubscription(String body) {
  if (body.length > maxSubscriptionBytes) {
    throw const FormatException('Подписка слишком большая.');
  }
  var text = body.trim();
  if (text.startsWith('\uFEFF')) text = text.substring(1).trim();
  if (!text.contains('://')) {
    try {
      text = utf8.decode(
        base64.decode(base64.normalize(text.replaceAll(RegExp(r'\s'), ''))),
      );
    } catch (_) {
      throw const FormatException('Неизвестный формат подписки.');
    }
  }
  final profiles = <MoonRoadProfile>[];
  final seen = <String>{};
  var skipped = 0;
  var incomplete = false;
  for (final line in const LineSplitter().convert(text)) {
    final value = line.trim();
    if (value.isEmpty) continue;
    try {
      final profile = MoonRoadProfile.parse(value);
      buildXrayConfig(profile);
      if (seen.add(profile.link)) {
        if (profiles.length >= maxProfiles) {
          skipped++;
          incomplete = true;
          continue;
        }
        profiles.add(profile);
      } else {
        skipped++;
      }
    } on FormatException {
      skipped++;
      // A recognized, unsupported protocol is not a damaged VLESS entry.
      if (!RegExp(r'^(vmess|trojan|ss|ssr|hysteria|hysteria2|hy2|tuic|wireguard)://',
          caseSensitive: false).hasMatch(value)) {
        incomplete = true;
      }
    }
  }
  if (profiles.isEmpty) {
    throw const FormatException(
      'В подписке нет поддерживаемых VLESS-профилей.',
    );
  }
  return ImportResult(List.unmodifiable(profiles), skipped, incomplete: incomplete);
}

/// Keep the same URL validation for persistence and network requests.
String validateSubscriptionUrl(String input) {
  final value = input.trim();
  final uri = Uri.tryParse(value);
  if (value.length > 8192 || RegExp(r'[\x00-\x20\x7f]').hasMatch(value) || uri == null || uri.scheme != 'https' ||
      uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasFragment) {
    throw const FormatException(
      'Нужна HTTPS-ссылка подписки без логина в адресе.',
    );
  }
  return value;
}

class SubscriptionService {
  Future<ImportResult> fetch(String input) async {
    final uri = Uri.parse(validateSubscriptionUrl(input));
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    // Keep normal certificate verification. Never log subscription URLs.
    try {
      return await _download(client, uri).timeout(const Duration(seconds: 25));
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Не удалось загрузить подписку. Проверьте сеть и ссылку.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<ImportResult> _download(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.acceptHeader,
      'text/plain, application/octet-stream',
    );
    request.headers.set(HttpHeaders.userAgentHeader, 'MoonRoad/0.9');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw FormatException(
        'Сервер подписки ответил HTTP ${response.statusCode}. Перенаправления не поддерживаются.',
      );
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxSubscriptionBytes) {
        throw const FormatException(
          'Подписка слишком большая (максимум 512 КиБ).',
        );
      }
      bytes.addAll(chunk);
    }
    return parseSubscription(utf8.decode(bytes));
  }
}
