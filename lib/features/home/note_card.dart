import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../domain/note.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ai/embedder.dart';
import '../pipeline/pipeline.dart';

/// One note in the list. Shows where it is in the pipeline, never a bare spinner.
class NoteCard extends ConsumerWidget {
  const NoteCard({super.key, required this.note, required this.onTap, this.snippet, this.terms});

  final Note note;
  final VoidCallback onTap;

  /// Search snippet shown instead of the summary.
  final String? snippet;

  /// What was searched for, marked in the text.
  final SearchTerms? terms;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final locale = Localizations.localeOf(context).languageCode;
    final busy = note.status.isBusy || note.status == NoteStatus.recording;
    final body = snippet ?? _preview(note.summary.isNotEmpty ? note.summary : note.transcript);
    // While a note is processing the footer shows the step; the title stays put.
    final title = note.title.isNotEmpty ? note.title : l.untitled;
    final textDir = note.transcript.isEmpty && note.title.isEmpty
        ? null
        : (note.isRtl ? TextDirection.rtl : TextDirection.ltr);

    return MergeSemantics(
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
                      layoutBuilder: (current, previous) => Stack(
                        alignment: AlignmentDirectional.topStart,
                        children: [...previous, ?current],
                      ),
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
                    timeOfDay(note.createdAt, locale, use24h: MediaQuery.alwaysUse24HourFormatOf(context)),
                    // Plex Mono has no Arabic letters for the am/pm mark.
                    style: context.text.labelSmall?.merge(monoFigures).copyWith(fontFamily: 'Plex'),
                  ),
                ],
              ),
              if (body.isNotEmpty) ...[
                const SizedBox(height: Space.xs + 2),
                Text.rich(
                  TextSpan(
                    children: [
                      for (final (text, hit) in terms?.mark(body) ?? [(body, false)])
                        TextSpan(text: text, style: hit ? TextStyle(backgroundColor: p.marker, color: p.textPrimary) : null),
                    ],
                  ),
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
}

/// Enough for the two lines a card shows. Until a note has its summary, the
/// card was given the whole transcript to lay out: up to an hour of speech.
String _preview(String s) {
  if (s.length <= 400) return s;
  final cut = s.lastIndexOf(' ', 400);
  return s.substring(0, cut > 0 ? cut : 400);
}

class _Footer extends ConsumerWidget {
  const _Footer({required this.note});
  final Note note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final Widget child;

    if (note.status.isBusy) {
      final progress = ref.watch(pipelineProvider.select((s) => s.currentId == note.id ? s.progress : null));
      child = Row(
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
      );
    } else if (note.status == NoteStatus.recording) {
      child = _Dot(color: p.accent, text: l.statusRecording);
    } else if (note.status == NoteStatus.needsSpeechModel) {
      child = _Dot(color: p.accent, text: l.statusNeedsModel);
    } else if (note.status == NoteStatus.failed) {
      child = _Dot(color: p.danger, text: l.statusFailed);
    } else if (note.openTasks > 0 || note.tags.isNotEmpty) {
      // Wraps instead of running off the card with two long tags or a large
      // text size.
      child = Wrap(
        spacing: Space.md,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (note.openTasks > 0)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline_rounded, size: 16, color: p.textSecondary),
                const SizedBox(width: Space.xs),
                Flexible(child: Text(l.openTasks(note.openTasks), style: context.text.labelMedium)),
              ],
            ),
          for (final t in note.tags.take(2))
            Text(
              hashTag(t),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelMedium?.copyWith(color: p.textMuted),
            ),
        ],
      );
    } else {
      return const SizedBox.shrink();
    }
    return Padding(padding: const EdgeInsets.only(top: Space.sm + 2), child: child);
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: Space.sm),
          Flexible(child: Text(text, style: context.text.labelMedium, overflow: TextOverflow.ellipsis)),
        ],
      );
}
