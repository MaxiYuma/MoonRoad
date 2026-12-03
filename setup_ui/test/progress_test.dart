import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import '../lib/engine.dart';

void main() {
  test('ordered real phases and file-copy fraction', () {
    final s = parseEngineProgress('S 1\r\nS 2\r\nS 3\r\nP 2 4\r\n');
    expect(s.valid, isTrue);
    expect(s.complete, isFalse);
    expect(s.current!.phase, EnginePhase.copying);
    expect(s.current!.fraction, .5);
  });
  test('copy 100 percent is not terminal success', () {
    final s = parseEngineProgress('S 1\nS 2\nS 3\nP 4 4\n');
    expect(s.complete, isFalse);
    expect(s.current!.fraction, 1);
  });
  test('complete protocol after final phase, no global fraction', () {
    final s = parseEngineProgress('S 1\nS 2\nS 3\nP 4 4\nS 4\n');
    expect(s.valid && s.complete, isTrue);
    expect(s.current!.phase, EnginePhase.finalizing);
    expect(s.current!.fraction, isNull);
  });
  test('incomplete trailing record ignored until newline', () {
    final s = parseEngineProgress('S 1\nS 2\nS 3\nS 4');
    expect(s.valid, isTrue);
    expect(s.complete, isFalse);
    expect(s.current!.phase, EnginePhase.copying);
  });
  test('invalid phase and out-of-range copy records refused', () {
    for (final input in ['S 2\n', 'S 1\nP 1 2\n', 'S 1\nS 2\nS 3\nP 5 4\n', 'S 1\nS 2\nS 3\nP 0 0\n', 'S 1\nS 2\nS 3\nS 4\nP 1 1\n']) {
      expect(parseEngineProgress(input).valid, isFalse, reason: input);
    }
  });
  test('service protocol requires ordered phases and terminal exit', () {
    final p = ServiceProgressProtocol();
    for (var i = 1; i <= 5; i++) { expect(p.accept('MRUI S $i')!.phase, ServiceProgressProtocol.phases[i-1]); }
    expect(p.success(0), isFalse);
    p.accept('MRUI DONE');
    expect(p.success(0), isTrue);
    expect(p.success(1), isFalse);
  });
  test('UAC refusal is only recognized before elevated worker starts', () {
    final p = ServiceProgressProtocol();
    p.accept('MRUI S 1'); p.accept('MRUI S 2'); p.accept('MRUI CANCEL UAC');
    expect(p.cancelled(20), isTrue); expect(p.success(0), isFalse);
    final q = ServiceProgressProtocol(); q.accept('MRUI S 1'); q.accept('MRUI S 2'); q.accept('MRUI S 3'); q.accept('MRUI CANCEL UAC');
    expect(q.cancelled(20), isFalse);
  });
  test('missing or duplicate service stages fail closed', () {
    final p = ServiceProgressProtocol(); p.accept('MRUI S 2');
    expect(p.valid, isFalse);
    final q = ServiceProgressProtocol(); q.accept('MRUI S 1'); q.accept('MRUI S 1');
    expect(q.valid, isFalse);
  });
}
