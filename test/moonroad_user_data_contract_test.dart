import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/storage/settings_store.dart';
import 'package:moonroad/storage/user_data_cleanup.dart';

void main() {
  late Directory root;
  String join(String parent, String name) =>
      '$parent${Platform.pathSeparator}$name';
  Directory oldData() => Directory(join(join(root.path, 'NovaLink'), 'NovaLink'));
  Directory newData() => moonRoadUserDataDirectory(root);
  File put(Directory dir, String name, String content) {
    dir.createSync(recursive: true);
    return File(join(dir.path, name))..writeAsStringSync(content);
  }
  setUp(() => root = Directory.systemTemp.createTempSync('moonroad-data-'));
  tearDown(() => root.deleteSync(recursive: true));

  test('new settings never read or write NovaLink settings', () async {
    final old = put(oldData(), 'settings.json', 'legacy sentinel');
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getString('novalink.language'), 'ru');
    await store.setString('novalink.language', 'en');
    final saved = File(join(newData().path, 'settings.json'));
    expect(jsonDecode(saved.readAsStringSync())['settings']['novalink.language'], 'en');
    expect(SettingsStore.openWindowsAt(root).getString('novalink.language'), 'en');
    expect(old.readAsStringSync(), 'legacy sentinel');
  });

  test('migrated settings are read from MoonRoad', () {
    put(newData(), 'settings.json', jsonEncode({
      'schemaVersion': 1,
      'settings': {
        'novalink.language': 'en',
        'novalink.lightTheme': true,
        'novalink.autoConnect': false,
        'novalink.startHidden': false,
        'novalink.skipTrayWarning': false,
        'novalink.autoCheckUpdates': true,
      },
    }));
    final store = SettingsStore.openWindowsAt(root);
    expect(store.getString('novalink.language'), 'en');
    expect(store.getBool('novalink.lightTheme'), true);
    expect(oldData().existsSync(), false);
  });

  test('purge removes only live MoonRoad data, including nested files', () {
    final old = put(oldData(), 'settings.json', 'legacy');
    final backup = put(Directory(join(newData().parent.path, 'MoonRoad_PreMigrationBackup_fixture')), 'flutter_secure_storage.dat', 'backup');
    put(newData(), 'flutter_secure_storage.dat', 'live');
    put(Directory(join(newData().path, 'backups')), 'settings.json', 'live backup');
    removeMoonRoadUserDataAt(root);
    expect(newData().existsSync(), false);
    expect(old.readAsStringSync(), 'legacy');
    expect(backup.readAsStringSync(), 'backup');
    removeMoonRoadUserDataAt(root);
  });

  test('purge removes empty product parent and is idempotent', () {
    put(newData(), 'settings.json', 'fixture');
    removeMoonRoadUserDataAt(root);
    expect(newData().parent.existsSync(), false);
    removeMoonRoadUserDataAt(root);
  });

  test('purge refuses a file in place of the data directory', () {
    final file = put(newData().parent, 'MoonRoad', 'not a directory');
    expect(() => removeMoonRoadUserDataAt(root), throwsA(isA<FileSystemException>()));
    expect(file.readAsStringSync(), 'not a directory');
  });

  test('purge rejects a link before deleting any file', () {
    final outside = put(oldData(), 'settings.json', 'outside');
    final live = put(newData(), 'settings.json', 'live');
    Link(join(newData().path, 'external')).createSync(outside.path);
    expect(() => removeMoonRoadUserDataAt(root), throwsA(isA<FileSystemException>()));
    expect(outside.readAsStringSync(), 'outside');
    expect(live.readAsStringSync(), 'live');
  }, skip: Platform.isWindows ? 'Windows link creation may require privileges' : false);
}
