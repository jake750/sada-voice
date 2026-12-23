import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import 'model_catalog.dart';
import 'model_store.dart';

enum ModelPhase { absent, paused, downloading, verifying, installed, failed }

@immutable
class ModelState {
  const ModelState(this.phase, {this.received = 0, this.total = 0, this.bytesPerSecond = 0, this.error});
  final ModelPhase phase;
  final int received;
  final int total;
  final double bytesPerSecond;
  final String? error;

  double get fraction => total == 0 ? 0 : (received / total).clamp(0, 1);
  bool get installed => phase == ModelPhase.installed;
  bool get active => phase == ModelPhase.downloading || phase == ModelPhase.verifying;

  Duration? get eta {
    if (bytesPerSecond < 1) return null;
    return Duration(seconds: ((total - received) / bytesPerSecond).round());
  }
}

/// Download / pause / resume / delete for every model, with live progress.
class ModelManager extends Notifier<Map<String, ModelState>> {
  final _cancels = <String, CancelToken>{};

  /// Downloads going on, so a delete can wait for its own to let go.
  final _jobs = <String, Future<void>>{};

  ModelStore get _store => ref.read(modelStoreProvider);

  /// Done once the models on this phone are known: until then every one of
  /// them counts as absent.
  Future<void> get ready => _ready;
  Future<void> _ready = Future.value();

  @override
  Map<String, ModelState> build() {
    // refresh() reads `state`, which only exists once build() has returned.
    _ready = Future.microtask(refresh).catchError((Object e) => debugPrint('could not read the models folder: $e'));
    return {for (final m in modelCatalog) m.id: ModelState(ModelPhase.absent, total: m.bytes)};
  }

  Future<void> refresh() async {
    final before = state;
    final found = await Future.wait([
      for (final m in modelCatalog) _onDisk(m).then((s) => (m.id, s)),
    ]);
    if (!ref.mounted) return;
    // A download that started, or ended, while the disk was being read knows
    // better.
    state = {
      for (final (id, s) in found) id: identical(state[id], before[id]) ? s : state[id]!,
    };
  }

  Future<ModelState> _onDisk(ModelSpec m) async {
    if (await _store.isInstalled(m)) return ModelState(ModelPhase.installed, received: m.bytes, total: m.bytes);
    if (await _store.hasPartial(m)) return ModelState(ModelPhase.paused, received: await _store.bytesOnDisk(m), total: m.bytes);
    return ModelState(ModelPhase.absent, total: m.bytes);
  }

  bool isInstalled(String id) => state[id]?.installed ?? false;

  Future<void> download(String id) => _jobs[id] ??= _download(id).whenComplete(() {
        // Not returned: whenComplete would wait for it, and it is this very job.
        unawaited(_jobs.remove(id));
      });

  Future<void> _download(String id) async {
    final spec = modelById(id);
    final cancel = CancelToken();
    _cancels[id] = cancel;
    final sw = Stopwatch()..start();
    var lastBytes = state[id]?.received ?? 0;
    var lastMs = 0;
    var speed = 0.0;
    void onProgress(DownloadProgress p) {
      final ms = sw.elapsedMilliseconds;
      if (ms - lastMs >= 500) {
        final inst = (p.received - lastBytes) * 1000 / (ms - lastMs);
        // A server that starts over sends the count back; that isn't a speed.
        if (inst >= 0) speed = speed == 0 ? inst : speed * .7 + inst * .3; // smoothed, so the ETA doesn't jump
        lastBytes = p.received;
        lastMs = ms;
      } else if (!p.verifying && p.received != p.total) {
        return; // throttle UI updates to ~2/s
      }
      _set(
        id,
        ModelState(
          p.verifying ? ModelPhase.verifying : ModelPhase.downloading,
          received: p.received,
          total: p.total,
          bytesPerSecond: speed,
        ),
      );
    }

    _set(id, ModelState(ModelPhase.downloading, received: lastBytes, total: spec.bytes));
    ModelState end;
    try {
      // A dropped or silent connection retries a few times, resuming each time.
      for (var attempt = 0;; attempt++) {
        try {
          await _store.download(spec, cancel: cancel, onProgress: onProgress);
          break;
        } on Object catch (e) {
          final retryable = e is TimeoutException || (e is DioException && !CancelToken.isCancel(e));
          if (!retryable || attempt >= 3 || cancel.isCancelled) rethrow;
          // Pause answers at once, not after the wait.
          await Future.any<Object?>([Future<void>.delayed(Duration(seconds: 2 * (attempt + 1))), cancel.whenCancel]);
          if (cancel.isCancelled) rethrow;
        }
      }
      // enginesProvider follows the installed set on its own.
      end = ModelState(ModelPhase.installed, received: spec.bytes, total: spec.bytes);
    } catch (e) {
      final onDisk = await _store.bytesOnDisk(spec);
      final error = switch (e) {
        // Paused between two tries, or while the file was being checked: that
        // is a pause too, not a network error.
        _ when cancel.isCancelled => null,
        NotEnoughSpace() => 'space',
        ChecksumMismatch() => 'checksum',
        DioException() || TimeoutException() => 'network',
        _ => 'storage',
      };
      end = ModelState(
        error == null ? ModelPhase.paused : ModelPhase.failed,
        received: onDisk,
        total: spec.bytes,
        error: error,
      );
    } finally {
      _cancels.remove(id);
    }
    _set(id, end);
  }

  void pause(String id) => _cancels[id]?.cancel('paused');

  Future<void> delete(String id) async {
    pause(id);
    // Its last bytes were still being written while the files were deleted,
    // and part of the download came back.
    await _jobs[id];
    final spec = modelById(id);
    // Shared files (the VAD) stay while another model uses them, or is
    // downloading them.
    final keep = <String>{
      for (final other in modelCatalog)
        if (other.id != id && (isInstalled(other.id) || _jobs.containsKey(other.id))) ...other.files.map((f) => f.name),
    };
    await _store.remove(spec, keep: keep);
    _set(id, await _onDisk(spec));
  }

  void _set(String id, ModelState s) {
    if (ref.mounted) state = {...state, id: s};
  }
}
