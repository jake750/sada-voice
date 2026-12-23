import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../../core/device.dart';
import 'model_catalog.dart';

class DownloadProgress {
  const DownloadProgress(this.received, this.total, {this.verifying = false});
  final int received;
  final int total;
  final bool verifying;
  double get fraction => total == 0 ? 0 : (received / total).clamp(0, 1);
}

class ChecksumMismatch implements Exception {
  ChecksumMismatch(this.file);
  final String file;
  @override
  String toString() => 'Checksum mismatch for $file';
}

/// The phone doesn't have room for the rest of the download.
class NotEnoughSpace implements Exception {
  NotEnoughSpace(this.needed, this.free);
  final int needed;
  final int free;
  @override
  String toString() => 'Need $needed bytes, $free free';
}

/// Downloads model files with resume (HTTP Range on `.part` files), verifies
/// SHA-256 off the UI isolate, and only then moves them into place.
///
/// A `<file>.sha256` sidecar records a verified hash so we never re-hash a
/// 1 GB file on every launch. A file several models share (the VAD) is
/// downloaded once even when two of those models download at the same time.
class ModelStore {
  ModelStore(
    this.dir, {
    Dio? dio,
    this.stallTimeout = const Duration(seconds: 30),
    Future<int?> Function(String path)? freeSpace,
  })  : _dio = dio ?? Dio(BaseOptions(followRedirects: true, maxRedirects: 8, connectTimeout: const Duration(seconds: 20))),
        _freeSpace = freeSpace ?? DeviceInfo.freeBytes;

  /// A connection that sends nothing for this long is dropped, so a silent
  /// network can't freeze a download; the caller resumes from the `.part`.
  final Duration stallTimeout;

  final Directory dir;
  final Dio _dio;
  final Future<int?> Function(String path) _freeSpace;

  /// Files being downloaded right now, by name.
  final _inFlight = <String, Future<void>>{};

  String pathOf(ModelFile f) => p.join(dir.path, f.name);

  Future<bool> isFileReady(ModelFile f) async {
    final file = File(pathOf(f));
    final mark = File('${file.path}.sha256');
    if (!await mark.exists() || !await file.exists()) return false;
    return (await mark.readAsString()).trim() == f.sha256 && await file.length() == f.bytes;
  }

  /// A whole file without its mark: the app was closed between moving it into
  /// place and marking it. It is checked again instead of downloaded again.
  Future<bool> _adopt(ModelFile f) async {
    final file = File(pathOf(f));
    if (!await _unmarked(file, f)) return false;
    if (await sha256OfFile(file.path) != f.sha256) {
      await file.delete();
      return false;
    }
    await File('${file.path}.sha256').writeAsString(f.sha256);
    return true;
  }

  Future<bool> _unmarked(File file, ModelFile f) async => await file.exists() && await file.length() == f.bytes;

  Future<bool> isInstalled(ModelSpec spec) async {
    for (final f in spec.files) {
      if (!await isFileReady(f)) return false;
    }
    return true;
  }

  /// A download was started and not finished (a `.part` file is left).
  Future<bool> hasPartial(ModelSpec spec) async {
    for (final f in spec.files) {
      if (await File('${pathOf(f)}.part').exists()) return true;
    }
    return false;
  }

  /// Bytes already on disk for [spec] (finished files + partial downloads).
  Future<int> bytesOnDisk(ModelSpec spec) async {
    var n = 0;
    for (final f in spec.files) {
      if (await isFileReady(f) || await _unmarked(File(pathOf(f)), f)) {
        n += f.bytes;
      } else {
        final part = File('${pathOf(f)}.part');
        if (await part.exists()) n += await part.length();
      }
    }
    return n;
  }

  Future<void> download(
    ModelSpec spec, {
    required void Function(DownloadProgress) onProgress,
    CancelToken? cancel,
  }) async {
    await dir.create(recursive: true);
    final total = spec.bytes;

    // Check for room before writing anything, with 10 % to spare: a phone
    // that fills up mid-download fails in worse places than this one.
    final missing = total - await bytesOnDisk(spec);
    final free = await _freeSpace(dir.path);
    if (free != null && free < missing * 1.1) throw NotEnoughSpace((missing * 1.1).round(), free);

    var doneBefore = 0;
    for (final f in spec.files) {
      // Another model may be fetching this same file: wait for it, then
      // take it over if it stopped short (it was paused or failed).
      for (var other = _inFlight[f.name]; other != null; other = _inFlight[f.name]) {
        try {
          await other;
        } catch (_) {}
      }
      // No await between the check above and claiming the file here.
      final job = _ensure(f, cancel, doneBefore, total, onProgress);
      _inFlight[f.name] = job;
      try {
        await job;
      } finally {
        if (identical(_inFlight[f.name], job)) _inFlight.remove(f.name);
      }
      doneBefore += f.bytes;
    }
    onProgress(DownloadProgress(total, total));
  }

  Future<void> _ensure(ModelFile f, CancelToken? cancel, int doneBefore, int total, void Function(DownloadProgress) onProgress) async {
    if (await isFileReady(f) || await _adopt(f)) return;
    await _fetch(f, cancel, doneBefore, total, onProgress);
  }

  /// Downloads and verifies one file, from its URL and then its mirrors: a
  /// mirror is tried when a source answers with an error (gone, refused,
  /// down) or sends bytes that don't match the hash.
  Future<void> _fetch(ModelFile f, CancelToken? cancel, int doneBefore, int total, void Function(DownloadProgress) onProgress) async {
    final part = File('${pathOf(f)}.part');
    final sources = [f.url, ...f.mirrors];
    for (var i = 0; i < sources.length; i++) {
      final last = i == sources.length - 1;
      try {
        await _downloadFile(f, sources[i], cancel, (got) => onProgress(DownloadProgress(doneBefore + got, total)));
      } on DioException catch (e) {
        if (e.type != DioExceptionType.badResponse || last) rethrow;
        continue;
      }
      onProgress(DownloadProgress(doneBefore + f.bytes, total, verifying: true));
      final hash = await sha256OfFile(part.path);
      if (hash == f.sha256) {
        await part.rename(pathOf(f));
        await File('${pathOf(f)}.sha256').writeAsString(hash);
        return;
      }
      await part.delete();
      if (last) throw ChecksumMismatch(f.name);
    }
  }

  Future<void> _downloadFile(ModelFile f, String url, CancelToken? cancel, void Function(int) onBytes) async {
    final part = File('${pathOf(f)}.part');
    var have = await part.exists() ? await part.length() : 0;
    if (have > f.bytes) {
      await part.delete();
      have = 0;
    }
    if (have == f.bytes) return;

    final res = await _dio.get<ResponseBody>(
      url,
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.stream,
        headers: {if (have > 0) HttpHeaders.rangeHeader: 'bytes=$have-'},
        validateStatus: (s) => s != null && (s == 200 || s == 206 || s == 416),
      ),
    );

    if (res.statusCode == 416) return; // Already complete; the hash decides.
    if (res.statusCode == 200 && have > 0) {
      have = 0; // Server ignored Range: start over.
    }
    // Each piece is on disk before the next one is taken: with a sink, a
    // network faster than the storage piled the difference up in memory.
    final out = await part.open(mode: have > 0 ? FileMode.append : FileMode.write);
    var got = have;
    onBytes(got);
    try {
      await for (final chunk in res.data!.stream.timeout(stallTimeout)) {
        await out.writeFrom(chunk);
        got += chunk.length;
        // More than the file is long: not the file. The hash turns it away,
        // but there is no need to fill the phone first.
        if (got > f.bytes) break;
        onBytes(got);
      }
    } finally {
      await out.close();
    }
  }

  Future<void> remove(ModelSpec spec, {Set<String> keep = const {}}) async {
    for (final f in spec.files) {
      if (keep.contains(f.name)) continue;
      for (final suffix in ['', '.part', '.sha256']) {
        final file = File('${pathOf(f)}$suffix');
        if (await file.exists()) await file.delete();
      }
    }
  }
}

/// SHA-256 of a file, streamed in a background isolate.
Future<String> sha256OfFile(String path) => Isolate.run(() async {
      final out = _DigestSink();
      final input = sha256.startChunkedConversion(out);
      await for (final chunk in File(path).openRead()) {
        input.add(chunk);
      }
      input.close();
      return out.value.toString();
    });

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
