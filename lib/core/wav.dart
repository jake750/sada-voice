import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Where the samples of a PCM WAV file are and how they are laid out.
class WavInfo {
  const WavInfo({
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.dataOffset,
    required this.dataBytes,
  });

  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final int dataOffset;
  final int dataBytes;

  int get bytesPerSecond => sampleRate * channels * bitsPerSample ~/ 8;
  Duration get duration => Duration(microseconds: bytesPerSecond == 0 ? 0 : dataBytes * 1000000 ~/ bytesPerSecond);
}

/// The 16 kHz mono 16-bit layout every Sada recording uses.
const sadaWavRate = 16000;
const wavHeaderBytes = 44;

/// Reads the RIFF chunks of [head] (the first bytes of a file of [fileLength]
/// bytes). Returns null when it is not usable 16-bit PCM, for example the
/// zeroed header of a recording that was cut off.
WavInfo? parseWav(Uint8List head, int fileLength) {
  if (head.length < 12) return null;
  final b = ByteData.sublistView(head);
  String tag(int at) => String.fromCharCodes(head.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  int? rate, channels, bits;
  var at = 12;
  while (at + 8 <= head.length) {
    final id = tag(at);
    final size = b.getUint32(at + 4, Endian.little);
    final body = at + 8;
    if (id == 'fmt ' && body + 16 <= head.length) {
      if (b.getUint16(body, Endian.little) != 1) return null; // PCM only
      channels = b.getUint16(body + 2, Endian.little);
      rate = b.getUint32(body + 4, Endian.little);
      bits = b.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      if (rate == null || channels == null || bits != 16 || rate == 0 || channels == 0) return null;
      // A size of 0 or past the end means the header was never finished.
      final available = fileLength - body;
      if (size == 0 || size > available) return null;
      return WavInfo(sampleRate: rate, channels: channels, bitsPerSample: bits!, dataOffset: body, dataBytes: size);
    }
    at = body + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

/// A 44-byte header for [dataBytes] of 16-bit PCM.
Uint8List wavHeader(int dataBytes, {int sampleRate = sadaWavRate, int channels = 1}) {
  final b = ByteData(wavHeaderBytes);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + dataBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, channels, Endian.little);
  b.setUint32(24, sampleRate, Endian.little);
  b.setUint32(28, sampleRate * channels * 2, Endian.little);
  b.setUint16(32, channels * 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  b.setUint32(40, dataBytes, Endian.little);
  return b.buffer.asUint8List();
}

/// The Android recorder skips the first 44 bytes and writes the header only
/// when it stops, so a recording cut off by a crash or a kill starts with
/// zeros that no player or decoder accepts. This writes the header from the
/// file length. Returns the audio's duration, or null if the file holds no
/// audio at all.
Future<Duration?> repairWav(File file) async {
  if (!await file.exists()) return null;
  final length = await file.length();
  final raf = await file.open(mode: FileMode.append);
  try {
    await raf.setPosition(0);
    final head = await raf.read(length < 4096 ? length : 4096);
    final ok = parseWav(head, length);
    if (ok != null) return ok.duration;
    if (length <= wavHeaderBytes) return null;
    var data = length - wavHeaderBytes;
    if (data.isOdd) data--; // a half-written sample
    await raf.setPosition(0);
    await raf.writeFrom(wavHeader(data));
    await raf.flush();
    return Duration(microseconds: data * 1000000 ~/ (sadaWavRate * 2));
  } finally {
    await raf.close();
  }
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

/// The [n] preview bars of a recording, read from the file itself, for a
/// take whose live levels are gone (the app was killed while recording).
/// Only a few short windows per bar are read, so an hour takes no longer
/// than a minute. Empty when the file is not usable.
Future<List<double>> wavPeaks(File file, {int n = 48, int windowsPerBar = 8}) async {
  if (!await file.exists()) return const [];
  final length = await file.length();
  final raf = await file.open();
  try {
    final info = parseWav(await raf.read(length < 4096 ? length : 4096), length);
    if (info == null) return const [];
    final frameBytes = info.channels * 2;
    final frames = info.dataBytes ~/ frameBytes;
    if (frames == 0) return const [];
    final window = info.sampleRate ~/ 20; // 50 ms
    final out = <double>[];
    for (var bar = 0; bar < n; bar++) {
      final from = frames * bar ~/ n;
      final to = frames * (bar + 1) ~/ n;
      var peak = 0;
      for (var w = 0; w < windowsPerBar; w++) {
        final at = from + (to - from) * w ~/ windowsPerBar;
        final count = math.min(window, to - at);
        if (count <= 0) continue;
        await raf.setPosition(info.dataOffset + at * frameBytes);
        final samples = ByteData.sublistView(await raf.read(count * frameBytes));
        for (var i = 0; i + 1 < samples.lengthInBytes; i += 2) {
          peak = math.max(peak, samples.getInt16(i, Endian.little).abs());
        }
      }
      out.add(peak == 0 ? 0.0 : levelFromDb(20 * math.log(peak / 32768) / math.ln10));
    }
    return out;
  } finally {
    await raf.close();
  }
}

/// Reads 16-bit PCM from [file] in pieces of about [seconds], as floats in
/// -1..1, mixing channels down to mono. A long note is never held whole.
Stream<Float32List> readPcmChunks(File file, WavInfo info, {double seconds = 4}) async* {
  final frameBytes = info.channels * 2;
  final chunkBytes = (info.sampleRate * seconds).round() * frameBytes;
  final raf = await file.open();
  try {
    var pos = info.dataOffset;
    final end = info.dataOffset + info.dataBytes;
    while (pos < end) {
      await raf.setPosition(pos);
      var want = end - pos < chunkBytes ? end - pos : chunkBytes;
      want -= want % frameBytes;
      if (want <= 0) break;
      final bytes = await raf.read(want);
      if (bytes.isEmpty) break;
      pos += bytes.length;
      yield pcm16ToFloat(bytes, info.channels);
    }
  } finally {
    await raf.close();
  }
}

/// [parseWav] for a file, for code that can't await (the speech isolate).
WavInfo? readWavInfoSync(String path) {
  final raf = File(path).openSync();
  try {
    final length = raf.lengthSync();
    return parseWav(raf.readSync(length < 4096 ? length : 4096), length);
  } finally {
    raf.closeSync();
  }
}

/// [readPcmChunks] for code that can't await (the speech isolate).
Iterable<Float32List> readPcmChunksSync(String path, WavInfo info, {double seconds = 4}) sync* {
  final frameBytes = info.channels * 2;
  final chunkBytes = (info.sampleRate * seconds).round() * frameBytes;
  final raf = File(path).openSync();
  try {
    var pos = info.dataOffset;
    final end = info.dataOffset + info.dataBytes;
    while (pos < end) {
      raf.setPositionSync(pos);
      var want = end - pos < chunkBytes ? end - pos : chunkBytes;
      want -= want % frameBytes;
      if (want <= 0) break;
      final bytes = raf.readSync(want);
      if (bytes.isEmpty) break;
      pos += bytes.length;
      yield pcm16ToFloat(bytes, info.channels);
    }
  } finally {
    raf.closeSync();
  }
}

/// Little-endian 16-bit PCM to mono floats.
Float32List pcm16ToFloat(Uint8List bytes, int channels) {
  final b = ByteData.sublistView(bytes);
  final frames = bytes.length ~/ (2 * channels);
  final out = Float32List(frames);
  for (var i = 0; i < frames; i++) {
    var sum = 0;
    for (var c = 0; c < channels; c++) {
      sum += b.getInt16((i * channels + c) * 2, Endian.little);
    }
    out[i] = sum / channels / 32768.0;
  }
  return out;
}
