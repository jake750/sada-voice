import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'model_catalog.dart';
import 'models_screen.dart';

/// Shown on the home screen until a speech model is installed. Recording
/// works before it; notes wait and transcribe once the model lands.
class SetupBanner extends ConsumerWidget {
  const SetupBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final spec = modelById(ref.watch(settingsProvider.select((s) => s.speechModelId)));
    return Entrance(
      child: Container(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.md),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: p.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(Radii.control - 2)),
                  child: Icon(Icons.graphic_eq_rounded, size: 20, color: p.accentInk),
                ),
                const SizedBox(width: Space.md),
                Expanded(child: Text(l.setupTitle, style: context.text.titleMedium)),
                IconButton(
                  tooltip: l.models,
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ModelsScreen())),
                ),
              ],
            ),
            const SizedBox(height: Space.sm),
            Text(l.setupBody(formatBytes(spec.bytes)), style: context.text.bodyMedium),
            const SizedBox(height: Space.md),
            ModelDownloadRow(spec: spec),
          ],
        ),
      ),
    );
  }
}
