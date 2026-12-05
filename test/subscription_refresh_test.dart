import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/l10n/strings.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/services/subscription_refresh.dart';
import 'package:moonroad/services/subscription_service.dart';
import 'package:moonroad/storage/profile_store.dart';

const source = 'https://example.com/sub?token=test';
const otherSource = 'https://example.org/sub';
final oldTime = DateTime.utc(2026, 11, 29);
final newTime = DateTime.utc(2026, 11, 30);
MoonRoadProfile profile(int id, {String name = 'Test'}) => MoonRoadProfile.parse(
    'vless://00000000-0000-4000-8000-${id.toString().padLeft(12, '0')}@example.com:443?security=tls#$name');
ImportResult result(List<MoonRoadProfile> p, {bool incomplete = false}) =>
    ImportResult(p, 0, incomplete: incomplete);

void main() {
  test('legacy schema reads static keys and preserves selection', () {
    final p = profile(1);
    final snapshot = decodeProfileSnapshot(jsonEncode({
      'schema': 1, 'profiles': [p.link], 'selected': p.link,
    }));
    expect(snapshot.selected?.link, p.link);
    expect(snapshot.selected?.subscriptionUrl, isNull);
    expect((jsonDecode(encodeProfileSnapshot(snapshot)) as Map)['schema'], 1);
  });
  test('schema 2 stores source and successful refresh timestamp with selection', () {
    final p = profile(1).fromSubscription(source, oldTime);
    final snapshot = decodeProfileSnapshot(encodeProfileSnapshot(ProfileSnapshot([p, profile(2)], p.link)));
    expect(snapshot.selected?.subscriptionUrl, source);
    expect(snapshot.selected?.lastUpdatedAt, oldTime);
    expect(snapshot.profiles.last.subscriptionUrl, isNull);
  });
  test('malformed stored source fails closed', () {
    final p = profile(1).fromSubscription('http://example.com', oldTime);
    expect(() => decodeProfileSnapshot(encodeProfileSnapshot(ProfileSnapshot([p], p.link))), throwsFormatException);
  });
  test('explicit import attaches an exact legacy static key without duplication', () {
    final p = profile(1);
    final next = importSubscription(ProfileSnapshot([p], p.link), source, result([p]), newTime);
    expect(next.profiles.length, 1);
    expect(next.selected?.subscriptionUrl, source);
    expect(next.selected?.lastUpdatedAt, newTime);
  });
  test('refresh replaces only source and maps unique selected name', () {
    final old = profile(1).fromSubscription(source, oldTime);
    final removed = profile(2, name: 'Removed').fromSubscription(source, oldTime);
    final staticProfile = profile(3);
    final other = profile(4).fromSubscription(otherSource, oldTime);
    final rotated = profile(5);
    final original = ProfileSnapshot([staticProfile, old, removed, other], old.link);
    final next = refreshSubscription(original, source, result([rotated]), newTime);
    expect(next.profiles.map((p) => p.link), [staticProfile.link, rotated.link, other.link]);
    expect(next.selected?.link, rotated.link);
    expect(next.selected?.lastUpdatedAt, newTime);
    expect(next.profiles.last.lastUpdatedAt, oldTime);
    expect(original.selected?.link, old.link);
  });
  test('exact selection stays selected when source order changes', () {
    final a = profile(1).fromSubscription(source, oldTime);
    final b = profile(2).fromSubscription(source, oldTime);
    final next = refreshSubscription(ProfileSnapshot([a, b], b.link), source, result([b, a]), newTime);
    expect(next.selectedLink, b.link);
  });
  test('incomplete or empty response does not replace existing keys', () {
    final p = profile(1).fromSubscription(source, oldTime);
    final current = ProfileSnapshot([p], p.link);
    for (final r in [result([profile(2)], incomplete: true), result([])]) {
      expect(() => refreshSubscription(current, source, r, newTime), throwsFormatException);
      expect(current.selected?.lastUpdatedAt, oldTime);
    }
  });
  test('static and other source collisions are refused', () {
    final p = profile(1).fromSubscription(source, oldTime);
    final staticProfile = profile(2);
    final other = profile(3).fromSubscription(otherSource, oldTime);
    final current = ProfileSnapshot([p, staticProfile, other], p.link);
    for (final collision in [staticProfile, other]) {
      expect(() => refreshSubscription(current, source, result([collision]), newTime), throwsFormatException);
    }
    expect(() => importSubscription(current, source, result([other]), newTime), throwsFormatException);
  });
  test('refresh respects total profile limit', () {
    final p = profile(1).fromSubscription(source, oldTime);
    final current = ProfileSnapshot([p, ...List.generate(99, (i) => profile(i + 2))], p.link);
    expect(() => refreshSubscription(current, source, result([profile(101), profile(102)]), newTime), throwsFormatException);
  });
  test('all sources prepare without modifying original on later failure', () async {
    final p = profile(1).fromSubscription(source, oldTime);
    final q = profile(2).fromSubscription(otherSource, oldTime);
    final original = ProfileSnapshot([p, q], p.link);
    await expectLater(refreshSources(original, {source, otherSource}, (url) async {
      if (url == otherSource) throw const FormatException('network failed');
      return result([profile(3)]);
    }, clock: () => newTime), throwsFormatException);
    expect(original.selected?.link, p.link);
    expect(original.profiles.last.lastUpdatedAt, oldTime);
  });
  test('refresh saves exactly one complete snapshot, preserving live profile', () async {
    final live = profile(1).fromSubscription(source, oldTime);
    final original = ProfileSnapshot([live, profile(2)], live.link);
    final saved = <ProfileSnapshot>[];
    final next = await refreshAndSaveSources(original, {source}, (_) async => result([profile(3)]),
      save: (snapshot) async { saved.add(snapshot); }, canCommit: () => true, clock: () => newTime);
    expect(saved, hasLength(1));
    expect(identical(next, saved.single), isTrue);
    final replacement = next!;
    expect(replacement.selectedLink, profile(3).link);
    expect(live.link, profile(1).link);
    expect(original.selectedLink, live.link);
    expect(replacement.profiles.any((p) => p.link == profile(2).link), isTrue);
  });
  test('a stale snapshot after fetch is never written', () async {
    final p = profile(1).fromSubscription(source, oldTime);
    final original = ProfileSnapshot([p], p.link);
    var allowed = true;
    final next = await refreshAndSaveSources(original, {source}, (_) async {
      allowed = false;
      return result([profile(3)]);
    }, save: (_) async { fail('stale write'); }, canCommit: () => allowed);
    expect(next, isNull);
  });
  test('refresh refuses unknown sources before fetch and incomplete data before write', () async {
    final p = profile(1).fromSubscription(source, oldTime);
    final original = ProfileSnapshot([p], p.link);
    expect(await refreshAndSaveSources(original, {otherSource}, (_) async {
      fail('unknown source fetched');
    }, save: (_) async { fail('unexpected write'); }, canCommit: () => true), isNull);
    await expectLater(refreshAndSaveSources(original, {source}, (_) async => result([profile(3)], incomplete: true),
      save: (_) async { fail('partial write'); }, canCommit: () => true), throwsFormatException);
  });
  test('storage failure does not return a replacement snapshot', () async {
    final p = profile(1).fromSubscription(source, oldTime);
    final original = ProfileSnapshot([p], p.link);
    await expectLater(refreshAndSaveSources(original, {source}, (_) async => result([profile(3)]),
      save: (_) async { throw StateError('fixture storage failure'); }, canCommit: () => true), throwsStateError);
    expect(original.selectedLink, p.link);
  });
  test('parser recognizes unsupported protocols but flags malformed VLESS', () {
    final valid = profile(1).link;
    expect(parseSubscription('$valid\nvmess://unsupported').incomplete, false);
    expect(parseSubscription('$valid\nvless://broken').incomplete, true);
    expect(parseSubscription('$valid\n${profile(2).link.replaceFirst('security=tls', 'security=none')}').incomplete, true);
  });
  test('refresh UI labels are localized', () {
    expect(translate('Обновить профиль', 'en'), 'Refresh profile');
    expect(translate('Будет заменено или удалено старых профилей: 2.', 'en'), 'Old profiles to replace or remove: 2.');
  });
}
