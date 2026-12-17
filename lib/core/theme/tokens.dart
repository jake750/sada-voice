import 'package:material_ui/material_ui.dart';

/// Colour tokens. Warm ink neutrals, one ember accent. See docs/DESIGN.md.
@immutable
class SadaPalette extends ThemeExtension<SadaPalette> {
  const SadaPalette({
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.hairline,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentInk,
    required this.onAccent,
    required this.accentSoft,
    required this.success,
    required this.danger,
    required this.marker,
  });

  final Color canvas;
  final Color surface;
  final Color raised;
  final Color hairline;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  /// Ember: record control, primary action, the word being played.
  final Color accent;

  /// Accent used as text on [canvas] (meets 4.5:1).
  final Color accentInk;
  final Color onAccent;
  final Color accentSoft;
  final Color success;
  final Color danger;

  /// Marker-pen highlight behind the word currently playing.
  final Color marker;

  static const light = SadaPalette(
    canvas: Color(0xFFF6F4EF),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEFECE5),
    hairline: Color(0x141B1A17),
    textPrimary: Color(0xFF1B1A17),
    textSecondary: Color(0xFF5C5850),
    textMuted: Color(0xFF6E6A61), // 4.5:1 on raised, the lightest surface it sits on
    accent: Color(0xFFE0532F),
    accentInk: Color(0xFFB23E1F),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0x1FE0532F),
    success: Color(0xFF35784C),
    danger: Color(0xFFBC3F2C),
    marker: Color(0x40F2A65A),
  );

  static const dark = SadaPalette(
    canvas: Color(0xFF121211),
    surface: Color(0xFF1A1918),
    raised: Color(0xFF232220),
    hairline: Color(0x17EDEBE6),
    textPrimary: Color(0xFFEDEBE6),
    textSecondary: Color(0xFFA8A39A),
    textMuted: Color(0xFF8E8980),
    accent: Color(0xFFEE6440),
    accentInk: Color(0xFFF28766),
    onAccent: Color(0xFF1B0F0B),
    accentSoft: Color(0x29EE6440),
    success: Color(0xFF6DBB86),
    danger: Color(0xFFE5705C),
    marker: Color(0x40F2A65A),
  );

  @override
  SadaPalette copyWith() => this;

  @override
  SadaPalette lerp(ThemeExtension<SadaPalette>? other, double t) {
    if (other is! SadaPalette) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return SadaPalette(
      canvas: l(canvas, other.canvas),
      surface: l(surface, other.surface),
      raised: l(raised, other.raised),
      hairline: l(hairline, other.hairline),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textMuted: l(textMuted, other.textMuted),
      accent: l(accent, other.accent),
      accentInk: l(accentInk, other.accentInk),
      onAccent: l(onAccent, other.onAccent),
      accentSoft: l(accentSoft, other.accentSoft),
      success: l(success, other.success),
      danger: l(danger, other.danger),
      marker: l(marker, other.marker),
    );
  }
}

/// 4 pt spacing scale.
abstract final class Space {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double page = 20;
}

abstract final class Radii {
  static const double control = 12;
  static const double card = 20;
  static const double sheet = 28;
}

extension SadaThemeX on BuildContext {
  SadaPalette get palette => Theme.of(this).extension<SadaPalette>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

/// Mono figures for timers and durations.
const monoFigures = TextStyle(
  fontFamily: 'PlexMono',
  fontFeatures: [FontFeature.tabularFigures()],
);
