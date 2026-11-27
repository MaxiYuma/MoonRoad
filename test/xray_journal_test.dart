import 'package:flutter_test/flutter_test.dart';
import 'package:novalink/core/xray_journal.dart';

void main() {
  test('unknown find error is not falsely classified as DNS', () {
    final log = XrayJournal()
      ..record('2026/11/26 12:00:00.000001 [Warning] failed to find something');
    expect(log.events.single.category, 'Причина не классифицирована');
    expect(log.events.single.level, 'Предупреждение Xray');
  });
  test('repeated categories aggregate and do not retain private text', () {
    final log = XrayJournal();
    final first = DateTime(2026, 11, 26, 12);
    final last = first.add(const Duration(seconds: 1));
    log.record('[Error] no such host secret.example', at: first);
    log.record('[Error] no such host 192.0.2.1 vless://private', at: last);
    final event = log.events.single;
    expect(event.category, 'Проблема DNS');
    expect(event.count, 2);
    expect(event.firstSeen, first);
    expect(event.lastSeen, last);
    expect(event.details, isNot(contains('secret.example')));
    expect(event.details, isNot(contains('vless://')));
    expect(event.details, isNot(contains('192.0.2.1')));
  });
  test('unknown marked warning is retained but normal startup is ignored', () {
    final log = XrayJournal()..record('Xray started');
    expect(log.events, isEmpty);
    log.record('[Warning] unrecognised component');
    expect(log.events.single.category, 'Причина не классифицирована');
  });
  test('route, TLS and access categories are distinct', () {
    final log = XrayJournal()
      ..record('[Error] no route to host')
      ..record('[Warning] failed to verify certificate')
      ..record('[Error] access is denied');
    expect(
      log.events.map((e) => e.category),
      unorderedEquals([
        'Сеть или маршрут недоступны',
        'Сообщение REALITY/TLS',
        'Отказ в доступе Windows',
      ]),
    );
  });
}
