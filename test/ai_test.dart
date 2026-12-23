import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/ai/embedder.dart';
import 'package:sada/features/ai/note_brain.dart';
import 'package:sada/features/ai/speech_to_text.dart';
import 'package:sada/features/ai/transcript_timing.dart';
import 'package:sada/features/note_detail/transcript_find.dart';

Note _note(String id, {String title = '', String transcript = '', List<String> tags = const [], Float32List? emb}) => Note(
      id: id,
      createdAt: DateTime(2026, 12, 17),
      audioPath: '/x/$id.wav',
      title: title,
      transcript: transcript,
      tags: tags,
      embedding: emb,
    );

void main() {
  group('transcript timing', () {
    test('spreads words over the chunk, contiguous and in order', () {
      final w = spreadWords('call the dentist tomorrow', 1000, 3000);
      expect(w.map((e) => e.text), ['call', 'the', 'dentist', 'tomorrow']);
      expect(w.first.startMs, 1000);
      expect(w.last.endMs, 3000);
      for (var i = 1; i < w.length; i++) {
        expect(w[i].startMs, w[i - 1].endMs);
      }
      // Longer words get more time.
      expect(w[2].endMs - w[2].startMs, greaterThan(w[1].endMs - w[1].startMs));
    });

    test('handles Arabic text and empty input', () {
      expect(spreadWords('', 0, 100), isEmpty);
      final w = spreadWords('لازم نكلم الطبيب غدوة', 0, 2000);
      expect(w, hasLength(4));
      expect(w[0].text, 'لازم');
    });

    test('wordAt finds the playing word by binary search', () {
      final w = spreadWords('one two three four', 0, 4000);
      expect(wordAt(w, -5), -1);
      expect(wordAt(w, 0), 0);
      expect(wordAt(w, 3999), 3);
      expect(wordAt(w, w[2].startMs + 1), 2);
    });

    test('retiming an edited line keeps its time span', () {
      final seg = TranscriptSegment(startMs: 500, endMs: 1500, text: 'helo wrld', words: spreadWords('helo wrld', 500, 1500));
      final fixed = retimeSegment(seg, ' hello world ');
      expect(fixed.text, 'hello world');
      expect(fixed.words.first.startMs, 500);
      expect(fixed.words.last.endMs, 1500);
    });

    test('Whisper clean-up drops sound tags and silence hallucinations', () {
      expect(cleanWhisperText(' [Music]  hello   there '), 'hello there');
      expect(cleanWhisperText('Thank you.'), '');
      expect(cleanWhisperText(' 1/2" '), '');
      expect(cleanWhisperText('…'), '');
      expect(cleanWhisperText('موعد 3 مساء'), 'موعد 3 مساء');
    });

    test('an invented sign-off is dropped however it is written', () {
      for (final s in ['Thank you', 'thanks for watching!', 'شكرًا للمشاهدة', 'شكرا لكم.']) {
        expect(cleanWhisperText(s), '', reason: s);
      }
      expect(cleanWhisperText('Thank you Sarah'), 'Thank you Sarah');
    });

    test('a phrase Whisper got stuck on is kept once', () {
      expect(collapseLoops(List.filled(8, 'شكرا').join(' ')), 'شكرا');
      expect(collapseLoops('${List.filled(4, 'I said yes').join(' ')} then left'), 'I said yes then left');
      // People do repeat themselves.
      expect(collapseLoops('no no no I mean it'), 'no no no I mean it');
      expect(collapseLoops('call him call him today'), 'call him call him today');
      expect(collapseLoops(''), '');
    });

    test('silence is not sent to Whisper', () {
      expect(hasAudibleSound(Float32List(16000), 16000), isFalse);
      final tone = Float32List.fromList(List.generate(16000, (i) => i.isEven ? .2 : -.2));
      expect(hasAudibleSound(tone, 16000), isTrue);
    });
  });

  group('heuristic brain', () {
    const brain = HeuristicBrain();

    test('the real emulator transcript gives clean tasks', () async {
      final segs = [
        const TranscriptSegment(startMs: 0, endMs: 3000, text: 'Quick notes from the budget call with Sarah', words: []),
        const TranscriptSegment(startMs: 3000, endMs: 21000, text: "We agreed to keep the launch in March. But marketing needs another \$2,000 for the video. I need to email Sarah the revised budget by Friday. Don't forget to book the meeting room for Tuesday morning and ask Omar to send the supplier quotes before the weekend.", words: []),
      ];
      final text = joinSegments(segs);
      expect(text, contains('Sarah. We agreed'));
      final out = await brain.think(text);
      expect(out.tasks.map((t) => t.text), [
        'Email Sarah the revised budget by Friday',
        'Book the meeting room for Tuesday morning and ask Omar to send the supplier quotes before the weekend',
      ]);
      expect(out.tasks.first.due, 'by Friday');
      expect(out.title, 'Quick notes from the budget call with Sarah');
    });

    test('a long first sentence is cut without a dangling filler word', () async {
      final out = await brain.think('Notes from the long planning session with the whole design team about the launch.');
      expect(out.title, 'Notes from the long planning session…');
    });

    test('a bare verb is a task only at the start of a sentence', () async {
      final out = await brain.think('Call the bank about the card. The call with the bank went fine.');
      expect(out.tasks.single.text, 'Call the bank about the card');
    });

    test('unpunctuated Arabic from Whisper is split into tasks', () async {
      final out = await brain.think(
        'ملاحظات سريعة بعد اجتمع اليوم مع فريق التصميم نتفقنا على أن نتلقى النسخة الجديدة من الموقع في بداية الشهر القادمي '
        'يجب أن أرسل الملفات النهاية إلى أحمد أقبل يوم الخميسي ولا تنسى أن تحجز قاعة الإجتمعات ليوم الأحدة وأن تتصل بالمقبات لتأكيد موعد التسليم',
      );
      expect(out.tasks.map((t) => t.text), [
        'أرسل الملفات النهاية إلى أحمد أقبل يوم الخميسي',
        'تحجز قاعة الإجتمعات ليوم الأحدة وأن تتصل بالمقبات لتأكيد موعد التسليم',
      ]);
      expect(out.tasks.map((t) => t.due), ['الخميس', 'الأحد']);
    });

    test('Arabic lead-ins are dropped from the task', () async {
      final out = await brain.think('كان يوما طويلا. يجب أن أرسل الملفات إلى أحمد قبل يوم الخميس.');
      expect(out.tasks.single.text, 'أرسل الملفات إلى أحمد قبل يوم الخميس');
      expect(out.tasks.single.due, 'الخميس');
    });

    test('finds English tasks with their due words', () async {
      final out = await brain.think(
        'The meeting went well overall. I need to email Sara the budget by Friday. '
        'We talked about the launch plan for a while. Don\'t forget to book the room for tomorrow.',
      );
      expect(out.engine, 'heuristic');
      expect(out.tasks.map((t) => t.text).join('|'), contains('Email Sara the budget'));
      expect(out.tasks.firstWhere((t) => t.text.contains('Email')).due, contains('Friday'));
      expect(out.tasks.map((t) => t.text), contains('Book the room for tomorrow'));
      expect(out.title, isNotEmpty);
      expect(out.summary, isNotEmpty);
    });

    test('finds Maghrebi and MSA cue phrases', () async {
      final out = await brain.think('اليوم كان نهار طويل في الخدمة. خاصني نشري الدواء لأمي غدوة. ويجب أن أراجع التقرير قبل الاجتماع.');
      expect(out.tasks, hasLength(2));
      expect(out.tasks.first.due, 'غدوة');
    });

    test('cue words inside other words are not tasks', () async {
      // Each sentence hid a cue: كلم in الكلمة, سجل in المسجلة, اشتري in
      // اشتريت and تذكر in تذكرة, اتصل in اتصلت; "I'll be", "to do" and
      // "let's see" are not actions.
      final ar = await brain.think('كتبت الكلمة الجديدة في الدرس. المحاضرة المسجلة كانت واضحة. اشتريت تذكرة القطار أمس. اتصلت بي أمي في المساء.');
      expect(ar.tasks, isEmpty);
      final en = await brain.think("I'll be honest, the demo went well. We talked about what to do next quarter. Let's see how it goes.");
      expect(en.tasks, isEmpty);
    });

    test('whole-word Arabic cues and action-verb English cues still count', () async {
      final ar = await brain.think('لازم نكلم المورد غدا. وكلم أحمد على الفاتورة.');
      expect(ar.tasks, hasLength(2));
      final en = await brain.think("I'll call the landlord tomorrow. Let's book the venue for Friday.");
      expect(en.tasks.map((t) => t.text), ["I'll call the landlord tomorrow", "Let's book the venue for Friday"]);
    });

    test('empty transcript gives an empty result', () async {
      final out = await brain.think('   ');
      expect(out.title, isEmpty);
      expect(out.tasks, isEmpty);
    });

    test('a note of one short word still gets a summary', () async {
      expect((await brain.think('Hi')).summary, 'Hi');
    });

    test('a long meeting keeps all its tasks, each once', () async {
      final many = [for (var i = 1; i <= 12; i++) 'I need to call client number $i.'].join(' ');
      expect((await brain.think(many)).tasks, hasLength(12));
      expect((await brain.think('I need to call Sam. I need to call Sam. The rest can wait.')).tasks, hasLength(1));
    });

    test('a run of speech with no punctuation is not its own summary', () async {
      final out = await brain.think('the project is going well ' * 60);
      expect(out.summary.length, lessThanOrEqualTo(321));
      expect(out.summary, endsWith('…'));
    });
  });

  group('LLM output parsing', () {
    test('parses strict JSON', () {
      final out = BrainPrompt.parse(
        '{"title":"Budget call","summary":"We agreed on the Q1 budget.","tasks":[{"text":"Email Sara","due":"Friday"},{"text":"Book room","due":null}],"tags":["Work","#budget"]}',
        'qwen3.5-0.8b',
      )!;
      expect(out.title, 'Budget call');
      expect(out.tasks, hasLength(2));
      expect(out.tasks[0].due, 'Friday');
      expect(out.tasks[1].due, isNull);
      expect(out.tags, ['work', 'budget']);
      expect(out.engine, 'qwen3.5-0.8b');
    });

    test('tolerates prose around the JSON and string tasks', () {
      final out = BrainPrompt.parse('Sure! Here it is:\n```json\n{"title":"«مكالمة»","summary":"ملخص","tasks":["اتصل بأحمد"],"tags":[]}\n```', 'm')!;
      expect(out.title, 'مكالمة');
      expect(out.tasks.single.text, 'اتصل بأحمد');
    });

    test('task text from the model starts with a capital', () {
      final out = BrainPrompt.parse('{"title":"Budget Call","summary":"s","tasks":[{"text":"email Sarah the budget","due":"Friday"},"book the room"],"tags":[]}', 'm')!;
      expect(out.tasks.map((t) => t.text), ['Email Sarah the budget', 'Book the room']);
    });

    test('spoken tasks come first; new model tasks are added only if they were said', () {
      const transcript = 'Email Sarah by Friday about the budget, ask Omar for quotes, and the printer needs new toner.';
      const model = BrainOutput(
        title: 'Budget Call',
        summary: 's',
        tasks: [
          NoteTask(text: 'Email Sarah'), // the same as a spoken task
          NoteTask(text: 'Order toner for the printer'), // said, with no cue phrase
          NoteTask(text: 'Plan the company retreat'), // never said
        ],
        tags: ['budget'],
        engine: 'qwen',
      );
      const spoken = BrainOutput(title: 't', summary: 'x', tasks: [NoteTask(text: 'Email Sarah by Friday'), NoteTask(text: 'Ask Omar for quotes')], tags: [], engine: 'heuristic');
      final merged = mergeWithSpoken(model, spoken, transcript: transcript);
      expect(merged.title, 'Budget Call');
      expect(merged.engine, 'qwen');
      expect(merged.tasks.map((t) => t.text), ['Email Sarah by Friday', 'Ask Omar for quotes', 'Order toner for the printer']);
      const none = BrainOutput(title: 't', summary: 'x', tasks: [], tags: [], engine: 'heuristic');
      expect(mergeWithSpoken(model, none, transcript: transcript).tasks.map((t) => t.text), ['Email Sarah', 'Order toner for the printer']);
    });

    test('an Arabic model task that rephrases a spoken one is not added twice', () {
      const transcript = 'لازم نرسل الملفات لأحمد قبل الخميس';
      const model = BrainOutput(title: 't', summary: 's', tasks: [NoteTask(text: 'إرسال ملفات احمد')], tags: [], engine: 'qwen');
      const spoken = BrainOutput(title: 't', summary: 'x', tasks: [NoteTask(text: 'نرسل الملفات لأحمد قبل الخميس')], tags: [], engine: 'heuristic');
      expect(mergeWithSpoken(model, spoken, transcript: transcript).tasks, hasLength(1));
    });

    test('a title that copies the instruction is dropped for the transcript title', () {
      final out = BrainPrompt.parse('{"title":"3 to 7 words","summary":"ملخص","tasks":[],"tags":[]}', 'm')!;
      expect(out.title, isEmpty);
      const spoken = BrainOutput(title: 'ملاحظات سريعة بعد الاجتماع', summary: 'x', tasks: [], tags: [], engine: 'heuristic');
      expect(mergeWithSpoken(out, spoken, transcript: 'ملاحظات سريعة بعد الاجتماع').title, 'ملاحظات سريعة بعد الاجتماع');
      expect(BrainPrompt.parse('{"title":"Budget call with Sarah","summary":"s","tasks":[],"tags":[]}', 'm')!.title, 'Budget call with Sarah');
    });

    test('rejects broken or empty output', () {
      expect(BrainPrompt.parse('no json here', 'm'), isNull);
      expect(BrainPrompt.parse('{"title": "x", "summary": ', 'm'), isNull);
      expect(BrainPrompt.parse('{"title":"","summary":"","tasks":[],"tags":[]}', 'm'), isNull);
    });

    test('long transcripts keep the start and the end', () {
      final long = '${'a' * 5000}MIDDLE${'b' * 5000}THE END';
      final prompt = BrainPrompt.user(long);
      expect(prompt.length, lessThan(BrainPrompt.maxTranscriptChars + 100));
      expect(prompt, contains('THE END'));
      expect(prompt, isNot(contains('MIDDLE')));
    });

    test('what matters in the middle of a long transcript reaches the model', () {
      final talk = 'We talked about the weather and the trip for a while. ' * 100;
      final prompt = BrainPrompt.user('$talk I need to email Sarah the contract by Friday. $talk');
      expect(prompt, contains('email Sarah the contract by Friday'));
      expect(prompt.length, lessThan(BrainPrompt.maxTranscriptChars + 100));
    });

    test('a model answer without a summary takes the one from the transcript', () {
      const model = BrainOutput(title: 'Budget call', summary: '', tasks: [], tags: [], engine: 'qwen');
      const spoken = BrainOutput(title: 't', summary: 'We agreed on March.', tasks: [], tags: [], engine: 'heuristic');
      expect(mergeWithSpoken(model, spoken, transcript: 'We agreed on March.').summary, 'We agreed on March.');
    });

    test('a few words are not worth waking the model for', () {
      expect(BrainPrompt.worthAsking('Buy milk'), isFalse);
      expect(BrainPrompt.worthAsking('We agreed to keep the launch in March'), isTrue);
    });
  });

  group('search', () {
    test('Arabic normalisation folds hamza forms and harakat', () {
      expect(normalizeForSearch('إجتماعٌ'), normalizeForSearch('اجتماع'));
      expect(normalizeForSearch('مدرسة'), normalizeForSearch('مدرسه'));
    });

    test('cosine similarity', () {
      final a = Float32List.fromList([1, 0, 0]);
      expect(cosine(a, Float32List.fromList([1, 0, 0])), closeTo(1, 1e-6));
      expect(cosine(a, Float32List.fromList([0, 1, 0])), closeTo(0, 1e-6));
      expect(cosine(a, Float32List.fromList([1, 0])), 0);
    });

    test('keyword hits rank above meaning-only hits, which beat the threshold', () {
      final q = Float32List.fromList([1, 0]);
      final notes = [
        _note('meaning', title: 'Dentist', emb: Float32List.fromList([.9, .1])),
        _note('keyword', transcript: 'remember the budget meeting', emb: Float32List.fromList([0, 1])),
        _note('nothing', transcript: 'groceries', emb: Float32List.fromList([0, 1])),
      ];
      final hits = rankNotes(notes, 'budget', queryVector: q);
      expect(hits.map((h) => h.note.id), ['keyword', 'meaning']);
      expect(hits.first.keyword, isTrue);
      expect(hits.first.snippet, contains('budget'));
    });

    test('a meaning-only match far below the best one is dropped', () {
      final q = Float32List.fromList([1, 0]);
      final notes = [
        _note('close', title: 'Budget', emb: Float32List.fromList([.95, .31])),
        _note('near', title: 'Invoice', emb: Float32List.fromList([.92, .39])),
        _note('weaker', title: 'Website', emb: Float32List.fromList([.6, .8])),
      ];
      expect(rankNotes(notes, 'money', queryVector: q).map((h) => h.note.id), ['close', 'near']);
    });

    test('keyword-only search without vectors', () {
      final notes = [_note('a', transcript: 'لازم نمشي للاجتماع'), _note('b', transcript: 'nothing')];
      expect(rankNotes(notes, 'الإجتماع').map((h) => h.note.id), ['a']);
      expect(rankNotes(notes, '').length, 2);
    });

    test('digits, accents and case do not matter', () {
      expect(normalizeForSearch('٣'), '3');
      expect(normalizeForSearch('Réunion'), 'reunion');
      expect(rankNotes([_note('a', transcript: 'الموعد الساعة ٣')], '3').single.note.id, 'a');
    });

    test('several words are found wherever they are, short ones only whole', () {
      expect(SearchTerms('budget in').mark('the budget meeting in Berlin'), [
        ('the ', false),
        ('budget', true),
        (' meeting ', false),
        ('in', true),
        (' Berlin', false),
      ]);
      expect(SearchTerms('zebra').mark('no such word'), [('no such word', false)]);
    });

    test('the snippet is where the words meet, cut between words', () {
      final text = '${'filler ' * 20}budget ${'word ' * 20}the budget for Friday ${'tail ' * 20}'.trim();
      final snippet = SearchTerms('budget friday').snippet(text)!;
      expect(snippet, contains('the budget for Friday'));
      expect(snippet, startsWith('…word'));
      expect(snippet, endsWith('tail…'));
      // Found by its title: there is nothing to quote from the transcript.
      expect(rankNotes([_note('a', title: 'Budget', transcript: 'numbers')], 'budget').single.snippet, isNull);
    });

    test('find in transcript marks each word that was said, two words at once', () {
      TranscriptSegment line(String t, int from) => TranscriptSegment(startMs: from, endMs: from + 2000, text: t, words: spreadWords(t, from, from + 2000));
      final segs = [line('the budget call', 0), line('a budget for March', 2000)];
      final find = TranscriptFind();
      final found = find(segs, 'budget march');
      expect(found.map((w) => w.text), ['budget', 'budget', 'March']);
      expect(identical(find(segs, 'budget march'), found), isTrue);
      expect(find(segs, '  '), isEmpty);
    });
  });
}
