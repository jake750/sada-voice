import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sada/app/providers.dart';
import 'package:sada/core/theme/app_theme.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/home/home_screen.dart';
import 'package:sada/features/home/note_card.dart';
import 'package:sada/features/models/model_catalog.dart';
import 'package:sada/features/models/model_manager.dart';
import 'package:sada/features/models/models_screen.dart';
import 'package:sada/features/settings/settings_screen.dart';
import 'package:sada/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNotes extends NotesController {
  _FakeNotes(this.notes);
  final List<Note> notes;
  @override
  Future<List<Note>> build() async => notes;
}

class _FakeModels extends ModelManager {
  _FakeModels(this.states);
  final Map<String, ModelState> states;
  @override
  Map<String, ModelState> build() => {
        for (final m in modelCatalog) m.id: states[m.id] ?? ModelState(ModelPhase.absent, total: m.bytes),
      };
}

Note _note(String id, {String title = '', NoteStatus status = NoteStatus.ready, String summary = '', List<NoteTask> tasks = const [], List<String> tags = const []}) => Note(
      id: id,
      createdAt: DateTime.now(),
      audioPath: '/x.wav',
      title: title,
      durationMs: 65000,
      summary: summary,
      transcript: summary,
      tasks: tasks,
      tags: tags,
      status: status,
    );

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  List<Note> notes = const [],
  Map<String, ModelState> models = const {},
  Locale locale = const Locale('en'),
  ThemeMode mode = ThemeMode.light,
}) async {
  SharedPreferences.setMockInitialValues({'onboarded': true});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        appDirProvider.overrideWithValue(Directory.systemTemp),
        notesProvider.overrideWith(() => _FakeNotes(notes)),
        modelManagerProvider.overrideWith(() => _FakeModels(models)),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: mode,
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: child,
      ),
    ),
  );
  // Looping echo rings never settle; pump enough for entrances to finish.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('first run: empty state, setup banner and record button', (tester) async {
    await _pump(tester, const HomeScreen());
    expect(find.text('Your voice, kept close'), findsOneWidget);
    expect(find.text('Set up transcription'), findsOneWidget);
    expect(find.text('On this phone only'), findsOneWidget);
    expect(find.bySemanticsLabel('Record'), findsOneWidget);
  });

  testWidgets('notes list shows cards, tasks and filters by open tasks', (tester) async {
    final notes = [
      _note('a', title: 'Budget call', summary: 'We agreed on the budget', tasks: const [NoteTask(text: 'Email Sara')], tags: const ['work']),
      _note('b', title: 'Grocery list', summary: 'Milk and bread'),
    ];
    await _pump(tester, const HomeScreen(), notes: notes, models: {'whisper-base': const ModelState(ModelPhase.installed)});
    expect(find.text('Budget call'), findsOneWidget);
    expect(find.text('Grocery list'), findsOneWidget);
    expect(find.text('1 open task'), findsOneWidget);
    expect(find.text('Set up transcription'), findsNothing);
    expect(find.text('Today'), findsOneWidget);

    await tester.tap(find.text('Open tasks'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Grocery list'), findsNothing);
    expect(find.text('Budget call'), findsOneWidget);
  });

  testWidgets('keyword search finds notes and says when nothing matches', (tester) async {
    final notes = [_note('a', title: 'Budget call', summary: 'We agreed on the budget'), _note('b', title: 'Groceries', summary: 'milk')];
    await _pump(tester, const HomeScreen(), notes: notes, models: {'whisper-base': const ModelState(ModelPhase.installed)});
    await tester.enterText(find.byType(TextField), 'budget');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Budget call'), findsOneWidget);
    expect(find.text('Groceries'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zebra');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Nothing matches “zebra”'), findsOneWidget);
  });

  testWidgets('a note being processed shows its pipeline step', (tester) async {
    await _pump(
      tester,
      Scaffold(body: NoteCard(note: _note('p', status: NoteStatus.thinking), onTap: () {})),
    );
    expect(find.text('Writing the summary'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('Arabic UI is right-to-left and translated', (tester) async {
    await _pump(tester, const HomeScreen(), locale: const Locale('ar'));
    expect(find.text('الملاحظات'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byType(HomeScreen))), TextDirection.rtl);
  });

  testWidgets('model manager lists every model with its state', (tester) async {
    await _pump(
      tester,
      const ModelsScreen(),
      models: {
        'whisper-base': const ModelState(ModelPhase.installed, received: 1, total: 1),
        'qwen3.5-0.8b': const ModelState(ModelPhase.downloading, received: 100 * 1024 * 1024, total: 532517120, bytesPerSecond: 2e6),
      },
    );
    expect(find.text('Whisper Base'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('In use'), findsOneWidget);
    // Sizes carry bidi isolates; compare the visible characters only.
    final progress = find.byWidgetPredicate(
      (w) => w is Text && (w.data ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '').contains('100 MB / 508 MB'),
    );
    await tester.scrollUntilVisible(progress, 200);
    expect(progress, findsOneWidget);
    await tester.scrollUntilVisible(find.text('EmbeddingGemma 2'), 200);
    expect(find.text('EmbeddingGemma 2'), findsOneWidget);
  });

  testWidgets('settings renders in dark mode with the privacy statement', (tester) async {
    await _pump(tester, const SettingsScreen(), mode: ThemeMode.dark);
    expect(find.text('Appearance'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Privacy'), 200);
    expect(find.textContaining('never leave this phone'), findsOneWidget);
  });
}
