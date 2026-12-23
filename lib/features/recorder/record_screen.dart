import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/layout.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../l10n/gen/app_localizations.dart';
import 'recorder_controller.dart';

/// Full-screen recorder. Recording starts the moment it opens: one tap from
/// the list (or the home-screen widget) to capturing a thought.
class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key});

  /// True from a push until the screen has started the recorder (or gone):
  /// the recorder's own phase guards after that.
  static bool _opening = false;

  /// Opens the recorder unless a take is already going: tapping the
  /// home-screen widget again mid-recording must not stack a second, idle
  /// recorder. The recorder's phase says it, not a flag that a screen
  /// closed some other way could leave set.
  static Future<void> open(BuildContext context) async {
    final phase = ProviderScope.containerOf(context, listen: false).read(recorderProvider).phase;
    if (_opening || (phase != RecPhase.idle && phase != RecPhase.denied)) return;
    _opening = true;
    try {
      await _push(context);
    } finally {
      // A push that failed must not lock the recorder out until a restart.
      _opening = false;
    }
  }

  static Future<void> _push(BuildContext context) => Navigator.of(context).push(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: Motion.bounceDuration,
          reverseTransitionDuration: Motion.exitDuration,
          pageBuilder: (_, _, _) => const RecordScreen(),
          transitionsBuilder: (context, a, _, child) => FadeTransition(
            opacity: CurvedAnimation(parent: a, curve: const Interval(0, .5)),
            child: child,
          ),
        ),
      );

  @override
  ConsumerState<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends ConsumerState<RecordScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _startOnceAllowed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    RecordScreen._opening = false;
    super.dispose();
  }

  Future<void> _start() async {
    final l = AppLocalizations.of(context);
    HapticFeedback.mediumImpact();
    // start() moves the phase on before its first await.
    final starting = ref.read(recorderProvider.notifier).start(
          RecordingLabels(
            title: l.recording,
            paused: l.paused,
            interrupted: l.pausedInterrupted,
            pause: l.pause,
            resume: l.resume,
            stop: l.done,
          ),
        );
    RecordScreen._opening = false;
    await starting;
  }

  /// Back from the phone's settings with the mic allowed: go on with what the
  /// tap that opened this screen asked for.
  Future<void> _startOnceAllowed() async {
    if (ref.read(recorderProvider).phase != RecPhase.denied) return;
    if (await Permission.microphone.isGranted && mounted) await _start();
  }

  // Saving and discarding don't close the screen themselves: the listener in
  // build does, whatever ended the take (these buttons, or Done in the
  // notification while the app was in the background).
  Future<void> _finish() async {
    HapticFeedback.heavyImpact();
    await ref.read(recorderProvider.notifier).stop();
  }

  void _togglePause() {
    final c = ref.read(recorderProvider.notifier);
    unawaited(ref.read(recorderProvider).phase == RecPhase.paused ? c.resume() : c.pause());
  }

  /// Closes this screen, and any dialog open on top of it.
  void _close() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final nav = Navigator.of(context);
    nav.popUntil((r) => r == route);
    nav.pop();
  }

  Future<void> _discard() async {
    final l = AppLocalizations.of(context);
    final st = ref.read(recorderProvider);
    if (st.elapsed > const Duration(seconds: 3)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(l.discardTitle),
          content: Text(l.discardBody),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l.keepRecording)),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              style: TextButton.styleFrom(foregroundColor: context.palette.danger),
              child: Text(l.discard),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await ref.read(recorderProvider.notifier).discard();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // The levels change many times a second: only the clock, the orb and the
    // waveform below follow them, not the whole screen.
    final st = ref.watch(recorderProvider.select((s) => (phase: s.phase, interrupted: s.interrupted, live: s.live)));
    final paused = st.phase == RecPhase.paused;
    ref.listen(recorderProvider.select((s) => (phase: s.phase, problem: s.problem)), (prev, next) {
      final ended = switch (prev?.phase) {
        RecPhase.recording || RecPhase.paused || RecPhase.saving || RecPhase.discarding => true,
        _ => false,
      };
      if (next.phase != RecPhase.idle || !(ended || next.problem != null) || !mounted) return;
      final message = switch (next.problem) {
        null => null,
        RecProblem.micFailed => l.micFailed,
        RecProblem.noSpace => l.recNoSpace,
        RecProblem.cutShort => l.recCutShort,
        RecProblem.notSaved => l.recNotSaved,
      };
      if (message != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      _close();
    });

    final clock = _Clock(phase: st.phase, interrupted: st.interrupted);
    final orb = _Orb(paused: paused);
    final wave = _Wave(paused: paused);
    final controls = _Controls(
      phase: st.phase,
      onDiscard: st.live ? _discard : null,
      onDone: st.live ? _finish : null,
      onPause: st.live ? _togglePause : null,
    );

    return PopScope(
      // Back while live saves (never lose a take); while the mic is starting
      // or the take is saving, back waits for it.
      canPop: st.phase == RecPhase.idle || st.phase == RecPhase.denied,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && st.live) unawaited(_finish());
      },
      child: Scaffold(
        body: SafeArea(
          child: st.phase == RecPhase.denied
              ? _Denied(onClose: () => Navigator.of(context).pop())
              : Column(
                  children: [
                    const _LocalBadge(),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) {
                          // A phone on its side is too short for one column:
                          // the controls would end up below the edge.
                          if (box.maxWidth > box.maxHeight && box.maxHeight < 420) {
                            return Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [clock, const SizedBox(height: Space.lg), wave],
                                  ),
                                ),
                                Expanded(child: Column(children: [Expanded(child: orb), controls])),
                              ],
                            );
                          }
                          return Column(
                            children: [
                              const Spacer(),
                              clock,
                              Expanded(flex: 6, child: orb),
                              wave,
                              const Spacer(),
                              controls,
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// No close button up here: it read as "close" but threw the take away.
/// Discard is the bin button below, and back saves.
class _LocalBadge extends StatelessWidget {
  const _LocalBadge();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xs),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: context.palette.textMuted),
              const SizedBox(width: Space.xs + 2),
              Flexible(child: Text(AppLocalizations.of(context).listeningLocal, style: context.text.labelSmall)),
            ],
          ),
        ),
      );
}

/// What the recorder is doing, over the running time.
class _Clock extends StatelessWidget {
  const _Clock({required this.phase, required this.interrupted});
  final RecPhase phase;
  final bool interrupted;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final paused = phase == RecPhase.paused;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Read out when it changes: someone who can't see the screen has to
          // know that a call stopped the recording.
          Semantics(
            liveRegion: true,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.calmDuration),
              child: Text(
                switch (phase) {
                  RecPhase.starting => l.micStarting,
                  RecPhase.paused => interrupted ? l.pausedInterrupted : l.paused,
                  RecPhase.saving => l.recSaving,
                  RecPhase.discarding => '',
                  _ => l.recording,
                },
                key: ValueKey((phase, interrupted)),
                textAlign: TextAlign.center,
                style: context.text.labelLarge?.copyWith(color: paused ? p.textMuted : p.accentInk),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Consumer(
              builder: (context, ref, _) => Text(
                formatClock(Duration(seconds: ref.watch(recorderProvider.select((s) => s.elapsed.inSeconds)))),
                // The largest thing on the screen already: grown with the
                // phone's text size, it would push the controls off it.
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                style: context.text.displaySmall
                    ?.merge(monoFigures)
                    .copyWith(fontSize: 56, fontWeight: FontWeight.w500, letterSpacing: -1, color: paused ? p.textSecondary : p.textPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The mic with the echo rings around it. The rings give way first when the
/// screen is short, never the controls.
class _Orb extends StatelessWidget {
  const _Orb({required this.paused});
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final size = math.min(260.0, math.min(box.maxWidth, box.maxHeight));
        final button = math.min(96.0, size * .6);
        return Center(
          child: Consumer(
            builder: (context, ref, _) {
              final level = ref.watch(recorderProvider.select((s) => s.levels.isEmpty || s.phase != RecPhase.recording ? 0.0 : s.levels.last));
              return SizedBox.square(
                dimension: size,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    EchoRings(level: level, color: p.accent, active: !paused, size: size),
                    Hero(
                      tag: 'record-orb',
                      child: AnimatedScale(
                        scale: paused ? .9 : 1 + level * .12,
                        duration: const Duration(milliseconds: 120),
                        curve: Curves.easeOut,
                        child: Container(
                          width: button,
                          height: button,
                          decoration: BoxDecoration(color: paused ? p.raised : p.accent, shape: BoxShape.circle),
                          child: Icon(Icons.mic_rounded, color: paused ? p.textSecondary : p.onAccent, size: button * .4),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _Wave extends StatelessWidget {
  const _Wave({required this.paused});
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
      child: Consumer(
        builder: (context, ref, _) => LiveWaveform(
          levels: ref.watch(recorderProvider.select((s) => s.levels)),
          color: paused ? p.textMuted : p.textPrimary,
          height: 72,
        ),
      ),
    );
  }
}

/// Discard, done, pause. Null callbacks while the take can't take them.
class _Controls extends StatelessWidget {
  const _Controls({required this.phase, required this.onDiscard, required this.onDone, required this.onPause});
  final RecPhase phase;
  final VoidCallback? onDiscard;
  final VoidCallback? onDone;
  final VoidCallback? onPause;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final paused = phase == RecPhase.paused;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xxl, 0, Space.xxl, Space.xxl),
      // Equal halves on both sides of Done: a long label at a large text size
      // wraps in its half instead of pushing a button off the screen.
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Center(child: _RoundButton(icon: Icons.delete_outline_rounded, label: l.discard, onTap: onDiscard))),
          PopIn(
            delay: const Duration(milliseconds: 160),
            child: Pressable(
              semanticLabel: l.done,
              haptic: false, // finishing has its own, stronger one
              onTap: onDone,
              child: AnimatedOpacity(
                opacity: onDone == null && phase != RecPhase.saving ? .4 : 1,
                duration: Motion.calmDuration,
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(color: p.textPrimary, shape: BoxShape.circle),
                  child: phase == RecPhase.saving
                      ? Padding(
                          padding: const EdgeInsets.all(28),
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: p.canvas),
                        )
                      : Icon(Icons.check_rounded, color: p.canvas, size: 34),
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: _RoundButton(
                icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                label: paused ? l.resume : l.pause,
                onTap: onPause,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Pressable(
      semanticLabel: label,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedOpacity(
            opacity: onTap == null ? .4 : 1,
            duration: Motion.calmDuration,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.calmDuration),
                transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Motion.bounce), child: c),
                child: Icon(icon, key: ValueKey(icon), color: p.textPrimary),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
          Text(label, textAlign: TextAlign.center, style: context.text.labelSmall),
        ],
      ),
    );
  }
}

class _Denied extends StatelessWidget {
  const _Denied({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    return Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.all(Space.sm),
            child: IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              icon: const Icon(Icons.close_rounded),
              onPressed: onClose,
            ),
          ),
        ),
        Expanded(
          child: CenterOrScroll(
            padding: const EdgeInsets.fromLTRB(Space.xxl, 0, Space.xxl, Space.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.mic_off_rounded, size: 40, color: p.textMuted),
                const SizedBox(height: Space.lg),
                Text(l.micDeniedTitle, textAlign: TextAlign.center, style: context.text.titleLarge),
                const SizedBox(height: Space.sm),
                Text(l.micDeniedBody, textAlign: TextAlign.center, style: context.text.bodyMedium),
                const SizedBox(height: Space.xxl),
                FilledButton(onPressed: openAppSettings, child: Text(l.openSettings)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
