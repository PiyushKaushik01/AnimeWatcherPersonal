import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Opens a modal bottom sheet that stays above the keyboard and is styled by
/// [MobileSheetShell]. Used by every shared desktop dialog that needs a touch
/// presentation on phones and tablets.
Future<T?> showMobileSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    useRootNavigator: true,
    isDismissible: dismissible,
    enableDrag: dismissible,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xB3000000),
    builder: builder,
  );
}

/// Rounded, keyboard-aware panel for content inside [showMobileSheet].
class MobileSheetShell extends StatelessWidget {
  const MobileSheetShell({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.maxWidth = 640,
    this.maxHeightFactor = 0.92,
    this.autofocus = true,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double maxWidth;
  final double maxHeightFactor;

  /// Reserved for future keyboard handling tweaks; sheets are always inset by
  /// the on-screen keyboard.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * maxHeightFactor;
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
          child: Material(
            color: p.surface1,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              side: BorderSide(color: Color(0x1FFFFFFF)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.borderStrong,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                Flexible(child: Padding(padding: padding, child: child)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Header row shared by mobile sheets: title, optional subtitle, close button.
class MobileSheetHeader extends StatelessWidget {
  const MobileSheetHeader({
    required this.title,
    this.subtitle,
    this.onClose,
    this.trailing,
    super.key,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onClose;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 21,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          ?trailing,
          IconButton(
            onPressed: onClose ?? () => Navigator.of(context).maybePop(),
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded, size: 20),
            style: IconButton.styleFrom(
              foregroundColor: p.textSecondary,
              backgroundColor: p.surface2,
              minimumSize: const Size(44, 44),
              shape: const CircleBorder(),
            ),
          ),
        ],
      ),
    );
  }
}
