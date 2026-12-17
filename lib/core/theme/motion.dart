import 'package:material_ui/material_ui.dart';

/// Motion tokens: the single source of truth for every animation in the app.
abstract final class Motion {
  /// Appear, open, pop. Overshoots and settles.
  static const bounce = Cubic(.34, 1.56, .64, 1);
  static const bounceDuration = Duration(milliseconds: 420);

  /// Move, resize, layout changes.
  static const soft = Cubic(.22, 1.2, .36, 1);
  static const softDuration = Duration(milliseconds: 360);

  /// Exit, close. Dips back before leaving; ~30 % faster than the open.
  static const exit = Cubic(.36, 0, .66, -.56);
  static const exitDuration = Duration(milliseconds: 260);

  /// Tap feedback.
  static const press = Curves.easeOut;
  static const pressDuration = Duration(milliseconds: 140);
  static const pressScale = .94;

  /// Gentle curve for things that must not bounce (text being read, numbers).
  static const calm = Curves.easeOutCubic;
  static const calmDuration = Duration(milliseconds: 240);

  /// Stagger between list items; only the first [staggerCap] are delayed.
  static const stagger = Duration(milliseconds: 50);
  static const staggerCap = 8;

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// Duration that collapses to a short fade when the OS asks for less motion.
  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? const Duration(milliseconds: 120) : d;

  static Curve curveOf(BuildContext context, Curve c) =>
      reduced(context) ? Curves.linear : c;
}
