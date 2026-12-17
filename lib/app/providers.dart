import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/device.dart';
import '../data/note_repository.dart';
import '../domain/note.dart';
import '../features/ai/embedder.dart';
import '../features/ai/llama_engines.dart';
import '../features/ai/note_brain.dart';
import '../features/ai/speech_to_text.dart';
import '../features/models/model_catalog.dart';
import '../features/models/model_manager.dart';
import '../features/models/model_store.dart';
import '../features/settings/settings_controller.dart';

// Overridden in main() once storage is open.
final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError());
final repositoryProvider = Provider<NoteRepository>((ref) => throw UnimplementedError());
final appDirProvider = Provider<Directory>((ref) => throw UnimplementedError());

final settingsProvider = NotifierProvider<SettingsController, Settings>(SettingsController.new);

final modelStoreProvider = Provider<ModelStore>((ref) => ModelStore(Directory(p.join(ref.watch(appDirProvider).path, 'models'))));

final modelManagerProvider = NotifierProvider<ModelManager, Map<String, ModelState>>(ModelManager.new);

/// Total RAM in bytes, or null when unknown.
final deviceRamProvider = FutureProvider<int?>((ref) => DeviceInfo.totalRam());

/// One loaded summary model per id. It is freed when the engines stop using
/// it (another model was picked or it was deleted), after the call running
/// on it returns.
final llamaBrainProvider = Provider.autoDispose.family<LlamaBrain, String>((ref, id) {
  final b = LlamaBrain(modelId: id, path: ref.watch(modelStoreProvider).pathOf(modelById(id).files.first));
  ref.onDispose(b.dispose);
  return b;
});

final llamaEmbedderProvider = Provider.autoDispose<LlamaEmbedder>((ref) {
  final e = LlamaEmbedder(path: ref.watch(modelStoreProvider).pathOf(modelById('embeddinggemma-2').files.first));
  ref.onDispose(e.dispose);
  return e;
});

/// The engines the pipeline uses right now, rebuilt only when the chosen
/// models or the set of installed ones change: not on a progress tick, and
/// not on a theme or language change (that used to free the summary model
/// while a note was using it).
class Engines {
  const Engines({this.speech, this.speechModelId, required this.brain, this.embedder});
  final SpeechToText? speech;
  final String? speechModelId;
  final NoteBrain brain;
  final Embedder? embedder;
}

final enginesProvider = Provider<Engines>((ref) {
  final (speechModelId, brainModelId, smartSearch) =
      ref.watch(settingsProvider.select((s) => (s.speechModelId, s.brainModelId, s.smartSearch)));
  final installed = ref.watch(
    modelManagerProvider.select((m) => m.entries.where((e) => e.value.installed).map((e) => e.key).toSet().join(',')),
  );
  bool has(String id) => installed.split(',').contains(id);
  final store = ref.read(modelStoreProvider);

  SpeechToText? speech;
  String? speechId;
  // Prefer the chosen model, fall back to any installed speech model.
  for (final id in [speechModelId, ...modelsOf(ModelKind.speech).map((m) => m.id)]) {
    if (has(id)) {
      final f = modelById(id).files;
      speech = SherpaWhisperStt(
        WhisperFiles(
          encoder: store.pathOf(f[0]),
          decoder: store.pathOf(f[1]),
          tokens: store.pathOf(f[2]),
          vad: store.pathOf(f[3]),
        ),
      );
      speechId = id;
      break;
    }
  }

  final NoteBrain brain = brainModelId != 'off' && has(brainModelId) ? ref.watch(llamaBrainProvider(brainModelId)) : const HeuristicBrain();
  final Embedder? embedder = smartSearch && has('embeddinggemma-2') ? ref.watch(llamaEmbedderProvider) : null;
  return Engines(speech: speech, speechModelId: speechId, brain: brain, embedder: embedder);
});

class NotesController extends AsyncNotifier<List<Note>> {
  @override
  Future<List<Note>> build() async {
    final repo = ref.watch(repositoryProvider);
    final sub = repo.changes.listen((_) async {
      state = AsyncData(await repo.all());
    });
    ref.onDispose(sub.cancel);
    return repo.all();
  }
}

final notesProvider = AsyncNotifierProvider<NotesController, List<Note>>(NotesController.new);

final noteProvider = Provider.family<Note?, String>((ref, id) {
  final notes = ref.watch(notesProvider).value ?? const [];
  for (final n in notes) {
    if (n.id == id) return n;
  }
  return null;
});
