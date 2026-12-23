import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'tokens.dart';

abstract final class AppTheme {
  static ThemeData light() => _build(SadaPalette.light, Brightness.light);
  static ThemeData dark() => _build(SadaPalette.dark, Brightness.dark);

  static ThemeData _build(SadaPalette p, Brightness b) {
    final scheme = ColorScheme(
      brightness: b,
      primary: p.accent,
      onPrimary: p.onAccent,
      secondary: p.textSecondary,
      onSecondary: p.canvas,
      error: p.danger,
      onError: p.onAccent,
      surface: p.surface,
      onSurface: p.textPrimary,
      surfaceContainerLowest: p.canvas,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.raised,
      surfaceContainerHighest: p.raised,
      onSurfaceVariant: p.textSecondary,
      outline: p.textMuted,
      outlineVariant: p.hairline,
    );

    // Hierarchy from size and colour, weights 400/500 only.
    final text = TextTheme(
      // Spacing 0, said out loud: Material adds up to half a pixel between
      // letters otherwise, which pulls joined Arabic letters apart.
      displaySmall: TextStyle(fontSize: 34, height: 1.15, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textPrimary),
      headlineSmall: TextStyle(fontSize: 24, height: 1.25, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textPrimary),
      titleLarge: TextStyle(fontSize: 20, height: 1.3, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textPrimary),
      titleMedium: TextStyle(fontSize: 16, height: 1.35, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textPrimary),
      titleSmall: TextStyle(fontSize: 14, height: 1.35, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textPrimary),
      bodyLarge: TextStyle(fontSize: 17, height: 1.65, letterSpacing: 0, fontWeight: FontWeight.w400, color: p.textPrimary),
      bodyMedium: TextStyle(fontSize: 15, height: 1.5, letterSpacing: 0, fontWeight: FontWeight.w400, color: p.textSecondary),
      bodySmall: TextStyle(fontSize: 13, height: 1.45, letterSpacing: 0, fontWeight: FontWeight.w400, color: p.textMuted),
      labelLarge: TextStyle(fontSize: 15, height: 1.2, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textPrimary),
      labelMedium: TextStyle(fontSize: 13, height: 1.2, letterSpacing: 0, fontWeight: FontWeight.w500, color: p.textSecondary),
      labelSmall: TextStyle(fontSize: 12, height: 1.2, letterSpacing: 0, fontWeight: FontWeight.w400, color: p.textMuted),
    // Here too, not only in ThemeData below: bars, buttons and dialogs take
    // their style as it is, and showed the phone's font instead of Plex.
    ).apply(fontFamily: 'Plex');

    final controlShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.control));

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      fontFamily: 'Plex',
      textTheme: text,
      scaffoldBackgroundColor: p.canvas,
      canvasColor: p.canvas,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      dividerColor: p.hairline,
      dividerTheme: DividerThemeData(color: p.hairline, thickness: 1, space: 1),
      extensions: [p],
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        surfaceTintColor: Colors.transparent,
        foregroundColor: p.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        systemOverlayStyle: systemBars(b),
      ),
      iconTheme: IconThemeData(color: p.textSecondary, size: 20),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.textPrimary,
          foregroundColor: p.canvas,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: Space.xl),
          shape: controlShape,
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          side: BorderSide(color: p.hairline.withValues(alpha: .16)),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: Space.lg),
          shape: controlShape,
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accentInk,
          minimumSize: const Size(44, 44),
          shape: controlShape,
          textStyle: text.labelLarge,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.raised,
        hintStyle: text.bodyMedium?.copyWith(color: p.textMuted),
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.control), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.control),
          borderSide: BorderSide(color: p.accent, width: 1.5),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onAccent : p.textMuted),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.raised),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.accent,
        linearTrackColor: p.raised,
        circularTrackColor: p.raised,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // Above the record button and the player: a message used to cover
        // them for as long as it showed.
        insetPadding: const EdgeInsets.fromLTRB(Space.page, Space.sm, Space.page, 136),
        backgroundColor: p.textPrimary,
        contentTextStyle: text.bodyMedium?.copyWith(color: p.canvas),
        actionTextColor: p.accent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.control)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: p.textMuted.withValues(alpha: .4),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card)),
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: p.textSecondary,
        titleTextStyle: text.titleSmall?.copyWith(fontWeight: FontWeight.w400, fontSize: 16),
        subtitleTextStyle: text.bodySmall,
        minVerticalPadding: Space.md,
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.page),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: _SadaPageTransition(),
          TargetPlatform.iOS: _SadaPageTransition(),
        },
      ),
    );
  }
}

/// Fade + small rise in, with the soft curve. Exits mirror it faster.
class _SadaPageTransition extends PageTransitionsBuilder {
  const _SadaPageTransition();

  @override
  Duration get transitionDuration => Motion.softDuration;

  @override
  Duration get reverseTransitionDuration => Motion.exitDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      _FadeRise(animation: animation, secondary: secondaryAnimation, child: child);
}

/// Keeps the curved animations for as long as the page lives: a route builds
/// its transition again on every frame, and each time two new ones stayed
/// attached to it.
class _FadeRise extends StatefulWidget {
  const _FadeRise({required this.animation, required this.secondary, required this.child});
  final Animation<double> animation;
  final Animation<double> secondary;
  final Widget child;

  @override
  State<_FadeRise> createState() => _FadeRiseState();
}

class _FadeRiseState extends State<_FadeRise> {
  late CurvedAnimation _curved;
  late CurvedAnimation _under;

  void _attach() {
    _curved = CurvedAnimation(parent: widget.animation, curve: Motion.calm, reverseCurve: Curves.easeInCubic);
    _under = CurvedAnimation(parent: widget.secondary, curve: Motion.calm);
  }

  void _detach() {
    _curved.dispose();
    _under.dispose();
  }

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(_FadeRise old) {
    super.didUpdateWidget(old);
    if (old.animation == widget.animation && old.secondary == widget.secondary) return;
    _detach();
    _attach();
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return FadeTransition(
      opacity: _curved,
      child: SlideTransition(
        position: Tween(begin: Offset(0, reduced ? 0 : .04), end: Offset.zero).animate(_curved),
        child: ScaleTransition(
          scale: Tween(begin: 1.0, end: reduced ? 1.0 : .98).animate(_under),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Edge-to-edge system bars: no scrim behind the status bar, icons that
/// match the theme. Used by app bars and by screens without one.
SystemUiOverlayStyle systemBars(Brightness b) => (b == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: const Color(0x00000000),
      systemNavigationBarColor: const Color(0x00000000),
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
    );
