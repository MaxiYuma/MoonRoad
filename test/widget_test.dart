import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/profile.dart';
import 'package:moonroad/services/subscription_service.dart';
import 'package:moonroad/storage/profile_store.dart';

const key =
    'vless://00000000-0000-4000-8000-000000000001@example.com:443?security=tls#Test';
void main() {
  test('valid VLESS link', () {
    final p = MoonRoadProfile.parse(key);
    expect(p.host, 'example.com');
    expect(p.port, 443);
    expect(p.name, 'Test');
  });
  test('invalid link', () {
    expect(
      () => MoonRoadProfile.parse('https://example.com'),
      throwsFormatException,
    );
    expect(
      () => MoonRoadProfile.parse('vless://invalid@example.com:443'),
      throwsFormatException,
    );
  });
  test('plain and base64 subscriptions', () {
    final body = '$key\n$key\ninvalid';
    for (final text in [body, base64Encode(utf8.encode(body))]) {
      final result = parseSubscription(text);
      expect(result.profiles.length, 1);
      expect(result.skipped, 2);
    }
  });
  test('reject empty subscription', () {
    expect(
      () => parseSubscription('https://example.com'),
      throwsFormatException,
    );
  });
  test('selection remains valid', () {
    final p = MoonRoadProfile.parse(key);
    expect(ProfileSnapshot([p], null).selected?.link, key);
    expect(ProfileSnapshot([], key).selected, isNull);
  });
  test('only HTTPS subscription URLs', () async {
    await expectLater(
      SubscriptionService().fetch('http://example.com'),
      throwsFormatException,
    );
  });
}
