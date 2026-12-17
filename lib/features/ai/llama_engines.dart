import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import 'embedder.dart';
import 'note_brain.dart';

/// Loads a model on first use and frees it after [idle], so a 500 MB model
/// is not held in RAM while the user is just browsing notes.
///
/// Freeing waits for the calls running on it: [dispose] during a summary
/// used to free the model under llama.cpp's feet. A failed load is not
/// remembered, so the next call tries again.
@visibleForTesting
class LazyModel<E extends Object> {
  LazyModel(this._load, this._free, {this.idle = const Duration(seconds: 90)});

  final Future<E> Function() _load;
  final Future<void> Function(E) _free;
  final Duration idle;
  E? _engine;
  Future<E>? _loading;
  Timer? _timer;
  int _active = 0;
  bool _closed = false;

  bool get loaded => _engine != null;

  Future<T> use<T>(Future<T> Function(E e) body) async {
    if (_closed) throw StateError('model closed');
    _timer?.cancel();
    _active++;
    try {
      final e = await (_loading ??= _load().then((e) => _engine = e, onError: (Object err, StackTrace st) {
        _loading = null;
        Error.throwWithStackTrace(err, st);
      }));
      return await body(e);
    } finally {
      _active--;
      if (_active == 0) {
        if (_closed) {
          unawaited(_release());
        } else {
          _timer = Timer(idle, _release);
        }
      }
    }
  }

  /// Frees the model now, or once the calls using it return.
  Future<void> dispose() async {
    _closed = true;
    _timer?.cancel();
    if (_active == 0) await _release();
  }

  Future<void> _release() async {
    _timer?.cancel();
    final e = _engine;
    _engine = null;
    _loading = null;
    if (e != null) await _free(e);
  }
}

LazyModel<LlamaEngine> _lazyEngine(String path, ModelParams params) => LazyModel(
      () => LlamaEngine.load(LlamaModel(ModelSource.path(path)), params: params),
      (e) => e.dispose(),
    );

int _threads() => math.max(2, math.min(4, Platform.numberOfProcessors - 2));

/// Summary, tasks and tags from a small instruct model, with JSON-schema
/// constrained output. Falls back to [HeuristicBrain] if the reply is unusable.
class LlamaBrain implements NoteBrain {
  LlamaBrain({required this.modelId, required String path})
      : _engine = _lazyEngine(
          path,
          ModelParams(contextSize: 4096, gpuLayers: 0, numberOfThreads: _threads(), numberOfThreadsBatch: _threads()),
        );

  final String modelId;
  final LazyModel<LlamaEngine> _engine;

  @override
  String get id => modelId;

  @override
  Future<BrainOutput> think(String transcript, {String? language}) async {
    if (transcript.trim().split(RegExp(r'\s+')).length < 6) {
      return const HeuristicBrain().think(transcript, language: language);
    }
    final raw = await _engine.use(
      (e) => e
          .create(
            [
              LlamaChatMessage.fromText(role: LlamaChatRole.system, text: BrainPrompt.system(language)),
              LlamaChatMessage.fromText(role: LlamaChatRole.user, text: BrainPrompt.user(transcript)),
            ],
            params: const GenerationParams(maxTokens: 600, temp: 0.2, topP: 0.9, penalty: 1.05),
            enableThinking: false,
            responseFormat: BrainPrompt.schema,
          )
          .text(),
    );
    return BrainPrompt.parse(raw, modelId) ?? await const HeuristicBrain().think(transcript, language: language);
  }

  Future<void> dispose() => _engine.dispose();
}

/// EmbeddingGemma 2 through llama.cpp, 256-d Matryoshka vectors.
class LlamaEmbedder implements Embedder {
  LlamaEmbedder({required String path})
      : _engine = _lazyEngine(
          path,
          LlamaCppModelParams(
            contextSize: 1024,
            batchSize: 1024,
            microBatchSize: 1024,
            preferredBackend: GpuBackend.cpu,
            gpuLayers: 0,
            numberOfThreads: _threads(),
          ),
        );

  final LazyModel<LlamaEngine> _engine;
  static const dims = 256;

  // Roughly 900 tokens; EmbeddingGemma's context here is 1024.
  static String _clip(String s) => s.length > 2400 ? s.substring(0, 2400) : s;

  @override
  Future<Float32List> embedDocument(String text, {String? title}) => _engine.use((e) async {
        final v = await LlamaTextEmbedder(e, profile: LlamaEmbeddingProfile.embeddingGemma2, dimensions: dims)
            .embed(LlamaEmbeddingText.document(_clip(text), title: title));
        return Float32List.fromList(v);
      });

  @override
  Future<Float32List> embedQuery(String text) => _engine.use((e) async {
        final v = await LlamaTextEmbedder(e, profile: LlamaEmbeddingProfile.embeddingGemma2, dimensions: dims)
            .embed(LlamaEmbeddingText.query(_clip(text)));
        return Float32List.fromList(v);
      });

  Future<void> dispose() => _engine.dispose();
}
