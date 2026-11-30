import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/profile.dart';
import '../services/subscription_service.dart' show validateSubscriptionUrl, maxProfiles;

class ProfileSnapshot {
  final List<MoonRoadProfile> profiles;
  final String? selectedLink;
  ProfileSnapshot(List<MoonRoadProfile> profiles, String? selectedLink)
    : profiles = List.unmodifiable(profiles),
      selectedLink = profiles.any((p) => p.link == selectedLink)
          ? selectedLink
          : (profiles.isEmpty ? null : profiles.first.link);

  MoonRoadProfile? get selected {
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
    return decodeProfileSnapshot(raw);
  }

  Future<void> save(ProfileSnapshot snapshot) async {
    // The single record keeps profile selection and list together.
    await storage.write(
      key: _key,
      value: encodeProfileSnapshot(snapshot),
    );
  }
}

// Schema 1 is read without rewriting it. The storage key is retained for
// the planned NovaLink -> MoonRoad migration and existing uninstall contract.
ProfileSnapshot decodeProfileSnapshot(String raw) {
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  final schema = decoded['schema'];
  final profiles = <MoonRoadProfile>[];
  if (schema == 1) {
    profiles.addAll((decoded['profiles'] as List).cast<String>().map(MoonRoadProfile.parse));
  } else if (schema == 2) {
    for (final item in decoded['profiles'] as List) {
      final entry = item as Map<String, dynamic>;
      var profile = MoonRoadProfile.parse(entry['link'] as String);
      final source = entry['subscriptionUrl'];
      final updated = entry['lastUpdatedAt'];
      if (source != null || updated != null) {
        if (source is! String || updated is! String) {
          throw const FormatException('Invalid subscription metadata');
        }
        profile = profile.fromSubscription(validateSubscriptionUrl(source), DateTime.parse(updated));
      }
      profiles.add(profile);
    }
  } else {
    throw const FormatException('Unsupported schema');
  }
  if (profiles.length > maxProfiles ||
      profiles.map((p) => p.link).toSet().length != profiles.length) {
    throw const FormatException('Invalid profile list');
  }
  return ProfileSnapshot(profiles, decoded['selected'] as String?);
}

String encodeProfileSnapshot(ProfileSnapshot snapshot) {
  // Retain the old record format while no subscription metadata exists.
  if (snapshot.profiles.every((p) => p.subscriptionUrl == null && p.lastUpdatedAt == null)) {
    return jsonEncode({
      'schema': 1,
      'profiles': snapshot.profiles.map((p) => p.link).toList(),
      'selected': snapshot.selectedLink,
    });
  }
  return jsonEncode({
    'schema': 2,
    'profiles': snapshot.profiles.map((p) => {
      'link': p.link,
      if (p.subscriptionUrl != null) 'subscriptionUrl': p.subscriptionUrl,
      if (p.lastUpdatedAt != null) 'lastUpdatedAt': p.lastUpdatedAt!.toUtc().toIso8601String(),
    }).toList(),
    'selected': snapshot.selectedLink,
  });
}
