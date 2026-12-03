import 'package:flutter_test/flutter_test.dart';
import '../lib/core/network_performance.dart';
import '../lib/l10n/strings.dart';

void main() {
  test('sample retains only local numeric timing and immutable phases', () {
    final phases = {'STATUS': 23, 'GUARD': 25};
    final sample = NetworkPerformance('CONNECT', 'DONE', 881, phases);
    phases['STATUS'] = 0;
    expect(sample.completed, isTrue);
    expect(sample.journal, 'PERF CONNECT ms STAGE=DONE STATUS=23 GUARD=25 TOTAL=881');
    expect(() => sample.phases['STATUS'] = 0, throwsUnsupportedError);
    expect(NetworkPerformance('DISCONNECT', 'ALREADY', 1).completed, isFalse);
    expect(NetworkPerformance('CONNECT', 'CANCELLED', 20).completed, isFalse);
  });
  test('50 complete cycles, nearest rank p95 and maximum', () {
    final report = NetworkValidationReport();
    for (var i = 1; i <= 50; i++) {
      report.connected(NetworkPerformance('CONNECT', 'DONE', 800 + i));
      report.disconnected(NetworkPerformance('DISCONNECT', 'DONE', 400 + i));
    }
    expect(report.cycles, 50);
    expect(NetworkValidationReport.percentile95(report.connects), 848);
    expect(NetworkValidationReport.maximum(report.disconnects), 450);
    expect(report.journal, contains('VALIDATION CYCLES=50'));
  });
  test('failed or out-of-order samples cannot increment cycles', () {
    final report = NetworkValidationReport();
    expect(() => report.disconnected(NetworkPerformance('DISCONNECT', 'DONE', 1)), throwsStateError);
    expect(() => report.connected(NetworkPerformance('CONNECT', 'READY', 10)), throwsStateError);
    report.connected(NetworkPerformance('CONNECT', 'DONE', 800));
    expect(() => report.connected(NetworkPerformance('CONNECT', 'DONE', 1)), throwsStateError);
    expect(() => report.disconnected(NetworkPerformance('DISCONNECT', 'ALREADY', 1)), throwsStateError);
    expect(report.cycles, 0);
    expect(NetworkValidationReport.percentile95(report.disconnects), 0);
  });
  test('performance and validation labels localized', () {
    expect(translate('Последнее успешное подключение', 'en'), 'Last successful connection');
    expect(translate('Последнее успешное отключение', 'en'), 'Last successful disconnection');
    expect(translate('Начать 50 циклов', 'en'), 'Start 50 cycles');
    expect(translate('мс', 'en'), 'ms');
  });
}
