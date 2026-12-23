import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/motion.dart';

/// Squash on press (.94), bounce back on release. Wraps any tappable.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.haptic = true, this.semanticLabel, this.selected});

  final Widget child;
  final VoidCallback? onTap;
  final bool haptic;

  /// Read instead of the text inside, which would be read a second time.
  final String? semanticLabel;

  /// For one of several choices: whether it is the one in use.
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Motion.pressDuration, reverseDuration: Motion.bounceDuration);
  late final _curve = CurvedAnimation(parent: _c, curve: Motion.press, reverseCurve: Motion.bounce.flipped);
  late final _scale = Tween(begin: 1.0, end: Motion.pressScale).animate(_curve);

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  void _down(_) {
    if (widget.onTap != null) _c.forward();
  }

  void _up([_]) => _c.reverse();

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: widget.onTap != null,
        selected: widget.selected,
        label: widget.semanticLabel,
        excludeSemantics: widget.semanticLabel != null,
        onTap: widget.semanticLabel == null ? null : widget.onTap,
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
          child: ScaleTransition(scale: _scale, child: widget.child),
        ),
      );
}

/// One-shot entrance: fade + rise, delayed by its index (50 ms steps, the
/// first eight only) so a list reads top to bottom.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.child, this.index = 0, this.offset = 12, this.curve = Motion.soft, this.enabled = true});

  final Widget child;
  final int index;
  final double offset;
  final Curve curve;

  /// Read once, when it appears: false shows the child as it is.
  final bool enabled;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.softDuration,
    value: widget.enabled ? 0 : 1,
  );
  late final _rise = CurvedAnimation(parent: _c, curve: widget.curve);
  late final _fade = CurvedAnimation(parent: _c, curve: const Interval(0, .6, curve: Curves.easeOut));
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!widget.enabled) return;
    final delay = Motion.stagger * widget.index.clamp(0, Motion.staggerCap);
    _timer = Timer(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _rise.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return FadeTransition(opacity: _c, child: widget.child);
    return FadeTransition(
      opacity: _fade,
      child: AnimatedBuilder(
        animation: _rise,
        builder: (context, child) => Transform.translate(offset: Offset(0, widget.offset * (1 - _rise.value)), child: child),
        child: widget.child,
      ),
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
  late final _pop = CurvedAnimation(parent: _c, curve: Motion.bounce);
  late final _fade = CurvedAnimation(parent: _c, curve: const Interval(0, .5));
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
    _pop.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _fade,
        child: ScaleTransition(
          scale: Tween(begin: Motion.reduced(context) ? 1.0 : .85, end: 1.0).animate(_pop),
          child: widget.child,
        ),
      );
}
