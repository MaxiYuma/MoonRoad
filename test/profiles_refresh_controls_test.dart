import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/l10n/strings.dart';
import 'package:moonroad/profiles.dart';

void main() {
  testWidgets('refresh remains enabled when profile edits are locked', (tester) async {
    appLanguage.value = 'ru';
    addTearDown(() => appLanguage.value = 'ru');
    final subscription = MoonRoadProfile.parse(
      'vless://00000000-0000-4000-8000-000000000001@example.org:443?security=tls#Subscription'
    ).fromSubscription('https://example.org/sub', DateTime.utc(2026));
    final staticKey = MoonRoadProfile.parse(
      'vless://00000000-0000-4000-8000-000000000002@example.org:443?security=tls#Static');
    var single = 0, all = 0;
    Future<void> open(bool refreshing) => tester.pumpWidget(MaterialApp(home: Scaffold(body: ProfilesPage(
      profiles: [subscription, staticKey], selected: subscription, busy: true, refreshBusy: refreshing,
      onImport: (_) async { fail('import locked'); }, onSubscription: (_) async { fail('import locked'); },
      onSelect: (_) async { fail('selection locked'); }, onDelete: (_) async { fail('delete locked'); },
      onRefresh: (_) async { single++; }, onRefreshAll: () async { all++; },
    ))));
    Finder icon(String label) => find.byWidgetPredicate((w) => w is IconButton && w.tooltip == label);
    await open(false);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(icon('Обновить профиль')).onPressed, isNotNull);
    expect(tester.widget<IconButton>(icon('Обновить все подписки')).onPressed, isNotNull);
    expect(tester.widget<IconButton>(icon('VLESS-ключи не обновляются. Для обновления используйте подписку.')).onPressed, isNull);
    for (final button in tester.widgetList<IconButton>(icon('Удалить'))) {
      expect(button.onPressed, isNull);
    }
    await tester.tap(icon('Обновить профиль'));
    await tester.tap(icon('Обновить все подписки'));
    expect(single, 1);
    expect(all, 1);
    await open(true);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(icon('Обновить профиль')).onPressed, isNull);
    expect(tester.widget<IconButton>(icon('Обновить все подписки')).onPressed, isNull);
  });
  test('new interface strings have English translations', () {
    for (final text in ['Сеть ещё не проверена', 'Есть сетевые события.',
      'Правила применяются при следующем подключении.', 'Особенности маршрутизации',
      'Подписка обновлена. Изменения при следующем подключении.',
      'Обновление подписки…', 'Не удалось обновить подписку.', '2 правил',
      'Будет удалено правил: 2.']) {
      expect(translate(text, 'en'), isNot(text), reason: text);
    }
  });
}
