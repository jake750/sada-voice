import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../domain/note.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ai/embedder.dart' show normalizeForSearch;
import '../ai/transcript_timing.dart';
import '../export/export.dart';
import '../models/model_catalog.dart';
import '../models/models_screen.dart';
import '../pipeline/pipeline.dart';
import 'audio_controller.dart';
import 'transcript_view.dart';

class NoteDetailScreen extends ConsumerStatefulWidget {
  const NoteDetailScreen({super.key, required this.noteId, this.query});
  final String noteId;
  final String? query;

  static Route<void> route(String id, {String? query}) => MaterialPageRoute(builder: (_) => NoteDetailScreen(noteId: id, query: query));

  @override
  ConsumerState<NoteDetailScreen> createState() => _NoteDetailScreenState();
}

class _NoteDetailScreenState extends ConsumerState<NoteDetailScreen> {
  NoteAudio? _audio;
  int _tab = 0; // 0 summary, 1 transcript
  bool _finding = false;
  final _find = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.query != null && widget.query!.isNotEmpty) {
      _tab = 1;
      _finding = true;
      _find.text = widget.query!;
    }
  }

  void _ensureAudio(Note n) {
    if (_audio != null || n.status == NoteStatus.recording) return;
    _audio = NoteAudio(n.audioPath);
    unawaited(_audio!.load(knownDurationMs: n.durationMs));
  }

  @override
  void dispose() {
    unawaited(_audio?.dispose());
    _find.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final note = ref.watch(noteProvider(widget.noteId));
    if (note == null) return const Scaffold(body: SizedBox.shrink());
    _ensureAudio(note);
    final locale = Localizations.localeOf(context).languageCode;
    final speechReady = ref.watch(enginesProvider.select((e) => e.speech != null));
    final canRetranscribe = speechReady && !note.status.isBusy && note.status != NoteStatus.recording;
    final noteDir = note.isRtl ? TextDirection.rtl : TextDirection.ltr;

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(tooltip: l.share, icon: const Icon(Icons.ios_share_rounded), onPressed: () => _share(note)),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz_rounded),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.control)),
            color: p.surface,
            onSelected: (v) => switch (v) {
              'rename' => _rename(note),
              'copy' => _copy(note),
              'rethink' => ref.read(pipelineProvider.notifier).rethink(note.id),
              'redo-ar' => _retranscribe(note, 'ar'),
              'redo-en' => _retranscribe(note, 'en'),
              'delete' => _delete(note),
              _ => null,
            },
            itemBuilder: (c) => [
              PopupMenuItem(value: 'rename', child: Text(l.rename)),
              PopupMenuItem(value: 'copy', child: Text(l.copy)),
              if (note.transcript.isNotEmpty) PopupMenuItem(value: 'rethink', child: Text(l.rethink)),
              // Whisper picks the language from the first words; when it
              // picked wrong, the user says which it is.
              if (canRetranscribe) ...[
                PopupMenuItem(value: 'redo-ar', child: Text(l.retranscribeAr)),
                PopupMenuItem(value: 'redo-en', child: Text(l.retranscribeEn)),
              ],
              PopupMenuItem(value: 'delete', child: Text(l.deleteNote, style: TextStyle(color: p.danger))),
            ],
          ),
          const SizedBox(width: Space.xs),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, Space.lg),
                  sliver: SliverList.list(
                    children: [
                      GestureDetector(
                        onTap: () => _rename(note),
                        child: Text(
                          note.title.isEmpty ? l.untitled : note.title,
                          textDirection: note.title.isEmpty ? null : noteDir,
                          style: context.text.headlineSmall,
                        ),
                      ),
                      const SizedBox(height: Space.sm),
                      Text(
                        '${dayLabel(note.createdAt, locale: locale, today: l.today, yesterday: l.yesterday)} · '
                        '${timeOfDay(note.createdAt, locale)} · ${formatClock(note.duration)}',
                        style: context.text.bodySmall?.merge(monoFigures).copyWith(fontFamily: 'Plex'),
                      ),
                      if (note.tags.isNotEmpty) ...[
                        const SizedBox(height: Space.md),
                        Wrap(
                          spacing: Space.sm,
                          runSpacing: Space.sm,
                          children: [for (final t in note.tags) _Tag(t)],
                        ),
                      ],
                      const SizedBox(height: Space.xl),
                      _Segmented(
                        labels: [l.tabSummary, l.tabTranscript],
                        index: _tab,
                        onChanged: (i) => setState(() => _tab = i),
                      ),
                    ],
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, Space.xxl),
                  sliver: SliverToBoxAdapter(
                    child: AnimatedSwitcher(
                      duration: Motion.of(context, Motion.softDuration),
                      switchInCurve: Motion.calm,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(position: Tween(begin: const Offset(0, .02), end: Offset.zero).animate(a), child: child),
                      ),
                      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                      child: _tab == 0 ? _summary(note) : _transcript(note),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Playback runs left to right in every language (media controls aren't mirrored).
          if (_audio != null)
            Directionality(
              textDirection: TextDirection.ltr,
              child: _PlayerBar(audio: _audio!, note: note, find: _finding ? _find.text : ''),
            ),
        ],
      ),
    );
  }

  Widget _statusBlock(Note note) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    if (note.status == NoteStatus.needsSpeechModel) {
      return _InfoCard(
        icon: Icons.download_rounded,
        text: l.statusNeedsModel,
        action: l.transcribeNow,
        onAction: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ModelsScreen())),
      );
    }
    if (note.status == NoteStatus.failed) {
      return _InfoCard(
        icon: Icons.error_outline_rounded,
        text: switch (note.error) {
          NoteErrors.tooLong => l.failedTooLong,
          NoteErrors.audioMissing => l.failedAudioMissing,
          _ => l.statusFailed,
        },
        action: l.retry,
        color: p.danger,
        onAction: () async {
          if (await ref.read(repositoryProvider).retry(note.id)) ref.read(pipelineProvider.notifier).enqueue(note.id);
        },
      );
    }
    final progress = ref.watch(pipelineProvider.select((s) => s.currentId == note.id ? s.progress : 0.0));
    final label = switch (note.status) {
      NoteStatus.transcribing => l.statusTranscribing((progress * 100).round()),
      NoteStatus.thinking => l.statusThinking,
      NoteStatus.indexing => l.statusIndexing,
      _ => l.statusQueued,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.text.labelLarge?.copyWith(color: p.accentInk)),
          const SizedBox(height: Space.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: note.status == NoteStatus.transcribing && progress > 0 ? progress : null,
            ),
          ),
          const SizedBox(height: Space.md),
          Text(l.waitingTranscript, style: context.text.bodySmall),
        ],
      ),
    );
  }

  Widget _summary(Note note) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    if (note.summary.isEmpty && note.tasks.isEmpty) {
      if (note.status == NoteStatus.ready && note.error == NoteErrors.noSpeech) {
        return KeyedSubtree(key: const ValueKey('s-empty'), child: _InfoCard(icon: Icons.hearing_disabled_rounded, text: l.noSpeech));
      }
      return KeyedSubtree(key: const ValueKey('s-status'), child: _statusBlock(note));
    }
    final dir = note.isRtl ? TextDirection.rtl : TextDirection.ltr;
    final heuristic = note.brainEngine == 'heuristic' || note.brainEngine == null;
    final engineName = heuristic ? '' : _modelName(note.brainEngine!);
    return Column(
      key: const ValueKey('summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Space.lg),
        if (note.status.isBusy) ...[_statusBlock(note)],
        if (note.summary.isNotEmpty)
          Entrance(child: Text(note.summary, textDirection: dir, style: context.text.bodyLarge)),
        const SizedBox(height: Space.md),
        Row(
          children: [
            Icon(Icons.lock_outline_rounded, size: 13, color: p.textMuted),
            const SizedBox(width: Space.xs + 2),
            Expanded(
              child: Text(
                note.error == NoteErrors.modelCrash ? l.modelCrashHint : (heuristic ? l.summaryHeuristic : l.summaryBy(engineName)),
                style: context.text.labelSmall,
              ),
            ),
            if (heuristic && note.error != NoteErrors.modelCrash)
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ModelsScreen())),
                child: Text(l.addModel),
              ),
          ],
        ),
        const SizedBox(height: Space.xl),
        Text(l.tasks, style: context.text.titleMedium),
        const SizedBox(height: Space.sm),
        if (note.tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            child: Text(l.noTasks, style: context.text.bodyMedium?.copyWith(color: p.textMuted)),
          )
        else
          for (var i = 0; i < note.tasks.length; i++)
            Entrance(
              index: i + 1,
              child: _TaskRow(
                task: note.tasks[i],
                dir: dir,
                onToggle: () {
                  HapticFeedback.selectionClick();
                  final t = note.tasks[i];
                  unawaited(ref.read(repositoryProvider).setTaskDone(note.id, i, t.text, !t.done));
                },
              ),
            ),
      ],
    );
  }

  Widget _transcript(Note note) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    if (note.segments.isEmpty) {
      return KeyedSubtree(
        key: const ValueKey('t-status'),
        child: note.error == NoteErrors.noSpeech ? _InfoCard(icon: Icons.hearing_disabled_rounded, text: l.noSpeech) : _statusBlock(note),
      );
    }
    final matches = _finding && _find.text.trim().isNotEmpty
        ? note.segments
            .expand((s) => s.words)
            .where((w) => normalizeForSearch(w.text).contains(normalizeForSearch(_find.text.trim())))
            .length
        : 0;
    return Column(
      key: const ValueKey('transcript'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Space.md),
        Row(
          children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.calmDuration),
                child: _finding
                    ? TextField(
                        key: const ValueKey('find'),
                        controller: _find,
                        autofocus: widget.query == null,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l.findInTranscript,
                          prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.textMuted),
                          suffixText: _find.text.isEmpty ? null : l.matchesCount(matches),
                        ),
                      )
                    : Text(l.editHint, key: const ValueKey('hint'), style: context.text.bodySmall),
              ),
            ),
            IconButton(
              tooltip: l.findInTranscript,
              icon: Icon(_finding ? Icons.close_rounded : Icons.search_rounded),
              onPressed: () => setState(() {
                _finding = !_finding;
                if (!_finding) _find.clear();
              }),
            ),
          ],
        ),
        const SizedBox(height: Space.sm),
        TranscriptView(
          note: note,
          position: _audio!.position,
          playing: _audio!.playing,
          find: _finding ? _find.text : '',
          onSeek: (ms) => _audio!.seekMs(ms, play: true),
          onEditSegment: (i) => _editSegment(note, i),
        ),
      ],
    );
  }

  String _modelName(String id) {
    for (final m in modelCatalog) {
      if (m.id == id) return m.name;
    }
    return id;
  }

  Future<void> _editSegment(Note note, int i) async {
    final l = AppLocalizations.of(context);
    final c = TextEditingController(text: note.segments[i].text);
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(Space.page, 0, Space.page, MediaQuery.viewInsetsOf(ctx).bottom + Space.page),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.editLine, style: ctx.text.titleMedium),
            const SizedBox(height: Space.md),
            TextField(
              controller: c,
              autofocus: true,
              maxLines: 6,
              minLines: 2,
              textDirection: note.isRtl ? TextDirection.rtl : TextDirection.ltr,
            ),
            const SizedBox(height: Space.lg),
            Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel))),
                const SizedBox(width: Space.md),
                Expanded(child: FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(l.save))),
              ],
            ),
          ],
        ),
      ),
    );
    c.dispose();
    if (text == null || text.trim() == note.segments[i].text) return;
    final segs = [...note.segments];
    segs[i] = retimeSegment(segs[i], text);
    // The search vector is cleared with the old text; index the new one.
    if (await ref.read(repositoryProvider).setSegments(note.id, segs, joinSegments(segs))) {
      ref.read(pipelineProvider.notifier).scheduleBackfill();
    }
  }

  Future<void> _rename(Note note) async {
    final l = AppLocalizations.of(context);
    final c = TextEditingController(text: note.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.rename),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: l.titleHint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(l.save)),
        ],
      ),
    );
    c.dispose();
    if (title != null && title.isNotEmpty && title != note.title && await ref.read(repositoryProvider).setTitle(note.id, title)) {
      ref.read(pipelineProvider.notifier).scheduleBackfill();
    }
  }

  Future<void> _retranscribe(Note note, String language) async {
    if (await ref.read(repositoryProvider).resetTranscript(note.id, language: language)) {
      ref.read(pipelineProvider.notifier).enqueue(note.id);
    }
  }

  Future<void> _copy(Note note) async {
    final l = AppLocalizations.of(context);
    await Clipboard.setData(ClipboardData(text: NoteExport.plainText(note, untitled: l.untitled, tasksLabel: l.tasks)));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.copied), duration: const Duration(seconds: 2)));
  }

  Future<void> _share(Note note) async {
    final l = AppLocalizations.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.notes_rounded), title: Text(l.shareText), onTap: () => Navigator.pop(ctx, 'text')),
            ListTile(leading: const Icon(Icons.code_rounded), title: Text(l.shareMarkdown), onTap: () => Navigator.pop(ctx, 'md')),
            ListTile(leading: const Icon(Icons.graphic_eq_rounded), title: Text(l.shareAudio), onTap: () => Navigator.pop(ctx, 'audio')),
            const SizedBox(height: Space.sm),
          ],
        ),
      ),
    );
    final title = note.title.isEmpty ? l.untitled : note.title;
    switch (choice) {
      case 'text':
        await NoteExport.shareText(NoteExport.plainText(note, untitled: l.untitled, tasksLabel: l.tasks), subject: title);
      case 'md':
        await NoteExport.shareText(
          NoteExport.markdown(note, untitled: l.untitled, tasksLabel: l.tasks, transcriptLabel: l.tabTranscript, summaryLabel: l.tabSummary),
          subject: title,
        );
      case 'audio':
        await NoteExport.shareAudio(note, title: title);
    }
  }

  Future<void> _delete(Note note) async {
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.deleteTitle),
        content: Text(l.deleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: context.palette.danger),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(context).pop();
    ref.read(pipelineProvider.notifier).cancel(note.id);
    await ref.read(repositoryProvider).delete(note);
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.sm + 2, vertical: Space.xs),
      decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(Radii.control)),
      child: Text(hashTag(text), style: context.text.labelMedium),
    );
  }
}

/// Two-option segmented control with a sliding thumb (soft curve).
class _Segmented extends StatelessWidget {
  const _Segmented({required this.labels, required this.index, required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(Radii.control)),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: Motion.of(context, Motion.softDuration),
            curve: Motion.soft,
            alignment: (index == 0) != rtl ? Alignment.centerLeft : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 1 / labels.length,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(Radii.control - 4),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 6, offset: const Offset(0, 1))],
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Expanded(
                  child: Semantics(
                    selected: i == index,
                    button: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (i != index) HapticFeedback.selectionClick();
                        onChanged(i);
                      },
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: Motion.calmDuration,
                          style: context.text.labelLarge!.copyWith(color: i == index ? p.textPrimary : p.textSecondary),
                          child: Text(labels[i]),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task, required this.onToggle, required this.dir});
  final NoteTask task;
  final VoidCallback onToggle;
  final TextDirection dir;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(Radii.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: Motion.of(context, Motion.calmDuration),
              curve: Motion.calm,
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(top: 1),
              decoration: BoxDecoration(
                color: task.done ? p.success : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: task.done ? p.success : p.textMuted, width: 1.5),
              ),
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.bounceDuration),
                transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Motion.bounce), child: c),
                child: task.done ? Icon(Icons.check_rounded, key: const ValueKey(1), size: 16, color: p.surface) : const SizedBox(key: ValueKey(0)),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: Motion.calmDuration,
                    style: context.text.bodyLarge!.copyWith(
                      height: 1.45,
                      color: task.done ? p.textMuted : p.textPrimary,
                      decoration: task.done ? TextDecoration.lineThrough : TextDecoration.none,
                      decorationColor: p.textMuted,
                    ),
                    child: Text(task.text, textDirection: dir),
                  ),
                  if (task.due != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(task.due!, textDirection: dir, style: context.text.labelMedium?.copyWith(color: p.accentInk)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.icon, required this.text, this.action, this.onAction, this.color});
  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.only(top: Space.lg),
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(Radii.card), border: Border.all(color: p.hairline)),
      child: Row(
        children: [
          Icon(icon, color: color ?? p.textSecondary),
          const SizedBox(width: Space.md),
          Expanded(child: Text(text, style: context.text.bodyMedium?.copyWith(color: p.textPrimary))),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

/// Sticky player: seekable waveform, play/pause, ±10 s, speed.
class _PlayerBar extends StatelessWidget {
  const _PlayerBar({required this.audio, required this.note, required this.find});
  final NoteAudio audio;
  final Note note;
  final String find;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final q = normalizeForSearch(find.trim());
    final total = note.durationMs == 0 ? 1 : note.durationMs;
    final markers = q.isEmpty
        ? const <double>[]
        : [
            for (final s in note.segments)
              for (final w in s.words)
                if (normalizeForSearch(w.text).contains(q)) w.startMs / total,
          ];
    return Container(
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.hairline))),
      padding: EdgeInsets.fromLTRB(Space.page, Space.md, Space.page, MediaQuery.paddingOf(context).bottom + Space.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<int>(
            valueListenable: audio.duration,
            builder: (context, dur, _) => LayoutBuilder(
              builder: (context, c) {
                final rtl = Directionality.of(context) == TextDirection.rtl;
                void seekTo(double dx) {
                  final f = ((rtl ? c.maxWidth - dx : dx) / c.maxWidth).clamp(0.0, 1.0);
                  audio.seekMs((f * (dur == 0 ? note.durationMs : dur)).round());
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => seekTo(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => seekTo(d.localPosition.dx),
                  child: ValueListenableBuilder<int>(
                    valueListenable: audio.position,
                    builder: (context, pos, _) => Padding(
                      padding: const EdgeInsets.only(bottom: Space.sm),
                      child: PeaksBar(
                        peaks: note.peaks,
                        color: p.accent,
                        trackColor: p.textMuted.withValues(alpha: .35),
                        progress: dur == 0 ? 0 : pos / dur,
                        height: 36,
                        markers: markers,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: Space.xs),
          Row(
            children: [
              ValueListenableBuilder<int>(
                valueListenable: audio.position,
                builder: (context, pos, _) => SizedBox(
                  width: 56,
                  child: Text(formatClock(Duration(milliseconds: pos)), style: context.text.labelMedium?.merge(monoFigures)),
                ),
              ),
              const Spacer(),
              IconButton(tooltip: l.back10, icon: const Icon(Icons.replay_10_rounded), onPressed: () => audio.skip(-10000)),
              const SizedBox(width: Space.sm),
              Pressable(
                semanticLabel: l.play,
                onTap: audio.toggle,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: audio.playing,
                    builder: (context, playing, _) => AnimatedSwitcher(
                      duration: Motion.of(context, Motion.pressDuration * 2),
                      transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                      child: Icon(
                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        key: ValueKey(playing),
                        color: p.onAccent,
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Space.sm),
              IconButton(tooltip: l.fwd10, icon: const Icon(Icons.forward_10_rounded), onPressed: () => audio.skip(10000)),
              const Spacer(),
              ValueListenableBuilder<double>(
                valueListenable: audio.speed,
                builder: (context, sp, _) => SizedBox(
                  width: 56,
                  child: TextButton(
                    onPressed: audio.cycleSpeed,
                    style: TextButton.styleFrom(foregroundColor: p.textSecondary, padding: EdgeInsets.zero),
                    child: Text('${sp.toString().replaceAll(RegExp(r'\.0$'), '')}×', style: context.text.labelMedium?.merge(monoFigures)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
