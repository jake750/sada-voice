import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/note.dart';
import '../ai/embedder.dart';
import '../ai/note_brain.dart';
import '../ai/speech_to_text.dart';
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
/// Every step writes its own columns to the database before the next one
/// starts, so a note is never lost if the app is killed, a user edit made
/// meanwhile is never overwritten, and a note deleted meanwhile is never
/// brought back. [recover] re-queues interrupted work.
class Pipeline extends Notifier<PipelineState> {
  final _queue = Queue<String>();
  final _cancels = <String, Completer<void>>{};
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
    // Work in flight stops with the provider; nothing writes after it.
    ref.onDispose(() {
      _queue.clear();
      _backfillPending = false;
      for (final c in _cancels.values) {
        if (!c.isCompleted) c.complete();
      }
      _cancels.clear();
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

  /// Gives search vectors to finished notes that have none (new ones, and
  /// ones whose text was edited). Runs in the same queue as new notes (never
  /// two model calls at once) and yields to them.
  void scheduleBackfill() {
    _backfillPending = true;
    unawaited(_pump());
  }

  Future<void> _requeueWaiting() async {
    final all = await ref.read(repositoryProvider).list();
    for (final n in all.where((n) => n.status == NoteStatus.needsSpeechModel)) {
      enqueue(n.id);
    }
  }

  void enqueue(String id) {
    if (_queue.contains(id) || state.currentId == id) return;
    _queue.add(id);
    _publish();
    unawaited(_pump());
  }

  /// Stops work on a note that is being deleted: drops it from the queue and
  /// stops its transcription if it is running.
  void cancel(String id) {
    _queue.remove(id);
    _cancels.remove(id)?.complete();
    _publish();
  }

  void cancelAll() {
    _queue.clear();
    for (final c in _cancels.values) {
      c.complete();
    }
    _cancels.clear();
    _publish();
  }

  /// Re-runs only the summary step, e.g. after the transcript was edited or
  /// a better brain model was installed. It waits its turn in the queue, so
  /// it never runs a model while another note is using one.
  Future<void> rethink(String id) async {
    final repo = ref.read(repositoryProvider);
    final n = await repo.byId(id);
    if (n == null || n.transcript.isEmpty || state.currentId == id || _queue.contains(id)) return;
    if (await repo.retry(id)) enqueue(id);
  }

  void _publish({String? currentId, double progress = 0}) =>
      _set(PipelineState(currentId: currentId ?? state.currentId, progress: progress, queued: _queue.toList()));

  void _set(PipelineState s) {
    if (ref.mounted) state = s;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (ref.mounted && (_queue.isNotEmpty || _backfillPending)) {
        if (_queue.isEmpty) {
          _backfillPending = false;
          await _backfillEmbeddings();
          continue;
        }
        final id = _queue.removeFirst();
        _publish(currentId: id);
        await _process(id);
        _set(PipelineState(queued: _queue.toList()));
      }
    } finally {
      _running = false;
      _set(const PipelineState());
    }
  }

  Future<void> _process(String id) async {
    final repo = ref.read(repositoryProvider);
    final note = await repo.byId(id);
    if (note == null || !ref.mounted) return;
    final engines = ref.read(enginesProvider);
    final speech = engines.speech;
    final transcribe = note.segments.isEmpty;
    if (transcribe && speech == null) {
      await repo.finish(id, NoteStatus.needsSpeechModel);
      return;
    }
    // Read before beginStep clears it.
    final safeMode = note.error == NoteErrors.modelCrash;
    if (!await repo.beginStep(id, transcribe ? NoteStatus.transcribing : NoteStatus.thinking) || !ref.mounted) return;

    final stop = Completer<void>();
    _cancels[id] = stop;
    try {
      var transcript = note.transcript;
      var language = note.language;
      if (transcribe) {
        final setting = ref.read(settingsProvider).speechLanguage;
        final result = await speech!.transcribe(
          note.audioPath,
          // A language picked for this note wins over the app setting.
          language: note.language ?? (setting == 'auto' ? null : setting),
          cancelled: stop.future,
          onProgress: (p) => _publish(currentId: id, progress: p),
        );
        transcript = joinSegments(result.segments);
        language = result.language;
        if (!await repo.saveTranscript(id, segments: result.segments, transcript: transcript, language: language)) return;
      }
      if (transcript.trim().isEmpty) {
        await repo.finish(id, NoteStatus.ready, error: NoteErrors.noSpeech);
        return;
      }
      await repo.setStatus(id, NoteStatus.thinking);
      if (ref.mounted) await _think(id, transcript, language, safeMode: safeMode);
    } on TranscriptionCancelled {
      return;
    } catch (e, st) {
      debugPrint('pipeline failed for $id: $e\n$st');
      if (ref.mounted) await repo.finish(id, NoteStatus.failed, error: NoteErrors.transcribe);
    } finally {
      _cancels.remove(id);
    }
  }

  Future<void> _backfillEmbeddings() async {
    final repo = ref.read(repositoryProvider);
    final missing = (await repo.list())
        .where((n) =>
            n.status == NoteStatus.ready && n.embedding == null && n.transcript.trim().isNotEmpty && n.error != NoteErrors.modelCrash)
        .map((n) => n.id)
        .toList();
    for (final id in missing) {
      if (_queue.isNotEmpty) {
        _backfillPending = true; // new recordings first; finish afterwards
        return;
      }
      if (!ref.mounted) return;
      final embedder = ref.read(enginesProvider).embedder;
      if (embedder == null) return;
      final n = await repo.byId(id);
      if (n == null || n.status != NoteStatus.ready || n.embedding != null) continue;
      try {
        final v = await embedder.embedDocument(noteDocument(n), title: n.title);
        // The user may have edited the note while it was embedding.
        await repo.saveEmbedding(id, v, stillMatches: (c) => noteDocument(c) == noteDocument(n));
      } catch (e) {
        debugPrint('backfill embedding failed for $id: $e');
      }
    }
  }

  Future<void> _think(String id, String transcript, String? language, {bool safeMode = false}) async {
    final repo = ref.read(repositoryProvider);
    final engines = ref.read(enginesProvider);
    const rules = HeuristicBrain();

    BrainOutput out;
    if (safeMode) {
      out = await rules.think(transcript, language: language);
    } else {
      try {
        out = await engines.brain.think(transcript, language: language);
        if (out.engine != 'heuristic') {
          out = mergeWithSpoken(out, await rules.think(transcript, language: language), transcript: transcript);
        }
      } catch (e) {
        debugPrint('brain failed, using heuristic: $e');
        out = await rules.think(transcript, language: language);
      }
    }
    final embedder = safeMode ? null : engines.embedder;
    final saved = await repo.saveSummary(
      id,
      title: out.title,
      summary: out.summary,
      tasks: out.tasks,
      tags: out.tags,
      engine: out.engine,
      status: embedder == null ? NoteStatus.ready : NoteStatus.indexing,
    );
    if (!saved) return;

    if (embedder != null) {
      final n = await repo.byId(id);
      if (n == null) return;
      try {
        final v = await embedder.embedDocument(noteDocument(n), title: n.title);
        await repo.saveEmbedding(id, v, stillMatches: (c) => noteDocument(c) == noteDocument(n));
      } catch (e) {
        debugPrint('embedding failed: $e');
      }
    }
    await repo.finish(id, NoteStatus.ready, error: safeMode ? NoteErrors.modelCrash : null);
  }
}

final pipelineProvider = NotifierProvider<Pipeline, PipelineState>(Pipeline.new);
