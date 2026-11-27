import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/profile.dart';

class ProfileSnapshot {
  final List<NovaProfile> profiles;
  final String? selectedLink;
  ProfileSnapshot(List<NovaProfile> profiles, String? selectedLink)
    : profiles = List.unmodifiable(profiles),
      selectedLink = profiles.any((p) => p.link == selectedLink)
          ? selectedLink
          : (profiles.isEmpty ? null : profiles.first.link);

  NovaProfile? get selected {
    for (final profile in profiles) {
      if (profile.link == selectedLink) return profile;
    }
    return null;
  }
}

class ProfileStore {
  static const _key = 'novalink.profiles.v1';
  final FlutterSecureStorage storage;
  ProfileStore({FlutterSecureStorage? storage})
    : storage = storage ?? const FlutterSecureStorage();

  Future<ProfileSnapshot> load() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return ProfileSnapshot([], null);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    if (decoded['schema'] != 1) {
      throw const FormatException('Unsupported schema');
    }
    final links = (decoded['profiles'] as List).cast<String>();
    final profiles = links.map(NovaProfile.parse).toList();
    return ProfileSnapshot(profiles, decoded['selected'] as String?);
  }

  Future<void> save(ProfileSnapshot snapshot) async {
    // The single record keeps profile selection and list together.
    await storage.write(
      key: _key,
      value: jsonEncode({
        'schema': 1,
        'profiles': snapshot.profiles.map((p) => p.link).toList(),
        'selected': snapshot.selectedLink,
      }),
    );
  }
}
