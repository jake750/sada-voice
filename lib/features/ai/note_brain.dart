import 'dart:convert';
import 'dart:math' as math;

import '../../domain/note.dart';

class BrainOutput {
  const BrainOutput({required this.title, required this.summary, required this.tasks, required this.tags, required this.engine});
  final String title;
  final String summary;
  final List<NoteTask> tasks;
  final List<String> tags;

  /// Model id, or 'heuristic'.
  final String engine;
}

/// Tasks quoted from what was said beat tasks a small model rephrased: on
/// the emulator Qwen3.5 0.8B dropped one of three tasks in English and
/// invented one in Arabic, while the cue-phrase tasks were complete. The
/// model keeps the title, summary and tags, and supplies tasks only when no
/// cue phrase was found.
/// A model title that was rejected (empty) falls back to the transcript's.
BrainOutput mergeWithSpoken(BrainOutput model, BrainOutput spoken) => BrainOutput(
      title: model.title.isEmpty ? spoken.title : model.title,
      summary: model.summary,
      tasks: spoken.tasks.isEmpty ? model.tasks : spoken.tasks,
      tags: model.tags,
      engine: model.engine,
    );

/// Turns a transcript into a title, summary, tasks and tags.
abstract interface class NoteBrain {
  String get id;
  Future<BrainOutput> think(String transcript, {String? language});
}

/// Works with no model at all: extractive summary + cue-phrase task finder.
///
/// Good enough to make the app useful before the user downloads an LLM, and
/// the fallback whenever the LLM returns something we can't parse.
class HeuristicBrain implements NoteBrain {
  const HeuristicBrain();

  @override
  String get id => 'heuristic';

  static final _sentenceSplit = RegExp(r'(?<=[.!?؟。])\s+|\n+|(?<=[،,])\s+(?=(?:and then|then|ثم|وبعدين|ومن بعد)\b)');

  // English + MSA + Maghrebi/Egyptian cue phrases that introduce an action.
  static final _taskCues = RegExp(
    r"\b(i need to|i have to|i've got to|i must|i should|we need to|we should|remember to|don't forget to|dont forget to|remind me to|todo|to do|make sure to|let's|i'll|i will)\b"
    r'|(لازم|لازمني|خاصني|خصني|يلزمني|يجب|ينبغي|لا تنس|ما تنساش|ماتنساش|متنساش|نسيت ما|تذكر|تفكر|نتفكر|باش ن|بش ن|هنعمل|حنعمل|عايز ا|عاوز ا|محتاج ا|اتصل|كلم|اشتري|نشري|نبعث|ابعث|ادفع|احجز|سجل)',
    caseSensitive: false,
  );

  // Bare verbs only count as a task when they open the sentence ("Call the
  // bank"), so "the budget call" or "an email from Sara" stay plain notes.
  static final _imperative = RegExp(
    r'^(?:(?:so|and|then|please|also|ok|okay)\s+)*(call|email|text|buy|send|book|pay|finish|submit|schedule|ask|check|order|pick up|reply)\b',
    caseSensitive: false,
  );

  // Lead-ins dropped from a task so it reads as the action itself.
  static final _leadIn = RegExp(
    r"^(?:(?:so|and|then|also|ok|okay)\s+)*(?:i need to|i have to|i've got to|i must|i should|we need to|we should|remember to|don't forget to|dont forget to|remind me to|make sure to|please)\s+"
    r'|^(?:و)?(?:لازم|لازمني|خاصني|خصني|يلزمني|يجب أن|يجب ان|ينبغي أن|لا تنس أن|لا تنسى أن|ما تنساش|ماتنساش|متنساش)\s+',
    caseSensitive: false,
  );

  // Whisper rarely punctuates Arabic. Long unpunctuated runs are cut before
  // a phrase that usually opens a new thought, so tasks come out one by one.
  static final _softBreak = RegExp(
    r"\s+(?=(?:(?:و|ف)?(?:يجب|لازم|لازمني|خاصني|خصني|ينبغي|لا تنس|ما تنساش|ماتنساش|متنساش|اتفقنا|ثم|بعدين)|(?:and |so |then )?(?:i need to|we need to|i have to|don't forget|remember to|we agreed)))",
    caseSensitive: false,
  );

  static final _dueCues = RegExp(
    r'\b(today|tonight|tomorrow|this week|next week|monday|tuesday|wednesday|thursday|friday|saturday|sunday|by \w+)\b'
    r'|(اليوم|الليلة|غدوة|غدا|بكرة|بكره|الأسبوع الجاي|الاسبوع القادم|السمانة الجاية|الاثنين|الإثنين|الثلاثاء|الأربعاء|الاربعاء|الخميس|الجمعة|السبت|الأحد|الاحد)',
    caseSensitive: false,
  );

  static const _stop = {
    'the', 'a', 'an', 'and', 'or', 'but', 'to', 'of', 'in', 'on', 'for', 'is', 'it', 'that', 'this', 'i', 'we', 'you',
    'so', 'just', 'like', 'um', 'uh', 'be', 'was', 'are', 'with', 'at', 'have', 'my', 'me', 'our', 'can', 'will', 'then',
    'في', 'من', 'على', 'إلى', 'الى', 'عن', 'أن', 'ان', 'هذا', 'هذه', 'و', 'يا', 'ما', 'لا', 'هو', 'هي', 'انا', 'أنا',
    'باش', 'بش', 'برشا', 'كيفاش', 'اللي', 'إلي', 'الي', 'فما', 'زادة', 'ثم', 'كان', 'مع', 'كل', 'شي', 'حاجة', 'يعني',
    'بعد', 'قبل', 'لكن', 'بس', 'ده', 'دي', 'دا', 'عشان', 'علشان', 'كمان', 'مش', 'موش', 'ماشي',
  };

  @override
  Future<BrainOutput> think(String transcript, {String? language}) async {
    final text = transcript.trim();
    if (text.isEmpty) {
      return const BrainOutput(title: '', summary: '', tasks: [], tags: [], engine: 'heuristic');
    }
    final sentences = [
      for (final s in text.split(_sentenceSplit))
        ...(s.split(RegExp(r'\s+')).length > 18 ? s.split(_softBreak) : [s]),
    ].map((s) => s.trim()).where((s) => s.length > 2).toList();
    final freq = <String, int>{};
    for (final w in _words(text)) {
      freq[w] = (freq[w] ?? 0) + 1;
    }

    double score(String s) {
      final ws = _words(s).toList();
      if (ws.isEmpty) return 0;
      final sum = ws.fold<int>(0, (a, w) => a + (freq[w] ?? 0));
      return sum / math.sqrt(ws.length);
    }

    final ranked = [...sentences]..sort((a, b) => score(b).compareTo(score(a)));
    final keep = ranked.take(sentences.length <= 3 ? 1 : 2).toSet();
    final summary = sentences.where(keep.contains).join(' ');

    final tasks = <NoteTask>[];
    for (final s in sentences) {
      if ((_taskCues.hasMatch(s) || _imperative.hasMatch(s)) && tasks.length < 8) {
        final due = _dueCues.firstMatch(s)?.group(0);
        tasks.add(NoteTask(text: _tidyTask(s), due: due));
      }
    }

    final tags = (freq.entries.where((e) => e.value > 1 && e.key.length > 3).toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .take(3)
        .map((e) => e.key)
        .toList();

    return BrainOutput(
      title: _titleFrom(sentences.isEmpty ? text : sentences.first),
      summary: summary,
      tasks: tasks,
      tags: tags,
      engine: id,
    );
  }

  Iterable<String> _words(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.length > 1 && !_stop.contains(w));

  static String _tidyTask(String s) {
    var t = s.replaceFirst(_leadIn, '');
    t = t.replaceAll(RegExp(r'^(so|and|okay|ok|then|و|ثم|يعني)\s+', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'[.،,؛;]+$'), '');
    if (t.length > 140) t = '${t.substring(0, 137).trimRight()}…';
    return t.isEmpty ? s : t[0].toUpperCase() + t.substring(1);
  }

  static String _titleFrom(String s) {
    final all = s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    // A short first sentence is the title as is; a long one is cut near 7 words.
    final words = all.take(all.length <= 9 ? 9 : 7).toList();
    final cut = all.length > words.length;
    // A cut title shouldn't end on a word that only leads into the next one.
    while (cut && words.length > 3 && _titleFiller.contains(words.last.toLowerCase())) {
      words.removeLast();
    }
    var t = words.join(' ').replaceAll(RegExp(r'[.،,؛;:!?؟]+$'), '');
    if (cut) t = '$t…';
    return t;
  }

  static const _titleFiller = {
    'a', 'an', 'the', 'and', 'or', 'with', 'to', 'of', 'for', 'in', 'on', 'at', 'from', 'about', 'by', 'that',
    'و', 'مع', 'في', 'من', 'على', 'إلى', 'الى', 'عن', 'أن', 'ان', 'اللي', 'التي', 'الذي',
  };
}

/// Prompt + parsing for the LLM brain, kept free of the native engine so it
/// can be unit tested.
abstract final class BrainPrompt {
  static const maxTranscriptChars = 6000;

  static String system(String? language) {
    final lang = switch (language) {
      'ar' => 'Arabic (keep dialect words as spoken, write the summary in clear Arabic)',
      'en' => 'English',
      _ => 'the same language as the transcript',
    };
    return 'You turn a personal voice note into structured notes. '
        'Write everything in $lang. '
        'Use only facts from the transcript; never invent people, dates or tasks. '
        'title: a short headline naming what the note is about, no quotes. '
        'summary: 1 to 3 short sentences. '
        'tasks: concrete actions the speaker intends to do, each starting with a verb; empty list if none; '
        'due: the time words the speaker used, or null. '
        'tags: 1 to 3 lowercase topic words. '
        'Reply with JSON only.';
  }

  static String user(String transcript) {
    var t = transcript.trim();
    if (t.length > maxTranscriptChars) {
      // Keep the start and the end: notes tend to end with the to-dos.
      t = '${t.substring(0, maxTranscriptChars * 2 ~/ 3)} … ${t.substring(t.length - maxTranscriptChars ~/ 3)}';
    }
    return 'Transcript:\n"""\n$t\n"""';
  }

  static const schema = {
    'type': 'json_schema',
    'json_schema': {
      'schema': {
        'type': 'object',
        'properties': {
          'title': {'type': 'string'},
          'summary': {'type': 'string'},
          'tasks': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'text': {'type': 'string'},
                'due': {
                  'type': ['string', 'null'],
                },
              },
              'required': ['text'],
            },
          },
          'tags': {
            'type': 'array',
            'items': {'type': 'string'},
          },
        },
        'required': ['title', 'summary', 'tasks', 'tags'],
      },
    },
  };

  /// Parses model output defensively. Returns null when unusable.
  static final _echoesInstruction = RegExp(
    r'\b\d+\s*(to|-)\s*\d+\s*words?\b|\bno quotes\b|\bshort headline\b|^(title|headline)$',
    caseSensitive: false,
  );

  static String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static BrainOutput? parse(String raw, String engine) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final j = jsonDecode(raw.substring(start, end + 1));
      if (j is! Map<String, dynamic>) return null;
      var title = (j['title'] as String? ?? '').trim();
      // Small models sometimes copy the instruction instead of following it
      // (Qwen3.5 0.8B titled an Arabic note "3 to 7 words").
      if (_echoesInstruction.hasMatch(title)) title = '';
      final summary = (j['summary'] as String? ?? '').trim();
      if (title.isEmpty && summary.isEmpty) return null;
      final tasks = <NoteTask>[];
      for (final t in (j['tasks'] as List? ?? const [])) {
        if (t is Map && t['text'] is String && (t['text'] as String).trim().isNotEmpty) {
          final due = t['due'];
          tasks.add(NoteTask(
            text: _capital((t['text'] as String).trim()),
            due: due is String && due.trim().isNotEmpty && due.toLowerCase() != 'null' ? due.trim() : null,
          ));
        } else if (t is String && t.trim().isNotEmpty) {
          tasks.add(NoteTask(text: _capital(t.trim())));
        }
      }
      final tags = (j['tags'] as List? ?? const [])
          .whereType<String>()
          .map((s) => s.trim().toLowerCase().replaceAll('#', ''))
          .where((s) => s.isNotEmpty && s.length <= 24)
          .toSet()
          .take(3)
          .toList();
      return BrainOutput(
        title: title.replaceAll(RegExp(r'^["«“]+|["»”]+$'), ''),
        summary: summary,
        tasks: tasks.take(10).toList(),
        tags: tags,
        engine: engine,
      );
    } on FormatException {
      return null;
    }
  }
}
