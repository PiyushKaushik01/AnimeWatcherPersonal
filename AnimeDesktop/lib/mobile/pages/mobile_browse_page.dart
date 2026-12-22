import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/anime_media.dart';
import '../../services/anilist_service.dart';
import '../../theme/app_theme.dart';
import '../mobile_ui.dart';
import '../widgets/mobile_common.dart';
import '../../pages/browse_page.dart' show BrowseFilters;

/// Touch-first Discover tab. The catalogue, filters and paging come from the
/// same `aniListService.fetchPage` call as the desktop BrowsePage; only the
/// presentation (poster grid, bottom-sheet filters) is mobile-shaped.
class MobileBrowsePage extends StatefulWidget {
  const MobileBrowsePage({super.key});

  @override
  State<MobileBrowsePage> createState() => _MobileBrowsePageState();
}

const _genres = [
  'Action',
  'Adventure',
  'Comedy',
  'Drama',
  'Ecchi',
  'Fantasy',
  'Horror',
  'Mahou Shoujo',
  'Mecha',
  'Music',
  'Mystery',
  'Psychological',
  'Romance',
  'Sci-Fi',
  'Slice of Life',
  'Sports',
  'Supernatural',
  'Thriller',
];

const _sorts = <String, String>{
  '': 'Trending',
  'POPULARITY_DESC': 'Most popular',
  'SCORE_DESC': 'Highest rated',
  'FAVOURITES_DESC': 'Most favourited',
  'START_DATE_DESC': 'Newest',
  'START_DATE': 'Oldest',
  'TITLE_ROMAJI': 'Title A–Z',
};

const _seasons = <String, String>{
  '': 'Any season',
  'WINTER': 'Winter',
  'SPRING': 'Spring',
  'SUMMER': 'Summer',
  'FALL': 'Fall',
};

class _MobileBrowsePageState extends State<MobileBrowsePage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  Timer? _debounce;

  final List<AnimeMedia> _items = [];
  String _genre = '';
  String _year = '';
  String _season = '';
  String _sort = '';
  BrowseFilters _filters = const BrowseFilters();
  int _page = 0;
  int _total = 0;
  int _requestId = 0;
  bool _hasNext = true;
  bool _loading = false;
  bool _firstLoad = true;
  String? _error;

  String get _effectiveSort => _sort.isEmpty ? 'TRENDING_DESC' : _sort;

  int get _activeCount =>
      (_genre.isNotEmpty ? 1 : 0) +
      (_year.isNotEmpty ? 1 : 0) +
      (_season.isNotEmpty ? 1 : 0) +
      _filters.count;

  bool get _hasFilters =>
      _activeCount > 0 || _search.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _search.addListener(_onSearchTextChanged);
    _loadPage(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll
      ..removeListener(_maybeLoadMore)
      ..dispose();
    _search
      ..removeListener(_onSearchTextChanged)
      ..dispose();
    super.dispose();
  }

  void _onSearchTextChanged() {
    // Rebuild so the clear button shows/hides immediately.
    if (mounted) setState(() {});
  }

  void _maybeLoadMore() {
    if (!_scroll.hasClients || _loading || !_hasNext) return;
    if (_scroll.position.extentAfter < 720) _loadPage(reset: false);
  }

  Future<void> _loadPage({required bool reset}) async {
    if (_loading && !reset) return;
    final requestId = ++_requestId;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _firstLoad = true;
        _items.clear();
        _page = 0;
        _hasNext = true;
        _total = 0;
      }
    });

    try {
      final result = await aniListService.fetchPage(
        page: nextPage,
        type: 'ANIME',
        search: _search.text,
        genre: _genre,
        year: _year,
        season: _season,
        sort: _effectiveSort,
        studio: _filters.studio,
        status: _filters.status,
        country: _filters.country,
        source: _filters.source,
        minScore: _filters.minScoreApi,
        minScoreRaw: _filters.minScore,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _items.addAll(result.items);
        _page = result.nextPage ?? nextPage;
        _total = result.total;
        _hasNext = result.hasNextPage;
        _loading = false;
        _firstLoad = false;
      });
    } on Object catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _firstLoad = false;
        _error = error.toString();
      });
    }
  }

  void _searchChanged() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 420),
      () => _loadPage(reset: true),
    );
  }

  void _changed() => _loadPage(reset: true);

  void _clearAll() {
    _debounce?.cancel();
    _search.clear();
    setState(() {
      _genre = '';
      _year = '';
      _season = '';
      _sort = '';
      _filters = const BrowseFilters();
    });
    _changed();
  }

  Future<void> _openFilters() async {
    final result = await showModalBottomSheet<_BrowseSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _BrowseFilterSheet(
        genre: _genre,
        year: _year,
        season: _season,
        sort: _sort,
        filters: _filters,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _genre = result.genre;
      _year = result.year;
      _season = result.season;
      _sort = result.sort;
      _filters = result.filters;
    });
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final compact = MobileUi.compact(width);
    final columns = compact
        ? (width < 360 ? 2 : 3)
        : (((width - gutter * 2 + 18) / 168).floor()).clamp(3, 7);
    final spacing = compact ? 12.0 : 18.0;
    final content = width - gutter * 2;
    final cardWidth = (content - spacing * (columns - 1)) / columns;
    final rowExtent = cardWidth * 1.5 + 54;

    return ColoredBox(
      color: p.background,
      child: RefreshIndicator(
        color: p.accent,
        backgroundColor: p.surface2,
        onRefresh: () => _loadPage(reset: true),
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const MobilePageTitle(
                    title: 'Discover',
                    subtitle: 'Search and filter anime from AniList',
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    child: Row(
                      children: [
                        Expanded(child: _searchField(p)),
                        const SizedBox(width: 10),
                        _filterButton(p),
                      ],
                    ),
                  ),
                  if (_hasFilters) ...[
                    const SizedBox(height: 12),
                    _activeChips(p, gutter),
                    const SizedBox(height: 4),
                  ],
                  Padding(
                    padding: EdgeInsets.fromLTRB(gutter, 14, gutter, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _firstLoad
                                ? 'Loading…'
                                : _filters.studio.isNotEmpty && _total == 0
                                ? ''
                                : '${_formatCount(_total)} '
                                      '${_total == 1 ? 'title' : 'titles'}',
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (_hasFilters)
                          Semantics(
                            button: true,
                            label: 'Clear all filters',
                            child: InkWell(
                              onTap: _clearAll,
                              borderRadius: BorderRadius.circular(10),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                child: Text(
                                  'Clear all',
                                  style: TextStyle(
                                    color: p.accent,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_firstLoad)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 20),
                sliver: SliverGrid.builder(
                  itemCount: columns * 3,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: spacing + 6,
                    mainAxisExtent: cardWidth * 1.5 + 16,
                  ),
                  itemBuilder: (_, _) => _BrowseSkeleton(p: p),
                ),
              )
            else if (_items.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 0),
                sliver: SliverGrid.builder(
                  itemCount: _items.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: spacing + 6,
                    mainAxisExtent: rowExtent,
                  ),
                  itemBuilder: (context, index) => MobilePosterCard(
                    media: _items[index],
                    width: cardWidth,
                  ),
                ),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: MobileEmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: 'AniList is unavailable',
                    text: _error!,
                    actionLabel: 'Try again',
                    onAction: _changed,
                  ),
                ),
              )
            else
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: MobileEmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'No results found',
                    text: 'Try a different title or loosen your filters.',
                    actionLabel: _hasFilters ? 'Clear filters' : null,
                    onAction: _hasFilters ? _clearAll : null,
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: _items.isNotEmpty ? 76 : 12,
                child: Center(
                  child: _items.isEmpty
                      ? const SizedBox.shrink()
                      : _loading
                      ? SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: p.accent,
                          ),
                        )
                      : _hasNext
                      ? Text(
                          'Keep scrolling for more',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5),
                        )
                      : Text(
                          'You’re all caught up',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5),
                        ),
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

  Widget _searchField(AnimePalette p) {
    return SizedBox(
      height: 48,
      child: TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        onChanged: (_) => _searchChanged(),
        onSubmitted: (_) {
          _debounce?.cancel();
          _changed();
        },
        style: TextStyle(color: p.text, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search anime',
          hintStyle: TextStyle(color: p.textMuted, fontSize: 14),
          prefixIcon: Icon(Icons.search_rounded, color: p.textMuted, size: 20),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    _debounce?.cancel();
                    _search.clear();
                    _changed();
                  },
                  icon: Icon(Icons.close_rounded, color: p.textMuted, size: 18),
                ),
          filled: true,
          fillColor: p.surface2,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: p.borderStrong),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: p.borderStrong),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: p.accent, width: 1.4),
          ),
        ),
      ),
    );
  }

  Widget _filterButton(AnimePalette p) {
    final active = _activeCount;
    return Semantics(
      button: true,
      label: active > 0 ? 'Filters, $active active' : 'Filters',
      child: Material(
        color: active > 0 ? p.accentSoft : p.surface2,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: _openFilters,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active > 0
                    ? p.accent.withValues(alpha: 0.55)
                    : p.borderStrong,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  Icons.tune_rounded,
                  size: 21,
                  color: active > 0 ? p.accent : p.textSecondary,
                ),
                if (active > 0)
                  Positioned(
                    top: 5,
                    right: 5,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 17),
                      height: 17,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: p.accent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$active',
                        style: TextStyle(
                          color: p.background,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _activeChips(AnimePalette p, double gutter) {
    final chips = <(String, VoidCallback)>[
      if (_search.text.trim().isNotEmpty)
        (
          '“${_search.text.trim()}”',
          () {
            _debounce?.cancel();
            _search.clear();
            _changed();
          },
        ),
      if (_genre.isNotEmpty)
        (
          _genre,
          () {
            setState(() => _genre = '');
            _changed();
          },
        ),
      if (_year.isNotEmpty)
        (
          _year,
          () {
            setState(() => _year = '');
            _changed();
          },
        ),
      if (_season.isNotEmpty)
        (
          _seasons[_season] ?? _season,
          () {
            setState(() => _season = '');
            _changed();
          },
        ),
      if (_sort.isNotEmpty)
        (
          _sorts[_sort] ?? _sort,
          () {
            setState(() => _sort = '');
            _changed();
          },
        ),
      for (final chip in _filters.chips)
        (
          chip.label,
          () {
            setState(() => _filters = _filters.without(chip.key));
            _changed();
          },
        ),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (label, remove) = chips[index];
          return Material(
            color: p.accentSoft,
            borderRadius: BorderRadius.circular(50),
            child: InkWell(
              onTap: remove,
              borderRadius: BorderRadius.circular(50),
              child: Container(
                padding: const EdgeInsets.only(left: 14, right: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(50),
                  border: Border.all(
                    color: p.accent.withValues(alpha: 0.28),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: p.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Icon(Icons.close_rounded, size: 15, color: p.accent),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static String _formatCount(int value) {
    final text = value.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
      buffer.write(text[i]);
    }
    return buffer.toString();
  }
}

class _BrowseSkeleton extends StatelessWidget {
  const _BrowseSkeleton({required this.p});

  final AnimePalette p;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [p.surface2, p.surface3, p.surface2],
                stops: const [0.2, 0.5, 0.8],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 9),
        Container(
          height: 11,
          width: 96,
          decoration: BoxDecoration(
            color: p.surface2,
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ],
    );
  }
}

class _BrowseSheetResult {
  const _BrowseSheetResult({
    required this.genre,
    required this.year,
    required this.season,
    required this.sort,
    required this.filters,
  });

  final String genre;
  final String year;
  final String season;
  final String sort;
  final BrowseFilters filters;
}

class _BrowseFilterSheet extends StatefulWidget {
  const _BrowseFilterSheet({
    required this.genre,
    required this.year,
    required this.season,
    required this.sort,
    required this.filters,
  });

  final String genre;
  final String year;
  final String season;
  final String sort;
  final BrowseFilters filters;

  @override
  State<_BrowseFilterSheet> createState() => _BrowseFilterSheetState();
}

class _BrowseFilterSheetState extends State<_BrowseFilterSheet> {
  late String _genre = widget.genre;
  late String _year = widget.year;
  late String _season = widget.season;
  late String _sort = widget.sort;
  late final TextEditingController _studioController = TextEditingController(
    text: widget.filters.studio,
  );
  late String _studio = widget.filters.studio;
  late String _status = widget.filters.status;
  late String _country = widget.filters.country;
  late String _source = widget.filters.source;
  late String _minScore = widget.filters.minScore;

  @override
  void dispose() {
    _studioController.dispose();
    super.dispose();
  }

  int get _moreCount =>
      [_studio, _status, _country, _source, _minScore]
          .where((value) => value.isNotEmpty)
          .length +
      (_season.isNotEmpty ? 1 : 0) +
      (_year.isNotEmpty ? 1 : 0);

  Future<void> _pick({
    required String title,
    required Map<String, String> entries,
    required String selected,
    required ValueChanged<String> onPicked,
  }) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _OptionSheet(title: title, entries: entries, selected: selected),
    );
    if (picked == null) return;
    setState(() => onPicked(picked));
  }

  void _reset() {
    setState(() {
      _genre = '';
      _year = '';
      _season = '';
      _sort = '';
      _studioController.clear();
      _studio = '';
      _status = '';
      _country = '';
      _source = '';
      _minScore = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final nowYear = DateTime.now().year;
    final years = <String, String>{'': 'Any year'};
    for (var year = nowYear; year >= 1950; year--) {
      years['$year'] = '$year';
    }
    final bottom = MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: p.glassBorder)),
      ),
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: p.textMuted.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Filters',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _reset,
                  style: TextButton.styleFrom(
                    foregroundColor: p.textSecondary,
                    minimumSize: const Size(48, 44),
                  ),
                  child: const Text('Reset'),
                ),
                IconButton(
                  tooltip: 'Close filters',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: p.textMuted),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SheetTile(
                    label: 'Sort by',
                    value: _sorts[_sort] ?? 'Trending',
                    onTap: () => _pick(
                      title: 'Sort by',
                      entries: _sorts,
                      selected: _sort,
                      onPicked: (value) => _sort = value,
                    ),
                  ),
                  _SheetTile(
                    label: 'Genre',
                    value: _genre.isEmpty ? 'Any genre' : _genre,
                    active: _genre.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Genre',
                      entries: {
                        '': 'Any genre',
                        for (final genre in _genres) genre: genre,
                      },
                      selected: _genre,
                      onPicked: (value) => _genre = value,
                    ),
                  ),
                  _SheetTile(
                    label: 'Season',
                    value: _season.isEmpty ? 'Any season' : _seasons[_season]!,
                    active: _season.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Season',
                      entries: _seasons,
                      selected: _season,
                      onPicked: (value) => _season = value,
                    ),
                  ),
                  _SheetTile(
                    label: 'Year',
                    value: _year.isEmpty ? 'Any year' : _year,
                    active: _year.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Year',
                      entries: years,
                      selected: _year,
                      onPicked: (value) => _year = value,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        'MORE FILTERS',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5,
                        ),
                      ),
                      if (_moreCount > 0) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: p.accentSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$_moreCount',
                            style: TextStyle(
                              color: p.accent,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _studioController,
                    onChanged: (value) => _studio = value,
                    style: TextStyle(color: p.text, fontSize: 14),
                    decoration: _fieldDecoration(p, 'Studio, e.g. MAPPA'),
                  ),
                  const SizedBox(height: 10),
                  _SheetTile(
                    label: 'Status',
                    value: _status.isEmpty
                        ? 'Any status'
                        : BrowseFilters.statuses[_status] ?? _status,
                    active: _status.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Status',
                      entries: {
                        '': 'Any status',
                        ...BrowseFilters.statuses,
                      },
                      selected: _status,
                      onPicked: (value) => _status = value,
                    ),
                  ),
                  _SheetTile(
                    label: 'Country',
                    value: _country.isEmpty
                        ? 'Any country'
                        : BrowseFilters.countries[_country] ?? _country,
                    active: _country.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Country',
                      entries: {
                        '': 'Any country',
                        ...BrowseFilters.countries,
                      },
                      selected: _country,
                      onPicked: (value) => _country = value,
                    ),
                  ),
                  _SheetTile(
                    label: 'Source',
                    value: _source.isEmpty
                        ? 'Any source'
                        : BrowseFilters.sources[_source] ?? _source,
                    active: _source.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Source',
                      entries: {
                        '': 'Any source',
                        ...BrowseFilters.sources,
                      },
                      selected: _source,
                      onPicked: (value) => _source = value,
                    ),
                  ),
                  _SheetTile(
                    label: 'Minimum score',
                    value: _minScore.isEmpty ? 'Any score' : '$_minScore+',
                    active: _minScore.isNotEmpty,
                    onTap: () => _pick(
                      title: 'Minimum score',
                      entries: {
                        '': 'Any score',
                        for (final score in BrowseFilters.scores) score: '$score+',
                      },
                      selected: _minScore,
                      onPicked: (value) => _minScore = value,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Choosing a studio shows that studio's catalogue with your "
                    'other filters applied to it.',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 11.5,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: () => Navigator.pop(
                    context,
                    _BrowseSheetResult(
                      genre: _genre,
                      year: _year,
                      season: _season,
                      sort: _sort,
                      filters: BrowseFilters(
                        studio: _studio.trim(),
                        status: _status,
                        country: _country,
                        source: _source,
                        minScore: _minScore,
                      ),
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  child: const Text('Show results'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(AnimePalette p, String hint) =>
      InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: p.textMuted, fontSize: 14),
        isDense: true,
        filled: true,
        fillColor: p.surface2,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.accent),
        ),
      );
}

class _SheetTile extends StatelessWidget {
  const _SheetTile({
    required this.label,
    required this.value,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: active ? p.accentSoft : p.surface2,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: active
                    ? p.accent.withValues(alpha: 0.45)
                    : p.borderStrong,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? p.accent : p.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: p.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionSheet extends StatelessWidget {
  const _OptionSheet({
    required this.title,
    required this.entries,
    required this.selected,
  });

  final String title;
  final Map<String, String> entries;
  final String selected;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final keys = entries.keys.toList();
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: p.glassBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: p.textMuted.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: p.textMuted),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              itemCount: keys.length,
              itemBuilder: (context, index) {
                final key = keys[index];
                final isSelected = key == selected;
                return InkWell(
                  onTap: () => Navigator.pop(context, key),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    color: isSelected ? p.accentSoft : Colors.transparent,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entries[key]!,
                            style: TextStyle(
                              color: isSelected ? p.accent : p.text,
                              fontSize: 14.5,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        if (isSelected)
                          Icon(Icons.check_rounded, size: 20, color: p.accent),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
