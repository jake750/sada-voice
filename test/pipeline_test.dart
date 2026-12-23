import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sada/app/providers.dart';
import 'package:sada/core/wav.dart';
import 'package:sada/data/note_repository.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/ai/embedder.dart';
import 'package:sada/features/ai/note_brain.dart';
import 'package:sada/features/ai/speech_to_text.dart';
import 'package:sada/features/ai/transcript_timing.dart';
import 'package:sada/features/pipeline/pipeline.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Speech to text that waits until the test lets it finish.
class _GateStt implements SpeechToText {
  final gate = Completer<void>();
  final started = Completer<void>();

  /// The language it was last asked for.
  String? language;

  @override
  Future<SttResult> transcribe(String wavPath, {String? language, Future<void>? cancelled, void Function(double)? onProgress}) async {
    this.language = language;
    if (!started.isCompleted) started.complete();
    final how = await Future.any([gate.future.then((_) => 'done'), if (cancelled != null) cancelled.then((_) => 'cancel')]);
    if (how == 'cancel') throw const TranscriptionCancelled();
    const text = 'I need to email Sara the budget today and then book the room for Friday';
    return SttResult(language: 'en', segments: [TranscriptSegment(startMs: 0, endMs: 4000, text: text, words: spreadWords(text, 0, 4000))]);
  }
}

/// Speech to text that answers at once with whatever the test says.
class _ScriptedStt implements SpeechToText {
  _ScriptedStt(this.answer);
  final SttResult Function() answer;

  @override
  Future<SttResult> transcribe(String wavPath, {String? language, Future<void>? cancelled, void Function(double)? onProgress}) async => answer();
}

/// A summary model that waits until the test lets it answer.
class _GateBrain implements NoteBrain {
  final gate = Completer<void>();
  final started = Completer<void>();

  @override
  String get id => 'test-model';

  @override
  Future<BrainOutput> think(String transcript, {String? language}) async {
    if (!started.isCompleted) started.complete();
    await gate.future;
    return const BrainOutput(
      title: 'Budget and room',
      summary: 'Send the budget, book the room.',
      tasks: [NoteTask(text: 'Email Sara the budget')],
      tags: ['work'],
      engine: 'test-model',
    );
  }
}

class _CountingEmbedder implements Embedder {
  int calls = 0;
  @override
  Future<Float32List> embedDocument(String text, {String? title}) async {
    calls++;
    return Float32List.fromList([1, 0, 0]);
  }

  @override
  Future<Float32List> embedQuery(String text) async => Float32List.fromList([1, 0, 0]);
}

Note recorded(String id, String audioPath, {NoteStatus status = NoteStatus.queued, int attempts = 0}) =>
    Note(id: id, createdAt: DateTime(2026, 12, 17), audioPath: audioPath, status: status, attempts: attempts);

Future<void> until(FutureOr<bool> Function() done, {int tries = 200}) async {
  for (var i = 0; i < tries; i++) {
    if (await done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not met in time');
}

void main() {
  sqfliteFfiInit();
  late Directory tmp;
  late NoteRepository repo;
  late File audio;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('sada_pipe');
    repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'p.db'));
    audio = File(p.join(tmp.path, 'a.wav'))..writeAsBytesSync([...wavHeader(3200), ...List.filled(3200, 0)]);
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() async {
    await repo.close();
    await tmp.delete(recursive: true);
  });

  Future<ProviderContainer> containerWith(Engines engines) async {
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        repositoryProvider.overrideWithValue(repo),
        appDirProvider.overrideWithValue(tmp),
        enginesProvider.overrideWithValue(engines),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('wav repair', () {
    test('a recording cut off by a kill gets its header and length back', () async {
      // The recorder leaves the first 44 bytes zero until it stops.
      final f = File(p.join(tmp.path, 'cut.wav'))..writeAsBytesSync([...List.filled(44, 0), ...List.filled(32000 * 3 + 1, 7)]);
      final d = await repairWav(f);
      expect(d!.inMilliseconds, 3000);
      final bytes = f.readAsBytesSync();
      final info = parseWav(Uint8List.sublistView(bytes, 0, 64), bytes.length)!;
      expect(info.sampleRate, 16000);
      expect(info.channels, 1);
      expect(info.dataBytes, 32000 * 3);
      expect(info.dataOffset, 44);
    });

    test('a finished recording is left as it is', () async {
      final before = audio.readAsBytesSync();
      expect((await repairWav(audio))!.inMilliseconds, 100);
      expect(audio.readAsBytesSync(), before);
    });

    test('an empty recording has no audio', () async {
      final f = File(p.join(tmp.path, 'empty.wav'))..writeAsBytesSync(List.filled(44, 0));
      expect(await repairWav(f), isNull);
    });

    test('reads PCM in pieces, mixed to mono floats', () async {
      final f = File(p.join(tmp.path, 'pcm.wav'));
      final pcm = ByteData(2 * 40000);
      for (var i = 0; i < 40000; i++) {
        pcm.setInt16(i * 2, i.isEven ? 16384 : -16384, Endian.little);
      }
      f.writeAsBytesSync([...wavHeader(pcm.lengthInBytes), ...pcm.buffer.asUint8List()]);
      final bytes = f.readAsBytesSync();
      final info = parseWav(Uint8List.sublistView(bytes, 0, 64), bytes.length)!;
      final chunks = await readPcmChunks(f, info, seconds: 1).toList();
      expect(chunks.map((c) => c.length), [16000, 16000, 8000]);
      // The speech isolate reads the same pieces without awaiting.
      expect(readWavInfoSync(f.path)!.dataBytes, info.dataBytes);
      final sync = readPcmChunksSync(f.path, info, seconds: 1).toList();
      expect(sync.map((c) => c.length), [16000, 16000, 8000]);
      expect(sync.last.last, chunks.last.last);
      expect(chunks.first[0], closeTo(.5, 1e-6));
      expect(chunks.first[1], closeTo(-.5, 1e-6));
    });
  });

  group('recovery', () {
    test('a recording the app was killed in is repaired and queued', () async {
      final f = File(p.join(tmp.path, 'r.wav'))..writeAsBytesSync([...List.filled(44, 0), ...List.filled(64000, 1)]);
      await repo.insert(recorded('r', f.path, status: NoteStatus.recording));
      final queued = await repo.recoverInterrupted();
      expect(queued.map((n) => n.id), ['r']);
      final n = (await repo.byId('r'))!;
      expect(n.status, NoteStatus.queued);
      expect(n.durationMs, 2000);
    });

    test('a note that keeps crashing the app is given up on', () async {
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'hello there', words: spreadWords('hello there', 0, 1000))];
      await repo.insert(recorded('long', audio.path, status: NoteStatus.transcribing, attempts: 2));
      await repo.insert(recorded('once', audio.path, status: NoteStatus.transcribing, attempts: 1));
      await repo.insert(Note.fromRow({...recorded('model', audio.path, status: NoteStatus.thinking, attempts: 2).copyWith(segments: segs, transcript: 'hello there').toRow()}));
      await repo.insert(Note.fromRow({...recorded('rules', audio.path, status: NoteStatus.thinking, attempts: 3).copyWith(segments: segs, transcript: 'hello there').toRow()}));
      final queued = (await repo.recoverInterrupted()).map((n) => n.id).toSet();

      expect(queued, {'once', 'model'});
      expect((await repo.byId('long'))!.status, NoteStatus.failed);
      expect((await repo.byId('long'))!.error, NoteErrors.tooLong);
      expect((await repo.byId('once'))!.status, NoteStatus.queued);
      // Its transcript is there: summarise once more with the built-in rules.
      expect((await repo.byId('model'))!.error, NoteErrors.modelCrash);
      expect((await repo.byId('rules'))!.error, NoteErrors.tooLong);
    });

    test('a recovered recording gets its preview back from the file', () async {
      final loud = [for (var i = 0; i < 16000; i++) ...const [0xff, 0x3f]];
      final f = File(p.join(tmp.path, 'p.wav'))..writeAsBytesSync([...List.filled(44, 0), ...loud]);
      await repo.insert(recorded('p', f.path, status: NoteStatus.recording));
      await repo.recoverInterrupted();
      final n = (await repo.byId('p'))!;
      expect(n.peaks, hasLength(48));
      expect(n.peaks, everyElement(greaterThan(.5)));
    });

    test('a retry starts the count again', () async {
      await repo.insert(recorded('n', audio.path, status: NoteStatus.failed, attempts: 2));
      await repo.retry('n');
      expect((await repo.byId('n'))!.attempts, 0);
      expect((await repo.byId('n'))!.status, NoteStatus.queued);
    });
  });

  group('pipeline', () {
    test('a note deleted while transcribing is not brought back', () async {
      final stt = _GateStt();
      final c = await containerWith(Engines(speech: stt, brain: const HeuristicBrain()));
      await repo.insert(recorded('gone', audio.path));
      c.read(pipelineProvider.notifier).enqueue('gone');
      await stt.started.future;
      expect((await repo.byId('gone'))!.status, NoteStatus.transcribing);

      c.read(pipelineProvider.notifier).cancel('gone');
      await repo.delete((await repo.byId('gone'))!);
      stt.gate.complete();
      await until(() => c.read(pipelineProvider).currentId == null);
      expect(await repo.byId('gone'), isNull);
      expect(await repo.list(), isEmpty);
    });

    test('a note deleted while summarising is not brought back', () async {
      final brain = _GateBrain();
      final stt = _GateStt()..gate.complete();
      final c = await containerWith(Engines(speech: stt, brain: brain));
      await repo.insert(recorded('gone', audio.path));
      c.read(pipelineProvider.notifier).enqueue('gone');
      await brain.started.future;
      await repo.delete((await repo.byId('gone'))!);
      brain.gate.complete();
      await until(() => c.read(pipelineProvider).currentId == null);
      expect(await repo.list(), isEmpty);
    });

    test('a tick and a rename made while summarising are kept', () async {
      final brain = _GateBrain();
      final stt = _GateStt()..gate.complete();
      final embedder = _CountingEmbedder();
      final c = await containerWith(Engines(speech: stt, brain: brain, embedder: embedder));
      await repo.insert(recorded('n', audio.path));
      c.read(pipelineProvider.notifier).enqueue('n');
      await brain.started.future;
      await repo.setTitle('n', 'My own title');
      brain.gate.complete();
      await until(() async => (await repo.byId('n'))!.status == NoteStatus.ready);

      final n = (await repo.byId('n'))!;
      expect(n.title, 'My own title');
      expect(n.summary, 'Send the budget, book the room.');
      expect(n.embedding, isNotNull);
      expect(n.attempts, 0);

      // Ticked after the summary, then re-summarised: the tick stays.
      expect(n.tasks, isNotEmpty);
      final ticked = n.tasks.first.text;
      expect(await repo.setTaskDone('n', 0, ticked, true), isTrue);
      final again = _GateBrain()..gate.complete();
      final c2 = await containerWith(Engines(speech: stt, brain: again, embedder: embedder));
      await c2.read(pipelineProvider.notifier).rethink('n');
      await until(() async => (await repo.byId('n'))!.status == NoteStatus.ready && c2.read(pipelineProvider).currentId == null);
      final after = (await repo.byId('n'))!;
      expect(after.tasks.firstWhere((t) => t.text == ticked).done, isTrue);
      expect(after.title, 'My own title');
    });

    test('a stale task tick is refused instead of ticking the wrong task', () async {
      await repo.insert(recorded('n', audio.path).copyWith(tasks: const [NoteTask(text: 'A'), NoteTask(text: 'B')]));
      expect(await repo.setTaskDone('n', 0, 'B', true), isFalse);
      expect((await repo.byId('n'))!.tasks.every((t) => !t.done), isTrue);
    });

    test('editing the text clears its search vector until it is indexed again', () async {
      final embedder = _CountingEmbedder();
      final c = await containerWith(Engines(brain: const HeuristicBrain(), embedder: embedder));
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'old words', words: spreadWords('old words', 0, 1000))];
      await repo.insert(Note.fromRow({
        ...recorded('n', audio.path, status: NoteStatus.ready).copyWith(segments: segs, transcript: 'old words').toRow(),
        'embedding': Float32List.fromList([0, 1, 0]).buffer.asUint8List(),
      }));
      expect(await repo.editLine('n', 0, was: 'old words', line: retimeSegment(segs.first, 'new words')), isTrue);
      expect((await repo.byId('n'))!.transcript, 'new words');
      expect((await repo.byId('n'))!.embedding, isNull);
      c.read(pipelineProvider.notifier).scheduleBackfill();
      await until(() async => (await repo.byId('n'))!.embedding != null);
      expect(embedder.calls, 1);
    });

    test('an edit to a line that changed meanwhile is refused', () async {
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'new text', words: spreadWords('new text', 0, 1000))];
      await repo.insert(Note.fromRow({...recorded('n', audio.path, status: NoteStatus.ready).copyWith(segments: segs, transcript: 'new text').toRow()}));
      expect(await repo.editLine('n', 0, was: 'old text', line: retimeSegment(segs.first, 'my fix')), isFalse);
      expect(await repo.editLine('n', 5, was: 'new text', line: retimeSegment(segs.first, 'my fix')), isFalse);
      expect((await repo.byId('n'))!.transcript, 'new text');
    });

    group('transcribing again', () {
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'my corrected words', words: spreadWords('my corrected words', 0, 1000))];
      Future<void> addNote() => repo.insert(
            Note.fromRow({...recorded('n', audio.path, status: NoteStatus.ready).copyWith(segments: segs, transcript: 'my corrected words', language: 'en').toRow()}),
          );
      Future<void> settled(ProviderContainer c) =>
          until(() async => (await repo.byId('n'))!.status == NoteStatus.ready && c.read(pipelineProvider).currentId == null);

      test('keeps the old text until the new one is there', () async {
        final stt = _GateStt();
        final c = await containerWith(Engines(speech: stt, brain: const HeuristicBrain()));
        await addNote();
        await c.read(pipelineProvider.notifier).redo('n', 'ar');
        await stt.started.future;
        expect(stt.language, 'ar');
        expect((await repo.byId('n'))!.transcript, 'my corrected words');
        stt.gate.complete();
        await settled(c);
        expect((await repo.byId('n'))!.transcript, startsWith('I need to email Sara'));
        expect((await repo.byId('n'))!.error, isNull);
      });

      for (final (name, stt) in [
        ('fails', _ScriptedStt(() => throw StateError('no memory'))),
        ('hears nothing', _ScriptedStt(() => const SttResult(language: 'ar', segments: []))),
      ]) {
        test('keeps the old text when it $name', () async {
          final c = await containerWith(Engines(speech: stt, brain: const HeuristicBrain()));
          await addNote();
          await c.read(pipelineProvider.notifier).redo('n', 'ar');
          await settled(c);
          final n = (await repo.byId('n'))!;
          expect(n.transcript, 'my corrected words');
          expect(n.segments, hasLength(1));
          expect(n.error, NoteErrors.redoFailed);
        });
      }
    });

    test('a first transcription that fails marks the note, and the next one still runs', () async {
      var calls = 0;
      final stt = _ScriptedStt(() {
        if (++calls == 1) throw StateError('broken file');
        return SttResult(language: 'en', segments: [TranscriptSegment(startMs: 0, endMs: 1000, text: 'second note', words: spreadWords('second note', 0, 1000))]);
      });
      final c = await containerWith(Engines(speech: stt, brain: const HeuristicBrain()));
      await repo.insert(recorded('bad', audio.path));
      await repo.insert(recorded('good', audio.path));
      c.read(pipelineProvider.notifier)
        ..enqueue('bad')
        ..enqueue('good');
      await until(() async => (await repo.byId('good'))!.status == NoteStatus.ready);
      expect((await repo.byId('bad'))!.status, NoteStatus.failed);
      expect((await repo.byId('bad'))!.error, NoteErrors.transcribe);
    });

    test('re-summarising waits for the note being transcribed', () async {
      final stt = _GateStt();
      final c = await containerWith(Engines(speech: stt, brain: const HeuristicBrain()));
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'call mom', words: spreadWords('call mom', 0, 1000))];
      await repo.insert(recorded('busy', audio.path));
      await repo.insert(Note.fromRow({...recorded('done', audio.path, status: NoteStatus.ready).copyWith(segments: segs, transcript: 'call mom').toRow()}));
      c.read(pipelineProvider.notifier).enqueue('busy');
      await stt.started.future;
      await c.read(pipelineProvider.notifier).rethink('done');
      expect(c.read(pipelineProvider).queued, ['done']);
      expect((await repo.byId('done'))!.status, NoteStatus.queued);
      stt.gate.complete();
      await until(() async => (await repo.byId('done'))!.status == NoteStatus.ready && c.read(pipelineProvider).currentId == null);
    });

    test('safe mode summarises with the rules after the model crashed the app', () async {
      final brain = _GateBrain(); // never answers: must not be called
      final c = await containerWith(Engines(brain: brain));
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'I need to call mom', words: spreadWords('I need to call mom', 0, 1000))];
      await repo.insert(Note.fromRow({
        ...recorded('n', audio.path, attempts: 2).copyWith(segments: segs, transcript: 'I need to call mom').toRow(),
        'error': NoteErrors.modelCrash,
      }));
      c.read(pipelineProvider.notifier).enqueue('n');
      await until(() async => (await repo.byId('n'))!.status == NoteStatus.ready && c.read(pipelineProvider).currentId == null);
      final n = (await repo.byId('n'))!;
      expect(brain.started.isCompleted, isFalse);
      expect(n.brainEngine, 'heuristic');
      expect(n.error, NoteErrors.modelCrash);
      expect(n.attempts, 0);
    });
  });

  group('providers', () {
    test('the list leaves out word timings; the note screen gets them and follows edits', () async {
      final c = await containerWith(const Engines(brain: HeuristicBrain()));
      final segs = [TranscriptSegment(startMs: 0, endMs: 1000, text: 'hello there', words: spreadWords('hello there', 0, 1000))];
      await repo.insert(Note.fromRow({...recorded('n', audio.path, status: NoteStatus.ready).copyWith(segments: segs, transcript: 'hello there').toRow()}));
      final list = await c.read(notesProvider.future);
      expect(list.single.segments, isEmpty);
      expect(list.single.transcript, 'hello there');

      final sub = c.listen(noteProvider('n'), (_, _) {});
      await until(() => c.read(noteProvider('n'))?.segments.isNotEmpty ?? false);
      await repo.setTitle('n', 'New title');
      await until(() => c.read(noteProvider('n'))!.title == 'New title');
      await repo.delete((await repo.byId('n'))!);
      await until(() => c.read(noteProvider('n')) == null);
      sub.close();
    });
  });

  group('notes list', () {
    test('a change reloads that note only, and new ones land in order', () async {
      final c = await containerWith(const Engines(brain: HeuristicBrain()));
      Note at(String id, int day) => Note(id: id, createdAt: DateTime(2026, 12, day), audioPath: audio.path, status: NoteStatus.ready);
      await repo.insert(at('old', 1));
      await repo.insert(at('new', 20));
      final before = await c.read(notesProvider.future);
      expect(before.map((n) => n.id), ['new', 'old']);
      List<Note> now() => c.read(notesProvider).value!;

      await repo.setTitle('old', 'Renamed');
      await until(() => now().last.title == 'Renamed');
      expect(identical(now().first, before.first), isTrue, reason: 'the other note keeps its object');

      await repo.insert(at('middle', 10));
      await until(() => now().length == 3);
      expect(now().map((n) => n.id), ['new', 'middle', 'old']);

      await repo.delete(at('middle', 10));
      await until(() => now().length == 2);
      expect(now().map((n) => n.id), ['new', 'old']);
    });

    test('one damaged note does not hide the others', () async {
      final row = recorded('damaged', audio.path, status: NoteStatus.ready).toRow();
      final n = Note.fromRow({...row, 'segments_json': '[{"s":', 'tasks_json': '{}', 'peaks_json': '["x"]', 'embedding': Uint8List(3)});
      expect(n.id, 'damaged');
      expect(n.segments, isEmpty);
      expect(n.tasks, isEmpty);
      expect(n.peaks, isEmpty);
      expect(n.embedding, isNull);
    });

    test('deleting everything removes the audio too', () async {
      final a = File(p.join(tmp.path, 'one.wav'))..writeAsBytesSync([1]);
      final b = File(p.join(tmp.path, 'two.wav'))..writeAsBytesSync([1]);
      await repo.insert(recorded('one', a.path));
      await repo.insert(recorded('two', b.path));
      await repo.insert(recorded('no-file', p.join(tmp.path, 'missing.wav')));
      await repo.deleteAll();
      expect(await repo.all(), isEmpty);
      expect(a.existsSync() || b.existsSync(), isFalse);
    });
  });

  group('migrations', () {
    test('a version 2 database gains the new columns and keeps its notes', () async {
      final path = p.join(tmp.path, 'old.db');
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, v) async {
            for (final m in NoteRepository.migrations.take(2)) {
              await db.execute(m);
            }
          },
        ),
      );
      final row = recorded('kept', audio.path, status: NoteStatus.ready).toRow()
        ..remove('title_by_user')
        ..remove('attempts');
      await old.insert('notes', row);
      await old.close();

      final upgraded = await NoteRepository.open(factory: databaseFactoryFfi, path: path);
      final n = (await upgraded.byId('kept'))!;
      expect(n.titleByUser, isFalse);
      expect(n.attempts, 0);
      expect(await upgraded.setTitle('kept', 'Renamed'), isTrue);
      expect((await upgraded.byId('kept'))!.titleByUser, isTrue);
      await upgraded.close();
    });
  });
}
