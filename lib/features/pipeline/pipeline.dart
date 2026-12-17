import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/note.dart';
import '../ai/embedder.dart';
import '../ai/note_brain.dart';
import '../ai/transcript_timing.dart';

@immutable
class PipelineState {
  const PipelineState({this.currentId, this.progress = 0, this.queued = const []});
  final String? currentId;

  /// 0..1 for the transcription step; other steps are indeterminate.
  final double progress;
  final List<String> queued;
}

/// Runs notes through transcribe → think → index, one at a time, on device.
///
/// Every step writes to the database before the next one starts, so a note
/// is never lost if the app is killed; [recover] re-queues interrupted work.
class Pipeline extends Notifier<PipelineState> {
  final _queue = Queue<String>();
  bool _running = false;
  bool _backfillPending = false;

  @override
  PipelineState build() {
    // A newly installed speech model picks up notes that were waiting for it.
    ref.listen(enginesProvider, (prev, next) {
      if (prev?.speech == null && next.speech != null) unawaited(_requeueWaiting());
      // A newly installed search model indexes the notes recorded before it.
      if (prev?.embedder == null && next.embedder != null) scheduleBackfill();
    });
    return const PipelineState();
  }

  Future<void> recover() async {
    final notes = await ref.read(repositoryProvider).recoverInterrupted();
    for (final n in notes) {
      enqueue(n.id);
    }
    await _requeueWaiting();
    scheduleBackfill();
  }

  /// Gives search vectors to finished notes that have none. Runs in the same
  /// queue as new notes (never two model calls at once) and yields to them.
  void scheduleBackfill() {
    _backfillPending = true;
    unawaited(_pump());
  }

  Future<void> _requeueWaiting() async {
    final all = await ref.read(repositoryProvider).all();
    for (final n in all.where((n) => n.status == NoteStatus.needsSpeechModel)) {
      enqueue(n.id);
    }
  }

  void enqueue(String id) {
    if (_queue.contains(id) || state.currentId == id) return;
    _queue.add(id);
    state = PipelineState(currentId: state.currentId, progress: state.progress, queued: _queue.toList());
    unawaited(_pump());
  }

  /// Re-runs only the summary step, e.g. after the transcript was edited or
  /// a better brain model was installed.
  Future<void> rethink(String id) async {
    final repo = ref.read(repositoryProvider);
    final n = await repo.byId(id);
    if (n == null || n.transcript.isEmpty) return;
    await repo.upsert(n.copyWith(status: NoteStatus.thinking));
    state = PipelineState(currentId: id, queued: _queue.toList());
    try {
      await _think(n);
    } finally {
      state = PipelineState(queued: _queue.toList());
    }
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty || _backfillPending) {
        if (_queue.isEmpty) {
          _backfillPending = false;
          await _backfillEmbeddings();
          continue;
        }
        final id = _queue.removeFirst();
        state = PipelineState(currentId: id, queued: _queue.toList());
        await _process(id);
      }
    } finally {
      _running = false;
      state = const PipelineState();
    }
  }

  Future<void> _process(String id) async {
    final repo = ref.read(repositoryProvider);
    final found = await repo.byId(id);
    if (found == null) return;
    var note = found;
    final engines = ref.read(enginesProvider);
    final speech = engines.speech;
    if (speech == null) {
      await repo.upsert(note.copyWith(status: NoteStatus.needsSpeechModel));
      return;
    }

    try {
      if (note.segments.isEmpty) {
        note = note.copyWith(status: NoteStatus.transcribing, clearError: true);
        await repo.upsert(note);
        final lang = ref.read(settingsProvider).speechLanguage;
        final result = await speech.transcribe(
          note.audioPath,
          language: lang == 'auto' ? null : lang,
          onProgress: (p) => state = PipelineState(currentId: id, progress: p, queued: _queue.toList()),
        );
        note = note.copyWith(
          segments: result.segments,
          transcript: joinSegments(result.segments),
          language: result.language,
        );
        await repo.upsert(note);
      }
      if (note.transcript.trim().isEmpty) {
        await repo.upsert(note.copyWith(status: NoteStatus.ready, error: 'no-speech'));
        return;
      }
      await _think(note);
    } catch (e, st) {
      debugPrint('pipeline failed for $id: $e\n$st');
      await repo.upsert(note.copyWith(status: NoteStatus.failed, error: 'transcribe'));
    }
  }

  Future<void> _backfillEmbeddings() async {
    final repo = ref.read(repositoryProvider);
    final missing = (await repo.all())
        .where((n) => n.status == NoteStatus.ready && n.embedding == null && n.transcript.trim().isNotEmpty)
        .map((n) => n.id)
        .toList();
    for (final id in missing) {
      if (_queue.isNotEmpty) {
        _backfillPending = true; // new recordings first; finish afterwards
        return;
      }
      final embedder = ref.read(enginesProvider).embedder;
      if (embedder == null) return;
      final n = await repo.byId(id);
      if (n == null || n.status != NoteStatus.ready || n.embedding != null) continue;
      try {
        final v = await embedder.embedDocument(noteDocument(n), title: n.title);
        // Re-read: the user may have edited the note while it was embedding.
        final fresh = await repo.byId(id);
        if (fresh != null && fresh.status == NoteStatus.ready && fresh.transcript == n.transcript && fresh.title == n.title) {
          await repo.upsert(fresh.copyWith(embedding: v));
        }
      } catch (e) {
        debugPrint('backfill embedding failed for $id: $e');
      }
    }
  }

  Future<void> _think(Note start) async {
    final repo = ref.read(repositoryProvider);
    final engines = ref.read(enginesProvider);
    var note = start.copyWith(status: NoteStatus.thinking);
    await repo.upsert(note);

    BrainOutput out;
    try {
      out = await engines.brain.think(note.transcript, language: note.language);
      if (out.engine != 'heuristic') {
        out = preferSpokenTasks(out, await const HeuristicBrain().think(note.transcript, language: note.language));
      }
    } catch (e) {
      debugPrint('brain failed, using heuristic: $e');
      out = await const HeuristicBrain().think(note.transcript, language: note.language);
    }
    // Keep task check-marks the user already set when re-thinking.
    final doneBefore = {for (final t in note.tasks.where((t) => t.done)) t.text};
    note = note.copyWith(
      title: out.title.isEmpty ? note.title : out.title,
      summary: out.summary,
      tasks: out.tasks.map((t) => doneBefore.contains(t.text) ? t.copyWith(done: true) : t).toList(),
      tags: out.tags,
      brainEngine: out.engine,
      status: engines.embedder == null ? NoteStatus.ready : NoteStatus.indexing,
    );
    await repo.upsert(note);

    final embedder = engines.embedder;
    if (embedder != null) {
      try {
        final v = await embedder.embedDocument(noteDocument(note), title: note.title);
        note = note.copyWith(embedding: v);
      } catch (e) {
        debugPrint('embedding failed: $e');
      }
      await repo.upsert(note.copyWith(status: NoteStatus.ready));
    }
  }
}

final pipelineProvider = NotifierProvider<Pipeline, PipelineState>(Pipeline.new);
