import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada/features/ai/speech_to_text.dart';

/// Without model files or a native library, the isolate itself still starts,
/// fails and goes: enough to check that notes take turns and never get stuck.
void main() {
  SherpaWhisperStt stt() =>
      SherpaWhisperStt(const WhisperFiles(encoder: 'none', decoder: 'none', tokens: 'none', vad: 'none'), threads: 1);

  test('a failed transcription lets the next one start', () async {
    for (var i = 0; i < 2; i++) {
      await expectLater(stt().transcribe('missing.wav'), throwsA(isA<StateError>()));
    }
  });

  test('a cancelled one answers at once, also while it waits its turn', () async {
    final cancel = Completer<void>();
    final first = stt().transcribe('missing.wav');
    final second = stt().transcribe('missing.wav', cancelled: cancel.future);
    cancel.complete();
    await expectLater(second, throwsA(isA<TranscriptionCancelled>()));
    await expectLater(first, throwsA(isA<StateError>()));
    await expectLater(stt().transcribe('missing.wav'), throwsA(isA<StateError>()));
  });
}
