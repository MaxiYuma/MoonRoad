import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/split_rules.dart';

class SplitStore {
  static const _key = 'novalink.split.v1';
  final FlutterSecureStorage storage;
  SplitStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  Future<SplitRules> load() async {
    final value = await storage.read(key: _key);
    return value == null
        ? SplitRules()
        : SplitRules.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }

  Future<void> save(SplitRules rules) =>
      storage.write(key: _key, value: jsonEncode(rules.toJson()));
}
