import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:path/path.dart' as p;
import 'package:sada/app/providers.dart';
import 'package:sada/core/device.dart';
import 'package:sada/features/ai/llama_engines.dart';
import 'package:sada/features/models/model_catalog.dart';
import 'package:sada/features/models/model_manager.dart';
import 'package:sada/features/models/model_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Writes nothing: notes what was asked, in order.
class _FakeStore extends ModelStore {
  _FakeStore(super.dir, this.whenAsked);
  final Object Function(CancelToken cancel) whenAsked;
  final log = <String>[];

  @override
  Future<void> download(ModelSpec spec, {required void Function(DownloadProgress) onProgress, CancelToken? cancel}) async {
    log.add('download');
    try {
      await (whenAsked(cancel!) as Future<Object?>);
    } finally {
      log.add('let go');
    }
  }

  @override
  Future<void> remove(ModelSpec spec, {Set<String> keep = const {}}) async => log.add('remove');
}

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('sada_models'));
  tearDown(() async => tmp.delete(recursive: true));

  final payload = Uint8List.fromList(List.generate(50000, (i) => i % 241));
  final hash = sha256.convert(payload).toString();

  /// Serves [routes] (path → bytes, or a status code) and counts requests.
  Future<(HttpServer, Map<String, int>)> serve(Map<String, Object> routes, {Duration delay = Duration.zero}) async {
    final hits = <String, int>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      hits[req.uri.path] = (hits[req.uri.path] ?? 0) + 1;
      await Future<void>.delayed(delay);
      final r = routes[req.uri.path];
      if (r is int) {
        req.response.statusCode = r;
      } else if (r is List<int>) {
        req.response.add(r);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    return (server, hits);
  }

  String url(HttpServer s, String path) => 'http://127.0.0.1:${s.port}$path';

  group('catalog', () {
    test('every Hugging Face file is pinned to a commit', () {
      for (final m in modelCatalog) {
        for (final f in m.files) {
          for (final u in [f.url, ...f.mirrors]) {
            expect(u, isNot(contains('/resolve/main/')));
            if (u.contains('huggingface.co')) expect(u, matches(RegExp(r'/resolve/[0-9a-f]{40}/')));
          }
        }
      }
      expect(sileroVad.mirrors, hasLength(2));
    });

    test('a model too big for the phone is flagged, with some slack', () {
      const gb = 1024 * 1024 * 1024;
      expect(tooBigForPhone(6, 4 * gb), isTrue);
      expect(tooBigForPhone(6, (5.6 * gb).round()), isFalse); // a "6 GB" phone
      expect(tooBigForPhone(3, null), isFalse);
    });
  });

  group('downloads', () {
    test('a source that is gone falls back to a mirror', () async {
      final (server, hits) = await serve({'/gone': 404, '/mirror': payload});
      final f = ModelFile(name: 'v.onnx', url: url(server, '/gone'), bytes: payload.length, sha256: hash, mirrors: [url(server, '/mirror')]);
      final spec = ModelSpec(id: 'v', kind: ModelKind.speech, name: 'V', ramGb: 1, files: [f]);
      final store = ModelStore(Directory(p.join(tmp.path, 'm')));
      await store.download(spec, onProgress: (_) {});
      await server.close(force: true);
      expect(await store.isInstalled(spec), isTrue);
      expect(hits, {'/gone': 1, '/mirror': 1});
    });

    test('a source serving other bytes falls back to a mirror', () async {
      final (server, _) = await serve({'/changed': List.filled(payload.length, 1), '/mirror': payload});
      final f = ModelFile(name: 'v.onnx', url: url(server, '/changed'), bytes: payload.length, sha256: hash, mirrors: [url(server, '/mirror')]);
      final spec = ModelSpec(id: 'v', kind: ModelKind.speech, name: 'V', ramGb: 1, files: [f]);
      final store = ModelStore(Directory(p.join(tmp.path, 'm')));
      await store.download(spec, onProgress: (_) {});
      await server.close(force: true);
      expect(File(store.pathOf(f)).readAsBytesSync(), payload);
    });

    test('a file two models share is downloaded once when both download together', () async {
      final big = Uint8List.fromList(List.filled(30000, 3));
      final (server, hits) = await serve({'/vad': payload, '/a': big, '/b': big}, delay: const Duration(milliseconds: 80));
      final vad = ModelFile(name: 'vad.onnx', url: url(server, '/vad'), bytes: payload.length, sha256: hash);
      final bigHash = sha256.convert(big).toString();
      final a = ModelSpec(id: 'a', kind: ModelKind.speech, name: 'A', ramGb: 1, files: [vad, ModelFile(name: 'a.bin', url: url(server, '/a'), bytes: big.length, sha256: bigHash)]);
      final b = ModelSpec(id: 'b', kind: ModelKind.speech, name: 'B', ramGb: 1, files: [vad, ModelFile(name: 'b.bin', url: url(server, '/b'), bytes: big.length, sha256: bigHash)]);
      final store = ModelStore(Directory(p.join(tmp.path, 'm')));
      await Future.wait([store.download(a, onProgress: (_) {}), store.download(b, onProgress: (_) {})]);
      await server.close(force: true);
      expect(hits['/vad'], 1);
      expect(await store.isInstalled(a), isTrue);
      expect(await store.isInstalled(b), isTrue);
    });

    test('no download starts without room for it', () async {
      final (server, hits) = await serve({'/m': payload});
      final f = ModelFile(name: 'm.bin', url: url(server, '/m'), bytes: payload.length, sha256: hash);
      final spec = ModelSpec(id: 'm', kind: ModelKind.brain, name: 'M', ramGb: 1, files: [f]);
      final store = ModelStore(Directory(p.join(tmp.path, 'm')), freeSpace: (_) async => payload.length);
      await expectLater(store.download(spec, onProgress: (_) {}), throwsA(isA<NotEnoughSpace>()));
      await server.close(force: true);
      expect(hits, isEmpty);
    });

    test('a whole file that was never marked is checked, not downloaded again', () async {
      final (server, hits) = await serve({'/m': payload});
      final f = ModelFile(name: 'm.bin', url: url(server, '/m'), bytes: payload.length, sha256: hash);
      final spec = ModelSpec(id: 'm', kind: ModelKind.brain, name: 'M', ramGb: 1, files: [f]);
      final store = ModelStore(Directory(p.join(tmp.path, 'm')));
      await store.dir.create();
      await File(store.pathOf(f)).writeAsBytes(payload);
      expect(await store.isInstalled(spec), isFalse);
      await store.download(spec, onProgress: (_) {});
      expect(hits, isEmpty);
      expect(await store.isInstalled(spec), isTrue);

      // The right size but not the right bytes: that one is downloaded.
      await File('${store.pathOf(f)}.sha256').delete();
      await File(store.pathOf(f)).writeAsBytes(List.filled(payload.length, 7));
      await store.download(spec, onProgress: (_) {});
      await server.close(force: true);
      expect(hits, {'/m': 1});
      expect(File(store.pathOf(f)).readAsBytesSync(), payload);
    });

    test('a source that sends more than the file is left for a mirror', () async {
      final (server, _) = await serve({'/endless': List.filled(payload.length * 40, 1), '/mirror': payload});
      final f = ModelFile(name: 'm.bin', url: url(server, '/endless'), bytes: payload.length, sha256: hash, mirrors: [url(server, '/mirror')]);
      final spec = ModelSpec(id: 'm', kind: ModelKind.brain, name: 'M', ramGb: 1, files: [f]);
      final store = ModelStore(Directory(p.join(tmp.path, 'm')));
      var most = 0;
      await store.download(spec, onProgress: (d) => most = d.received > most ? d.received : most);
      await server.close(force: true);
      expect(most, payload.length);
      expect(File(store.pathOf(f)).readAsBytesSync(), payload);
    });
  });

  group('model manager', () {
    Future<(ProviderContainer, _FakeStore)> open(Object Function(CancelToken) whenAsked) async {
      SharedPreferences.setMockInitialValues({});
      final store = _FakeStore(tmp, whenAsked);
      final c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
          appDirProvider.overrideWithValue(tmp),
          modelStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(c.dispose);
      await c.read(modelManagerProvider.notifier).ready;
      return (c, store);
    }

    final cancelled = DioException(requestOptions: RequestOptions(), type: DioExceptionType.cancel);

    test('deleting waits for the running download to let go of its files', () async {
      final (c, store) = await open((cancel) async {
        await cancel.whenCancel;
        await Future<void>.delayed(const Duration(milliseconds: 30)); // the last bytes
        throw cancelled;
      });
      final manager = c.read(modelManagerProvider.notifier);
      final job = manager.download('whisper-base');
      expect(c.read(modelManagerProvider)['whisper-base']!.phase, ModelPhase.downloading);
      await manager.delete('whisper-base');
      expect(store.log, ['download', 'let go', 'remove']);
      expect(c.read(modelManagerProvider)['whisper-base']!.phase, ModelPhase.absent);
      await job;
    });

    test('pausing while it waits to try again is a pause, at once', () async {
      final (c, _) = await open((_) async => throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError));
      final manager = c.read(modelManagerProvider.notifier);
      final sw = Stopwatch()..start();
      final job = manager.download('whisper-base');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      manager.pause('whisper-base');
      await job;
      final state = c.read(modelManagerProvider)['whisper-base']!;
      expect((state.phase, state.error), (ModelPhase.paused, null));
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('a second tap on download does not start a second one', () async {
      final (c, store) = await open((cancel) async => Future<void>.delayed(const Duration(milliseconds: 20)));
      final manager = c.read(modelManagerProvider.notifier);
      await Future.wait([manager.download('whisper-base'), manager.download('whisper-base')]);
      expect(store.log, ['download', 'let go']);
      expect(manager.isInstalled('whisper-base'), isTrue);
    });
  });

  group('choosing', () {
    test('a downloaded model is used even when another one is picked', () {
      bool only(String id) => id == 'qwen2.5-1.5b';
      expect(modelInUse(ModelKind.brain, 'qwen3.5-0.8b', only), 'qwen2.5-1.5b');
      expect(modelInUse(ModelKind.brain, 'qwen2.5-1.5b', only), 'qwen2.5-1.5b');
      expect(modelInUse(ModelKind.brain, 'off', only), isNull);
      expect(modelInUse(ModelKind.speech, 'whisper-base', only), isNull);
    });

    test('models leave two cores to the app', () {
      expect([1, 2, 4, 6, 8, 12].map(modelThreads), [2, 2, 2, 4, 4, 4]);
    });

    test('settings this version does not know fall back instead of failing', () async {
      SharedPreferences.setMockInitialValues({
        'theme': 'sepia',
        'locale': 'xx',
        'speechLanguage': 'xx',
        'speechModel': 'whisper-giant',
        'brainModel': 'gone',
      });
      final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(await SharedPreferences.getInstance())]);
      addTearDown(c.dispose);
      final s = c.read(settingsProvider);
      expect((s.themeMode, s.localeCode, s.speechLanguage), (ThemeMode.system, null, 'auto'));
      expect((s.speechModelId, s.brainModelId), ('whisper-base', 'qwen3.5-0.8b'));
    });
  });

  test('a theme or language change does not rebuild the engines', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        appDirProvider.overrideWithValue(tmp),
      ],
    );
    addTearDown(c.dispose);
    final before = c.read(enginesProvider);
    c.read(settingsProvider.notifier).setTheme(ThemeMode.dark);
    c.read(settingsProvider.notifier).setLocale('ar');
    expect(identical(c.read(enginesProvider), before), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50)); // model list refresh
  });

  group('lazy model', () {
    test('is freed only after the call using it returns', () async {
      final freed = <int>[];
      final m = LazyModel<int>(() async => 7, (e) async => freed.add(e));
      final gate = Completer<void>();
      final running = m.use((e) async {
        await gate.future;
        return e * 2;
      });
      await Future<void>.delayed(Duration.zero);
      await m.dispose();
      expect(freed, isEmpty);
      gate.complete();
      expect(await running, 14);
      await Future<void>.delayed(Duration.zero);
      expect(freed, [7]);
      expect(() => m.use((e) async => e), throwsStateError);
    });

    test('a failed load is tried again on the next call', () async {
      var tries = 0;
      final m = LazyModel<int>(() async => ++tries == 1 ? throw StateError('no memory') : 5, (_) async {});
      await expectLater(m.use((e) async => e), throwsStateError);
      expect(await m.use((e) async => e), 5);
      await m.dispose();
    });

    test('is freed after a quiet spell and loaded again when needed', () async {
      var loads = 0;
      final m = LazyModel<int>(() async => ++loads, (_) async {}, idle: const Duration(milliseconds: 30));
      await m.use((e) async => e);
      expect(m.loaded, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(m.loaded, isFalse);
      expect(await m.use((e) async => e), 2);
      await m.dispose();
    });
  });
}
