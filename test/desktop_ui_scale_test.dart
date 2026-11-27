import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novalink/ui/desktop_ui_scale.dart';

void main() {
  test('compact and short windows retain existing UI size', () {
    expect(DesktopUiScale.factor(440, 720), 1.0);
    expect(DesktopUiScale.factor(1199, 1080), 1.0);
    expect(DesktopUiScale.factor(1920, 720), 1.0);
  });
  test('desktop scaling is gradual and bounded on both axes', () {
    expect(DesktopUiScale.factor(1440, 900), closeTo(1.1, 0.00001));
    expect(DesktopUiScale.factor(1800, 840), closeTo(1.125, 0.00001));
    expect(DesktopUiScale.factor(1920, 1080), 1.25);
    expect(DesktopUiScale.factor(3840, 2160), 1.25);
  });
  test('accessibility text scaling is preserved', () {
    const a = DesktopTextScaler(TextScaler.linear(1.2), 1.25);
    const b = DesktopTextScaler(TextScaler.linear(1.2), 1.25);
    expect(a.scale(16), closeTo(24, 0.00001));
    expect(a, b);
    expect(a.hashCode, b.hashCode);
  });
  testWidgets('scale updates when logical window dimensions change', (
    tester,
  ) async {
    double? observed;
    Widget view(Size size) => MediaQuery(
      data: MediaQueryData(size: size),
      child: Builder(
        builder: (context) {
          observed = DesktopUiScale.of(context);
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pumpWidget(view(const Size(440, 720)));
    expect(observed, 1.0);
    await tester.pumpWidget(view(const Size(1920, 1080)));
    expect(observed, 1.25);
  });

  testWidgets('dashboard fills available height without unnecessary scroll', (
    tester,
  ) async {
    final scrollKey = GlobalKey();
    const chartKey = ValueKey('chart');
    const footerKey = ValueKey('footer');
    Widget view(double height) => Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 700,
          height: height,
          child: DesktopDashboard(
            key: scrollKey,
            horizontalPadding: 16,
            verticalPadding: 14,
            top: const SizedBox(height: 420),
            bottom: Column(
              children: [
                const SizedBox(height: 40),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 64),
                    child: const SizedBox(key: chartKey),
                  ),
                ),
                const SizedBox(key: footerKey, height: 24),
              ],
            ),
          ),
        ),
      ),
    );
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(scrollKey),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    await tester.pumpWidget(view(580));
    expect(tester.takeException(), isNull);
    expect(position().maxScrollExtent, closeTo(0, .01));
    expect(
      tester.getSize(find.byKey(chartKey)).height,
      greaterThanOrEqualTo(64),
    );
    expect(
      tester.getBottomLeft(find.byKey(footerKey)).dy,
      lessThanOrEqualTo(580),
    );
    await tester.pumpWidget(view(550));
    expect(tester.takeException(), isNull);
    expect(position().maxScrollExtent, greaterThan(0));
    position().jumpTo(position().maxScrollExtent);
    await tester.pump();
    expect(
      tester.getBottomLeft(find.byKey(footerKey)).dy,
      lessThanOrEqualTo(550),
    );
  });
}
