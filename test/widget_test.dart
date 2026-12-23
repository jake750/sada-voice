import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sada/app/font_licence.dart';
import 'package:sada/app/providers.dart';
import 'package:sada/core/format.dart';
import 'package:sada/core/theme/app_theme.dart';
import 'package:sada/core/widgets/waveforms.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/ai/transcript_timing.dart';
import 'package:sada/features/home/home_screen.dart';
import 'package:sada/features/home/note_card.dart';
import 'package:sada/features/models/model_manager.dart';
import 'package:sada/features/models/models_screen.dart';
import 'package:sada/features/note_detail/audio_controller.dart';
import 'package:sada/features/note_detail/note_detail_screen.dart';
import 'package:sada/features/onboarding/onboarding_screen.dart';
import 'package:sada/features/settings/settings_screen.dart';
import 'package:sada/l10n/gen/app_localizations.dart';

import 'support/fakes.dart';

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
  double textScale = 1,
  bool audioFailed = false,
}) async {
  final prefs = await usedPrefs();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        appDirProvider.overrideWithValue(Directory.systemTemp),
        repositoryProvider.overrideWithValue(FakeRepository(notes)),
        notesProvider.overrideWith(() => FakeNotes(notes)),
        modelManagerProvider.overrideWith(() => FakeModels(models)),
        noteAudioFactoryProvider.overrideWithValue(
          (path, {double initialSpeed = 1, void Function(double)? onSpeed}) =>
              _player = FakeNoteAudio(path, initialSpeed: initialSpeed, onSpeed: onSpeed, failed: audioFailed),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: mode,
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: app!,
        ),
        home: child,
      ),
    ),
  );
  await _frames(tester);
}

/// Looping echo rings never settle; pump enough for entrances to finish.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A finished note with everything the note screen can show.
Note _full({String locale = 'en', String? engine = 'qwen3.5-0.8b'}) {
  final lines = locale == 'ar'
      ? ['اتفقنا على إبقاء الميزانية كما هي', 'يجب أن أرسل العقد إلى سارة يوم الجمعة']
      : ['We agreed to keep the budget as it is', 'I need to send Sarah the contract by Friday'];
  return Note(
    id: 'full',
    createdAt: DateTime.now(),
    audioPath: '/x.wav',
    title: locale == 'ar' ? 'اجتماع الميزانية' : 'Budget meeting',
    durationMs: 8000,
    language: locale,
    transcript: lines.join('\n'),
    segments: [
      for (final (i, t) in lines.indexed)
        TranscriptSegment(startMs: i * 4000, endMs: (i + 1) * 4000, text: t, words: spreadWords(t, i * 4000, (i + 1) * 4000)),
    ],
    summary: lines.first,
    tasks: [NoteTask(text: lines.last, due: locale == 'ar' ? 'الجمعة' : 'Friday')],
    tags: const ['work', 'budget'],
    status: NoteStatus.ready,
    brainEngine: engine,
    peaks: const [.2, .8, .5, .9, .3],
  );
}

/// Text drawn with a font that isn't the app's, or that lacks its letters: on
/// a phone it shows in another typeface, and no overflow gives it away.
List<String> _strayFonts(WidgetTester tester) {
  final stray = <String>[];
  final arabic = RegExp('[\u0621-\u064A]');
  void visit(InlineSpan span, String? inherited) {
    if (span is! TextSpan) return;
    final family = span.style?.fontFamily ?? inherited;
    final text = span.text ?? '';
    final icon = text.isNotEmpty && text.runes.every((c) => c >= 0xE000 && c <= 0xF8FF || c >= 0xF0000);
    final fits = family == 'Plex' || (family == 'PlexMono' && !arabic.hasMatch(text));
    if (text.isNotEmpty && !icon && !fits) stray.add('$text ($family)');
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, family);
    }
  }

  for (final w in tester.widgetList<RichText>(find.byType(RichText, skipOffstage: false))) {
    visit(w.text, null);
  }
  return stray;
}

/// Forty lines, with the word to find in two of them.
Note _long() => Note(
      id: 'long',
      createdAt: DateTime.now(),
      audioPath: '/x.wav',
      title: 'Long walk',
      durationMs: 160000,
      language: 'en',
      transcript: 'Long walk',
      segments: [
        for (var i = 0; i < 40; i++)
          TranscriptSegment(
            startMs: i * 4000,
            endMs: (i + 1) * 4000,
            text: '${i == 20 || i == 35 ? 'lighthouse' : 'stone'} number $i',
            words: spreadWords('${i == 20 || i == 35 ? 'lighthouse' : 'stone'} number $i', i * 4000, (i + 1) * 4000),
          ),
      ],
      status: NoteStatus.ready,
    );

/// The player of the note screen opened last.
FakeNoteAudio? _player;

const _whisper = {'whisper-base': ModelState(ModelPhase.installed, received: 1, total: 1)};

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

  group('home', () {
    testWidgets('back leaves the search before it leaves the app', (tester) async {
      await _pump(tester, const HomeScreen(), notes: [_note('a', title: 'Budget call'), _note('b', title: 'Groceries')], models: _whisper);
      await tester.enterText(find.byType(TextField), 'budget');
      await _frames(tester);
      expect(find.text('Groceries'), findsNothing);
      await tester.binding.handlePopRoute();
      await _frames(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Groceries'), findsOneWidget);
    });

    testWidgets('a tag that no note has any more lets go of the list', (tester) async {
      final a = _note('a', title: 'Budget call', tags: const ['work']);
      final b = _note('b', title: 'Groceries');
      await _pump(tester, const HomeScreen(), notes: [a, b], models: _whisper);
      final chip = find.descendant(of: find.byType(ListView), matching: find.text(hashTag('work')));
      await tester.tap(chip);
      await _frames(tester);
      expect(find.text('Groceries'), findsNothing);

      final c = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
      (c.read(notesProvider.notifier) as FakeNotes).replace([b]);
      await _frames(tester);
      expect(find.text('Groceries'), findsOneWidget);
    });

    testWidgets('no open tasks is said as such, not as a failed search', (tester) async {
      await _pump(tester, const HomeScreen(), notes: [_note('a', title: 'Budget call')], models: _whisper);
      await tester.tap(find.text('Open tasks'));
      await _frames(tester);
      expect(find.text('No open tasks'), findsOneWidget);
      expect(find.textContaining('Nothing matches'), findsNothing);
    });
  });

  group('note screen', () {
    testWidgets('shows the summary, ticks a task and names the model', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'full'), notes: [_full()], models: _whisper);
      expect(find.text('We agreed to keep the budget as it is'), findsOneWidget);
      expect(find.text('Written on this phone by Qwen3.5 0.8B'), findsOneWidget);
      final task = find.text('I need to send Sarah the contract by Friday');
      await tester.ensureVisible(task);
      await tester.pump();
      await tester.tap(task);
      await tester.pump();
      final c = ProviderScope.containerOf(tester.element(find.byType(NoteDetailScreen)));
      expect((c.read(repositoryProvider) as FakeRepository).ticked, [(0, true)]);
    });

    testWidgets('opened from a search it finds the words in the transcript', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'full', query: 'budget'), notes: [_full()], models: _whisper);
      expect(find.text('1 match'), findsOneWidget);
      // The word is in view already, so the page hasn't moved.
      expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels, 0);
    });

    testWidgets('steps through the matches and brings each into view', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'long', query: 'lighthouse'), notes: [_long()], models: _whisper);
      final height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      bool seen(String line) {
        final y = tester.getCenter(find.textContaining(line, findRichText: true)).dy;
        return y > 0 && y < height;
      }

      // Opened from a search, the first match is already on screen.
      expect(find.text('1 / 2'), findsOneWidget);
      expect(seen('lighthouse number 20'), isTrue);
      await tester.tap(find.byTooltip('Next match'));
      await _frames(tester);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(seen('lighthouse number 35'), isTrue);
      expect(seen('lighthouse number 20'), isFalse);
      // From the last one to the first.
      await tester.tap(find.byTooltip('Next match'));
      await _frames(tester);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(seen('lighthouse number 20'), isTrue);
    });

    testWidgets('dragging along the waveform seeks once, at the end', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'full'), notes: [_full()], models: _whisper);
      final bar = find.byType(PeaksBar);
      final g = await tester.startGesture(tester.getTopLeft(bar) + const Offset(20, 10));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_player!.seeks, isEmpty);
      expect(_player!.position.value, greaterThan(1000));
      await g.up();
      await tester.pump();
      expect(_player!.seeks, [_player!.position.value]);
    });

    testWidgets('a message leaves the player free', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'full'), notes: [_full()], models: _whisper);
      ScaffoldMessenger.of(tester.element(find.byType(CustomScrollView))).showSnackBar(const SnackBar(content: Text('Saved')));
      await _frames(tester);
      expect(tester.getBottomLeft(find.text('Saved')).dy, lessThan(tester.getTopLeft(find.byIcon(Icons.play_arrow_rounded)).dy));
    });

    testWidgets('"Add model" is offered only when there is none', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'full'), notes: [_full(engine: 'heuristic')], models: _whisper);
      expect(find.text('Add model'), findsOneWidget);
    });

    testWidgets('a recording that cannot be opened says so', (tester) async {
      await _pump(tester, const NoteDetailScreen(noteId: 'full'), notes: [_full()], models: _whisper, audioFailed: true);
      expect(find.text('Couldn’t open the audio of this note.'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    });
  });

  testWidgets('on a tablet the text keeps a readable width', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, const HomeScreen(), notes: [_full()], models: _whisper);
    expect(tester.getSize(find.byType(NoteCard)).width, 680);
    expect(tester.takeException(), isNull);
    // The empty side scrolls the page too.
    expect(tester.getSize(find.byType(CustomScrollView)).width, 1280);
  });

  testWidgets('the licence of the fonts is on the licences page', (tester) async {
    registerFontLicence();
    final fonts = await tester.runAsync(() => LicenseRegistry.licenses.where((e) => e.packages.contains('IBM Plex Mono')).first);
    expect(fonts!.paragraphs.map((p) => p.text).join(' '), contains('SIL OPEN FONT LICENSE'));
  });

  testWidgets('settings says when search by meaning has no model yet', (tester) async {
    await _pump(tester, const SettingsScreen(), models: _whisper);
    await tester.scrollUntilVisible(find.textContaining('Finds notes by what'), 200);
    expect(find.textContaining('Needs the search model'), findsOneWidget);
  });

  testWidgets('removing a model asks first', (tester) async {
    await _pump(tester, const ModelsScreen(), models: _whisper);
    final c = ProviderScope.containerOf(tester.element(find.byType(ModelsScreen)));
    final models = c.read(modelManagerProvider.notifier) as FakeModels;
    await tester.tap(find.text('Remove'));
    await _frames(tester);
    expect(find.text('Remove Whisper Base?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    expect(models.deleted, isEmpty);

    await tester.tap(find.text('Remove'));
    await _frames(tester);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Remove')));
    await _frames(tester);
    expect(models.deleted, ['whisper-base']);
  });

  testWidgets('tapping Start twice opens one home screen', (tester) async {
    // The phone grants what is asked.
    const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
    var asked = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(permissions, (call) async {
      asked++;
      return {for (final p in call.arguments as List<Object?>) p: 1};
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(permissions, null));
    await _pump(tester, const OnboardingScreen());
    await tester.ensureVisible(find.text('Start'));
    await tester.pump();
    await tester.tap(find.text('Start'));
    await tester.tap(find.text('Start'));
    await _frames(tester);
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
    expect(asked, 1);
  });

  // Nothing may run off its place: an overflow fails the test on its own.
  group('every screen fits', () {
    setUpAll(loadAppFonts);
    for (final locale in ['en', 'ar']) {
      for (final (mode, scale) in [(ThemeMode.light, 2.0), (ThemeMode.dark, 1.0)]) {
        for (final (name, screen) in <(String, Widget)>[
          ('home', const HomeScreen()),
          ('note', const NoteDetailScreen(noteId: 'full')),
          ('transcript', const NoteDetailScreen(noteId: 'full', query: 'a')),
          ('models', const ModelsScreen()),
          ('settings', const SettingsScreen()),
          ('onboarding', const OnboardingScreen()),
        ]) {
          testWidgets('$name, $locale, ${mode.name}, text ×$scale', (tester) async {
            tester.view.physicalSize = const Size(360, 640);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await _pump(tester, screen, notes: [_full(locale: locale)], models: _whisper, locale: Locale(locale), mode: mode, textScale: scale);
            final page = find.byType(Scrollable).first;
            for (var i = 0; i < 4; i++) {
              await tester.drag(page, const Offset(0, -400), warnIfMissed: false);
              await tester.pump(const Duration(milliseconds: 300));
            }
            expect(tester.takeException(), isNull);
            expect(_strayFonts(tester), isEmpty);
          });
        }
      }
    }
  });
}
