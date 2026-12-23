import '../../domain/note.dart';

/// Spreads a chunk's time span over its words by character length.
///
/// Whisper only gives us reliable times per VAD chunk (a few seconds of
/// speech). Inside a chunk, speaking rate is close enough to constant that
/// character-weighted spacing lands tap-to-seek within a word or two.
List<TranscriptWord> spreadWords(String text, int startMs, int endMs) {
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  final span = (endMs - startMs).clamp(1, 1 << 31);
  // +1 per word so short words still get a visible slice.
  final weights = words.map((w) => w.length + 1).toList();
  final total = weights.fold<int>(0, (a, b) => a + b);
  final out = <TranscriptWord>[];
  var acc = 0;
  for (var i = 0; i < words.length; i++) {
    final s = startMs + (span * acc / total).round();
    acc += weights[i];
    final e = i == words.length - 1 ? endMs : startMs + (span * acc / total).round();
    out.add(TranscriptWord(words[i], s, e));
  }
  return out;
}

/// Index of the word playing at [positionMs], or -1 before the first word.
/// Words are a flat, time-ordered list across all segments.
int wordAt(List<TranscriptWord> words, int positionMs) {
  var lo = 0, hi = words.length - 1, ans = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (words[mid].startMs <= positionMs) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}

/// Rebuilds one segment after the user edited its text.
TranscriptSegment retimeSegment(TranscriptSegment seg, String newText) =>
    seg.copyWith(text: newText.trim(), words: spreadWords(newText.trim(), seg.startMs, seg.endMs));

/// Whisper chunks often end without punctuation; close the sentence before a
/// chunk that starts with a capital so sentence-based steps still split.
String joinSegments(List<TranscriptSegment> segs) {
  final out = StringBuffer();
  var last = '';
  for (final t in segs.map((s) => s.text.trim()).where((t) => t.isNotEmpty)) {
    if (last.isNotEmpty) out.write(!_closers.contains(last) && _capital.hasMatch(t) ? '. ' : ' ');
    out.write(t);
    // Only the last letter matters. This used to copy everything joined so
    // far for each phrase, which adds up over an hour of speech.
    last = t[t.length - 1];
  }
  return out.toString();
}

const _closers = {'.', '!', '?', '؟', '…', '،', ',', ':', ';'};
final _capital = RegExp('^[A-Z]');
