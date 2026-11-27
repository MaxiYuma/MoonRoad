import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novalink/services/license_groups.dart';

void main() {
  test('license block titles come from notices, not guessed types', () {
    expect(
      const LicenseGroup([
        'flutter',
      ], 'Copyright 2013 The Flutter Authors\n\nTerms').displayTitle,
      'Copyright 2013 The Flutter Authors',
    );
    expect(
      const LicenseGroup(['a'], 'MIT License\n\nTerms').displayTitle,
      'MIT License',
    );
    expect(
      const LicenseGroup(['b'], 'Apache License\nVersion 2.0').displayTitle,
      'Apache License',
    );
    expect(const LicenseGroup(['c'], 'Unknown terms').displayTitle, 'c');
    expect(const LicenseGroup([], 'Unknown terms').displayTitle, isNull);
  });
  test(
    'only identical full texts merge and attribution is preserved',
    () async {
      final groups = await groupLicenseEntries(
        Stream<LicenseEntry>.fromIterable([
          LicenseEntryWithLineBreaks(['b'], 'Copyright A\n\nMIT terms'),
          LicenseEntryWithLineBreaks(['a', 'b'], 'Copyright A\n\nMIT terms'),
          LicenseEntryWithLineBreaks(['c'], 'Copyright C\n\nMIT terms'),
        ]),
      );
      expect(groups, hasLength(2));
      expect(groups.first.components, ['a', 'b']);
      expect(groups.first.text, contains('Copyright A'));
      expect(groups.last.text, contains('Copyright C'));
    },
  );

  test('local core notices read only recognized files', () async {
    final dir = await Directory.systemTemp.createTemp('nova-notices-');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/LICENSE').writeAsString('Complete Xray notice');
    await File('${dir.path}/wintun-license.txt').writeAsString('Driver notice');
    await File('${dir.path}/config.json').writeAsString('not a notice');
    final groups = await readCoreNotices(dir);
    expect(groups, hasLength(2));
    expect(groups.first.text, 'Complete Xray notice');
    expect(groups.last.text, 'Driver notice');
  });
}
