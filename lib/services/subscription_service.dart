import 'dart:convert';
import 'dart:io';

import '../models/profile.dart';

const maxSubscriptionBytes = 512 * 1024;
const maxProfiles = 100;

class ImportResult {
  final List<NovaProfile> profiles;
  final int skipped;
  const ImportResult(this.profiles, this.skipped);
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
  final profiles = <NovaProfile>[];
  final seen = <String>{};
  var skipped = 0;
  for (final line in const LineSplitter().convert(text)) {
    final value = line.trim();
    if (value.isEmpty) continue;
    try {
      final profile = NovaProfile.parse(value);
      if (seen.add(profile.link)) {
        if (profiles.length >= maxProfiles) {
          skipped++;
          continue;
        }
        profiles.add(profile);
      } else {
        skipped++;
      }
    } on FormatException {
      skipped++;
    }
  }
  if (profiles.isEmpty) {
    throw const FormatException(
      'В подписке нет поддерживаемых VLESS-профилей.',
    );
  }
  return ImportResult(List.unmodifiable(profiles), skipped);
}

class SubscriptionService {
  Future<ImportResult> fetch(String input) async {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'Нужна HTTPS-ссылка подписки без логина в адресе.',
      );
    }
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
    request.headers.set(HttpHeaders.userAgentHeader, 'NovaLink/0.9');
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
