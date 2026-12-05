import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/ui/moonroad_toast.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('notice collapses to zero, does not cover controls: $brightness', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final toast = MoonRoadToast();
      var taps = 0;
      await tester.pumpWidget(MaterialApp(theme: ThemeData(brightness: brightness), home: Scaffold(
        appBar: AppBar(title: const Text('MoonRoad')),
        body: Column(children: [
          MoonRoadToastHost(controller: toast),
          Expanded(child: Align(alignment: Alignment.topCenter, child: FilledButton(
            onPressed: () => taps++, child: const Text('Connect')))),
        ]),
        bottomNavigationBar: SizedBox(height: 76, child: TextButton(
          onPressed: () => taps++, child: const Text('Navigation'))),
      )));
      final button = find.text('Connect');
      final navigation = find.text('Navigation');
      final host = find.byType(MoonRoadToastHost);
      final before = tester.getRect(button);
      final navBefore = tester.getRect(navigation);
      expect(tester.getSize(host).height, 0);
      toast.show('A network message with a long description for a compact window.');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final openingHeight = tester.getSize(host).height;
      expect(openingHeight, greaterThan(0));
      await tester.pumpAndSettle();
      expect(tester.getSize(host).height, greaterThan(openingHeight));
      expect(tester.getRect(button).top, greaterThan(before.top));
      expect(tester.getRect(navigation), navBefore);
      expect(tester.getRect(host).bottom, lessThanOrEqualTo(tester.getRect(button).top));
      await tester.tap(button);
      await tester.tap(navigation);
      expect(taps, 2);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(toast.value, isNull);
      expect(tester.getSize(host).height, 0);
      expect(tester.getRect(button), before);
      expect(tester.getRect(navigation), navBefore);
      await tester.pumpWidget(const SizedBox());
      toast.dispose();
    });
  }

  testWidgets('replace during closing does not leave a stale card or gap', (tester) async {
    final toast = MoonRoadToast();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
      MoonRoadToastHost(controller: toast),
      const Expanded(child: SizedBox()),
    ]))));
    final host = find.byType(MoonRoadToastHost);
    toast.show('first');
    await tester.pumpAndSettle();
    toast.dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    toast.show('replacement');
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(find.text('replacement'), findsOneWidget);
    expect(tester.getSize(host).height, greaterThan(0));
    toast.dismiss();
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    toast.dispose();
  });
  testWidgets('replace, deduplicate, action and stale notice guard', (tester) async {
    final toast = MoonRoadToast();
    var actions = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
      MoonRoadToastHost(controller: toast),
      const Expanded(child: SizedBox()),
    ]))));
    toast.show('first');
    await tester.pumpAndSettle();
    final first = toast.value!;
    toast.show('first');
    expect(identical(toast.value, first), isTrue);
    toast.show('second', actionLabel: 'Open', onAction: () => actions++);
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsOneWidget);
    toast.invoke(first);
    expect(actions, 0);
    await tester.tap(find.byTooltip('Open'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.text('second'), findsNothing);
    toast.show('third', kind: MoonRoadToastKind.error);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('third'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('third'), findsNothing);
    toast.show('pending');
    await tester.pumpWidget(const SizedBox());
    toast.dispose();
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  });
}
