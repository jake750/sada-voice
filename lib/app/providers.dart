import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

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

/// The engines the pipeline uses right now, rebuilt when settings or the set
/// of installed models change (not on every progress tick).
class Engines {
  const Engines({this.speech, this.speechModelId, required this.brain, this.embedder});
  final SpeechToText? speech;
  final String? speechModelId;
  final NoteBrain brain;
  final Embedder? embedder;
}

final enginesProvider = Provider<Engines>((ref) {
  final s = ref.watch(settingsProvider);
  final installed = ref.watch(
    modelManagerProvider.select((m) => m.entries.where((e) => e.value.installed).map((e) => e.key).toSet().join(',')),
  );
  bool has(String id) => installed.split(',').contains(id);
  final store = ref.read(modelStoreProvider);

  SpeechToText? speech;
  String? speechId;
  // Prefer the chosen model, fall back to any installed speech model.
  for (final id in [s.speechModelId, ...modelsOf(ModelKind.speech).map((m) => m.id)]) {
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

  NoteBrain brain = const HeuristicBrain();
  if (s.brainModelId != 'off' && has(s.brainModelId)) {
    final b = LlamaBrain(modelId: s.brainModelId, path: store.pathOf(modelById(s.brainModelId).files.first));
    ref.onDispose(b.dispose);
    brain = b;
  }

  Embedder? embedder;
  if (s.smartSearch && has('embeddinggemma-2')) {
    final e = LlamaEmbedder(path: store.pathOf(modelById('embeddinggemma-2').files.first));
    ref.onDispose(e.dispose);
    embedder = e;
  }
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
