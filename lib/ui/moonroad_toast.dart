import 'dart:async';
import 'package:flutter/scheduler.dart' show TickerCanceled;
import 'package:material_ui/material_ui.dart';

enum MoonRoadToastKind { success, error, warning, info }

/// One non-modal notice per application. Never participates in page layout.
class MoonRoadToast {
  static OverlayEntry? _entry;
  static BuildContext? _owner;
  static Timer? _timer;
  static GlobalKey<_ToastCardState>? _card;

  static void show(BuildContext context, String message, {
    MoonRoadToastKind kind = MoonRoadToastKind.info,
    String closeLabel = 'Close',
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    if (!context.mounted) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _remove();
    final theme = Theme.of(context);
    final key = GlobalKey<_ToastCardState>();
    final entry = OverlayEntry(builder: (_) => Positioned(
      right: 16, bottom: 16, left: 16,
      child: SafeArea(top: false, child: Align(
        alignment: Alignment.bottomRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Theme(data: theme, child: _ToastCard(
            key: key, message: message, kind: kind, closeLabel: closeLabel,
            actionLabel: actionLabel,
            onAction: onAction == null ? null : () { _remove(); onAction(); },
            onClose: () => _dismiss(key),
          )),
        ),
      )),
    ));
    _owner = context;
    _card = key;
    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(duration ?? Duration(seconds: onAction != null ? 5 : 3),
        () => _dismiss(key));
  }

  static void dismissFor(BuildContext context) {
    if (identical(_owner, context)) _remove();
  }

  static void _dismiss(GlobalKey<_ToastCardState> key) {
    if (!identical(_card, key)) return;
    final state = key.currentState;
    if (state == null) { _remove(); return; }
    state.hide(() { if (identical(_card, key)) _remove(); });
  }

  static void _remove() {
    _timer?.cancel();
    _timer = null;
    final old = _entry;
    _entry = null;
    _owner = null;
    _card = null;
    if (old != null) { old.remove(); old.dispose(); }
  }
}

class _ToastCard extends StatefulWidget {
  final String message, closeLabel;
  final MoonRoadToastKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onClose;
  const _ToastCard({super.key, required this.message, required this.kind,
    required this.closeLabel, required this.onClose, this.actionLabel, this.onAction});
  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard> with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(vsync: this,
    duration: const Duration(milliseconds: 160))..forward();
  bool _hiding = false;
  Future<void> hide(VoidCallback done) async {
    if (_hiding) return;
    _hiding = true;
    try { await _animation.reverse().orCancel; } on TickerCanceled { return; }
    if (mounted) done();
  }
  @override
  void dispose() { _animation.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (symbol, tint) = switch (widget.kind) {
      MoonRoadToastKind.success => (Icons.check_circle_outline, colors.primary),
      MoonRoadToastKind.error => (Icons.error_outline, colors.error),
      MoonRoadToastKind.warning => (Icons.warning_amber_outlined, colors.tertiary),
      MoonRoadToastKind.info => (Icons.info_outline, colors.primary),
    };
    return FadeTransition(opacity: _animation, child: Material(
      color: colors.surface, elevation: 8, borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.outlineVariant)),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: Semantics(liveRegion: true, child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(symbol, color: tint, size: 22),
            const SizedBox(width: 10),
            Flexible(child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.message, style: TextStyle(color: colors.onSurface, fontSize: 13)),
                if (widget.actionLabel != null && widget.onAction != null)
                  TextButton(onPressed: widget.onAction, child: Text(widget.actionLabel!)),
              ])),
            IconButton(tooltip: widget.closeLabel, onPressed: widget.onClose,
              icon: const Icon(Icons.close, size: 18)),
          ],
        )),
      ),
    ));
  }
}
