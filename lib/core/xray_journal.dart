/// Local, bounded-by-category diagnostics. Never retains raw Xray output,
/// destinations, credentials, or other arbitrary text from the core.
class XrayEvent {
  final String category;
  final String level;
  final DateTime firstSeen;
  final DateTime lastSeen;
  final int count;
  const XrayEvent(
    this.category,
    this.level,
    this.firstSeen,
    this.lastSeen,
    this.count,
  );

  String get summary => '$category · $level · $count';
  String get details =>
      '$summary\nПервое: ${firstSeen.toLocal().toIso8601String()}\nПоследнее: ${lastSeen.toLocal().toIso8601String()}';
}

class XrayJournal {
  final Map<String, XrayEvent> _events = {};
  List<XrayEvent> get events => List.unmodifiable(
    _events.values.toList()..sort((a, b) => b.lastSeen.compareTo(a.lastSeen)),
  );

  void record(String line, {DateTime? at}) {
    final s = line.toLowerCase();
    // Match the conventional Xray log header, not arbitrary message contents.
    final levelMatch = RegExp(
      r'^\s*(?:\d{4}/\d{2}/\d{2}\s+\d{2}:\d{2}:\d{2}(?:\.\d+)?\s+)?\[(warning|error)\]',
    ).firstMatch(s);
    final level = switch (levelMatch?.group(1)) {
      'error' => 'Ошибка Xray',
      'warning' => 'Предупреждение Xray',
      _ => 'Сообщение Xray',
    };
    final category = _category(s, levelMatch != null);
    if (category == null) return;
    final now = at ?? DateTime.now();
    final key = '$category/$level';
    final previous = _events[key];
    _events[key] = XrayEvent(
      category,
      level,
      previous?.firstSeen ?? now,
      now,
      (previous?.count ?? 0) + 1,
    );
  }

  static String? _category(String s, bool marked) {
    if (s.contains('failed to load config') ||
        s.contains('failed to build config')) {
      return 'Ошибка конфигурации';
    }
    if (s.contains('access is denied') || s.contains('access denied')) {
      return 'Отказ в доступе Windows';
    }
    if (s.contains('wfp') && (s.contains('fail') || s.contains('error'))) {
      return 'Сбой фильтра WFP';
    }
    if (s.contains('no such host') ||
        (s.contains('dns') && (s.contains('fail') || s.contains('error')))) {
      return 'Проблема DNS';
    }
    if (s.contains('no route to host') || s.contains('network is unreachable')) {
      return 'Сеть или маршрут недоступны';
    }
    if (s.contains('route') && (s.contains('fail') || s.contains('error'))) {
      return 'Сообщение о маршрутизации';
    }
    if (s.contains('failed to verify') ||
        s.contains('certificate') ||
        s.contains('invalid connection') ||
        s.contains('reality:')) {
      return 'Сообщение REALITY/TLS';
    }
    if (s.contains('connection refused')) return 'Соединение отклонено';
    if (s.contains('connection reset')) return 'Соединение сброшено';
    if (s.contains('timeout') || s.contains('deadline exceeded')) {
      return 'Превышено время ожидания';
    }
    if (s.contains('wintun') || s.contains('[tun]') || s.contains('proxy/tun')) {
      return 'Сообщение TUN';
    }
    // "failed to find" alone is not evidence of a DNS or resource failure.
    if (marked || s.contains('failed to find') || s.contains('failed to build')) {
      return 'Причина не классифицирована';
    }
    return null;
  }
}
