import 'dart:async';
import 'dart:convert';
import 'dart:io';

class EngineResult {
  const EngineResult(this.exitCode, this.directory, this.logPath, this.payloadVerified, {this.cancelled = false});
  final int exitCode;
  final String directory, logPath;
  final bool payloadVerified, cancelled;
  bool get ok => exitCode == 0 && payloadVerified && !cancelled;
}

enum EnginePhase { preparing, checkingData, copying, finalizing, serviceAudit, uac, serviceWait, ipc, rollback }

class EngineProgress {
  const EngineProgress(this.phase, [this.fraction]);
  final EnginePhase phase;
  // Only copying has a measurable fraction, not the entire installation.
  final double? fraction;
}

class ProgressSnapshot {
  const ProgressSnapshot(this.current, this.valid, this.complete);
  final EngineProgress? current;
  final bool valid, complete;
}

// Parse only complete lines. Phase records must be ordered, with progress
// permitted only while copying. A malformed complete record fails closed.
ProgressSnapshot parseEngineProgress(String input) {
  final lines = input.split('\n')..removeLast();
  var phase = 0;
  double? fraction;
  for (final raw in lines) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    final stage = RegExp(r'^S ([1-4])$').firstMatch(line);
    if (stage != null) {
      final next = int.parse(stage.group(1)!);
      if (next != phase + 1) return const ProgressSnapshot(null, false, false);
      phase = next;
      fraction = null;
      continue;
    }
    final p = RegExp(r'^P ([0-9]+) ([0-9]+)$').firstMatch(line);
    if (p == null || phase != 3) return const ProgressSnapshot(null, false, false);
    final n = int.tryParse(p.group(1)!);
    final total = int.tryParse(p.group(2)!);
    if (n == null || total == null || total <= 0 || n < 0 || n > total) {
      return const ProgressSnapshot(null, false, false);
    }
    // Use the actual latest callback, even if the engine recalculates its total.
    fraction = n / total;
  }
  return ProgressSnapshot(phase == 0 ? null : EngineProgress(EnginePhase.values[phase - 1], fraction), true, phase == 4 && input.endsWith('\n'));
}

typedef RunEngine = Future<EngineResult> Function(String parent, bool english, void Function(EngineProgress) progress);

// MR-06C4 development-only engine: read-only audit and marker installation.
Future<EngineResult> runIntegrationEngine(String parent, bool english, void Function(EngineProgress) progress) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows only');
  const engine = String.fromEnvironment('MOONROAD_PROGRESS_ENGINE');
  if (engine.isEmpty || !await File(engine).exists()) {
    throw StateError('Progress check engine missing. Build it before starting the UI.');
  }
  if (!RegExp(r'^[A-Za-z]:[\\/]').hasMatch(parent)) throw StateError('Select an absolute local folder.');
  final root = Directory(parent);
  if (!await root.exists()) throw StateError('Selected directory does not exist.');
  final work = await root.createTemp('MoonRoad-ProgressCheck-');
  final sep = Platform.pathSeparator;
  final status = File('${work.path}${sep}progress.txt');
  final log = '${work.path}${sep}setup.log';
  final payloadDir = '${work.path}${sep}payload';
  final process = await Process.start(engine, [
    '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NOCANCEL', '/NORESTART', '/RESTARTEXITCODE=10', '/NOCLOSEAPPLICATIONS',
    '/LANG=${english ? 'english' : 'russian'}', '/DIR=$payloadDir', '/LOG=$log', '/MRSTATUS=${status.path}', '/MRTEST=2',
  ], workingDirectory: File(engine).parent.path, runInShell: false);
  final out = process.stdout.drain<void>();
  final err = process.stderr.drain<void>();
  var finished = false;
  var protocolError = false;
  EngineProgress? last;
  Future<ProgressSnapshot?> readProgress() async {
    try {
      if (!await status.exists()) return null;
      if (await status.length() > 1024 * 1024) {
        protocolError = true;
        return null;
      }
      final snapshot = parseEngineProgress(await status.readAsString());
      if (!snapshot.valid) {
        protocolError = true;
      } else {
        final current = snapshot.current;
        if (current != null && (last?.phase != current.phase || last?.fraction != current.fraction)) {
          last = current;
          progress(current);
        }
      }
      return snapshot;
    } on FileSystemException { return null; }
    on FormatException { protocolError = true; return null; }
  }
  final exitFuture = process.exitCode.then((code) { finished = true; return code; });
  while (!finished) {
    await readProgress();
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  final code = await exitFuture;
  await Future.wait<void>([out, err]);
  final finalStatus = await readProgress();
  final marker = File('$payloadDir${sep}moonroad-integration.txt');
  final verified = !protocolError && finalStatus?.complete == true &&
      await marker.exists() && (await marker.readAsString()).trim() == 'MOONROAD SETUP04 INTEGRATION';
  return EngineResult(code, work.path, log, verified);
}

// Developer-only UI adapter. The elevated worker and its SID-checked pipe
// remain unchanged. These records arrive over the launched wrapper's stdout,
// never via a writable progress file or a message from an unknown process.
class ServiceProgressProtocol {
  static const phases = [EnginePhase.serviceAudit, EnginePhase.uac,
    EnginePhase.serviceWait, EnginePhase.ipc, EnginePhase.rollback];
  int _phase = 0;
  bool valid = true, done = false, uacCancelled = false;
  EngineProgress? accept(String line) {
    if (!line.startsWith('MRUI ')) return null;
    if (!valid || done || uacCancelled) { valid = false; return null; }
    if (line == 'MRUI DONE' && _phase == phases.length) { done = true; return null; }
    if (line == 'MRUI CANCEL UAC' && _phase == 2) { uacCancelled = true; return null; }
    final match = RegExp(r'^MRUI S ([1-5])$').firstMatch(line);
    if (match == null || int.parse(match.group(1)!) != _phase + 1) {
      valid = false; return null;
    }
    return EngineProgress(phases[_phase++]);
  }
  bool success(int exit) => valid && done && exit == 0;
  bool cancelled(int exit) => valid && uacCancelled && exit == 20;
}

const serviceCheckMode = bool.fromEnvironment('MOONROAD_SERVICE_CHECK');
Future<EngineResult> runServiceCheck(String parent, bool english, void Function(EngineProgress) progress) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows only');
  const script = String.fromEnvironment('MOONROAD_SERVICE_CHECK_SCRIPT');
  if (script.isEmpty || !await File(script).exists()) throw StateError('Service check script missing.');
  final windows = Platform.environment['SystemRoot'];
  if (windows == null || windows.isEmpty) throw StateError('Windows directory unavailable.');
  final ps = '$windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
  final proc = await Process.start(ps, ['-NoLogo', '-NoProfile', '-NonInteractive',
    '-ExecutionPolicy', 'Bypass', '-File', script, '-UiProtocol',
    if (const bool.fromEnvironment('MOONROAD_REJECT_TEST')) '-RejectNewAudit',
  ], workingDirectory: File(script).parent.path, runInShell: false);
  final protocol = ServiceProgressProtocol();
  final transcript = <String>[];
  void record(String line) {
    if (transcript.length < 500) transcript.add(line.length > 2000 ? line.substring(0, 2000) : line);
  }
  // The PowerShell UI wrapper emits UTF-8. Control records remain ASCII.
  // Replace malformed diagnostic bytes; never display raw exceptions in UI.
  final output = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).forEach((line) {
    record(line);
    final p = protocol.accept(line);
    if (p != null) progress(p);
  });
  final errors = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).forEach((line) => record('ERR: $line'));
  final code = await proc.exitCode;
  await Future.wait<void>([output, errors]);
  var logPath = '';
  try {
    final dir = await Directory.systemTemp.createTemp('MoonRoad-ServiceCheck-');
    final log = File('${dir.path}${Platform.pathSeparator}trial.log');
    await log.writeAsString([...transcript, 'Wrapper exit: $code'].join('\n'));
    logPath = log.path;
  } on FileSystemException { /* diagnostics must not override service outcome */ }
  return EngineResult(code, '', logPath, protocol.success(code), cancelled: protocol.cancelled(code));
}
