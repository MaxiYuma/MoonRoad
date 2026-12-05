import 'package:flutter/foundation.dart';

// Internal network messages remain unchanged; localization is presentation-only.
final appLanguage = ValueNotifier<String>('ru');

String tr(String source) => translate(source, appLanguage.value);

String translate(String source, String language) {
  if (language != 'en' || source.isEmpty || !_cyrillic.hasMatch(source)) {
    return source;
  }
  final exact = _english[source];
  if (exact != null) return exact;
  for (final rule in _templates) {
    final match = rule.pattern.firstMatch(source);
    if (match == null) continue;
    return rule.english.replaceAllMapped(_placeholder, (p) {
      final index = int.parse(p.group(1)!) + 1;
      final value = match.group(index) ?? '';
      return value == source ? value : translate(value, language);
    });
  }
  // Diagnostic reports are composed of independent lines and event summaries.
  for (final separator in ['\n', ' | ', '; ', ' · ', ', ']) {
    if (source.contains(separator)) {
      return source
          .split(separator)
          .map((part) => translate(part, language))
          .join(separator);
    }
  }
  final traffic = _traffic.firstMatch(source);
  if (traffic != null) {
    return '${traffic.group(1) ?? ''}${traffic.group(2)!.replaceFirst(',', '.')} ${_units[traffic.group(3)]}${traffic.group(4) == null ? '' : '/s'}';
  }
  // Preserve unknown messages instead of hiding or inventing their meaning.
  return source;
}

final _cyrillic = RegExp(r'[А-Яа-яЁё]');
final _placeholder = RegExp(r'\{(\d+)\}');
final _traffic = RegExp(
  r'^(?:(↓ |↑ ))?(\d+(?:[.,]\d+)?) (Б|КБ|МБ|ГБ|ТБ|КиБ|МиБ|ГиБ|ТиБ)(/с)?$',
);
const _units = {
  'Б': 'B',
  'КБ': 'KB',
  'МБ': 'MB',
  'ГБ': 'GB',
  'ТБ': 'TB',
  'КиБ': 'KiB',
  'МиБ': 'MiB',
  'ГиБ': 'GiB',
  'ТиБ': 'TiB',
};

class _Template {
  _Template(String source, this.english) : pattern = _compile(source);
  final RegExp pattern;
  final String english;

  static RegExp _compile(String source) {
    final buffer = StringBuffer('^');
    var offset = 0;
    for (final placeholder in _placeholder.allMatches(source)) {
      buffer.write(RegExp.escape(source.substring(offset, placeholder.start)));
      buffer.write('(.*?)');
      offset = placeholder.end;
    }
    buffer.write(RegExp.escape(source.substring(offset)));
    buffer.write(r'$');
    return RegExp(buffer.toString(), dotAll: source.contains('\n'));
  }
}

const _english = <String, String>{
  "Служба отклонила запрос управления VPN.": "The service denied the VPN control request.",
  "Попытка подключения не завершена.": "The connection attempt did not complete.",
  "Попытка отключения не завершена.": "The disconnection attempt did not complete.",
  "Измерение сетевой операции не завершено.": "Network operation timing did not complete.",
  "Повторное подключение после конфликта адаптера.": "Reconnecting after an adapter conflict.",
  "Повторное подключение выполнено.": "Reconnection completed.",
  "присутствует": "present",
  "отсутствует": "absent",
  "При последнем восстановлении сети возникала ошибка. Подробности доступны в скопированной диагностике.": "An error occurred during the last network recovery. Copy diagnostics for details.",
  "Не удалось интерпретировать технический отчёт. Подробности доступны в скопированной диагностике.": "Could not interpret the technical report. Copy diagnostics for details.",
  "Проверка выполняется локально. Наличие маршрутов не подтверждает доступность интернета. Скопируйте диагностику, если нужна помощь с подключением.": "Checks are local. Installed routes do not confirm internet access. Copy diagnostics if you need help connecting.",
  "Отчёт об отключении ещё не сформирован.": "No disconnection report yet.",
  'Последнее успешное подключение': 'Last successful connection',
  'Последнее успешное отключение': 'Last successful disconnection',
  'Подробности измерений': 'Timing details',
  'Проверка службы': 'Service status check',
  'Проверка сети': 'Network check',
  'Готовность службы': 'Service readiness',
  'Подготовка профиля и запуск туннеля': 'Profile preparation and tunnel start',
  'Подтверждение подключения': 'Connection confirmation',
  'с': 's',
  'мс': 'ms',
  'Производительность подключения': 'Connection performance',
  'Испытание NE 2.0': 'NE 2.0 validation',
  '50 циклов с выбранным профилем. VPN будет многократно отключаться. Закройте сетевые приложения и отключите другие VPN.': '50 cycles with the selected profile. VPN will disconnect repeatedly. Close network applications and disconnect other VPNs.',
  'Проверка выполняется': 'Validation running',
  'Проверка завершена': 'Validation completed',
  'Проверка остановлена': 'Validation stopped',
  'Проверка прервана. Проверьте состояние VPN.': 'Validation interrupted. Check VPN status.',
  'Остановить после цикла': 'Stop after cycle',
  'Начать 50 циклов': 'Start 50 cycles',
  'Проверка остановится после текущего цикла.': 'Validation will stop after the current cycle.',
  'Ожидание сети…': 'Waiting for network…',
  'Windows завершает освобождение сетевого адаптера.': 'Windows is finishing the release of the network adapter.',
  'VPN отключён. Windows ещё освобождает запись сетевого адаптера. Повторите подключение чуть позже.': 'VPN is disconnected. Windows is still releasing the network adapter entry. Try connecting again shortly.',
  'Служба не установлена': 'Service not installed',
  'Служба недоступна': 'Service unavailable',
  'Профили доступны, но для VPN необходимо установить службу MoonRoad.': 'Profiles are available, but VPN requires the MoonRoad service.',
  'Состояние службы не подтверждено. Проверьте диагностику.': 'Service status is unconfirmed. Check diagnostics.',
  'Закрыть только приложение?': 'Close the app only?',
  'Состояние VPN неизвестно. Закрытие окна не отключит службу или другой VPN.': 'VPN status is unknown. Closing the app will not stop the service or another VPN.',
  'Закрыть приложение': 'Close app',
  'Обновить профиль': 'Refresh profile',
  'Обновить все подписки': 'Refresh all subscriptions',
  'Обновлено:': 'Updated:',
  'VLESS-ключи не обновляются. Для обновления используйте подписку.': 'VLESS keys cannot be refreshed. Use a subscription instead.',
  'Отключите VPN для обновления профиля.': 'Disconnect VPN to refresh the profile.',
  'Подписка обновлена. Изменения при следующем подключении.': 'Subscription updated. Changes apply on the next connection.',
  'Изменения при следующем подключении': 'Changes apply on the next connection',
  'Не удалось обновить подписку.': 'Could not refresh subscription.',
  'Обновление подписки…': 'Refreshing subscription…',
  'Сеть ещё не проверена': 'Network not checked yet',
  'Есть сетевые события.': 'Network events recorded.',
  'Остальной трафик напрямую.': 'Other traffic goes directly.',
  'Выбранные адреса напрямую.': 'Selected addresses go directly.',
  'Правила применяются при следующем подключении.': 'Rules apply on the next connection.',
  'Особенности маршрутизации': 'Routing details',
  'Доменные правила включают поддомены и действуют при распознавании имени. DNS и локальная сеть могут обрабатываться отдельно.': 'Domain rules include subdomains and apply when the name is identified. DNS and local traffic may be handled separately.',
  'Подписка обновлена.': 'Subscription updated.',
  'Подписки обновлены.': 'Subscriptions refreshed.',
  'Подписка получена не полностью. Старые профили сохранены.': 'The subscription response is incomplete. Existing profiles were preserved.',
  'Профиль уже связан с другой подпиской.': 'This profile is already linked to another subscription.',
  'Подписка содержит профиль из другого источника.': 'The subscription contains a profile from another source.',
  'Обновление подписок заняло слишком много времени.': 'Refreshing subscriptions took too long.',
  'Обновить профили подписки?': 'Refresh subscription profiles?',
  'Выбранный профиль изменится:': 'The selected profile will change to:',
  'Приложение отправит HTTPS-запрос по указанной ссылке. Адрес подписки будет сохранён в защищённом хранилище.': 'The app will send an HTTPS request to the specified URL. The subscription URL will be saved in secure storage.',

  'IPC: клиент отсутствует.': 'IPC: client missing.',
  'IPC: обмен данными не выполнен.': 'IPC: data exchange failed.',
  'IPC: неожиданный ответ.': 'IPC: unexpected reply.',
  'Состояние подключения': 'Connection status',
  'Состояние не подтверждено': 'Status unconfirmed',
  'Состояние не определено': 'Unknown status',
  'Подключение…': 'Connecting…',
  'Отключение…': 'Disconnecting…',
  'Ошибка подключения': 'Connection error',
  'Не удалось выполнить операцию VPN. Проверьте диагностику.': 'Could not complete the VPN operation. Check diagnostics.',
  'Windows обнаружила конфликт сетевого адаптера. Проверьте диагностику и повторите подключение.': 'Windows detected a network adapter conflict. Check diagnostics and try connecting again.',
  'VPN: повторная попытка после конфликта адаптера.': 'VPN: retry after an adapter conflict.',
  'VPN: повторная попытка выполнена.': 'VPN: retry completed.',
  'Повторные попытки подключения': 'Connection retries',
  'Сетевые события не зарегистрированы.': 'No network events recorded.',
  'Зарегистрированы сетевые события. Подробности в журнале.': 'Network events recorded. See the detailed log.',
  'Не удалось подтвердить восстановление сети. Проверьте диагностику.': 'Network recovery could not be confirmed. Check diagnostics.',
  'Восстановление сети не подтверждено. Выполняется повторная проверка.': 'Network recovery has not been confirmed. Rechecking.',
  'Сетевые настройки Windows изменились. Восстановление не подтверждено.': 'Windows network settings changed. Recovery has not been confirmed.',
  'Ресурсы туннеля MoonRoad освобождены. Сетевые настройки Windows изменились; причина не установлена.':
      'MoonRoad tunnel resources have been released. Windows network settings changed; the cause is unknown.',
  'Обнаружен неизвестный сеанс VPN. Сначала отключите его.': 'An unknown VPN session was detected. Disconnect it first.',
  'Операция VPN выполняется.': 'A VPN operation is in progress.',
  'Не удалось определить состояние подключения. Проверьте диагностику.': 'Could not determine the connection status. Check diagnostics.',
  'Сетевой компонент отсутствует. Переустановите MoonRoad.': 'A network component is missing. Reinstall MoonRoad.',
  'Не удалось связаться с сетевым ядром.': 'Could not communicate with the network core.',
  'Доступ к сетевому ядру запрещён.': 'Access to the network core is denied.',
  'Профиль или правила не прошли проверку.': 'The profile or rules failed validation.',
  'Превышено время ожидания подключения.': 'The connection attempt timed out.',
  'Восстановление сети не подтверждено. Проверьте диагностику.': 'Network recovery has not been confirmed. Check diagnostics.',
  'Выход после завершения операции VPN.': 'Exiting after the VPN operation completes.',
  'Список выбранных правил пуст.': 'The selected rules list is empty.',
  'Пока доступен только полный туннель.': 'Only full tunnel is supported for now.',
  "Обнаружен другой VPN или конфликтующий виртуальный адаптер. Отключите его и повторите подключение.":
      "Another VPN or conflicting virtual adapter is active. Disconnect it and try again.",
  'Обнаружены остатки предыдущего VPN-подключения.': 'Residual state from a previous VPN connection was detected.',
  'Неподдерживаемый профиль.': 'Unsupported profile.',

  'Автоматически проверять обновления': 'Automatically check for updates',
  'Проверять наличие новой версии при запуске MoonRoad.': 'Check for a new version when MoonRoad starts.',
  'Проверять при запуске MoonRoad и каждые 6 часов.': 'Check when MoonRoad starts and every 6 hours.',
  'Обновить': 'Update',
  'Обновление MoonRoad': 'Update MoonRoad',
  'MoonRoad скачает проверенный установщик и закроется. VPN будет отключён. Подтвердите установку в открывшемся окне; профили и настройки сохраняются при обновлении.': 'MoonRoad will download and verify the installer, then close. The VPN will disconnect. Confirm installation in the setup window; an upgrade preserves profiles and settings.',
  'Что нового?': 'What’s new?',
  'Описание обновления отсутствует.': 'No release notes available.',
  'Загрузка обновления…': 'Downloading update…',
  'Отменить загрузку': 'Cancel download',
  'Подготовка к установке…': 'Preparing installation…',
  'Установщик или контрольная сумма недоступны.': 'Installer or checksum unavailable.',
  'Дождитесь завершения текущей операции и повторите обновление.': 'Wait for the current operation to finish, then retry the update.',
  'Проверка целостности установщика не пройдена.': 'Installer integrity verification failed.',
  'Установка обновления отменена.': 'Update installation cancelled.',
  'Не удалось запустить установщик.': 'Could not launch the installer.',
  'Не удалось подготовить установку. Повторите попытку.': 'Could not prepare installation. Please retry.',
  'Загрузка обновления отменена.': 'Update download cancelled.',
  'Не удалось скачать или проверить обновление. Повторите позже.': 'Could not download or verify the update. Try again later.',
  'Обновление MoonRoad завершено.': 'MoonRoad update completed.',
  'Обновления': 'Updates',
  'Проверить обновления': 'Check for updates',
  'Проверка обновлений…': 'Checking for updates…',
  'Источник обновлений ещё не настроен.':
      'Update source is not configured yet.',
  'У вас установлена актуальная версия': 'You\'re up to date',
  'Доступна новая версия': 'New version available',
  'Релизы пока недоступны.': 'Releases are not available yet.',
  'Превышен лимит запросов. Повторите позже.':
      'Request limit reached. Try again later.',
  'Не удалось проверить обновления. Повторите позже.':
      'Could not check for updates. Try again later.',
  'Поддерживаются только TLS и REALITY.': 'Only TLS and REALITY are supported.',
  'Этот транспорт пока не поддерживается.':
      'This transport is not supported yet.',
  'Неподдерживаемые параметры профиля.': 'Unsupported profile parameters.',
  '[неизвестный параметр]': '[unknown parameter]',
  'Неподдерживаемое значение support-x25519mlkem768.':
      'Unsupported support-x25519mlkem768 value.',
  'Неподдерживаемый flow.': 'Unsupported flow.',
  'В REALITY отсутствуют обязательные параметры.':
      'Required REALITY parameters are missing.',

  "Не удалось сохранить изменения. Повторите действие.":
      "Could not save changes. Please try again.",
  "Отмена": "Cancel",
  "Применить": "Apply",
  "IP-адреса и подсети": "IP addresses and subnets",
  "Домены и сайты": "Domains and websites",
  "Удалить все IP-адреса и подсети?": "Delete all IP addresses and subnets?",
  "Удалить все": "Delete all",
  "Список очищен.": "List cleared.",
  "Списки IP/CIDR": "IP/CIDR lists",
  "Импорт адресов": "Import addresses",
  "Заменить существующий список": "Replace existing list",
  "Добавить к существующим": "Append to existing list",
  "Превышен лимит 10 000 правил.": "The 10,000-rule limit has been exceeded.",
  "Не удалось прочитать список. Проверьте файл.":
      "Could not read the list. Check the file.",
  "Раздельное туннелирование": "Split tunneling",
  "Раздельное туннелирование включено.": "Split tunneling enabled.",
  "Раздельное туннелирование выключено.": "Split tunneling disabled.",
  "Режим работы": "Routing mode",
  "Только выбранные адреса через VPN": "Only selected addresses through VPN",
  "Режим сохранён.": "Mode saved.",
  "Исключить выбранные адреса из VPN": "Exclude selected addresses from VPN",
  "Раздельное туннелирование выключено. Все адреса идут через VPN.":
      "Split tunneling is disabled. All addresses go through the VPN.",
  "Остальной трафик направляется напрямую. Пустой список — подключение недоступно.":
      "Other traffic goes directly. An empty list prevents connection.",
  "Выбранные адреса напрямую. Пустой список — полный туннель.":
      "Selected addresses go directly. An empty list means a full tunnel.",
  "Удалить все IP-адреса": "Delete all IP addresses",
  "Удалить все домены": "Delete all domains",
  "Удалить все домены?": "Delete all domains?",
  "Импорт из файла": "Import from file",
  "Добавьте хотя бы одно правило для подключения.":
      "Add at least one rule to connect.",
  "В списке нет IPv6. Для полного охвата сервиса могут понадобиться IPv6-адреса.": "No IPv6 addresses in the list. IPv6 may be needed for full service coverage.",
  "В выборочном IP-режиме DNS может идти напрямую через обычную сеть. Для полного туннеля отключите раздельное туннелирование.": "In selective IP mode, DNS may use your regular network. Disable split tunneling for a full tunnel.",
  "Изменения сохраняются автоматически. Правила применяются при следующем подключении. Доменные правила применяются, когда Xray распознаёт имя; для остального действуют правила IP. DNS и локальная сеть могут обрабатываться отдельно.": "Changes are saved automatically and take effect on the next connection. Domain rules apply when Xray recognizes the name; otherwise IP rules apply. DNS and local network traffic may be handled separately.",
  "Изменения сохраняются автоматически. Правила применяются при следующем подключении. Доменные правила применяются, когда удаётся распознать доменное имя; для остального действуют правила IP. DNS и локальная сеть могут обрабатываться отдельно.": "Changes are saved automatically and take effect on the next connection. Domain rules apply when the domain name can be identified; otherwise IP rules apply. DNS and local network traffic may be handled separately.",
  "Не удалось загрузить настройки запуска.": "Could not load startup settings.",
  "Не удалось сохранить настройку запуска.":
      "Could not save the startup setting.",
  "Для автоподключения выберите профиль VPN.":
      "Select a VPN profile for automatic connection.",
  "Не удалось завершить автоматический запуск.":
      "Could not complete automatic startup.",
  "Не удалось сохранить тему.": "Could not save the theme.",
  "Открыть MoonRoad": "Open MoonRoad",
  "Выйти из MoonRoad": "Exit MoonRoad",
  "Системный трей недоступен. Обычное закрытие сохранено.":
      "The system tray is unavailable. Closing the window will exit the app.",
  "Сворачивание в трей": "Minimize to tray",
  "MoonRoad продолжит работать в фоновом режиме, сохраняя VPN-соединение.\n\nДля восстановления окна или полного выхода используйте значок приложения в системном трее.": "MoonRoad will continue running in the background and keep the VPN connection active.\n\nUse the system tray icon to restore the window or exit the app.",
  "Свернуть": "Minimize",
  "Больше не показывать": "Don’t show again",
  "Не удалось сохранить настройку сворачивания.":
      "Could not save the minimize preference.",
  "Не удалось свернуть MoonRoad в трей.":
      "Could not minimize MoonRoad to the tray.",
  "Дождитесь завершения текущей операции.":
      "Wait for the current operation to finish.",
  "Не удалось корректно завершить VPN. Проверьте диагностику.":
      "Could not stop the VPN properly. Check diagnostics.",
  "Не удалось прочитать состояние Windows.":
      "Could not read Windows network status.",
  "Не удалось измерить время TCP-соединения с сервером.":
      "Could not measure TCP connection time to the server.",
  "Xray не включён в сборку": "Xray is not included in this build",
  "Сетевое ядро завершило работу.": "The network core has stopped.",
  "Не удалось открыть защищённое хранилище. Данные не перезаписаны.":
      "Could not open secure storage. Data was not overwritten.",
  "Изменения сохранены.": "Changes saved.",
  "Не удалось сохранить данные. Попробуйте повторить.":
      "Could not save data. Please try again.",
  "Все эти профили уже добавлены.":
      "All of these profiles have already been added.",
  "Максимум 100 профилей. Удалите ненужные.":
      "Maximum 100 profiles. Remove profiles you no longer need.",
  "Добавить профили?": "Add profiles?",
  "Добавить": "Add",
  "Обнаружен другой VPN": "Another VPN detected",
  "Отключите другое VPN-подключение и повторите попытку.":
      "Disconnect the other VPN and try again.",
  "Конфликтующее подключение": "Conflicting connection",
  "Понятно": "OK",
  "Ошибка сетевого ядра.": "Network core error.",
  "Автоподключение не выполнено. Проверьте состояние VPN.":
      "Automatic connection failed. Check VPN status.",
  "Хранилище недоступно": "Storage unavailable",
  "Повторить": "Retry",
  "Главная": "Home",
  "Профили": "Profiles",
  "Диагностика": "Diagnostics",
  "Настройки": "Settings",
  "СОСТОЯНИЕ ПОДКЛЮЧЕНИЯ": "CONNECTION STATUS",
  "Подключение": "Connection",
  "Выполняется…": "Working…",
  "Подключено": "Connected",
  "Проверьте туннель": "Check tunnel",
  "Не подключено": "Disconnected",
  "Отключите другой VPN": "Disconnect the other VPN",
  "Запуск или остановка ядра": "Starting or stopping the core",
  "Системный туннель активен": "System tunnel active",
  "Подключение активно": "Connection active",
  "TCP до сервера": "TCP to server",
  "Последний замер TCP до подключения VPN. Для нового замера отключите VPN.": "Last TCP measurement before connecting to the VPN. Disconnect the VPN to measure again.",
  "Получено через виртуальный адаптер, включая прямой трафик":
      "Received through the virtual adapter, including direct traffic",
  "Отправлено через виртуальный адаптер, включая прямой трафик":
      "Sent through the virtual adapter, including direct traffic",
  "Трафик виртуального адаптера, включая прямые маршруты.":
      "Virtual adapter traffic, including direct routes.",
  "Подключение или отключение VPN": "Connecting or disconnecting the VPN",
  "Ожидаем данные о трафике": "Waiting for traffic data",
  "Добавьте профиль подключения": "Add a connection profile",
  "Нажмите для подключения": "Press to connect",
  "Выбрать профиль": "Select profile",
  "Нет выбранного профиля": "No profile selected",
  "Профиль подключения": "Connection profile",
  "Без названия": "Unnamed profile",
  "TCP до VPN": "TCP to VPN",
  "Последний замер TCP до включения TUN. Для нового замера отключите VPN.": "Last TCP measurement before TUN was enabled. Disconnect the VPN to measure again.",
  "Получено": "Received",
  "Получено адаптером TUN, включая прямой трафик":
      "Received by the TUN adapter, including direct traffic",
  "Отправлено": "Sent",
  "Отправлено адаптером TUN, включая прямой трафик":
      "Sent by the TUN adapter, including direct traffic",
  "Сервер и маршрутизация": "Server and routing",
  "Сохранённые правила": "Saved rules",
  "Домены": "Domains",
  "Адреса маршрутизируются по сохранённым правилам.":
      "Addresses are routed according to the saved rules.",
  "Полный системный туннель.": "Full system tunnel.",
  "Активность сети": "Network activity",
  "Трафик адаптера TUN, включая прямые маршруты.":
      "TUN adapter traffic, including direct routes.",
  "Подключитесь для отображения статистики": "Connect to view statistics",
  "Ожидаем данные адаптера Windows": "Waiting for Windows adapter data",
  "Собираем первые измерения": "Collecting initial measurements",
  "Выключено · полный туннель": "Off · full tunnel",
  "Только выбранные": "Only selected",
  "Исключения": "Exclusions",
  "Отключите VPN для изменения правил.": "Disconnect the VPN to edit rules.",
  "Полный туннель": "Full tunnel",
  "Доступно": "Available",
  "Проверяем…": "Checking…",
  "Недоступно": "Unavailable",
  "Сеть Windows не проверена в текущем состоянии.":
      "Windows networking has not been checked in the current state.",
  "Локальные события:": "Local events:",
  "События Xray:": "Xray events:",
  "Доступность интернета не проверялась.":
      "Internet availability was not tested.",
  "Диагностика скопирована.": "Diagnostics copied.",
  "Не удалось скопировать диагностику.": "Could not copy diagnostics.",
  "Состояние системы": "System status",
  "Сетевое ядро": "Network core",
  "Процесс Xray": "Xray process",
  "Запущен": "Running",
  "Остановлен": "Stopped",
  "Защита процессов": "Process protection",
  "Активна": "Active",
  "Не активна": "Inactive",
  "Настройки маршрутизации": "Routing settings",
  "Хранилище профилей": "Profile storage",
  "Проверить сеть Windows": "Check Windows networking",
  "Локальная проверка не выполнена": "Local check not performed",
  "Проверяются адаптер и маршруты, без внешних запросов.":
      "Checks the adapter and routes without external requests.",
  "Сетевые события": "Network events",
  "Сообщения Xray не зарегистрированы.": "No Xray messages recorded.",
  "Подробный журнал": "Detailed log",
  "Категории, время, повторения": "Categories, timestamps, occurrences",
  "Нет событий": "No events",
  "Копировать диагностику": "Copy diagnostics",
  "Журнал хранится в памяти. Исходные строки Xray и данные профилей не экспортируются. Проверка локальная; наличие маршрутов не подтверждает доступность интернета.": "The log is stored in memory. Raw Xray messages and profile data are not exported. Checks are local; installed routes do not confirm internet availability.",
  "Светлая тема": "Light theme",
  "Светлое оформление": "Light appearance",
  "Тёмное оформление": "Dark appearance",
  "Запуск приложения": "Application startup",
  "Автоподключение": "Auto-connect",
  "Подключаться к выбранному профилю при запуске":
      "Connect to the selected profile on startup",
  "Запуск в трее": "Start in tray",
  "Сворачивать окно после запуска": "Hide the window after startup",
  "О приложении": "About",
  "Предварительная версия": "Preview release",
  "MoonRoad — современный VPN-клиент, объединяющий гибкое управление сетевым трафиком, защищённое подключение и интуитивно понятный интерфейс.": "MoonRoad is a modern VPN client that combines flexible traffic management, secure connectivity and an intuitive interface.",
  "Доступен на платформах: Windows": "Available on: Windows",
  "Лицензии": "Licenses",
  "Лицензии сторонних компонентов": "Third-party licenses",
  "Сторонние лицензии": "Third-party licenses",
  "Не удалось открыть файл лицензий.": "Could not open the license file.",
  "Не удалось загрузить лицензии сетевого ядра.":
      "Could not load network core licenses.",
  "Файлы лицензий сетевого ядра не найдены.":
      "Network core license files were not found.",
  "Закрыть": "Close",
  "Назад": "Back",
  "Не удалось загрузить лицензии.": "Could not load licenses.",
  "Нет зарегистрированных лицензий.": "No registered licenses.",
  "Язык": "Language",
  "Язык интерфейса": "Interface language",
  "Не удалось сохранить язык.": "Could not save the language.",
  "Не удалось обновить меню трея.": "Could not update the tray menu.",
  "Импорт подписки": "Import subscription",
  "Добавить ключ": "Add key",
  "Приложение отправит HTTPS-запрос по указанной ссылке. Адрес подписки не сохраняется.": "The app will send an HTTPS request to the specified URL. The subscription URL is not stored.",
  "Ссылка": "URL",
  "Загрузить": "Download",
  "Импортировать": "Import",
  "Добавить профиль": "Add profile",
  "Ключ VLESS": "VLESS key",
  "HTTPS-подписка": "HTTPS subscription",
  "Нет профилей": "No profiles",
  "Удалить": "Delete",
  "Удалить профиль?": "Delete profile?",
  "нет активного плана": "no active plan",
  "не предусмотрены режимом": "not required in this mode",
  "DNS: обычные настройки Windows; запросы могут идти напрямую.":
      "DNS: regular Windows settings; requests may go directly.",
  "DNS: настроен режим полного перехвата TUN; фактический путь запросов не проверялся.": "DNS: full TUN capture is configured; actual query paths were not tested.",
  "Обнаружено остаточное состояние MoonRoad-TUN.":
      "Residual MoonRoad-TUN state detected.",
  "Список правил пуст. Добавьте IP или домены либо выключите раздельное туннелирование.": "The rule list is empty. Add IP addresses or domains, or disable split tunneling.",
  "Ядро уже запущено или занято.": "The core is already running or busy.",
  "В сборке отсутствует xray.exe или wintun.dll.":
      "xray.exe or wintun.dll is missing from the build.",
  "Защита процессов Windows не активна. Перезапустите MoonRoad.":
      "Windows process protection is inactive. Restart MoonRoad.",
  "Подготовка ядра": "Preparing core",
  "не определена": "unknown",
  "Проверка прав Windows": "Checking Windows permissions",
  "Для TUN запустите MoonRoad от имени администратора.":
      "Run MoonRoad as administrator to use TUN.",
  "Проверка сетевых конфликтов": "Checking network conflicts",
  "Восстановление предыдущего сеанса": "Recovering previous session",
  "Остаточное состояние предыдущего сеанса исчезло.":
      "Residual state from the previous session cleared.",
  "Не удалось проверить сетевые адаптеры и маршруты Windows. Подключение не начато.": "Could not check Windows adapters and routes. Connection was not started.",
  "После ожидания MoonRoad-TUN всё ещё активен или остались маршруты. Возможен сеанс старой версии. Проверьте диагностику; чужие процессы и маршруты не изменены.": "MoonRoad-TUN or its routes are still active after waiting. A previous version may be running. Check diagnostics; other processes and routes were not modified.",
  "В Windows включён ручной прокси; он может изменить путь трафика браузера.":
      "Windows manual proxy is enabled; it may change browser traffic routing.",
  "Проверка параметров профиля": "Checking profile parameters",
  "Запуск Xray": "Starting Xray",
  "Приложение закрывается.": "The app is closing.",
  "ошибка чтения журнала": "log read error",
  "Xray не включён в защиту процессов Windows. Туннель не запущен.": "Xray is not covered by Windows process protection. Tunnel was not started.",
  "Ожидание TUN и выбранных маршрутов": "Waiting for TUN and selected routes",
  "Не удалось подтвердить локальный адаптер и маршрут TUN.":
      "Could not verify the local TUN adapter and route.",
  "Превышено время ожидания.": "Operation timed out.",
  "Ошибка сокета.": "Socket error.",
  "Не удалось запустить процесс Xray.": "Could not start Xray.",
  "Неожиданная ошибка сетевого модуля.": "Unexpected network module error.",
  "Не удалось остановить ядро. Повторите отключение.":
      "Could not stop the core. Try disconnecting again.",
  "После остановки осталось состояние MoonRoad-TUN.":
      "Residual MoonRoad-TUN state remains after stopping.",
  "Адаптер или маршруты MoonRoad-TUN остались. Проверьте диагностику; при необходимости перезагрузите Windows.": "MoonRoad-TUN adapter or routes remain. Check diagnostics; restart Windows if necessary.",
  "Адаптер MoonRoad и его управляемые маршруты не активны.":
      "The MoonRoad adapter and its managed routes are inactive.",
  "DNS и основные маршруты активных физических адаптеров совпадают с исходными.": "DNS and default routes of active physical adapters match their initial state.",
  "Автоматический сброс не выполнен: изменения могли быть вызваны Windows или DHCP.": "No automatic reset was performed: changes may have been made by Windows or DHCP.",
  "Не удалось проверить состояние сети после остановки.":
      "Could not check network state after stopping.",
  "Ядро остановлено, но проверка восстановления сети не удалась.":
      "The core stopped, but network recovery verification failed.",
  "Ошибка Xray": "Xray error",
  "Предупреждение Xray": "Xray warning",
  "Сообщение Xray": "Xray message",
  "Ошибка конфигурации": "Configuration error",
  "Отказ в доступе Windows": "Windows access denied",
  "Сбой фильтра WFP": "WFP filter failure",
  "Проблема DNS": "DNS issue",
  "Сеть или маршрут недоступны": "Network or route unavailable",
  "Сообщение о маршрутизации": "Routing message",
  "Сообщение REALITY/TLS": "REALITY/TLS message",
  "Соединение отклонено": "Connection refused",
  "Соединение сброшено": "Connection reset",
  "Превышено время ожидания": "Timeout",
  "Сообщение TUN": "TUN message",
  "Причина не классифицирована": "Unclassified reason",
  "активна": "active",
  "не активна": "inactive",
  "активен": "active",
  "неактивен": "inactive",
  "подтверждён": "verified",
  "не подтверждён": "not verified",
  "включён": "enabled",
  "выключен": "disabled",
  "запущен": "running",
  "остановлен": "stopped",
  "Слишком длинный ключ.": "The key is too long.",
  "Нужна корректная ссылка VLESS с UUID и портом.":
      "A valid VLESS URL with a UUID and port is required.",
  "Некорректные сохранённые правила.": "Invalid saved rules.",
  "Список превышает 1 МБ.": "The list exceeds 1 MB.",
  "Максимум 10 000 уникальных подсетей.": "Maximum 10,000 unique subnets.",
  "Некорректный JSON-файл.": "Invalid JSON file.",
  "JSON содержит неверный IP/CIDR. Выберите IP-зоны, а не домены.":
      "JSON contains an invalid IP/CIDR. Choose IP ranges, not domains.",
  "Неподдерживаемая структура массива JSON.":
      "Unsupported JSON array structure.",
  "В JSON IPList ожидается список адресов для каждого сервиса.":
      "IPList JSON must contain a list of addresses for each service.",
  "Неподдерживаемая структура JSON.": "Unsupported JSON structure.",
  "Список доменов превышает 1 МБ.": "The domain list exceeds 1 MB.",
  "Максимум 10 000 уникальных доменов.": "Maximum 10,000 unique domains.",
  "Список не содержит IP/CIDR.": "The list contains no IP/CIDR entries.",
  "Файл превышает 1 МБ.": "The file exceeds 1 MB.",
  "Подписка слишком большая.": "The subscription is too large.",
  "Неизвестный формат подписки.": "Unknown subscription format.",
  "В подписке нет поддерживаемых VLESS-профилей.":
      "The subscription contains no supported VLESS profiles.",
  "Нужна HTTPS-ссылка подписки без логина в адресе.":
      "An HTTPS subscription URL without embedded credentials is required.",
  "Не удалось загрузить подписку. Проверьте сеть и ссылку.":
      "Could not load the subscription. Check the network and URL.",
  "Подписка слишком большая (максимум 512 КиБ).":
      "The subscription is too large (maximum 512 KiB).",
  "Не удалось выделить память для защиты Xray.":
      "Could not allocate memory for Xray protection.",
  "Не удалось инициализировать защиту процессов Windows.":
      "Could not initialize Windows process protection.",
};

final _templates = <_Template>[
  _Template('Последняя попытка запуска: {0}', 'Last start attempt: {0}'),
  _Template('Отключение (мс): подготовка/штатное завершение {0}, остановка {1}, всего {2}.', 'Disconnection (ms): preparation/graceful exit {0}, stop {1}, total {2}.'),
  _Template('Последняя ошибка Windows: {0}; маска причины: {1}.', 'Last Windows error: {0}; reason mask: {1}.'),
  _Template('Профили подписки: {0}\nПропущено: {1}\n\nСсылка будет сохранена в защищённом хранилище. Совпадающие статические профили будут связаны с подпиской.', 'Subscription profiles: {0}\nSkipped: {1}\n\nThe URL will be saved in secure storage. Matching static profiles will be linked to the subscription.'),
  _Template('Будет заменено или удалено старых профилей: {0}.', 'Old profiles to replace or remove: {0}.'),
  _Template('Состояние подключения: {0}', 'Connection status: {0}'),
  _Template('Адаптер MoonRoad-TUN: {0}', 'MoonRoad-TUN adapter: {0}'),
  _Template('Маршрут IPv4 по умолчанию: {0}', 'IPv4 default route: {0}'),
  _Template('Маршрут IPv6 по умолчанию: {0}', 'IPv6 default route: {0}'),
  _Template('Доступна версия {0}.', 'Version {0} is available.'),
  _Template(
    'Неподдерживаемые параметры ключа: {0}.',
    'Unsupported key parameters: {0}.',
  ),
  _Template("Будет удалено правил: {0}.", "Rules to delete: {0}."),
  _Template(
    "Будет удалено правил: {0}. Изменения сохранятся автоматически и вступят в силу при следующем подключении.",
    "Rules to delete: {0}. Changes are saved automatically and take effect on the next connection.",
  ),
  _Template(
    "Обнаружен другой VPN или конфликтующий виртуальный адаптер: {0}. Отключите его и повторите подключение.",
    "Another VPN or conflicting virtual adapter detected: {0}. Disconnect it and try again.",
  ),
  _Template(
    "Не удалось получить блокировку MoonRoad (Windows {0}). Проверьте, не запущен ли другой экземпляр.",
    "Could not acquire the MoonRoad lock (Windows {0}). Check whether another instance is running.",
  ),
  _Template(
    "Новых: {0}\nПропущено в подписке: {1}\nУже добавлено: {2}\n\nБудут сохранены ключи, но не адрес подписки.",
    "New: {0}\nSkipped in subscription: {1}\nAlready added: {2}\n\nKeys will be saved, but the subscription URL will not.",
  ),
  _Template(
    "Не удалось активировать защиту Xray (Windows {0}). Запустите MoonRoad вне отладчика.",
    "Could not activate Xray protection (Windows {0}). Run MoonRoad outside the debugger.",
  ),
  _Template(
    "Категорий Xray: {0}. Сообщения не обязательно означают отказ туннеля.",
    "Xray categories: {0}. Messages do not necessarily indicate a tunnel failure.",
  ),
  _Template(
    "Сервер подписки ответил HTTP {0}. Перенаправления не поддерживаются.",
    "The subscription server returned HTTP {0}. Redirects are not supported.",
  ),
  _Template(
    "Неверный домен в строке {0}. Введите имя без https:// и пути.",
    "Invalid domain on line {0}. Enter the name without https:// or a path.",
  ),
  _Template(
    "Не удалось настроить защиту Xray (Windows {0}).",
    "Could not configure Xray protection (Windows {0}).",
  ),
  _Template(
    "Не удалось создать защиту Xray (Windows {0}).",
    "Could not create Xray process protection (Windows {0}).",
  ),
  _Template(
    "Старые правила будут удалены. Всего: {0}.",
    "Existing rules will be removed. Total: {0}.",
  ),
  _Template(
    "{0} · повторений: {1}\nПервое: {2} · последнее: {3}",
    "{0} · occurrences: {1}\nFirst: {2} · last: {3}",
  ),
  _Template(
    "Список заменён и сохранён. Всего: {0}.",
    "List replaced and saved. Total: {0}.",
  ),
  _Template(
    "Раздельное туннелирование · {0} правил",
    "Split tunneling · {0} rules",
  ),
  _Template(
    "Добавлено и сохранено: {0}. Всего: {1}.",
    "Added and saved: {0}. Total: {1}.",
  ),
  _Template(
    "В файле: {0}\nВ текущем списке: {1}",
    "In file: {0}\nIn current list: {1}",
  ),
  _Template("{0} правил", "{0} rules"),
  _Template(
    "{0} правил · включая поддомены",
    "{0} rules · including subdomains",
  ),
  _Template(
    "{0} · IPv4: {1}, IPv6: {2}, домены: {3}",
    "{0} · IPv4: {1}, IPv6: {2}, domains: {3}",
  ),
  _Template(
    "Защита процессов Windows: {0}.",
    "Windows process protection: {0}.",
  ),
  _Template("неожиданный код завершения {0}", "unexpected exit code {0}"),
  _Template("Неверный IP/CIDR в строке {0}.", "Invalid IP/CIDR on line {0}."),
  _Template("Настройки маршрутизации: {0}", "Routing settings: {0}"),
  _Template("Добавлено и сохранено: {0}.", "Added and saved: {0}."),
  _Template("Ручной прокси Windows: {0}.", "Windows manual proxy: {0}."),
  _Template("Другие возможные VPN: {0}.", "Other possible VPNs: {0}."),
  _Template("Ошибка сокета (код {0}).", "Socket error (code {0})."),
  _Template("Сохранено доменов: {0}.", "Domains saved: {0}."),
  _Template("Хранилище профилей: {0}", "Profile storage: {0}"),
  _Template("Локальная проверка: {0}", "Local check: {0}"),
  _Template("Последняя проверка: {0}", "Last check: {0}"),
  _Template("Сохранено правил: {0}.", "Rules saved: {0}."),
  _Template("Адаптер MoonRoad: {0}.", "MoonRoad adapter: {0}."),
  _Template("Защита процессов: {0}", "Process protection: {0}"),
  _Template("Новых: {0}. Всего: {1}.", "New: {0}. Total: {1}."),
  _Template("{0} из {1} присутствуют", "{0} of {1} present"),
  _Template("План маршрутов: {0}.", "Route plan: {0}."),
  _Template("Маршруты IPv4: {0}.", "IPv4 routes: {0}."),
  _Template("Маршруты IPv6: {0}.", "IPv6 routes: {0}."),
  _Template("Процесс Xray: {0}", "Xray process: {0}"),
  _Template("Последнее: {0}", "Last: {0}"),
  _Template("{0} · {1} правил", "{0} · {1} rules"),
  _Template("События: {0}", "Events: {0}"),
  _Template("Версия: {0}", "Version: {0}"),
  _Template("Первое: {0}", "First: {0}"),
  _Template("Время: {0}", "Time: {0}"),
  _Template("Версия {0}", "Version {0}"),
  _Template("Ядро: {0}", "Core: {0}"),
  _Template("Этап: {0}", "Stage: {0}"),
  _Template("{0} мс", "{0} ms"),
];
