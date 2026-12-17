import 'dart:async';
import 'dart:io';
import 'dart:ui' show Locale, PlatformDispatcher;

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
import '../features/pipeline/pipeline.dart';
import '../features/recorder/background_service.dart';
import '../features/recorder/recorder_controller.dart';
import '../features/settings/settings_controller.dart';
import '../l10n/gen/app_localizations.dart';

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

/// Every note for the list and search, without the word timings (the
/// heaviest column, only the note screen uses it).
class NotesController extends AsyncNotifier<List<Note>> {
  @override
  Future<List<Note>> build() async {
    final repo = ref.watch(repositoryProvider);
    final sub = repo.changes.listen((_) async {
      final notes = await repo.list();
      if (ref.mounted) state = AsyncData(notes);
    });
    ref.onDispose(sub.cancel);
    return repo.list();
  }
}

final notesProvider = AsyncNotifierProvider<NotesController, List<Note>>(NotesController.new);

/// One note with everything, reloaded when notes change. It starts from the
/// list's copy so the note screen opens at once, then gets the timings.
class NoteById extends Notifier<Note?> {
  NoteById(this.id);
  final String id;

  @override
  Note? build() {
    final repo = ref.watch(repositoryProvider);
    final sub = repo.changes.listen((_) => _load(repo));
    ref.onDispose(sub.cancel);
    unawaited(_load(repo));
    for (final n in ref.read(notesProvider).value ?? const <Note>[]) {
      if (n.id == id) return n;
    }
    return null;
  }

  Future<void> _load(NoteRepository repo) async {
    final n = await repo.byId(id);
    if (ref.mounted) state = n;
  }
}

final noteProvider = NotifierProvider.autoDispose.family<NoteById, Note?, String>(NoteById.new);

/// Runs the foreground service while notes are processed or models
/// download (the recorder runs its own). Kept alive by the app widget.
final backgroundWorkProvider = Provider<void>((ref) {
  if (!Platform.isAndroid) return;
  final recording = ref.watch(recorderProvider.select((s) => s.phase != RecPhase.idle && s.phase != RecPhase.denied));
  final processing = ref.watch(pipelineProvider.select((s) => s.currentId != null || s.queued.isNotEmpty));
  final downloading = ref.watch(modelManagerProvider.select((m) => m.values.any((s) => s.active)));
  if (recording) return;
  final code = ref.watch(settingsProvider.select((s) => s.localeCode)) ?? PlatformDispatcher.instance.locale.languageCode;
  final l = lookupAppLocalizations(Locale(AppLocalizations.supportedLocales.any((x) => x.languageCode == code) ? code : 'en'));
  unawaited(WorkService.set(on: processing || downloading, title: l.appName, text: processing ? l.workNotes : l.workDownload));
});
