import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/layout.dart';
import '../../core/widgets/motion_widgets.dart';
import '../../core/widgets/waveforms.dart';
import '../../domain/note.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ai/embedder.dart';
import '../models/models_screen.dart';
import '../models/setup_banner.dart';
import '../note_detail/note_detail_screen.dart';
import '../recorder/record_screen.dart';
import '../settings/settings_screen.dart';
import 'note_card.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  String _query = '';
  String _filter = 'all'; // 'all', 'tasks' or 'tag:<name>'
  Float32List? _queryVector;
  String _vectorFor = '';
  int _vectorRequest = 0;

  /// Cards rise in when the screen opens, not again while scrolling: there,
  /// each new card stayed blank for a moment.
  bool _entering = true;
  Timer? _entered;

  /// Wakes the screen just after midnight, so "Today" turns into "Yesterday".
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _entered = Timer(const Duration(milliseconds: 900), () => _entering = false);
    _waitForMidnight();
  }

  void _waitForMidnight() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1, 0, 0, 1);
    _midnight = Timer(next.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _waitForMidnight();
    });
  }

  @override
  void dispose() {
    _entered?.cancel();
    _midnight?.cancel();
    _debounce?.cancel();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQuery(String q) {
    final text = q.trim();
    _debounce?.cancel();
    // Whatever is still being worked out belongs to an earlier search: its
    // answer came in late and was used for the words typed since.
    final req = ++_vectorRequest;
    final embedder = ref.read(enginesProvider).embedder;
    final byMeaning = embedder != null && text.length >= 3;
    setState(() {
      _query = q;
      // While a word is being typed or trimmed, the last meaning stays, so
      // the results don't blink.
      if (!byMeaning || !(text.startsWith(_vectorFor) || _vectorFor.startsWith(text))) _queryVector = null;
    });
    if (!byMeaning) return;
    _debounce = Timer(const Duration(milliseconds: 320), () async {
      try {
        final v = await embedder.embedQuery(text);
        if (!mounted || req != _vectorRequest) return;
        setState(() {
          _queryVector = v;
          _vectorFor = text;
        });
      } catch (_) {
        // Keyword search still works.
      }
    });
  }

  void _clearSearch() {
    _search.clear();
    _onQuery('');
    _focus.unfocus();
  }

  /// The filter in use. A tag that no note has any more (deleted, or
  /// summarised again) used to keep an empty list with no chip to undo it.
  String _filterFor(List<Note> notes) =>
      _filter.startsWith('tag:') && !notes.any((n) => n.tags.contains(_filter.substring(4))) ? 'all' : _filter;

  List<SearchHit> _visible(List<Note> notes, String filter) {
    var list = notes;
    if (filter == 'tasks') list = list.where((n) => n.openTasks > 0).toList();
    if (filter.startsWith('tag:')) {
      final t = filter.substring(4);
      list = list.where((n) => n.tags.contains(t)).toList();
    }
    return rankNotes(list, _query, queryVector: _queryVector);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = context.palette;
    final notesAsync = ref.watch(notesProvider);
    final notes = notesAsync.value ?? const <Note>[];
    final filter = _filterFor(notes);
    final hits = _visible(notes, filter);
    final searching = _query.trim().isNotEmpty;
    final tags = _topTags(notes);
    // The tag in use keeps its chip when others overtake it.
    if (filter.startsWith('tag:') && !tags.contains(filter.substring(4))) tags.insert(0, filter.substring(4));
    final speechReady = ref.watch(enginesProvider.select((e) => e.speech != null));

    final margin = sideMargin(context);
    final screen = Scaffold(
      body: Stack(
        children: [
          CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverAppBar(
                pinned: true,
                expandedHeight: 112,
                toolbarHeight: 56,
                actions: [
                  IconButton(
                    tooltip: l.models,
                    icon: const Icon(Icons.memory_rounded),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ModelsScreen())),
                  ),
                  IconButton(
                    tooltip: l.settingsTitle,
                    icon: const Icon(Icons.tune_rounded),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                  ),
                  const SizedBox(width: Space.xs),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  titlePadding: EdgeInsetsDirectional.only(start: Space.page + margin, bottom: Space.md),
                  expandedTitleScale: 1.45,
                  title: Text(l.homeTitle, style: context.text.titleLarge),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, Space.md),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outline_rounded, size: 14, color: p.textMuted),
                      const SizedBox(width: Space.xs + 2),
                      Expanded(child: Text(l.privateBadge, style: context.text.labelSmall)),
                      const SizedBox(width: Space.sm),
                      Text(l.notesCount(notes.length), style: context.text.labelSmall),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, Space.md),
                  child: TextField(
                    controller: _search,
                    focusNode: _focus,
                    onChanged: _onQuery,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: l.searchHint,
                      prefixIcon: Icon(Icons.search_rounded, color: p.textMuted),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l.clearSearch,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: _clearSearch,
                            ),
                    ),
                  ),
                ),
              ),
              if (notes.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: _FilterChip.heightOf(context),
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: Space.page),
                      children: [
                        _FilterChip(label: l.filterAll, selected: filter == 'all', onTap: () => setState(() => _filter = 'all')),
                        _FilterChip(
                          label: l.filterOpenTasks,
                          selected: filter == 'tasks',
                          onTap: () => setState(() => _filter = filter == 'tasks' ? 'all' : 'tasks'),
                        ),
                        for (final t in tags)
                          _FilterChip(
                            label: hashTag(t),
                            selected: filter == 'tag:$t',
                            onTap: () => setState(() => _filter = filter == 'tag:$t' ? 'all' : 'tag:$t'),
                          ),
                      ],
                    ),
                  ),
                ),
              if (!speechReady)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(Space.page, Space.sm, Space.page, Space.xs),
                    child: SetupBanner(),
                  ),
                ),
              if (notesAsync.isLoading && notes.isEmpty)
                const SliverFillRemaining(hasScrollBody: false, child: SizedBox.shrink())
              else if (notes.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyState(title: l.emptyTitle, body: l.emptyBody, rings: true),
                )
              else if (hits.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyState(
                    title: searching ? l.emptySearchTitle(_query.trim()) : l.noOpenTasks,
                    body: searching ? l.emptySearchBody : '',
                    icon: searching ? Icons.search_off_rounded : Icons.check_circle_outline_rounded,
                  ),
                )
              else
                ..._grouped(context, hits, searching),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ].map((s) => margin == 0 || s is SliverAppBar ? s : SliverPadding(padding: EdgeInsets.symmetric(horizontal: margin), sliver: s)).toList(),
          ),
          const Positioned(left: 0, right: 0, bottom: 0, child: _RecordDock()),
        ],
      ),
    );
    return PopScope(
      // Back leaves the search first, then the app.
      canPop: _query.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSearch();
      },
      child: screen,
    );
  }

  List<String> _topTags(List<Note> notes) {
    final c = <String, int>{};
    for (final n in notes) {
      for (final t in n.tags) {
        c[t] = (c[t] ?? 0) + 1;
      }
    }
    final sorted = c.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(6).map((e) => e.key).toList();
  }

  List<Widget> _grouped(BuildContext context, List<SearchHit> hits, bool searching) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    if (searching) {
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Space.page, Space.sm, Space.page, 0),
          sliver: SliverList.separated(
            itemCount: hits.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.md),
            // No entrance: results change with every letter typed.
            itemBuilder: (context, i) => NoteCardLink(
              key: ValueKey('s${hits[i].note.id}'),
              note: hits[i].note,
              snippet: hits[i].snippet,
              terms: hits[i].terms,
              // A note found by its title or its meaning opens on its
              // summary: in the transcript it would say "No matches".
              query: hits[i].snippet == null ? null : _query.trim(),
            ),
          ),
        ),
      ];
    }
    final out = <Widget>[];
    DateTime? day;
    final group = <Note>[];
    var index = 0;
    void flush() {
      if (group.isEmpty) return;
      final label = dayLabel(day!, locale: locale, today: l.today, yesterday: l.yesterday);
      final items = [...group];
      final start = index;
      out
        ..add(SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.page, Space.xl, Space.page, Space.sm),
            child: Semantics(header: true, child: Text(label, style: context.text.labelMedium)),
          ),
        ))
        ..add(SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: Space.page),
          sliver: SliverList.separated(
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.md),
            itemBuilder: (context, i) => Entrance(
              key: ValueKey(items[i].id),
              index: start + i,
              enabled: _entering,
              child: NoteCardLink(note: items[i]),
            ),
          ),
        ));
      index += items.length;
      group.clear();
    }

    for (final h in hits) {
      final d = dayOf(h.note.createdAt);
      if (day != null && d != day) flush();
      day = d;
      group.add(h.note);
    }
    flush();
    return out;
  }
}

/// A card that opens the note, with a container-transform style route.
class NoteCardLink extends StatelessWidget {
  const NoteCardLink({super.key, required this.note, this.snippet, this.terms, this.query});
  final Note note;
  final String? snippet;
  final SearchTerms? terms;
  final String? query;

  @override
  Widget build(BuildContext context) => NoteCard(
        note: note,
        snippet: snippet,
        terms: terms,
        onTap: () => Navigator.of(context).push(NoteDetailScreen.route(note.id, query: query)),
      );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// The chip looks 34 high but takes touches over the whole row, and grows
  /// with the phone's text size.
  static double heightOf(BuildContext context) => math.max(48, MediaQuery.textScalerOf(context).scale(13) * 1.4 + 30);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: Space.sm),
      child: Pressable(
        onTap: onTap,
        selected: selected,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.calmDuration),
            curve: Motion.calm,
            padding: const EdgeInsets.symmetric(horizontal: Space.md + 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? p.textPrimary : p.surface,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: selected ? p.textPrimary : p.hairline),
            ),
            child: Text(
              label,
              style: context.text.labelMedium?.copyWith(color: selected ? p.canvas : p.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.title, required this.body, this.rings = false, this.icon = Icons.search_off_rounded});
  final String title;
  final String body;
  final bool rings;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xxxl, Space.xl, Space.xxxl, 120),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (rings)
            SizedBox(
              width: 168,
              height: 168,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  EchoRings(level: .25, color: p.textMuted, size: 168),
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
                    child: Icon(Icons.graphic_eq_rounded, color: p.textSecondary),
                  ),
                ],
              ),
            )
          else
            Icon(icon, size: 32, color: p.textMuted),
          const SizedBox(height: Space.xl),
          Entrance(child: Text(title, textAlign: TextAlign.center, style: context.text.titleLarge)),
          if (body.isNotEmpty) ...[
            const SizedBox(height: Space.sm),
            Entrance(index: 1, child: Text(body, textAlign: TextAlign.center, style: context.text.bodyMedium)),
          ],
        ],
      ),
    );
  }
}

/// The record control, docked at the bottom over a soft fade of the canvas.
class _RecordDock extends StatelessWidget {
  const _RecordDock();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l = AppLocalizations.of(context);
    return Stack(
      alignment: Alignment.center,
      children: [
        // The fade is only painted: it used to take every touch around the
        // button, over the cards that show through it.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [p.canvas.withValues(alpha: 0), p.canvas.withValues(alpha: .92), p.canvas],
                  stops: const [0, .45, 1],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + Space.lg, top: Space.xxxl),
          child: PopIn(
            delay: const Duration(milliseconds: 180),
            child: Pressable(
              semanticLabel: l.record,
              onTap: () => RecordScreen.open(context),
              child: Hero(
                tag: 'record-orb',
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: p.accent,
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .14), blurRadius: 16, offset: const Offset(0, 6))],
                  ),
                  child: Icon(Icons.mic_rounded, color: p.onAccent, size: 30),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
