import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'install_contract.dart';
import 'install_destination.dart';

/// Read only the ordinary user's Inno logs for this unique install attempt.
/// No path is passed to the elevated process; this evidence is advisory only.
Future<String> collectInstallLog(Directory directory, String attempt) async {
  if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(attempt)) return '';
  const maxBytes = 2 * 1024 * 1024;
  final candidates = <(File, DateTime)>[];
  final marker = RegExp(r'(?:^|\s)/MRATTEMPT=' + attempt + r'(?:\s|$)');
  try {
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !RegExp(r'^Setup Log.*\.txt$', caseSensitive: false)
          .hasMatch(entity.uri.pathSegments.last)) continue;
      try {
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file || stat.size > maxBytes) continue;
        candidates.add((entity, stat.modified));
      } on FileSystemException { continue; }
    }
  } on FileSystemException { return ''; }
  candidates.sort((a,b) => b.$2.compareTo(a.$2));
  String fallback = '';
  for (final candidate in candidates.take(64)) {
    try {
      final file = await candidate.$1.open();
      late final List<int> bytes;
      try { bytes = await file.read(maxBytes + 1); } finally { await file.close(); }
      if (bytes.length > maxBytes) continue;
      final log = utf8.decode(bytes, allowMalformed: true);
      final matched = const LineSplitter().convert(log).any((line) =>
        line.contains('Setup command line:') && marker.hasMatch(line) &&
        line.contains('/MRFRONTEND=1'));
      if (!matched) continue;
      // Inno may write an initial and a final log. Prefer the actual host log.
      if (log.contains('MoonRoad direct lifecycle ') || log.contains('MoonRoad protected installer host exit=')) return log;
      if (fallback.isEmpty) fallback = log;
    } on FileSystemException { continue; }
  }
  return fallback;
}

const bool directInstaller = bool.fromEnvironment('MOONROAD_DIRECT_INSTALLER');

/// The ordinary user, not the elevated setup, authenticates the running service
/// through the existing desktop bridge. No profile or connection is sent.
bool directIpcReplyMatches(String request, String reply) => switch (request) {
  'STATUS' => reply == 'OK STATUS 1 DISCONNECTED' || reply == 'OK STATUS 1 DISCONNECTED CHANGED',
  'OWNER' => reply == 'OK OWNER 1 FREE',
  'READY' => reply == 'OK READY 1',
  _ => false,
};

Future<bool> verifyDirectIpc(String destination) async {
  final bridge = '$destination\\MoonRoad.Service.DesktopBridge.exe';
  for (final request in ['STATUS', 'OWNER', 'READY']) {
    Process? process;
    try {
      process = await Process.start(bridge, const [], workingDirectory: destination,
        runInShell: false);
      final out = process.stdout.transform(utf8.decoder).join();
      final err = process.stderr.drain<void>();
      process.stdin.add(utf8.encode('$request 1\n'));
      await process.stdin.close();
      final code = await process.exitCode.timeout(const Duration(seconds: 90));
      final reply = (await out).trimRight();
      await err;
      if (code != 0 || !directIpcReplyMatches(request, reply)) return false;
    } catch (_) {
      process?.kill();
      return false;
    }
  }
  return true;
}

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
      ('MoonRoad', '1.0.0') || ('MoonRoad', '1.0.1') => InstallKind.update,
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
    if (directInstaller) {
      if (kind == InstallKind.migration || version == '1.0.0') {
        throw StateError('Migration of earlier installation is not supported by this candidate');
      }
      final standard = validateInstallDestination(
        '${Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\MoonRoad');
      if (destination.toLowerCase() != standard.toLowerCase()) {
        throw StateError('Direct installer requires the standard Program Files path');
      }
    }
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
    final random = Random.secure();
    final attempt = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final started = (await _channel.invokeMapMethod<String, dynamic>('startInstallEngine', {
      'attempt': attempt,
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
      var code = state['exitCode'] as int? ?? -1;
      var verified = state['verified'] == true && code == 0;
      var ipcFailed = false;
      if (directInstaller && verified) {
        progress(InstallPhase.verify);
        if (!await verifyDirectIpc(plan.destination)) {
          verified = false;
          ipcFailed = true;
          code = 45;
        }
      }
      final aclRejected = !verified && code == 43 && state['aclRejected'] == true;
      String report = '';
      if (!verified) {
        final log = await collectInstallLog(Directory.systemTemp, attempt);
        report = 'MoonRoad 1.0.1 | installation failure report\n'
          'Attempt: $attempt\nExit code: $code\n'
          'Elevated path rejection: $aclRejected\n'
          'Original-user IPC verification failed: $ipcFailed\n'
          '\n=== Installer log (current attempt only) ===\n'
          '${log.isEmpty ? "Unavailable in current user's TEMP; no other log selected." : log}\n'
          '\n=== Advisory ACL observations ===\n${state['diagnostic'] as String? ?? ''}';
      }
      return InstallReceipt(outcome: classifyInstallExit(code, verified),
        exitCode: code, verified: verified, logPath: verified ? '' : Directory.systemTemp.path,
        diagnostic: report, aclRejected: aclRejected);
    }
  }
}
