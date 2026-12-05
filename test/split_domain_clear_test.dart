import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/l10n/strings.dart';
import 'package:moonroad/models/split_rules.dart';
import 'package:moonroad/split_page.dart';

void main() {
  const label = 'Удалить все домены';
  final initial = SplitRules(enabled: true, mode: SplitMode.include,
      addresses: ['192.0.2.0/24', '2001:db8::/32'],
      domains: ['example.org', 'example.net']);

  Future<void> open(WidgetTester tester, SplitRules rules,
      Future<void> Function(SplitRules) save) async {
    appLanguage.value = 'ru';
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      appLanguage.value = 'ru';
    });
    await tester.pumpWidget(MaterialApp(home: SplitPage(initial: rules, onSave: save)));
    await tester.pumpAndSettle();
  }
  Future<void> press(WidgetTester tester, String title) async {
    await tester.ensureVisible(find.text(title));
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }
  Future<void> finish(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }
  ListTile tile(WidgetTester tester, String title) => tester.widget<ListTile>(
      find.ancestor(of: find.text(title), matching: find.byType(ListTile)));

  testWidgets('clear only domains, preserve IPs, mode and enabled state', (tester) async {
    final saved = <SplitRules>[];
    await open(tester, initial, (r) async { saved.add(r); });
    await press(tester, label);
    expect(find.text('Удалить все домены?'), findsOneWidget);
    await press(tester, 'Удалить все');
    expect(saved, hasLength(1));
    expect(saved.single.domains, isEmpty);
    expect(saved.single.addresses, initial.addresses);
    expect(saved.single.mode, initial.mode);
    expect(saved.single.enabled, isTrue);
    expect(tile(tester, label).onTap, isNull);
    expect(tile(tester, 'Удалить все IP-адреса').onTap, isNotNull);
    await finish(tester);
  });
  testWidgets('cancel and save failure retain existing domain rules', (tester) async {
    var calls = 0;
    await open(tester, initial, (_) async { calls++; throw StateError('fixture'); });
    await press(tester, label);
    await press(tester, 'Отмена');
    expect(calls, 0);
    await press(tester, label);
    await press(tester, 'Удалить все');
    expect(calls, 1);
    expect(tile(tester, label).onTap, isNotNull);
    expect(find.text('2 правил'), findsOneWidget);
    await finish(tester);
  });
  testWidgets('empty domains disable only domain deletion', (tester) async {
    await open(tester, SplitRules(addresses: ['192.0.2.1']), (_) async {
      fail('disabled action must not save');
    });
    expect(tile(tester, label).onTap, isNull);
    expect(tile(tester, 'Удалить все IP-адреса').onTap, isNotNull);
    await finish(tester);
  });
  testWidgets('clear last include rule prevents a later connection', (tester) async {
    final saved = <SplitRules>[];
    await open(tester, SplitRules(enabled: true, domains: ['example.org']),
        (r) async { saved.add(r); });
    await press(tester, label);
    await press(tester, 'Удалить все');
    expect(saved.single.emptyInclude, isTrue);
    expect(find.text('Добавьте хотя бы одно правило для подключения.'), findsOneWidget);
    await finish(tester);
  });
  testWidgets('routing caveats are collapsed, not removed', (tester) async {
    await open(tester, SplitRules(enabled: true, addresses: ['192.0.2.1']), (_) async {});
    const note = 'В списке нет IPv6. Для полного охвата сервиса могут понадобиться IPv6-адреса.';
    expect(find.text(note), findsNothing);
    await tester.scrollUntilVisible(find.text('Особенности маршрутизации'), 150,
        scrollable: find.byType(Scrollable).first);
    await press(tester, 'Особенности маршрутизации');
    expect(find.text(note), findsOneWidget);
    await finish(tester);
  });
  test('domain clear labels are localized', () {
    expect(translate(label, 'en'), 'Delete all domains');
    expect(translate('Удалить все домены?', 'en'), 'Delete all domains?');
  });
}
