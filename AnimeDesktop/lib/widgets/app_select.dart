import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// One row in an [AppSelect] menu.
class AppSelectItem<T> {
  const AppSelectItem({
    required this.value,
    required this.label,
    this.icon,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;
}

typedef AppSelectTrigger =
    Widget Function(BuildContext context, bool isOpen, VoidCallback toggle);

/// A dropdown that uses the app's palette for both the trigger and the popup.
///
/// Every selection menu in the app goes through this widget so the popup
/// background, border, radius, spacing, hover state and selected state match
/// the box that opened it. The trigger itself is supplied by the caller, so
/// each field keeps its own size and surface.
class AppSelect<T> extends StatelessWidget {
  const AppSelect({
    required this.value,
    required this.items,
    required this.onChanged,
    required this.triggerBuilder,
    this.menuWidth,
    this.alignmentOffset = const Offset(0, 6),
    this.tooltip,
    super.key,
  });

  final T? value;
  final List<AppSelectItem<T>> items;
  final ValueChanged<T> onChanged;
  final AppSelectTrigger triggerBuilder;
  final double? menuWidth;
  final Offset alignmentOffset;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Bounded triggers (dialog fields, panel rows) get a popup that matches
        // their width. Shrink-wrapped triggers use the preferred menu width.
        final boundedWidth =
            constraints.hasBoundedWidth && constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : null;
        final width = menuWidth ?? boundedWidth;
        final trigger = MenuAnchor(
          alignmentOffset: alignmentOffset,
          style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(palette.surface1),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            shadowColor: const WidgetStatePropertyAll(Color(0x66000000)),
            elevation: const WidgetStatePropertyAll(14),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(vertical: 6, horizontal: 6),
            ),
            minimumSize: WidgetStatePropertyAll(Size(width ?? 0, 0)),
            maximumSize: WidgetStatePropertyAll(
              Size(width ?? double.infinity, 320),
            ),
            side: WidgetStatePropertyAll(
              BorderSide(color: palette.borderStrong),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          menuChildren: [
            for (final item in items)
              MenuItemButton(
                onPressed: item.enabled ? () => onChanged(item.value) : null,
                style: _itemStyle(palette, item.value == value),
                leadingIcon: item.icon == null
                    ? null
                    : Icon(
                        item.icon,
                        size: 16,
                        color: item.value == value
                            ? palette.accent
                            : palette.textMuted,
                      ),
                trailingIcon: item.value == value
                    ? Icon(Icons.check_rounded, size: 15, color: palette.accent)
                    : null,
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: item.enabled
                        ? (item.value == value
                              ? palette.accent
                              : palette.textSecondary)
                        : palette.textMuted,
                    fontSize: 12.5,
                    fontWeight: item.value == value
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
          ],
          builder: (context, controller, child) =>
              triggerBuilder(context, controller.isOpen, () {
                if (controller.isOpen) {
                  controller.close();
                } else {
                  controller.open();
                }
              }),
        );
        final message = tooltip;
        if (message == null) return trigger;
        return Tooltip(message: message, child: trigger);
      },
    );
  }

  static ButtonStyle _itemStyle(AnimePalette palette, bool selected) =>
      ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused) ||
              states.contains(WidgetState.pressed)) {
            return palette.accentSoft;
          }
          if (selected) return palette.accentSoft.withValues(alpha: 0.45);
          return Colors.transparent;
        }),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
}
