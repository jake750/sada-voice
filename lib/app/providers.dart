import 'dart:async';
import 'dart:io';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/widgets.dart' show basicLocaleListResolution;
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
  final ids = installed.split(',').toSet();
  final store = ref.read(modelStoreProvider);

  SpeechToText? speech;
  final speechId = modelInUse(ModelKind.speech, speechModelId, ids.contains);
  if (speechId != null) {
    final f = modelById(speechId).files;
    speech = SherpaWhisperStt(
      WhisperFiles(
        encoder: store.pathOf(f[0]),
        decoder: store.pathOf(f[1]),
        tokens: store.pathOf(f[2]),
        vad: store.pathOf(f[3]),
      ),
    );
  }

  final brainId = modelInUse(ModelKind.brain, brainModelId, ids.contains);
  final NoteBrain brain = brainId == null ? const HeuristicBrain() : ref.watch(llamaBrainProvider(brainId));
  final Embedder? embedder = smartSearch && ids.contains('embeddinggemma-2') ? ref.watch(llamaEmbedderProvider) : null;
  return Engines(speech: speech, speechModelId: speechId, brain: brain, embedder: embedder);
});

/// Every note for the list and search, without the word timings (the
/// heaviest column, only the note screen uses it).
class NotesController extends AsyncNotifier<List<Note>> {
  @override
  Future<List<Note>> build() async {
    final repo = ref.watch(repositoryProvider);
    final sub = repo.changes.listen((id) => unawaited(_reload(repo, id)));
    ref.onDispose(sub.cancel);
    return repo.list();
  }

  /// Reads only the note that changed. A note is written several times while
  /// it is processed, and each write used to read and decode every note there
  /// is. The others keep their objects, so their cards and their search text
  /// stay as they are.
  Future<void> _reload(NoteRepository repo, String? id) async {
    if (id == null || state.value == null) {
      final notes = await repo.list();
      if (ref.mounted) state = AsyncData(notes);
      return;
    }
    final note = await repo.listed(id);
    if (!ref.mounted) return;
    final notes = [...?state.value];
    final at = notes.indexWhere((n) => n.id == id);
    if (at >= 0) notes.removeAt(at);
    if (note != null) {
      final before = notes.indexWhere((n) => !n.createdAt.isAfter(note.createdAt));
      notes.insert(at >= 0 ? at : (before < 0 ? notes.length : before), note);
    }
    state = AsyncData(notes);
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
    final sub = repo.changes.listen((changed) {
      if (changed == null || changed == id) unawaited(_load(repo));
    });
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
  final l = stringsFor(ref.watch(settingsProvider.select((s) => s.localeCode)));
  unawaited(WorkService.set(on: processing || downloading, title: l.appName, text: processing ? l.workNotes : l.workDownload));
});

/// The app's strings where there is no widget to ask (notifications), in the
/// language the screens use: the one picked in Settings, else the first of
/// the phone's languages that Sada speaks. A phone set to French, then
/// Arabic, used to get Arabic screens and English notifications.
AppLocalizations stringsFor(String? localeCode) => lookupAppLocalizations(
      basicLocaleListResolution(
        [if (localeCode != null) Locale(localeCode), ...PlatformDispatcher.instance.locales],
        AppLocalizations.supportedLocales,
      ),
    );
