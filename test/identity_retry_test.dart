import 'package:flutter_test/flutter_test.dart';
import '../lib/core/identity_retry.dart';

void main() {
  final good = {'OWNER': 'OK OWNER 1 FREE', 'GUARD': 'OK GUARD 1',
    'READY': 'OK READY 1'};
  test('only terminal code 52 and fresh idle/free/guard/ready authorize retry', () async {
    final calls = <String>[];
    expect(await canRetryIdentityConflict(reply: 'ERR LIVE 52', terminal: true,
      alreadyRetried: false, cancelled: () => false,
      disconnected: () async { calls.add('STATUS'); return true; },
      request: (command) async { calls.add(command); return good[command]!; }), true);
    expect(calls, ['STATUS', 'OWNER', 'GUARD', 'READY']);
  });
  test('nonterminal, different error, repeated attempt and cancellation do no IO', () async {
    for (final entry in [(false, false, false, 'ERR LIVE 52'),
        (true, false, false, 'ERR LIVE 170'), (true, true, false, 'ERR LIVE 52'),
        (true, false, true, 'ERR LIVE 52')]) {
      expect(await canRetryIdentityConflict(reply: entry.$4, terminal: entry.$1,
        alreadyRetried: entry.$2, cancelled: () => entry.$3,
        disconnected: () async { fail('unexpected STATUS'); },
        request: (_) async { fail('unexpected request'); }), false);
    }
  });
  test('all ambiguous or conflicting evidence stops before mutation', () async {
    for (final command in ['STATUS', 'OWNER', 'GUARD', 'READY']) {
      final calls = <String>[];
      expect(await canRetryIdentityConflict(reply: 'ERR LIVE 52', terminal: true,
        alreadyRetried: false, cancelled: () => false,
        disconnected: () async { calls.add('STATUS'); return command != 'STATUS'; },
        request: (c) async { calls.add(c); return c == command ? 'ERR BUSY' : good[c]!; }), false);
      expect(calls.last, command);
    }
  });
  test('cancellation and transport exceptions fail closed', () async {
    var cancelled = false;
    expect(await canRetryIdentityConflict(reply: 'ERR LIVE 52', terminal: true,
      alreadyRetried: false, cancelled: () => cancelled,
      disconnected: () async => true,
      request: (c) async { expect(c, 'OWNER'); cancelled = true; return good[c]!; }), false);
    expect(await canRetryIdentityConflict(reply: 'ERR LIVE 52', terminal: true,
      alreadyRetried: false, cancelled: () => false,
      disconnected: () async => throw StateError('transport'),
      request: (_) async { fail('unexpected request'); }), false);
  });
}
