import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/l10n/strings.dart';

void main() {
  test('Update labels', () {
    expect(translate('Обновления', 'en'), 'Updates');
    expect(translate('Проверить обновления', 'en'), 'Check for updates');
    expect(translate('Проверка обновлений…', 'en'), 'Checking for updates…');
    expect(
      translate('Источник обновлений ещё не настроен.', 'en'),
      'Update source is not configured yet.',
    );
    expect(translate('У вас установлена актуальная версия', 'en'), "You're up to date");
    expect(translate('Доступна новая версия', 'en'), 'New version available');
    expect(
      translate('Релизы пока недоступны.', 'en'),
      'Releases are not available yet.',
    );
    expect(
      translate('Превышен лимит запросов. Повторите позже.', 'en'),
      'Request limit reached. Try again later.',
    );
    expect(
      translate('Не удалось проверить обновления. Повторите позже.', 'en'),
      'Could not check for updates. Try again later.',
    );
    expect(
      translate('Доступна версия 1.0.0.', 'en'),
      'Version 1.0.0 is available.',
    );
  });
  test('simplified connection and traffic labels', () {
    expect(translate('Подключение активно', 'en'), 'Connection active');
    expect(translate('TCP до сервера', 'en'), 'TCP to server');
    expect(
      translate(
        'Получено через виртуальный адаптер, включая прямой трафик',
        'en',
      ),
      'Received through the virtual adapter, including direct traffic',
    );
    expect(
      translate(
        'Отправлено через виртуальный адаптер, включая прямой трафик',
        'en',
      ),
      'Sent through the virtual adapter, including direct traffic',
    );
  });
  test('Tray warning preference labels', () {
    expect(translate('Больше не показывать', 'ru'), 'Больше не показывать');
    expect(translate('Больше не показывать', 'en'), 'Don’t show again');
    expect(
      translate('Не удалось сохранить настройку сворачивания.', 'en'),
      'Could not save the minimize preference.',
    );
  });
  test('Russian and English UI labels', () {
    expect(translate('Настройки', 'ru'), 'Настройки');
    expect(translate('Настройки', 'en'), 'Settings');
    expect(translate('Сторонние лицензии', 'en'), 'Third-party licenses');
    expect(translate('Открыть MoonRoad', 'en'), 'Open MoonRoad');
  });
  test('Wide home summary labels', () {
    expect(translate('Сохранённые правила', 'en'), 'Saved rules');
    expect(translate('Домены', 'en'), 'Domains');
    expect(
      translate('Локальная проверка не выполнена', 'en'),
      'Local check not performed',
    );
    expect(
      translate('Проверить сеть Windows', 'en'),
      'Check Windows networking',
    );
    expect(translate('Последняя проверка: 19:30', 'en'), 'Last check: 19:30');
  });
  test('Rule counts and dynamic labels', () {
    expect(
      translate('Только выбранные · 53 правил', 'en'),
      'Only selected · 53 rules',
    );
    expect(
      translate('Только выбранные · IPv4: 47, IPv6: 6, домены: 0', 'en'),
      'Only selected · IPv4: 47, IPv6: 6, domains: 0',
    );
    expect(
      translate('Неверный IP/CIDR в строке 12.', 'en'),
      'Invalid IP/CIDR on line 12.',
    );
  });
  test('Diagnostic multiline report and event labels', () {
    expect(
      translate(
        'Адаптер MoonRoad: активен.\nМаршруты IPv4: 47 из 47 присутствуют.\nМаршруты IPv6: 6 из 6 присутствуют.',
        'en',
      ),
      'MoonRoad adapter: active.\nIPv4 routes: 47 of 47 present.\nIPv6 routes: 6 of 6 present.',
    );
    expect(
      translate('Причина не классифицирована · Предупреждение Xray · 3', 'en'),
      'Unclassified reason · Xray warning · 3',
    );
  });
  test('Traffic units and unknown messages', () {
    expect(translate('3,9 КБ', 'en'), '3.9 KB');
    expect(translate('3,9 МБ', 'en'), '3.9 MB');
    expect(translate('3,9 ГБ', 'en'), '3.9 GB');
    expect(translate('3,9 ТБ', 'en'), '3.9 TB');
    expect(translate('3,9 МБ', 'ru'), '3,9 МБ');
    expect(translate('3.9 КиБ', 'en'), '3.9 KiB');
    expect(translate('↓ 3,9 КБ/с', 'en'), '↓ 3.9 KB/s');
    expect(translate('↑ 3,9 МБ/с', 'en'), '↑ 3.9 MB/s');
    expect(translate('Неизвестное сообщение', 'en'), 'Неизвестное сообщение');
    expect(translate('node.example:443', 'en'), 'node.example:443');
  });
  test('Switching translation language does not modify source text', () {
    addTearDown(() => appLanguage.value = 'ru');
    appLanguage.value = 'en';
    expect(tr('Подключено'), 'Connected');
    appLanguage.value = 'ru';
    expect(tr('Подключено'), 'Подключено');
  });
}
