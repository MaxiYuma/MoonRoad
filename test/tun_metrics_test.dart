import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/services/tun_metrics.dart';

void main() {
  test('baseline and deltas use session counters and actual interval', () {
    final s = TrafficSession();
    s.add(const AdapterCounters(100, 200), Duration.zero);
    expect(s.received, 0);
    expect(s.hasRate, false);
    s.add(const AdapterCounters(300, 250), const Duration(seconds: 2));
    expect(s.received, 200);
    expect(s.sent, 50);
    expect(s.history.single.received, 100);
    expect(s.history.single.sent, 25);
  });
  test('reset does not introduce negative bytes', () {
    final s = TrafficSession();
    s.add(const AdapterCounters(10, 20), Duration.zero);
    s.add(const AdapterCounters(30, 40), const Duration(seconds: 1));
    s.add(const AdapterCounters(1, 1), const Duration(seconds: 2));
    expect(s.received, 20);
    expect(s.history, isEmpty);
    s.add(const AdapterCounters(3, 5), const Duration(seconds: 3));
    expect(s.received, 22);
    expect(s.sent, 24);
  });
  test('history remains bounded', () {
    final s = TrafficSession();
    for (var i = 0; i < 100; i++) {
      s.add(AdapterCounters(i, i), Duration(seconds: i));
    }
    expect(s.history.length, 60);
    expect(s.received, 99);
  });
  test('duration and byte display', () {
    expect(
      formatDuration(const Duration(hours: 25, minutes: 2, seconds: 3)),
      '25:02:03',
    );
    expect(formatBytes(0), '0 Б');
    expect(formatBytes(999), '999 Б');
    expect(formatBytes(1000), '1,0 КБ');
    expect(formatBytes(1024), '1,0 КБ');
    expect(formatBytes(1500), '1,5 КБ');
    expect(formatBytes(999500), '1,0 МБ');
    expect(formatBytes(1000000), '1,0 МБ');
    expect(formatBytes(1000000000), '1,0 ГБ');
    expect(formatBytes(1000000000000), '1,0 ТБ');
  });
}
