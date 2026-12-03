import 'dart:io';
import 'package:flutter/services.dart';
import 'install_contract.dart';
import 'install_destination.dart';

/// The elevated engine remains the authority for all system changes.
/// UI registry reads are advisory; the engine independently validates them.
class LocalInstallBackend implements InstallBackend, InstallModeProbe {
  const LocalInstallBackend();
  static const _channel = MethodChannel('moonroad/setup_window');
  Future<Map<String, dynamic>> _installed() async =>
      (await _channel.invokeMapMethod<String, dynamic>('installedProduct'))!;

  @override
  Future<InstallPlan> preview(InstallRequest request) => _plan(request, initial: true);

  @override
  Future<InstallPlan> prepare(InstallRequest request) => _plan(request);

  Future<InstallPlan> _plan(InstallRequest request, {bool initial = false}) async {
    if (!Platform.isWindows) throw UnsupportedError('Windows only');
    final reg = await _installed();
    final name = reg['name'];
    final version = reg['version'];
    final kind = switch ((name, version)) {
      ('', '') => InstallKind.clean,
      ('NovaLink', '0.9.9') => InstallKind.migration,
      ('MoonRoad', '1.0.0') => InstallKind.update,
      _ => throw StateError('Unsupported installed version'),
    };
    final destination = switch (kind) {
      InstallKind.update => validateInstallDestination(stripDirectorySuffix(reg['path'] as String)),
      InstallKind.migration when initial => migrationDefaultDestination(
        reg['path'] as String, request.folder,
        systemDrive: Platform.environment['SystemDrive'],
      ),
      _ => normalizeInstallDestination(request.folder),
    };
    return InstallPlan(request: request, kind: kind, destination: destination);
  }

  @override
  Future<InstallReceipt> execute(InstallPlan plan, void Function(InstallPhase) progress) async {
    final current = await prepare(plan.request);
    if (current.kind != plan.kind || current.destination != plan.destination) {
      return const InstallReceipt(outcome: InstallOutcome.cancelledBeforeChanges, exitCode: 87);
    }
    progress(InstallPhase.preflight);
    // Native launcher fixes the engine path, validates its compiled SHA-256,
    // and retains a process handle until it exits. No shell command is parsed.
    final started = (await _channel.invokeMapMethod<String, dynamic>('startInstallEngine', {
      'destination': plan.destination, 'english': plan.request.english,
      'desktop': plan.request.desktopShortcut, 'mode': plan.kind.name,
    }))!;
    if (started['started'] != true) {
      return InstallReceipt(outcome: InstallOutcome.cancelledBeforeChanges,
        exitCode: started['error'] as int? ?? 1);
    }
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final state = (await _channel.invokeMapMethod<String, dynamic>('pollInstallEngine'))!;
      if (state['running'] == true) continue;
      final code = state['exitCode'] as int? ?? -1;
      final verified = state['verified'] == true && code == 0;
      return InstallReceipt(outcome: classifyInstallExit(code, verified),
        exitCode: code, verified: verified, logPath: verified ? '' : Directory.systemTemp.path);
    }
  }
}
