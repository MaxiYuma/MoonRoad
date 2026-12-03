import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/ui/moonroad_toast.dart';

void main() {
  testWidgets('one toast, replacement, action and expiry', (tester) async {
    late BuildContext context;
    var actions = 0;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) {
      context = ctx;
      return const Scaffold(body: Text('page'));
    })));
    MoonRoadToast.show(context, 'first');
    await tester.pumpAndSettle();
    expect(find.text('first'), findsOneWidget);
    MoonRoadToast.show(context, 'second', actionLabel: 'Open', onAction: () => actions++);
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.text('second'), findsNothing);
    MoonRoadToast.show(context, 'third');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('third'), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });
}
