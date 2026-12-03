import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/storage/settings_store.dart';

void main() {
  late Directory root;
  late File current;
  late File old;
  late File settings;
  setUp(() {
    root = Directory.systemTemp.createTempSync('moonroad-settings-test-');
    current = File('${root.path}/MoonRoad/MoonRoad/shared_preferences.json');
    old = File('${root.path}/NovaLink/NovaLink/shared_preferences.json');
    settings = File('${root.path}/MoonRoad/MoonRoad/settings.json');
  });
  tearDown(() => root.deleteSync(recursive: true));

  void legacy(File file, Map<String, Object> values) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode(values));
  }

  test('update notice version is optional, persisted and validated', () async {
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getString('novalink.lastUpdateNotice'), '');
    expect(await store.setString('novalink.lastUpdateNotice', '1.0.1'), true);
    final reopened = SettingsStore.openWindowsAt(root);
    expect(reopened.getString('novalink.lastUpdateNotice'), '1.0.1');
    final before = settings.readAsStringSync();
    await expectLater(reopened.setString('novalink.lastUpdateNotice', 'invalid'),
        throwsA(isA<FormatException>()));
    expect(settings.readAsStringSync(), before);
    final raw = jsonDecode(before) as Map<String, dynamic>;
    (raw['settings'] as Map<String, dynamic>).remove('novalink.lastUpdateNotice');
    settings.writeAsStringSync(jsonEncode(raw));
    final old = SettingsStore.openWindowsAt(root);
    expect(old.getString('novalink.lastUpdateNotice'), '');
  });

  test('fresh defaults and persisted changes', () async {
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getBool('novalink.lightTheme'), false);
    expect(await store.setBool('novalink.lightTheme', true), true);
    expect(await store.setString('novalink.language', 'en'), true);
    final reopened = SettingsStore.openWindowsAt(root);
    expect(reopened.getBool('novalink.lightTheme'), true);
    expect(reopened.getString('novalink.language'), 'en');
    expect(File('${settings.path}.previous').existsSync(), true);
  });

  test(
    'schema-1 settings without tray warning field keep existing values',
    () async {
      settings.parent.createSync(recursive: true);
      settings.writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'settings': {
            'novalink.language': 'en',
            'novalink.lightTheme': true,
            'novalink.autoConnect': true,
            'novalink.startHidden': false,
          },
        }),
      );
      final before = settings.readAsStringSync();
      final store = SettingsStore.openWindowsAt(root);
      expect(store.getBool('novalink.skipTrayWarning'), false);
      expect(store.getBool('novalink.autoCheckUpdates'), true);
      expect(settings.readAsStringSync(), before);
      expect(await store.setBool('novalink.skipTrayWarning', true), true);
      final reopened = SettingsStore.openWindowsAt(root);
      expect(reopened.getBool('novalink.skipTrayWarning'), true);
      expect(reopened.getString('novalink.language'), 'en');
      expect(reopened.getBool('novalink.lightTheme'), true);
      expect(reopened.getBool('novalink.autoConnect'), true);
      expect(reopened.getBool('novalink.startHidden'), false);
      expect(await reopened.setBool('novalink.skipTrayWarning', false), true);
      expect(
        SettingsStore.openWindowsAt(root).getBool('novalink.skipTrayWarning'),
        false,
      );
    },
  );

  test('auto-update preference defaults on and persists off', () async {
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getBool('novalink.autoCheckUpdates'), true);
    expect(await store.setBool('novalink.autoCheckUpdates', false), true);
    expect(SettingsStore.openWindowsAt(root).getBool('novalink.autoCheckUpdates'), false);
  });

  test('invalid update preference fails closed', () {
    SettingsStore.openWindowsAt(root);
    final raw = jsonDecode(settings.readAsStringSync()) as Map<String, dynamic>;
    raw['settings']['novalink.autoCheckUpdates'] = 'false';
    settings.writeAsStringSync(jsonEncode(raw));
    expect(() => SettingsStore.openWindowsAt(root), throwsFormatException);
  });

  test('invalid tray warning field fails closed without rewriting', () {
    SettingsStore.openWindowsAt(root);
    final raw = jsonDecode(settings.readAsStringSync()) as Map<String, dynamic>;
    raw['settings']['novalink.skipTrayWarning'] = 'true';
    settings.writeAsStringSync(jsonEncode(raw));
    final before = settings.readAsStringSync();
    expect(() => SettingsStore.openWindowsAt(root), throwsFormatException);
    expect(settings.readAsStringSync(), before);
  });

  test('fresh and legacy settings never silently suppress tray warning', () {
    legacy(current, {'flutter.novalink.skipTrayWarning': true});
    expect(
      SettingsStore.openWindowsAt(root).getBool('novalink.skipTrayWarning'),
      false,
    );
  });

  test('MoonRoad preference source wins; both source files are unchanged', () {
    legacy(old, {
      'flutter.novalink.language': 'en',
      'flutter.novalink.autoConnect': true,
    });
    legacy(current, {
      'flutter.novalink.language': 'ru',
      'flutter.novalink.lightTheme': true,
    });
    final before = current.readAsStringSync();
    final beforeOld = old.readAsStringSync();
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getString('novalink.language'), 'ru');
    expect(store.getBool('novalink.lightTheme'), true);
    expect(store.getBool('novalink.autoConnect'), false);
    expect(current.readAsStringSync(), before);
    expect(old.readAsStringSync(), beforeOld);
    expect(Directory('${settings.parent.path}/backups').listSync().length, 1);
  });

  test('old NovaLink preferences are ignored, including startup flags', () {
    legacy(old, {
      'flutter.novalink.language': 'en',
      'flutter.novalink.lightTheme': true,
      'flutter.novalink.autoConnect': true,
      'flutter.novalink.startHidden': true,
    });
    final before = old.readAsStringSync();
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getString('novalink.language'), 'ru');
    expect(store.getBool('novalink.lightTheme'), false);
    expect(store.getBool('novalink.autoConnect'), false);
    expect(store.getBool('novalink.startHidden'), false);
    expect(old.readAsStringSync(), before);
    expect(Directory('${settings.parent.path}/backups').existsSync(), false);
  });

  test(
    'migration is one time; legacy updates do not override settings',
    () async {
      legacy(current, {'flutter.novalink.language': 'en'});
      final store = SettingsStore.openWindowsAt(root);
      await store.setString('novalink.language', 'ru');
      legacy(current, {'flutter.novalink.language': 'en'});
      expect(
        SettingsStore.openWindowsAt(root).getString('novalink.language'),
        'ru',
      );
      expect(Directory('${settings.parent.path}/backups').listSync().length, 1);
    },
  );

  test('invalid current file never falls back to old NovaLink data', () {
    legacy(old, {'flutter.novalink.language': 'en'});
    legacy(current, {'flutter.novalink.lightTheme': 'wrong'});
    expect(() => SettingsStore.openWindowsAt(root), throwsFormatException);
    expect(settings.existsSync(), false);
  });

  test('unsupported schema never overwritten', () {
    settings.parent.createSync(recursive: true);
    settings.writeAsStringSync('{"schemaVersion":99}');
    expect(() => SettingsStore.openWindowsAt(root), throwsFormatException);
    expect(settings.readAsStringSync(), '{"schemaVersion":99}');
  });

  test('missing live file with previous copy fails closed', () async {
    final store = SettingsStore.openWindowsAt(root);
    await store.setBool('novalink.lightTheme', true);
    settings.deleteSync();
    expect(() => SettingsStore.openWindowsAt(root), throwsStateError);
    expect(File('${settings.path}.previous').existsSync(), true);
  });

  test('unknown keys and invalid language do not overwrite settings', () async {
    final store = SettingsStore.openWindowsAt(root);
    final before = settings.readAsStringSync();
    await expectLater(
      store.setString('novalink.language', 'de'),
      throwsFormatException,
    );
    await expectLater(store.setBool('unknown', true), throwsArgumentError);
    expect(settings.readAsStringSync(), before);
  });
}
