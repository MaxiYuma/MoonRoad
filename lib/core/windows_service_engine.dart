import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/profile.dart';
import '../models/split_rules.dart';
import '../services/tun_metrics.dart';
import 'network_engine.dart';
import 'network_performance.dart';
import 'identity_retry.dart';
import 'disconnect_confirmation.dart';
import 'ready_wait.dart';
import 'windows_process_guard.dart';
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
  bool _potentialSession = false;
  bool _operating = false;
  bool _closed = false;
  bool _waitingForReady = false;
  bool _cancelReady = false;
  bool get waitingForReady => _waitingForReady && !_cancelReady;

  // Cancellation is only available before CLAIM/CONNECT. It cannot abandon
  // an in-flight privileged operation or reverse a confirmed connection.
  void cancelReadyWait() {
    if (!_waitingForReady) return;
    _cancelReady = true;
    if (!_closed) onStateChanged?.call();
  }
  Future<void>? _refreshing;
  Timer? _timer;
  void Function()? onStateChanged;
  final List<String> _serviceDiagnostics = [];
  int _identityRetries = 0;
  int get identityRetries => _identityRetries;
  NetworkPerformance? _lastConnect;
  NetworkPerformance? _lastDisconnect;
  NetworkPerformance? get lastConnectPerformance => _lastConnect;
  NetworkPerformance? get lastDisconnectPerformance => _lastDisconnect;
  List<String> get performanceDiagnostics => [
    if (_lastConnect != null) _lastConnect!.journal,
    if (_lastDisconnect != null) _lastDisconnect!.journal,
  ];

  @override
  bool get available => Platform.isWindows && bridge.existsSync();
  @override
  bool get running => _status == 'CONNECTED' && _matched;
  bool get _disconnected =>
      _status == 'DISCONNECTED' || _status == 'DISCONNECTED CHANGED';
  bool get needsAttention => !_disconnected && !running;
  bool get needsDisconnect => _status == 'CONNECTED' || _status == 'ERROR';
  String get serviceStatus => _status;
  bool get serviceMissing => _status == 'MISSING';
  bool get uncertainWithoutSession => _status == 'UNKNOWN' && !_potentialSession;
  // Recheck the SCM before accepting offline edits or UI-only exit.
  bool get offlineEditingAvailable => serviceMissing && !_potentialSession;
  bool get canEditOffline => offlineEditingAvailable &&
      WindowsProcessGuard.moonRoadServiceMissing();
  // Presentation only: an unmatched session is not a confirmed connection.
  String get connectionStatusLabel => switch (_status) {
    'CONNECTED' => running ? 'Подключено' : 'Состояние не подтверждено',
    'DISCONNECTED' || 'DISCONNECTED CHANGED' => 'Не подключено',
    'CONNECTING' => 'Подключение…',
    'DISCONNECTING' => 'Отключение…',
    'ERROR' => 'Ошибка подключения',
    'MISSING' => 'Служба не установлена',
    _ => 'Состояние не определено',
  };
  String get attentionMessage => switch (_status) {
    'MISSING' => 'Профили доступны, но для VPN необходимо установить службу MoonRoad.',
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

  Future<String> _request(Uint8List bytes, {Duration timeout = const Duration(seconds: 85)}) async {
    if (!available) {
      _recordDiagnostic('IPC: клиент отсутствует.');
      throw const CoreException('Сетевой компонент отсутствует. Переустановите MoonRoad.');
    }
    Process? child;
    final clock = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - clock.elapsed;
      if (left <= Duration.zero) throw TimeoutException('IPC deadline');
      return left;
    }
    try {
      final p = await Process.start(bridge.path, const [], runInShell: false);
      child = p;
      final output = p.stdout.transform(ascii.decoder).join();
      // Consume stderr, but never expose raw output or profile data.
      final errors = p.stderr.drain<void>().then<Object?>((_) => null);
      p.stdin.add(bytes);
      final inputBudget = remaining();
      await p.stdin.close().timeout(inputBudget < const Duration(seconds: 5)
          ? inputBudget : const Duration(seconds: 5));
      final result = await Future.wait<Object?>([p.exitCode, output, errors])
          .timeout(remaining());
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

  Future<String> _command(String command, {Duration timeout = const Duration(seconds: 85)}) =>
      _request(Uint8List.fromList(ascii.encode('$command 1\n')), timeout: timeout);
  // An accepted ticket is not success. Poll only that ticket; never retry a
  // mutating request after an ambiguous acknowledgement or transport failure.
  Future<String> _operation(Uint8List bytes, {required Duration timeout,
      void Function()? onTerminal}) async {
    final clock = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - clock.elapsed;
      if (left <= Duration.zero) throw TimeoutException('Service operation deadline');
      return left;
    }
    final ack = await _request(bytes, timeout: remaining());
    final match = RegExp(r'^OK START 1 ([1-9][0-9]{0,19})$').firstMatch(ack);
    if (match == null) {
      if (ack.startsWith('ERR ')) return ack;
      throw const CoreException('Не удалось подтвердить запуск операции VPN.');
    }
    final ticket = match.group(1)!;
    while (true) {
      final left = remaining();
      final reply = await _request(Uint8List.fromList(ascii.encode('RESULT 1 $ticket\n')), timeout: left);
      if (reply != 'OK PENDING 1') {
        onTerminal?.call();
        return reply;
      }
      final delay = remaining();
      await Future<void>.delayed(delay < const Duration(milliseconds: 200)
          ? delay : const Duration(milliseconds: 200));
    }
  }
  void _expect(String reply, String expected) {
    if (reply == expected) return;
    _recordDiagnostic(reply.startsWith('ERR ') ? reply : 'IPC: неожиданный ответ.');
    if (reply == 'ERR LIVE 5') {
      throw const CoreException('Доступ к сетевому ядру запрещён.');
    }
    if (reply == 'ERR LIVE 13') {
      throw const CoreException('Профиль или правила не прошли проверку.');
    }
    if (reply == 'ERR LIVE 52') {
      throw const CoreException('Windows обнаружила конфликт сетевого адаптера. Проверьте диагностику и повторите подключение.');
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
    if (reply == 'ERR RETIRED' && expected == 'OK READY 1') {
      throw const CoreException('VPN отключён. Windows ещё освобождает запись сетевого адаптера. Повторите подключение чуть позже.');
    }
    throw const CoreException('Не удалось выполнить операцию VPN. Проверьте диагностику.');
  }

  Future<void> _readStatus({Duration timeout = const Duration(seconds: 85)}) async {
    if (WindowsProcessGuard.moonRoadServiceMissing()) {
      _status = _potentialSession ? 'UNKNOWN' : 'MISSING';
      _matched = false;
      return;
    }
    try {
      final reply = await _command('STATUS', timeout: timeout);
      const prefix = 'OK STATUS 1 ';
      if (!reply.startsWith(prefix)) throw StateError('status');
      final status = reply.substring(prefix.length);
      if (!const ['DISCONNECTED', 'DISCONNECTED CHANGED', 'CONNECTING', 'CONNECTED', 'DISCONNECTING', 'ERROR'].contains(status)) {
        throw StateError('status');
      }
      _status = status;
      _potentialSession = !_disconnected;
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
    final work = _readStatus(timeout: const Duration(seconds: 8));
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
    var payload = encodeServiceProfile(profile, split: split);
    _operating = true;
    _cancelReady = false;
    _serviceDiagnostics.clear();
    var claimed = false;
    final performance = Stopwatch()..start();
    var statusMs = 0, guardMs = 0, readyMs = 0, launchMs = 0, confirmMs = 0;
    var stage = 'STATUS';
    try {
      final pending = _refreshing;
      if (pending != null) await pending;
      await _readStatus();
      statusMs = performance.elapsedMilliseconds;
      if (!_disconnected) throw CoreException(attentionMessage);
      Future<void> checkNetworkBeforeConnect() async {
        stage = 'GUARD';
        final start = performance.elapsedMilliseconds;
        try {
          String? native;
          try {
            native = await _command('GUARD', timeout: const Duration(seconds: 3));
          } catch (_) { /* A missing or older native bridge uses the legacy read-only guard. */ }
          if (native == 'OK GUARD 1') return;
          if (native == 'ERR GUARD RESIDUAL') {
            throw const CoreException('Обнаружены остатки предыдущего VPN-подключения.');
          }
          // On native conflict, keep the full existing message when possible.
          // An ambiguous native result never clears a known conflict.
          final before = await NetworkSnapshot.read(connectOnly: true);
          if (before.residual) throw const CoreException('Обнаружены остатки предыдущего VPN-подключения.');
          if (before.conflicts.isNotEmpty) {
            throw CoreException('Обнаружен другой VPN или конфликтующий виртуальный адаптер: ${before.conflicts.join(", ")}. Отключите его и повторите подключение.');
          }
          if (native == 'ERR GUARD CONFLICT') {
            throw const CoreException('Обнаружен другой VPN или конфликтующий виртуальный адаптер. Отключите его и повторите подключение.');
          }
        } finally {
          guardMs += performance.elapsedMilliseconds - start;
        }
      }
      await checkNetworkBeforeConnect();
      stage = 'READY';
      final readyStart = performance.elapsedMilliseconds;
      final ready = await waitForServiceReady(
        request: (timeout) => _command('READY', timeout: timeout),
        cancelled: () => _closed || _cancelReady,
        onWaiting: () {
          _waitingForReady = true;
          if (!_closed) onStateChanged?.call();
        },
      );
      readyMs = performance.elapsedMilliseconds - readyStart;
      if (ready == null || _closed || _cancelReady) { stage = 'CANCELLED'; return; }
      _expect(ready, 'OK READY 1');
      if (_waitingForReady) {
        // Another VPN may have appeared while Windows released the row.
        await checkNetworkBeforeConnect();
        if (_closed || _cancelReady) { stage = 'CANCELLED'; return; }
      }
      _waitingForReady = false;
      if (!_closed) onStateChanged?.call();
      stage = 'PROFILE';
      final launchStart = performance.elapsedMilliseconds;
      try {
        var terminal = false;
        Future<String> attempt() async {
          terminal = false;
          _expect(await _command('CLAIM'), 'OK CLAIM 1');
          claimed = true;
          _potentialSession = true;
          payload[8] = 50; // PROFILE 2: asynchronous, same typed payload.
          return _operation(payload, timeout: const Duration(seconds: 85),
              onTerminal: () { terminal = true; });
        }
        var reply = await attempt();
        // The first IPC consumes and zeros the typed bytes. Never reuse them.
        // Only a completed ERR LIVE 52 may take this bounded branch, and only
        // after new clean ownership, network and readiness evidence.
        if (reply == 'ERR LIVE 52' && terminal) {
          _recordDiagnostic('ERR LIVE 52');
          final retry = await canRetryIdentityConflict(
            reply: reply, terminal: terminal, alreadyRetried: false,
            cancelled: () => _closed || _cancelReady,
            disconnected: () async {
              await _readStatus(timeout: const Duration(seconds: 3));
              return _disconnected;
            },
            request: (command) => _command(command, timeout: const Duration(seconds: 3)),
          );
          if (retry && !_closed && !_cancelReady) {
            // No outstanding reservation after OWNER FREE. CLAIM must succeed
            // again and the service performs its own fresh preflight.
            claimed = false;
            _recordDiagnostic('VPN: повторная попытка после конфликта адаптера.');
            payload.fillRange(0, payload.length, 0);
            payload = encodeServiceProfile(profile, split: split);
            _identityRetries++;
            reply = await attempt();
            if (reply == 'OK CONNECT 1') {
              _recordDiagnostic('VPN: повторная попытка выполнена.');
            }
          }
        }
        _expect(reply, 'OK CONNECT 1');
      } finally {
        // Retain the elapsed launch time on failure too, rather than PROFILE=0.
        launchMs = performance.elapsedMilliseconds - launchStart;
      }
      stage = 'CONFIRM';
      final confirmStart = performance.elapsedMilliseconds;
      await _readStatus();
      if (_status != 'CONNECTED') throw CoreException(attentionMessage);
      _expect(await _command('OWNER'), 'OK OWNER 1 SELF');
      _matched = true;
      confirmMs = performance.elapsedMilliseconds - confirmStart;
      stage = 'DONE';
    } catch (_) {
      await _readStatus();
      if (claimed && _disconnected) {
        try { await _command('RELEASE'); } catch (_) { /* reservation expires */ }
      }
      rethrow;
    } finally {
      final sample = NetworkPerformance('CONNECT', stage,
          performance.elapsedMilliseconds, {
        'STATUS': statusMs, 'GUARD': guardMs, 'READY': readyMs,
        'PROFILE': launchMs, 'CONFIRM': confirmMs,
      });
      if (sample.completed) {
        _lastConnect = sample;
      } else if (stage != 'CANCELLED') {
        _recordDiagnostic(sample.journal);
      }
      payload.fillRange(0, payload.length, 0);
      _waitingForReady = false;
      _cancelReady = false;
      _operating = false;
    }
  }

  @override
  Future<void> disconnect() async {
    if (_operating || _closed) throw const CoreException('Операция VPN выполняется.');
    _operating = true;
    final clock = Stopwatch()..start();
    Duration budget(int seconds) {
      final remaining = const Duration(seconds: 45) - clock.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('Disconnect deadline');
      final cap = Duration(seconds: seconds);
      return remaining < cap ? remaining : cap;
    }
    var awaitingCleanup = false;
    var stage = 'STATUS';
    Future<bool> confirmed() async {
      // Independent, bounded read-only grace period even if DISCONNECT
      // consumed the original IPC budget. The service may still be recovering.
      final grace = Stopwatch()..start();
      return confirmDisconnect(() async {
        final left = const Duration(seconds: 16) - grace.elapsed;
        if (left <= Duration.zero || _closed) return false;
        await _readStatus(timeout: left < const Duration(seconds: 3)
            ? left : const Duration(seconds: 3));
        return _disconnected;
      });
    }
    try {
      final pending = _refreshing;
      if (pending != null) await pending;
      await _readStatus(timeout: budget(8));
      if (_disconnected) { stage = 'ALREADY'; return; }
      if (_status == 'DISCONNECTING') {
        awaitingCleanup = true;
        throw CoreException(attentionMessage);
      }
      final recovering = _status == 'ERROR';
      if (_status != 'CONNECTED' && !recovering) throw CoreException(attentionMessage);
      stage = 'OWNER';
      final owner = await _command('OWNER', timeout: budget(8));
      // FREE is allowed only for a service-reported unpinned error. The
      // service rechecks authorization and absence of an owned session.
      if (!(recovering && owner == 'OK OWNER 1 FREE')) {
        _expect(owner, 'OK OWNER 1 SELF');
      }
      awaitingCleanup = true;
      stage = 'STOP';
      _expect(await _operation(Uint8List.fromList(ascii.encode('DISCONNECT 2\n')), timeout: budget(35)), 'OK DISCONNECT 1');
      stage = 'CONFIRM';
      await _readStatus(timeout: budget(8));
      if (!_disconnected) throw CoreException(attentionMessage);
      stage = 'DONE';
    } catch (e) {
      if (awaitingCleanup) {
        stage = 'RECOVERY';
        if (await confirmed()) { stage = 'DONE'; return; }
        _recordDiagnostic('Восстановление сети не подтверждено. Проверьте диагностику.');
      } else {
        // Never issue a second DISCONNECT after an authorization failure.
        try { await _readStatus(timeout: budget(8)); }
        on TimeoutException { _status = 'UNKNOWN'; _matched = false; }
        if (_disconnected) { stage = 'ALREADY'; return; }
      }
      if (e is TimeoutException) throw CoreException(attentionMessage);
      rethrow;
    } finally {
      final sample = NetworkPerformance('DISCONNECT', stage, clock.elapsedMilliseconds);
      if (sample.completed) {
        _lastDisconnect = sample;
      } else if (stage != 'ALREADY') {
        _recordDiagnostic(sample.journal);
      }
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
    var recovery = '';
    var timing = '';
    if (!_operating && !_closed && !serviceMissing) {
      try {
        final reply = await _command('RECOVERY', timeout: const Duration(seconds: 8));
        final match = RegExp(r'^OK RECOVERY 1 ([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+) ([0-9]+)$').firstMatch(reply);
        if (match != null) {
          recovery = '\nОтключение (мс): подготовка/штатное завершение ${match[1]}, остановка ${match[2]}, всего ${match[3]}.\nПоследняя ошибка Windows: ${match[4]}; маска причины: ${match[5]}.';
        } else if (reply == 'OK RECOVERY 1 NONE') {
          recovery = '\nОтчёт об отключении ещё не сформирован.';
        }
      } catch (_) { /* Older service or unavailable diagnostics. */ }
      try {
        final reply = await _command('TIMING', timeout: const Duration(seconds: 8));
        if (RegExp(r'^OK TIMING 1 [0-9]+ [0-9]+ [0-9]+ [0-9]+ [0-9]+$').hasMatch(reply)) {
          timing = '\n$reply';
        }
      } catch (_) { /* Older service or unavailable diagnostics. */ }
    }
    return 'Состояние подключения: $connectionStatusLabel\n'
        'Адаптер MoonRoad-TUN: ${state.ownUp ? 'активен' : 'неактивен'}\n'
        'Маршрут IPv4 по умолчанию: ${state.ipv4}\n'
        'Маршрут IPv6 по умолчанию: ${state.ipv6}\n'
        'Другие возможные VPN: ${state.conflicts.length}.$recovery$timing';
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
