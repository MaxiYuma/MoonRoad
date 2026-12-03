import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/services/update_service.dart';

Map<String, dynamic> release(
  String tag, {
  bool draft = false,
  bool prerelease = false,
}) => {'tag_name': tag, 'draft': draft, 'prerelease': prerelease};

void main() {
  test('automatic notification is monotonic across visible and tray surfaces', () {
    expect(shouldNotifyUpdate('1.0.1', [null, '']), isTrue);
    expect(shouldNotifyUpdate('1.0.1', ['1.0.1', '']), isFalse);
    expect(shouldNotifyUpdate('1.0.1', [null, '1.0.1']), isFalse);
    expect(shouldNotifyUpdate('1.0.1', ['1.0.2', '1.0.0']), isFalse);
    expect(shouldNotifyUpdate('1.0.10', ['1.0.9', '1.0.8']), isTrue);
    expect(shouldNotifyUpdate('1.0.1', ['invalid', null]), isTrue);
    expect(shouldNotifyUpdate('1.0.1-preview', []), isFalse);
  });
  test('compare stable versions numerically; refuse downgrade', () {
    for (final tag in ['v0.9.8', 'v0.9.10', 'v0.10.0', 'v1.0.0', '0.9.8']) {
      expect(
        evaluateLatestRelease(release(tag), '0.9.7').status,
        UpdateStatus.available,
      );
    }
    for (final tag in ['v0.9.7', 'v0.9.6', 'v0.8.99', 'v0.0.999']) {
      expect(
        evaluateLatestRelease(release(tag), '0.9.7').status,
        UpdateStatus.current,
      );
    }
    expect(
      evaluateLatestRelease(release('v0.9.10'), '0.9.7').version,
      '0.9.10',
    );
  });
  test('0.9.8 detects the stable 0.9.9 release', () {
    final update = evaluateLatestRelease(release('v0.9.9'), '0.9.8');
    expect(update.status, UpdateStatus.available);
    expect(update.version, '0.9.9');
    expect(
      evaluateLatestRelease(release('v0.9.9'), '0.9.9').status,
      UpdateStatus.current,
    );
  });
  test('stable 0.9.10 is newer than 0.9.9', () {
    final update = evaluateLatestRelease(release('v0.9.10'), '0.9.9');
    expect(update.status, UpdateStatus.available);
    expect(update.version, '0.9.10');
  });
  test('reject drafts, previews, invalid tags and malformed data', () {
    for (final data in [
      release('v1.0.0', draft: true),
      release('v1.0.0', prerelease: true),
      release('v1.0.0-preview.1'),
      release('v01.0.0'),
      release('v1.0.0+1'),
      release('v1.0.0\n'),
      {'tag_name': 'v1.0.0'},
      null,
      [],
    ]) {
      expect(evaluateLatestRelease(data, '0.9.7').status, UpdateStatus.failed);
    }
    expect(
      evaluateLatestRelease(release('v1.0.0'), 'bad').status,
      UpdateStatus.failed,
    );
  });
  test('official endpoint accepts owner/repo only', () {
    expect(
      latestReleaseUri(updateRepository).toString(),
      'https://api.github.com/repos/MaxiYuma/MoonRoad/releases/latest',
    );
    expect(
      latestReleaseUri('example/MoonRoad').toString(),
      'https://api.github.com/repos/example/MoonRoad/releases/latest',
    );
    for (final value in [
      '',
      'https://github.com/example/MoonRoad',
      'foo/../bar',
      'foo/..',
      'foo/bar?x=1',
      'foo/bar#x',
      'foo/bar\n',
    ]) {
      expect(latestReleaseUri(value), isNull);
    }
  });
  test('unconfigured checker makes no request', () async {
    expect(
      (await const UpdateService(repository: '').check('0.9.7')).status,
      UpdateStatus.notConfigured,
    );
  });
}
