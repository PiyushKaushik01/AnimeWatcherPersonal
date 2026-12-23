import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Shared loading placeholder with a slow travelling highlight.
///
/// The shimmer is painted with a translated [LinearGradient] in a single
/// [Container], so it stays cheap enough to show dozens of times in a grid.
/// When the platform asks for reduced motion the highlight rests still.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({
    this.width,
    this.height,
    this.radius = 8,
    super.key,
  });

  final double? width;
  final double? height;
  final double radius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (reduceMotion) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final base = palette.surface2;
    final highlight = Color.alphaBlend(
      palette.accent.withValues(alpha: 0.10),
      palette.surface3,
    );
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final wave = -1.2 + _controller.value * 2.4;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [base, base, highlight, base, base],
              stops: const [0.0, 0.32, 0.5, 0.68, 1.0],
              transform: _ShimmerTransform(wave),
            ),
          ),
        );
      },
    );
  }
}

class _ShimmerTransform extends GradientTransform {
  const _ShimmerTransform(this.shift);

  /// -1.2 (wave entering from the left) to 1.2 (leaving on the right).
  final double shift;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * shift, 0, 0);
}

/// A short fade-and-rise used when a loading state swaps to real content.
class AppFadeSwitcher extends StatelessWidget {
  const AppFadeSwitcher({
    required this.child,
    this.duration = const Duration(milliseconds: 280),
    super.key,
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (reduceMotion) return child;
    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topLeft,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.018),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}
