import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/uninstall_main.dart';

void main() {
  const channel = MethodChannel('moonroad/setup_window');
  const start = Key('uninstallStart');
  const notice = Key('clientRunningNotice');
  const purge = Key('purgeData');

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  void mock(Future<dynamic> Function(MethodCall) handler) {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  Future<void> tapStart(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(start));
    await tester.tap(find.byKey(start));
    await tester.pumpAndSettle();
  }

  testWidgets('running client is retryable, does not poll, preserves purge and locale', (tester) async {
    size(tester);
    var clientRunning = true;
    var starts = 0;
    var polls = 0;
    final locks = <bool>[];
    final requests = <Map<dynamic, dynamic>>[];
    mock((call) async {
      switch (call.method) {
        case 'setCloseBlocked': locks.add(call.arguments as bool); return null;
        case 'startRemovalEngine':
          starts++;
          requests.add(call.arguments as Map<dynamic, dynamic>);
          return clientRunning
            ? {'started': false, 'clientRunning': true, 'error': 170}
            : {'started': true};
        case 'pollInstallEngine':
          polls++;
          return {'running': false, 'verified': true, 'exitCode': 0};
        default: throw StateError(call.method);
      }
    });
    await tester.pumpWidget(const UninstallApp());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(purge));
    await tester.tap(find.byKey(purge));
    await tester.pumpAndSettle();
    await tapStart(tester);
    expect(starts, 1);
    expect(polls, 0);
    expect(locks, [true, false]);
    expect(find.byKey(notice), findsOneWidget);
    expect(find.text('Удаление не завершено'), findsNothing);
    expect(find.text('Повторить'), findsOneWidget);
    expect(find.textContaining('VPN-клиент запущен.'), findsOneWidget);
    expect(find.textContaining('NovaLink'), findsNothing);
    expect(tester.widget<CheckboxListTile>(find.byKey(purge)).value, isTrue);
    await tester.tap(find.text('RU'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The VPN client is running.'), findsOneWidget);
    expect(find.textContaining('NovaLink'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    clientRunning = false;
    await tapStart(tester);
    expect(starts, 2);
    expect(polls, 1);
    expect(locks, [true, false, true, false]);
    expect(requests.map((r) => r['purge']), [true, true]);
    expect(requests.last['english'], isTrue);
    expect(find.text('MoonRoad uninstalled'), findsOneWidget);
    expect(find.byKey(notice), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('worker failure is still terminal and not treated as idle refusal', (tester) async {
    size(tester);
    final locks = <bool>[];
    mock((call) async {
      switch (call.method) {
        case 'setCloseBlocked': locks.add(call.arguments as bool); return null;
        case 'startRemovalEngine': return {'started': true};
        case 'pollInstallEngine': return {'running': false, 'verified': false, 'exitCode': 1};
        default: throw StateError(call.method);
      }
    });
    await tester.pumpWidget(const UninstallApp());
    await tester.pumpAndSettle();
    await tapStart(tester);
    expect(locks, [true, false]);
    expect(find.text('Удаление не завершено'), findsOneWidget);
    expect(find.byKey(start), findsNothing);
    expect(find.byKey(notice), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preflight enumeration failure does not display a success or poll', (tester) async {
    size(tester);
    final locks = <bool>[];
    mock((call) async {
      switch (call.method) {
        case 'setCloseBlocked': locks.add(call.arguments as bool); return null;
        case 'startRemovalEngine': return {'started': false, 'error': 5};
        default: throw StateError(call.method);
      }
    });
    await tester.pumpWidget(const UninstallApp());
    await tester.pumpAndSettle();
    await tapStart(tester);
    expect(locks, [true, false]);
    expect(find.text('Не удалось начать удаление: 5'), findsOneWidget);
    expect(find.byKey(notice), findsNothing);
    expect(find.byKey(start), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
