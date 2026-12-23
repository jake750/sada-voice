import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:sada/core/format.dart';
import 'package:sada/core/wav.dart';
import 'package:sada/data/note_repository.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/ai/transcript_timing.dart';
import 'package:sada/features/export/export.dart';
import 'package:sada/features/models/model_catalog.dart';
import 'package:sada/features/models/model_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sada/app/providers.dart';
import 'package:sada/features/models/model_manager.dart';
import 'package:sada/features/pipeline/pipeline.dart';
import 'package:sada/features/ai/embedder.dart';
import 'package:sada/features/ai/note_brain.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note sample({String id = 'n1', NoteStatus status = NoteStatus.ready, DateTime? at, String? audioPath}) => Note(
      id: id,
      createdAt: at ?? DateTime(2026, 12, 17, 9, 30),
      audioPath: audioPath ?? '/nowhere/$id.wav',
      title: 'Budget call',
      durationMs: 83000,
      language: 'en',
      transcript: 'email sara the budget',
      segments: [TranscriptSegment(startMs: 0, endMs: 2000, text: 'email sara the budget', words: spreadWords('email sara the budget', 0, 2000))],
      summary: 'We agreed on the budget.',
      tasks: const [NoteTask(text: 'Email Sara', due: 'Friday'), NoteTask(text: 'Book room', done: true)],
      tags: const ['work', 'budget'],
      status: status,
      brainEngine: 'heuristic',
      embedding: Float32List.fromList([.1, .2, .3]),
      peaks: const [.1, .5, 1],
    );

void main() {
  test('Arabic dates use Western digits and tags stay whole in RTL', () {
    expect(westernDigits('٢:٢٣ م'), '2:23 م');
    expect(westernDigits('0:28'), '0:28');
    expect(hashTag('budget'), '\u2068#budget\u2069');
  });

  test('days and times read the way the phone is set', () async {
    await initializeDateFormatting();
    final now = DateTime(2026, 12, 23, 9);
    String day(DateTime d) => dayLabel(d, locale: 'en', today: 'Today', yesterday: 'Yesterday', now: now);
    expect(day(DateTime(2026, 12, 23, 0, 5)), 'Today');
    expect(day(DateTime(2026, 12, 22, 23, 59)), 'Yesterday');
    expect(day(DateTime(2026, 12, 18)), 'Friday');
    expect(day(DateTime(2026, 12, 16)), 'December 16');
    expect(day(DateTime(2025, 12, 23)), 'December 23, 2025');
    // A clock that was set back leaves notes from the future.
    expect(day(DateTime(2026, 12, 25)), 'December 25');
    final t = DateTime(2026, 12, 23, 15, 5);
    expect(timeOfDay(t, 'en', use24h: true), '15:05');
    expect(timeOfDay(t, 'ar', use24h: true), '15:05');
    expect(timeOfDay(t, 'en'), contains('3:05'));
  });

  sqfliteFfiInit();
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('sada_test'));
  tearDown(() async => tmp.delete(recursive: true));

  group('note model', () {
    test('row round trip keeps every field', () {
      final n = sample();
      final back = Note.fromRow(n.toRow());
      expect(back.title, n.title);
      expect(back.segments.single.words, hasLength(4));
      expect(back.tasks.first.due, 'Friday');
      expect(back.tasks.last.done, isTrue);
      expect(back.tags, ['work', 'budget']);
      expect(back.embedding, isNotNull);
      expect(back.embedding![2], closeTo(.3, 1e-6));
      expect(back.peaks, [.1, .5, 1]);
      expect(back.openTasks, 1);
    });

    test('RTL detection follows the transcript', () {
      expect(sample().isRtl, isFalse);
      expect(Note(id: 'a', createdAt: DateTime(2026), audioPath: 'x', transcript: 'مرحبا').isRtl, isTrue);
    });
  });

  group('repository', () {
    test('stores, orders newest first, updates and deletes', () async {
      final repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'a.db'));
      await repo.insert(sample(id: 'old', at: DateTime(2026, 1, 1)));
      await repo.insert(sample(id: 'new', at: DateTime(2026, 6, 1)));
      expect((await repo.all()).map((n) => n.id), ['new', 'old']);
      // The list leaves out the word timings; the note screen loads them.
      expect((await repo.list()).first.segments, isEmpty);
      expect((await repo.list()).first.transcript, isNotEmpty);

      // Inserting an id that exists changes nothing.
      await repo.insert(sample(id: 'old').copyWith(title: 'Other'));
      expect((await repo.byId('old'))!.title, 'Budget call');
      expect(await repo.setTitle('old', 'Renamed'), isTrue);
      expect((await repo.byId('old'))!.title, 'Renamed');
      expect(await repo.setTitle('missing', 'x'), isFalse);

      final changed = (await repo.byId('old'))!;
      await repo.delete(changed);
      expect(await repo.byId('old'), isNull);
      await repo.close();
    });

    test('notes moved to another phone find their recordings again', () async {
      final repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'moved.db'));
      addTearDown(repo.close);
      final here = Directory(p.join(tmp.path, 'audio'))..createSync();
      File(p.join(here.path, 'moved.wav')).writeAsBytesSync([1]);
      final elsewhere = File(p.join(tmp.path, 'elsewhere.wav'))..writeAsBytesSync([1]);
      File(p.join(here.path, 'elsewhere.wav')).writeAsBytesSync([2]);
      await repo.insert(sample(id: 'moved', audioPath: '/data/user/0/old/files/audio/moved.wav'));
      await repo.insert(sample(id: 'gone', audioPath: '/data/user/0/old/files/audio/gone.wav'));
      await repo.insert(sample(id: 'elsewhere', audioPath: elsewhere.path));
      await repo.relocateAudio(here.path);
      expect((await repo.byId('moved'))!.audioPath, p.join(here.path, 'moved.wav'));
      // Nothing to point at, or still where it was: left alone.
      expect((await repo.byId('gone'))!.audioPath, '/data/user/0/old/files/audio/gone.wav');
      expect((await repo.byId('elsewhere'))!.audioPath, elsewhere.path);
    });

    test('Android never puts notes in a cloud backup', () {
      const res = 'android/app/src/main/res';
      final rules = File('$res/xml/data_extraction_rules.xml').readAsStringSync();
      final cloud = RegExp('<cloud-backup>(.*)</cloud-backup>', dotAll: true).firstMatch(rules)!.group(1)!;
      expect(cloud, isNot(contains('<include')));
      for (final d in ['root', 'file', 'database', 'sharedpref', 'external']) {
        expect(cloud, contains('<exclude domain="$d" path="." />'));
      }
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
      // Android 11 and older don't read those rules.
      expect(File('$res/values/bools.xml').readAsStringSync(), contains('"allow_transfer">false<'));
    });

    test('recovers notes interrupted mid-pipeline', () async {
      final repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'b.db'));
      final audio = File(p.join(tmp.path, 'x.wav'))..writeAsBytesSync([0, 1, 2]);
      await repo.insert(sample(id: 'busy', status: NoteStatus.transcribing, audioPath: audio.path));
      await repo.insert(sample(id: 'lost', status: NoteStatus.thinking));
      await repo.insert(sample(id: 'done'));
      final recovered = await repo.recoverInterrupted();
      // Only notes that can go on are returned to be queued.
      expect(recovered.map((n) => n.id).toSet(), {'busy'});
      expect((await repo.byId('busy'))!.status, NoteStatus.queued);
      expect((await repo.byId('lost'))!.status, NoteStatus.failed);
      expect((await repo.byId('lost'))!.error, NoteErrors.audioMissing);
      expect((await repo.byId('done'))!.status, NoteStatus.ready);
      await repo.close();
    });
  });

  group('model store', () {
    test('catalog is well formed', () {
      for (final m in modelCatalog) {
        expect(m.files, isNotEmpty);
        for (final f in m.files) {
          expect(f.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
          expect(f.url, startsWith('https://'));
          expect(f.bytes, greaterThan(0));
        }
      }
      expect(modelsOf(ModelKind.speech).where((m) => m.recommended), hasLength(1));
    });

    test('downloads, resumes from a partial file and verifies SHA-256', () async {
      final payload = Uint8List.fromList(List.generate(300000, (i) => i % 251));
      final hash = sha256.convert(payload).toString();
      var rangeSeen = '';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null) {
          rangeSeen = range;
          final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          req.response.statusCode = 206;
          req.response.add(payload.sublist(from));
        } else {
          req.response.add(payload);
        }
        await req.response.close();
      });

      final file = ModelFile(name: 'm.bin', url: 'http://127.0.0.1:${server.port}/m.bin', bytes: payload.length, sha256: hash);
      final spec = ModelSpec(id: 't', kind: ModelKind.search, name: 'T', ramGb: 1, files: [file]);
      final store = ModelStore(Directory(p.join(tmp.path, 'models')));
      await store.dir.create();
      // A previous, interrupted download left the first 100 kB.
      File('${store.pathOf(file)}.part').writeAsBytesSync(payload.sublist(0, 100000));
      expect(await store.bytesOnDisk(spec), 100000);

      final seen = <DownloadProgress>[];
      await store.download(spec, onProgress: seen.add);
      await server.close(force: true);

      expect(rangeSeen, 'bytes=100000-');
      expect(await store.isInstalled(spec), isTrue);
      expect(File(store.pathOf(file)).readAsBytesSync(), payload);
      expect(seen.any((s) => s.verifying), isTrue);
      expect(seen.last.fraction, 1);

      await store.remove(spec);
      expect(await store.isInstalled(spec), isFalse);
    });

    test('a connection that goes silent times out and keeps what arrived', () async {
      final hang = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.contentLength = 200000;
        req.response.add(List.filled(65536, 7));
        await req.response.flush();
        await hang.future; // then nothing
      });
      final file = ModelFile(name: 'slow.bin', url: 'http://127.0.0.1:${server.port}/slow', bytes: 200000, sha256: 'a' * 64);
      final spec = ModelSpec(id: 's', kind: ModelKind.search, name: 'S', ramGb: 1, files: [file]);
      final store = ModelStore(Directory(p.join(tmp.path, 'models3')), stallTimeout: const Duration(milliseconds: 300));
      await expectLater(store.download(spec, onProgress: (_) {}), throwsA(isA<TimeoutException>()));
      expect(File('${store.pathOf(file)}.part').lengthSync(), 65536);
      hang.complete();
      await server.close(force: true);
    });

    test('a corrupt download is rejected and removed', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.add(utf8.encode('tampered'));
        await req.response.close();
      });
      final file = ModelFile(name: 'bad.bin', url: 'http://127.0.0.1:${server.port}/bad', bytes: 8, sha256: 'f' * 64);
      final spec = ModelSpec(id: 'b', kind: ModelKind.search, name: 'B', ramGb: 1, files: [file]);
      final store = ModelStore(Directory(p.join(tmp.path, 'models2')));
      await expectLater(store.download(spec, onProgress: (_) {}), throwsA(isA<ChecksumMismatch>()));
      await server.close(force: true);
      expect(File('${store.pathOf(file)}.part').existsSync(), isFalse);
      expect(await store.isInstalled(spec), isFalse);
    });
  });

  group('recorder maths', () {
    test('dBFS maps to a 0..1 level', () {
      expect(levelFromDb(-160), 0);
      expect(levelFromDb(0), 1);
      expect(levelFromDb(-20), inExclusiveRange(0, 1));
      expect(levelFromDb(double.negativeInfinity), 0);
    });

    test('downsample keeps peaks', () {
      final levels = List.generate(480, (i) => i == 250 ? 1.0 : .1);
      final d = downsample(levels, 48);
      expect(d, hasLength(48));
      expect(d.reduce((a, b) => a > b ? a : b), 1.0);
      expect(downsample([.2, .3], 48), [.2, .3]);
    });
  });

  group('export', () {
    test('plain text has title, summary, tasks and transcript', () {
      final t = NoteExport.plainText(sample(), untitled: 'Untitled', tasksLabel: 'Tasks');
      expect(t, startsWith('Budget call'));
      expect(t, contains('• Email Sara (Friday)'));
      expect(t, contains('✓ Book room'));
      expect(t.trim(), endsWith('email sara the budget'));
    });

    test('markdown uses checkboxes and timestamps', () {
      final md = NoteExport.markdown(sample(), untitled: 'U', tasksLabel: 'Tasks', transcriptLabel: 'Transcript', summaryLabel: 'Summary');
      expect(md, startsWith('# Budget call'));
      expect(md, contains('- [ ] Email Sara _(Friday)_'));
      expect(md, contains('- [x] Book room'));
      expect(md, contains('**[0:00]** email sara the budget'));
      expect(md, contains('#work #budget'));
    });

    test('a tag of two words stays one tag in markdown', () {
      final n = sample().copyWith(tags: ['home office']);
      final md = NoteExport.markdown(n, untitled: 'U', tasksLabel: 'Tasks', transcriptLabel: 'Transcript', summaryLabel: 'Summary');
      expect(md, contains('#home-office'));
    });

    test('shared audio is a copy named after the title, earlier copies removed', () async {
      final src = File(p.join(tmp.path, '1e50f2f4-5aef.wav'))..writeAsBytesSync([1, 2, 3]);
      final dir = Directory(p.join(tmp.path, 'shared_audio'));
      final old = await NoteExport.namedCopy(src, dir, 'old.wav');
      final copy = await NoteExport.namedCopy(src, dir, '${NoteExport.safeFileName('Budget call: Q3/Q4')}.wav');
      expect(p.basename(copy.path), 'Budget call  Q3 Q4.wav');
      expect(copy.readAsBytesSync(), [1, 2, 3]);
      expect(old.existsSync(), isFalse);
      expect(src.existsSync(), isTrue);
      expect(NoteExport.safeFileName('  '), 'sada-note');
      // Cut between characters, never inside an emoji.
      expect(NoteExport.safeFileName('${'a' * 59}🎉🎉'), '${'a' * 59}🎉');
      expect(NoteExport.safeFileName('تسليم الموقع الجديد'), 'تسليم الموقع الجديد');
    });
  });

  group('app startup', () {
    test('providers wire up like main() with no models installed', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'start.db'));
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
          repositoryProvider.overrideWithValue(repo),
          appDirProvider.overrideWithValue(tmp),
        ],
      );
      addTearDown(container.dispose);
      await container.read(pipelineProvider.notifier).recover();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final models = container.read(modelManagerProvider);
      expect(models.values.every((m) => m.phase == ModelPhase.absent), isTrue);
      expect(container.read(enginesProvider).speech, isNull);
      expect(container.read(enginesProvider).brain.id, 'heuristic');
      await repo.close();
    });

    test('notes recorded before the search model get indexed once it is there', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'backfill.db'));
      final old = sample(id: 'old');
      await repo.insert(Note.fromRow({...old.toRow(), 'embedding': null}));
      expect((await repo.byId('old'))!.embedding, isNull);
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
          repositoryProvider.overrideWithValue(repo),
          appDirProvider.overrideWithValue(tmp),
          enginesProvider.overrideWithValue(Engines(brain: const HeuristicBrain(), embedder: _FakeEmbedder())),
        ],
      );
      addTearDown(container.dispose);
      await container.read(pipelineProvider.notifier).recover();
      for (var i = 0; i < 50 && (await repo.byId('old'))!.embedding == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect((await repo.byId('old'))!.embedding, isNotNull);
      await repo.close();
    });
  });
}

class _FakeEmbedder implements Embedder {
  @override
  Future<Float32List> embedDocument(String text, {String? title}) async => Float32List.fromList([1, 0, 0]);
  @override
  Future<Float32List> embedQuery(String text) async => Float32List.fromList([1, 0, 0]);
}
