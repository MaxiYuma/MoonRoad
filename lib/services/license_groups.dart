import 'dart:io';

import 'package:flutter/foundation.dart' show LicenseEntry;

/// Group only identical complete registered texts. Never combine by license name.
class LicenseGroup {
  const LicenseGroup(this.components, this.text);
  final List<String> components;
  final String text;

  /// A heading taken from the actual notice, never a guessed license type.
  /// The complete text and all component names remain available on expansion.
  String? get displayTitle {
    final heading = RegExp(
      r'^(?:copyright\b|mit license\b|bsd(?:[- ]\d[- ]clause)? license\b|apache license\b|mozilla public license\b|gnu (?:lesser |affero )?general public license\b|isc license\b|zlib license\b|boost software license\b|unlicense\b|sil open font license\b)',
      caseSensitive: false,
    );
    for (final line in text.split('\n').take(12)) {
      final candidate = line.trim();
      if (candidate.length <= 160 && heading.hasMatch(candidate)) {
        return candidate;
      }
    }
    for (final component in components) {
      if (heading.hasMatch(component.trim())) return component.trim();
    }
    return components.isEmpty ? null : components.first;
  }
}

Future<List<LicenseGroup>> groupLicenseEntries(
  Stream<LicenseEntry> entries,
) async {
  final groups = <String, Set<String>>{};
  await for (final entry in entries) {
    final text = entry.paragraphs.map((p) => p.text).join('\n\n');
    (groups[text] ??= <String>{}).addAll(entry.packages);
  }
  return [
    for (final item in groups.entries)
      LicenseGroup(List.unmodifiable(item.value.toList()..sort()), item.key),
  ];
}

/// Read only notice files included next to the shipped network core. No network
/// requests, no scanning user data, no changes to third-party license content.
Future<List<LicenseGroup>> readCoreNotices(Directory core) async {
  if (!await core.exists()) return [];
  final names = RegExp(
    r'^(?:(?:license|licence|notice|copying|third[-_ ]?party[-_ ]?(?:licenses|notices))|(?:wintun|xray)[-_. ](?:license|licence|notice))(?:[-_ ][a-z0-9_-]+)?(?:\.(?:txt|md))?$',
    caseSensitive: false,
  );
  final files = <File>[];
  await for (final entity in core.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.last;
    if (names.hasMatch(name)) files.add(entity);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  final result = <LicenseGroup>[];
  for (final file in files) {
    // Fail visibly rather than presenting a silently truncated notice.
    if (await file.length() > 8 * 1024 * 1024) {
      throw const FormatException('Bundled notice exceeds size limit.');
    }
    final text = await file.readAsString();
    if (text.trim().isEmpty) continue;
    result.add(LicenseGroup(['core/${file.uri.pathSegments.last}'], text));
  }
  return result;
}
