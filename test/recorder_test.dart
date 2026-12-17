import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:sada/app/providers.dart';
import 'package:sada/core/theme/app_theme.dart';
import 'package:sada/data/note_repository.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/pipeline/pipeline.dart';
import 'package:sada/features/recorder/record_screen.dart';
import 'package:sada/features/recorder/recorder_controller.dart';
import 'package:sada/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Plays the platform recorder: reports state changes like the real one,
/// and lets a test raise an interruption.
class _FakeRecorder implements AudioRecorder {
  _FakeRecorder({this.onStart});
  final states = StreamController<RecordState>.broadcast();
  final amps = StreamController<Amplitude>.broadcast();

  /// Replaces a normal start (to make it throw or hang).
  final Future<void> Function()? onStart;

  void interrupt() => states.add(RecordState.pause);
  void interruptionEnds() => states.add(RecordState.record);

  @override
  Future<bool> hasPermission({bool request = true}) async => true;
  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    if (onStart != null) return onStart!();
    states.add(RecordState.record);
  }
  @override
  Future<void> pause() async => states.add(RecordState.pause);
  @override
  Future<void> resume() async => states.add(RecordState.record);
  @override
  Future<String?> stop() async {
    states.add(RecordState.stop);
    return null;
  }

  @override
  Future<void> dispose() async {}
  @override
  Stream<RecordState> onStateChanged() => states.stream;
  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) => amps.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _labels = RecordingLabels(title: 'Recording', paused: 'Paused', interrupted: 'Paused by a call', pause: 'Pause', resume: 'Resume', stop: 'Done');

/// A recorder that only moves through states, for the screen tests.
class _ScriptedRecorder extends RecorderController {
  static bool micFails = false;
  @override
  RecorderState build() => const RecorderState();
  @override
  Future<void> start(RecordingLabels labels) async {
    if (micFails) {
      state = const RecorderState(phase: RecPhase.starting);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      state = const RecorderState(failed: true);
      return;
    }
    state = const RecorderState(phase: RecPhase.recording, noteId: 'n', elapsed: Duration(seconds: 9));
  }
  @override
  Future<String?> stop() async {
    state = const RecorderState();
    return 'n';
  }

  @override
  Future<void> discard() async => state = const RecorderState();
}

void main() {
  sqfliteFfiInit();

  group('recorder controller', () {
    late Directory tmp;
    late NoteRepository repo;
    late _FakeRecorder fake;
    late ProviderContainer c;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('sada_rec');
      repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'r.db'));
      SharedPreferences.setMockInitialValues({});
      fake = _FakeRecorder();
      c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
          repositoryProvider.overrideWithValue(repo),
          appDirProvider.overrideWithValue(tmp),
          audioRecorderFactoryProvider.overrideWithValue(() => fake),
        ],
      );
    });
    tearDown(() async {
      c.dispose();
      await repo.close();
      await tmp.delete(recursive: true);
    });

    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

    test('a call pauses the take and the clock; the user resumes it', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      await settle();
      expect(c.read(recorderProvider).phase, RecPhase.recording);

      fake.interrupt();
      await settle();
      final paused = c.read(recorderProvider);
      expect(paused.phase, RecPhase.paused);
      expect(paused.interrupted, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(c.read(recorderProvider).elapsed, paused.elapsed, reason: 'the clock stops while the call lasts');

      await rec.resume();
      await settle();
      expect(c.read(recorderProvider).phase, RecPhase.recording);
      expect(c.read(recorderProvider).interrupted, isFalse);
    });

    test('a pause the user asked for is not mistaken for a call', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      await rec.pause();
      await settle();
      expect(c.read(recorderProvider).phase, RecPhase.paused);
      expect(c.read(recorderProvider).interrupted, isFalse);
    });

    test('the recorder resuming by itself after a call resumes the clock', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      fake.interrupt();
      await settle();
      fake.interruptionEnds();
      await settle();
      expect(c.read(recorderProvider).phase, RecPhase.recording);
    });

    for (final (name, broken) in [
      ('throws', () => _FakeRecorder(onStart: () async => throw StateError('mic busy'))),
      ('never returns', () => _FakeRecorder(onStart: () => Completer<void>().future)),
    ]) {
      test('a mic that $name gives the take up and leaves no note', () async {
        final c2 = ProviderContainer(
          overrides: [
            prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
            repositoryProvider.overrideWithValue(repo),
            appDirProvider.overrideWithValue(tmp),
            audioRecorderFactoryProvider.overrideWithValue(broken),
            micStartTimeoutProvider.overrideWithValue(const Duration(milliseconds: 50)),
          ],
        );
        addTearDown(c2.dispose);
        await c2.read(recorderProvider.notifier).start(_labels);
        final st = c2.read(recorderProvider);
        expect(st.phase, RecPhase.idle);
        expect(st.failed, isTrue);
        expect(await repo.all(), isEmpty);
        expect(Directory(p.join(tmp.path, 'audio')).listSync(), isEmpty);
      });
    }

    test('stopping saves the note and queues it', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      final id = c.read(recorderProvider).noteId!;
      expect((await repo.byId(id))!.status, NoteStatus.recording);
      await rec.stop();
      expect(c.read(recorderProvider).phase, RecPhase.idle);
      final n = (await repo.byId(id))!;
      expect(n.status, isNot(NoteStatus.recording));
      // Let the queue and the model list settle before the container goes.
      for (var i = 0; i < 100 && (c.read(pipelineProvider).currentId != null || c.read(pipelineProvider).queued.isNotEmpty); i++) {
        await settle();
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
  });

  group('record screen', () {
    Future<ProviderContainer> pumpHome(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'onboarded': true});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          recorderProvider.overrideWith(_ScriptedRecorder.new),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: AppTheme.light(),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(child: TextButton(onPressed: () => RecordScreen.open(context), child: const Text('record'))),
              ),
            ),
          ),
        ),
      );
      return c;
    }

    Future<void> frames(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('Done in the notification closes the screen', (tester) async {
      final c = await pumpHome(tester);
      await tester.tap(find.text('record'));
      await frames(tester);
      expect(find.byType(RecordScreen), findsOneWidget);
      expect(c.read(recorderProvider).phase, RecPhase.recording);

      // The notification's Done calls stop() while the app is in the back.
      await c.read(recorderProvider.notifier).stop();
      await frames(tester);
      expect(find.byType(RecordScreen), findsNothing);
      expect(find.text('record'), findsOneWidget);
    });

    testWidgets('a stop from outside also closes the discard dialog over the screen', (tester) async {
      final c = await pumpHome(tester);
      await tester.tap(find.text('record'));
      await frames(tester);
      await tester.tap(find.byIcon(Icons.delete_outline_rounded));
      await frames(tester);
      expect(find.byType(AlertDialog), findsOneWidget);

      await c.read(recorderProvider.notifier).stop();
      await frames(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(RecordScreen), findsNothing);
    });

    testWidgets('there is no close button that throws the take away', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('record'));
      await frames(tester);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    });

    testWidgets('a mic that fails to start closes the screen and says so', (tester) async {
      _ScriptedRecorder.micFails = true;
      addTearDown(() => _ScriptedRecorder.micFails = false);
      await pumpHome(tester);
      await tester.tap(find.text('record'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Starting the mic'), findsOneWidget);
      await frames(tester);
      expect(find.byType(RecordScreen), findsNothing);
      expect(find.text("Couldn't start the microphone. Try again"), findsOneWidget);
    });

    testWidgets('opening the recorder twice shows one screen', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('record'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final ctx = tester.element(find.byType(RecordScreen));
      unawaited(RecordScreen.open(ctx));
      await frames(tester);
      expect(find.byType(RecordScreen), findsOneWidget);
    });
  });
}
