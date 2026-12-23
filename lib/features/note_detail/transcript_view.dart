import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport, RenderParagraph, ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../domain/note.dart';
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
    this.matches = const {},
    this.current,
    this.jump = 0,
  });

  final Note note;
  final ValueListenable<int> position;
  final ValueListenable<bool> playing;
  final void Function(int ms) onSeek;
  final void Function(int segmentIndex) onEditSegment;

  /// Words found by "Find in transcript" (see TranscriptFind).
  final Set<TranscriptWord> matches;

  /// The match to show, marked more strongly than the others.
  final TranscriptWord? current;

  /// Another number brings [current] into view again.
  final int jump;

  @override
  State<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends State<TranscriptView> {
  late List<TranscriptWord> _flat;
  late List<int> _segStart; // index of each segment's first word in _flat
  final _active = ValueNotifier<int>(-1);
  late List<GlobalKey> _keys;

  /// The lines, built again only when the text or the matches change: the
  /// screen around them rebuilds far more often.
  List<Widget>? _tiles;
  int _activeSeg = -1;
  ScrollPosition? _scroll;
  DateTime _userScrolledAt = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _index();
    // Opened half way through a recording that is paused: the word it stopped
    // at was not marked until it played again.
    if (widget.position.value > 0) _active.value = _wordNow();
    widget.position.addListener(_onPosition);
    if (widget.current != null) _showCurrent();
  }

  /// Scrolls to the line of the current match.
  void _showCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final word = widget.current;
      if (!mounted || word == null) return;
      final seg = widget.note.segments.indexWhere((s) => s.words.any((w) => identical(w, word)));
      // The recording, if it plays, waits before it takes the page back.
      _userScrolledAt = DateTime.now();
      if (seg >= 0 && !_onScreen(seg)) _scrollTo(seg);
    });
  }

  /// A line already in view stays where it is: the page doesn't move for it.
  bool _onScreen(int seg) {
    final line = _keys[seg].currentContext?.findRenderObject();
    final page = RenderAbstractViewport.maybeOf(line);
    final scroll = _scroll;
    if (line == null || page == null || scroll == null) return false;
    return page.getOffsetToReveal(line, 1).offset <= scroll.pixels && scroll.pixels <= page.getOffsetToReveal(line, 0).offset;
  }

  void _scrollTo(int seg) {
    final ctx = _keys[seg].currentContext;
    if (ctx == null) return;
    unawaited(
      Scrollable.ensureVisible(
        ctx,
        alignment: .25,
        duration: Motion.of(context, const Duration(milliseconds: 420)),
        curve: Motion.calm,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll == _scroll) return;
    _scroll?.removeListener(_onScroll);
    _scroll = scroll;
    scroll?.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(TranscriptView old) {
    super.didUpdateWidget(old);
    if (old.note.segments != widget.note.segments) _index();
    if (old.matches != widget.matches || !identical(old.current, widget.current) || old.note.isRtl != widget.note.isRtl) _tiles = null;
    if (widget.current != null && (old.jump != widget.jump || old.current == null)) _showCurrent();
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
    _tiles = null;
  }

  /// Someone reading ahead shouldn't be pulled back to the word playing. The
  /// page scrolls around this widget, so its scroll notifications never came
  /// in here: the position itself says when a finger is moving it.
  void _onScroll() {
    if (_scroll?.userScrollDirection != ScrollDirection.idle) _userScrolledAt = DateTime.now();
  }

  /// Index of the word at the current position, or -1: only while inside the
  /// word's chunk, not across silent gaps.
  int _wordNow() {
    final pos = widget.position.value;
    final i = wordAt(_flat, pos);
    return i >= 0 && pos <= _flat[i].endMs + 600 ? i : -1;
  }

  void _onPosition() {
    final idx = _wordNow();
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
      if (widget.playing.value && userIdle) _scrollTo(seg);
    }
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    _scroll?.removeListener(_onScroll);
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final segs = widget.note.segments;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _tiles ??= [
        for (var i = 0; i < segs.length; i++)
          _SegmentTile(
            key: _keys[i],
            segment: segs[i],
            firstWord: _segStart[i],
            active: _active,
            rtl: widget.note.isRtl,
            matches: widget.matches,
            current: widget.current,
            onSeek: (ms) => widget.onSeek(ms),
            onEdit: () => widget.onEditSegment(i),
          ),
      ],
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
    required this.matches,
    required this.current,
    required this.onSeek,
    required this.onEdit,
  });

  final TranscriptSegment segment;
  final int firstWord;
  final ValueListenable<int> active;
  final bool rtl;
  final Set<TranscriptWord> matches;
  final TranscriptWord? current;
  final void Function(int ms) onSeek;
  final VoidCallback onEdit;

  @override
  State<_SegmentTile> createState() => _SegmentTileState();
}

class _SegmentTileState extends State<_SegmentTile> {
  final _text = GlobalKey();
  int _local = -1;

  @override
  void initState() {
    super.initState();
    widget.active.addListener(_onActive);
    _local = _playing();
  }

  @override
  void didUpdateWidget(_SegmentTile old) {
    super.didUpdateWidget(old);
    _local = _playing();
  }

  /// Index of the word playing in this line, or -1.
  int _playing() {
    final a = widget.active.value - widget.firstWord;
    return widget.active.value >= 0 && a >= 0 && a < widget.segment.words.length ? a : -1;
  }

  void _onActive() {
    final local = _playing();
    if (local != _local) setState(() => _local = local);
  }

  /// Seeks to the word under the finger. One handler for the line instead of
  /// one per word: an hour of speech is about nine thousand words, and a
  /// screen reader read each of them as a separate thing.
  void _onTapUp(TapUpDetails d) {
    final words = widget.segment.words;
    final box = _text.currentContext?.findRenderObject();
    if (words.isEmpty || box is! RenderParagraph) return widget.onSeek(widget.segment.startMs);
    final at = box.getPositionForOffset(box.globalToLocal(d.globalPosition)).offset;
    var end = 0;
    for (final w in words) {
      end += w.text.length + 1; // the word and the space after it
      if (at < end) return widget.onSeek(w.startMs);
    }
    widget.onSeek(words.last.startMs);
  }

  @override
  void dispose() {
    widget.active.removeListener(_onActive);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final words = widget.segment.words;
    final current = _local >= 0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // The time and the space around the text go to the start of the line.
      onTap: () => widget.onSeek(widget.segment.startMs),
      onLongPress: widget.onEdit,
      child: AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        curve: Motion.calm,
        margin: const EdgeInsets.only(bottom: Space.xs),
        padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm + 2),
        decoration: BoxDecoration(
          color: current ? p.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.control),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              formatClock(Duration(milliseconds: widget.segment.startMs)),
              style: context.text.labelSmall?.merge(monoFigures).copyWith(color: current ? p.accentInk : p.textMuted),
            ),
            const SizedBox(height: Space.xs),
            GestureDetector(
              onTapUp: _onTapUp,
              child: Text.rich(
                TextSpan(
                  children: [
                    for (var i = 0; i < words.length; i++) ...[
                      TextSpan(
                        text: words[i].text,
                        style: identical(words[i], widget.current)
                            ? TextStyle(backgroundColor: p.accentInk, color: p.canvas)
                            : TextStyle(
                                backgroundColor: i == _local ? p.marker : (widget.matches.contains(words[i]) ? p.accentSoft : null),
                                color: current && i > _local ? p.textSecondary : p.textPrimary,
                              ),
                      ),
                      if (i < words.length - 1) const TextSpan(text: ' '),
                    ],
                  ],
                ),
                key: _text,
                textDirection: widget.rtl ? TextDirection.rtl : TextDirection.ltr,
                style: context.text.bodyLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
