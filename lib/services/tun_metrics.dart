import 'dart:convert';
import 'dart:io';

class AdapterCounters {
  final int received;
  final int sent;
  const AdapterCounters(this.received, this.sent);
}

class TrafficRate {
  final double received;
  final double sent;
  const TrafficRate(this.received, this.sent);
}

/// Session deltas; the first sample is a baseline, not session traffic.
class TrafficSession {
  AdapterCounters? _previous;
  Duration? _previousTime;
  int received = 0;
  int sent = 0;
  final List<TrafficRate> _history = [];
  List<TrafficRate> get history => List.unmodifiable(_history);
  bool get hasBaseline => _previous != null;
  bool get hasRate => _history.isNotEmpty;

  void add(AdapterCounters current, Duration time) {
    final previous = _previous;
    final lastTime = _previousTime;
    if (previous != null && lastTime != null && time <= lastTime) return;
    _previous = current;
    _previousTime = time;
    if (previous == null || lastTime == null) return;
    if (current.received < previous.received || current.sent < previous.sent) {
      // A reset is not negative traffic. Establish a fresh baseline.
      _history.clear();
      return;
    }
    final rx = current.received - previous.received;
    final tx = current.sent - previous.sent;
    final seconds = (time - lastTime).inMicroseconds / 1000000.0;
    received += rx;
    sent += tx;
    _history.add(TrafficRate(rx / seconds, tx / seconds));
    if (_history.length > 60) _history.removeAt(0);
  }
}

class TunMetrics {
  /// Local, read-only Windows query. No external host is contacted.
  static Future<AdapterCounters?> read() async {
    if (!Platform.isWindows) return null;
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final exe = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    const command =
        r"$ErrorActionPreference = 'Stop'; $s = Get-NetAdapterStatistics -Name 'NovaLink-TUN'; if ($null -eq $s.ReceivedBytes -or $null -eq $s.SentBytes) { exit 1 }; [pscustomobject]@{rx=$s.ReceivedBytes;tx=$s.SentBytes} | ConvertTo-Json -Compress";
    try {
      final p = await Process.start(exe, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        command,
      ], runInShell: false);
      final output = p.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final errors = p.stderr.drain<void>();
      try {
        final code = await p.exitCode.timeout(const Duration(seconds: 8));
        final raw = await output;
        await errors;
        if (code != 0) return null;
        final value = jsonDecode(raw);
        if (value is! Map) return null;
        final rx = value['rx'];
        final tx = value['tx'];
        if (rx is! int || tx is! int || rx < 0 || tx < 0) return null;
        return AdapterCounters(rx, tx);
      } finally {
        p.kill();
      }
    } catch (_) {
      return null;
    }
  }

  /// Explicit user action: TCP connect to the selected own server only.
  /// Invoke only while NovaLink TUN is off; not VPN RTT.
  static Future<int> measureEndpoint(String host, int port) async {
    final clock = Stopwatch()..start();
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 5),
    );
    try {
      return clock.elapsedMilliseconds;
    } finally {
      socket.destroy();
    }
  }
}

String formatBytes(num value) {
  const units = ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  var n = value.toDouble();
  var index = 0;
  while (n >= 1000 && index < units.length - 1) {
    n /= 1000;
    index++;
  }
  // Avoid showing 1000 of a smaller unit after rounding.
  if (n >= 999.5 && index < units.length - 1) {
    n /= 1000;
    index++;
  }
  final digits = index == 0 || n >= 100 ? 0 : 1;
  return '${n.toStringAsFixed(digits).replaceFirst('.', ',')} ${units[index]}';
}

String formatDuration(Duration value) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(value.inHours)}:${two(value.inMinutes % 60)}:${two(value.inSeconds % 60)}';
}
