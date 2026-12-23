import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import '../../core/device.dart';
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
  SherpaWhisperStt(this.files, {int? threads}) : threads = threads ?? modelThreads();

  final WhisperFiles files;
  final int threads;

  /// Done when the last isolate has gone and its models are freed. A cancelled
  /// one still finishes the phrase it is on: the next note waits for it, so
  /// two copies of the model are never in memory together.
  static Future<void> _gone = Future.value();

  @override
  Future<SttResult> transcribe(String wavPath, {String? language, Future<void>? cancelled, void Function(double)? onProgress}) async {
    final port = ReceivePort();
    final done = Completer<SttResult>();
    // A cancel can come before anything waits on this.
    done.future.ignore();
    unawaited(cancelled?.then((_) {
      if (!done.isCompleted) done.completeError(const TranscriptionCancelled());
    }));
    // The isolate is asked to stop, not killed: the models live outside
    // Dart's memory, and a killed isolate never gets to free them. It stops
    // after the phrase it is on.
    SendPort? control;
    var over = false;
    final before = _gone;
    final gone = Completer<void>();
    _gone = gone.future;
    port.listen((msg) {
      if (msg is SendPort) {
        control = msg;
        if (over) msg.send(null);
      } else if (msg is double) {
        if (!over) onProgress?.call(msg);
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
      } else if (msg == null) {
        // The isolate is gone.
        port.close();
        gone.complete();
        if (!done.isCompleted) done.completeError(StateError('Transcription stopped unexpectedly'));
      }
    });
    await Future.any<void>([before, done.future.then((_) {}, onError: (_) {})]);
    // Cancelled while it waited.
    if (done.isCompleted) {
      port.close();
      unawaited(before.then((_) => gone.complete()));
      return done.future;
    }
    try {
      await Isolate.spawn(
        _run,
        _Job(port.sendPort, files, wavPath, language ?? '', threads),
        errorsAreFatal: true,
        onError: port.sendPort,
        onExit: port.sendPort,
      );
    } catch (_) {
      port.close();
      gone.complete();
      rethrow;
    }
    try {
      return await done.future;
    } finally {
      over = true;
      control?.send(null);
    }
  }

  static Future<void> _run(_Job job) async {
    final control = ReceivePort();
    var stop = false;
    control.listen((_) => stop = true);
    job.out.send(control.sendPort);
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
    var loadedFor = language;
    var recognizer = recognizerFor(language);
    final chunks = <(int, int, String)>[];

    void drain() {
      while (!vad.isEmpty()) {
        final seg = vad.front();
        vad.pop();
        // Pin the language of the first words. Left on auto, Whisper guesses
        // again for every phrase, and one wrong guess turns a line of Arabic
        // into an English "translation" in the middle of the note. The model
        // is loaded again for it only when a second phrase comes, so a note
        // of one phrase doesn't wait for it twice.
        if (loadedFor != language) {
          recognizer.free();
          recognizer = recognizerFor(language);
          loadedFor = language;
        }
        var detected = '';
        final text = _decode(recognizer, seg.samples, rate, (l) => detected = l);
        if (text.isEmpty) continue;
        final s = (seg.start * 1000 / rate).round();
        chunks.add((s, s + (seg.samples.length * 1000 / rate).round(), text));
        if (language.isEmpty) language = detected;
      }
    }

    // Very short notes can slip under the VAD; they are kept to decode whole.
    final short = total < rate * 28 ? Float32List(total) : null;
    const window = 512;
    var carry = Float32List(0);
    var done = 0;
    var lastReport = -1.0;
    for (final piece in pieces) {
      // Lets a request to stop come in.
      await Future<void>.delayed(Duration.zero);
      if (stop) break;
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
    if (!stop) {
      vad.flush();
      drain();
    }

    // Only when there is sound at all: Whisper invents text for silence.
    if (!stop && chunks.isEmpty && short != null && hasAudibleSound(short, rate)) {
      final text = _decode(recognizer, short, rate, (l) => language = language.isEmpty ? l : language);
      if (text.isNotEmpty) chunks.add((0, (total * 1000 / rate).round(), text));
    }

    vad.free();
    recognizer.free();
    // Open, this port would keep the isolate alive.
    control.close();
    if (stop) return;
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

final _soundTags = RegExp(r'\[[^\]]*\]|\([^)]*(music|موسيقى)[^)]*\)', caseSensitive: false);
final _spaces = RegExp(r'\s+');
final _letters = RegExp(r'\p{L}', unicode: true);
final _notWords = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);

/// Sign-offs Whisper invents on silence, compared without case, punctuation
/// or harakat: "Thank you" slipped through where "Thank you." didn't.
const _signOffs = {
  'thank you',
  'thanks for watching',
  'thank you for watching',
  'شكرا لكم',
  'شكرا للمشاهدة',
  'ترجمة نانسي قنقر',
  'اشتركوا في القناة',
};

/// Strips Whisper's habits: bracketed sound tags, invented sign-offs, and
/// the same words over and over.
String cleanWhisperText(String raw) {
  final t = raw.replaceAll(_soundTags, ' ').replaceAll(_spaces, ' ').trim();
  if (_signOffs.contains(t.toLowerCase().replaceAll(_notWords, '').trim())) return '';
  // Output with no letters at all ("1/2\"", "...") is noise, not speech.
  if (!_letters.hasMatch(t)) return '';
  return collapseLoops(t);
}

/// Whisper can get stuck and write the same few words over and over. A phrase
/// repeated in a row more than people do ("no, no, no") is kept once.
String collapseLoops(String text) {
  final w = text.split(' ');
  for (var n = 1; n <= 12; n++) {
    final limit = n == 1 ? 6 : (n <= 3 ? 4 : 3);
    bool repeats(int a, int b) {
      for (var k = 0; k < n; k++) {
        if (w[a + k] != w[b + k]) return false;
      }
      return true;
    }

    for (var i = 0; i + n * limit <= w.length; i++) {
      var times = 1;
      while (i + n * (times + 1) <= w.length && repeats(i, i + n * times)) {
        times++;
      }
      if (times >= limit) w.removeRange(i + n, i + n * times);
    }
  }
  return w.join(' ');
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
