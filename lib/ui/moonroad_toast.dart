import 'dart:async';
import 'package:material_ui/material_ui.dart';

enum MoonRoadToastKind { success, error, warning, info }

class MoonRoadNotice {
  const MoonRoadNotice(this.message, this.kind, this.actionLabel, this.onAction);
  final String message;
  final MoonRoadToastKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// One notice per screen. No root overlay, no global owner or stale context.
class MoonRoadToast extends ValueNotifier<MoonRoadNotice?> {
  MoonRoadToast() : super(null);
  Timer? _timer;
  bool _disposed = false;

  void show(String message, {MoonRoadToastKind kind = MoonRoadToastKind.info,
    String? actionLabel, VoidCallback? onAction, Duration? duration}) {
    if (_disposed) return;
    final current = value;
    if (current != null && current.message == message && current.kind == kind &&
        current.onAction == null && onAction == null) return;
    _timer?.cancel();
    final notice = MoonRoadNotice(message, kind, actionLabel, onAction);
    value = notice;
    _timer = Timer(duration ?? (onAction != null ? const Duration(seconds: 5)
        : kind == MoonRoadToastKind.error || kind == MoonRoadToastKind.warning
        ? const Duration(seconds: 4) : const Duration(milliseconds: 2500)), () {
      if (!_disposed && identical(value, notice)) dismiss();
    });
  }

  void invoke(MoonRoadNotice notice) {
    if (_disposed || !identical(value, notice)) return;
    final action = notice.onAction;
    dismiss();
    action?.call();
  }

  void dismiss() {
    _timer?.cancel();
    _timer = null;
    if (!_disposed) value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// A floating-style card in normal layout, not an overlay. Its height is
/// exactly zero when idle; while visible it never covers page controls.
class MoonRoadToastHost extends StatefulWidget {
  const MoonRoadToastHost({super.key, required this.controller});
  final MoonRoadToast controller;

  @override
  State<MoonRoadToastHost> createState() => _MoonRoadToastHostState();
}

class _MoonRoadToastHostState extends State<MoonRoadToastHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  late final CurvedAnimation _curve;
  late final Animation<Offset> _slide;
  MoonRoadNotice? _shown;

  @override
  void initState() {
    super.initState();
    _shown = widget.controller.value;
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
      value: _shown == null ? 0 : 1,
    )..addStatusListener(_onMotionStatus);
    _curve = CurvedAnimation(parent: _motion, curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic);
    _slide = Tween<Offset>(begin: const Offset(0, -0.24), end: Offset.zero)
        .animate(_curve);
    widget.controller.addListener(_onNotice);
  }

  void _onMotionStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && widget.controller.value == null &&
        _shown != null && mounted) {
      setState(() => _shown = null);
    }
  }

  void _onNotice() {
    final current = widget.controller.value;
    if (current != null) {
      setState(() => _shown = current);
      // A replacement keeps the current expansion instead of collapsing first.
      _motion.forward();
    } else {
      // Disable actions immediately, even while the old card is animating out.
      setState(() {});
      _motion.reverse();
    }
  }

  @override
  void didUpdateWidget(covariant MoonRoadToastHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onNotice);
      widget.controller.addListener(_onNotice);
      _onNotice();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onNotice);
    _motion.removeStatusListener(_onMotionStatus);
    _curve.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = _shown;
    if (notice == null) return const SizedBox.shrink();
    final current = identical(widget.controller.value, notice);
    return SizeTransition(
      sizeFactor: _curve,
      axisAlignment: -1,
      child: IgnorePointer(
        ignoring: !current,
        child: ExcludeSemantics(
          excluding: !current,
          child: FadeTransition(
            opacity: _curve,
            child: SlideTransition(
              position: _slide,
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: _NoticeCard(key: ObjectKey(notice), notice: notice,
                    controller: widget.controller),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({super.key, required this.notice, required this.controller});
  final MoonRoadNotice notice;
  final MoonRoadToast controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (symbol, tint) = switch (notice.kind) {
      MoonRoadToastKind.success => (Icons.check_circle_outline, colors.primary),
      MoonRoadToastKind.error => (Icons.error_outline, colors.error),
      MoonRoadToastKind.warning => (Icons.warning_amber_outlined, colors.tertiary),
      MoonRoadToastKind.info => (Icons.info_outline, colors.primary),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(children: [
            Icon(symbol, color: tint, size: 19),
            const SizedBox(width: 8),
            Expanded(child: Semantics(liveRegion: true, child: Tooltip(
              message: notice.message,
              child: Text(notice.message, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSurface, fontSize: 13)),
            ))),
            if (notice.actionLabel != null && notice.onAction != null)
              IconButton(tooltip: notice.actionLabel, icon: const Icon(Icons.arrow_forward, size: 19),
                onPressed: () => controller.invoke(notice)),
          ]),
        ),
      ),
    );
  }
}
