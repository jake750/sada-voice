import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/layout.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../domain/note.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ai/note_brain.dart' show BrainPrompt;
import '../ai/transcript_timing.dart';
import '../export/export.dart';
import '../models/model_catalog.dart';
import '../models/models_screen.dart';
import '../pipeline/pipeline.dart';
import 'audio_controller.dart';
import 'transcript_find.dart';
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
  final _matches = TranscriptFind();

  /// The match the screen went to, or -1: "Find" only coloured the words, and
  /// in a long note they had to be looked for by hand.
  int _at = -1;
  int _jump = 0;
  Set<TranscriptWord> _atOf = const {};

  /// Opened from a search: go to the first match as soon as there is one.
  bool _goToFirst = false;

  /// The note as last seen. Once deleted, the screen keeps showing it while
  /// it closes instead of going blank.
  Note? _last;

  @override
  void initState() {
    super.initState();
    if (widget.query != null && widget.query!.isNotEmpty) {
      _tab = 1;
      _finding = true;
      _find.text = widget.query!;
      _goToFirst = true;
    }
  }

  void _ensureAudio(Note n) {
    if (_audio != null || n.status == NoteStatus.recording) return;
    // Someone who listens at 1.5× does so in every note.
    final prefs = ref.read(prefsProvider);
    _audio = ref.read(noteAudioFactoryProvider)(
      n.audioPath,
      initialSpeed: prefs.getDouble('playbackSpeed') ?? 1,
      onSpeed: (v) => unawaited(prefs.setDouble('playbackSpeed', v)),
    );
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
    final note = _last = ref.watch(noteProvider(widget.noteId)) ?? _last;
    if (note == null) return const Scaffold(body: SizedBox.shrink());
    _ensureAudio(note);
    final locale = Localizations.localeOf(context).languageCode;
    final speechReady = ref.watch(enginesProvider.select((e) => e.speech != null));
    final canRetranscribe = speechReady && !note.status.isBusy && note.status != NoteStatus.recording;
    final noteDir = note.isRtl ? TextDirection.rtl : TextDirection.ltr;
    final matches = _matches(note.segments, _finding ? _find.text : '');
    if (!identical(matches, _atOf)) {
      _atOf = matches;
      _at = _goToFirst && matches.isNotEmpty ? 0 : -1;
      if (matches.isNotEmpty) _goToFirst = false;
    }
    final margin = Space.page + sideMargin(context);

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
              if (note.transcript.isNotEmpty) PopupMenuItem(value: 'copy', child: Text(l.copy)),
              // Not while the note is being worked on: it would do nothing.
              if (note.transcript.isNotEmpty && !note.status.isBusy) PopupMenuItem(value: 'rethink', child: Text(l.rethink)),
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
                  padding: EdgeInsets.fromLTRB(margin, 0, margin, Space.lg),
                  sliver: SliverList.list(
                    children: [
                      Semantics(
                        header: true,
                        onTapHint: l.rename,
                        child: GestureDetector(
                          onTap: () => _rename(note),
                          child: Text(
                            note.title.isEmpty ? l.untitled : note.title,
                            textDirection: note.title.isEmpty ? null : noteDir,
                            style: context.text.headlineSmall,
                          ),
                        ),
                      ),
                      const SizedBox(height: Space.sm),
                      Text(
                        '${dayLabel(note.createdAt, locale: locale, today: l.today, yesterday: l.yesterday)} · '
                        '${timeOfDay(note.createdAt, locale, use24h: MediaQuery.alwaysUse24HourFormatOf(context))} · ${formatClock(note.duration)}',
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
                  padding: EdgeInsets.fromLTRB(margin, 0, margin, Space.xxl),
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
                      child: _tab == 0 ? _summary(note) : _transcript(note, matches),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_tab == 1 && matches.isNotEmpty) _MatchBar(count: matches.length, at: _at, onMove: (by) => _goToMatch(matches.length, by)),
          // Playback runs left to right in every language (media controls aren't mirrored).
          if (_audio != null)
            Directionality(
              textDirection: TextDirection.ltr,
              child: _PlayerBar(audio: _audio!, note: note, matches: matches),
            ),
        ],
      ),
    );
  }

  void _goToMatch(int count, int by) => setState(() {
        _at = _at < 0 && by < 0 ? count - 1 : (_at + by) % count;
        _jump++;
      });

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
        // Without the recording there is nothing to try again.
        action: note.error == NoteErrors.audioMissing ? null : l.retry,
        color: p.danger,
        onAction: () async {
          // Read first: after the wait this screen may be closed.
          final pipeline = ref.read(pipelineProvider.notifier);
          if (await ref.read(repositoryProvider).retry(note.id)) pipeline.enqueue(note.id);
        },
      );
    }
    final progress = ref.watch(pipelineProvider.select((s) => s.currentId == note.id ? s.progress : 0.0));
    final label = switch (note.status) {
      NoteStatus.transcribing => l.statusTranscribing((progress * 100).round()),
      NoteStatus.thinking => l.statusThinking,
      NoteStatus.indexing => l.statusIndexing,
      NoteStatus.recording => l.statusRecording,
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
          if (note.transcript.isEmpty) ...[
            const SizedBox(height: Space.md),
            Text(l.waitingTranscript, style: context.text.bodySmall),
          ],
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
      // Finished, with nothing to show: it isn't waiting for anything.
      if (note.status == NoteStatus.ready) {
        return KeyedSubtree(key: const ValueKey('s-none'), child: _InfoCard(icon: Icons.notes_rounded, text: l.noTasks));
      }
      return KeyedSubtree(key: const ValueKey('s-status'), child: _statusBlock(note));
    }
    final dir = note.isRtl ? TextDirection.rtl : TextDirection.ltr;
    final heuristic = note.brainEngine == 'heuristic' || note.brainEngine == null;
    final engineName = heuristic ? '' : _modelName(note.brainEngine!);
    final crashed = note.error == NoteErrors.modelCrash;
    // A quick summary with a model on the phone: the note is older than the
    // model, or too short to need it. "Add model" was no answer to either.
    final hasModel = ref.watch(enginesProvider.select((e) => e.brain.id != 'heuristic'));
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
                crashed
                    ? l.modelCrashHint
                    : (heuristic ? (hasModel ? l.summaryQuick : l.summaryHeuristic) : l.summaryBy(engineName)),
                style: context.text.labelSmall,
              ),
            ),
            if (heuristic && !crashed && !hasModel)
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ModelsScreen())),
                child: Text(l.addModel),
              )
            else if (heuristic && !crashed && !note.status.isBusy && BrainPrompt.worthAsking(note.transcript))
              TextButton(onPressed: () => ref.read(pipelineProvider.notifier).rethink(note.id), child: Text(l.rethink)),
          ],
        ),
        const SizedBox(height: Space.xl),
        Semantics(header: true, child: Text(l.tasks, style: context.text.titleMedium)),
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

  Widget _transcript(Note note, Set<TranscriptWord> matches) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    if (note.segments.isEmpty && note.transcript.isNotEmpty) {
      // The list's copy of the note has the text but not the word timings;
      // they come a moment later. It used to say "Waiting its turn" here.
      return Padding(
        key: const ValueKey('t-plain'),
        padding: const EdgeInsets.only(top: Space.lg),
        child: Text(note.transcript, textDirection: note.isRtl ? TextDirection.rtl : TextDirection.ltr, style: context.text.bodyLarge),
      );
    }
    if (note.segments.isEmpty) {
      return KeyedSubtree(
        key: const ValueKey('t-status'),
        child: note.error == NoteErrors.noSpeech ? _InfoCard(icon: Icons.hearing_disabled_rounded, text: l.noSpeech) : _statusBlock(note),
      );
    }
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
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) {
                          if (matches.isNotEmpty) _goToMatch(matches.length, 1);
                        },
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l.findInTranscript,
                          prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.textMuted),
                          suffixText: _find.text.trim().isEmpty ? null : l.matchesCount(matches.length),
                        ),
                      )
                    : Text(l.editHint, key: const ValueKey('hint'), style: context.text.bodySmall),
              ),
            ),
            IconButton(
              tooltip: _finding ? l.clearSearch : l.findInTranscript,
              icon: Icon(_finding ? Icons.close_rounded : Icons.search_rounded),
              onPressed: () => setState(() {
                _finding = !_finding;
                if (!_finding) _find.clear();
              }),
            ),
          ],
        ),
        if (note.status.isBusy) _statusBlock(note),
        if (note.error == NoteErrors.redoFailed) _InfoCard(icon: Icons.info_outline_rounded, text: l.redoFailed),
        const SizedBox(height: Space.sm),
        TranscriptView(
          note: note,
          position: _audio!.position,
          playing: _audio!.playing,
          matches: matches,
          current: _at < 0 ? null : matches.elementAt(_at),
          jump: _jump,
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
    // Kept here instead of in a controller: one closed right after the sheet
    // was still in use while the sheet slid away.
    var typed = note.segments[i].text;
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      // Scrolls when the keyboard and a large text size leave it no room.
      builder: (ctx) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(Space.page, 0, Space.page, MediaQuery.viewInsetsOf(ctx).bottom + Space.page),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.editLine, style: ctx.text.titleMedium),
            const SizedBox(height: Space.md),
            TextFormField(
              initialValue: typed,
              onChanged: (v) => typed = v,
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
                Expanded(child: FilledButton(onPressed: () => Navigator.pop(ctx, typed), child: Text(l.save))),
              ],
            ),
          ],
        ),
      ),
    );
    final old = note.segments[i];
    if (text == null || text.trim() == old.text || !mounted) return;
    final saved = await ref.read(repositoryProvider).editLine(note.id, i, was: old.text, line: retimeSegment(old, text));
    if (!mounted) return;
    if (saved) {
      // The search vector is cleared with the old text; index the new one.
      ref.read(pipelineProvider.notifier).scheduleBackfill();
    } else {
      _say(l.lineChanged);
    }
  }

  void _say(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _rename(Note note) async {
    final l = AppLocalizations.of(context);
    final repo = ref.read(repositoryProvider);
    final pipeline = ref.read(pipelineProvider.notifier);
    var typed = note.title;
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.rename),
        content: TextFormField(
          initialValue: typed,
          onChanged: (v) => typed = v,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          textDirection: note.title.isEmpty ? null : (note.isRtl ? TextDirection.rtl : TextDirection.ltr),
          decoration: InputDecoration(hintText: l.titleHint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, typed.trim()), child: Text(l.save)),
        ],
      ),
    );
    if (title != null && title.isNotEmpty && title != note.title && await repo.setTitle(note.id, title)) {
      pipeline.scheduleBackfill();
    }
  }

  Future<void> _retranscribe(Note note, String language) async {
    final l = AppLocalizations.of(context);
    // It replaces the text, and with it every line the user corrected.
    if (note.transcript.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.redoTitle),
          content: Text(l.redoBody),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.redoAction)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await ref.read(pipelineProvider.notifier).redo(note.id, language);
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
            // Before it is transcribed a note has only its audio to share.
            if (note.transcript.isNotEmpty) ...[
              ListTile(leading: const Icon(Icons.notes_rounded), title: Text(l.shareText), onTap: () => Navigator.pop(ctx, 'text')),
              ListTile(leading: const Icon(Icons.code_rounded), title: Text(l.shareMarkdown), onTap: () => Navigator.pop(ctx, 'md')),
            ],
            ListTile(leading: const Icon(Icons.graphic_eq_rounded), title: Text(l.shareAudio), onTap: () => Navigator.pop(ctx, 'audio')),
            const SizedBox(height: Space.sm),
          ],
        ),
      ),
    );
    final title = note.title.isEmpty ? l.untitled : note.title;
    try {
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
    } catch (_) {
      // The audio is gone, or there is no room for the copy to share.
      if (mounted) _say(l.shareFailed);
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
    ref.read(pipelineProvider.notifier).cancel(note.id);
    try {
      await ref.read(repositoryProvider).delete(note);
    } on FileSystemException {
      // The note stays with its audio: say so instead of closing as if done.
      if (mounted) _say(l.deleteFailed);
      return;
    }
    if (mounted) {
      _say(l.noteDeleted);
      // Unless back was pressed meanwhile: that would close the list as well.
      if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop();
    }
    unawaited(NoteExport.clearSharedAudio());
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
      // Grows with the phone's text size, which used to cut the labels.
      height: math.max(48, MediaQuery.textScalerOf(context).scale(15) * 1.4 + Space.xl),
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
    return MergeSemantics(
      child: Semantics(
        // A box to tick, not a plain button, for a screen reader.
        checked: task.done,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(Radii.control),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: _content(context, p),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, SadaPalette p) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm + 2),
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
      );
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

/// Steps through the words "Find in transcript" found. Next to the player
/// instead of the find box, which scrolls away with the first step.
class _MatchBar extends StatelessWidget {
  const _MatchBar({required this.count, required this.at, required this.onMove});
  final int count;
  final int at;
  final void Function(int by) onMove;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.hairline))),
      padding: const EdgeInsetsDirectional.only(start: Space.page, end: Space.sm),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                at < 0 ? l.matchesCount(count) : '${at + 1} / $count',
                // "2 / 5" keeps its order in Arabic.
                textDirection: at < 0 ? null : TextDirection.ltr,
                textAlign: Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.left,
                style: context.text.labelMedium,
              ),
            ),
          ),
          IconButton(tooltip: l.previousMatch, icon: const Icon(Icons.keyboard_arrow_up_rounded), onPressed: () => onMove(-1)),
          IconButton(tooltip: l.nextMatch, icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => onMove(1)),
        ],
      ),
    );
  }
}

/// Sticky player: seekable waveform, play/pause, ±10 s, speed.
class _PlayerBar extends StatelessWidget {
  const _PlayerBar({required this.audio, required this.note, required this.matches});
  final NoteAudio audio;
  final Note note;
  final Set<TranscriptWord> matches;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final total = note.durationMs == 0 ? 1 : note.durationMs;
    final markers = [for (final w in matches) w.startMs / total];
    return Container(
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.hairline))),
      padding: EdgeInsets.fromLTRB(Space.page, Space.md, Space.page, MediaQuery.paddingOf(context).bottom + Space.md),
      // Buttons that do nothing say less than what is wrong.
      child: ValueListenableBuilder<bool>(
        valueListenable: audio.error,
        builder: (context, failed, player) => failed
            ? Row(
                children: [
                  Icon(Icons.volume_off_rounded, size: 18, color: p.danger),
                  const SizedBox(width: Space.md),
                  Expanded(
                    // The bar runs left to right; the sentence follows its language.
                    child: Text(
                      l.audioFailed,
                      textDirection: Localizations.localeOf(context).languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
                      style: context.text.bodyMedium?.copyWith(color: p.textPrimary),
                    ),
                  ),
                ],
              )
            : player!,
        child: _player(context, l, p, markers),
      ),
    );
  }

  Widget _player(BuildContext context, AppLocalizations l, SadaPalette p, List<double> markers) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<int>(
            valueListenable: audio.duration,
            builder: (context, dur, _) => LayoutBuilder(
              builder: (context, c) {
                final rtl = Directionality.of(context) == TextDirection.rtl;
                int at(double dx) {
                  final f = ((rtl ? c.maxWidth - dx : dx) / c.maxWidth).clamp(0.0, 1.0);
                  return (f * (dur == 0 ? note.durationMs : dur)).round();
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => audio.seekMs(at(d.localPosition.dx)),
                  onHorizontalDragStart: (d) => audio.scrubTo(at(d.localPosition.dx)),
                  onHorizontalDragUpdate: (d) => audio.scrubTo(at(d.localPosition.dx)),
                  onHorizontalDragEnd: (_) => audio.endScrub(),
                  onHorizontalDragCancel: audio.endScrub,
                  child: ValueListenableBuilder<int>(
                    valueListenable: audio.position,
                    builder: (context, pos, _) => Semantics(
                      slider: true,
                      label: l.seekAudio,
                      value: formatClock(Duration(milliseconds: pos)),
                      increasedValue: formatClock(Duration(milliseconds: math.min(pos + 10000, dur))),
                      decreasedValue: formatClock(Duration(milliseconds: math.max(pos - 10000, 0))),
                      onIncrease: () => audio.skip(10000),
                      onDecrease: () => audio.skip(-10000),
                      child: Padding(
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
                  // Shrinks instead of wrapping with an hour on it or a large
                  // text size.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(formatClock(Duration(milliseconds: pos)), style: context.text.labelMedium?.merge(monoFigures)),
                  ),
                ),
              ),
              const Spacer(),
              IconButton(tooltip: l.back10, icon: const Icon(Icons.replay_10_rounded), onPressed: () => audio.skip(-10000)),
              const SizedBox(width: Space.sm),
              ValueListenableBuilder<bool>(
                valueListenable: audio.playing,
                builder: (context, playing, _) => Pressable(
                  semanticLabel: playing ? l.pause : l.play,
                  onTap: audio.toggle,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                    child: AnimatedSwitcher(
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
                  child: Tooltip(
                    message: l.playbackSpeed,
                    child: TextButton(
                      onPressed: audio.cycleSpeed,
                      style: TextButton.styleFrom(foregroundColor: p.textSecondary, padding: EdgeInsets.zero),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('${sp.toString().replaceAll(RegExp(r'\.0$'), '')}×', style: context.text.labelMedium?.merge(monoFigures)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
}
