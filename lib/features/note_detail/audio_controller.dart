import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// Thin wrapper over just_audio that exposes ValueListenables, so only the
/// widgets that show time rebuild on every position tick.
class NoteAudio {
  NoteAudio(this.path) {
    _subs.addAll([
      _player.positionStream.listen((p) => position.value = p.inMilliseconds),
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
  final _player = AudioPlayer();
  final _subs = <StreamSubscription<Object?>>[];
  bool _loaded = false;

  final position = ValueNotifier<int>(0);
  final duration = ValueNotifier<int>(0);
  final playing = ValueNotifier<bool>(false);
  final speed = ValueNotifier<double>(1);
  final error = ValueNotifier<bool>(false);

  Future<void> load({int? knownDurationMs}) async {
    if (knownDurationMs != null && knownDurationMs > 0) duration.value = knownDurationMs;
    try {
      await _player.setFilePath(path);
      _loaded = true;
    } catch (_) {
      error.value = true;
    }
  }

  Future<void> toggle() async {
    if (!_loaded) return;
    _player.playing ? await _player.pause() : unawaited(_player.play());
  }

  Future<void> seekMs(int ms, {bool play = false}) async {
    if (!_loaded) return;
    final clamped = ms.clamp(0, duration.value == 0 ? ms : duration.value);
    position.value = clamped;
    await _player.seek(Duration(milliseconds: clamped));
    if (play && !_player.playing) unawaited(_player.play());
  }

  Future<void> skip(int deltaMs) => seekMs(position.value + deltaMs);

  Future<void> cycleSpeed() async {
    const steps = [1.0, 1.25, 1.5, 2.0, 0.75];
    final next = steps[(steps.indexOf(speed.value) + 1) % steps.length];
    speed.value = next;
    await _player.setSpeed(next);
  }

  Future<void> dispose() async {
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
