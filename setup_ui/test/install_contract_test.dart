import 'package:flutter_test/flutter_test.dart';
import '../lib/install_contract.dart';

void main() {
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
