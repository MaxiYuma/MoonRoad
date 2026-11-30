import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/profile.dart';
import '../models/split_rules.dart';
import '../services/tun_metrics.dart';
import 'network_engine.dart';
import 'network_guard.dart';
import 'xray_config.dart';

/// Windows service adapter. Never falls back to the privileged desktop engine.
class WindowsServiceEngine extends WindowsXrayEngine {
  static bool get enabled => Platform.isWindows;
  static final bridge = File(
    '${File(Platform.resolvedExecutable).parent.path}\\MoonRoad.Service.DesktopBridge.exe',
  );
  String _status = 'UNKNOWN';
  bool _matched = false;
  bool _operating = false;
  bool _closed = false;
  Future<void>? _refreshing;
  Timer? _timer;
  void Function()? onStateChanged;
  final List<String> _serviceDiagnostics = [];

  @override
  bool get available => Platform.isWindows && bridge.existsSync();
  @override
  bool get running => _status == 'CONNECTED' && _matched;
  bool get _disconnected =>
      _status == 'DISCONNECTED' || _status == 'DISCONNECTED CHANGED';
  bool get needsAttention => !_disconnected && !running;
  bool get needsDisconnect => _status == 'CONNECTED';
  String get serviceStatus => _status;
  // Presentation only: an unmatched session is not a confirmed connection.
  String get connectionStatusLabel => switch (_status) {
    'CONNECTED' => running ? 'Подключено' : 'Состояние не подтверждено',
    'DISCONNECTED' || 'DISCONNECTED CHANGED' => 'Не подключено',
    'CONNECTING' => 'Подключение…',
    'DISCONNECTING' => 'Отключение…',
    'ERROR' => 'Ошибка подключения',
    _ => 'Состояние не определено',
  };
  String get attentionMessage => switch (_status) {
    'ERROR' => 'Восстановление сети не подтверждено. Выполняется повторная проверка.',
    'CONNECTED' => 'Обнаружен неизвестный сеанс VPN. Сначала отключите его.',
    'CONNECTING' || 'DISCONNECTING' => 'Операция VPN выполняется.',
    _ => 'Не удалось определить состояние подключения. Проверьте диагностику.',
  };
  @override
  List<String> get diagnostics => List.unmodifiable(_serviceDiagnostics);

  void _recordDiagnostic(String message) {
    if (_serviceDiagnostics.isNotEmpty &&
        _serviceDiagnostics.last == message) return;
    if (_serviceDiagnostics.length >= 64) _serviceDiagnostics.removeAt(0);
    _serviceDiagnostics.add(message);
  }

  Future<String> _request(Uint8List bytes) async {
    if (!available) {
      _recordDiagnostic('IPC: клиент отсутствует.');
      throw const CoreException('Сетевой компонент отсутствует. Переустановите MoonRoad.');
    }
    Process? child;
    try {
      final p = await Process.start(bridge.path, const [], runInShell: false);
      child = p;
      final output = p.stdout.transform(ascii.decoder).join();
      // Consume stderr, but never expose raw output or profile data.
      final errors = p.stderr.drain<void>().then<Object?>((_) => null);
      p.stdin.add(bytes);
      await p.stdin.close().timeout(const Duration(seconds: 5));
      final result = await Future.wait<Object?>([p.exitCode, output, errors])
          .timeout(const Duration(seconds: 85));
      final reply = result[1] as String;
      if (result[0] != 0 || reply.length > 64 ||
          !RegExp(r'^(OK [A-Z0-9 ]+|ERR [A-Z0-9 ]+)\n$').hasMatch(reply)) {
        throw const CoreException('Не удалось связаться с сетевым ядром.');
      }
      return reply.trimRight();
    } catch (_) {
      _recordDiagnostic('IPC: обмен данными не выполнен.');
      throw const CoreException('Не удалось связаться с сетевым ядром.');
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      child?.kill();
    }
  }

  Future<String> _command(String command) => _request(Uint8List.fromList(ascii.encode('$command 1\n')));
  void _expect(String reply, String expected) {
    if (reply == expected) return;
    _recordDiagnostic(reply.startsWith('ERR ') ? reply : 'IPC: неожиданный ответ.');
    if (reply == 'ERR LIVE 5') {
      throw const CoreException('Доступ к сетевому ядру запрещён.');
    }
    if (reply == 'ERR LIVE 13') {
      throw const CoreException('Профиль или правила не прошли проверку.');
    }
    if (reply == 'ERR LIVE 1460') {
      throw const CoreException('Превышено время ожидания подключения.');
    }
    if (reply == 'ERR LIVE 1237') {
      throw const CoreException('Сетевые настройки Windows изменились. Восстановление не подтверждено.');
    }
    if (reply == 'ERR LIVE 170') {
      throw const CoreException('Восстановление сети не подтверждено. Проверьте диагностику.');
    }
    throw const CoreException('Не удалось выполнить операцию VPN. Проверьте диагностику.');
  }

  Future<void> _readStatus() async {
    try {
      final reply = await _command('STATUS');
      const prefix = 'OK STATUS 1 ';
      if (!reply.startsWith(prefix)) throw StateError('status');
      final status = reply.substring(prefix.length);
      if (!const ['DISCONNECTED', 'DISCONNECTED CHANGED', 'CONNECTING', 'CONNECTED', 'DISCONNECTING', 'ERROR'].contains(status)) {
        throw StateError('status');
      }
      _status = status;
      if (status != 'CONNECTED') _matched = false;
      if (status == 'DISCONNECTED CHANGED') {
        _recordDiagnostic('Ресурсы туннеля MoonRoad освобождены. Сетевые настройки Windows изменились; причина не установлена.');
      }
    } catch (_) {
      _status = 'UNKNOWN';
      _matched = false;
    }
  }

  Future<void> refresh() async {
    if (_operating || _closed) return;
    final previous = _refreshing;
    if (previous != null) {
      await previous;
      return;
    }
    final old = _status;
    final oldRunning = running;
    final work = _readStatus();
    _refreshing = work;
    try {
      await work;
      if (!_closed && (old != _status || oldRunning != running)) onStateChanged?.call();
    } finally {
      _refreshing = null;
    }
  }

  void startMonitoring() {
    unawaited(refresh());
    _timer ??= Timer.periodic(const Duration(seconds: 3), (_) => unawaited(refresh()));
  }

  @override
  Future<void> connect(MoonRoadProfile profile, {SplitRules? split}) async {
    if (_operating || _closed) throw const CoreException('Операция VPN выполняется.');
    if (split?.emptyInclude == true) {
      throw const CoreException('Список выбранных правил пуст.');
    }
    final payload = encodeServiceProfile(profile, split: split);
    _operating = true;
    _serviceDiagnostics.clear();
    var claimed = false;
    try {
      final pending = _refreshing;
      if (pending != null) await pending;
      await _readStatus();
      if (!_disconnected) throw CoreException(attentionMessage);
      final before = await NetworkSnapshot.read();
      if (before.residual) throw const CoreException('Обнаружены остатки предыдущего VPN-подключения.');
      if (before.conflicts.isNotEmpty) {
        throw CoreException('Обнаружен другой VPN или конфликтующий виртуальный адаптер: ${before.conflicts.join(", ")}. Отключите его и повторите подключение.');
      }
      _expect(await _command('READY'), 'OK READY 1');
      _expect(await _command('CLAIM'), 'OK CLAIM 1');
      claimed = true;
      _expect(await _request(payload), 'OK CONNECT 1');
      await _readStatus();
      if (_status != 'CONNECTED') throw CoreException(attentionMessage);
      _expect(await _command('OWNER'), 'OK OWNER 1 SELF');
      _matched = true;
    } catch (_) {
      await _readStatus();
      if (claimed && _disconnected) {
        try { await _command('RELEASE'); } catch (_) { /* reservation expires */ }
      }
      rethrow;
    } finally {
      payload.fillRange(0, payload.length, 0);
      _operating = false;
    }
  }

  @override
  Future<void> disconnect() async {
    if (_operating || _closed) throw const CoreException('Операция VPN выполняется.');
    _operating = true;
    try {
      final pending = _refreshing;
      if (pending != null) await pending;
      await _readStatus();
      if (_disconnected) return;
      if (_status != 'CONNECTED') throw CoreException(attentionMessage);
      _expect(await _command('OWNER'), 'OK OWNER 1 SELF');
      _expect(await _command('DISCONNECT'), 'OK DISCONNECT 1');
      await _readStatus();
      if (!_disconnected) throw CoreException(attentionMessage);
    } catch (_) {
      await _readStatus();
      // The service may finish cleanup while the IPC request is failing.
      // Accept only an authenticated, explicitly disconnected status.
      if (!_disconnected) rethrow;
    } finally {
      _operating = false;
    }
  }

  Future<AdapterCounters?> readTraffic() async {
    if (!running || _operating || _closed) return null;
    try {
      final reply = await _command('TRAFFIC');
      final match = RegExp(r'^OK TRAFFIC 1 ([0-9]+) ([0-9]+)$').firstMatch(reply);
      if (match == null || !running || _operating || _closed) return null;
      final rx = int.tryParse(match.group(1)!);
      final tx = int.tryParse(match.group(2)!);
      if (rx == null || tx == null || rx < 0 || tx < 0) return null;
      return AdapterCounters(rx, tx);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> checkNetwork() async {
    await refresh();
    final state = await NetworkSnapshot.read();
    return 'Состояние подключения: $connectionStatusLabel\n'
        'Адаптер MoonRoad-TUN: ${state.ownUp ? 'активен' : 'неактивен'}\n'
        'Маршрут IPv4 по умолчанию: ${state.ipv4}\n'
        'Маршрут IPv6 по умолчанию: ${state.ipv6}\n'
        'Другие возможные VPN: ${state.conflicts.length}.';
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    onStateChanged = null;
    super.dispose();
  }
}

/// Same bounded little-endian wire format as profile_wire.cpp and provisioning.
/// No URI, profile label or executable path is sent to the service.
Uint8List encodeServiceProfile(MoonRoadProfile profile, {SplitRules? split}) {
  const invalid = FormatException('Неподдерживаемый профиль.');
  final uri = Uri.parse(profile.link);
  if (uri.path.isNotEmpty && uri.path != '/') throw invalid;
  final all = uri.queryParametersAll;
  if (all.values.any((values) => values.length != 1)) throw invalid;
  // Reuse the desktop profile validation, then encode only typed fields.
  buildXrayConfig(profile, split: split);
  final active = split?.enabled == true;
  final q = uri.queryParameters;
  String field(String key, [String fallback = '']) => q[key] ?? fallback;
  final fields = [profile.host, uri.userInfo, field('security'), field('type', 'tcp'),
    field('flow'), field('sni'), field('fp'), field('pbk'), field('sid'), field('spx'),
    field('path'), field('host'), field('mode'), active ? split!.mode.name : 'full'];
  const limits = [253, 36, 7, 5, 16, 253, 16, 43, 16, 2048, 2048, 253, 16, 7];
  final builder = BytesBuilder(copy: false);
  void u32(int value) {
    final bytes = ByteData(4)..setUint32(0, value, Endian.little);
    builder.add(bytes.buffer.asUint8List());
  }
  void string(String value, int limit) {
    if (value.length > limit || value.codeUnits.any((c) => c < 33 || c > 126)) throw invalid;
    u32(value.length);
    builder.add(ascii.encode(value));
  }
  builder.add(ascii.encode('PROFILE 1\n'));
  u32(profile.port);
  for (var i = 0; i < fields.length; i++) { string(fields[i], limits[i]); }
  final alpn = field('alpn').isEmpty ? <String>[] : field('alpn').split(',');
  if (alpn.length > 8) throw invalid;
  u32(alpn.length);
  for (final value in alpn) { string(value, 64); }
  void list(List<String> values, int limit) {
    if (values.length > maxSplitRules) throw invalid;
    u32(values.length);
    for (final value in values) { string(value, limit); }
  }
  list(active ? split!.addresses : const <String>[], 49);
  list(active ? split!.domains : const <String>[], 253);
  final bytes = builder.takeBytes();
  if (bytes.length > 3 * 1024 * 1024) { bytes.fillRange(0, bytes.length, 0); throw invalid; }
  return bytes;
}
