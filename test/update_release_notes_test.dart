import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonroad/ui/update_release_notes.dart';

void main() {
  testWidgets('release notes format headings, bullets and inline markup', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:
      UpdateReleaseNotes(notes: '### Исправления\n- **VPN**\n- `MoonRoad.exe`\n---\nEnglish'),
    )));
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.textSpan!.toPlainText(), 'Исправления\n• VPN\n• MoonRoad.exe\n\nEnglish');
  });

  testWidgets('release notes never activate URLs or HTML', (tester) async {
    const body = '<script>test</script>\n[link](https://example.com)';
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:
      UpdateReleaseNotes(notes: body),
    )));
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.textSpan!.toPlainText(), body);
  });
}
