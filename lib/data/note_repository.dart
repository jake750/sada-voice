import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../domain/note.dart';

/// SQLite storage for notes. Plain SQL with numbered migrations, no codegen.
class NoteRepository {
  NoteRepository(this._db);

  final Database _db;
  final _changes = StreamController<void>.broadcast();

  /// Fires after every write, so lists can reload.
  Stream<void> get changes => _changes.stream;

  static const _migrations = <String>[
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
  ];

  static Future<NoteRepository> open({DatabaseFactory? factory, String? path}) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), 'sada.db');
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _migrations.length,
        onCreate: (db, v) async {
          for (final m in _migrations) {
            await db.execute(m);
          }
        },
        onUpgrade: (db, from, to) async {
          for (var i = from; i < to; i++) {
            await db.execute(_migrations[i]);
          }
        },
      ),
    );
    return NoteRepository(db);
  }

  Future<List<Note>> all() async {
    final rows = await _db.query('notes', orderBy: 'created_at DESC');
    return rows.map(Note.fromRow).toList();
  }

  Future<Note?> byId(String id) async {
    final rows = await _db.query('notes', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Note.fromRow(rows.first);
  }

  Future<void> upsert(Note note) async {
    await _db.insert('notes', note.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    _changes.add(null);
  }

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

  /// Notes left mid-pipeline when the app was killed go back to the queue.
  Future<List<Note>> recoverInterrupted() async {
    final rows = await _db.query('notes', where: "status IN ('queued','transcribing','thinking','indexing','recording')");
    final notes = rows.map(Note.fromRow).toList();
    for (final n in notes) {
      final exists = await File(n.audioPath).exists();
      await upsert(n.copyWith(status: exists ? NoteStatus.queued : NoteStatus.failed, error: exists ? null : 'audio-missing'));
    }
    return notes;
  }

  Future<void> close() => _db.close();
}
