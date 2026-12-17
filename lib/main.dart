import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'data/note_repository.dart';
import 'features/pipeline/pipeline.dart';
import 'features/recorder/background_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  RecordingService.init();

  final prefs = await SharedPreferences.getInstance();
  final repo = await NoteRepository.open();
  final Directory appDir = await getApplicationSupportDirectory();

  final container = ProviderContainer(
    overrides: [
      prefsProvider.overrideWithValue(prefs),
      repositoryProvider.overrideWithValue(repo),
      appDirProvider.overrideWithValue(appDir),
    ],
  );
  // Pick up anything the OS interrupted last time (app killed mid-transcription).
  unawaited(container.read(pipelineProvider.notifier).recover());

  runApp(UncontrolledProviderScope(container: container, child: const SadaApp()));
}
