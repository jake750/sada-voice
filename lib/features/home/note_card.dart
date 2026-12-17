import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../domain/note.dart';
import '../../l10n/gen/app_localizations.dart';
import '../pipeline/pipeline.dart';

/// One note in the list. Shows where it is in the pipeline, never a bare spinner.
class NoteCard extends ConsumerWidget {
  const NoteCard({super.key, required this.note, required this.onTap, this.snippet});

  final Note note;
  final VoidCallback onTap;

  /// Search snippet shown instead of the summary.
  final String? snippet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final locale = Localizations.localeOf(context).languageCode;
    final busy = note.status.isBusy || note.status == NoteStatus.recording;
    final body = snippet ?? (note.summary.isNotEmpty ? note.summary : note.transcript);
    final title = note.title.isNotEmpty ? note.title : (busy ? _statusText(l, ref) : l.untitled);
    final textDir = note.transcript.isEmpty && note.title.isEmpty
        ? null
        : (note.isRtl ? TextDirection.rtl : TextDirection.ltr);

    return Semantics(
      container: true,
      label: '$title, ${formatClock(note.duration)}',
      child: Pressable(
        onTap: onTap,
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: Motion.of(context, Motion.calmDuration),
                      child: Text(
                        title,
                        key: ValueKey(title),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textDirection: textDir,
                        style: context.text.titleMedium?.copyWith(color: busy && note.title.isEmpty ? p.textSecondary : null),
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.md),
                  Text(
                    timeOfDay(note.createdAt, locale),
                    style: context.text.labelSmall?.merge(monoFigures),
                  ),
                ],
              ),
              if (body.isNotEmpty) ...[
                const SizedBox(height: Space.xs + 2),
                Text(
                  body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: note.isRtl ? TextDirection.rtl : TextDirection.ltr,
                  style: context.text.bodyMedium,
                ),
              ],
              const SizedBox(height: Space.md),
              Row(
                children: [
                  Expanded(
                    child: PeaksBar(
                      peaks: note.peaks,
                      color: p.textSecondary.withValues(alpha: .55),
                      trackColor: p.textMuted.withValues(alpha: .25),
                      height: 22,
                    ),
                  ),
                  const SizedBox(width: Space.md),
                  Text(formatClock(note.duration), style: context.text.labelSmall?.merge(monoFigures)),
                ],
              ),
              _Footer(note: note),
            ],
          ),
        ),
      ),
    );
  }

  String _statusText(AppLocalizations l, WidgetRef ref) => switch (note.status) {
        NoteStatus.recording => l.statusRecording,
        NoteStatus.queued => l.statusQueued,
        NoteStatus.transcribing => l.statusTranscribing(
            ref.watch(pipelineProvider.select((s) => s.currentId == note.id ? (s.progress * 100).round() : 0)),
          ),
        NoteStatus.thinking => l.statusThinking,
        NoteStatus.indexing => l.statusIndexing,
        _ => l.untitled,
      };
}

class _Footer extends ConsumerWidget {
  const _Footer({required this.note});
  final Note note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final items = <Widget>[];

    if (note.status.isBusy) {
      final progress = ref.watch(pipelineProvider.select((s) => s.currentId == note.id ? s.progress : null));
      items.add(
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: note.status == NoteStatus.transcribing && progress != null && progress > 0 ? progress : null,
                ),
              ),
              const SizedBox(width: Space.sm),
              Flexible(
                child: Text(
                  switch (note.status) {
                    NoteStatus.transcribing => l.statusTranscribing(((progress ?? 0) * 100).round()),
                    NoteStatus.thinking => l.statusThinking,
                    NoteStatus.indexing => l.statusIndexing,
                    _ => l.statusQueued,
                  },
                  style: context.text.labelMedium?.copyWith(color: p.accentInk),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (note.status == NoteStatus.needsSpeechModel) {
      items.add(_Dot(color: p.accent, text: l.statusNeedsModel));
    } else if (note.status == NoteStatus.failed) {
      items.add(_Dot(color: p.danger, text: l.statusFailed));
    } else {
      if (note.openTasks > 0) {
        items.add(Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline_rounded, size: 16, color: p.textSecondary),
            const SizedBox(width: Space.xs),
            Text(l.openTasks(note.openTasks), style: context.text.labelMedium),
          ],
        ));
      }
      for (final t in note.tags.take(2)) {
        if (items.isNotEmpty) items.add(const SizedBox(width: Space.md));
        items.add(Text('#$t', style: context.text.labelMedium?.copyWith(color: p.textMuted)));
      }
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm + 2),
      child: Row(children: items),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Flexible(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: Space.sm),
            Flexible(child: Text(text, style: context.text.labelMedium, overflow: TextOverflow.ellipsis)),
          ],
        ),
      );
}
