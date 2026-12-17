import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/format.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/tokens.dart';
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
  int _vectorRequest = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQuery(String q) {
    setState(() => _query = q);
    _debounce?.cancel();
    final embedder = ref.read(enginesProvider).embedder;
    if (embedder == null || q.trim().length < 3) {
      setState(() => _queryVector = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 320), () async {
      final req = ++_vectorRequest;
      try {
        final v = await embedder.embedQuery(q.trim());
        if (mounted && req == _vectorRequest) setState(() => _queryVector = v);
      } catch (_) {
        // Keyword search still works.
      }
    });
  }

  List<SearchHit> _visible(List<Note> notes) {
    var list = notes;
    if (_filter == 'tasks') list = list.where((n) => n.openTasks > 0).toList();
    if (_filter.startsWith('tag:')) {
      final t = _filter.substring(4);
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
    final hits = _visible(notes);
    final searching = _query.trim().isNotEmpty;
    final tags = _topTags(notes);
    final speechReady = ref.watch(enginesProvider.select((e) => e.speech != null));

    return Scaffold(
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
                  titlePadding: const EdgeInsetsDirectional.only(start: Space.page, bottom: Space.md),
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
                      Text(l.privateBadge, style: context.text.labelSmall),
                      const Spacer(),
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
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _search.clear();
                                _onQuery('');
                                _focus.unfocus();
                              },
                            ),
                    ),
                  ),
                ),
              ),
              if (notes.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: Space.page),
                      children: [
                        _FilterChip(label: l.filterAll, selected: _filter == 'all', onTap: () => setState(() => _filter = 'all')),
                        _FilterChip(
                          label: l.filterOpenTasks,
                          selected: _filter == 'tasks',
                          onTap: () => setState(() => _filter = _filter == 'tasks' ? 'all' : 'tasks'),
                        ),
                        for (final t in tags)
                          _FilterChip(
                            label: hashTag(t),
                            selected: _filter == 'tag:$t',
                            onTap: () => setState(() => _filter = _filter == 'tag:$t' ? 'all' : 'tag:$t'),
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
                  child: _EmptyState(title: searching ? l.emptySearchTitle(_query.trim()) : l.noTasks, body: searching ? l.emptySearchBody : ''),
                )
              else
                ..._grouped(context, hits, searching),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          ),
          const Positioned(left: 0, right: 0, bottom: 0, child: _RecordDock()),
        ],
      ),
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
            itemBuilder: (context, i) => Entrance(
              key: ValueKey('s${hits[i].note.id}'),
              index: i,
              child: NoteCardLink(note: hits[i].note, snippet: hits[i].snippet, query: _query.trim()),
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
            child: Text(label, style: context.text.labelMedium),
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
  const NoteCardLink({super.key, required this.note, this.snippet, this.query});
  final Note note;
  final String? snippet;
  final String? query;

  @override
  Widget build(BuildContext context) => NoteCard(
        note: note,
        snippet: snippet,
        onTap: () => Navigator.of(context).push(NoteDetailScreen.route(note.id, query: query)),
      );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: Space.sm),
      child: Center(
        child: Pressable(
          onTap: onTap,
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.calmDuration),
            curve: Motion.calm,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: Space.md + 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? p.textPrimary : p.surface,
              borderRadius: BorderRadius.circular(17),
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
  const _EmptyState({required this.title, required this.body, this.rings = false});
  final String title;
  final String body;
  final bool rings;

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
            Icon(Icons.search_off_rounded, size: 32, color: p.textMuted),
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
    return IgnorePointer(
      ignoring: false,
      child: Container(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + Space.lg, top: Space.xxxl),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.canvas.withValues(alpha: 0), p.canvas.withValues(alpha: .92), p.canvas],
            stops: const [0, .45, 1],
          ),
        ),
        child: Center(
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
      ),
    );
  }
}
