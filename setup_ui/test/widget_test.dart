import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;
import '../lib/main.dart';
import '../lib/engine.dart';

void main() {
  test('engine requires successful exit and verified payload', () {
    expect(const EngineResult(0, 'd', 'l', true).ok, isTrue);
    expect(const EngineResult(1, 'd', 'l', true).ok, isFalse);
    expect(const EngineResult(0, 'd', 'l', false).ok, isFalse);
  });
  testWidgets('folder picker, dark-only UI, engine result', (tester) async {
    tester.view.physicalSize = const Size(784, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<EngineResult>();
    String? selected;
    await tester.pumpWidget(SetupApp(
      pickFolder: ({initialDirectory, confirmButtonText, canCreateDirectories}) async => r'C:\Test Folder',
      runEngine: (folder, english, progress) {
        selected = folder;
        progress(const EngineProgress(EnginePhase.copying, .5));
        return pending.future;
      },
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.light_mode_outlined), findsNothing);
    expect(find.byType(PopupMenuButton), findsNothing);
    await tester.tap(find.byKey(const Key('language')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('browse')));
    await tester.tap(find.byKey(const Key('browse')));
    await tester.pumpAndSettle();
    expect(find.text(r'C:\Test Folder'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('start')));
    await tester.tap(find.byKey(const Key('start')));
    await tester.pump();
    expect(selected, r'C:\Test Folder');
    expect(find.text('50%'), findsOneWidget);
    pending.complete(const EngineResult(0, 'd', 'l', true));
    await tester.pumpAndSettle();
    expect(find.text('Check completed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('nonzero exit shows failure, not success', (tester) async {
    tester.view.physicalSize = const Size(784, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(SetupApp(runEngine: (_, __, ___) async => const EngineResult(3, 'd', 'l', false)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('start')));
    await tester.tap(find.byKey(const Key('start')));
    await tester.pumpAndSettle();
    expect(find.text('Ошибка установки'), findsOneWidget);
    expect(find.text('Inno Setup: 3'), findsOneWidget);
  });
  testWidgets('service check cancels before launch and maps UAC denial', (tester) async {
    tester.view.physicalSize = const Size(784, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var calls = 0;
    final locks = <bool>[];
    await tester.pumpWidget(SetupApp(serviceCheck: true, closeGuard: (b) async { locks.add(b); },
      runEngine: (_, __, ___) async { calls++; return const EngineResult(20, '', '', false, cancelled: true); }));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('start')));
    await tester.tap(find.byKey(const Key('start'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cancelBeforeStart'))); await tester.pumpAndSettle();
    expect(calls, 0); expect(locks, isEmpty);
    await tester.tap(find.byKey(const Key('start'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmTrial'))); await tester.pumpAndSettle();
    expect(calls, 1); expect(locks, [true, false]);
    expect(find.text('Проверка отменена'), findsOneWidget);
  });
  testWidgets('service UI stays locked until result and rejected audit is not success', (tester) async {
    tester.view.physicalSize = const Size(784, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<EngineResult>();
    final locks = <bool>[];
    await tester.pumpWidget(SetupApp(serviceCheck: true, closeGuard: (b) async { locks.add(b); },
      runEngine: (_, __, progress) { progress(const EngineProgress(EnginePhase.rollback)); return pending.future; }));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('start')));
    await tester.tap(find.byKey(const Key('start'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmTrial'))); await tester.pump(); await tester.pump(const Duration(milliseconds: 300));
    expect(locks, [true]); expect(find.text('Ожидание отката'), findsOneWidget);
    expect(find.text('Проверка завершена'), findsNothing);
    pending.complete(const EngineResult(1, '', '', false)); await tester.pumpAndSettle();
    expect(locks, [true, false]); expect(find.text('Ошибка установки'), findsOneWidget);
  });
}
