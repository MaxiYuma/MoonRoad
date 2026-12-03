import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/install_destination.dart';
import '../lib/install_contract.dart';
import '../lib/install_main.dart';

class _Backend implements InstallBackend, InstallModeProbe {
  _Backend(this.kind);
  final InstallKind kind;
  InstallRequest? prepared;
  int executions = 0;
  @override
  Future<InstallPlan> preview(InstallRequest request) async => InstallPlan(
    request: request, kind: kind, destination: r'G:\MoonRoad');
  @override
  Future<InstallPlan> prepare(InstallRequest request) async {
    prepared = request;
    return InstallPlan(request: request, kind: kind, destination: request.folder);
  }
  @override
  Future<InstallReceipt> execute(InstallPlan plan, void Function(InstallPhase) progress) async {
    executions++;
    return const InstallReceipt(outcome: InstallOutcome.committed, exitCode: 0, verified: true);
  }
}

void main() {
  test('selected path is normalized exactly once', () {
    for (final entry in <String, String>{
      'G:\\': r'G:\MoonRoad', 'D:\\': r'D:\MoonRoad',
      r'G:\Programs': r'G:\Programs\MoonRoad',
      r'G:\MoonRoad': r'G:\MoonRoad', r'G:\moonroad': r'G:\MoonRoad',
      'G:\\MoonRoad\\': r'G:\MoonRoad',
      r'C:\Program Files': r'C:\Program Files\MoonRoad',
    }.entries) {
      expect(normalizeInstallDestination(entry.key), entry.value);
      expect(normalizeInstallDestination(entry.value), entry.value);
    }
  });
  test('unsafe or unsupported paths are rejected', () {
    for (final path in ['', 'G:', r'G:\..', r'G:\A\..\B', r'G:\A.\MoonRoad',
      r'G:\CON', r'\\server\share', r'G:\A\B:stream', r'G:\A\\B', 'G:\\${List.filled(180, 'x').join()}']) {
      expect(() => normalizeInstallDestination(path), throwsFormatException, reason: path);
    }
    expect(() => validateInstallDestination('G:\\'), throwsFormatException);
  });
  test('migration defaults to a sibling, preserving system drive policy', () {
    const fallback = r'C:\Program Files\MoonRoad';
    expect(migrationDefaultDestination('G:\\NovaLink\\', fallback, systemDrive: 'C:'), r'G:\MoonRoad');
    expect(migrationDefaultDestination(r'D:\Apps\NovaLink', fallback, systemDrive: 'C:'), r'D:\Apps\MoonRoad');
    expect(migrationDefaultDestination(r'C:\Apps\NovaLink', fallback, systemDrive: 'C:'), fallback);
    expect(migrationDefaultDestination(r'C:\Program Files\NovaLink', fallback, systemDrive: 'C:'), fallback);
    expect(() => migrationDefaultDestination('G:\\', fallback), throwsFormatException);
  });
  for (final kind in [InstallKind.migration, InstallKind.update]) {
    testWidgets('$kind displays initial destination and respects selection policy', (tester) async {
      tester.view.physicalSize = const Size(800, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _Backend(kind);
      await tester.pumpWidget(InstallApp(backend: backend, closeGuard: (_) async {},
        pickFolder: ({initialDirectory, confirmButtonText, canCreateDirectories}) async => 'D:\\'));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('installFolder'));
      String value() => tester.widget<TextField>(field).controller!.text;
      expect(value(), r'G:\MoonRoad');
      if (kind == InstallKind.update) {
        expect(tester.widget<TextField>(field).enabled, isFalse);
        expect(tester.widget<OutlinedButton>(find.byKey(const Key('installBrowse'))).onPressed, isNull);
        return;
      }
      await tester.tap(find.byKey(const Key('installBrowse')));
      await tester.pumpAndSettle();
      expect(value(), r'D:\MoonRoad');
      await tester.enterText(field, r'G:\Programs');
      await tester.ensureVisible(find.byKey(const Key('installStart')));
      await tester.tap(find.byKey(const Key('installStart')));
      await tester.pumpAndSettle();
      expect(backend.prepared!.folder, r'G:\Programs\MoonRoad');
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining(r'G:\Programs\MoonRoad')), findsOneWidget);
      await tester.tap(find.byKey(const Key('installCancel')));
      await tester.pumpAndSettle();
      expect(backend.executions, 0);
    });
  }
}
