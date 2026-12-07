import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../lib/local_install_backend.dart';
import '../lib/install_contract.dart';

void main() {
  test('direct install checks only authenticated idle service replies', () {
    expect(directIpcReplyMatches('STATUS', 'OK STATUS 1 DISCONNECTED'), isTrue);
    expect(directIpcReplyMatches('STATUS', 'OK STATUS 1 DISCONNECTED CHANGED'), isTrue);
    expect(directIpcReplyMatches('STATUS', 'OK STATUS 1 CONNECTED'), isFalse);
    expect(directIpcReplyMatches('OWNER', 'OK OWNER 1 FREE'), isTrue);
    expect(directIpcReplyMatches('OWNER', 'OK OWNER 1 SELF'), isFalse);
    expect(directIpcReplyMatches('READY', 'OK READY 1'), isTrue);
    expect(directIpcReplyMatches('READY', 'ERR ACCESS'), isFalse);
    expect(directIpcReplyMatches('CONNECT', 'OK READY 1'), isFalse);
  });

  test('failure log is selected only by the current attempt', () async {
    final dir = await Directory.systemTemp.createTemp('moonroad-log-test-');
    try {
      const attempt = '0123456789abcdef0123456789abcdef';
      const other = 'fedcba9876543210fedcba9876543210';
      await File('${dir.path}/Setup Log 1.txt').writeAsString(
        'Setup command line: /MRFRONTEND=1 /MRATTEMPT=$attempt\nMoonRoad protected installer host exit=1\nCURRENT');
      await File('${dir.path}/Setup Log 2.txt').writeAsString(
        'Setup command line: /MRFRONTEND=1 /MRATTEMPT=$other\nUNRELATED');
      await File('${dir.path}/Setup Log 3.txt').writeAsString(
        'Setup command line: /MRFRONTEND=1 /MRATTEMPT=${attempt}0\nWRONG TOKEN');
      final log = await collectInstallLog(dir, attempt);
      expect(log, contains('CURRENT'));
      expect(log, isNot(contains('UNRELATED')));
      expect(await collectInstallLog(dir, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'), isEmpty);
      expect(await collectInstallLog(dir, '../bad'), isEmpty);
    } finally { await dir.delete(recursive: true); }
  });
  test('only authenticated engine completion and dedicated rollback exit are accepted', () {
    expect(classifyInstallExit(0, true), InstallOutcome.committed);
    expect(classifyInstallExit(42, false), InstallOutcome.rolledBack);
    expect(classifyInstallExit(42, true), InstallOutcome.recoveryRequired);
    for (final code in [-1, 0, 1, 2, 7, 8, 20, 43]) {
      expect(classifyInstallExit(code, false), InstallOutcome.recoveryRequired);
      if (code != 0) {
        expect(classifyInstallExit(code, true), InstallOutcome.recoveryRequired);
      }
    }
  });
  test('only verified committed result with zero exit is successful', () {
    for (final outcome in InstallOutcome.values) {
      for (final code in [0,1,20]) {
        for (final verified in [true,false]) {
          final result = InstallReceipt(outcome: outcome, exitCode: code, verified: verified);
          expect(result.ok, outcome == InstallOutcome.committed && code == 0 && verified);
        }
      }
    }
  });
}
