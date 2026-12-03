import 'package:material_ui/material_ui.dart';

/// One interactive target for the entire option. The glyph is purely visual.
class MoonRoadOptionTile extends StatelessWidget {
  const MoonRoadOptionTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.secondary,
    this.contentPadding,
    this.dense,
    this.checkbox = false,
  });

  final Widget title;
  final Widget? subtitle, secondary;
  final bool value, checkbox;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onChanged != null;
    final ink = value ? colors.primary : colors.outline;
    final indicator = ExcludeSemantics(
      child: IgnorePointer(
        child: Opacity(
          opacity: enabled ? 1 : .45,
          child: checkbox
              ? Icon(value ? Icons.check_box_rounded : Icons.check_box_outline_blank,
                  color: ink, size: 23)
              : Container(
                  width: 44,
                  height: 26,
                  padding: const EdgeInsets.all(3),
                  alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: value ? colors.primary : colors.surfaceContainerHighest,
                    border: Border.all(color: ink, width: 1.5),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: value ? colors.onPrimary : colors.outline,
                    ),
                  ),
                ),
        ),
      ),
    );
    return MergeSemantics(
      child: Semantics(
        checked: checkbox ? value : null,
        toggled: checkbox ? null : value,
        enabled: enabled,
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            enabled: enabled,
            dense: dense,
            contentPadding: contentPadding,
            leading: checkbox ? indicator : secondary,
            title: DefaultTextStyle.merge(
              style: TextStyle(color: colors.onSurface),
              child: title,
            ),
            subtitle: subtitle == null ? null : DefaultTextStyle.merge(
              style: TextStyle(color: colors.onSurfaceVariant),
              child: subtitle!,
            ),
            trailing: checkbox ? null : indicator,
            onTap: enabled ? () => onChanged!(!value) : null,
          ),
        ),
      ),
    );
  }
}
