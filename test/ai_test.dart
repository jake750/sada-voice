import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sada/domain/note.dart';
import 'package:sada/features/ai/embedder.dart';
import 'package:sada/features/ai/note_brain.dart';
import 'package:sada/features/ai/speech_to_text.dart';
import 'package:sada/features/ai/transcript_timing.dart';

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
    });
  });

  group('heuristic brain', () {
    const brain = HeuristicBrain();

    test('finds English tasks with their due words', () async {
      final out = await brain.think(
        'The meeting went well overall. I need to email Sara the budget by Friday. '
        'We talked about the launch plan for a while. Don\'t forget to book the room for tomorrow.',
      );
      expect(out.engine, 'heuristic');
      expect(out.tasks.map((t) => t.text).join('|'), contains('email Sara'));
      expect(out.tasks.firstWhere((t) => t.text.contains('email')).due, contains('Friday'));
      expect(out.tasks.any((t) => t.text.contains('book the room')), isTrue);
      expect(out.title, isNotEmpty);
      expect(out.summary, isNotEmpty);
    });

    test('finds Maghrebi and MSA cue phrases', () async {
      final out = await brain.think('اليوم كان نهار طويل في الخدمة. خاصني نشري الدواء لأمي غدوة. ويجب أن أراجع التقرير قبل الاجتماع.');
      expect(out.tasks, hasLength(2));
      expect(out.tasks.first.due, 'غدوة');
    });

    test('empty transcript gives an empty result', () async {
      final out = await brain.think('   ');
      expect(out.title, isEmpty);
      expect(out.tasks, isEmpty);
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

    test('rejects broken or empty output', () {
      expect(BrainPrompt.parse('no json here', 'm'), isNull);
      expect(BrainPrompt.parse('{"title": "x", "summary": ', 'm'), isNull);
      expect(BrainPrompt.parse('{"title":"","summary":"","tasks":[],"tags":[]}', 'm'), isNull);
    });

    test('long transcripts keep the start and the end', () {
      final long = 'a' * 5000 + 'MIDDLE' + 'b' * 5000 + 'THE END';
      final prompt = BrainPrompt.user(long);
      expect(prompt.length, lessThan(BrainPrompt.maxTranscriptChars + 100));
      expect(prompt, contains('THE END'));
      expect(prompt, isNot(contains('MIDDLE')));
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

    test('keyword-only search without vectors', () {
      final notes = [_note('a', transcript: 'لازم نمشي للاجتماع'), _note('b', transcript: 'nothing')];
      expect(rankNotes(notes, 'الإجتماع').map((h) => h.note.id), ['a']);
      expect(rankNotes(notes, '').length, 2);
    });
  });
}
