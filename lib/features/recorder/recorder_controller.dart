import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../app/providers.dart';
import '../../core/device.dart';
import '../../core/format.dart';
import '../../core/wav.dart';
import '../../domain/note.dart';
import '../pipeline/pipeline.dart';
import 'background_service.dart';

enum RecPhase { idle, starting, recording, paused, saving, discarding, denied }

/// Why a take ended, or never began, without the user asking for it.
enum RecProblem {
  /// The mic could not be opened.
  micFailed,

  /// The phone is nearly full: the take would be cut off.
  noSpace,

  /// The recorder stopped by itself. What it had recorded is saved.
  cutShort,

  /// The note could not be written. Its row and its audio are on the phone,
  /// so it comes back at the next start (see recoverInterrupted).
  notSaved,
}

@immutable
class RecorderState {
  const RecorderState({
    this.phase = RecPhase.idle,
    this.elapsed = Duration.zero,
    this.levels = const [],
    this.noteId,
    this.interrupted = false,
    this.problem,
  });
  final RecPhase phase;
  final Duration elapsed;

  /// Paused by the system (a call, another app taking the mic), not by the
  /// user. The user resumes.
  final bool interrupted;

  /// Set once the take is over; the screen closes and says it.
  final RecProblem? problem;

  /// Recent loudness values 0..1, newest last (live waveform).
  final List<double> levels;
  final String? noteId;

  bool get live => phase == RecPhase.recording || phase == RecPhase.paused;

  RecorderState copyWith({RecPhase? phase, Duration? elapsed, List<double>? levels, String? noteId, bool? interrupted}) => RecorderState(
        phase: phase ?? this.phase,
        elapsed: elapsed ?? this.elapsed,
        levels: levels ?? this.levels,
        noteId: noteId ?? this.noteId,
        interrupted: interrupted ?? this.interrupted,
      );
}

/// Labels for the system notification, passed in from the UI so they follow
/// the app language.
class RecordingLabels {
  const RecordingLabels({
    required this.title,
    required this.paused,
    required this.interrupted,
    required this.pause,
    required this.resume,
    required this.stop,
  });
  final String title;
  final String paused;
  final String interrupted;
  final String pause;
  final String resume;
  final String stop;
}

/// Makes the platform recorder; tests swap in a fake.
final audioRecorderFactoryProvider = Provider<AudioRecorder Function()>((ref) => AudioRecorder.new);

/// How long the mic may take to open before the take is given up.
final micStartTimeoutProvider = Provider<Duration>((ref) => const Duration(seconds: 10));

/// How long the recorder may take over each closing step.
final micStopTimeoutProvider = Provider<Duration>((ref) => const Duration(seconds: 5));

/// Free bytes where a path is, null when unknown.
final freeSpaceProvider = Provider<Future<int?> Function(String path)>((ref) => DeviceInfo.freeBytes);

/// About five minutes of audio. With less than this free, a take would be
/// cut off and the database may not be able to save it.
const minFreeBytesToRecord = 10 * 1024 * 1024;

class RecorderController extends Notifier<RecorderState> {
  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _ampSub;
  StreamSubscription<RecordState>? _stateSub;
  Timer? _ticker;
  final _history = <double>[];
  final _clock = Stopwatch();
  Note? _note;
  RecordingLabels? _labels;
  bool _resuming = false;
  Duration _stopTimeout = const Duration(seconds: 5);

  static const _liveBars = 72;

  @override
  RecorderState build() {
    _stopTimeout = ref.read(micStopTimeoutProvider);
    FlutterForegroundTask.addTaskDataCallback(_onNotificationAction);
    ref.onDispose(() {
      FlutterForegroundTask.removeTaskDataCallback(_onNotificationAction);
      unawaited(_teardown());
    });
    return const RecorderState();
  }

  void _onNotificationAction(Object data) {
    switch (data) {
      case RecordingService.pauseId:
        unawaited(pause());
      case RecordingService.resumeId:
        unawaited(resume());
      case RecordingService.stopId:
        unawaited(stop());
    }
  }

  Future<void> start(RecordingLabels labels) async {
    if (state.phase != RecPhase.idle && state.phase != RecPhase.denied) return;
    _labels = labels;
    state = const RecorderState(phase: RecPhase.starting);
    final repo = ref.read(repositoryProvider);
    Note? note;
    var givenUp = false;
    // Everything up to the open mic is guarded: a screen that never starts
    // recording could not be left.
    try {
      // Asked once, before the mic: a dialog that pops up after recording has
      // started makes people talk over it and lose their first words.
      await askNotificationsOnce(ref.read(prefsProvider));
      final rec = _rec = ref.read(audioRecorderFactoryProvider)();
      if (!await rec.hasPermission()) {
        await _teardown();
        state = const RecorderState(phase: RecPhase.denied);
        return;
      }
      final dir = Directory(p.join(ref.read(appDirProvider).path, 'audio'));
      await dir.create(recursive: true);
      final free = await ref.read(freeSpaceProvider)(dir.path);
      if (free != null && free < minFreeBytesToRecord) {
        await _teardown();
        state = const RecorderState(problem: RecProblem.noSpace);
        return;
      }

      // The note row exists from second one, so a crash never loses a recording.
      final id = const Uuid().v4();
      final path = p.join(dir.path, '$id.wav');
      note = _note = Note(id: id, createdAt: DateTime.now(), audioPath: path, status: NoteStatus.recording);
      await repo.insert(note);

      Future<void> open() async {
        if (Platform.isAndroid) {
          await RecordingService.start(title: labels.title, text: formatClock(Duration.zero), pauseLabel: labels.pause, stopLabel: labels.stop);
        }
        // The time ran out meanwhile: don't open the mic for a take that is
        // over, nobody would close it.
        if (givenUp) return;
        await rec.start(
          const RecordConfig(
            encoder: AudioEncoder.wav,
            sampleRate: sadaWavRate,
            numChannels: 1,
            autoGain: true,
            noiseSuppress: true,
            // A call or another app taking the mic pauses the take; the user
            // resumes it (see _onRecorderState).
            audioInterruption: AudioInterruptionMode.pause,
          ),
          path: path,
        );
      }

      await open().timeout(ref.read(micStartTimeoutProvider));

      _stateSub = rec.onStateChanged().listen(_onRecorderState, onError: (_) {});
      _history.clear();
      _clock
        ..reset()
        ..start();
      _ampSub = rec.onAmplitudeChanged(const Duration(milliseconds: 60)).listen(_onAmplitude, onError: (_) {});
      // Nothing in the notification changes while the take is paused.
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (state.phase == RecPhase.recording) _notify();
      });
      state = RecorderState(phase: RecPhase.recording, noteId: id);
    } catch (_) {
      // The mic is busy, or the audio service died while it opened (seen on
      // the emulator): start() threw or never returned. Give the take up.
      givenUp = true;
      unawaited(_teardown()); // a recorder that would not open may not close
      final row = note;
      if (row != null) await _quietly(() => repo.delete(row));
      state = const RecorderState(problem: RecProblem.micFailed);
    }
  }

  void _onAmplitude(Amplitude a) {
    // The recorder keeps reporting its last value while paused. Those bars
    // would push the preview out of step with the audio.
    if (state.phase != RecPhase.recording) return;
    final l = levelFromDb(a.current);
    _history.add(l);
    final live = state.levels.length >= _liveBars ? state.levels.sublist(state.levels.length - _liveBars + 1) : state.levels;
    state = state.copyWith(levels: [...live, l], elapsed: _clock.elapsed);
  }

  /// The recorder pauses and resumes on its own for interruptions, and stops
  /// on its own when it can't go on. Follow it, so the clock, the screen and
  /// the notification stay true.
  void _onRecorderState(RecordState s) {
    if (s == RecordState.pause && state.phase == RecPhase.recording) {
      _clock.stop();
      state = state.copyWith(phase: RecPhase.paused, elapsed: _clock.elapsed, interrupted: true);
      _notify();
    } else if (s == RecordState.record && state.phase == RecPhase.paused) {
      _clock.start();
      state = state.copyWith(phase: RecPhase.recording, interrupted: false);
      _notify();
    } else if (s == RecordState.stop && state.live) {
      // Not asked for: stop() and discard() leave the live phases first.
      unawaited(_finish(because: RecProblem.cutShort));
    }
  }

  Future<void> pause() async {
    if (state.phase != RecPhase.recording) return;
    // State first: the recorder's own pause event must not read as a call.
    _clock.stop();
    state = state.copyWith(phase: RecPhase.paused, elapsed: _clock.elapsed, interrupted: false);
    _notify();
    try {
      await _rec?.pause();
    } catch (_) {
      // The mic is still open: never say "Paused" while it records.
      if (state.phase != RecPhase.paused) return;
      _clock.start();
      state = state.copyWith(phase: RecPhase.recording);
      _notify();
    }
  }

  Future<void> resume() async {
    if (state.phase != RecPhase.paused || _resuming) return;
    _resuming = true;
    try {
      // Recorder first: during a call it can refuse, and "Recording" over a
      // mic that records nothing would lose what is said.
      await _rec?.resume().timeout(_stopTimeout);
    } catch (_) {
      if (state.phase != RecPhase.paused) return;
      state = state.copyWith(interrupted: true);
      _notify();
      return;
    } finally {
      _resuming = false;
    }
    // Its own event may have moved the state on already.
    if (state.phase != RecPhase.paused) return;
    _clock.start();
    state = state.copyWith(phase: RecPhase.recording, interrupted: false);
    _notify();
  }

  /// Stops, saves and queues the note. Returns its id.
  Future<String?> stop() => _finish();

  Future<String?> _finish({RecProblem? because}) async {
    final note = _note;
    if (!state.live || note == null) return null;
    _clock.stop();
    final elapsed = _clock.elapsed;
    // From here on a second tap, or an event that comes late, does nothing.
    state = state.copyWith(phase: RecPhase.saving, elapsed: elapsed);
    // A recorder that throws or never answers can't keep the take: its
    // samples are in the file already.
    await _quietly(() => _rec?.stop());
    await _teardown();
    var problem = because;
    try {
      if (await _save(note, elapsed)) ref.read(pipelineProvider.notifier).enqueue(note.id);
    } catch (_) {
      problem = RecProblem.notSaved;
    }
    state = RecorderState(problem: problem);
    return note.id;
  }

  /// Writes the finished take to its note. True when it can be transcribed.
  Future<bool> _save(Note note, Duration elapsed) async {
    final repo = ref.read(repositoryProvider);
    final audio = File(note.audioPath);
    Duration? length;
    try {
      // The audio's own length: the clock also counts the moments the mic
      // took to open, pause and close. Writes the header if the recorder
      // didn't get to it.
      length = await repairWav(audio);
    } on FileSystemException {
      length = elapsed;
    }
    if (length == null) {
      // Done straight after Record: nothing was captured, nothing to keep.
      if (elapsed < const Duration(seconds: 1)) {
        await repo.delete(note);
      } else {
        await repo.finish(note.id, NoteStatus.failed, error: NoteErrors.audioMissing);
      }
      return false;
    }
    var peaks = downsample(_history, 48);
    if (peaks.isEmpty) peaks = await _peaksOf(audio);
    return repo.finishRecording(note.id, durationMs: length.inMilliseconds, peaks: peaks);
  }

  Future<List<double>> _peaksOf(File audio) async {
    try {
      return await wavPeaks(audio);
    } on FileSystemException {
      return const []; // only the picture on the card
    }
  }

  /// Throws the take away.
  Future<void> discard() async {
    final note = _note;
    if (!state.live || note == null) return;
    _clock.stop();
    state = state.copyWith(phase: RecPhase.discarding, elapsed: _clock.elapsed);
    await _quietly(() => _rec?.stop());
    await _teardown();
    await _quietly(() => ref.read(repositoryProvider).delete(note));
    state = const RecorderState();
  }

  void _notify() {
    final l = _labels;
    if (l == null || !Platform.isAndroid) return;
    final paused = state.phase == RecPhase.paused;
    unawaited(
      RecordingService.update(
        title: paused ? (state.interrupted ? l.interrupted : l.paused) : l.title,
        text: formatClock(_clock.elapsed),
        buttons: [
          NotificationButton(id: paused ? RecordingService.resumeId : RecordingService.pauseId, text: paused ? l.resume : l.pause),
          NotificationButton(id: RecordingService.stopId, text: l.stop),
        ],
      ),
    );
  }

  /// Runs one closing step. One that throws, or never answers, is given up on
  /// so it can't hold the screen or the steps after it.
  Future<void> _quietly(Future<void>? Function() step) async {
    try {
      await step()?.timeout(_stopTimeout);
    } catch (_) {}
  }

  /// Lets go of the recorder and the notification. It takes what it frees
  /// first, so a take started meanwhile is left alone.
  Future<void> _teardown() async {
    final rec = _rec;
    final amplitudes = _ampSub;
    final states = _stateSub;
    _rec = null;
    _ampSub = null;
    _stateSub = null;
    _note = null;
    _ticker?.cancel();
    _ticker = null;
    await _quietly(() => amplitudes?.cancel());
    await _quietly(() => states?.cancel());
    if (Platform.isAndroid) await _quietly(RecordingService.stop);
    await _quietly(() => rec?.dispose());
  }
}

final recorderProvider = NotifierProvider<RecorderController, RecorderState>(RecorderController.new);
