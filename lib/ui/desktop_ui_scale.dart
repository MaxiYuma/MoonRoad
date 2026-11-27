import 'package:flutter/widgets.dart';

/// Layout-only scaling, based on logical window size, not physical pixels.
abstract final class DesktopUiScale {
  static double factor(double width, double height) {
    final horizontal = ((width - 1200) / 600).clamp(0.0, 1.0).toDouble();
    final vertical = ((height - 720) / 240).clamp(0.0, 1.0).toDouble();
    final available = horizontal < vertical ? horizontal : vertical;
    return 1.0 + 0.25 * available;
  }

  static double of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return factor(size.width, size.height);
  }
}

/// Compose our desktop enlargement with the platform accessibility scaler.
final class DesktopTextScaler extends TextScaler {
  const DesktopTextScaler(this.platform, this.factor);

  final TextScaler platform;
  final double factor;

  @override
  double scale(double fontSize) => platform.scale(fontSize * factor);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is DesktopTextScaler &&
      other.platform == platform &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(platform, factor);
}

/// The upper dashboard uses its natural height; the chart fills what remains.
/// SliverFillRemaining falls back to scrolling if the minimum content is taller
/// than the viewport (short windows, large accessibility text, long statuses).
class DesktopDashboard extends StatelessWidget {
  const DesktopDashboard({
    super.key,
    required this.horizontalPadding,
    required this.verticalPadding,
    required this.top,
    required this.bottom,
  });

  final double horizontalPadding;
  final double verticalPadding;
  final Widget top;
  final Widget bottom;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    primary: false,
    slivers: [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          verticalPadding,
          horizontalPadding,
          0,
        ),
        sliver: SliverToBoxAdapter(child: top),
      ),
      SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            0,
            horizontalPadding,
            verticalPadding,
          ),
          child: bottom,
        ),
      ),
    ],
  );
}
