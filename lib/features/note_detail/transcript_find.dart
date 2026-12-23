import '../../domain/note.dart';
import '../ai/embedder.dart';

/// The words of a transcript that match the find box, worked out once per
/// change and shared by the count, the text and the player's markers. The
/// words are normalised once per transcript, not on every letter typed.
class TranscriptFind {
  List<TranscriptSegment>? _segments;
  List<TranscriptWord> _words = const [];
  List<String> _folded = const [];
  String _query = '';
  Set<TranscriptWord> _matches = const {};

  /// The matching words, by identity: the same word said twice is two
  /// matches. The same set comes back while nothing changed.
  Set<TranscriptWord> call(List<TranscriptSegment> segments, String query) {
    final same = identical(segments, _segments);
    if (same && query == _query) return _matches;
    if (!same) {
      _segments = segments;
      _words = [for (final s in segments) ...s.words];
      _folded = const [];
    }
    _query = query;
    final terms = SearchTerms(query);
    if (terms.isEmpty) return _matches = const {};
    if (_folded.length != _words.length) _folded = [for (final w in _words) normalizeForSearch(w.text)];
    final found = Set<TranscriptWord>.identity();
    for (var i = 0; i < _words.length; i++) {
      if (terms.matches(_folded[i])) found.add(_words[i]);
    }
    return _matches = found;
  }
}
