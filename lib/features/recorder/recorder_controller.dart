import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../app/providers.dart';
import '../../domain/note.dart';
import '../pipeline/pipeline.dart';
import 'background_service.dart';

enum RecPhase { idle, starting, recording, paused, saving, denied }

@immutable
class RecorderState {
  const RecorderState({this.phase = RecPhase.idle, this.elapsed = Duration.zero, this.levels = const [], this.noteId});
  final RecPhase phase;
  final Duration elapsed;

  /// Recent loudness values 0..1, newest last (live waveform).
  final List<double> levels;
  final String? noteId;

  bool get live => phase == RecPhase.recording || phase == RecPhase.paused;

  RecorderState copyWith({RecPhase? phase, Duration? elapsed, List<double>? levels, String? noteId}) => RecorderState(
        phase: phase ?? this.phase,
        elapsed: elapsed ?? this.elapsed,
        levels: levels ?? this.levels,
        noteId: noteId ?? this.noteId,
      );
}

/// Labels for the system notification, passed in from the UI so they follow
/// the app language.
class RecordingLabels {
  const RecordingLabels({required this.title, required this.paused, required this.pause, required this.resume, required this.stop});
  final String title;
  final String paused;
  final String pause;
  final String resume;
  final String stop;
}

/// Maps dBFS (-60..0) to a perceptual 0..1 level for the waveform.
double levelFromDb(double db) {
  if (db.isNaN || db.isInfinite) return 0;
  final x = ((db + 55) / 55).clamp(0.0, 1.0);
  return math.pow(x, 1.6).toDouble();
}

/// Downsamples a long level history to [n] peaks for the card preview.
List<double> downsample(List<double> levels, int n) {
  if (levels.isEmpty) return const [];
  if (levels.length <= n) return levels;
  final out = <double>[];
  final step = levels.length / n;
  for (var i = 0; i < n; i++) {
    final from = (i * step).floor();
    final to = math.min(levels.length, ((i + 1) * step).ceil());
    out.add(levels.sublist(from, to).reduce(math.max));
  }
  return out;
}

class RecorderController extends Notifier<RecorderState> {
  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _ticker;
  final _history = <double>[];
  final _clock = Stopwatch();
  DateTime? _startedAt;
  String? _path;
  RecordingLabels? _labels;

  static const _liveBars = 72;

  @override
  RecorderState build() {
    FlutterForegroundTask.addTaskDataCallback(_onNotificationAction);
    ref.onDispose(() {
      FlutterForegroundTask.removeTaskDataCallback(_onNotificationAction);
      _teardown();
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
    final rec = _rec = AudioRecorder();
    if (!await rec.hasPermission()) {
      state = const RecorderState(phase: RecPhase.denied);
      return;
    }
    final id = const Uuid().v4();
    final dir = Directory(p.join(ref.read(appDirProvider).path, 'audio'));
    await dir.create(recursive: true);
    _path = p.join(dir.path, '$id.wav');
    _startedAt = DateTime.now();

    // The note row exists from second one, so a crash never loses a recording.
    await ref.read(repositoryProvider).upsert(Note(id: id, createdAt: _startedAt!, audioPath: _path!, status: NoteStatus.recording));

    if (Platform.isAndroid) {
      await RecordingService.start(title: labels.title, text: '0:00', pauseLabel: labels.pause, stopLabel: labels.stop);
    }
    await rec.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        noiseSuppress: true,
      ),
      path: _path!,
    );
    _history.clear();
    _clock
      ..reset()
      ..start();
    _ampSub = rec.onAmplitudeChanged(const Duration(milliseconds: 60)).listen((a) {
      final l = levelFromDb(a.current);
      _history.add(l);
      final live = state.levels.length >= _liveBars ? state.levels.sublist(state.levels.length - _liveBars + 1) : state.levels;
      state = state.copyWith(levels: [...live, l], elapsed: _clock.elapsed);
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _notify());
    state = RecorderState(phase: RecPhase.recording, noteId: id);
  }

  Future<void> pause() async {
    if (state.phase != RecPhase.recording) return;
    await _rec?.pause();
    _clock.stop();
    state = state.copyWith(phase: RecPhase.paused, elapsed: _clock.elapsed);
    _notify();
  }

  Future<void> resume() async {
    if (state.phase != RecPhase.paused) return;
    await _rec?.resume();
    _clock.start();
    state = state.copyWith(phase: RecPhase.recording);
    _notify();
  }

  /// Stops, saves and queues the note. Returns its id.
  Future<String?> stop() async {
    if (!state.live) return null;
    final id = state.noteId!;
    state = state.copyWith(phase: RecPhase.saving);
    await _rec?.stop();
    _clock.stop();
    final duration = _clock.elapsed;
    await _teardown();

    final repo = ref.read(repositoryProvider);
    final note = await repo.byId(id);
    if (note != null) {
      await repo.upsert(note.copyWith(durationMs: duration.inMilliseconds, peaks: downsample(_history, 48), status: NoteStatus.queued));
      ref.read(pipelineProvider.notifier).enqueue(id);
    }
    state = const RecorderState();
    return id;
  }

  /// Throws the take away.
  Future<void> discard() async {
    final id = state.noteId;
    await _rec?.stop();
    await _teardown();
    if (id != null) {
      final repo = ref.read(repositoryProvider);
      final n = await repo.byId(id);
      if (n != null) await repo.delete(n);
    }
    state = const RecorderState();
  }

  void _notify() {
    final l = _labels;
    if (l == null || !Platform.isAndroid) return;
    final t = _fmt(_clock.elapsed);
    final paused = state.phase == RecPhase.paused;
    unawaited(RecordingService.update(
      title: paused ? l.paused : l.title,
      text: t,
      buttons: [
        NotificationButton(id: paused ? RecordingService.resumeId : RecordingService.pauseId, text: paused ? l.resume : l.pause),
        NotificationButton(id: RecordingService.stopId, text: l.stop),
      ],
    ));
  }

  static String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Future<void> _teardown() async {
    _ticker?.cancel();
    _ticker = null;
    await _ampSub?.cancel();
    _ampSub = null;
    await _rec?.dispose();
    _rec = null;
    if (Platform.isAndroid) await RecordingService.stop();
  }
}

final recorderProvider = NotifierProvider<RecorderController, RecorderState>(RecorderController.new);
