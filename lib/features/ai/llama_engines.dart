import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:llamadart/llamadart.dart';

import 'embedder.dart';
import 'note_brain.dart';

/// Loads a GGUF model on first use and frees it after [idle], so a 500 MB
/// model is not held in RAM while the user is just browsing notes.
class _LazyEngine {
  _LazyEngine(this.path, this.params);

  final String path;
  final ModelParams params;
  static const idle = Duration(seconds: 90);
  LlamaEngine? _engine;
  Future<LlamaEngine>? _loading;
  Timer? _timer;

  Future<T> use<T>(Future<T> Function(LlamaEngine e) body) async {
    _timer?.cancel();
    final e = await (_loading ??= LlamaEngine.load(LlamaModel(ModelSource.path(path)), params: params).then((e) {
      _engine = e;
      return e;
    }));
    try {
      return await body(e);
    } finally {
      _timer = Timer(idle, dispose);
    }
  }

  Future<void> dispose() async {
    _timer?.cancel();
    final e = _engine;
    _engine = null;
    _loading = null;
    await e?.dispose();
  }
}

int _threads() => math.max(2, math.min(4, Platform.numberOfProcessors - 2));

/// Summary, tasks and tags from a small instruct model, with JSON-schema
/// constrained output. Falls back to [HeuristicBrain] if the reply is unusable.
class LlamaBrain implements NoteBrain {
  LlamaBrain({required this.modelId, required String path})
      : _engine = _LazyEngine(
          path,
          ModelParams(contextSize: 4096, gpuLayers: 0, numberOfThreads: _threads(), numberOfThreadsBatch: _threads()),
        );

  final String modelId;
  final _LazyEngine _engine;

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
      : _engine = _LazyEngine(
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

  final _LazyEngine _engine;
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
