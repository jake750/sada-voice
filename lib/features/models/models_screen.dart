import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/device.dart';
import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'model_catalog.dart';
import 'model_manager.dart';

class ModelsScreen extends ConsumerWidget {
  const ModelsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final sections = [
      (ModelKind.speech, l.kindSpeech, Icons.graphic_eq_rounded),
      (ModelKind.brain, l.kindBrain, Icons.checklist_rounded),
      (ModelKind.search, l.kindSearch, Icons.manage_search_rounded),
    ];
    var i = 0;
    return Scaffold(
      appBar: AppBar(title: Text(l.modelsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, Space.xxxl),
        children: [
          Text(l.modelsIntro, style: context.text.bodyMedium),
          for (final s in sections) ...[
            const SizedBox(height: Space.xxl),
            Row(
              children: [
                Icon(s.$3, size: 18, color: context.palette.textSecondary),
                const SizedBox(width: Space.sm),
                Text(s.$2, style: context.text.titleMedium),
              ],
            ),
            const SizedBox(height: Space.md),
            for (final m in modelsOf(s.$1))
              Padding(
                padding: const EdgeInsets.only(bottom: Space.md),
                child: Entrance(index: i++, child: ModelCard(spec: m)),
              ),
          ],
        ],
      ),
    );
  }
}

String modelDescription(AppLocalizations l, String id) => switch (id) {
      'whisper-base' => l.descWhisperBase,
      'whisper-small' => l.descWhisperSmall,
      'qwen3.5-0.8b' => l.descQwenSmall,
      'qwen2.5-1.5b' => l.descQwenLarge,
      _ => l.descEmbedding,
    };

class ModelCard extends ConsumerWidget {
  const ModelCard({super.key, required this.spec, this.compact = false});
  final ModelSpec spec;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final st = ref.watch(modelManagerProvider.select((m) => m[spec.id])) ?? const ModelState(ModelPhase.absent);
    final settings = ref.watch(settingsProvider);
    final selectable = spec.kind != ModelKind.search;
    final ram = ref.watch(deviceRamProvider).value;
    final tooBig = tooBigForPhone(spec.ramGb, ram);
    final inUse = switch (spec.kind) {
      ModelKind.speech => settings.speechModelId == spec.id,
      ModelKind.brain => settings.brainModelId == spec.id,
      ModelKind.search => settings.smartSearch,
    };

    return AnimatedContainer(
      duration: Motion.of(context, Motion.calmDuration),
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: st.installed && inUse ? p.textPrimary.withValues(alpha: .5) : p.hairline, width: st.installed && inUse ? 1.5 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(spec.name, style: context.text.titleMedium),
                    if (st.installed && inUse && selectable)
                      _Badge(text: l.inUse, color: p.success)
                    else if (spec.recommended && !st.installed && !tooBig)
                      _Badge(text: l.recommended, color: p.textSecondary),
                  ],
                ),
              ),
              const SizedBox(width: Space.md),
              Text(formatBytes(spec.bytes), style: context.text.labelMedium?.merge(monoFigures)),
            ],
          ),
          if (!compact) ...[
            const SizedBox(height: Space.xs),
            Text(modelDescription(l, spec.id), style: context.text.bodyMedium),
            const SizedBox(height: Space.xs),
            Text('${l.ramNeeded(spec.ramGb)} · ${spec.license}', style: context.text.labelSmall),
          ],
          // Offered, but not hidden: the user decides. If it does run out
          // of memory, the note falls back to the built-in summary.
          if (tooBig && !st.installed) ...[
            const SizedBox(height: Space.sm),
            Text(
              l.tooBigForPhone((ram! / (1 << 30)).toStringAsFixed(1)),
              style: context.text.bodySmall?.copyWith(color: p.danger),
            ),
          ],
          const SizedBox(height: Space.md),
          ModelDownloadRow(spec: spec),
        ],
      ),
    );
  }
}

/// Download / progress / ready row for one model. Used in cards and the
/// home-screen setup banner.
class ModelDownloadRow extends ConsumerWidget {
  const ModelDownloadRow({super.key, required this.spec});
  final ModelSpec spec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(modelManagerProvider.select((m) => m[spec.id])) ?? const ModelState(ModelPhase.absent);
    final settings = ref.watch(settingsProvider);
    final mgr = ref.read(modelManagerProvider.notifier);
    final inUse = switch (spec.kind) {
      ModelKind.speech => settings.speechModelId == spec.id,
      ModelKind.brain => settings.brainModelId == spec.id,
      ModelKind.search => settings.smartSearch,
    };
    return AnimatedSize(
      duration: Motion.of(context, Motion.softDuration),
      curve: Motion.calm,
      alignment: Alignment.topCenter,
      child: _Actions(
        spec: spec,
        st: st,
        inUse: inUse,
        selectable: spec.kind != ModelKind.search,
        onDownload: () => mgr.download(spec.id),
        onPause: () => mgr.pause(spec.id),
        onDelete: () => mgr.delete(spec.id),
        onUse: () {
          final s = ref.read(settingsProvider.notifier);
          spec.kind == ModelKind.speech ? s.setSpeechModel(spec.id) : s.setBrainModel(spec.id);
        },
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.spec,
    required this.st,
    required this.inUse,
    required this.selectable,
    required this.onDownload,
    required this.onPause,
    required this.onDelete,
    required this.onUse,
  });

  final ModelSpec spec;
  final ModelState st;
  final bool inUse;
  final bool selectable;
  final VoidCallback onDownload;
  final VoidCallback onPause;
  final VoidCallback onDelete;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    switch (st.phase) {
      case ModelPhase.installed:
        return Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 18, color: p.success),
            const SizedBox(width: Space.sm),
            Text(l.ready, style: context.text.labelLarge),
            const Spacer(),
            TextButton(onPressed: onDelete, style: TextButton.styleFrom(foregroundColor: p.textSecondary), child: Text(l.remove)),
            if (selectable && !inUse) ...[
              const SizedBox(width: Space.sm),
              OutlinedButton(onPressed: onUse, child: Text(l.use)),
            ],
          ],
        );
      case ModelPhase.downloading:
      case ModelPhase.verifying:
        final eta = st.eta;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: st.fraction),
                duration: const Duration(milliseconds: 450),
                curve: Curves.easeOut,
                builder: (context, v, _) => LinearProgressIndicator(
                  minHeight: 6,
                  value: st.phase == ModelPhase.verifying ? null : v,
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    st.phase == ModelPhase.verifying
                        ? l.verifying
                        : '${ltr('${formatBytes(st.received)} / ${formatBytes(st.total)}')}${eta != null ? ' · ${l.timeLeft(formatEta(eta))}' : ''}',
                    style: context.text.labelMedium?.merge(monoFigures).copyWith(fontFamily: 'Plex'),
                  ),
                ),
                if (st.phase == ModelPhase.downloading)
                  TextButton(onPressed: onPause, style: TextButton.styleFrom(foregroundColor: p.textSecondary), child: Text(l.pause)),
              ],
            ),
          ],
        );
      case ModelPhase.paused:
      case ModelPhase.failed:
      case ModelPhase.absent:
        final err = switch (st.error) {
          'network' => l.errNetwork,
          'checksum' => l.errChecksum,
          'storage' => l.errStorage,
          'space' => l.errSpace,
          _ => null,
        };
        final partial = st.received > 0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (partial) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(minHeight: 6, value: st.fraction, color: p.textMuted),
              ),
              const SizedBox(height: Space.sm),
            ],
            if (err != null) ...[
              Text(err, style: context.text.bodySmall?.copyWith(color: p.danger)),
              const SizedBox(height: Space.sm),
            ],
            Row(
              children: [
                if (partial)
                  Text(ltr('${formatBytes(st.received)} / ${formatBytes(st.total)}'), style: context.text.labelMedium)
                else
                  const SizedBox.shrink(),
                const Spacer(),
                if (partial)
                  TextButton(onPressed: onDelete, style: TextButton.styleFrom(foregroundColor: p.textSecondary), child: Text(l.remove)),
                const SizedBox(width: Space.sm),
                FilledButton.icon(
                  onPressed: onDownload,
                  icon: Icon(st.phase == ModelPhase.failed ? Icons.refresh_rounded : Icons.download_rounded, size: 18),
                  label: Text(st.phase == ModelPhase.failed ? l.retry : (partial ? l.resumeDownload : l.download)),
                ),
              ],
            ),
          ],
        );
    }
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: Space.xs + 2),
          Text(text, style: context.text.labelSmall?.copyWith(color: color)),
        ],
      );
}
