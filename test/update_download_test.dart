import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/services/update_download.dart';
import 'package:moonroad/services/update_service.dart';

Map<String, dynamic> metadata(List<int> bytes) => {
  'tag_name': 'v1.0.0', 'draft': false, 'prerelease': false,
  'body': '## Русский\nИсправления\n## English\nFixes\n## Downloads\nFile',
  'assets': [<String, dynamic>{
    'name': 'MoonRoad-Setup-1.0.0-x64.exe', 'state': 'uploaded',
    'size': bytes.length, 'digest': 'sha256:${sha256.convert(bytes)}',
    'browser_download_url': 'https://github.com/MaxiYuma/MoonRoad/releases/download/v1.0.0/MoonRoad-Setup-1.0.0-x64.exe',
  }],
};

void main() {
  final bytes = [1, 2, 3, 4];
  test('official stable exact asset and digest', () {
    final result = evaluateLatestRelease(metadata(bytes), '0.9.9');
    expect(result.status, UpdateStatus.available);
    expect(result.asset!.size, bytes.length);
    expect(result.asset!.sha256, sha256.convert(bytes).toString());
    expect(result.asset!.url.host, 'github.com');
    expect(localizedReleaseNotes(result.notes, 'ru'), 'Исправления');
    expect(localizedReleaseNotes(result.notes, 'en'), 'Fixes');
    expect(evaluateLatestRelease(metadata(bytes), '1.0.0').asset, isNull);
  });
  test('1.0.0 detects and accepts the 1.0.1 installer', () {
    final data = metadata(bytes);
    data['tag_name'] = 'v1.0.1';
    final asset = (data['assets'] as List).single as Map<String, dynamic>;
    asset['name'] = 'MoonRoad-Setup-1.0.1-x64.exe';
    asset['browser_download_url'] =
        'https://github.com/MaxiYuma/MoonRoad/releases/download/v1.0.1/MoonRoad-Setup-1.0.1-x64.exe';
    final result = evaluateLatestRelease(data, '1.0.0');
    expect(result.status, UpdateStatus.available);
    expect(result.asset!.name, 'MoonRoad-Setup-1.0.1-x64.exe');
    expect(result.asset!.sha256, sha256.convert(bytes).toString());
    expect(evaluateLatestRelease(data, '1.0.1').status, UpdateStatus.current);
  });
  test('new channel rejects legacy NovaLink installer', () {
    final data = metadata(bytes);
    final asset = (data['assets'] as List).single as Map<String, dynamic>;
    asset['name'] = 'NovaLink-Setup-1.0.0-x64.exe';
    asset['browser_download_url'] =
        'https://github.com/MaxiYuma/NovaLink/releases/download/v1.0.0/NovaLink-Setup-1.0.0-x64.exe';
    expect(evaluateLatestRelease(data, '0.9.10').asset, isNull);
  });
  test('missing, duplicate and malformed asset fail closed', () {
    final absent = metadata(bytes)..remove('assets');
    expect(evaluateLatestRelease(absent, '0.9.9').asset, isNull);
    final duplicate = metadata(bytes);
    (duplicate['assets'] as List).add((duplicate['assets'] as List).first);
    expect(evaluateLatestRelease(duplicate, '0.9.9').asset, isNull);
    for (final change in <Map<String, dynamic>>[
      {'size': 0}, {'size': UpdateAsset.maxBytes + 1}, {'size': '4'},
      {'digest': null}, {'digest': 'sha1:abc'}, {'digest': 'sha256:abc'},
      {'digest': 'sha256:${sha256.convert(bytes)}\n'},
      {'digest': 'sha256:${List.filled(64, 'z').join()}'},
      {'state': 'new'}, {'name': 'other.exe'},
      {'browser_download_url': 'https://example.com/MoonRoad-Setup-1.0.0-x64.exe'},
      {'browser_download_url': 'https://github.com/MaxiYuma/MoonRoad/releases/download/v1.0.0/MoonRoad-Setup-1.0.0-x64.exe?extra=1'},
      {'browser_download_url': 'https://github.com/Other/MoonRoad/releases/download/v1.0.0/MoonRoad-Setup-1.0.0-x64.exe'},
    ]) {
      final data = metadata(bytes);
      ((data['assets'] as List).first as Map<String, dynamic>).addAll(change);
      expect(evaluateLatestRelease(data, '0.9.9').asset, isNull, reason: '$change');
    }
  });
  test('redirect allowlist rejects other hosts, http, userinfo and ports', () {
    for (final url in ['https://release-assets.githubusercontent.com/file?x=1',
      'https://objects.githubusercontent.com/file']) {
      expect(allowedAssetRedirect(Uri.parse(url)), isTrue);
    }
    for (final url in ['http://release-assets.githubusercontent.com/file',
      'https://release-assets.githubusercontent.com.evil.test/file',
      'https://user@release-assets.githubusercontent.com/file',
      'https://release-assets.githubusercontent.com:444/file',
      'https://release-assets.githubusercontent.com/file#fragment',
      'https://evil.test/file']) {
      expect(allowedAssetRedirect(Uri.parse(url)), isFalse, reason: url);
    }
  });
  test('integrity rejects tampered and truncated files', () async {
    final directory = await Directory.systemTemp.createTemp('nl-update-test-');
    try {
      final asset = evaluateLatestRelease(metadata(bytes), '0.9.9').asset!;
      final file = File('${directory.path}${Platform.pathSeparator}${asset.name}');
      final downloaded = DownloadedUpdate(file, asset);
      await file.writeAsBytes(bytes);
      expect(await downloaded.verify(), isTrue);
      await file.writeAsBytes([1, 2, 3, 5]);
      expect(await downloaded.verify(), isFalse);
      await file.writeAsBytes([1, 2]);
      expect(await downloaded.verify(), isFalse);
    } finally {
      await directory.delete(recursive: true);
    }
  });
  test('cancellation before request never starts a download', () async {
    final asset = evaluateLatestRelease(metadata(bytes), '0.9.9').asset!;
    final download = UpdateDownload()..cancel();
    await expectLater(download.run(asset, (_, _) => fail('Unexpected progress')),
      throwsA(isA<UpdateCancelled>()));
  });
}
