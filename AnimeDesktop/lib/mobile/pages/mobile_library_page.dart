import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/anime_media.dart';
import '../../services/anilist_service.dart';
import '../../state/app_preferences.dart';
import '../../state/user_library.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_motion.dart';
import '../../widgets/list_entry_editor.dart';
import '../../widgets/list_export_flow.dart';
import '../mobile_ui.dart';
import '../widgets/mobile_common.dart';
import '../widgets/mobile_sheet.dart';

class _ListTab {
  const _ListTab({
    required this.status,
    required this.label,
    required this.emptyTitle,
    required this.emptyText,
  });

  final String status;
  final String label;
  final String emptyTitle;
  final String emptyText;
}

const _listTabs = <_ListTab>[
  _ListTab(
    status: 'CURRENT',
    label: 'Watching',
    emptyTitle: 'Nothing in progress',
    emptyText: 'Start an anime and it will appear here.',
  ),
  _ListTab(
    status: 'PLANNING',
    label: 'Planning',
    emptyTitle: 'Your planning list is empty',
    emptyText: 'Save anime you want to watch later.',
  ),
  _ListTab(
    status: 'COMPLETED',
    label: 'Completed',
    emptyTitle: 'No completed anime yet',
    emptyText: 'Finished series will collect here.',
  ),
  _ListTab(
    status: 'PAUSED',
    label: 'Paused',
    emptyTitle: 'Nothing on hold',
    emptyText: 'Anime you pause will wait here.',
  ),
  _ListTab(
    status: 'DROPPED',
    label: 'Dropped',
    emptyTitle: 'Nothing dropped',
    emptyText: 'Anime you stop watching can be kept here.',
  ),
  _ListTab(
    status: 'REPEATING',
    label: 'Rewatching',
    emptyTitle: 'Nothing being rewatched',
    emptyText: 'Anime you rewatch will appear here.',
  ),
];

const _listSorts = <String, String>{
  'updated': 'Recently updated',
  'title': 'Title A–Z',
  'score': 'My score',
  'average': 'Average score',
  'release': 'Newest release',
};

class MobileMyListPage extends StatefulWidget {
  const MobileMyListPage({super.key});

  @override
  State<MobileMyListPage> createState() => _MobileMyListPageState();
}

class _MobileMyListPageState extends State<MobileMyListPage> {
  final _search = TextEditingController();
  int _tabIndex = 0;
  String _query = '';
  String _genre = '';
  String _sort = 'updated';

  UserLibrary get _library => context.read<UserLibrary>();

  List<AnimeMedia> get _entries {
    final prefs = context.read<AppPreferences>();
    final remote = _library.entries;
    final local = prefs.myList;
    if (local.isEmpty) return remote;
    final ids = {for (final item in remote) item.id};
    return [
      ...remote,
      for (final item in local)
        if (!ids.contains(item.id)) item,
    ];
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (!mounted) return;
      setState(() => _query = _search.text.trim());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.read<AppPreferences>().anilistToken != null) {
        _library.ensureLoaded();
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<AnimeMedia> get _tabEntries {
    final status = _listTabs[_tabIndex].status;
    return _entries.where((item) => item.listStatus == status).toList();
  }

  List<String> get _genres {
    final set = <String>{};
    for (final item in _entries) {
      set.addAll(item.genres);
    }
    return set.toList()..sort();
  }

  int _compare(AnimeMedia a, AnimeMedia b) {
    final result = switch (_sort) {
      'title' => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      'score' => (b.listScore ?? 0).compareTo(a.listScore ?? 0),
      'average' => (b.score ?? 0).compareTo(a.score ?? 0),
      'release' => (b.year ?? 0).compareTo(a.year ?? 0),
      _ => (b.listUpdatedAt?.millisecondsSinceEpoch ?? 0).compareTo(
        a.listUpdatedAt?.millisecondsSinceEpoch ?? 0,
      ),
    };
    if (result != 0) return result;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  List<AnimeMedia> get _visible {
    final query = _query.toLowerCase();
    final list = _tabEntries.where((item) {
      if (_genre.isNotEmpty && !item.genres.contains(_genre)) return false;
      if (query.isNotEmpty) {
        final haystack = [
          item.title,
          item.romajiTitle,
          item.nativeTitle,
        ].join(' ').toLowerCase();
        if (!haystack.contains(query)) return false;
      }
      return true;
    }).toList();
    list.sort(_compare);
    return list;
  }

  String _subtitle(AnimeMedia media) {
    final format = media.format;
    final total = media.episodes ?? 0;
    final progress = media.listProgress ?? 0;
    final status = media.listStatus;
    final parts = <String>[];
    if (status == 'PLANNING') {
      if (media.year != null) parts.add('${media.year}');
      if (format.isNotEmpty) parts.add(format);
    } else if (status == 'COMPLETED') {
      if (total > 0) parts.add('$total eps');
      if (format.isNotEmpty) parts.add(format);
    } else {
      parts.add('EP $progress${total > 0 ? ' / $total' : ''}');
      if (format.isNotEmpty) parts.add(format);
    }
    return parts.isEmpty ? 'Anime' : parts.join(' · ');
  }

  Future<void> _step(AnimeMedia media) async {
    final total = media.episodes ?? 0;
    final next = (media.listProgress ?? 0) + 1;
    if (total > 0 && next > total) return;
    final finishes = total > 0 && next >= total;
    final status = finishes ? 'COMPLETED' : media.listStatus ?? 'CURRENT';
    final prefs = context.read<AppPreferences>();
    if (prefs.anilistToken == null) {
      await prefs.updateListEntry(
        media.id,
        status: status,
        progress: next,
        score: media.listScore,
      );
      if (mounted) setState(() {});
      return;
    }
    try {
      await aniListService.saveListEntry(
        mediaId: media.id,
        status: status,
        progress: next,
        score: (media.listScore ?? 0) > 0 ? media.listScore!.toInt() : null,
      );
      if (!mounted) return;
      _library.applyLocalEntry(media.id, status: status, progress: next);
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('AniList update failed: $error')),
      );
    }
  }

  Future<void> _edit(AnimeMedia media) async {
    final result = await showAniListEntryEditor(context, media);
    if (result == null || !mounted) return;
    if (context.read<AppPreferences>().anilistToken == null) setState(() {});
  }

  Future<void> _openAdd() async {
    final media = await showMobileSheet<AnimeMedia>(
      context,
      builder: (_) => const _AddAnimeSheet(),
    );
    if (media == null || !mounted) return;
    final result = await showAniListEntryEditor(
      context,
      media,
      defaultStatus: _listTabs[_tabIndex].status,
    );
    if (result != null && mounted) {
      if (context.read<AppPreferences>().anilistToken != null) {
        await _library.reload();
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _openSortFilter() async {
    await showMobileSheet<void>(
      context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final p = context.animePalette;
          final genres = _genres;
          return MobileSheetShell(
            padding: const EdgeInsets.only(bottom: 18),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Sort & filter',
                            style: TextStyle(
                              color: p.text,
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          tooltip: 'Close',
                          icon: const Icon(Icons.close_rounded, size: 20),
                          style: IconButton.styleFrom(
                            foregroundColor: p.textSecondary,
                            backgroundColor: p.surface2,
                            minimumSize: const Size(44, 44),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    'SORT BY',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final entry in _listSorts.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _OptionRow(
                        label: entry.value,
                        selected: _sort == entry.key,
                        onTap: () {
                          setState(() => _sort = entry.key);
                          setSheetState(() {});
                        },
                      ),
                    ),
                  const SizedBox(height: 14),
                  Text(
                    'GENRE',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _GenrePill(
                        label: 'All genres',
                        selected: _genre.isEmpty,
                        onTap: () {
                          setState(() => _genre = '');
                          setSheetState(() {});
                        },
                      ),
                      for (final genre in genres)
                        _GenrePill(
                          label: genre,
                          selected: _genre == genre,
                          onTap: () {
                            setState(() => _genre = genre);
                            setSheetState(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final prefs = context.watch<AppPreferences>();
    final library = context.watch<UserLibrary>();
    final token = prefs.anilistToken;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final loading = library.loading && !library.loaded;
    final error = library.error;
    final entries = _entries;
    final tab = _listTabs[_tabIndex];
    final tabTotal = _tabEntries.length;
    final visible = _visible;
    final filtered = _query.isNotEmpty || _genre.isNotEmpty;
    final compact = MobileUi.compact(width);

    final cols = compact ? 2 : ((width - gutter * 2 + 14) / 190).floor().clamp(3, 7);
    final spacing = compact ? 12.0 : 18.0;
    final contentWidth = width - (width >= 1000 ? 0 : 0) - (MobileUi.useRail(width) ? 88 : 0);
    final gridWidth = (contentWidth.isFinite ? contentWidth : width) - gutter * 2;
    final cellWidth = (gridWidth - spacing * (cols - 1)) / cols;
    final cellHeight = cellWidth * 1.5 + 86;
    final aspect = cellWidth / cellHeight;

    return Scaffold(
      backgroundColor: p.background,
      body: RefreshIndicator(
        color: p.accent,
        backgroundColor: p.surface1,
        onRefresh: () async {
          if (token != null) await _library.reload();
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: MobilePageTitle(
                title: 'My List',
                subtitle: entries.isEmpty
                    ? 'Track what you watch'
                    : '${visible.length} anime · ${tab.label}',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (entries.isNotEmpty) ...[
                      MobileCircleButton(
                        icon: Icons.download_rounded,
                        tooltip: 'Export list',
                        onTap: () => showExportListFlow(context),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (token != null) ...[
                      MobileCircleButton(
                        icon: Icons.refresh_rounded,
                        tooltip: 'Refresh list',
                        onTap: library.loading ? () {} : () => _library.reload(),
                        child: library.loading
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: p.accent,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 8),
                    ],
                    MobileCircleButton(
                      icon: Icons.add_rounded,
                      tooltip: 'Add anime',
                      onTap: _openAdd,
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SearchField(controller: _search, palette: p),
                    if (entries.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 44,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsets.symmetric(
                            horizontal: gutter,
                          ).copyWith(left: 0, right: 0),
                          itemCount: _listTabs.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final item = _listTabs[index];
                            final count = item.status == tab.status
                                ? tabTotal
                                : entries
                                      .where((e) => e.listStatus == item.status)
                                      .length;
                            return _TabPill(
                              label: item.label,
                              count: count,
                              selected: index == _tabIndex,
                              onTap: () => setState(() => _tabIndex = index),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _SummaryChip(
                              icon: Icons.filter_list_rounded,
                              label: _genre.isEmpty
                                  ? _listSorts[_sort] ?? 'Sort'
                                  : '$_genre · ${_listSorts[_sort] ?? ''}',
                              onTap: _openSortFilter,
                            ),
                          ),
                          if (filtered) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () {
                                _search.clear();
                                setState(() {
                                  _query = '';
                                  _genre = '';
                                });
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: p.textSecondary,
                                minimumSize: const Size(48, 44),
                                textStyle: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: const Text('Clear'),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (token == null) ...[
                      const SizedBox(height: 12),
                      _InfoBanner(
                        palette: p,
                        icon: Icons.devices_rounded,
                        text:
                            'You are not linked to AniList. Changes are saved '
                            'on this device.',
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (loading && entries.isEmpty)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    childAspectRatio: aspect,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: spacing,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _SkeletonCard(palette: p),
                    childCount: cols * 2,
                  ),
                ),
              )
            else if (error != null && entries.isEmpty && token != null)
              SliverToBoxAdapter(
                child: MobileEmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'Could not load your list',
                  text: error,
                  actionLabel: 'Try again',
                  onAction: () => _library.reload(),
                ),
              )
            else if (entries.isEmpty)
              SliverToBoxAdapter(
                child: MobileEmptyState(
                  icon: Icons.playlist_add_rounded,
                  title: 'Your list is empty',
                  text: token == null
                      ? 'Search AniList to add your first anime, or import a '
                            'MAL XML / AniList CSV / JSON export from your '
                            'profile.'
                      : 'Search AniList to add your first anime, or start '
                            'watching something from Discover.',
                  actionLabel: 'Add anime',
                  onAction: _openAdd,
                ),
              )
            else if (visible.isEmpty)
              SliverToBoxAdapter(
                child: MobileEmptyState(
                  icon: filtered
                      ? Icons.filter_alt_off_rounded
                      : Icons.movie_filter_outlined,
                  title: filtered
                      ? 'No matches in ${tab.label}'
                      : tab.emptyTitle,
                  text: filtered
                      ? 'Try another search or clear your filters.'
                      : tab.emptyText,
                  actionLabel: filtered ? 'Clear filters' : 'Discover anime',
                  onAction: filtered
                      ? () {
                          _search.clear();
                          setState(() {
                            _query = '';
                            _genre = '';
                          });
                        }
                      : () => context.go('/browse'),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    childAspectRatio: aspect,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: spacing,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final media = visible[index];
                      return _ListGridCard(
                        media: media,
                        subtitle: _subtitle(media),
                        palette: p,
                        onOpen: () => context.push('/view/${media.id}'),
                        onEdit: () => _edit(media),
                        onStep: () => _step(media),
                      );
                    },
                    childCount: visible.length,
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: mobileBottomInset(context)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.palette});

  final TextEditingController controller;
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: controller,
    builder: (context, value, _) => SizedBox(
      height: 48,
      child: TextField(
        controller: controller,
        textInputAction: TextInputAction.search,
        style: TextStyle(color: palette.text, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search your list',
          hintStyle: TextStyle(color: palette.textMuted, fontSize: 14),
          prefixIcon: Icon(Icons.search_rounded, color: palette.textMuted, size: 20),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: controller.clear,
                  icon: Icon(Icons.close_rounded, color: palette.textMuted, size: 18),
                ),
          filled: true,
          fillColor: palette.surface1,
          contentPadding: EdgeInsets.zero,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: palette.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: palette.accent, width: 1.4),
          ),
        ),
      ),
    ),
  );
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accent : p.surface1,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected ? const Color(0xFF0A1020) : p.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$count',
                style: TextStyle(
                  color: selected
                      ? const Color(0xFF0A1020).withValues(alpha: 0.7)
                      : p.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: p.surface1,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.border),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: p.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.expand_more_rounded, size: 18, color: p.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({
    required this.palette,
    required this.icon,
    required this.text,
  });

  final AnimePalette palette;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: palette.surface1,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      children: [
        Icon(icon, size: 17, color: palette.accent),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accentSoft : p.surface2,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check_rounded, size: 19, color: p.accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _GenrePill extends StatelessWidget {
  const _GenrePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accent : p.surface2,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? const Color(0xFF0A1020) : p.text,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _ListGridCard extends StatelessWidget {
  const _ListGridCard({
    required this.media,
    required this.subtitle,
    required this.palette,
    required this.onOpen,
    required this.onEdit,
    required this.onStep,
  });

  final AnimeMedia media;
  final String subtitle;
  final AnimePalette palette;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onStep;

  @override
  Widget build(BuildContext context) {
    final total = media.episodes ?? 0;
    final progress = media.listProgress ?? 0;
    final percent = total > 0 ? (progress / total).clamp(0.0, 1.0) : 0.0;
    final status = media.listStatus ?? '';
    final canStep =
        (status == 'CURRENT' || status == 'REPEATING') &&
        (total == 0 || progress < total);
    final p = palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: '${media.title}, $subtitle. Edit entry',
            child: InkWell(
              onTap: onOpen,
              onLongPress: onEdit,
              borderRadius: BorderRadius.circular(13),
              child: Container(
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x1FFFFFFF)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x55000000),
                      blurRadius: 16,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (media.coverImage.isEmpty)
                      _fallback(p)
                    else
                      Image.network(
                        media.coverImage,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) => _fallback(p),
                      ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onEdit,
                          child: const SizedBox(
                            width: 36,
                            height: 36,
                            child: Icon(
                              Icons.more_horiz_rounded,
                              size: 19,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (total > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          height: 4,
                          color: Colors.black.withValues(alpha: 0.6),
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: percent,
                            child: Container(color: p.accent),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          media.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.text,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.textMuted,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 5),
        SizedBox(
          height: 34,
          child: canStep
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: onStep,
                    icon: const Icon(Icons.add_rounded, size: 15),
                    label: const Text('+1 EP'),
                    style: TextButton.styleFrom(
                      foregroundColor: p.accent,
                      backgroundColor: p.accentSoft,
                      minimumSize: const Size(48, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                )
              : Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    media.listStatusLabel,
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _fallback(AnimePalette p) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [p.accent.withValues(alpha: 0.26), p.surface2, p.background],
      ),
    ),
    child: Center(
      child: Icon(Icons.movie_outlined, size: 26, color: p.textMuted),
    ),
  );
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.palette});

  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: ShimmerBox(radius: 12),
      ),
      SizedBox(height: 8),
      ShimmerBox(height: 12, radius: 6),
      SizedBox(height: 6),
      Align(
        alignment: Alignment.centerLeft,
        child: ShimmerBox(width: 70, height: 10, radius: 6),
      ),
    ],
  );
}

/// Mobile add-anime search sheet. Returns the chosen title so the caller can
/// open the entry editor for the active list tab.
class _AddAnimeSheet extends StatefulWidget {
  const _AddAnimeSheet();

  @override
  State<_AddAnimeSheet> createState() => _AddAnimeSheetState();
}

class _AddAnimeSheetState extends State<_AddAnimeSheet> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<AnimeMedia> _results = const [];
  bool _searching = false;
  String? _hint = 'Search AniList to add something to your list.';

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      setState(() {
        _results = const [];
        _searching = false;
        _hint = query.isEmpty
            ? 'Search AniList to add something to your list.'
            : 'Keep typing to search…';
      });
      return;
    }
    setState(() {
      _searching = true;
      _hint = null;
    });
    _debounce = Timer(const Duration(milliseconds: 380), () => _run(query));
  }

  Future<void> _run(String query) async {
    try {
      final results = await aniListService.searchMedia(query, perPage: 12);
      if (!mounted || _search.text.trim() != query) return;
      setState(() {
        _results = results;
        _searching = false;
        _hint = results.isEmpty ? 'No anime found for “$query”.' : null;
      });
    } on Object catch (error) {
      if (!mounted || _search.text.trim() != query) return;
      setState(() {
        _searching = false;
        _hint = 'Search failed: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final media = MediaQuery.of(context);
    final height = (media.size.height - media.viewInsets.bottom) * 0.82;
    return MobileSheetShell(
      maxHeightFactor: 0.94,
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Add anime',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    style: IconButton.styleFrom(
                      foregroundColor: p.textSecondary,
                      backgroundColor: p.surface2,
                      minimumSize: const Size(44, 44),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SizedBox(
                height: 48,
                child: TextField(
                  controller: _search,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _onChanged,
                  onSubmitted: (value) {
                    if (value.trim().length >= 2) _run(value.trim());
                  },
                  style: TextStyle(color: p.text, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Search AniList',
                    hintStyle: TextStyle(color: p.textMuted, fontSize: 14),
                    prefixIcon: Icon(Icons.search_rounded, color: p.textMuted, size: 20),
                    filled: true,
                    fillColor: p.surface2,
                    contentPadding: EdgeInsets.zero,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: p.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: p.accent, width: 1.4),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: _body(p)),
          ],
        ),
      ),
    );
  }

  Widget _body(AnimePalette p) {
    if (_searching) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
        ),
      );
    }
    if (_results.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 0),
          child: Text(
            _hint ?? '',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13.5, height: 1.5),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final item = _results[index];
        final meta = [
          if (item.year != null) '${item.year}',
          if (item.format.isNotEmpty) item.format,
          if (item.episodes != null) '${item.episodes} eps',
        ].join(' · ');
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: p.surface2,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.pop(context, item),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 46,
                        height: 65,
                        child: item.coverImage.isEmpty
                            ? ColoredBox(color: p.surface3)
                            : Image.network(
                                item.coverImage,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    ColoredBox(color: p.surface3),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.text,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                            ),
                          ),
                          if (meta.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              meta,
                              style: TextStyle(color: p.textMuted, fontSize: 11.5),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.add_circle_outline_rounded, color: p.accent, size: 24),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
