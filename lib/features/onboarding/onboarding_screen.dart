import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../app/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../l10n/gen/app_localizations.dart';
import '../home/home_screen.dart';
import '../recorder/background_service.dart';

/// One calm screen, then straight to recording. No account. The mic and
/// notification permissions are asked on the way out, so no dialog pops up
/// once the first recording has started.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  bool _leaving = false;

  Future<void> _start() async {
    // A second tap while the phone was asking opened the home screen twice.
    if (_leaving) return;
    setState(() => _leaving = true);
    final prefs = ref.read(prefsProvider);
    try {
      await Permission.microphone.request();
      await askNotificationsOnce(prefs);
    } catch (e) {
      // The record screen asks again; no one should be held up here.
      debugPrint('could not ask for permissions: $e');
    }
    if (!mounted) return;
    ref.read(settingsProvider.notifier).markOnboarded();
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const HomeScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final points = [
      (Icons.graphic_eq_rounded, l.onbPoint1),
      (Icons.checklist_rounded, l.onbPoint2),
      (Icons.manage_search_rounded, l.onbPoint3),
    ];
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: Space.xxl),
                  Center(
                    child: SizedBox(
                      width: 240,
                      height: 240,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          EchoRings(level: .55, color: p.accent, size: 240),
                          PopIn(
                            delay: const Duration(milliseconds: 120),
                            child: Container(
                              width: 84,
                              height: 84,
                              decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                              child: Icon(Icons.mic_rounded, color: p.onAccent, size: 34),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: Space.xxl),
                  Entrance(index: 1, child: Text(l.onbTitle, style: context.text.displaySmall)),
                  const SizedBox(height: Space.xxl),
                  for (var i = 0; i < points.length; i++)
                    Entrance(
                      index: 2 + i,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: Space.lg),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(Radii.control)),
                              child: Icon(points[i].$1, size: 20, color: p.textPrimary),
                            ),
                            const SizedBox(width: Space.md),
                            Expanded(child: Text(points[i].$2, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w400))),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: Space.lg),
                  Entrance(index: 5, child: _PrivacyLine(text: l.privacyBody)),
                  const SizedBox(height: Space.xxxl),
                  Entrance(
                    index: 6,
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(onPressed: _leaving ? null : _start, child: Text(l.onbCta)),
                    ),
                  ),
                  const SizedBox(height: Space.xxl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrivacyLine extends StatelessWidget {
  const _PrivacyLine({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.lock_outline_rounded, size: 16, color: context.palette.textMuted),
          ),
          const SizedBox(width: Space.sm),
          Expanded(child: Text(text, style: context.text.bodySmall)),
        ],
      );
}
