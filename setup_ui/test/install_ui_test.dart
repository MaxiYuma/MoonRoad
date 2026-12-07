import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/install_contract.dart';
import '../lib/install_main.dart';
import '../lib/uninstall_main.dart';

class FakeBackend implements InstallBackend {
  FakeBackend(this.receipt);
  final InstallReceipt receipt;
  int executions = 0;
  InstallRequest? request;
  @override
  Future<InstallPlan> prepare(InstallRequest r) async {
    request = r;
    return InstallPlan(request: r, kind: InstallKind.migration, destination: r'G:\NovaLink');
  }
  @override
  Future<InstallReceipt> execute(InstallPlan plan, void Function(InstallPhase) progress) async {
    executions++;
    progress(InstallPhase.verify);
    return receipt;
  }
}
class ModeBackend extends FakeBackend implements InstallModeProbe {
  ModeBackend(this.kind) : super(const InstallReceipt(outcome: InstallOutcome.committed,exitCode:0,verified:true));
  final InstallKind kind;
  @override
  Future<InstallPlan> preview(InstallRequest r) => prepare(r);
  @override
  Future<InstallPlan> prepare(InstallRequest r) async => InstallPlan(request:r,kind:kind,destination:kind == InstallKind.update ? r'C:\Program Files\MoonRoad' : r.folder);
}
void main() {
  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(784,460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  for (final kind in [InstallKind.clean, InstallKind.update]) {
    testWidgets('$kind has no migration confirmation', (tester) async {
      size(tester);
      final backend = ModeBackend(kind);
      await tester.pumpWidget(InstallApp(backend:backend,closeGuard: (_) async {}));
      await tester.pumpAndSettle();
      expect(find.text(kind == InstallKind.update ? 'Переустановка MoonRoad' : 'Установка MoonRoad'), findsOneWidget);
      expect(find.byType(Divider), findsNothing);
      expect(find.byKey(const Key('installLanguage')), findsOneWidget);
      final button = tester.widget<FilledButton>(find.byKey(const Key('installStart')));
      expect((button.child as Text).data,kind == InstallKind.update ? 'Переустановить' : 'Установить');
      if(kind == InstallKind.update) expect(tester.widget<TextField>(find.byKey(const Key('installFolder'))).enabled,isFalse);
      await tester.ensureVisible(find.byKey(const Key('installStart')));
      await tester.tap(find.byKey(const Key('installStart'))); await tester.pumpAndSettle();
      expect(find.byKey(const Key('installConfirm')),findsNothing);
      expect(backend.executions,1);
    });
  }
  testWidgets('uninstaller has a single heading and no divider in both languages', (tester) async {
    size(tester);
    await tester.pumpWidget(const UninstallApp());
    await tester.pumpAndSettle();
    expect(find.text('Удаление MoonRoad'), findsOneWidget);
    expect(find.byType(Divider), findsNothing);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('purgeData'))).value, isFalse);
    await tester.tap(find.text('RU'));
    await tester.pumpAndSettle();
    expect(find.text('Uninstall MoonRoad'), findsOneWidget);
    expect(find.byType(Divider), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('no permanent backend means install disabled', (tester) async {
    size(tester);
    await tester.pumpWidget(const InstallApp());
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('installStart'))).onPressed, isNull);
    expect(find.text('Механизм постоянной установки ещё не подключён.'), findsOneWidget);
    final tile = tester.widget<CheckboxListTile>(find.byKey(const Key('desktopShortcut')));
    expect((tile.shape as RoundedRectangleBorder).borderRadius, BorderRadius.circular(10));
    expect(tester.getTopLeft(find.byKey(const Key('installBrowse'))).dy - tester.getBottomLeft(find.byKey(const Key('installFolder'))).dy, greaterThanOrEqualTo(10));
    expect(tester.getTopLeft(find.byKey(const Key('desktopShortcut'))).dy - tester.getBottomLeft(find.byKey(const Key('installBrowse'))).dy, greaterThanOrEqualTo(10));
    expect(tester.takeException(), isNull);
  });
  testWidgets('migration plan uses detected folder and cancellation never executes', (tester) async {
    size(tester);
    final backend = FakeBackend(const InstallReceipt(outcome: InstallOutcome.committed,exitCode:0,verified:true));
    await tester.pumpWidget(InstallApp(backend: backend, closeGuard: (_) async {}));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('desktopShortcut')));
    await tester.tap(find.byKey(const Key('desktopShortcut')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('installStart')));
    await tester.tap(find.byKey(const Key('installStart')));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is Text && (widget.data?.contains(r'G:\NovaLink') ?? false)),findsOneWidget);
    expect(find.textContaining('правила раздельного туннелирования будут автоматически перенесены'), findsOneWidget);
    expect(find.textContaining('станут активными'), findsNothing);
    expect(backend.request!.desktopShortcut,isTrue);
    await tester.tap(find.byKey(const Key('installCancel')));
    await tester.pumpAndSettle();
    expect(backend.executions,0);
  });
  testWidgets('unverified commit does not display success or allow retry', (tester) async {
    size(tester);
    final backend = FakeBackend(const InstallReceipt(outcome: InstallOutcome.committed,exitCode:0));
    await tester.pumpWidget(InstallApp(backend:backend,closeGuard: (_) async {}));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('installStart')));
    await tester.tap(find.byKey(const Key('installStart'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('installConfirm'))); await tester.pumpAndSettle();
    expect(find.text('MoonRoad установлен'),findsNothing);
    expect(find.textContaining('Не удалось подтвердить итог установки'),findsOneWidget);
    expect(find.text('Вернуться'),findsNothing);
  });
  testWidgets('ACL diagnostic is offered without granting success or retry', (tester) async {
    size(tester);
    final backend = FakeBackend(const InstallReceipt(outcome: InstallOutcome.recoveryRequired,exitCode:7,diagnostic:'UNSAFE_PATH_ACCESS_OBSERVED'));
    await tester.pumpWidget(InstallApp(backend:backend,closeGuard: (_) async {}));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('installStart')));
    await tester.tap(find.byKey(const Key('installStart'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('installConfirm'))); await tester.pumpAndSettle();
    expect(find.byKey(const Key('saveInstallDiagnostic')),findsOneWidget);
    expect(find.text('MoonRoad установлен'),findsNothing);
    expect(find.text('Небезопасные разрешения Windows'),findsNothing);
    expect(find.text('Установка не завершена'),findsOneWidget);
    expect(find.text('Вернуться'),findsNothing);
  });
  testWidgets('confirmed elevated ACL rejection does not claim rollback or no elevated launch', (tester) async {
    size(tester);
    final backend = FakeBackend(const InstallReceipt(outcome: InstallOutcome.recoveryRequired,exitCode:43,diagnostic:'protected path rejected',aclRejected:true));
    await tester.pumpWidget(InstallApp(backend:backend,closeGuard: (_) async {}));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('installStart')));
    await tester.tap(find.byKey(const Key('installStart'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('installConfirm'))); await tester.pumpAndSettle();
    expect(find.text('Небезопасные разрешения Windows'),findsOneWidget);
    expect(find.text('Привилегированный установщик не запускался.'),findsNothing);
    expect(find.textContaining('Не удалось подтвердить итог установки'),findsOneWidget);
    expect(find.text('Вернуться'),findsNothing);
    await tester.tap(find.byKey(const Key('installLanguage'))); await tester.pumpAndSettle();
    expect(find.text('Unsafe Windows permissions'),findsOneWidget);
    expect(find.text('The elevated installer was not started.'),findsNothing);
    expect(find.byKey(const Key('saveInstallDiagnostic')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('UAC denial is neutral and releases close lock', (tester) async {
    size(tester);
    final backend = FakeBackend(const InstallReceipt(outcome: InstallOutcome.cancelledBeforeChanges,exitCode:20));
    final locks = <bool>[];
    await tester.pumpWidget(InstallApp(backend:backend,closeGuard: (b) async {locks.add(b);}));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('installStart')));
    await tester.tap(find.byKey(const Key('installStart'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('installConfirm'))); await tester.pumpAndSettle();
    expect(locks,[true,false]);
    expect(find.text('Установка отменена'),findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(Icons.info_outline)).color,const Color(0xffa9b8ff));
  });
}
