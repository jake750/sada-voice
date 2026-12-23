import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Echo rings: Sada's signature. Concentric rings ripple out from the record
/// control, their strength following the voice. Painted, no widgets per ring.
class EchoRings extends StatefulWidget {
  const EchoRings({super.key, required this.level, required this.color, this.active = true, this.size = 280});

  /// Current loudness 0..1.
  final double level;
  final Color color;
  final bool active;
  final double size;

  @override
  State<EchoRings> createState() => _EchoRingsState();
}

class _EchoRingsState extends State<EchoRings> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  double _smoothed = 0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(EchoRings old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final reduced = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (widget.active && !reduced) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            // Ease the level so rings breathe with the voice instead of flickering.
            _smoothed += (widget.level - _smoothed) * .18;
            return CustomPaint(
              size: Size.square(widget.size),
              painter: _RingsPainter(_c.value, widget.active ? _smoothed : 0, widget.color),
            );
          },
        ),
      );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.t, this.level, this.color);
  final double t;
  final double level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    const rings = 4;
    for (var i = 0; i < rings; i++) {
      final phase = (t + i / rings) % 1.0;
      final r = maxR * (.34 + .66 * phase);
      final fade = math.pow(1 - phase, 1.6).toDouble();
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 + 2.2 * level * (1 - phase)
        ..color = color.withValues(alpha: (.10 + .45 * level) * fade);
      canvas.drawCircle(c, r, paint);
    }
  }

  @override
  bool shouldRepaint(_RingsPainter o) => o.t != t || o.level != level || o.color != color;
}

/// Live waveform while recording: rounded bars, newest at the trailing edge.
class LiveWaveform extends StatelessWidget {
  const LiveWaveform({super.key, required this.levels, required this.color, this.height = 96, this.bars = 72});
  final List<double> levels;
  final Color color;
  final double height;
  final int bars;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size(double.infinity, height),
          painter: _BarsPainter(
            levels: levels,
            bars: bars,
            color: color,
            rtl: Directionality.of(context) == TextDirection.rtl,
            fadeOld: true,
          ),
        ),
      );
}

/// Static peaks (cards) or a seekable scrubber when [progress] is given.
class PeaksBar extends StatelessWidget {
  const PeaksBar({
    super.key,
    required this.peaks,
    required this.color,
    required this.trackColor,
    this.progress,
    this.height = 28,
    this.markers = const [],
  });

  final List<double> peaks;
  final Color color;
  final Color trackColor;

  /// 0..1 played; bars before it use [color], after it [trackColor].
  final double? progress;
  final double height;

  /// Positions 0..1 to mark (search matches).
  final List<double> markers;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size(double.infinity, height),
          painter: _BarsPainter(
            levels: peaks.isEmpty ? _noPeaks : peaks,
            bars: peaks.isEmpty ? 48 : peaks.length,
            color: color,
            trackColor: trackColor,
            progress: progress,
            rtl: Directionality.of(context) == TextDirection.rtl,
            markers: markers,
          ),
        ),
      );
}

final _noPeaks = List.filled(48, .12);

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.levels,
    required this.bars,
    required this.color,
    required this.rtl,
    this.trackColor,
    this.progress,
    this.fadeOld = false,
    this.markers = const [],
  });

  final List<double> levels;
  final int bars;
  final Color color;
  final Color? trackColor;
  final double? progress;
  final bool rtl;
  final bool fadeOld;
  final List<double> markers;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final slot = size.width / bars;
    // A note of a second has a handful of bars: they came out as fat blobs.
    final w = (slot * .55).clamp(2.0, 6.0);
    final mid = size.height / 2;
    final paint = Paint()..strokeCap = StrokeCap.round;
    final start = bars - levels.length; // right-align live levels
    for (var i = 0; i < bars; i++) {
      final li = i - start;
      final v = li >= 0 && li < levels.length ? levels[li] : 0.0;
      final h = math.max(w, (size.height - 2) * (.08 + .92 * v));
      final xLtr = slot * i + slot / 2;
      final x = rtl ? size.width - xLtr : xLtr;
      var c = color;
      if (progress != null && trackColor != null && (i + .5) / bars > progress!) c = trackColor!;
      if (fadeOld) c = c.withValues(alpha: c.a * (.25 + .75 * (i / bars)));
      paint
        ..color = c
        ..strokeWidth = w;
      canvas.drawLine(Offset(x, mid - h / 2 + w / 2), Offset(x, mid + h / 2 - w / 2), paint);
    }
    if (markers.isNotEmpty) {
      final mp = Paint()..color = color;
      for (final m in markers) {
        final x = rtl ? size.width * (1 - m) : size.width * m;
        canvas.drawCircle(Offset(x, size.height + 4), 2.2, mp);
      }
    }
  }

  @override
  bool shouldRepaint(_BarsPainter o) =>
      o.levels != levels || o.progress != progress || o.color != color || o.trackColor != trackColor || o.markers != markers;
}
