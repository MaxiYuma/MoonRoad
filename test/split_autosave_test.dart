import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novalink/models/split_rules.dart';
import 'package:novalink/split_page.dart';

void main() {
  testWidgets('switch and mode save without save button', (tester) async {
    final saved = <SplitRules>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SplitPage(
          initial: SplitRules(addresses: ['192.0.2.1']),
          onSave: (next) async {
            saved.add(next);
          },
        ),
      ),
    );
    expect(find.text('Сохранить'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(saved.single.enabled, isTrue);
    expect(saved.single.addresses, ['192.0.2.1/32']);
    await tester.tap(find.text('Исключить выбранные адреса из VPN'));
    await tester.pumpAndSettle();
    expect(saved.last.mode, SplitMode.exclude);
    expect(saved.last.enabled, isTrue);
  });
  testWidgets('failed save does not change switch', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SplitPage(
          initial: SplitRules(),
          onSave: (_) async {
            throw StateError('test failure');
          },
        ),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(
      find.text('Не удалось сохранить изменения. Повторите действие.'),
      findsOneWidget,
    );
  });
}
