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

/// Letters that people type in more than one way, and what search reads them as.
final _folds = <int, String>{
  for (final (letters, to) in const [
    ('إأآٱ', 'ا'),
    ('ىئ', 'ي'),
    ('ة', 'ه'),
    ('ؤ', 'و'),
    ('àáâãäåÀÁÂÃÄÅ', 'a'),
    ('çÇ', 'c'),
    ('èéêëÈÉÊË', 'e'),
    ('ìíîïÌÍÎÏ', 'i'),
    ('ñÑ', 'n'),
    ('òóôõöÒÓÔÕÖ', 'o'),
    ('ùúûüÙÚÛÜ', 'u'),
    ('ýÿÝŸ', 'y'),
    ('œŒ', 'oe'),
    ('æÆ', 'ae'),
    ('ß', 'ss'),
  ])
    for (final c in letters.codeUnits) c: to,
};

/// Folds what doesn't change the word: letter case, Arabic letter variants,
/// harakat, Latin accents and Arabic digits. "إجتماع" finds "اجتماع",
/// "reunion" finds "réunion" and "3" finds "٣".
String normalizeForSearch(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x80) {
      out.writeCharCode(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
    } else if ((c >= 0x064B && c <= 0x0655) || c == 0x0670 || c == 0x0640) {
      // Harakat, a separate hamza or madda mark, and tatweel.
    } else if (c >= 0x0660 && c <= 0x0669) {
      out.writeCharCode(c - 0x0660 + 0x30);
    } else if (c >= 0x06F0 && c <= 0x06F9) {
      out.writeCharCode(c - 0x06F0 + 0x30);
    } else {
      out.write(_folds[c] ?? String.fromCharCode(c).toLowerCase());
    }
  }
  return out.toString();
}

final _spaces = RegExp(r'\s+');
final _edges = RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true);

/// "الاجتماع" should also find "للاجتماع" / "بالاجتماع": drop the article.
String _stripArticle(String t) => t.length > 4 && t.startsWith('ال') ? t.substring(2) : t;

/// What was typed in a search box, as the words to look for. Shared by the
/// notes search, the card's snippet and "Find in transcript", so the same
/// words match everywhere.
class SearchTerms {
  SearchTerms(String query) : words = {for (final t in normalizeForSearch(query.trim()).split(_spaces)) if (t.isNotEmpty) _stripArticle(t)}.toList();

  final List<String> words;

  bool get isEmpty => words.isEmpty;

  /// Whether [word], already normalised, matches one of the terms. Among
  /// several terms, a one or two letter one ("in", "مع") has to be the whole
  /// word: as part of a word it would mark half the text.
  bool matches(String word) => words.any(
        (t) => t.length < 3 && words.length > 1 ? word.replaceAll(_edges, '') == t : word.contains(t),
      );

  /// [text] in pieces, each with whether it matches. Whole words, because a
  /// style change inside an Arabic word can break its letters apart.
  List<(String, bool)> mark(String text) {
    final out = <(String, bool)>[];
    final plain = StringBuffer();
    final words = text.split(' ');
    for (var i = 0; i < words.length; i++) {
      if (i > 0) plain.write(' ');
      if (words[i].isEmpty || !matches(normalizeForSearch(words[i]))) {
        plain.write(words[i]);
        continue;
      }
      if (plain.isNotEmpty) out.add((plain.toString(), false));
      plain.clear();
      out.add((words[i], true));
    }
    if (plain.isNotEmpty) out.add((plain.toString(), false));
    return out;
  }

  /// A short piece of [text] around the place where the most terms are close
  /// together, cut between words. Null when no term is in it.
  String? snippet(String text) {
    final words = text.split(_spaces).where((w) => w.isNotEmpty).toList();
    final folded = [for (final w in words) normalizeForSearch(w)];
    var best = -1, most = 0;
    for (var i = 0; i < words.length; i++) {
      if (!matches(folded[i])) continue;
      final near = folded.sublist(i, math.min(folded.length, i + 12)).join(' ');
      final n = this.words.where(near.contains).length;
      if (n > most) {
        best = i;
        most = n;
      }
      if (most == this.words.length) break;
    }
    if (best < 0) return null;
    final start = math.max(0, best - 6), end = math.min(words.length, best + 14);
    return '${start > 0 ? '…' : ''}${words.sublist(start, end).join(' ')}${end < words.length ? '…' : ''}';
  }
}

class SearchHit {
  SearchHit(this.note, this.score, {this.terms});
  final Note note;
  final double score;

  /// The words searched for, when all of them are in the note.
  final SearchTerms? terms;
  bool get keyword => terms != null;

  /// The transcript around the match; null when only the title, the summary
  /// or a tag matched. Worked out when a card shows it, not for every hit on
  /// every keystroke.
  late final String? snippet = terms?.snippet(note.transcript);
}

/// Hybrid search: every keyword hit ranks first, then meaning-based matches
/// above [threshold] and within [gap] of the best one (cosine scores of
/// unrelated notes sit only a little below related ones, so an absolute
/// threshold alone let "money" match a note about a website hand-over).
/// Pure function so it is unit tested without a model.
List<SearchHit> rankNotes(List<Note> notes, String query, {Float32List? queryVector, double threshold = .32, double gap = .08}) {
  final terms = SearchTerms(query);
  if (terms.isEmpty) return notes.map((n) => SearchHit(n, 0)).toList();
  final hits = <SearchHit>[];
  for (final n in notes) {
    final doc = _searchText[n] ??= normalizeForSearch(noteDocument(n));
    final kwHits = terms.words.where(doc.contains).length;
    final sem = queryVector != null && n.embedding != null ? cosine(queryVector, n.embedding!) : 0.0;
    if (kwHits == terms.words.length) {
      hits.add(SearchHit(n, 1 + kwHits + sem, terms: terms));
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
