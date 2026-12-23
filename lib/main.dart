import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/font_licence.dart';
import 'app/providers.dart';
import 'app/start_failed.dart';
import 'data/note_repository.dart';
import 'features/export/export.dart';
import 'features/pipeline/pipeline.dart';
import 'features/recorder/background_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // A database error carries the text it was saving, and the system log is
  // no place for someone's notes.
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
  registerFontLicence();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await _open();
}

/// Opens storage and shows the app, or says why it can't.
Future<void> _open() async {
  final (SharedPreferences, NoteRepository, Directory) storage;
  try {
    // None of them needs another: together they open sooner.
    storage = await (SharedPreferences.getInstance(), NoteRepository.open(), getApplicationSupportDirectory()).wait;
  } catch (e) {
    debugPrint('storage did not open: $e');
    runApp(const StartFailedApp(onRetry: _open));
    return;
  }
  final (prefs, repo, appDir) = storage;
  try {
    // Before recover(), which gives up on a note without its recording.
    await repo.relocateAudio(p.join(appDir.path, 'audio'));
  } catch (e) {
    debugPrint('could not check where the recordings are: $e');
  }

  final container = ProviderContainer(
    overrides: [
      prefsProvider.overrideWithValue(prefs),
      repositoryProvider.overrideWithValue(repo),
      appDirProvider.overrideWithValue(appDir),
    ],
  );
  final l = stringsFor(container.read(settingsProvider).localeCode);
  RecordingService.init(channelName: l.notifChannel, channelDescription: l.notifChannelBody);
  // Pick up anything the OS interrupted last time (app killed mid-transcription).
  unawaited(container.read(pipelineProvider.notifier).recover());
  // A few file checks. Without them "Set up transcription" showed for a moment
  // at every start, and the notes jumped up when it went.
  await container.read(modelManagerProvider.notifier).ready;

  runApp(UncontrolledProviderScope(container: container, child: const SadaApp()));

  // The copy made for the last share is of no use once the app restarts.
  unawaited(NoteExport.clearSharedAudio());
}
