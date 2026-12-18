import 'package:material_ui/material_ui.dart';

@immutable
class AnimePalette extends ThemeExtension<AnimePalette> {
  const AnimePalette({
    required this.background,
    required this.surface1,
    required this.surface2,
    required this.surface3,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.glass,
    required this.glassBorder,
    required this.danger,
    required this.star,
  });

  final Color background;
  final Color surface1;
  final Color surface2;
  final Color surface3;
  final Color border;
  final Color borderStrong;
  final Color text;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color glass;
  final Color glassBorder;
  final Color danger;
  final Color star;

  static const dark = AnimePalette(
    background: Color(0xFF000000),
    surface1: Color(0xFF0A0A0A),
    surface2: Color(0xFF141414),
    surface3: Color(0xFF202020),
    border: Color(0x16FFFFFF),
    borderStrong: Color(0x24FFFFFF),
    text: Color(0xFFF5F5F5),
    textSecondary: Color(0xFFBDBDBD),
    textMuted: Color(0xFF777777),
    accent: Color(0xFF9CB9FF),
    accentStrong: Color(0xFF729BFF),
    accentSoft: Color(0x219CB9FF),
    glass: Color(0xBA080808),
    glassBorder: Color(0x18FFFFFF),
    danger: Color(0xFFE8899A),
    star: Color(0xFFFFD47E),
  );

  static const light = AnimePalette(
    background: Color(0xFFEAF0FA),
    surface1: Color(0xFFF1F5FC),
    surface2: Color(0xFFE3ECFA),
    surface3: Color(0xFFD6E2F5),
    border: Color(0x1F2B4878),
    borderStrong: Color(0x332B4878),
    text: Color(0xFF19263D),
    textSecondary: Color(0xFF465A78),
    textMuted: Color(0xFF7889A3),
    accent: Color(0xFF557FEA),
    accentStrong: Color(0xFF3567DC),
    accentSoft: Color(0x21557FEA),
    glass: Color(0xB8EFF5FF),
    glassBorder: Color(0xB3FFFFFF),
    danger: Color(0xFFE8899A),
    star: Color(0xFFFFD47E),
  );

  @override
  AnimePalette copyWith({
    Color? background,
    Color? surface1,
    Color? surface2,
    Color? surface3,
    Color? border,
    Color? borderStrong,
    Color? text,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentStrong,
    Color? accentSoft,
    Color? glass,
    Color? glassBorder,
    Color? danger,
    Color? star,
  }) => AnimePalette(
    background: background ?? this.background,
    surface1: surface1 ?? this.surface1,
    surface2: surface2 ?? this.surface2,
    surface3: surface3 ?? this.surface3,
    border: border ?? this.border,
    borderStrong: borderStrong ?? this.borderStrong,
    text: text ?? this.text,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    accent: accent ?? this.accent,
    accentStrong: accentStrong ?? this.accentStrong,
    accentSoft: accentSoft ?? this.accentSoft,
    glass: glass ?? this.glass,
    glassBorder: glassBorder ?? this.glassBorder,
    danger: danger ?? this.danger,
    star: star ?? this.star,
  );

  @override
  AnimePalette lerp(ThemeExtension<AnimePalette>? other, double t) {
    if (other is! AnimePalette) return this;
    return AnimePalette(
      background: Color.lerp(background, other.background, t)!,
      surface1: Color.lerp(surface1, other.surface1, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      text: Color.lerp(text, other.text, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentStrong: Color.lerp(accentStrong, other.accentStrong, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      glass: Color.lerp(glass, other.glass, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      star: Color.lerp(star, other.star, t)!,
    );
  }
}

abstract final class AppTheme {
  static ThemeData get dark => _theme(Brightness.dark, AnimePalette.dark);
  static ThemeData get light => _theme(Brightness.light, AnimePalette.light);

  static ThemeData _theme(Brightness brightness, AnimePalette palette) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: palette.accent,
      onPrimary: brightness == Brightness.dark
          ? const Color(0xFF101827)
          : Colors.white,
      secondary: palette.accentStrong,
      onSecondary: Colors.white,
      error: palette.danger,
      onError: const Color(0xFF101010),
      surface: palette.surface1,
      onSurface: palette.text,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.background,
      fontFamily: 'Segoe UI Variable',
      extensions: <ThemeExtension<dynamic>>[palette],
      textTheme: TextTheme(
        bodyLarge: TextStyle(color: palette.text, fontSize: 14),
        bodyMedium: TextStyle(color: palette.textSecondary, fontSize: 14),
        bodySmall: TextStyle(color: palette.textMuted, fontSize: 12),
        titleLarge: TextStyle(
          color: palette.text,
          fontSize: 31,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.7,
        ),
        headlineMedium: TextStyle(
          color: palette.text,
          fontSize: 42,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.8,
          height: 1.05,
        ),
      ),
      iconTheme: IconThemeData(color: palette.textSecondary, size: 20),
      dividerColor: palette.border,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 43),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          backgroundColor: palette.accent,
          foregroundColor: scheme.onPrimary,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 43),
          padding: const EdgeInsets.symmetric(horizontal: 17),
          backgroundColor: palette.surface2,
          foregroundColor: palette.text,
          side: BorderSide(color: palette.borderStrong),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surface3,
        contentTextStyle: TextStyle(color: palette.text, fontSize: 12.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

extension AnimePaletteOfContext on BuildContext {
  AnimePalette get animePalette => Theme.of(this).extension<AnimePalette>()!;
}
