/// In-memory, local timing only. A successful sample means the service
/// confirmed the operation, not that an external endpoint was reachable.
class NetworkPerformance {
  NetworkPerformance(this.operation, this.stage, this.totalMs,
      [Map<String, int> phases = const {}])
      : phases = Map.unmodifiable(phases);
  final String operation;
  final String stage;
  final int totalMs;
  final Map<String, int> phases;
  bool get completed => stage == 'DONE';
  String get journal => [
    'PERF $operation ms STAGE=$stage',
    for (final entry in phases.entries) '${entry.key}=${entry.value}',
    'TOTAL=$totalMs',
  ].join(' ');
}

/// Test-mode accumulator: no secrets, endpoints or network mutation here.
class NetworkValidationReport {
  final List<int> _connect = [];
  final List<int> _disconnect = [];
  int get cycles => _disconnect.length;
  List<int> get connects => List.unmodifiable(_connect);
  List<int> get disconnects => List.unmodifiable(_disconnect);
  void connected(NetworkPerformance sample) {
    if (!sample.completed || sample.operation != 'CONNECT' ||
        _connect.length != _disconnect.length) {
      throw StateError('Unexpected connect sample');
    }
    _connect.add(sample.totalMs);
  }
  void disconnected(NetworkPerformance sample) {
    if (!sample.completed || sample.operation != 'DISCONNECT' ||
        _connect.length != _disconnect.length + 1) {
      throw StateError('Unexpected disconnect sample');
    }
    _disconnect.add(sample.totalMs);
  }
  static int percentile95(List<int> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[(sorted.length * 0.95).ceil() - 1];
  }
  static int maximum(List<int> values) =>
      values.fold(0, (a, b) => a > b ? a : b);
  String get journal => [
    'VALIDATION CYCLES=$cycles',
    'CONNECT_MS=${_connect.join(",")}',
    'DISCONNECT_MS=${_disconnect.join(",")}',
    'CONNECT_P95=${percentile95(_connect)} MAX=${maximum(_connect)}',
    'DISCONNECT_P95=${percentile95(_disconnect)} MAX=${maximum(_disconnect)}',
  ].join('\n');
}
