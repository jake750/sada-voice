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

  /// The language picked for each note waiting to be transcribed again.
  final _redo = <String, String>{};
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
    if (!ref.mounted) return;
    // Until the installed models are known there seem to be none: a summary
    // that was cut short came back written by the built-in rules.
    await ref.read(modelManagerProvider.notifier).ready;
    if (!ref.mounted) return;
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
    // Still no speech model: they would only be put back to wait.
    if (ref.read(enginesProvider).speech == null) return;
    for (final id in await ref.read(repositoryProvider).waitingForSpeechModel()) {
      if (ref.mounted) enqueue(id);
    }
  }

  void enqueue(String id) {
    if (_has(id)) return;
    _queue.add(id);
    _publish();
    unawaited(_pump());
  }

  /// Stops work on a note that is being deleted: drops it from the queue and
  /// stops its transcription if it is running.
  void cancel(String id) {
    _queue.remove(id);
    _redo.remove(id);
    _cancels.remove(id)?.complete();
    _publish();
  }

  void cancelAll() {
    _queue.clear();
    _redo.clear();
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
    final n = await repo.listed(id);
    if (!ref.mounted || n == null || n.transcript.isEmpty || _has(id)) return;
    if (await repo.retry(id) && ref.mounted) enqueue(id);
  }

  /// Transcribes a note again, in the [language] the user says it is in. The
  /// text it has, corrections included, stays until the new one is ready: it
  /// used to be cleared first, and was lost when the second try failed.
  Future<void> redo(String id, String language) async {
    if (_has(id)) return;
    if (!await ref.read(repositoryProvider).retry(id) || !ref.mounted) return;
    _redo[id] = language;
    enqueue(id);
  }

  bool _has(String id) => state.currentId == id || _queue.contains(id);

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
          await _guard('indexing', _backfillEmbeddings);
          continue;
        }
        final id = _queue.removeFirst();
        _publish(currentId: id);
        await _guard(id, () => _process(id));
        _set(PipelineState(queued: _queue.toList()));
      }
    } finally {
      _running = false;
      _set(const PipelineState());
    }
  }

  /// Runs one piece of work. When the database itself refuses (a full phone),
  /// that note waits for the next start, but the ones behind it go on: the
  /// whole queue used to stop there.
  Future<void> _guard(String what, Future<void> Function() work) async {
    try {
      await work();
    } catch (e, st) {
      debugPrint('pipeline gave up on $what: $e\n$st');
    }
  }

  Future<void> _process(String id) async {
    final redo = _redo.remove(id);
    final repo = ref.read(repositoryProvider);
    final note = await repo.byId(id);
    if (note == null || !ref.mounted) return;
    final engines = ref.read(enginesProvider);
    final speech = engines.speech;
    final hasText = note.segments.isNotEmpty;
    final transcribe = !hasText || redo != null;
    if (transcribe && speech == null) {
      await repo.finish(id, hasText ? NoteStatus.ready : NoteStatus.needsSpeechModel);
      return;
    }
    // Read before beginStep clears it.
    final safeMode = note.error == NoteErrors.modelCrash;
    if (!await repo.beginStep(id, transcribe ? NoteStatus.transcribing : NoteStatus.thinking) || !ref.mounted) return;

    final stop = Completer<void>();
    _cancels[id] = stop;
    // While it is being transcribed again, the text it has is what to keep.
    var keepText = hasText && transcribe;
    try {
      var transcript = note.transcript;
      var language = note.language;
      if (transcribe) {
        final setting = ref.read(settingsProvider).speechLanguage;
        final result = await speech!.transcribe(
          note.audioPath,
          // A language picked for this note wins over the app setting.
          language: redo ?? note.language ?? (setting == 'auto' ? null : setting),
          cancelled: stop.future,
          onProgress: (p) => _publish(currentId: id, progress: p),
        );
        final text = joinSegments(result.segments);
        if (keepText && text.trim().isEmpty) {
          await repo.finish(id, NoteStatus.ready, error: NoteErrors.redoFailed);
          return;
        }
        transcript = text;
        language = result.language;
        if (!await repo.saveTranscript(id, segments: result.segments, transcript: transcript, language: language)) return;
        keepText = false;
      }
      if (transcript.trim().isEmpty) {
        await repo.finish(id, NoteStatus.ready, error: NoteErrors.noSpeech);
        return;
      }
      // Deleted meanwhile: don't run the summary model for nobody.
      if (!await repo.setStatus(id, NoteStatus.thinking)) return;
      if (ref.mounted) await _think(id, transcript, language, safeMode: safeMode);
    } on TranscriptionCancelled {
      return;
    } catch (e, st) {
      debugPrint('pipeline failed for $id: $e\n$st');
      if (!ref.mounted) return;
      if (keepText) {
        await repo.finish(id, NoteStatus.ready, error: NoteErrors.redoFailed);
      } else {
        await repo.finish(id, NoteStatus.failed, error: NoteErrors.transcribe);
      }
    } finally {
      _cancels.remove(id);
    }
  }

  Future<void> _backfillEmbeddings() async {
    // Runs at every start: without the search model there is nothing to do.
    if (ref.read(enginesProvider).embedder == null) return;
    final repo = ref.read(repositoryProvider);
    for (final id in await repo.withoutEmbedding()) {
      if (_queue.isNotEmpty) {
        _backfillPending = true; // new recordings first; finish afterwards
        return;
      }
      if (!ref.mounted) return;
      final embedder = ref.read(enginesProvider).embedder;
      if (embedder == null) return;
      final n = await repo.listed(id);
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
      final n = await repo.listed(id);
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
