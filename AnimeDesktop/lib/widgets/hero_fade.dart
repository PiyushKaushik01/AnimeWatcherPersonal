import 'package:material_ui/material_ui.dart';

/// Softens the bottom edge of a hero artwork into whatever is behind it.
///
/// A hero that ends in a solid background colour leaves a hard line against
/// the ambient backdrop (and a one-pixel seam in dark mode). Masking the
/// artwork's own alpha instead means the image, scrim and page background all
/// dissolve together, so no band or gap can appear at the hand-off.
class HeroFade extends StatelessWidget {
  const HeroFade({required this.child, this.fadeStart = 0.88, super.key});

  /// Where, as a fraction of the hero height, the fade begins.
  final double fadeStart;

  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (rect) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Colors.white, Colors.white, Color(0x00FFFFFF)],
      stops: [0, fadeStart, 1],
    ).createShader(rect),
    child: child,
  );
}
