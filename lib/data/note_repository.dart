import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/wav.dart';
import '../domain/note.dart';

/// SQLite storage for notes. Plain SQL with numbered migrations, no codegen.
///
/// Every change after a note is created writes only the columns it is about,
/// inside a transaction that reads the row first. Whole-row writes from an
/// older copy used to undo each other: a summary finishing after the user
/// ticked a task un-ticked it, and a step finishing after a delete brought
/// the note back without its audio.
class NoteRepository {
  NoteRepository(this._db);

  final Database _db;
  final _changes = StreamController<void>.broadcast();

  /// Fires after every write, so lists can reload.
  Stream<void> get changes => _changes.stream;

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

  static const _listColumns = [
    'id', 'created_at', 'updated_at', 'audio_path', 'title', 'duration_ms', 'language', 'transcript', 'summary', //
    'tasks_json', 'tags', 'status', 'error', 'brain_engine', 'embedding', 'peaks_json', 'title_by_user', 'attempts',
  ];

  /// Notes for the list and search, newest first, without the word timings
  /// (the heaviest column, only the note screen needs it).
  Future<List<Note>> list() async {
    final rows = await _db.query('notes', columns: _listColumns, orderBy: 'created_at DESC');
    return rows.map(Note.fromRow).toList();
  }

  Future<Note?> byId(String id) async {
    final rows = await _db.query('notes', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Note.fromRow(rows.first);
  }

  /// Adds a new note. An existing id is left alone.
  Future<void> insert(Note note) async {
    await _db.insert('notes', note.toRow(), conflictAlgorithm: ConflictAlgorithm.ignore);
    _changes.add(null);
  }

  /// Reads the note and writes the [columns] of `change(note)` in one
  /// transaction, so no other write lands in between. Returns false when
  /// the note is gone (deleted while a step was running) or [change]
  /// returns null, and then nothing is written.
  Future<bool> patch(String id, List<String> columns, Note? Function(Note current) change) async {
    final ok = await _db.transaction((tx) async {
      final rows = await tx.query('notes', where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return false;
      final next = change(Note.fromRow(rows.first));
      if (next == null) return false;
      final row = next.toRow();
      await tx.update(
        'notes',
        {for (final c in columns) c: row[c], 'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );
      return true;
    });
    if (ok) _changes.add(null);
    return ok;
  }

  Future<bool> setStatus(String id, NoteStatus status, {String? error}) =>
      patch(id, ['status', 'error'], (n) => n.copyWith(status: status, error: error, clearError: error == null));

  /// A heavy step starts. Counted, so a step that keeps getting the app
  /// killed is given up on instead of retried on every launch.
  Future<bool> beginStep(String id, NoteStatus status) =>
      patch(id, ['status', 'error', 'attempts'], (n) => n.copyWith(status: status, clearError: true, attempts: n.attempts + 1));

  /// The last step ended (well or not): the counter starts over.
  Future<bool> finish(String id, NoteStatus status, {String? error}) => patch(
        id,
        ['status', 'error', 'attempts'],
        (n) => n.copyWith(status: status, error: error, clearError: error == null, attempts: 0),
      );

  /// The user asked to try a failed note again.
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

  /// Clears the transcript so the note is transcribed again, optionally in
  /// a language the user picked.
  Future<bool> resetTranscript(String id, {String? language}) => patch(
        id,
        ['segments_json', 'transcript', 'language', 'embedding', 'status', 'error', 'attempts'],
        (n) => Note.fromRow({
          ...n.toRow(),
          'segments_json': '[]',
          'transcript': '',
          'language': language,
          'embedding': null,
          'status': NoteStatus.queued.name,
          'error': null,
          'attempts': 0,
        }),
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
  Future<bool> setTitle(String id, String title) =>
      patch(id, ['title', 'title_by_user', 'embedding'], (n) => n.copyWith(title: title, titleByUser: true, clearEmbedding: true));

  /// Ticks or unticks one task, found by position and checked by text.
  Future<bool> setTaskDone(String id, int index, String text, bool done) => patch(id, ['tasks_json'], (n) {
        if (index >= n.tasks.length || n.tasks[index].text != text) return null;
        final tasks = [...n.tasks];
        tasks[index] = tasks[index].copyWith(done: done);
        return n.copyWith(tasks: tasks);
      });

  /// The user edited the transcript. Its search vector is out of date.
  Future<bool> setSegments(String id, List<TranscriptSegment> segments, String transcript) => patch(
        id,
        ['segments_json', 'transcript', 'embedding'],
        (n) => n.copyWith(segments: segments, transcript: transcript, clearEmbedding: true),
      );

  Future<void> delete(Note note) async {
    await _db.delete('notes', where: 'id = ?', whereArgs: [note.id]);
    final f = File(note.audioPath);
    if (await f.exists()) await f.delete();
    _changes.add(null);
  }

  Future<void> deleteAll() async {
    final notes = await all();
    await _db.delete('notes');
    for (final n in notes) {
      final f = File(n.audioPath);
      if (await f.exists()) await f.delete();
    }
    _changes.add(null);
  }

  /// Notes the app was killed in the middle of, put back in line. Returns
  /// the ones to queue.
  ///
  /// - A recording cut off by a kill gets its WAV header written (the
  ///   recorder only writes it on stop) and its length from the file.
  /// - A note whose processing was started [maxAttempts] times without
  ///   finishing is not run the same way again: a note too long for the
  ///   phone's memory would otherwise crash the app on every start. If the
  ///   transcript is there, the summary is made once more with the built-in
  ///   rules; otherwise, or if that crashed too, it fails with 'too-long'.
  Future<List<Note>> recoverInterrupted({int maxAttempts = 2}) async {
    final rows = await _db.query('notes', where: "status IN ('queued','transcribing','thinking','indexing','recording')");
    final queue = <Note>[];
    for (final n in rows.map(Note.fromRow)) {
      final audio = File(n.audioPath);
      if (!await audio.exists()) {
        await finish(n.id, NoteStatus.failed, error: NoteErrors.audioMissing);
        continue;
      }
      if (n.status == NoteStatus.recording) {
        final length = await repairWav(audio);
        if (length == null) {
          await finish(n.id, NoteStatus.failed, error: NoteErrors.audioMissing);
          continue;
        }
        await patch(
          n.id,
          ['status', 'duration_ms', 'error'],
          (c) => c.copyWith(status: NoteStatus.queued, durationMs: length.inMilliseconds, clearError: true),
        );
        queue.add(n);
        continue;
      }
      if (n.attempts >= maxAttempts) {
        if (n.segments.isEmpty || n.attempts > maxAttempts) {
          // Transcribing it keeps getting the app killed, or summarising
          // did even with the built-in rules.
          await finish(n.id, NoteStatus.failed, error: NoteErrors.tooLong);
          continue;
        }
        // The summary model keeps getting the app killed: one more go with
        // the built-in rules (the pipeline reads this error).
        await setStatus(n.id, NoteStatus.queued, error: NoteErrors.modelCrash);
        queue.add(n);
        continue;
      }
      await setStatus(n.id, NoteStatus.queued);
      queue.add(n);
    }
    return queue;
  }

  Future<void> close() => _db.close();
}
