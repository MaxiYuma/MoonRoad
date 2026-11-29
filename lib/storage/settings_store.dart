import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Only non-secret UI preferences. ProfileStore and SplitStore stay encrypted.
class SettingsStore {
  static const _keys = <String, Object>{
    'novalink.language': 'ru',
    'novalink.lightTheme': false,
    'novalink.autoConnect': false,
    'novalink.startHidden': false,
    'novalink.skipTrayWarning': false,
    'novalink.autoCheckUpdates': true,
  };
  static Future<SettingsStore>? _instance;
  final File? _file;
  final SharedPreferences? _legacyPlatform;
  Map<String, Object> _values;

  SettingsStore._(this._file, this._legacyPlatform, this._values);

  static Future<SettingsStore> getInstance() => _instance ??= _open();

  static Future<SettingsStore> _open() async {
    if (!Platform.isWindows) {
      final prefs = await SharedPreferences.getInstance();
      return SettingsStore._(null, prefs, Map<String, Object>.of(_keys));
    }
    final roaming = Platform.environment['APPDATA'];
    if (roaming == null || roaming.isEmpty) {
      throw StateError('APPDATA unavailable');
    }
    return openWindowsAt(Directory(roaming));
  }

  /// Injectable root for unit tests; never reads or writes the real test user's data.
  static SettingsStore openWindowsAt(Directory roaming) {
    final sep = Platform.pathSeparator;
    final dir = Directory('${roaming.path}${sep}NovaLink${sep}NovaLink');
    final file = File('${dir.path}${sep}settings.json');
    if (file.existsSync()) {
      final decoded = _readObject(file);
      if (decoded['schemaVersion'] != 1 ||
          decoded['settings'] is! Map<String, dynamic>) {
        throw const FormatException('Unsupported settings schema');
      }
      final values = _validated(
        decoded['settings'] as Map<String, dynamic>,
        legacy: false,
      );
      return SettingsStore._(file, null, values);
    }
    if (File('${file.path}.previous').existsSync()) {
      throw StateError('Settings missing; previous copy preserved');
    }
    final current = File('${dir.path}${sep}shared_preferences.json');
    final old = File(
      '${roaming.path}${sep}top.novalink${sep}novalink${sep}shared_preferences.json',
    );
    final source = current.existsSync()
        ? current
        : old.existsSync()
        ? old
        : null;
    final values = source == null
        ? Map<String, Object>.of(_keys)
        : _validated(_readObject(source), legacy: true);
    // The old branding directory may contain stale launch instructions.
    // Do not activate a VPN or hide the app based on those instructions.
    if (source != null && source.path == old.path) {
      values['novalink.autoConnect'] = false;
      values['novalink.startHidden'] = false;
    }
    dir.createSync(recursive: true);
    if (source != null) {
      final backups = Directory('${dir.path}${sep}backups');
      backups.createSync(recursive: true);
      final stamp = DateTime.now().microsecondsSinceEpoch;
      source.copySync('${backups.path}${sep}preferences-$stamp.json');
    }
    final store = SettingsStore._(file, null, values);
    store._write(values);
    return store;
  }

  static Map<String, dynamic> _readObject(File file) {
    if (file.lengthSync() > 1024 * 1024) {
      throw const FormatException('Settings file too large');
    }
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid settings file');
    }
    return decoded;
  }

  static Map<String, Object> _validated(
    Map<String, dynamic> raw, {
    required bool legacy,
  }) {
    final result = Map<String, Object>.of(_keys);
    for (final entry in _keys.entries) {
      if (legacy && const {'novalink.skipTrayWarning', 'novalink.autoCheckUpdates'}.contains(entry.key)) continue;
      final key = legacy ? 'flutter.${entry.key}' : entry.key;
      if (!raw.containsKey(key)) {
        // Preview 7.6.1 and earlier schema-1 files lack this optional field.
        if (!legacy && !const {'novalink.skipTrayWarning', 'novalink.autoCheckUpdates'}.contains(entry.key)) {
          throw const FormatException('Missing settings field');
        }
        continue;
      }
      final value = raw[key];
      if (entry.value is bool && value is bool) {
        result[entry.key] = value;
      } else if (entry.value is String && (value == 'ru' || value == 'en')) {
        result[entry.key] = value as String;
      } else {
        throw const FormatException('Invalid preference type');
      }
    }
    return result;
  }

  bool? getBool(String key) => _legacyPlatform != null
      ? _legacyPlatform.getBool(key)
      : _values[key] as bool?;
  String? getString(String key) => _legacyPlatform != null
      ? _legacyPlatform.getString(key)
      : _values[key] as String?;
  Future<bool> setBool(String key, bool value) => _set(key, value);
  Future<bool> setString(String key, String value) => _set(key, value);

  Future<bool> _set(String key, Object value) async {
    final candidate = _validated({..._values, key: value}, legacy: false);
    if (!_keys.containsKey(key)) {
      throw ArgumentError('Unknown preference');
    }
    final legacy = _legacyPlatform;
    if (legacy != null) {
      return value is bool
          ? legacy.setBool(key, value)
          : legacy.setString(key, value as String);
    }
    // Synchronous, small write: concurrent UI events cannot interleave on this isolate.
    _write(candidate);
    _values = candidate;
    return true;
  }

  void _write(Map<String, Object> values) {
    final file = _file!;
    final temp = File('${file.path}.tmp');
    // Keep the previous committed version separately for manual recovery.
    if (file.existsSync()) {
      file.copySync('${file.path}.previous');
    }
    temp.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'schemaVersion': 1, 'settings': values})}\n',
      flush: true,
    );
    // Verify the full temporary record before replacing the live one.
    final check = _readObject(temp);
    if (check['schemaVersion'] != 1 ||
        check['settings'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid temporary settings');
    }
    _validated(check['settings'] as Map<String, dynamic>, legacy: false);
    temp.renameSync(file.path);
  }
}
