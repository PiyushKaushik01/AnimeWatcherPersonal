import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import '../widgets/app_select.dart';

class BrowsePage extends StatefulWidget {
  const BrowsePage({this.type = 'ANIME', this.title = 'Discover', super.key});

  final String type;
  final String title;

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  static const _genres = [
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
  static const _sorts = <String, String>{
    'POPULARITY_DESC': 'Sort: Popularity',
    'SCORE_DESC': 'Sort: Highest rated',
    'FAVOURITES_DESC': 'Sort: Most favourited',
    'START_DATE_DESC': 'Sort: Newest',
    'START_DATE': 'Sort: Oldest',
    'TITLE_ROMAJI': 'Sort: Title A–Z',
  };
  static const _seasons = <String, String>{
    'WINTER': 'Winter',
    'SPRING': 'Spring',
    'SUMMER': 'Summer',
    'FALL': 'Fall',
  };

  final _scroll = ScrollController();
  final _search = TextEditingController();
  Timer? _debounce;
  List<AnimeMedia> _items = [];
  String _genre = '';
  String _year = '';
  String _season = '';
  String _sort = '';
  BrowseFilters _filters = const BrowseFilters();
  int _page = 1;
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

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _loadPage(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll
      ..removeListener(_maybeLoadMore)
      ..dispose();
    _search.dispose();
    super.dispose();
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
        _items = [];
        _page = 0;
        _hasNext = true;
        _total = 0;
      }
    });

    try {
      final result = await aniListService.fetchPage(
        page: nextPage,
        type: widget.type,
        search: _search.text,
        genre: _genre,
        year: _year,
        season: widget.type == 'ANIME' ? _season : '',
        sort: _effectiveSort,
        studio: _filters.studio,
        status: widget.type == 'ANIME' ? _filters.status : '',
        country: _filters.country,
        source: _filters.source,
        minScore: _filters.minScoreApi,
        minScoreRaw: _filters.minScore,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _items = reset ? result.items : [..._items, ...result.items];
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

  void _filterChanged() => _loadPage(reset: true);

  void _clearAll() {
    _search.clear();
    setState(() {
      _genre = '';
      _year = '';
      _season = '';
      _sort = '';
      _filters = const BrowseFilters();
    });
    _filterChanged();
  }

  Future<void> _openFilters() async {
    final result = await showDialog<BrowseFilters>(
      context: context,
      builder: (_) => _MoreFiltersDialog(initial: _filters),
    );
    if (result == null) return;
    setState(() => _filters = result);
    _filterChanged();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final isAnime = widget.type == 'ANIME';
    final nowYear = DateTime.now().year;
    final chips = _filters.chips;

    return LayoutBuilder(
      builder: (context, constraints) {
        final grid = _gridFor(constraints.maxWidth);
        return CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(53, 52, 53, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontSize: 52,
                            letterSpacing: -2.1,
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFFFAFAFA)
                                : palette.text,
                          ),
                    ),
                    const SizedBox(height: 22),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 320,
                          child: _SearchField(
                            controller: _search,
                            hint: 'Search ${isAnime ? 'anime' : 'manga'}',
                            palette: palette,
                            onChanged: (_) {
                              _debounce?.cancel();
                              _debounce = Timer(
                                const Duration(milliseconds: 420),
                                _filterChanged,
                              );
                            },
                            onClear: () {
                              _search.clear();
                              _filterChanged();
                            },
                          ),
                        ),
                        _FilterSelect(
                          value: _genre,
                          placeholder: 'Genre',
                          entries: {for (final item in _genres) item: item},
                          palette: palette,
                          onChanged: (value) {
                            setState(() => _genre = value ?? '');
                            _filterChanged();
                          },
                        ),
                        _FilterSelect(
                          value: _year,
                          placeholder: 'Year',
                          entries: {
                            for (var year = nowYear; year >= 1950; year--)
                              '$year': '$year',
                          },
                          palette: palette,
                          onChanged: (value) {
                            setState(() => _year = value ?? '');
                            _filterChanged();
                          },
                        ),
                        if (isAnime)
                          _FilterSelect(
                            value: _season,
                            placeholder: 'Season',
                            entries: _seasons,
                            palette: palette,
                            onChanged: (value) {
                              setState(() => _season = value ?? '');
                              _filterChanged();
                            },
                          ),
                        _FilterSelect(
                          value: _sort,
                          placeholder: 'Sort: Trending',
                          entries: _sorts,
                          palette: palette,
                          onChanged: (value) {
                            setState(() => _sort = value ?? '');
                            _filterChanged();
                          },
                        ),
                        _MoreFiltersButton(
                          palette: palette,
                          count: _filters.count,
                          onTap: _openFilters,
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 7,
                            children: [
                              if (_search.text.trim().isNotEmpty)
                                _FilterChip(
                                  label: '“${_search.text.trim()}”',
                                  palette: palette,
                                  onRemove: () {
                                    _search.clear();
                                    _filterChanged();
                                  },
                                ),
                              if (_genre.isNotEmpty)
                                _FilterChip(
                                  label: _genre,
                                  palette: palette,
                                  onRemove: () {
                                    setState(() => _genre = '');
                                    _filterChanged();
                                  },
                                ),
                              if (_year.isNotEmpty)
                                _FilterChip(
                                  label: _year,
                                  palette: palette,
                                  onRemove: () {
                                    setState(() => _year = '');
                                    _filterChanged();
                                  },
                                ),
                              if (_season.isNotEmpty)
                                _FilterChip(
                                  label: _seasons[_season] ?? _season,
                                  palette: palette,
                                  onRemove: () {
                                    setState(() => _season = '');
                                    _filterChanged();
                                  },
                                ),
                              for (final chip in chips)
                                _FilterChip(
                                  label: chip.label,
                                  palette: palette,
                                  onRemove: () {
                                    setState(
                                      () =>
                                          _filters = _filters.without(chip.key),
                                    );
                                    _filterChanged();
                                  },
                                ),
                            ],
                          ),
                        ),
                        Text(
                          _filters.studio.isEmpty && _total > 0
                              ? '${_formatCount(_total)} anime'
                              : '',
                          style: TextStyle(
                            color: palette.textMuted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_activeCount > 0 || _search.text.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 14),
                            child: TextButton(
                              onPressed: _clearAll,
                              child: const Text('Clear all'),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            if (_firstLoad)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(53, 0, 53, 70),
                sliver: SliverGrid.builder(
                  itemCount: 12,
                  gridDelegate: grid,
                  itemBuilder: (context, index) =>
                      _SkeletonCard(palette: palette),
                ),
              )
            else if (_items.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(53, 0, 53, 0),
                sliver: SliverGrid.builder(
                  itemCount: _items.length,
                  gridDelegate: grid,
                  itemBuilder: (context, index) =>
                      AnimeCard(media: _items[index]),
                ),
              )
            else if (_error != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(53, 0, 53, 70),
                sliver: SliverToBoxAdapter(
                  child: _EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: 'AniList is unavailable',
                    description: _error!,
                    palette: palette,
                    action: 'Retry',
                    onAction: _filterChanged,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(53, 0, 53, 70),
                sliver: SliverToBoxAdapter(
                  child: _EmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'No results found',
                    description: 'Try changing your search or filters.',
                    palette: palette,
                    action: 'Clear filters',
                    onAction: _clearAll,
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 120,
                child: Center(
                  child: _loading
                      ? SizedBox(
                          width: 21,
                          height: 21,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        )
                      : _hasNext
                      ? Text(
                          'Scroll to load more',
                          style: TextStyle(
                            color: palette.textMuted,
                            fontSize: 11,
                          ),
                        )
                      : _items.isNotEmpty
                      ? Text(
                          'You’re all caught up',
                          style: TextStyle(
                            color: palette.textMuted,
                            fontSize: 11,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Portrait poster grid: `list-card` is 2:3. Columns stay wide enough for a
  /// full title line, so desktop windows get six or seven generous posters
  /// instead of a crowded wall of tiny cards.
  static SliverGridDelegate _gridFor(double width) {
    final content = (width - 106).clamp(0.0, double.infinity);
    final columns = (content / 240).floor().clamp(2, 8);
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      childAspectRatio: 2 / 3,
      crossAxisSpacing: 22,
      mainAxisSpacing: 30,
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

class BrowseFilters {
  const BrowseFilters({
    this.studio = '',
    this.status = '',
    this.country = '',
    this.source = '',
    this.minScore = '',
  });

  final String studio;
  final String status;
  final String country;
  final String source;
  final String minScore;

  int get count => [
    studio,
    status,
    country,
    source,
    minScore,
  ].where((value) => value.isNotEmpty).length;

  int? get minScoreApi =>
      minScore.isEmpty ? null : (double.parse(minScore) * 10 - 1).round();

  List<ChipData> get chips => [
    if (studio.isNotEmpty) ChipData('studio', 'Studio: $studio'),
    if (status.isNotEmpty) ChipData('status', _statusLabel(status)),
    if (country.isNotEmpty) ChipData('country', _countryLabel(country)),
    if (source.isNotEmpty)
      ChipData('source', 'Source: ${_sourceLabel(source)}'),
    if (minScore.isNotEmpty) ChipData('minScore', 'Score $minScore+'),
  ];

  BrowseFilters without(String key) => BrowseFilters(
    studio: key == 'studio' ? '' : studio,
    status: key == 'status' ? '' : status,
    country: key == 'country' ? '' : country,
    source: key == 'source' ? '' : source,
    minScore: key == 'minScore' ? '' : minScore,
  );

  static const statuses = <String, String>{
    'RELEASING': 'Airing',
    'FINISHED': 'Finished',
    'NOT_YET_RELEASED': 'Upcoming',
    'HIATUS': 'Hiatus',
    'CANCELLED': 'Cancelled',
  };

  static const countries = <String, String>{
    'JP': 'Japan',
    'KR': 'South Korea',
    'CN': 'China',
    'TW': 'Taiwan',
  };

  static const sources = <String, String>{
    'ORIGINAL': 'Original',
    'MANGA': 'Manga',
    'LIGHT_NOVEL': 'Light novel',
    'WEB_NOVEL': 'Web novel',
    'NOVEL': 'Novel',
    'VISUAL_NOVEL': 'Visual novel',
    'VIDEO_GAME': 'Video game',
    'OTHER': 'Other',
  };

  static const scores = ['5', '6', '7', '7.5', '8', '8.5'];

  static String _statusLabel(String value) => statuses[value] ?? value;
  static String _countryLabel(String value) => countries[value] ?? value;
  static String _sourceLabel(String value) => sources[value] ?? value;
}

class ChipData {
  const ChipData(this.key, this.label);
  final String key;
  final String label;
}

class _MoreFiltersButton extends StatelessWidget {
  const _MoreFiltersButton({
    required this.palette,
    required this.count,
    required this.onTap,
  });
  final AnimePalette palette;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface2,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          border: Border.all(color: palette.borderStrong),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.tune_rounded, size: 17, color: palette.textSecondary),
            const SizedBox(width: 9),
            Text(
              'More filters',
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 7),
              Container(
                constraints: const BoxConstraints(minWidth: 18),
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  color: palette.accent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Center(
                  child: Text(
                    '$count',
                    style: TextStyle(
                      color: palette.background,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _FilterSelect extends StatelessWidget {
  const _FilterSelect({
    required this.value,
    required this.placeholder,
    required this.entries,
    required this.palette,
    required this.onChanged,
  });
  final String value;
  final String placeholder;
  final Map<String, String> entries;
  final AnimePalette palette;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 42,
    constraints: const BoxConstraints(minWidth: 118),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: value.isEmpty ? palette.surface2 : palette.accentSoft,
      border: Border.all(
        color: value.isEmpty
            ? palette.borderStrong
            : palette.accent.withValues(alpha: 0.5),
      ),
      borderRadius: BorderRadius.circular(10),
    ),
    child: AppSelect<String>(
      value: value.isEmpty ? null : value,
      menuWidth: 210,
      items: [
        for (final entry in entries.entries)
          AppSelectItem(value: entry.key, label: entry.value),
      ],
      onChanged: onChanged,
      triggerBuilder: (context, isOpen, toggle) => InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                value.isEmpty ? placeholder : (entries[value] ?? value),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: value.isEmpty ? palette.textSecondary : palette.text,
                  fontSize: 12.5,
                  fontWeight: value.isEmpty ? FontWeight.w600 : FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              color: isOpen ? palette.accent : palette.textMuted,
              size: 17,
            ),
          ],
        ),
      ),
    ),
  );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.palette,
    required this.onRemove,
  });
  final String label;
  final AnimePalette palette;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.accentSoft,
    borderRadius: BorderRadius.circular(50),
    child: InkWell(
      onTap: onRemove,
      borderRadius: BorderRadius.circular(50),
      child: Container(
        height: 28,
        padding: const EdgeInsets.only(left: 12, right: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: palette.accent,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 7),
            Icon(Icons.close, size: 12, color: palette.accent),
          ],
        ),
      ),
    ),
  );
}

class _MoreFiltersDialog extends StatefulWidget {
  const _MoreFiltersDialog({required this.initial});
  final BrowseFilters initial;

  @override
  State<_MoreFiltersDialog> createState() => _MoreFiltersDialogState();
}

class _MoreFiltersDialogState extends State<_MoreFiltersDialog> {
  late final TextEditingController _studio = TextEditingController(
    text: widget.initial.studio,
  );
  late String _status = widget.initial.status;
  late String _country = widget.initial.country;
  late String _source = widget.initial.source;
  late String _minScore = widget.initial.minScore;

  @override
  void dispose() {
    _studio.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
    _studio.clear();
    _status = '';
    _country = '';
    _source = '';
    _minScore = '';
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return Dialog(
      backgroundColor: palette.surface1,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: palette.glassBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 24, 26, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'More filters',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: palette.textMuted, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _DialogField(
                label: 'Studio',
                child: TextField(
                  controller: _studio,
                  style: TextStyle(color: palette.text, fontSize: 13),
                  decoration: _inputDecoration('e.g. MAPPA', palette),
                ),
              ),
              _DialogSelect(
                label: 'Status',
                value: _status,
                placeholder: 'Any status',
                entries: BrowseFilters.statuses,
                palette: palette,
                onChanged: (v) => setState(() => _status = v ?? ''),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _DialogSelect(
                      label: 'Country',
                      value: _country,
                      placeholder: 'Any country',
                      entries: BrowseFilters.countries,
                      palette: palette,
                      onChanged: (v) => setState(() => _country = v ?? ''),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _DialogSelect(
                      label: 'Source',
                      value: _source,
                      placeholder: 'Any source',
                      entries: BrowseFilters.sources,
                      palette: palette,
                      onChanged: (v) => setState(() => _source = v ?? ''),
                    ),
                  ),
                ],
              ),
              _DialogSelect(
                label: 'Minimum score',
                value: _minScore,
                placeholder: 'Any score',
                entries: {
                  for (final score in BrowseFilters.scores) score: '$score+',
                },
                palette: palette,
                onChanged: (v) => setState(() => _minScore = v ?? ''),
              ),
              Text(
                "Choosing a studio shows that studio's catalogue with your "
                'other filters applied to it.',
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 11.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  TextButton(onPressed: _reset, child: const Text('Reset')),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(
                      context,
                      BrowseFilters(
                        studio: _studio.text.trim(),
                        status: _status,
                        country: _country,
                        source: _source,
                        minScore: _minScore,
                      ),
                    ),
                    child: const Text('Apply'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hint, AnimePalette palette) =>
      InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: palette.textMuted, fontSize: 13),
        isDense: true,
        filled: true,
        fillColor: palette.surface2,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.accent),
        ),
      );
}

class _DialogField extends StatelessWidget {
  const _DialogField({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(
            color: context.animePalette.textMuted,
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
          ),
        ),
        const SizedBox(height: 7),
        child,
      ],
    ),
  );
}

class _DialogSelect extends StatelessWidget {
  const _DialogSelect({
    required this.label,
    required this.value,
    required this.placeholder,
    required this.entries,
    required this.palette,
    required this.onChanged,
  });
  final String label;
  final String value;
  final String placeholder;
  final Map<String, String> entries;
  final AnimePalette palette;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => _DialogField(
    label: label,
    child: Container(
      height: 43,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.surface2,
        border: Border.all(color: palette.borderStrong),
        borderRadius: BorderRadius.circular(10),
      ),
      child: AppSelect<String>(
        value: value.isEmpty ? null : value,
        items: [
          for (final entry in entries.entries)
            AppSelectItem(value: entry.key, label: entry.value),
        ],
        onChanged: onChanged,
        triggerBuilder: (context, isOpen, toggle) => InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  value.isEmpty ? placeholder : (entries[value] ?? value),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: value.isEmpty ? palette.textMuted : palette.text,
                    fontSize: 13,
                    fontWeight: value.isEmpty
                        ? FontWeight.w500
                        : FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: isOpen ? palette.accent : palette.textMuted,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.hint,
    required this.palette,
    required this.onChanged,
    required this.onClear,
  });
  final TextEditingController controller;
  final String hint;
  final AnimePalette palette;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 42,
    child: TextField(
      controller: controller,
      onChanged: onChanged,
      style: TextStyle(color: palette.text, fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: palette.textMuted),
        prefixIcon: Icon(Icons.search, color: palette.textMuted, size: 18),
        suffixIcon: controller.text.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  'CTRL K',
                  style: TextStyle(color: palette.textMuted, fontSize: 8),
                ),
              )
            : IconButton(
                tooltip: 'Clear search',
                onPressed: onClear,
                icon: Icon(Icons.close, color: palette.textMuted, size: 15),
              ),
        filled: true,
        fillColor: palette.surface2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.accent),
        ),
      ),
    ),
  );
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.palette});
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 2 / 3,
    child: Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [palette.surface2, palette.surface3, palette.surface2],
          stops: const [0.2, 0.5, 0.8],
        ),
        borderRadius: BorderRadius.circular(13),
      ),
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.description,
    required this.palette,
    required this.action,
    required this.onAction,
  });
  final IconData icon;
  final String title;
  final String description;
  final AnimePalette palette;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 230),
    alignment: Alignment.center,
    padding: const EdgeInsets.all(25),
    decoration: BoxDecoration(
      color: palette.glass,
      border: Border.all(color: palette.glassBorder),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: palette.textMuted, size: 27),
        const SizedBox(height: 13),
        Text(
          title,
          style: TextStyle(
            color: palette.text,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(color: palette.textMuted, fontSize: 12),
        ),
        const SizedBox(height: 15),
        TextButton(onPressed: onAction, child: Text(action)),
      ],
    ),
  );
}
