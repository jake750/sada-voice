import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/motion.dart';

/// Squash on press (.94), bounce back on release. Wraps any tappable.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.haptic = true, this.semanticLabel});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool haptic;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Motion.pressDuration, reverseDuration: Motion.bounceDuration);
  late final _scale = Tween(begin: 1.0, end: Motion.pressScale)
      .animate(CurvedAnimation(parent: _c, curve: Motion.press, reverseCurve: Motion.bounce.flipped));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _down(_) {
    if (widget.onTap != null || widget.onLongPress != null) _c.forward();
  }

  void _up([_]) => _c.reverse();

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _down,
        onTapUp: _up,
        onTapCancel: _up,
        onTap: widget.onTap == null
            ? null
            : () {
                if (widget.haptic) HapticFeedback.selectionClick();
                widget.onTap!();
              },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _up();
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: ScaleTransition(scale: _scale, child: widget.child),
      ),
    );
  }
}

/// One-shot entrance: fade + rise, delayed by its index (50 ms steps, the
/// first eight only) so a list reads top to bottom.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.child, this.index = 0, this.offset = 12, this.curve = Motion.soft});

  final Widget child;
  final int index;
  final double offset;
  final Curve curve;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.softDuration);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final delay = Motion.stagger * widget.index.clamp(0, Motion.staggerCap);
    _timer = Timer(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) {
      return FadeTransition(opacity: _c, child: widget.child);
    }
    final curved = CurvedAnimation(parent: _c, curve: widget.curve);
    final fade = CurvedAnimation(parent: _c, curve: const Interval(0, .6, curve: Curves.easeOut));
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) => Opacity(
        opacity: fade.value,
        child: Transform.translate(offset: Offset(0, widget.offset * (1 - curved.value)), child: child),
      ),
      child: widget.child,
    );
  }
}

/// Pops in with overshoot (0.85 → 1.04 → 1), for the main element of a moment.
class PopIn extends StatefulWidget {
  const PopIn({super.key, required this.child, this.delay = Duration.zero});
  final Widget child;
  final Duration delay;

  @override
  State<PopIn> createState() => _PopInState();
}

class _PopInState extends State<PopIn> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Motion.bounceDuration);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Tween(begin: Motion.reduced(context) ? 1.0 : .85, end: 1.0).animate(CurvedAnimation(parent: _c, curve: Motion.bounce));
    return FadeTransition(
      opacity: CurvedAnimation(parent: _c, curve: const Interval(0, .5)),
      child: ScaleTransition(scale: s, child: widget.child),
    );
  }
}

/// Number that tweens instead of snapping (no bounce on numbers).
class TweenNumber extends StatelessWidget {
  const TweenNumber({super.key, required this.value, required this.format, this.style});
  final double value;
  final String Function(double) format;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value),
        duration: Motion.of(context, Motion.calmDuration),
        curve: Motion.calm,
        builder: (context, v, _) => Text(format(v), style: style),
      );
}
