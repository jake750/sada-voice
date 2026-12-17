import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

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

/// Downloads model files with resume (HTTP Range on `.part` files), verifies
/// SHA-256 off the UI isolate, and only then moves them into place.
///
/// A `<file>.sha256` sidecar records a verified hash so we never re-hash a
/// 1 GB file on every launch.
class ModelStore {
  ModelStore(this.dir, {Dio? dio, this.stallTimeout = const Duration(seconds: 30)})
      : _dio = dio ?? Dio(BaseOptions(followRedirects: true, maxRedirects: 8, connectTimeout: const Duration(seconds: 20)));

  /// A connection that sends nothing for this long is dropped, so a silent
  /// network can't freeze a download; the caller resumes from the `.part`.
  final Duration stallTimeout;

  final Directory dir;
  final Dio _dio;

  String pathOf(ModelFile f) => p.join(dir.path, f.name);

  Future<bool> isFileReady(ModelFile f) async {
    final file = File(pathOf(f));
    final mark = File('${file.path}.sha256');
    if (!await file.exists() || !await mark.exists()) return false;
    return (await mark.readAsString()).trim() == f.sha256 && await file.length() == f.bytes;
  }

  Future<bool> isInstalled(ModelSpec spec) async {
    for (final f in spec.files) {
      if (!await isFileReady(f)) return false;
    }
    return true;
  }

  /// Bytes already on disk for [spec] (finished files + partial downloads).
  /// A download was started and not finished (a `.part` file is left).
  /// Complete files shared with another model don't count.
  Future<bool> hasPartial(ModelSpec spec) async {
    for (final f in spec.files) {
      if (await File('${pathOf(f)}.part').exists()) return true;
    }
    return false;
  }

  Future<int> bytesOnDisk(ModelSpec spec) async {
    var n = 0;
    for (final f in spec.files) {
      if (await isFileReady(f)) {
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
    var doneBefore = 0;
    for (final f in spec.files) {
      if (await isFileReady(f)) {
        doneBefore += f.bytes;
        continue;
      }
      await _downloadFile(f, cancel, (got) => onProgress(DownloadProgress(doneBefore + got, total)));
      onProgress(DownloadProgress(doneBefore + f.bytes, total, verifying: true));
      final hash = await sha256OfFile('${pathOf(f)}.part');
      if (hash != f.sha256) {
        await File('${pathOf(f)}.part').delete();
        throw ChecksumMismatch(f.name);
      }
      await File('${pathOf(f)}.part').rename(pathOf(f));
      await File('${pathOf(f)}.sha256').writeAsString(hash);
      doneBefore += f.bytes;
    }
    onProgress(DownloadProgress(total, total));
  }

  Future<void> _downloadFile(ModelFile f, CancelToken? cancel, void Function(int) onBytes) async {
    final part = File('${pathOf(f)}.part');
    var have = await part.exists() ? await part.length() : 0;
    if (have > f.bytes) {
      await part.delete();
      have = 0;
    }
    if (have == f.bytes) return;

    final Response<ResponseBody> res;
    try {
      res = await _dio.get<ResponseBody>(
        f.url,
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          headers: {if (have > 0) HttpHeaders.rangeHeader: 'bytes=$have-'},
          validateStatus: (s) => s != null && (s == 200 || s == 206 || s == 416),
        ),
      );
    } on DioException {
      rethrow;
    }

    if (res.statusCode == 416) return; // Already complete; the hash decides.
    if (res.statusCode == 200 && have > 0) {
      have = 0; // Server ignored Range: start over.
    }
    final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
    var got = have;
    onBytes(got);
    try {
      await for (final chunk in res.data!.stream.timeout(stallTimeout)) {
        sink.add(chunk);
        got += chunk.length;
        onBytes(got);
      }
    } finally {
      await sink.flush();
      await sink.close();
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
