import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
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
    await _push(context);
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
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

  // Saving and discarding don't close the screen themselves: the listener in
  // build does, whatever ended the take (these buttons, or Done in the
  // notification while the app was in the background).
  Future<void> _finish() async {
    HapticFeedback.heavyImpact();
    await ref.read(recorderProvider.notifier).stop();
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
      if (ok != true) return;
    }
    await ref.read(recorderProvider.notifier).discard();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    // The levels change many times a second: only the clock, the orb and the
    // waveform below follow them, not the whole screen.
    final st = ref.watch(recorderProvider.select((s) => (phase: s.phase, interrupted: s.interrupted, live: s.live)));
    final paused = st.phase == RecPhase.paused;
    ref.listen(recorderProvider.select((s) => (phase: s.phase, failed: s.failed)), (prev, next) {
      final was = prev?.phase;
      final ended = was == RecPhase.recording || was == RecPhase.paused || was == RecPhase.saving;
      if (next.phase != RecPhase.idle || !(ended || next.failed) || !mounted) return;
      if (next.failed) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.micFailed)));
      _close();
    });

    return PopScope(
      // Back while live saves (never lose a take); while the mic is starting
      // or the take is saving, back waits for it.
      canPop: st.phase == RecPhase.idle || st.phase == RecPhase.denied,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && st.live) _finish();
      },
      child: Scaffold(
        body: SafeArea(
          child: st.phase == RecPhase.denied
              ? _Denied(onClose: () => Navigator.of(context).pop())
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xs),
                      // No close button up here: it read as "close" but threw
                      // the take away. Discard is the trash button below, and
                      // back saves.
                      child: SizedBox(
                        height: 48,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.lock_outline_rounded, size: 14, color: p.textMuted),
                            const SizedBox(width: Space.xs + 2),
                            Text(l.listeningLocal, style: context.text.labelSmall),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(flex: 2),
                    AnimatedSwitcher(
                      duration: Motion.of(context, Motion.calmDuration),
                      child: Text(
                        switch (st.phase) {
                          RecPhase.starting => l.micStarting,
                          RecPhase.paused => st.interrupted ? l.pausedInterrupted : l.paused,
                          _ => l.recording,
                        },
                        key: ValueKey((st.phase, st.interrupted)),
                        style: context.text.labelLarge?.copyWith(color: paused ? p.textMuted : p.accentInk),
                      ),
                    ),
                    const SizedBox(height: Space.sm),
                    Consumer(
                      builder: (context, ref, _) => Text(
                        formatClock(Duration(seconds: ref.watch(recorderProvider.select((s) => s.elapsed.inSeconds)))),
                        style: context.text.displaySmall
                            ?.merge(monoFigures)
                            .copyWith(fontSize: 56, fontWeight: FontWeight.w500, letterSpacing: -1, color: paused ? p.textSecondary : p.textPrimary),
                      ),
                    ),
                    const Spacer(),
                    Consumer(builder: (context, ref, _) {
                      final level = ref.watch(recorderProvider.select((s) => s.levels.isEmpty || s.phase != RecPhase.recording ? 0.0 : s.levels.last));
                      return SizedBox(
                        height: 260,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            EchoRings(level: level, color: p.accent, active: !paused, size: 260),
                            Hero(
                              tag: 'record-orb',
                              child: AnimatedScale(
                                scale: paused ? .9 : 1 + level * .12,
                                duration: const Duration(milliseconds: 120),
                                curve: Curves.easeOut,
                                child: Container(
                                  width: 96,
                                  height: 96,
                                  decoration: BoxDecoration(color: paused ? p.raised : p.accent, shape: BoxShape.circle),
                                  child: Icon(Icons.mic_rounded, color: paused ? p.textSecondary : p.onAccent, size: 38),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
                      child: Consumer(
                        builder: (context, ref, _) => LiveWaveform(
                          levels: ref.watch(recorderProvider.select((s) => s.levels)),
                          color: paused ? p.textMuted : p.textPrimary,
                          height: 72,
                        ),
                      ),
                    ),
                    const Spacer(flex: 2),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Space.xxl, 0, Space.xxl, Space.xxl),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _RoundButton(
                            icon: Icons.delete_outline_rounded,
                            label: l.discard,
                            onTap: st.live ? _discard : null,
                          ),
                          PopIn(
                            delay: const Duration(milliseconds: 160),
                            child: Pressable(
                              semanticLabel: l.done,
                              onTap: st.live ? _finish : null,
                              child: Container(
                                width: 80,
                                height: 80,
                                decoration: BoxDecoration(color: p.textPrimary, shape: BoxShape.circle),
                                child: st.phase == RecPhase.saving
                                    ? Padding(
                                        padding: const EdgeInsets.all(28),
                                        child: CircularProgressIndicator(strokeWidth: 2.5, color: p.canvas),
                                      )
                                    : Icon(Icons.check_rounded, color: p.canvas, size: 34),
                              ),
                            ),
                          ),
                          _RoundButton(
                            icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                            label: paused ? l.resume : l.pause,
                            onTap: !st.live
                                ? null
                                : () {
                                    HapticFeedback.selectionClick();
                                    final c = ref.read(recorderProvider.notifier);
                                    paused ? c.resume() : c.pause();
                                  },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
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
          Text(label, style: context.text.labelSmall),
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
    return Padding(
      padding: const EdgeInsets.all(Space.xxl),
      child: Column(
        children: [
          Align(alignment: AlignmentDirectional.centerStart, child: IconButton(icon: const Icon(Icons.close_rounded), onPressed: onClose)),
          const Spacer(),
          Icon(Icons.mic_off_rounded, size: 40, color: p.textMuted),
          const SizedBox(height: Space.lg),
          Text(l.micDeniedTitle, textAlign: TextAlign.center, style: context.text.titleLarge),
          const SizedBox(height: Space.sm),
          Text(l.micDeniedBody, textAlign: TextAlign.center, style: context.text.bodyMedium),
          const SizedBox(height: Space.xxl),
          FilledButton(onPressed: openAppSettings, child: Text(l.openSettings)),
          const Spacer(flex: 2),
        ],
      ),
    );
  }
}
