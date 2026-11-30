import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/profile.dart';
import '../models/split_rules.dart';
import 'xray_config.dart';
import 'network_guard.dart';
import 'route_plan.dart';
import 'windows_process_guard.dart';
import 'xray_journal.dart';

abstract interface class NetworkEngine {
  Future<void> connect(MoonRoadProfile profile, {SplitRules? split});
  Future<void> disconnect();
}

class CoreException implements Exception {
  final String message;
  const CoreException(this.message);
  @override
  String toString() => message;
}

class WindowsXrayEngine implements NetworkEngine {
  Process? _process;
  bool _starting = false;
  bool _disposed = false;
  bool _stopping = false;
  void Function()? onUnexpectedExit;
  bool get running => _process != null;
  final Set<String> _diagnostics = <String>{};
  List<String> get diagnostics => List.unmodifiable(_diagnostics);
  XrayJournal _journal = XrayJournal();
  List<XrayEvent> get xrayEvents => _journal.events;
  NetworkSnapshot? _networkBefore;
  RoutePlan? _activePlan;
  Future<String> checkNetwork() async {
    final state = await NetworkSnapshot.read();
    final plan = _activePlan;
    final actual = <String>{};
    for (final prefix in state.ownRoutes) {
      try {
        actual.addAll(parseAddresses(prefix));
      } on FormatException {
        /* Ignore invalid entries. */
      }
    }
    String family(bool v6) {
      if (plan == null) return 'нет активного плана';
      final expected = plan.prefixes
          .where((p) => p.contains(':') == v6)
          .toList();
      if (expected.isEmpty) return 'не предусмотрены режимом';
      final count = expected
          .where(
            (p) => p == '::/0'
                ? state.ipv6
                : p == '0.0.0.0/0'
                ? state.ipv4
                : actual.contains(p),
          )
          .length;
      return '$count из ${expected.length} присутствуют';
    }

    return [
      'Защита процессов Windows: ${WindowsProcessGuard.active ? "активна" : "не активна"}.',
      'Адаптер MoonRoad: ${state.ownUp ? "активен" : "неактивен"}.',
      'Маршруты IPv4: ${family(false)}.',
      'Маршруты IPv6: ${family(true)}.',
      if (plan != null)
        'План маршрутов: ${plan.confirms(state.ownRoutes) ? "подтверждён" : "не подтверждён"}.',
      if (plan?.selective == true)
        'DNS: обычные настройки Windows; запросы могут идти напрямую.',
      if (plan?.selective == false) 'DNS: настроен режим полного перехвата TUN; фактический путь запросов не проверялся.',
      'Другие возможные VPN: ${state.conflicts.length}.',
      'Ручной прокси Windows: ${state.manualProxy ? "включён" : "выключен"}.',
      if (!running && state.residual)
        'Обнаружено остаточное состояние MoonRoad-TUN.',
    ].join('\n');
  }

  static File get executable =>
      File('${File(Platform.resolvedExecutable).parent.path}\\core\\xray.exe');
  static File get wintun => File('${executable.parent.path}\\wintun.dll');
  bool get available =>
      Platform.isWindows && executable.existsSync() && wintun.existsSync();

  static Future<ProcessResult> _powershell(String command) {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    return Process.run(
      '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', command],
      runInShell: false,
    ).timeout(const Duration(seconds: 12));
  }

  static Future<bool> _isElevated() async {
    final result = await _powershell(
      r"$p = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()); if ($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 0 } else { exit 1 }",
    );
    return result.exitCode == 0;
  }

  // Read-only, local OS checks; never contact a test host.
  static Future<bool> _tunReady(RoutePlan plan) async {
    final state = await NetworkSnapshot.read();
    return state.ownUp && plan.confirms(state.ownRoutes);
  }

  @override
  Future<void> connect(MoonRoadProfile profile, {SplitRules? split}) async {
    if (split?.emptyInclude == true) {
      throw const CoreException(
        'Список правил пуст. Добавьте IP или домены либо выключите раздельное туннелирование.',
      );
    }
    if (_starting || running || _disposed) {
      throw const CoreException('Ядро уже запущено или занято.');
    }
    if (!available) {
      throw const CoreException(
        'В сборке отсутствует xray.exe или wintun.dll.',
      );
    }
    if (!WindowsProcessGuard.active) {
      throw const CoreException(
        'Защита процессов Windows не активна. Перезапустите MoonRoad.',
      );
    }
    _starting = true;
    var stage = 'Подготовка ядра';
    _diagnostics.clear();
    final events = _diagnostics;
    final journal = _journal = XrayJournal();
    String coreVersion = 'не определена';
    String details(String message) {
      final messages = [...events, ...journal.events.map((e) => e.summary)];
      final suffix = messages.isEmpty
          ? ''
          : ' | События: ${messages.join("; ")}';
      return '$message | Этап: $stage | Версия: $coreVersion$suffix';
    }

    try {
      try {
        final result = await Process.run(
          executable.path,
          ['version'],
          workingDirectory: executable.parent.path,
          runInShell: false,
        ).timeout(const Duration(seconds: 5));
        final version = RegExp(r'Xray\s+(\d+\.\d+\.\d+)')
            .firstMatch(result.stdout.toString());
        if (version != null) coreVersion = version.group(1)!;
      } catch (_) {
        // Version reporting is optional.
      }
      stage = 'Проверка прав Windows';
      if (!await _isElevated()) {
        throw const CoreException(
          'Для TUN запустите MoonRoad от имени администратора.',
        );
      }
      stage = 'Проверка сетевых конфликтов';
      if (_networkBefore != null) await disconnect();
      NetworkSnapshot before;
      try {
        before = await NetworkSnapshot.read();
        if (before.residual) {
          stage = 'Восстановление предыдущего сеанса';
          // A terminated job releases the core; give Windows time to remove
          // its adapter and routes. Never delete an unverified adapter.
          for (var i = 0; i < 4 && before.residual; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            before = await NetworkSnapshot.read();
          }
          if (!before.residual) {
            events.add('Остаточное состояние предыдущего сеанса исчезло.');
          }
        }
      } catch (_) {
        throw const CoreException(
          'Не удалось проверить сетевые адаптеры и маршруты Windows. Подключение не начато.',
        );
      }
      if (before.residual) {
        throw const CoreException(
          'После ожидания MoonRoad-TUN всё ещё активен или остались маршруты. Возможен сеанс старой версии. Проверьте диагностику; чужие процессы и маршруты не изменены.',
        );
      }
      if (before.conflicts.isNotEmpty) {
        throw CoreException(
          'Обнаружен другой VPN или конфликтующий виртуальный адаптер: ${before.conflicts.join(", ")}. Отключите его и повторите подключение.',
        );
      }
      if (before.manualProxy) {
        events.add(
          'В Windows включён ручной прокси; он может изменить путь трафика браузера.',
        );
      }
      stage = 'Проверка параметров профиля';
      final plan = RoutePlan.fromRules(split);
      final config = buildXrayConfig(profile, split: split);
      _activePlan = plan;
      _networkBefore = before;
      stage = 'Запуск Xray';
      final p = await Process.start(
        executable.path,
        ['run', '-config', 'stdin:'],
        workingDirectory: executable.parent.path,
        runInShell: false,
      );
      if (_disposed) {
        p.kill();
        throw const CoreException('Приложение закрывается.');
      }
      _process = p;
      // Classify log output in memory, without storing or displaying raw lines.
      for (final pipe in [p.stdout, p.stderr]) {
        pipe
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen(
              (line) => journal.record(line),
              onError: (Object _) {
                events.add('ошибка чтения журнала');
              },
            );
      }
      unawaited(
        p.exitCode.then((code) {
          if (!_stopping) events.add('неожиданный код завершения $code');
          if (identical(_process, p)) {
            _process = null;
            if (!_stopping && !_starting) onUnexpectedExit?.call();
          }
        }),
      );
      if (!WindowsProcessGuard.protects(p.pid)) {
        throw const CoreException(
          'Xray не включён в защиту процессов Windows. Туннель не запущен.',
        );
      }
      p.stdin.write(jsonEncode(config));
      await p.stdin.close().timeout(const Duration(seconds: 5));
      stage = 'Ожидание TUN и выбранных маршрутов';
      var ready = false;
      final timer = Stopwatch()..start();
      while (timer.elapsed < const Duration(seconds: 35) &&
          identical(_process, p)) {
        if (await _tunReady(plan)) {
          ready = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (!ready || !identical(_process, p)) {
        throw const CoreException(
          'Не удалось подтвердить локальный адаптер и маршрут TUN.',
        );
      }
      // Local readiness only; remote transfer is not asserted.
    } on FormatException {
      await disconnect();
      rethrow;
    } catch (error) {
      String message;
      if (error is CoreException) {
        message = error.message;
      } else if (error is TimeoutException) {
        message = 'Превышено время ожидания.';
      } else if (error is SocketException) {
        final code = error.osError?.errorCode;
        message = 'Ошибка сокета${code == null ? "" : " (код $code)"}.';
      } else if (error is ProcessException) {
        message = 'Не удалось запустить процесс Xray.';
      } else {
        message = 'Неожиданная ошибка сетевого модуля.';
      }
      final report = details(message);
      try {
        await disconnect();
      } on CoreException catch (cleanup) {
        throw CoreException('$report | ${cleanup.message}');
      }
      throw CoreException(report);
    } finally {
      _starting = false;
    }
  }

  @override
  Future<void> disconnect() async {
    final p = _process;
    if (p != null) {
      _stopping = true;
      try {
        p.kill();
        await p.exitCode.timeout(const Duration(seconds: 4));
        if (identical(_process, p)) _process = null;
      } on TimeoutException {
        throw const CoreException(
          'Не удалось остановить ядро. Повторите отключение.',
        );
      } finally {
        _stopping = false;
      }
    }
    // Verify own adapter and main routes, compare physical DNS/routes.
    // Never reset third-party adapters, DNS, routes or firewall globally.
    final before = _networkBefore;
    if (Platform.isWindows && before != null) {
      try {
        NetworkSnapshot after = await NetworkSnapshot.read();
        for (var i = 0; i < 4 && after.residual; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          after = await NetworkSnapshot.read();
        }
        if (after.residual) {
          _diagnostics.add('После остановки осталось состояние MoonRoad-TUN.');
          throw const CoreException(
            'Адаптер или маршруты MoonRoad-TUN остались. Проверьте диагностику; при необходимости перезагрузите Windows.',
          );
        }
        _networkBefore = null;
        _activePlan = null;
        final changes = after.changesFrom(before);
        _diagnostics.add(
          'Адаптер MoonRoad и его управляемые маршруты не активны.',
        );
        if (changes.isEmpty) {
          _diagnostics.add(
            'DNS и основные маршруты активных физических адаптеров совпадают с исходными.',
          );
        } else {
          _diagnostics.addAll(changes);
          _diagnostics.add(
            'Автоматический сброс не выполнен: изменения могли быть вызваны Windows или DHCP.',
          );
        }
      } on CoreException {
        rethrow;
      } catch (_) {
        _diagnostics.add(
          'Не удалось проверить состояние сети после остановки.',
        );
        throw const CoreException(
          'Ядро остановлено, но проверка восстановления сети не удалась.',
        );
      }
    }
  }

  void dispose() {
    _disposed = true;
    onUnexpectedExit = null;
    _process?.kill();
  }
}
