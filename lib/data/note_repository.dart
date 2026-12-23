import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/wav.dart';
import '../domain/note.dart';
import '../features/ai/transcript_timing.dart' show joinSegments;

/// SQLite storage for notes. Plain SQL with numbered migrations, no codegen.
///
/// Every change after a note is created writes only the columns it is about,
/// inside a transaction that reads the row first when the new value depends
/// on the old one. Whole-row writes from an older copy used to undo each
/// other: a summary finishing after the user ticked a task un-ticked it, and
/// a step finishing after a delete brought the note back without its audio.
class NoteRepository {
  NoteRepository(this._db);

  final Database _db;
  final _changes = StreamController<String?>.broadcast();

  /// Fires after every write with the id of the note it changed (null when
  /// it was all of them), so a reader reloads only what changed.
  Stream<String?> get changes => _changes.stream;

  /// One statement per schema version; the database version is the count.
  static const migrations = <String>[
    // v1
    '''
    CREATE TABLE notes (
      id TEXT PRIMARY KEY,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      audio_path TEXT NOT NULL,
      title TEXT NOT NULL DEFAULT '',
      duration_ms INTEGER NOT NULL DEFAULT 0,
      language TEXT,
      transcript TEXT NOT NULL DEFAULT '',
      segments_json TEXT NOT NULL DEFAULT '[]',
      summary TEXT NOT NULL DEFAULT '',
      tasks_json TEXT NOT NULL DEFAULT '[]',
      tags TEXT NOT NULL DEFAULT '',
      status TEXT NOT NULL,
      error TEXT,
      brain_engine TEXT,
      embedding BLOB,
      peaks_json TEXT NOT NULL DEFAULT '[]'
    )
    ''',
    'CREATE INDEX notes_created ON notes(created_at DESC)',
    // v3: a title the user typed survives re-summarising.
    'ALTER TABLE notes ADD COLUMN title_by_user INTEGER NOT NULL DEFAULT 0',
    // v4: steps started without finishing, to stop a crash loop.
    'ALTER TABLE notes ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0',
  ];

  static Future<NoteRepository> open({DatabaseFactory? factory, String? path}) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), 'sada.db');
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: migrations.length,
        onCreate: (db, v) async {
          for (final m in migrations) {
            await db.execute(m);
          }
        },
        onUpgrade: (db, from, to) async {
          for (var i = from; i < to; i++) {
            await db.execute(migrations[i]);
          }
        },
      ),
    );
    return NoteRepository(db);
  }

  /// Every note with every column, newest first.
  Future<List<Note>> all() async {
    final rows = await _db.query('notes', orderBy: 'created_at DESC');
    return rows.map(Note.fromRow).toList();
  }

  /// Everything but the word timings: the heaviest column, which only the
  /// note screen needs.
  static const _listColumns = [
    'id', 'created_at', 'updated_at', 'audio_path', 'title', 'duration_ms', 'language', 'transcript', 'summary', //
    'tasks_json', 'tags', 'status', 'error', 'brain_engine', 'embedding', 'peaks_json', 'title_by_user', 'attempts',
  ];

  /// Notes for the list and search, newest first, without the word timings.
  Future<List<Note>> list() async {
    final rows = await _db.query('notes', columns: _listColumns, orderBy: 'created_at DESC');
    return rows.map(Note.fromRow).toList();
  }

  /// One note as [list] gives it.
  Future<Note?> listed(String id) => _one(_db, id, columns: _listColumns);

  Future<Note?> byId(String id) => _one(_db, id);

  static Future<Note?> _one(DatabaseExecutor db, String id, {List<String>? columns}) async {
    final rows = await db.query('notes', columns: columns, where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Note.fromRow(rows.first);
  }

  /// Notes recorded while there was no speech model, newest first.
  Future<List<String>> waitingForSpeechModel() => _ids("status = 'needsSpeechModel'");

  /// Finished notes the search model has not read yet, newest first. A note
  /// whose summary model crashed the app is left out: no second model there.
  Future<List<String>> withoutEmbedding() =>
      _ids("status = 'ready' AND embedding IS NULL AND TRIM(transcript) != '' AND (error IS NULL OR error != '${NoteErrors.modelCrash}')");

  Future<List<String>> _ids(String where) async {
    final rows = await _db.query('notes', columns: ['id'], where: where, orderBy: 'created_at DESC');
    return [for (final r in rows) r['id']! as String];
  }

  /// Adds a new note. An existing id is left alone.
  Future<void> insert(Note note) async {
    await _db.insert('notes', note.toRow(), conflictAlgorithm: ConflictAlgorithm.ignore);
    _changes.add(note.id);
  }

  /// Reads the note and writes the [columns] of `change(note)` in one
  /// transaction, so no other write lands in between. Returns false when
  /// the note is gone (deleted while a step was running) or [change]
  /// returns null, and then nothing is written.
  ///
  /// The word timings are read only when they are among [columns]: ticking a
  /// task on an hour-long note doesn't decode thousands of words.
  Future<bool> patch(String id, List<String> columns, Note? Function(Note current) change) async {
    final ok = await _db.transaction((tx) async {
      final now = await _one(tx, id, columns: columns.contains('segments_json') ? null : _listColumns);
      final next = now == null ? null : change(now);
      if (next == null) return false;
      final row = next.toRow();
      await tx.update(
        'notes',
        {for (final c in columns) c: row[c], 'updated_at': _nowMs()},
        where: 'id = ?',
        whereArgs: [id],
      );
      return true;
    });
    if (ok) _changes.add(id);
    return ok;
  }

  /// Writes [values] without reading the note first, for values that don't
  /// depend on what is there. False when the note is gone.
  Future<bool> _write(String id, Map<String, Object?> values) async {
    final n = await _db.update('notes', {...values, 'updated_at': _nowMs()}, where: 'id = ?', whereArgs: [id]);
    if (n > 0) _changes.add(id);
    return n > 0;
  }

  static int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  Future<bool> setStatus(String id, NoteStatus status, {String? error}) => _write(id, {'status': status.name, 'error': error});

  /// A heavy step starts. Counted, so a step that keeps getting the app
  /// killed is given up on instead of retried on every launch.
  Future<bool> beginStep(String id, NoteStatus status) async {
    final n = await _db.rawUpdate(
      'UPDATE notes SET status = ?, error = NULL, attempts = attempts + 1, updated_at = ? WHERE id = ?',
      [status.name, _nowMs(), id],
    );
    if (n > 0) _changes.add(id);
    return n > 0;
  }

  /// The last step ended (well or not): the counter starts over.
  Future<bool> finish(String id, NoteStatus status, {String? error}) => _write(id, {'status': status.name, 'error': error, 'attempts': 0});

  /// The note goes back in line: the user asked to try it again.
  Future<bool> retry(String id) => finish(id, NoteStatus.queued);

  Future<bool> finishRecording(String id, {required int durationMs, required List<double> peaks}) => patch(
        id,
        ['duration_ms', 'peaks_json', 'status'],
        (n) => n.copyWith(durationMs: durationMs, peaks: peaks, status: NoteStatus.queued),
      );

  /// Stores a transcription. Its search vector is now out of date.
  Future<bool> saveTranscript(String id, {required List<TranscriptSegment> segments, required String transcript, String? language}) => patch(
        id,
        ['segments_json', 'transcript', 'language', 'embedding', 'attempts'],
        (n) => n.copyWith(segments: segments, transcript: transcript, language: language, clearEmbedding: true, attempts: 0),
      );

  /// Stores the summary step. A title the user typed stays, and tasks the
  /// user ticked meanwhile stay ticked (matched by text).
  Future<bool> saveSummary(
    String id, {
    required String title,
    required String summary,
    required List<NoteTask> tasks,
    required List<String> tags,
    required String engine,
    required NoteStatus status,
  }) =>
      patch(id, ['title', 'summary', 'tasks_json', 'tags', 'brain_engine', 'status', 'embedding', 'attempts'], (n) {
        final done = {for (final t in n.tasks.where((t) => t.done)) t.text};
        return n.copyWith(
          title: n.titleByUser || title.isEmpty ? n.title : title,
          summary: summary,
          tasks: [for (final t in tasks) done.contains(t.text) ? t.copyWith(done: true) : t],
          tags: tags,
          brainEngine: engine,
          status: status,
          clearEmbedding: true,
          attempts: 0,
        );
      });

  /// Stores a search vector, only if [stillMatches] says the note still has
  /// the text it was computed from (it may have been edited meanwhile).
  Future<bool> saveEmbedding(String id, Float32List vector, {required bool Function(Note current) stillMatches}) =>
      patch(id, ['embedding'], (n) => stillMatches(n) ? n.copyWith(embedding: vector) : null);

  /// The user renamed the note.
  Future<bool> setTitle(String id, String title) => _write(id, {'title': title, 'title_by_user': 1, 'embedding': null});

  /// Ticks or unticks one task, found by position and checked by text.
  Future<bool> setTaskDone(String id, int index, String text, bool done) => patch(id, ['tasks_json'], (n) {
        if (index >= n.tasks.length || n.tasks[index].text != text) return null;
        final tasks = [...n.tasks];
        tasks[index] = tasks[index].copyWith(done: done);
        return n.copyWith(tasks: tasks);
      });

  /// The user corrected one line, found by position and checked by the text
  /// it had ([was]): the note may have been transcribed again while the
  /// editor was open. The search vector is out of date.
  Future<bool> editLine(String id, int index, {required String was, required TranscriptSegment line}) =>
      patch(id, ['segments_json', 'transcript', 'embedding'], (n) {
        if (index >= n.segments.length || n.segments[index].text != was) return null;
        final segments = [...n.segments];
        segments[index] = line;
        return n.copyWith(segments: segments, transcript: joinSegments(segments), clearEmbedding: true);
      });

  /// Deletes a note and its audio. The audio goes first: on a full phone it
  /// frees the space the database needs, and if it can't be deleted the note
  /// stays where the user sees it, instead of leaving a recording behind.
  Future<void> delete(Note note) async {
    await _deleteAudio(note.audioPath);
    await _db.delete('notes', where: 'id = ?', whereArgs: [note.id]);
    _changes.add(note.id);
  }

  Future<void> deleteAll() async {
    final kept = <String>[];
    Object? problem;
    for (final r in await _db.query('notes', columns: ['id', 'audio_path'])) {
      try {
        await _deleteAudio(r['audio_path']! as String);
      } catch (e) {
        kept.add(r['id']! as String);
        problem = e;
      }
    }
    if (kept.isEmpty) {
      await _db.delete('notes');
    } else {
      await _db.delete('notes', where: 'id NOT IN (${List.filled(kept.length, '?').join(',')})', whereArgs: kept);
    }
    _changes.add(null);
    if (problem != null) throw problem;
  }

  static Future<void> _deleteAudio(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  /// Points the notes at [audioDir] where their recordings are now. The full
  /// path is stored, and on a phone the notes were moved to it can differ.
  Future<void> relocateAudio(String audioDir) async {
    final moved = await _db.query(
      'notes',
      columns: ['id', 'audio_path'],
      where: 'substr(audio_path, 1, ?) != ?',
      whereArgs: [audioDir.length, audioDir],
    );
    for (final r in moved) {
      final old = r['audio_path']! as String;
      final here = p.join(audioDir, p.basename(old));
      if (await File(old).exists() || !await File(here).exists()) continue;
      await _db.update('notes', {'audio_path': here}, where: 'id = ?', whereArgs: [r['id']]);
    }
  }

  /// Notes the app was killed in the middle of, put back in line. Returns
  /// the ones to queue.
  ///
  /// - A recording cut off by a kill gets its WAV header written (the
  ///   recorder only writes it on stop), and its length and preview from the
  ///   file.
  /// - A note whose processing was started [maxAttempts] times without
  ///   finishing is not run the same way again: a note too long for the
  ///   phone's memory would otherwise crash the app on every start. If the
  ///   transcript is there, the summary is made once more with the built-in
  ///   rules; otherwise, or if that crashed too, it fails with 'too-long'.
  Future<List<Note>> recoverInterrupted({int maxAttempts = 2}) async {
    final rows = await _db.query('notes', where: "status IN ('queued','transcribing','thinking','indexing','recording')");
    final queue = <Note>[];
    for (final n in rows.map(Note.fromRow)) {
      try {
        if (await _recover(n, maxAttempts)) queue.add(n);
      } on FileSystemException {
        // Its file can't be read or repaired now (a full phone). It is tried
        // again at the next start, and must not hold up the other notes.
      }
    }
    return queue;
  }

  /// True when [n] can go on.
  Future<bool> _recover(Note n, int maxAttempts) async {
    final audio = File(n.audioPath);
    if (!await audio.exists()) {
      await finish(n.id, NoteStatus.failed, error: NoteErrors.audioMissing);
      return false;
    }
    if (n.status == NoteStatus.recording) {
      final length = await repairWav(audio);
      if (length == null) {
        await finish(n.id, NoteStatus.failed, error: NoteErrors.audioMissing);
        return false;
      }
      return finishRecording(n.id, durationMs: length.inMilliseconds, peaks: await wavPeaks(audio));
    }
    if (n.attempts >= maxAttempts) {
      if (n.segments.isEmpty || n.attempts > maxAttempts) {
        // Transcribing it keeps getting the app killed, or summarising
        // did even with the built-in rules.
        await finish(n.id, NoteStatus.failed, error: NoteErrors.tooLong);
        return false;
      }
      // The summary model keeps getting the app killed: one more go with
      // the built-in rules (the pipeline reads this error).
      return setStatus(n.id, NoteStatus.queued, error: NoteErrors.modelCrash);
    }
    return setStatus(n.id, NoteStatus.queued);
  }

  Future<void> close() => _db.close();
}
