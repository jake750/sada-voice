import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../features/home/home_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/recorder/record_screen.dart';
import '../l10n/gen/app_localizations.dart';
import 'providers.dart';

final navigatorKey = GlobalKey<NavigatorState>();

const sadaLocalizations = <LocalizationsDelegate<dynamic>>[
  AppLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];

// Built once: the app rebuilds on every settings change, and a new theme
// object makes every widget that uses it rebuild too.
final _light = AppTheme.light();
final _dark = AppTheme.dark();

class SadaApp extends ConsumerStatefulWidget {
  const SadaApp({super.key});

  @override
  ConsumerState<SadaApp> createState() => _SadaAppState();
}

class _SadaAppState extends ConsumerState<SadaApp> with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final _reveal = AnimationController(vsync: this, duration: const Duration(milliseconds: 560));
  ui.Image? _snapshot;
  bool _switching = false;
  Offset _origin = Offset.zero;
  StreamSubscription<Uri?>? _widgetSub;

  @override
  void initState() {
    super.initState();
    // Quick-record home-screen widget opens sada://record.
    HomeWidget.initiallyLaunchedFromHomeWidget().then(_handleWidgetUri).catchError((_) {});
    _widgetSub = HomeWidget.widgetClicked.listen(_handleWidgetUri, onError: (_) {});
  }

  Future<void> _handleWidgetUri(Uri? uri) async {
    if (uri?.host != 'record') return;
    // Not over the welcome screen: the first run starts there.
    if (!ref.read(settingsProvider).onboarded) return;
    // The widget's link carries a key only this app and its widget know
    // (QuickRecordWidget.kt). MainActivity is exported, so another app
    // could otherwise send the same link to start a recording.
    final key = await HomeWidget.getWidgetData<String>('launchKey');
    if (key == null || uri!.queryParameters['k'] != key) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = navigatorKey.currentState;
      if (nav != null) RecordScreen.open(nav.context);
    });
  }

  @override
  void dispose() {
    _widgetSub?.cancel();
    _reveal.dispose();
    super.dispose();
  }

  /// Circular reveal: snapshot the old frame, switch the theme underneath,
  /// then cut a growing hole into the snapshot from where the user tapped.
  Future<void> _switch(ThemeMode mode, Offset origin) async {
    final settings = ref.read(settingsProvider.notifier);
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final boundary = _boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    // Also while the picture is being taken: a second tap then would leave
    // the first picture behind in memory.
    if (reduced || boundary == null || _switching) {
      settings.setTheme(mode);
      return;
    }
    _switching = true;
    ui.Image? old;
    try {
      old = await boundary.toImage(pixelRatio: View.of(context).devicePixelRatio);
      if (!mounted) return;
      setState(() {
        _snapshot = old;
        _origin = origin;
      });
      settings.setTheme(mode);
      await _reveal.forward(from: 0);
    } catch (_) {
      // No picture of the old frame: the theme still has to change.
      if (mounted) settings.setTheme(mode);
    } finally {
      _switching = false;
      if (mounted && _snapshot != null) setState(() => _snapshot = null);
      old?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    ref.listen(backgroundWorkProvider, (_, _) {});
    final app = MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (c) => AppLocalizations.of(c).appName,
      theme: _light,
      darkTheme: _dark,
      themeMode: s.themeMode,
      themeAnimationDuration: _snapshot != null ? Duration.zero : const Duration(milliseconds: 240),
      locale: s.localeCode == null ? null : Locale(s.localeCode!),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: sadaLocalizations,
      home: s.onboarded ? const HomeScreen() : const OnboardingScreen(),
      // Screens without an app bar (onboarding, recording) still get clear system bars.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemBars(Theme.of(context).brightness),
        child: child!,
      ),
    );

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(key: _boundary, child: app),
          if (_snapshot != null)
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _reveal,
                builder: (context, _) {
                  final size = MediaQuery.sizeOf(context);
                  final far = [
                    Offset.zero,
                    Offset(size.width, 0),
                    Offset(0, size.height),
                    Offset(size.width, size.height),
                  ].map((c) => (c - _origin).distance).reduce(math.max);
                  final t = Curves.easeInOutCubic.transform(_reveal.value);
                  return ClipPath(
                    clipper: _HoleClipper(_origin, far * t),
                    child: RawImage(image: _snapshot, fit: BoxFit.cover, width: size.width, height: size.height),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _HoleClipper extends CustomClipper<Path> {
  _HoleClipper(this.center, this.radius);
  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(_HoleClipper o) => o.radius != radius || o.center != center;
}

/// Entry point for the theme switch with the circular reveal.
abstract final class ThemeReveal {
  static Future<void> switchTo(BuildContext context, ThemeMode mode, {Offset? origin}) async {
    final s = context.findAncestorStateOfType<_SadaAppState>();
    if (s == null) return;
    final box = context.findRenderObject() as RenderBox?;
    final o = origin ?? (box == null ? Offset.zero : box.localToGlobal(box.size.center(Offset.zero)));
    await s._switch(mode, o);
  }
}
