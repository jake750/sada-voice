import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import '../../core/wav.dart';
import '../../domain/note.dart';
import 'transcript_timing.dart';

class SttResult {
  const SttResult({required this.language, required this.segments});
  final String? language;
  final List<TranscriptSegment> segments;
}

/// Thrown by [SpeechToText.transcribe] when its `cancelled` future completes.
class TranscriptionCancelled implements Exception {
  const TranscriptionCancelled();
}

/// Speech to text, behind an interface so tests and previews use fakes.
abstract interface class SpeechToText {
  /// When [cancelled] completes, the work stops and this throws
  /// [TranscriptionCancelled] (the note was deleted).
  Future<SttResult> transcribe(
    String wavPath, {
    String? language,
    Future<void>? cancelled,
    void Function(double progress)? onProgress,
  });
}

class WhisperFiles {
  const WhisperFiles({required this.encoder, required this.decoder, required this.tokens, required this.vad});
  final String encoder;
  final String decoder;
  final String tokens;
  final String vad;
}

/// Whisper (int8 ONNX) through sherpa-onnx, with Silero VAD chunking.
///
/// Runs in a background isolate so the UI keeps 60 fps while decoding.
class SherpaWhisperStt implements SpeechToText {
  SherpaWhisperStt(this.files, {this.threads = 4});

  final WhisperFiles files;
  final int threads;

  @override
  Future<SttResult> transcribe(String wavPath, {String? language, Future<void>? cancelled, void Function(double)? onProgress}) async {
    final port = ReceivePort();
    final done = Completer<SttResult>();
    // Killing the isolate (in finally) frees the model's memory at once.
    unawaited(cancelled?.then((_) {
      if (!done.isCompleted) done.completeError(const TranscriptionCancelled());
    }));
    final iso = await Isolate.spawn(
      _run,
      _Job(port.sendPort, files, wavPath, language ?? '', threads),
      errorsAreFatal: true,
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    port.listen((msg) {
      if (msg is double) {
        onProgress?.call(msg);
      } else if (msg is _Out && !done.isCompleted) {
        done.complete(SttResult(
          language: msg.lang.isEmpty ? (language?.isEmpty ?? true ? null : language) : msg.lang,
          segments: [
            for (final c in msg.chunks)
              TranscriptSegment(startMs: c.$1, endMs: c.$2, text: c.$3, words: spreadWords(c.$3, c.$1, c.$2)),
          ],
        ));
      } else if (msg is List && !done.isCompleted) {
        done.completeError(StateError('Transcription failed: ${msg.first}'));
      } else if (msg == null && !done.isCompleted) {
        done.completeError(StateError('Transcription stopped unexpectedly'));
      }
    });
    try {
      return await done.future;
    } finally {
      port.close();
      iso.kill(priority: Isolate.immediate);
    }
  }

  static void _run(_Job job) {
    so.initBindings();
    // Sada's own recordings are read a few seconds at a time, so an hour-long
    // note never sits in memory whole (as floats that was ~230 MB). Any other
    // WAV goes through sherpa's reader.
    final info = readWavInfoSync(job.wav);
    final int rate;
    final int total;
    final Iterable<Float32List> pieces;
    if (info != null && info.sampleRate == sadaWavRate) {
      rate = info.sampleRate;
      total = info.dataBytes ~/ (2 * info.channels);
      pieces = readPcmChunksSync(job.wav, info);
    } else {
      final wave = so.readWave(job.wav);
      rate = wave.sampleRate;
      total = wave.samples.length;
      pieces = [wave.samples];
    }

    final vad = so.VoiceActivityDetector(
      config: so.VadModelConfig(
        sileroVad: so.SileroVadModelConfig(
          model: job.files.vad,
          threshold: 0.45,
          minSilenceDuration: 0.45,
          minSpeechDuration: 0.2,
          maxSpeechDuration: 20,
        ),
        sampleRate: rate,
        numThreads: 1,
        debug: false,
      ),
      bufferSizeInSeconds: 60,
    );
    so.OfflineRecognizer recognizerFor(String language) => so.OfflineRecognizer(
          so.OfflineRecognizerConfig(
            model: so.OfflineModelConfig(
              whisper: so.OfflineWhisperModelConfig(
                encoder: job.files.encoder,
                decoder: job.files.decoder,
                language: language,
                task: 'transcribe',
              ),
              tokens: job.files.tokens,
              modelType: 'whisper',
              numThreads: job.threads,
              debug: false,
            ),
          ),
        );

    var language = job.language;
    var recognizer = recognizerFor(language);
    final chunks = <(int, int, String)>[];

    void drain() {
      while (!vad.isEmpty()) {
        final seg = vad.front();
        vad.pop();
        var detected = '';
        final text = _decode(recognizer, seg.samples, rate, (l) => detected = l);
        if (text.isEmpty) continue;
        final s = (seg.start * 1000 / rate).round();
        chunks.add((s, s + (seg.samples.length * 1000 / rate).round(), text));
        // Pin the language of the first words. Left on auto, Whisper guesses
        // again for every phrase, and one wrong guess turns a line of Arabic
        // into an English "translation" in the middle of the note.
        if (language.isEmpty && detected.isNotEmpty) {
          language = detected;
          recognizer.free();
          recognizer = recognizerFor(language);
        }
      }
    }

    // Very short notes can slip under the VAD; they are kept to decode whole.
    final short = total < rate * 28 ? Float32List(total) : null;
    const window = 512;
    var carry = Float32List(0);
    var done = 0;
    var lastReport = -1.0;
    for (final piece in pieces) {
      if (short != null) {
        final n = piece.length < total - done ? piece.length : total - done;
        short.setRange(done, done + n, piece);
      }
      final buf = carry.isEmpty ? piece : (Float32List(carry.length + piece.length)..setAll(0, carry)..setAll(carry.length, piece));
      var i = 0;
      for (; i + window <= buf.length; i += window) {
        vad.acceptWaveform(Float32List.sublistView(buf, i, i + window));
        drain();
      }
      carry = Float32List.fromList(Float32List.sublistView(buf, i));
      done += piece.length;
      final p = total == 0 ? 1.0 : done / total;
      if (p - lastReport > .02) {
        job.out.send(p);
        lastReport = p;
      }
    }
    vad.flush();
    drain();

    // Only when there is sound at all: Whisper invents text for silence.
    if (chunks.isEmpty && short != null && hasAudibleSound(short, rate)) {
      final text = _decode(recognizer, short, rate, (l) => language = language.isEmpty ? l : language);
      if (text.isNotEmpty) chunks.add((0, (total * 1000 / rate).round(), text));
    }

    vad.free();
    recognizer.free();
    job.out.send(1.0);
    job.out.send(_Out(language, chunks));
  }

  /// Decodes one stretch of speech; [onLang] gets the language Whisper heard
  /// ("en", "ar"), without its <|…|> markers.
  static String _decode(so.OfflineRecognizer r, Float32List s, int rate, void Function(String) onLang) {
    final stream = r.createStream();
    stream.acceptWaveform(samples: s, sampleRate: rate);
    r.decode(stream);
    final res = r.getResult(stream);
    stream.free();
    final lang = res.lang.replaceAll(RegExp(r'[<>|]'), '');
    if (lang.isNotEmpty) onLang(lang);
    return cleanWhisperText(res.text);
  }
}

/// Strips Whisper's habits: bracketed sound tags, repeated filler lines.
String cleanWhisperText(String raw) {
  var t = raw.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*(music|موسيقى)[^)]*\)', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Hallucinated sign-offs on silence.
  const junk = ['Thank you.', 'Thanks for watching!', 'شكرا لكم', 'ترجمة نانسي قنقر'];
  if (junk.contains(t)) return '';
  // Output with no letters at all ("1/2\"", "...") is noise, not speech.
  if (!RegExp(r'\p{L}', unicode: true).hasMatch(t)) return '';
  return t;
}

/// True when some 30 ms window is louder than a quiet room (RMS > 0.02).
bool hasAudibleSound(Float32List samples, int rate, {double threshold = .02}) {
  final w = (rate * .03).round();
  for (var i = 0; i + w <= samples.length; i += w) {
    var sum = 0.0;
    for (var j = i; j < i + w; j++) {
      sum += samples[j] * samples[j];
    }
    if (sum / w > threshold * threshold) return true;
  }
  return false;
}

class _Job {
  _Job(this.out, this.files, this.wav, this.language, this.threads);
  final SendPort out;
  final WhisperFiles files;
  final String wav;
  final String language;
  final int threads;
}

class _Out {
  _Out(this.lang, this.chunks);
  final String lang;
  final List<(int, int, String)> chunks;
}
