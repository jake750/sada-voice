import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

/// Makes the player of a note; tests swap in one without the platform.
final noteAudioFactoryProvider =
    Provider<NoteAudio Function(String path, {double initialSpeed, void Function(double speed)? onSpeed})>((ref) => NoteAudio.new);

/// Thin wrapper over just_audio that exposes ValueListenables, so only the
/// widgets that show time rebuild on every position tick.
class NoteAudio {
  /// Starts at [initialSpeed]; [onSpeed] hears when the user picks another.
  NoteAudio(this.path, {double initialSpeed = 1, this.onSpeed}) : speed = ValueNotifier(initialSpeed) {
    _subs.addAll([
      _player.positionStream.listen((p) {
        if (!_scrubbing) position.value = p.inMilliseconds;
      }),
      _player.durationStream.listen((d) {
        if (d != null) duration.value = d.inMilliseconds;
      }),
      _player.playerStateStream.listen((s) {
        playing.value = s.playing && s.processingState != ProcessingState.completed;
        if (s.processingState == ProcessingState.completed) {
          unawaited(_player.pause());
          unawaited(_player.seek(Duration.zero));
        }
      }),
    ]);
  }

  final String path;
  final void Function(double speed)? onSpeed;
  final _player = AudioPlayer();
  final _subs = <StreamSubscription<Object?>>[];
  Future<void>? _loading;
  bool _loaded = false;
  bool _disposed = false;
  bool _scrubbing = false;

  final position = ValueNotifier<int>(0);
  final duration = ValueNotifier<int>(0);
  final playing = ValueNotifier<bool>(false);
  final ValueNotifier<double> speed;

  /// The file is gone or can't be read.
  final error = ValueNotifier<bool>(false);

  Future<void> load({int? knownDurationMs}) => _loading ??= _load(knownDurationMs);

  Future<void> _load(int? knownDurationMs) async {
    if (knownDurationMs != null && knownDurationMs > 0) duration.value = knownDurationMs;
    try {
      await _player.setFilePath(path);
      if (speed.value != 1) await _player.setSpeed(speed.value);
      _loaded = true;
    } catch (_) {
      // Also thrown when the screen closes while the file is loading.
      if (!_disposed) error.value = true;
    }
  }

  /// Play tapped while the file is still loading waits for it: the tap used
  /// to be lost.
  Future<bool> _ready() async {
    await _loading;
    return _loaded && !_disposed;
  }

  Future<void> toggle() async {
    if (!await _ready()) return;
    _player.playing ? await _player.pause() : unawaited(_player.play());
  }

  Future<void> seekMs(int ms, {bool play = false}) async {
    if (!await _ready()) return;
    final to = _within(ms);
    position.value = to;
    await _player.seek(Duration(milliseconds: to));
    if (play && !_disposed && !_player.playing) unawaited(_player.play());
  }

  int _within(int ms) {
    final end = duration.value;
    return ms < 0 ? 0 : (end > 0 && ms > end ? end : ms);
  }

  /// The finger is moving along the waveform: only the picture follows it.
  /// Every step used to be a seek of the player, which stuttered behind and
  /// pulled the position back.
  void scrubTo(int ms) {
    _scrubbing = true;
    position.value = _within(ms);
  }

  /// The finger let go: the player goes there, once.
  Future<void> endScrub() async {
    if (!_scrubbing) return;
    try {
      await seekMs(position.value);
    } finally {
      _scrubbing = false;
    }
  }

  Future<void> skip(int deltaMs) => seekMs(position.value + deltaMs);

  Future<void> cycleSpeed() async {
    const steps = [1.0, 1.25, 1.5, 2.0, 0.75];
    final next = steps[(steps.indexOf(speed.value) + 1) % steps.length];
    speed.value = next;
    onSpeed?.call(next);
    await _player.setSpeed(next);
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final s in _subs) {
      await s.cancel();
    }
    await _player.dispose();
    position.dispose();
    duration.dispose();
    playing.dispose();
    speed.dispose();
    error.dispose();
  }
}
