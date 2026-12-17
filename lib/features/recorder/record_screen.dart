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

  static bool _showing = false;

  /// Opens the recorder unless it is already showing: tapping the home-screen
  /// widget again mid-recording must not stack a second, idle recorder.
  static Future<void> open(BuildContext context) async {
    if (_showing) return;
    _showing = true;
    try {
      await _push(context);
    } finally {
      _showing = false;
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final l = AppLocalizations.of(context);
    HapticFeedback.mediumImpact();
    await ref.read(recorderProvider.notifier).start(
          RecordingLabels(title: l.recording, paused: l.paused, pause: l.pause, resume: l.resume, stop: l.done),
        );
  }

  Future<void> _finish() async {
    HapticFeedback.heavyImpact();
    await ref.read(recorderProvider.notifier).stop();
    if (mounted) Navigator.of(context).pop();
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
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final st = ref.watch(recorderProvider);
    final level = st.levels.isEmpty || st.phase != RecPhase.recording ? 0.0 : st.levels.last;
    final paused = st.phase == RecPhase.paused;

    return PopScope(
      canPop: !st.live,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && st.live) _finish(); // back = save, never lose a take
      },
      child: Scaffold(
        body: SafeArea(
          child: st.phase == RecPhase.denied
              ? _Denied(onClose: () => Navigator.of(context).pop())
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xs),
                      child: Row(
                        children: [
                          IconButton(tooltip: l.discard, icon: const Icon(Icons.close_rounded), onPressed: _discard),
                          const Spacer(),
                          Icon(Icons.lock_outline_rounded, size: 14, color: p.textMuted),
                          const SizedBox(width: Space.xs + 2),
                          Text(l.listeningLocal, style: context.text.labelSmall),
                          const SizedBox(width: Space.lg),
                        ],
                      ),
                    ),
                    const Spacer(flex: 2),
                    AnimatedSwitcher(
                      duration: Motion.of(context, Motion.calmDuration),
                      child: Text(
                        paused ? l.paused : l.recording,
                        key: ValueKey(paused),
                        style: context.text.labelLarge?.copyWith(color: paused ? p.textMuted : p.accentInk),
                      ),
                    ),
                    const SizedBox(height: Space.sm),
                    Text(
                      formatClock(st.elapsed),
                      style: context.text.displaySmall
                          ?.merge(monoFigures)
                          .copyWith(fontSize: 56, fontWeight: FontWeight.w500, letterSpacing: -1, color: paused ? p.textSecondary : p.textPrimary),
                    ),
                    const Spacer(),
                    SizedBox(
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
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
                      child: LiveWaveform(levels: st.levels, color: paused ? p.textMuted : p.textPrimary, height: 72),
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
