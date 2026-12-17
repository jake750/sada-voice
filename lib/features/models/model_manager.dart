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

  ModelStore get _store => ref.read(modelStoreProvider);

  @override
  Map<String, ModelState> build() {
    // refresh() reads `state`, which only exists once build() has returned.
    unawaited(Future.microtask(refresh));
    return {for (final m in modelCatalog) m.id: ModelState(ModelPhase.absent, total: m.bytes)};
  }

  Future<void> refresh() async {
    final next = <String, ModelState>{};
    for (final m in modelCatalog) {
      final current = state[m.id];
      if (current != null && current.active) {
        next[m.id] = current;
        continue;
      }
      if (await _store.isInstalled(m)) {
        next[m.id] = ModelState(ModelPhase.installed, received: m.bytes, total: m.bytes);
      } else {
        final partial = await _store.hasPartial(m);
        next[m.id] = partial
            ? ModelState(ModelPhase.paused, received: await _store.bytesOnDisk(m), total: m.bytes)
            : ModelState(ModelPhase.absent, total: m.bytes);
      }
    }
    state = next;
  }

  bool isInstalled(String id) => state[id]?.installed ?? false;

  Future<void> download(String id) async {
    final spec = modelById(id);
    if (state[id]?.active ?? false) return;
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
        speed = speed == 0 ? inst : speed * .7 + inst * .3; // smoothed, so the ETA doesn't jump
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
    try {
      // A dropped or silent connection retries a few times, resuming each time.
      for (var attempt = 0;; attempt++) {
        try {
          await _store.download(spec, cancel: cancel, onProgress: onProgress);
          break;
        } on Object catch (e) {
          final retryable = e is TimeoutException || (e is DioException && !CancelToken.isCancel(e));
          if (!retryable || attempt >= 3 || cancel.isCancelled) rethrow;
          await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
          if (cancel.isCancelled) rethrow;
        }
      }
      // enginesProvider follows the installed set on its own.
      _set(id, ModelState(ModelPhase.installed, received: spec.bytes, total: spec.bytes));
    } on NotEnoughSpace {
      _set(id, ModelState(ModelPhase.failed, received: await _store.bytesOnDisk(spec), total: spec.bytes, error: 'space'));
    } on DioException catch (e) {
      final onDisk = await _store.bytesOnDisk(spec);
      if (CancelToken.isCancel(e)) {
        _set(id, ModelState(ModelPhase.paused, received: onDisk, total: spec.bytes));
      } else {
        _set(id, ModelState(ModelPhase.failed, received: onDisk, total: spec.bytes, error: 'network'));
      }
    } on TimeoutException {
      _set(id, ModelState(ModelPhase.failed, received: await _store.bytesOnDisk(spec), total: spec.bytes, error: 'network'));
    } on ChecksumMismatch {
      _set(id, ModelState(ModelPhase.failed, received: 0, total: spec.bytes, error: 'checksum'));
    } catch (e) {
      final onDisk = await _store.bytesOnDisk(spec);
      _set(id, ModelState(ModelPhase.failed, received: onDisk, total: spec.bytes, error: 'storage'));
    } finally {
      _cancels.remove(id);
    }
  }

  void pause(String id) => _cancels[id]?.cancel('paused');

  Future<void> delete(String id) async {
    pause(id);
    final spec = modelById(id);
    // Shared files (the VAD) stay while another installed model uses them.
    final keep = <String>{
      for (final other in modelCatalog)
        if (other.id != id && isInstalled(other.id)) ...other.files.map((f) => f.name),
    };
    await _store.remove(spec, keep: keep);
    _set(id, ModelState(ModelPhase.absent, total: spec.bytes));
  }

  void _set(String id, ModelState s) => state = {...state, id: s};
}
