import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

class AmbientBackground extends StatefulWidget {
  const AmbientBackground({super.key});

  @override
  State<AmbientBackground> createState() => _AmbientBackgroundState();
}

class _AmbientBackgroundState extends State<AmbientBackground> {
  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final light = Theme.of(context).brightness == Brightness.light;
    final size = MediaQuery.sizeOf(context);

    // Dark mode is intentionally a flat black canvas: the old blue bloom,
    // grid and grain lifted the background off pure black and made every
    // image fade look muddy.
    if (!light) {
      return Positioned.fill(child: ColoredBox(color: palette.background));
    }

    return Positioned.fill(
      child: RepaintBoundary(
        child: IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: palette.background),
              _bloom(
                alignmentA: const Alignment(-0.75, -0.72),
                color: light
                    ? const Color(0x805289EB)
                    : const Color(0x334369B8),
                diameter: size.width * 0.45,
              ),
              _bloom(
                alignmentA: const Alignment(0.75, -0.35),
                color: light
                    ? const Color(0x66997FEB)
                    : const Color(0x266F4EA4),
                diameter: size.width * 0.4,
              ),
              _bloom(
                alignmentA: const Alignment(0.1, 0.76),
                color: light
                    ? const Color(0x4D46BFC6)
                    : const Color(0x1A308997),
                diameter: size.width * 0.48,
              ),
              _bloom(
                alignmentA: const Alignment(-0.9, 0.5),
                color: light
                    ? const Color(0x80FFFFFF)
                    : const Color(0x1491A4C6),
                diameter: size.width * 0.3,
              ),
              CustomPaint(painter: _AmbientOverlayPainter(light: light)),
              Positioned.fill(
                child: Transform.rotate(
                  angle: -math.pi / 12,
                  child: Align(
                    alignment: Alignment.center,
                    child: FractionallySizedBox(
                      widthFactor: 0.62,
                      heightFactor: 1.7,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: light
                                ? const [
                                    Colors.transparent,
                                    Color(0x14FFFFFF),
                                    Colors.transparent,
                                  ]
                                : const [
                                    Colors.transparent,
                                    Color(0x0AFFFFFF),
                                    Colors.transparent,
                                  ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              CustomPaint(painter: _GrainPainter(light: light)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bloom({
    required Alignment alignmentA,
    required Color color,
    required double diameter,
  }) => Align(
    alignment: alignmentA,
    child: RepaintBoundary(
      child: Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      ),
    ),
  );
}

class _AmbientOverlayPainter extends CustomPainter {
  const _AmbientOverlayPainter({required this.light});
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = light ? const Color(0x13718CBD) : const Color(0x167F96BE)
      ..strokeWidth = 0.7;
    const cell = 86.0;
    for (double x = 0; x <= size.width; x += cell) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y <= size.height; y += cell) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final vignette = Paint()
      ..shader = RadialGradient(
        colors: light
            ? const [Colors.transparent, Color(0x1A5473A5)]
            : const [Colors.transparent, Color(0x78000000)],
        stops: const [0.48, 1],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
  }

  @override
  bool shouldRepaint(covariant _AmbientOverlayPainter oldDelegate) =>
      oldDelegate.light != light;
}

class _GrainPainter extends CustomPainter {
  const _GrainPainter({required this.light});
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(31);
    final paint = Paint()
      ..color = light ? const Color(0x120A1A32) : const Color(0x12FFFFFF)
      ..strokeWidth = 0.75;
    for (var i = 0; i < 1100; i++) {
      canvas.drawPoints(ui.PointMode.points, [
        Offset(
          random.nextDouble() * size.width,
          random.nextDouble() * size.height,
        ),
      ], paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GrainPainter oldDelegate) =>
      oldDelegate.light != light;
}
