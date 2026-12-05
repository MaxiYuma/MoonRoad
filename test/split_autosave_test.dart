import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/models/split_rules.dart';
import 'package:moonroad/split_page.dart';
import 'package:moonroad/ui/option_tile.dart';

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
    await tester.tap(find.byType(MoonRoadOptionTile));
    await tester.pumpAndSettle();
    expect(saved.single.enabled, isTrue);
    expect(saved.single.addresses, ['192.0.2.1/32']);
    await tester.tap(find.text('Исключить выбранные адреса из VPN'));
    await tester.pumpAndSettle();
    expect(saved.last.mode, SplitMode.exclude);
    expect(saved.last.enabled, isTrue);
    expect(find.text('Режим сохранён.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Режим сохранён.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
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
    await tester.tap(find.byType(MoonRoadOptionTile));
    await tester.pumpAndSettle();
    expect(tester.widget<MoonRoadOptionTile>(find.byType(MoonRoadOptionTile)).value, isFalse);
    expect(
      find.text('Не удалось сохранить изменения. Повторите действие.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось сохранить изменения. Повторите действие.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('disabled split mode can be saved without enabling split', (tester) async {
    final saved = <SplitRules>[];
    await tester.pumpWidget(MaterialApp(home: SplitPage(
      initial: SplitRules(addresses: ['192.0.2.1'], domains: ['example.org']),
      onSave: (next) async { saved.add(next); },
    )));
    await tester.tap(find.text('Исключить выбранные адреса из VPN'));
    await tester.pumpAndSettle();
    expect(saved.single.enabled, isFalse);
    expect(saved.single.mode, SplitMode.exclude);
    expect(saved.single.addresses, ['192.0.2.1/32']);
    expect(saved.single.domains, ['example.org']);
    expect(find.text('Полный туннель'), findsOneWidget);
    await tester.tap(find.text('Только выбранные адреса через VPN'));
    await tester.pumpAndSettle();
    expect(saved.last.mode, SplitMode.include);
    expect(saved.last.enabled, isFalse);
    await tester.tap(find.text('Исключить выбранные адреса из VPN'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MoonRoadOptionTile));
    await tester.pumpAndSettle();
    expect(saved.length, 4);
    expect(saved.last.enabled, isTrue);
    expect(saved.last.mode, SplitMode.exclude);
    expect(saved.last.addresses, ['192.0.2.1/32']);
    expect(saved.last.domains, ['example.org']);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('failed disabled mode save preserves previous mode', (tester) async {
    final saved = <SplitRules>[];
    await tester.pumpWidget(MaterialApp(home: SplitPage(
      initial: SplitRules(addresses: ['192.0.2.1']),
      onSave: (next) async {
        if (next.mode == SplitMode.exclude) throw StateError('test failure');
        saved.add(next);
      },
    )));
    await tester.tap(find.text('Исключить выбранные адреса из VPN'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(find.text('Не удалось сохранить изменения. Повторите действие.'), findsOneWidget);
    expect(find.text('Полный туннель'), findsOneWidget);
    await tester.tap(find.byType(MoonRoadOptionTile));
    await tester.pumpAndSettle();
    expect(saved.single.enabled, isTrue);
    expect(saved.single.mode, SplitMode.include);
    await tester.pumpWidget(const SizedBox());
  });
}
