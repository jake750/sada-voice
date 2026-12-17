import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/note.dart';

abstract interface class Embedder {
  Future<Float32List> embedDocument(String text, {String? title});
  Future<Float32List> embedQuery(String text);
}

double cosine(Float32List a, Float32List b) {
  if (a.length != b.length || a.isEmpty) return 0;
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (math.sqrt(na) * math.sqrt(nb));
}

/// Text that represents a note for search and embedding.
String noteDocument(Note n) => [
      n.title,
      n.summary,
      n.tasks.map((t) => t.text).join('. '),
      n.tags.join(' '),
      n.transcript,
    ].where((s) => s.trim().isNotEmpty).join('\n');

class SearchHit {
  const SearchHit(this.note, this.score, {this.keyword = false, this.snippet});
  final Note note;
  final double score;
  final bool keyword;

  /// A short piece of the transcript around the first keyword match.
  final String? snippet;
}

/// Folds Arabic letter variants and harakat so "إجتماع" finds "اجتماع".
String normalizeForSearch(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[ً-ْـ]'), '')
    .replaceAll(RegExp('[إأآٱ]'), 'ا')
    .replaceAll('ى', 'ي')
    .replaceAll('ة', 'ه')
    .replaceAll('ؤ', 'و')
    .replaceAll('ئ', 'ي');

/// Hybrid search: every keyword hit ranks first, then meaning-based matches
/// above [threshold] and within [gap] of the best one (cosine scores of
/// unrelated notes sit only a little below related ones, so an absolute
/// threshold alone let "money" match a note about a website hand-over).
/// Pure function so it is unit tested without a model.
List<SearchHit> rankNotes(List<Note> notes, String query, {Float32List? queryVector, double threshold = .32, double gap = .08}) {
  final q = normalizeForSearch(query.trim());
  if (q.isEmpty) return notes.map((n) => SearchHit(n, 0)).toList();
  final terms = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).map(_stripArticle).toList();
  final hits = <SearchHit>[];
  for (final n in notes) {
    final doc = _searchText[n] ??= normalizeForSearch(noteDocument(n));
    final kwHits = terms.where(doc.contains).length;
    final sem = queryVector != null && n.embedding != null ? cosine(queryVector, n.embedding!) : 0.0;
    if (kwHits == terms.length) {
      hits.add(SearchHit(n, 1 + kwHits + sem, keyword: true, snippet: _snippet(n.transcript, terms.first)));
    } else if (sem >= threshold) {
      hits.add(SearchHit(n, sem + kwHits * .05));
    }
  }
  final bestMeaning = hits.where((h) => !h.keyword).fold<double>(0, (m, h) => math.max(m, h.score));
  hits.removeWhere((h) => !h.keyword && h.score < bestMeaning - gap);
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits;
}

/// A note's normalised search text, made once per loaded copy of the note
/// (the list reloads new copies when notes change), not on every keystroke.
final _searchText = Expando<String>('searchText');

/// "الاجتماع" should also find "للاجتماع" / "بالاجتماع": drop the article.
String _stripArticle(String t) => t.length > 4 && t.startsWith('ال') ? t.substring(2) : t;

String? _snippet(String transcript, String term) {
  final norm = normalizeForSearch(transcript);
  final i = norm.indexOf(term);
  if (i < 0) return null;
  // Normalisation only removes characters, so map back conservatively.
  final start = math.max(0, i - 40);
  final end = math.min(transcript.length, i + term.length + 60);
  return '${start > 0 ? '…' : ''}${transcript.substring(start, end).trim()}${end < transcript.length ? '…' : ''}';
}
