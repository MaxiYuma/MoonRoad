// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
// Presentation only. Never use these strings to make network decisions.
class DiagnosticPresentation {
  static bool technicalMode(List<String> args) =>
      args.length == 1 &&
      (args.single == '--diagnostics' ||
          args.single == '--validate-network-engine');

  static final _timing = RegExp(
    r'^OK TIMING 1 \d+ \d+ \d+ \d+ (\d+)$',
  );
  static final _recovery = RegExp(
    r'^Последняя ошибка Windows: (\d+); маска причины: (\d+)\.$',
  );
  static final _route = RegExp(
    r'^(Маршрут IPv[46] по умолчанию: )(true|false)$',
  );
  static final _perf = RegExp(
    r'^PERF (CONNECT|DISCONNECT) ms STAGE=([A-Z_]+)(?: |$)',
  );

  static String _error(String line) => switch (line) {
    'ERR LIVE 5' => 'Доступ к сетевому ядру запрещён.',
    'ERR LIVE 13' || 'ERR CONFIG' => 'Профиль или правила не прошли проверку.',
    'ERR LIVE 52' => 'Windows обнаружила конфликт сетевого адаптера. Проверьте диагностику и повторите подключение.',
    'ERR LIVE 1460' => 'Превышено время ожидания подключения.',
    'ERR LIVE 1237' => 'Сетевые настройки Windows изменились. Восстановление не подтверждено.',
    'ERR LIVE 170' => 'Восстановление сети не подтверждено. Проверьте диагностику.',
    'ERR RETIRED' => 'VPN отключён. Windows ещё освобождает запись сетевого адаптера. Повторите подключение чуть позже.',
    'ERR BUSY' => 'Операция VPN выполняется.',
    'ERR OWNER' => 'Служба отклонила запрос управления VPN.',
    'ERR GUARD CONFLICT' => 'Обнаружен другой VPN или конфликтующий виртуальный адаптер. Отключите его и повторите подключение.',
    'ERR GUARD RESIDUAL' => 'Обнаружено остаточное состояние MoonRoad-TUN.',
    _ => 'Не удалось выполнить операцию VPN. Проверьте диагностику.',
  };

  static String? _event(String line) {
    final perf = _perf.firstMatch(line);
    if (perf != null) {
      if (perf.group(2) == 'DONE') return null;
      return perf.group(1) == 'CONNECT'
          ? 'Попытка подключения не завершена.'
          : 'Попытка отключения не завершена.';
    }
    if (line.startsWith('PERF ')) return 'Измерение сетевой операции не завершено.';
    if (line.startsWith('ERR ')) return _error(line);
    if (line.startsWith('OK ')) return null;
    return switch (line) {
      'IPC: клиент отсутствует.' => 'Сетевой компонент отсутствует. Переустановите MoonRoad.',
      'IPC: обмен данными не выполнен.' ||
      'IPC: неожиданный ответ.' => 'Не удалось связаться с сетевым ядром.',
      'VPN: повторная попытка после конфликта адаптера.' =>
        'Повторное подключение после конфликта адаптера.',
      'VPN: повторная попытка выполнена.' => 'Повторное подключение выполнено.',
      _ => line,
    };
  }

  static List<String> events(Iterable<String> raw, {required bool technical}) {
    if (technical) return List.unmodifiable(raw);
    final visible = <String>{};
    for (final entry in raw) {
      final line = _event(entry);
      if (line != null && line.isNotEmpty) visible.add(line);
    }
    return List.unmodifiable(visible);
  }

  // Preserve the original report for export, and preserve nonzero error
  // evidence as a historical warning (not a claim about current state).
  static String report(String raw, {required bool technical}) {
    if (technical) return raw;
    final lines = <String>[];
    for (final original in raw.split('\n')) {
      final line = original.trim();
      if (line.isEmpty) continue;
      final route = _route.firstMatch(line);
      if (route != null) {
        final status = route.group(2) == 'true' ? 'присутствует' : 'отсутствует';
        lines.add('${route.group(1)}$status');
        continue;
      }
      final timing = _timing.firstMatch(line);
      if (timing != null) {
        if (timing.group(1) != '0') {
          final message = _error('ERR LIVE ${timing.group(1)}');
          lines.add('Последняя попытка запуска: $message');
        }
        continue;
      }
      final recovery = _recovery.firstMatch(line);
      if (recovery != null) {
        if (recovery.group(1) != '0' || recovery.group(2) != '0') {
          lines.add('При последнем восстановлении сети возникала ошибка. Подробности доступны в скопированной диагностике.');
        }
        continue;
      }
      if (line.startsWith('Отключение (мс):') ||
          line == 'Отчёт об отключении ещё не сформирован.') {
        continue;
      }
      // Do not suppress a malformed recovery error or unknown timing format
      // as if it were evidence of success.
      if (line.startsWith('Последняя ошибка Windows:') ||
          (line.startsWith('OK TIMING ') && line != 'OK TIMING 1 NONE')) {
        lines.add('Не удалось интерпретировать технический отчёт. Подробности доступны в скопированной диагностике.');
        continue;
      }
      final visible = _event(line);
      if (visible != null) lines.add(visible);
    }
    return lines.join('\n');
  }
}
