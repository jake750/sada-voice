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

/// The most tasks kept for one note. It was eight, and a long meeting lost
/// the rest without a word.
const maxTasks = 20;

/// Tasks quoted from what was said come first: on the emulator Qwen3.5 0.8B
/// dropped one of three tasks in English and invented one in Arabic, while
/// the cue-phrase tasks were complete. The model's tasks are added when they
/// are new (not the same action in other words) and grounded (most of their
/// words were actually said), so one stray cue phrase can't wipe out a good
/// model list and an invented task can't slip in. The model keeps the title,
/// summary and tags; an empty (or rejected) title or summary falls back to
/// the one made from the transcript.
BrainOutput mergeWithSpoken(BrainOutput model, BrainOutput spoken, {required String transcript}) {
  final said = _contentWords(transcript).toSet();
  final tasks = [...spoken.tasks];
  for (final t in model.tasks) {
    final words = _contentWords(t.text).toSet();
    if (words.isEmpty) continue;
    final grounded = words.where(said.contains).length / words.length >= .5;
    final dupe = tasks.any((s) => _overlap(words, _contentWords(s.text).toSet()) >= .5);
    if (grounded && !dupe && tasks.length < maxTasks) tasks.add(t);
  }
  return BrainOutput(
    title: model.title.isEmpty ? spoken.title : model.title,
    summary: model.summary.isEmpty ? spoken.summary : model.summary,
    tasks: tasks,
    tags: model.tags,
    engine: model.engine,
  );
}

/// Words that carry meaning, folded so "إرسال" and "ارسال" compare equal.
Iterable<String> _contentWords(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[\u064B-\u0652\u0640]'), '')
    .replaceAll(RegExp('[\u0622\u0623\u0625\u0671]'), '\u0627')
    .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
    .split(RegExp(r'\s+'))
    .map((w) => w.length > 4 && w.startsWith('\u0627\u0644') ? w.substring(2) : w)
    .where((w) => w.length > 2 && !HeuristicBrain.stopWords.contains(w));

double _overlap(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  return a.intersection(b).length / (a.length < b.length ? a.length : b.length);
}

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
  // "I'll" and "let's" count only before an action verb ("I'll be honest"
  // is not a task), and "to do" was dropped ("what to do next"). Arabic cues
  // are whole words (with an optional و/ف in front): without the boundaries
  // "كلم" matched الكلمة, "سجل" تسجيل, "تذكر" تذكرة, "اتصل" الاتصال and
  // "تفكر" تفكير. A few cues are prefixes on purpose: "باش ن…" (going to),
  // "عايز ا…" (I want to).
  static const _actionVerbs = 'call|email|text|buy|send|book|pay|finish|submit|schedule|ask|check|order|pick up|reply|write|fix|prepare|bring|get';
  static final _taskCues = RegExp(
    r"\b(?:i need to|i have to|i've got to|i must|i should|we need to|we should|remember to|don't forget to|dont forget to|remind me to|todo|make sure to)\b"
    "|\\b(?:i'll|i will|let's|let us|we'll|we will) (?:$_actionVerbs)\\b"
    r'|(?<![\p{L}\p{M}])[وف]?(?:لازم|لازمني|خاصني|خصني|يلزمني|يجب|ينبغي|ما تنساش|ماتنساش|متنساش|تذكر|تفكر|نتفكر|هنعمل|حنعمل|اتصل|نتصل|كلم|نكلم|اشتري|نشري|نبعث|ابعث|ادفع|نخلص|احجز|نحجز|سجل|نسجل)(?![\p{L}\p{M}])'
    r'|(?<![\p{L}\p{M}])[وف]?(?:لا تنس\p{L}*|باش ن\p{L}|بش ن\p{L}|عايز ا\p{L}|عاوز ا\p{L}|محتاج ا\p{L})',
    caseSensitive: false,
    unicode: true,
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

  static const stopWords = _stop;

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
    final sentences = _sentences(text);
    final freq = _frequencies(text);
    final keep = _ranked(sentences, freq).take(sentences.length <= 3 ? 1 : 2).toSet();
    // A word or two is no sentence, but it is all there is: with an empty
    // summary the note screen waited for one for ever.
    final summary = _short(sentences.isEmpty ? text : sentences.where(keep.contains).join(' '));

    final tasks = <NoteTask>[];
    for (final s in sentences) {
      if (tasks.length == maxTasks) break;
      if (!_soundsLikeTask(s)) continue;
      final task = _tidyTask(s);
      if (tasks.any((t) => t.text == task)) continue;
      tasks.add(NoteTask(text: task, due: _dueCues.firstMatch(s)?.group(0)));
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

  /// The sentences that say the most, in the order they were said and within
  /// [maxChars]: the ones that sound like tasks first, then the ones made of
  /// the words that come up most.
  static String keySentences(String text, int maxChars) {
    final sentences = _sentences(text);
    final ranked = _ranked(sentences, _frequencies(text));
    final keep = <String>{};
    var used = 0;
    for (final s in [...ranked.where(_soundsLikeTask), ...ranked]) {
      if (keep.contains(s) || used + s.length + 1 > maxChars) continue;
      keep.add(s);
      used += s.length + 1;
    }
    return sentences.where(keep.contains).join(' ');
  }

  static bool _soundsLikeTask(String s) => _taskCues.hasMatch(s) || _imperative.hasMatch(s);

  /// Each sentence once, even when it was said (or transcribed) twice.
  static List<String> _sentences(String text) => {
        for (final s in text.split(_sentenceSplit))
          for (final part in s.split(_spaces).length > 18 ? s.split(_softBreak) : [s])
            if (part.trim().length > 2) part.trim(),
      }.toList();

  static Map<String, int> _frequencies(String text) {
    final freq = <String, int>{};
    for (final w in _words(text)) {
      freq[w] = (freq[w] ?? 0) + 1;
    }
    return freq;
  }

  /// Most telling first. Each score is worked out once: inside the sort it
  /// was worked out again for every comparison.
  static List<String> _ranked(List<String> sentences, Map<String, int> freq) {
    final scores = {
      for (final s in sentences) s: _score(_words(s).toList(), freq),
    };
    return [...sentences]..sort((a, b) => scores[b]!.compareTo(scores[a]!));
  }

  static double _score(List<String> words, Map<String, int> freq) =>
      words.isEmpty ? 0 : words.fold<int>(0, (a, w) => a + (freq[w] ?? 0)) / math.sqrt(words.length);

  /// Unpunctuated speech can come as one endless "sentence"; a summary as
  /// long as the note isn't one.
  static String _short(String s, {int max = 320}) {
    if (s.length <= max) return s;
    final cut = s.lastIndexOf(' ', max);
    return '${s.substring(0, cut > 0 ? cut : max)}…';
  }

  static final _spaces = RegExp(r'\s+');
  static final _notWords = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);

  static Iterable<String> _words(String s) =>
      s.toLowerCase().replaceAll(_notWords, ' ').split(_spaces).where((w) => w.length > 1 && !_stop.contains(w));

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

  /// A note of a few words is its own summary: the model isn't woken for it.
  static bool worthAsking(String transcript) => transcript.trim().split(RegExp(r'\s+')).length >= 6;

  static String user(String transcript) => 'Transcript:\n"""\n${_fit(transcript.trim())}\n"""';

  /// A long transcript doesn't fit the model whole. It gets the start, the
  /// end (notes tend to end with the to-dos) and, from the middle, the
  /// sentences that say the most. The middle used to be left out, so half an
  /// hour of a meeting was missing from its summary.
  static String _fit(String t) {
    if (t.length <= maxTranscriptChars) return t;
    const head = maxTranscriptChars ~/ 2, tail = maxTranscriptChars * 3 ~/ 10;
    final middle = HeuristicBrain.keySentences(t.substring(head, t.length - tail), maxTranscriptChars - head - tail);
    return [t.substring(0, head), if (middle.isNotEmpty) middle, t.substring(t.length - tail)].join(' … ');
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

  static final _echoesInstruction = RegExp(
    r'\b\d+\s*(to|-)\s*\d+\s*words?\b|\bno quotes\b|\bshort headline\b|^(title|headline)$',
    caseSensitive: false,
  );

  static String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// Parses model output defensively. Returns null when unusable.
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
        tasks: tasks.take(maxTasks).toList(),
        tags: tags,
        engine: engine,
      );
    } on FormatException {
      return null;
    }
  }
}
