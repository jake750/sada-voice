// Renders the real screens to PNG files, in dark mode, with made-up notes, in
// both languages. No phone and no AI model needed.
//
//   flutter test tool/screenshots.dart --dart-define=OUT=C:\path\to\folder
//
// Not part of the tests: `flutter test` alone doesn't run it.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sada/app/providers.dart';
import 'package:sada/core/theme/app_theme.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/ai/transcript_timing.dart';
import 'package:sada/features/home/home_screen.dart';
import 'package:sada/features/models/model_manager.dart';
import 'package:sada/features/models/models_screen.dart';
import 'package:sada/features/note_detail/audio_controller.dart';
import 'package:sada/features/note_detail/note_detail_screen.dart';
import 'package:sada/features/recorder/record_screen.dart';
import 'package:sada/features/recorder/recorder_controller.dart';
import 'package:sada/l10n/gen/app_localizations.dart';

import '../test/support/fakes.dart';

const _out = String.fromEnvironment('OUT', defaultValue: 'build/screenshots');
// 410 wide, so that the pixels come out whole (1066 x 2379).
const _size = Size(410, 915);
const _ratio = 2.6;

/// A take that has been running for a while.
class _Recording extends RecorderController {
  @override
  RecorderState build() => const RecorderState();

  @override
  Future<void> start(RecordingLabels labels) async => state = RecorderState(
        phase: RecPhase.recording,
        noteId: 'n',
        elapsed: const Duration(minutes: 1, seconds: 24),
        levels: _wave(72, 5),
      );
}

/// Loudness that looks like speech: words, with short breaths between them.
List<double> _wave(int n, int seed) {
  final r = math.Random(seed);
  return [
    for (var i = 0; i < n; i++) (i % 11 > 8 ? .08 : .3 + .35 * math.sin(i / 2.3 + seed).abs() + .3 * r.nextDouble()).clamp(0.05, 1.0),
  ];
}

Note _note(
  String id, {
  required String lang,
  required int daysAgo,
  required int hour,
  required int minute,
  required int seconds,
  required String title,
  required String summary,
  required List<String> lines,
  List<NoteTask> tasks = const [],
  List<String> tags = const [],
}) {
  final now = DateTime.now();
  final each = seconds * 1000 ~/ lines.length;
  return Note(
    id: id,
    createdAt: DateTime(now.year, now.month, now.day - daysAgo, hour, minute),
    audioPath: '/demo/$id.wav',
    title: title,
    durationMs: seconds * 1000,
    language: lang,
    transcript: lines.join('\n'),
    segments: [
      for (final (i, t) in lines.indexed)
        TranscriptSegment(startMs: i * each, endMs: (i + 1) * each, text: t, words: spreadWords(t, i * each, (i + 1) * each)),
    ],
    summary: summary,
    tasks: tasks,
    tags: tags,
    status: NoteStatus.ready,
    brainEngine: 'qwen3.5-0.8b',
    peaks: _wave(48, id.hashCode % 97),
  );
}

final _notes = {
  'en': [
    _note(
      'meeting',
      lang: 'en',
      daysAgo: 0,
      hour: 9,
      minute: 12,
      seconds: 96,
      title: 'Spring launch meeting',
      summary: 'The launch stays on the first week of March. The budget does not change, and the new photos replace the old ones on the home page.',
      lines: [
        'Okay, quick note after the launch meeting.',
        'We are keeping the first week of March, nobody wants to move it.',
        'The budget stays the same as last year.',
        'I need to send Sarah the contract by Friday.',
        'Book the photographer for the new product photos.',
        'And remind Adam to check the home page before we publish.',
      ],
      tasks: const [
        NoteTask(text: 'Send Sarah the contract', due: 'by Friday'),
        NoteTask(text: 'Book the photographer'),
        NoteTask(text: 'Remind Adam to check the home page', done: true),
      ],
      tags: const ['work', 'launch'],
    ),
    _note(
      'walk',
      lang: 'en',
      daysAgo: 0,
      hour: 8,
      minute: 3,
      seconds: 41,
      title: 'Idea from the morning walk',
      summary: 'A small weekly letter with one story, one photo and one question for the readers.',
      lines: ['What if we send a small letter every week.', 'One story, one photo, and one question for the readers.'],
      tags: const ['ideas'],
    ),
    _note(
      'groceries',
      lang: 'en',
      daysAgo: 1,
      hour: 18,
      minute: 40,
      seconds: 18,
      title: 'Before the weekend',
      summary: 'Coffee, olive oil and bread, then pick up the repaired bike.',
      lines: ['Buy coffee, olive oil and bread.', 'Pick up the bike from the repair shop.'],
      tasks: const [NoteTask(text: 'Buy coffee, olive oil and bread'), NoteTask(text: 'Pick up the bike')],
      tags: const ['home'],
    ),
    _note(
      'lecture',
      lang: 'en',
      daysAgo: 1,
      hour: 11,
      minute: 25,
      seconds: 184,
      title: 'Lecture notes: how memory works',
      summary: 'Short, spaced reviews help more than one long session. Testing yourself works better than reading again.',
      lines: ['Short reviews spread over days help more than one long session.', 'Testing yourself works better than reading again.'],
      tags: const ['study'],
    ),
  ],
  'ar': [
    _note(
      'meeting',
      lang: 'ar',
      daysAgo: 0,
      hour: 9,
      minute: 12,
      seconds: 96,
      title: 'اجتماع إطلاق الربيع',
      summary: 'يبقى الإطلاق في الأسبوع الأول من مارس. لا تتغيّر الميزانية، وتحلّ الصور الجديدة محلّ القديمة في الصفحة الرئيسية.',
      lines: [
        'ملاحظة سريعة بعد اجتماع الإطلاق.',
        'سنبقى على الأسبوع الأول من مارس، ولا أحد يريد تأجيله.',
        'الميزانية كما كانت في العام الماضي.',
        'يجب أن أرسل العقد إلى سارة قبل يوم الجمعة.',
        'احجز المصوّر لصور المنتج الجديدة.',
        'وذكّر آدم بمراجعة الصفحة الرئيسية قبل النشر.',
      ],
      tasks: const [
        NoteTask(text: 'إرسال العقد إلى سارة', due: 'قبل يوم الجمعة'),
        NoteTask(text: 'حجز المصوّر'),
        NoteTask(text: 'تذكير آدم بمراجعة الصفحة الرئيسية', done: true),
      ],
      tags: const ['عمل', 'إطلاق'],
    ),
    _note(
      'walk',
      lang: 'ar',
      daysAgo: 0,
      hour: 8,
      minute: 3,
      seconds: 41,
      title: 'فكرة من مشي الصباح',
      summary: 'رسالة أسبوعية قصيرة فيها قصة وصورة وسؤال للقرّاء.',
      lines: ['ماذا لو أرسلنا رسالة قصيرة كل أسبوع؟', 'قصة واحدة وصورة واحدة وسؤال للقرّاء.'],
      tags: const ['أفكار'],
    ),
    _note(
      'groceries',
      lang: 'ar',
      daysAgo: 1,
      hour: 18,
      minute: 40,
      seconds: 18,
      title: 'قبل نهاية الأسبوع',
      summary: 'قهوة وزيت زيتون وخبز، ثم استلام الدراجة من التصليح.',
      lines: ['اشترِ القهوة وزيت الزيتون والخبز.', 'استلم الدراجة من محلّ التصليح.'],
      tasks: const [NoteTask(text: 'شراء القهوة وزيت الزيتون والخبز'), NoteTask(text: 'استلام الدراجة')],
      tags: const ['البيت'],
    ),
    _note(
      'lecture',
      lang: 'ar',
      daysAgo: 1,
      hour: 11,
      minute: 25,
      seconds: 184,
      title: 'محاضرة: كيف تعمل الذاكرة',
      summary: 'المراجعات القصيرة المتباعدة أنفع من جلسة طويلة واحدة، واختبار النفس أفضل من إعادة القراءة.',
      lines: ['المراجعات القصيرة الموزّعة على أيام أنفع من جلسة طويلة واحدة.', 'اختبار النفس أفضل من إعادة القراءة.'],
      tags: const ['دراسة'],
    ),
  ],
};

const _models = {
  'whisper-base': ModelState(ModelPhase.installed, received: 161252144, total: 161252144),
  'qwen3.5-0.8b': ModelState(ModelPhase.installed, received: 532517120, total: 532517120),
};

Future<void> _shoot(WidgetTester tester, String name, String lang, Widget screen, {String? search}) async {
  tester.view.physicalSize = _size * _ratio;
  tester.view.devicePixelRatio = _ratio;
  tester.view.padding = const FakeViewPadding(top: 32 * _ratio, bottom: 16 * _ratio);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * _ratio, bottom: 16 * _ratio);
  addTearDown(tester.view.reset);
  final prefs = await usedPrefs();
  final notes = _notes[lang]!;
  final shot = GlobalKey();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        appDirProvider.overrideWithValue(Directory.systemTemp),
        repositoryProvider.overrideWithValue(FakeRepository(notes)),
        notesProvider.overrideWith(() => FakeNotes(notes)),
        modelManagerProvider.overrideWith(() => FakeModels(_models)),
        recorderProvider.overrideWith(_Recording.new),
        noteAudioFactoryProvider.overrideWithValue(
          (path, {double initialSpeed = 1, void Function(double)? onSpeed}) => FakeNoteAudio(path, initialSpeed: initialSpeed, startMs: 34000),
        ),
      ],
      child: RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: ThemeMode.dark,
          locale: Locale(lang),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: screen,
        ),
      ),
    ),
  );
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  await settle();
  if (search != null) {
    await tester.enterText(find.byType(TextField), search);
    await settle();
    // Without the blinking cursor.
    FocusManager.instance.primaryFocus?.unfocus();
    await settle();
  }

  await tester.runAsync(() async {
    final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: _ratio);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File(p.join(_out, '$name-$lang.png'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(loadAppFonts);

  // [early] is said near the start, so the page doesn't scroll to show it.
  for (final (lang, word, early) in [('en', 'photo', 'March'), ('ar', 'الصفحة', 'مارس')]) {
    for (final (name, screen, search) in <(String, Widget, String?)>[
      ('home', const HomeScreen(), null),
      ('record', const RecordScreen(), null),
      ('summary', const NoteDetailScreen(noteId: 'meeting'), null),
      ('transcript', NoteDetailScreen(noteId: 'meeting', query: early), null),
      ('search', const HomeScreen(), word),
      ('models', const ModelsScreen(), null),
    ]) {
      testWidgets('$name-$lang', (tester) => _shoot(tester, name, lang, screen, search: search));
    }
  }
}
