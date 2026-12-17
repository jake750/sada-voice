import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../domain/note.dart';
import '../ai/embedder.dart' show normalizeForSearch;
import '../ai/transcript_timing.dart';

/// Transcript as the scrubber: the word playing carries a marker highlight,
/// tapping a word seeks there, long-pressing a line edits it.
class TranscriptView extends StatefulWidget {
  const TranscriptView({
    super.key,
    required this.note,
    required this.position,
    required this.playing,
    required this.onSeek,
    required this.onEditSegment,
    this.find = '',
  });

  final Note note;
  final ValueListenable<int> position;
  final ValueListenable<bool> playing;
  final void Function(int ms) onSeek;
  final void Function(int segmentIndex) onEditSegment;
  final String find;

  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  late List<TranscriptWord> _flat;
  late List<int> _segStart; // index of each segment's first word in _flat
  final _active = ValueNotifier<int>(-1);
  late List<GlobalKey> _keys;
  int _activeSeg = -1;
  DateTime _userScrolledAt = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _index();
    widget.position.addListener(_onPosition);
  }

  @override
  void didUpdateWidget(TranscriptView old) {
    super.didUpdateWidget(old);
    if (old.note.segments != widget.note.segments) _index();
    if (old.position != widget.position) {
      old.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
    }
  }

  void _index() {
    _flat = [];
    _segStart = [];
    for (final s in widget.note.segments) {
      _segStart.add(_flat.length);
      _flat.addAll(s.words);
    }
    _keys = List.generate(widget.note.segments.length, (_) => GlobalKey());
  }

  void _onPosition() {
    final pos = widget.position.value;
    final i = wordAt(_flat, pos);
    // Only highlight while inside the word's chunk, not across silent gaps.
    final idx = i >= 0 && pos <= _flat[i].endMs + 600 ? i : -1;
    if (idx == _active.value) return;
    _active.value = idx;
    if (idx < 0) return;
    var seg = 0;
    while (seg + 1 < _segStart.length && _segStart[seg + 1] <= idx) {
      seg++;
    }
    if (seg != _activeSeg) {
      _activeSeg = seg;
      final userIdle = DateTime.now().difference(_userScrolledAt) > const Duration(seconds: 3);
      final ctx = _keys[seg].currentContext;
      if (widget.playing.value && userIdle && ctx != null) {
        unawaited(Scrollable.ensureVisible(ctx, alignment: .25, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic));
      }
    }
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final segs = widget.note.segments;
    final rtl = widget.note.isRtl;
    return NotificationListener<UserScrollNotification>(
      onNotification: (_) {
        _userScrolledAt = DateTime.now();
        return false;
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < segs.length; i++)
            _SegmentTile(
              key: _keys[i],
              segment: segs[i],
              firstWord: _segStart[i],
              active: _active,
              rtl: rtl,
              find: widget.find,
              onSeek: widget.onSeek,
              onEdit: () => widget.onEditSegment(i),
            ),
        ],
      ),
    );
  }
}

class _SegmentTile extends StatefulWidget {
  const _SegmentTile({
    super.key,
    required this.segment,
    required this.firstWord,
    required this.active,
    required this.rtl,
    required this.find,
    required this.onSeek,
    required this.onEdit,
  });

  final TranscriptSegment segment;
  final int firstWord;
  final ValueListenable<int> active;
  final bool rtl;
  final String find;
  final void Function(int ms) onSeek;
  final VoidCallback onEdit;

  @override
  State<_SegmentTile> createState() => _SegmentTileState();
}

class _SegmentTileState extends State<_SegmentTile> {
  List<TapGestureRecognizer> _taps = [];
  int _local = -1;

  @override
  void initState() {
    super.initState();
    _buildTaps();
    widget.active.addListener(_onActive);
    _onActive();
  }

  @override
  void didUpdateWidget(_SegmentTile old) {
    super.didUpdateWidget(old);
    if (old.segment != widget.segment) {
      _disposeTaps();
      _buildTaps();
    }
  }

  void _buildTaps() {
    _taps = [
      for (final w in widget.segment.words) TapGestureRecognizer()..onTap = () => widget.onSeek(w.startMs),
    ];
  }

  void _onActive() {
    final a = widget.active.value - widget.firstWord;
    final local = a >= 0 && a < widget.segment.words.length ? a : -1;
    if (local != _local) setState(() => _local = local);
  }

  void _disposeTaps() {
    for (final t in _taps) {
      t.dispose();
    }
  }

  @override
  void dispose() {
    widget.active.removeListener(_onActive);
    _disposeTaps();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final base = context.text.bodyLarge!;
    final find = normalizeForSearch(widget.find.trim());
    final words = widget.segment.words;
    final current = _local >= 0;

    return GestureDetector(
      onLongPress: widget.onEdit,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.only(bottom: Space.xs),
        padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm + 2),
        decoration: BoxDecoration(
          color: current ? p.accentSoft.withValues(alpha: .35) : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.control),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => widget.onSeek(widget.segment.startMs),
              child: Text(
                formatClock(Duration(milliseconds: widget.segment.startMs)),
                style: context.text.labelSmall?.merge(monoFigures).copyWith(color: current ? p.accentInk : p.textMuted),
              ),
            ),
            const SizedBox(height: Space.xs),
            Text.rich(
              TextSpan(
                children: [
                  for (var i = 0; i < words.length; i++) ...[
                    TextSpan(
                      text: words[i].text,
                      recognizer: _taps[i],
                      style: TextStyle(
                        backgroundColor: i == _local
                            ? p.marker
                            : (find.isNotEmpty && normalizeForSearch(words[i].text).contains(find) ? p.accentSoft : null),
                        color: _local >= 0 && i > _local ? p.textSecondary : p.textPrimary,
                      ),
                    ),
                    if (i < words.length - 1) const TextSpan(text: ' '),
                  ],
                ],
              ),
              textDirection: widget.rtl ? TextDirection.rtl : TextDirection.ltr,
              style: base,
            ),
          ],
        ),
      ),
    );
  }
}
