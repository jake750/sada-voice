import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sada/app/providers.dart';
import 'package:sada/data/note_repository.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/models/model_catalog.dart';
import 'package:sada/features/models/model_manager.dart';
import 'package:sada/features/note_detail/audio_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stand-ins for the parts of the app that need a phone, shared by the widget
/// tests and `tool/screenshots.dart`.

class FakeNotes extends NotesController {
  FakeNotes(this.notes);
  final List<Note> notes;
  @override
  Future<List<Note>> build() async => notes;

  void replace(List<Note> next) => state = AsyncData(next);
}

class FakeModels extends ModelManager {
  FakeModels(this.states);
  final Map<String, ModelState> states;
  final deleted = <String>[];

  @override
  Map<String, ModelState> build() => {
        for (final m in modelCatalog) m.id: states[m.id] ?? ModelState(ModelPhase.absent, total: m.bytes),
      };

  @override
  Future<void> delete(String id) async => deleted.add(id);
}

/// Holds one list of notes and never changes it.
class FakeRepository implements NoteRepository {
  FakeRepository(this.notes);
  final List<Note> notes;
  final ticked = <(int, bool)>[];

  @override
  Stream<String?> get changes => const Stream.empty();

  @override
  Future<Note?> byId(String id) async {
    for (final n in notes) {
      if (n.id == id) return n;
    }
    return null;
  }

  @override
  Future<bool> setTaskDone(String id, int index, String text, bool done) async {
    ticked.add((index, done));
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A player that is where it is told to be, without sound.
class FakeNoteAudio implements NoteAudio {
  FakeNoteAudio(this.path, {double initialSpeed = 1, this.onSpeed, int startMs = 0, bool failed = false})
      : speed = ValueNotifier(initialSpeed),
        position = ValueNotifier(startMs),
        error = ValueNotifier(failed);

  @override
  final String path;
  @override
  final void Function(double speed)? onSpeed;
  @override
  final ValueNotifier<double> speed;
  @override
  final ValueNotifier<int> position;
  @override
  final ValueNotifier<bool> error;
  @override
  final duration = ValueNotifier<int>(0);
  @override
  final playing = ValueNotifier<bool>(false);

  @override
  Future<void> load({int? knownDurationMs}) async => duration.value = knownDurationMs ?? 0;
  @override
  Future<void> toggle() async => playing.value = !playing.value;
  final seeks = <int>[];

  @override
  void scrubTo(int ms) => position.value = ms;
  @override
  Future<void> endScrub() => seekMs(position.value);
  @override
  Future<void> seekMs(int ms, {bool play = false}) async {
    seeks.add(ms);
    position.value = ms;
    if (play) playing.value = true;
  }

  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Settings of someone who has used the app before.
Future<SharedPreferences> usedPrefs() async {
  SharedPreferences.setMockInitialValues({'onboarded': true});
  return SharedPreferences.getInstance();
}

/// Loads the app's own fonts. Without them every letter is a square box, which
/// is wider than the real one and has no icons.
Future<void> loadAppFonts() async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font in (family['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}
