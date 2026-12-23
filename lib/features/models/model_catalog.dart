/// Every model Sada can run, pinned by URL, size and SHA-256.
///
/// Hashes come from the Hugging Face LFS metadata (and were computed locally
/// for the small non-LFS files) on 2026-12-17. A file is only used after its
/// hash matches. Hugging Face URLs name a commit, not `main`, so a model
/// re-uploaded upstream can't break downloads with a hash mismatch.
enum ModelKind { speech, brain, search }

class ModelFile {
  const ModelFile({required this.name, required this.url, required this.bytes, required this.sha256, this.mirrors = const []});
  final String name;
  final String url;
  final int bytes;
  final String sha256;

  /// Tried in order when [url] is gone or serves other bytes.
  final List<String> mirrors;
}

class ModelSpec {
  const ModelSpec({
    required this.id,
    required this.kind,
    required this.name,
    required this.files,
    required this.ramGb,
    this.recommended = false,
    this.license = 'Apache-2.0',
  });

  final String id;
  final ModelKind kind;
  final String name;
  final List<ModelFile> files;

  /// Rough phone RAM needed to run it comfortably.
  final int ramGb;
  final bool recommended;
  final String license;

  int get bytes => files.fold(0, (a, f) => a + f.bytes);
}

const _hf = 'https://huggingface.co';

/// A GitHub release asset can be replaced under the same name, so two
/// pinned Hugging Face copies with the same hash back it up.
const sileroVad = ModelFile(
  name: 'silero_vad.onnx',
  url: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx',
  bytes: 643854,
  sha256: '9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6',
  mirrors: [
    '$_hf/onemira/silero-vad-onnx/resolve/ca1cdfef7e0aaa66fc2ba25b6e106be5145e3968/silero_vad.onnx',
    '$_hf/akm9191/silero-vad-onnx/resolve/ce75b491cbab8e530f7b3323c8fd095cbf9f52f4/silero_vad.onnx',
  ],
);

const whisperTokensSha = 'b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126';

const modelCatalog = <ModelSpec>[
  ModelSpec(
    id: 'whisper-base',
    kind: ModelKind.speech,
    name: 'Whisper Base',
    ramGb: 2,
    recommended: true,
    license: 'MIT',
    files: [
      ModelFile(
        name: 'base-encoder.int8.onnx',
        url: '$_hf/csukuangfj/sherpa-onnx-whisper-base/resolve/bb53ee204431c90d314c1cc08d28d23e5b7927cc/base-encoder.int8.onnx',
        bytes: 29120534,
        sha256: '0b8fb1304b6109976038efff5ace81720e00386f3ff6b54ee8c75291ca0a1e11',
      ),
      ModelFile(
        name: 'base-decoder.int8.onnx',
        url: '$_hf/csukuangfj/sherpa-onnx-whisper-base/resolve/bb53ee204431c90d314c1cc08d28d23e5b7927cc/base-decoder.int8.onnx',
        bytes: 130672026,
        sha256: '9759d217388a01b3a4c7c15533201067b48ae819c4daafc8624e64b9409dc02d',
      ),
      ModelFile(
        name: 'base-tokens.txt',
        url: '$_hf/csukuangfj/sherpa-onnx-whisper-base/resolve/bb53ee204431c90d314c1cc08d28d23e5b7927cc/base-tokens.txt',
        bytes: 816730,
        sha256: whisperTokensSha,
      ),
      sileroVad,
    ],
  ),
  ModelSpec(
    id: 'whisper-small',
    kind: ModelKind.speech,
    name: 'Whisper Small',
    ramGb: 3,
    license: 'MIT',
    files: [
      ModelFile(
        name: 'small-encoder.int8.onnx',
        url: '$_hf/csukuangfj/sherpa-onnx-whisper-small/resolve/8f3c18b358db4d1f2fc1eae49d75cd20989e4309/small-encoder.int8.onnx',
        bytes: 112442483,
        sha256: '4cbe7b22fa9026b843b60a68640c747de05bafb1a11b57edc0e66c232d9f33a9',
      ),
      ModelFile(
        name: 'small-decoder.int8.onnx',
        url: '$_hf/csukuangfj/sherpa-onnx-whisper-small/resolve/8f3c18b358db4d1f2fc1eae49d75cd20989e4309/small-decoder.int8.onnx',
        bytes: 262226114,
        sha256: 'acad50b5c782696e91b55914cc5ab4f756f1532f76e22aa6fc615f39fb69a8ee',
      ),
      ModelFile(
        name: 'small-tokens.txt',
        url: '$_hf/csukuangfj/sherpa-onnx-whisper-small/resolve/8f3c18b358db4d1f2fc1eae49d75cd20989e4309/small-tokens.txt',
        bytes: 816730,
        sha256: whisperTokensSha,
      ),
      sileroVad,
    ],
  ),
  ModelSpec(
    id: 'qwen3.5-0.8b',
    kind: ModelKind.brain,
    name: 'Qwen3.5 0.8B',
    ramGb: 3,
    recommended: true,
    files: [
      ModelFile(
        name: 'Qwen3.5-0.8B-Q4_K_M.gguf',
        url: '$_hf/unsloth/Qwen3.5-0.8B-GGUF/resolve/6ab461498e2023f6e3c1baea90a8f0fe38ab64d0/Qwen3.5-0.8B-Q4_K_M.gguf',
        bytes: 532517120,
        sha256: 'bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517',
      ),
    ],
  ),
  ModelSpec(
    id: 'qwen2.5-1.5b',
    kind: ModelKind.brain,
    name: 'Qwen2.5 1.5B',
    ramGb: 6,
    files: [
      ModelFile(
        name: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
        url: '$_hf/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf',
        bytes: 1117320736,
        sha256: '6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e',
      ),
    ],
  ),
  ModelSpec(
    id: 'embeddinggemma-2',
    kind: ModelKind.search,
    name: 'EmbeddingGemma 2',
    license: 'Gemma terms',
    ramGb: 2,
    recommended: true,
    files: [
      ModelFile(
        name: 'embeddinggemma-2-UD-Q4_K_XL.gguf',
        url: '$_hf/unsloth/embeddinggemma-2-GGUF/resolve/031f0d4b35536f69ab3509d4893c923264fcf253/embeddinggemma-2-UD-Q4_K_XL.gguf',
        bytes: 175673856,
        sha256: 'ea905fd08e8061db77a0031cbb5096d459d7cfd2bdd0ad2ba66e483f16719493',
      ),
    ],
  ),
];

ModelSpec modelById(String id) => modelCatalog.firstWhere((m) => m.id == id);
Iterable<ModelSpec> modelsOf(ModelKind kind) => modelCatalog.where((m) => m.kind == kind);

/// The model of [kind] Sada works with: the one [chosen] in settings when it
/// is installed, else another installed one, so a model someone downloaded is
/// never left unused. Null when there is none, or when it was turned 'off'.
String? modelInUse(ModelKind kind, String chosen, bool Function(String id) installed) {
  if (chosen == 'off') return null;
  for (final id in [chosen, ...modelsOf(kind).map((m) => m.id)]) {
    if (installed(id)) return id;
  }
  return null;
}
