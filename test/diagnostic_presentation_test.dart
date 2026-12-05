import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/l10n/strings.dart';
import 'package:moonroad/ui/diagnostic_presentation.dart';

void main() {
  test('technical modes are explicit, normal and update launches stay clean', () {
    expect(DiagnosticPresentation.technicalMode([]), isFalse);
    expect(DiagnosticPresentation.technicalMode(['--updated']), isFalse);
    expect(DiagnosticPresentation.technicalMode(['--diagnostics']), isTrue);
    expect(DiagnosticPresentation.technicalMode(['--validate-network-engine']), isTrue);
    expect(DiagnosticPresentation.technicalMode(['--diagnostics', '--updated']), isFalse);
  });

  test('normal report preserves network facts, hides timing and numeric recovery', () {
    const raw = 'Состояние подключения: Подключено\n'
        'Адаптер MoonRoad-TUN: активен\n'
        'Маршрут IPv4 по умолчанию: true\n'
        'Маршрут IPv6 по умолчанию: false\n'
        'Другие возможные VPN: 0.\n'
        'Отключение (мс): подготовка/штатное завершение 1, остановка 2, всего 3.\n'
        'Последняя ошибка Windows: 0; маска причины: 0.\n'
        'OK TIMING 1 0 266 453 719 0';
    final shown = DiagnosticPresentation.report(raw, technical: false);
    expect(shown, 'Состояние подключения: Подключено\n'
        'Адаптер MoonRoad-TUN: активен\n'
        'Маршрут IPv4 по умолчанию: присутствует\n'
        'Маршрут IPv6 по умолчанию: отсутствует\n'
        'Другие возможные VPN: 0.');
    expect(translate(shown, 'en'), 'Connection status: Connected\n'
        'MoonRoad-TUN adapter: active\n'
        'IPv4 default route: present\n'
        'IPv6 default route: absent\n'
        'Other possible VPNs: 0.');
    expect(DiagnosticPresentation.report(raw, technical: true), raw);
  });

  test('historical recovery errors and failed timing are not silently hidden', () {
    const raw = 'Последняя ошибка Windows: 52; маска причины: 64.\n'
        'OK TIMING 1 0 266 453 719 52';
    final shown = DiagnosticPresentation.report(raw, technical: false);
    expect(shown, contains('При последнем восстановлении сети возникала ошибка.'));
    expect(shown, contains('Windows обнаружила конфликт сетевого адаптера.'));
    expect(shown, isNot(contains('OK TIMING')));
    expect(shown, isNot(contains('52')));
    expect(translate(shown, 'en'), contains('Last start attempt: Windows detected a network adapter conflict.'));
  });

  test('no report is not treated as an error or as verified recovery', () {
    expect(DiagnosticPresentation.report('Отчёт об отключении ещё не сформирован.\nOK TIMING 1 NONE', technical: false), isEmpty);
    expect(DiagnosticPresentation.report('OK TIMING 1 BAD', technical: false), contains('Не удалось интерпретировать'));
  });

  test('ordinary events hide successful samples and translate actual failures', () {
    const raw = ['PERF CONNECT ms STAGE=DONE TOTAL=1111',
      'PERF DISCONNECT ms STAGE=DONE TOTAL=363',
      'ERR LIVE 52', 'ERR LIVE 52', 'ERR LIVE 999',
      'PERF CONNECT ms STAGE=PROFILE TOTAL=899',
      'Ресурсы туннеля MoonRoad освобождены. Сетевые настройки Windows изменились; причина не установлена.'];
    final events = DiagnosticPresentation.events(raw, technical: false);
    expect(events.length, 4);
    expect(events.first, contains('конфликт сетевого адаптера'));
    expect(events[1], 'Не удалось выполнить операцию VPN. Проверьте диагностику.');
    expect(events[2], 'Попытка подключения не завершена.');
    expect(events.last, raw.last);
    expect(events.join('\n'), isNot(contains('ERR LIVE')));
    expect(events.join('\n'), isNot(contains('PERF ')));
    expect(DiagnosticPresentation.events(raw, technical: true), raw);
    expect(DiagnosticPresentation.events(raw.take(2), technical: false), isEmpty);
  });

  test('legacy check facts and unknown human-readable warnings stay available', () {
    const raw = 'Маршруты IPv6: не предусмотрены режимом.\n'
        'Обнаружено остаточное состояние MoonRoad-TUN.';
    expect(DiagnosticPresentation.report(raw, technical: false), raw);
    expect(DiagnosticPresentation.events(['Не удалось проверить состояние сети после остановки.'], technical: false), ['Не удалось проверить состояние сети после остановки.']);
  });
}
