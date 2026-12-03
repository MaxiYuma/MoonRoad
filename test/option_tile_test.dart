import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:moonroad/ui/option_tile.dart';

void main() {
  testWidgets('row and passive checkbox indicator each toggle once', (tester) async {
    var count = 0;
    var value = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, setState) => MoonRoadOptionTile(
        title: const Text('Option'), value: value, checkbox: true,
        onChanged: (next) => setState(() { count++; value = next; }),
      ),
    ))));
    final tile = tester.widget<mui.ListTile>(find.byType(mui.ListTile));
    expect(tile.shape, const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    ));
    await tester.tap(find.text('Option'));
    await tester.pump();
    expect(count, 1);
    expect(value, true);
    await tester.tapAt(tester.getCenter(find.byIcon(Icons.check_box_rounded)));
    await tester.pump();
    expect(count, 2);
    expect(value, false);
    expect(find.byType(Checkbox), findsNothing);
  });
  testWidgets('disabled option does not have an active tap', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:
      MoonRoadOptionTile(title: Text('Disabled'), value: false, onChanged: null, checkbox: true),
    )));
    final tile = tester.widget<mui.ListTile>(find.byType(mui.ListTile));
    expect(tile.enabled, false);
    expect(tile.onTap, isNull);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    await tester.tap(find.text('Disabled'));
    await tester.pump();
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(find.byIcon(Icons.check_box_rounded), findsNothing);
  });
}
