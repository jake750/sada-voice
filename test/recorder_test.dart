import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:sada/app/providers.dart';
import 'package:sada/core/theme/app_theme.dart';
import 'package:sada/core/wav.dart';
import 'package:sada/data/note_repository.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/pipeline/pipeline.dart';
import 'package:sada/features/recorder/record_screen.dart';
import 'package:sada/features/recorder/recorder_controller.dart';
import 'package:sada/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Plays the platform recorder: reports state changes like the real one,
/// writes half a second of audio behind an unfinished header, and lets a
/// test raise an interruption or a failure.
class _FakeRecorder implements AudioRecorder {
  _FakeRecorder({this.onStart});
  final states = StreamController<RecordState>.broadcast();
  final amps = StreamController<Amplitude>.broadcast();

  /// Replaces a normal start (to make it throw or hang).
  final Future<void> Function()? onStart;

  /// Replace a normal pause, resume or stop.
  Future<void> Function()? onPause;
  Future<void> Function()? onResume;
  Future<String?> Function()? onStop;
  bool allowed = true;
  int starts = 0;
  int stops = 0;
  int disposals = 0;

  void interrupt() => states.add(RecordState.pause);
  void interruptionEnds() => states.add(RecordState.record);
  void stopsByItself() => states.add(RecordState.stop);

  @override
  Future<bool> hasPermission({bool request = true}) async => allowed;
  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    starts++;
    if (onStart != null) return onStart!();
    // The Android recorder writes the header only when it stops.
    File(path).writeAsBytesSync([...List.filled(wavHeaderBytes, 0), ...List.filled(sadaWavRate, 1)]);
    states.add(RecordState.record);
  }

  @override
  Future<void> pause() async {
    if (onPause != null) return onPause!();
    states.add(RecordState.pause);
  }

  @override
  Future<void> resume() async {
    if (onResume != null) return onResume!();
    states.add(RecordState.record);
  }

  @override
  Future<String?> stop() async {
    stops++;
    if (onStop != null) return onStop!();
    states.add(RecordState.stop);
    return null;
  }

  @override
  Future<void> dispose() async => disposals++;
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
  static RecProblem? problem;
  static bool denied = false;
  @override
  RecorderState build() => const RecorderState();
  @override
  Future<void> start(RecordingLabels labels) async {
    if (denied) {
      state = const RecorderState(phase: RecPhase.denied);
      return;
    }
    if (problem != null) {
      state = const RecorderState(phase: RecPhase.starting);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      state = RecorderState(problem: problem);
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

  void end(RecProblem because) => state = RecorderState(problem: because);
}

void main() {
  sqfliteFfiInit();

  group('recorder controller', () {
    late Directory tmp;
    late NoteRepository repo;
    late _FakeRecorder fake;
    late ProviderContainer c;
    int? free;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('sada_rec');
      repo = await NoteRepository.open(factory: databaseFactoryFfi, path: p.join(tmp.path, 'r.db'));
      SharedPreferences.setMockInitialValues({});
      fake = _FakeRecorder();
      free = null;
      c = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
          repositoryProvider.overrideWithValue(repo),
          appDirProvider.overrideWithValue(tmp),
          audioRecorderFactoryProvider.overrideWithValue(() => fake),
          micStopTimeoutProvider.overrideWithValue(const Duration(milliseconds: 60)),
          freeSpaceProvider.overrideWithValue((_) async => free),
        ],
      );
    });
    tearDown(() async {
      c.dispose();
      await repo.close();
      await tmp.delete(recursive: true);
    });

    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

    /// Lets the queue and the model list settle before the container goes.
    Future<void> idle() async {
      for (var i = 0; i < 100 && (c.read(pipelineProvider).currentId != null || c.read(pipelineProvider).queued.isNotEmpty); i++) {
        await settle();
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }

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

    test('a resume the phone refuses stays paused instead of claiming to record', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      await rec.pause();
      fake.onResume = () async => throw StateError('in a call');
      await rec.resume();
      expect(c.read(recorderProvider).phase, RecPhase.paused);
      expect(c.read(recorderProvider).interrupted, isTrue);

      fake.onResume = null;
      await rec.resume();
      expect(c.read(recorderProvider).phase, RecPhase.recording);
    });

    test('a pause that fails never shows "Paused" over an open mic', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      fake.onPause = () async => throw StateError('busy');
      await rec.pause();
      expect(c.read(recorderProvider).phase, RecPhase.recording);
    });

    test('levels that come in while paused are left out of the preview', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      fake.amps.add(Amplitude(current: -10, max: -10));
      await settle();
      expect(c.read(recorderProvider).levels, hasLength(1));
      await rec.pause();
      fake.amps.add(Amplitude(current: -10, max: -10));
      await settle();
      expect(c.read(recorderProvider).levels, hasLength(1));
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
        expect(st.problem, RecProblem.micFailed);
        expect(await repo.all(), isEmpty);
        expect(Directory(p.join(tmp.path, 'audio')).listSync(), isEmpty);
      });
    }

    test('a folder that cannot be made does not leave the screen starting for ever', () async {
      File(p.join(tmp.path, 'audio')).writeAsStringSync('in the way');
      await c.read(recorderProvider.notifier).start(_labels);
      expect(c.read(recorderProvider).phase, RecPhase.idle);
      expect(c.read(recorderProvider).problem, RecProblem.micFailed);
      expect(await repo.all(), isEmpty);
    });

    test('a refused mic frees the recorder', () async {
      fake.allowed = false;
      await c.read(recorderProvider.notifier).start(_labels);
      expect(c.read(recorderProvider).phase, RecPhase.denied);
      expect(fake.disposals, 1);
      expect(await repo.all(), isEmpty);
    });

    test('a nearly full phone is told before the take, not after', () async {
      free = minFreeBytesToRecord - 1;
      await c.read(recorderProvider.notifier).start(_labels);
      expect(c.read(recorderProvider).problem, RecProblem.noSpace);
      expect(fake.starts, 0);
      expect(await repo.all(), isEmpty);

      free = minFreeBytesToRecord;
      await c.read(recorderProvider.notifier).start(_labels);
      expect(c.read(recorderProvider).phase, RecPhase.recording);
    });

    test('stopping saves the note with the length of its audio and queues it', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      final id = c.read(recorderProvider).noteId!;
      expect((await repo.byId(id))!.status, NoteStatus.recording);
      await rec.stop();
      expect(c.read(recorderProvider).phase, RecPhase.idle);
      expect(c.read(recorderProvider).problem, isNull);
      final n = (await repo.byId(id))!;
      expect(n.status, isNot(NoteStatus.recording));
      expect(n.durationMs, 500);
      // No level came in: the preview is read from the file instead.
      expect(n.peaks, hasLength(48));
      await idle();
    });

    for (final (name, stop) in <(String, Future<String?> Function())>[
      ('throws', () async => throw StateError('lost')),
      ('never returns', () => Completer<String?>().future),
    ]) {
      test('a recorder whose stop $name still saves the take', () async {
        final rec = c.read(recorderProvider.notifier);
        await rec.start(_labels);
        final id = c.read(recorderProvider).noteId!;
        fake.onStop = stop;
        expect(await rec.stop(), id);
        expect(c.read(recorderProvider).phase, RecPhase.idle);
        expect((await repo.byId(id))!.durationMs, 500);
        // The header the recorder never wrote.
        final audio = File((await repo.byId(id))!.audioPath);
        expect(readWavInfoSync(audio.path), isNotNull);
        await idle();
      });
    }

    test('a recorder that stops by itself saves what it had and says so', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      final id = c.read(recorderProvider).noteId!;
      fake.stopsByItself();
      for (var i = 0; i < 100 && c.read(recorderProvider).phase != RecPhase.idle; i++) {
        await settle();
      }
      expect(c.read(recorderProvider).problem, RecProblem.cutShort);
      expect((await repo.byId(id))!.durationMs, 500);
      await idle();
    });

    test('discarding twice throws one take away and saves nothing', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      await Future.wait([rec.discard(), rec.discard()]);
      expect(fake.stops, 1);
      expect(c.read(recorderProvider).phase, RecPhase.idle);
      expect(await repo.all(), isEmpty);
      expect(Directory(p.join(tmp.path, 'audio')).listSync(), isEmpty);
    });

    test('done right after record leaves no empty note', () async {
      final rec = c.read(recorderProvider.notifier);
      await rec.start(_labels);
      final id = c.read(recorderProvider).noteId!;
      File((await repo.byId(id))!.audioPath).writeAsBytesSync(List.filled(wavHeaderBytes, 0));
      await rec.stop();
      expect(await repo.all(), isEmpty);
    });
  });

  group('preview from the file', () {
    test('bars follow the loudness, for a long take too', () async {
      final tmp = await Directory.systemTemp.createTemp('sada_peaks');
      addTearDown(() => tmp.delete(recursive: true));
      // Two seconds: silence, then a loud half.
      final quiet = List.filled(sadaWavRate * 2, 0);
      final loud = [for (var i = 0; i < sadaWavRate; i++) ...const [0xff, 0x3f]]; // 0x3fff, half of full scale
      final f = File(p.join(tmp.path, 'a.wav'))..writeAsBytesSync([...wavHeader(quiet.length + loud.length), ...quiet, ...loud]);
      final bars = await wavPeaks(f, n: 10);
      expect(bars, hasLength(10));
      expect(bars.take(5), everyElement(0));
      expect(bars.skip(5), everyElement(greaterThan(.7)));
    });

    test('a file with no audio has no bars', () async {
      final tmp = await Directory.systemTemp.createTemp('sada_peaks');
      addTearDown(() => tmp.delete(recursive: true));
      final f = File(p.join(tmp.path, 'empty.wav'))..writeAsBytesSync(List.filled(44, 0));
      expect(await wavPeaks(f), isEmpty);
      expect(await wavPeaks(File(p.join(tmp.path, 'missing.wav'))), isEmpty);
    });
  });

  group('record screen', () {
    Future<ProviderContainer> pumpHome(WidgetTester tester, {Locale locale = const Locale('en'), double textScale = 1}) async {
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
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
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

    for (final (problem, message) in [
      (RecProblem.micFailed, 'Couldn’t start the microphone. Try again.'),
      (RecProblem.noSpace, 'Not enough free storage to record. Free some space, then try again.'),
    ]) {
      testWidgets('a take that never starts (${problem.name}) closes the screen and says why', (tester) async {
        _ScriptedRecorder.problem = problem;
        addTearDown(() => _ScriptedRecorder.problem = null);
        await pumpHome(tester);
        await tester.tap(find.text('record'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Starting the mic'), findsOneWidget);
        await frames(tester);
        expect(find.byType(RecordScreen), findsNothing);
        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('a take cut short closes the screen and says it is saved', (tester) async {
      final c = await pumpHome(tester);
      await tester.tap(find.text('record'));
      await frames(tester);
      (c.read(recorderProvider.notifier) as _ScriptedRecorder).end(RecProblem.cutShort);
      await frames(tester);
      expect(find.byType(RecordScreen), findsNothing);
      expect(find.text('Recording stopped by itself. What was recorded is saved.'), findsOneWidget);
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

    // An overflow fails the test on its own; the rest checks that the
    // controls can still be reached.
    for (final (name, size, scale) in [
      ('a small phone', const Size(320, 568), 1.0),
      ('a phone on its side', const Size(640, 340), 1.0),
      ('a phone on its side with large text', const Size(740, 340), 1.6),
      ('the largest text', const Size(360, 640), 2.0),
    ]) {
      for (final locale in const [Locale('en'), Locale('ar')]) {
        testWidgets('the controls stay on screen on $name (${locale.languageCode})', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await pumpHome(tester, locale: locale, textScale: scale);
          await tester.tap(find.text('record'));
          await frames(tester);
          for (final icon in [Icons.delete_outline_rounded, Icons.check_rounded, Icons.pause_rounded]) {
            final box = tester.getRect(find.byIcon(icon));
            expect(box.top, greaterThanOrEqualTo(0));
            expect(box.bottom, lessThanOrEqualTo(size.height));
          }
        });
      }
    }

    testWidgets('the refused-mic page fits a phone on its side', (tester) async {
      _ScriptedRecorder.denied = true;
      addTearDown(() => _ScriptedRecorder.denied = false);
      tester.view.physicalSize = const Size(640, 340);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpHome(tester, textScale: 1.6);
      await tester.tap(find.text('record'));
      await frames(tester);
      expect(find.text('Microphone is off for Sada'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await frames(tester);
      expect(find.byType(RecordScreen), findsNothing);
    });
  });
}
