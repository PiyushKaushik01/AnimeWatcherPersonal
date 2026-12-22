import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/anime_media.dart';
import '../../services/anilist_service.dart';
import '../../services/profile_store.dart';
import '../../state/user_library.dart';
import '../../theme/app_theme.dart';
import '../../widgets/list_entry_editor.dart';
import '../../widgets/profile_avatar.dart';
import '../mobile_ui.dart';
import '../sheets/mobile_profile_sheet.dart';
import '../widgets/mobile_common.dart';
import '../widgets/mobile_inline_search.dart';

/// Touch-first Home, built to the approved phone mockup and scaled up for
/// tablets. Data comes from the same AniList catalogue and local library as the
/// desktop HomePage.
class MobileHomePage extends StatefulWidget {
  const MobileHomePage({super.key});

  @override
  State<MobileHomePage> createState() => _MobileHomePageState();
}

class _MobileHomePageState extends State<MobileHomePage> {
  late Future<HomeCatalogue> _catalogue = aniListService.fetchHome();
  final MobileInlineSearchController _search = MobileInlineSearchController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openSearchResult(AnimeMedia media) {
    // Keep the search open so returning from the details page lands back on
    // the same query and results.
    context.push('/view/${media.id}');
  }

  void _load() {
    setState(() {
      _catalogue = aniListService.fetchHome();
    });
  }

  Future<void> _refresh() async {
    final future = aniListService.fetchHome();
    setState(() => _catalogue = future);
    try {
      await future;
    } on Object {
      // FutureBuilder paints the error card; the refresh indicator still ends.
    }
  }

  List<AnimeMedia> _continueWatching(HomeCatalogue? home, UserLibrary library) {
    if (library.loaded && library.watching.isNotEmpty) {
      final items = [...library.watching]
        ..sort(
          (a, b) => (b.listUpdatedAt?.millisecondsSinceEpoch ?? 0).compareTo(
            a.listUpdatedAt?.millisecondsSinceEpoch ?? 0,
          ),
        );
      return items;
    }
    return home?.continueWatching ?? const [];
  }

  double _heroHeight(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (MobileUi.compact(size.width)) {
      return (size.height * 0.49).clamp(440.0, 520.0).toDouble();
    }
    return (size.height * 0.49).clamp(360.0, 560.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final library = context.watch<UserLibrary>();
    final heroHeight = _heroHeight(context);
    return ValueListenableBuilder<bool>(
      valueListenable: _search.activeListenable,
      builder: (context, searching, page) => PopScope(
        canPop: !searching,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _search.active) _search.close();
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: searching,
                child: ExcludeSemantics(excluding: searching, child: page),
              ),
            ),
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, -0.02),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: searching
                    ? MobileInlineSearchView(
                        key: const ValueKey('home-inline-search'),
                        controller: _search,
                        onOpen: _openSearchResult,
                        bottomInset: mobileBottomInset(context),
                      )
                    : const SizedBox.shrink(key: ValueKey('home-content')),
              ),
            ),
          ],
        ),
      ),
      child: ColoredBox(
        color: palette.background,
        child: FutureBuilder<HomeCatalogue>(
          future: _catalogue,
          builder: (context, snapshot) {
            final home = snapshot.data;
            final heroItems =
                home?.trending.take(5).toList() ?? const <AnimeMedia>[];
            final continueWatching = _continueWatching(home, library);
            final loading = snapshot.connectionState != ConnectionState.done;
            return RefreshIndicator(
              onRefresh: _refresh,
              color: palette.accent,
              backgroundColor: palette.surface2,
              displacement: 28,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: EdgeInsets.only(bottom: mobileBottomInset(context)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: heroHeight,
                      child: heroItems.isEmpty
                          ? _HomeHeroPlaceholder(
                              loading: loading,
                              onRetry: _load,
                              onSearch: _search.open,
                            )
                          : _MobileHeroCarousel(
                              items: heroItems,
                              onSearch: _search.open,
                            ),
                    ),
                    if (home == null && loading)
                      const _HomeRailsSkeleton()
                    else if (home == null)
                      _HomeLoadError(
                        message: snapshot.error?.toString() ?? 'Unknown error',
                        onRetry: _load,
                      )
                    else ...[
                      const SizedBox(height: 8),
                      if (continueWatching.isNotEmpty)
                        MobileRail(
                          title: 'Continue watching',
                          items: continueWatching,
                          continueWatching: true,
                          onSeeAll: () => context.go('/my-list'),
                        ),
                      MobileRail(
                        title: 'Trending now',
                        items: home.trending,
                        onSeeAll: () => context.go('/browse'),
                      ),
                      MobileRail(
                        title: 'Popular anime',
                        items: home.popular,
                        onSeeAll: () => context.go('/browse'),
                      ),
                      MobileRail(
                        title: 'This season',
                        items: home.seasonal,
                        onSeeAll: () => context.go('/browse'),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/* =========================================================
   HERO
========================================================= */

class _MobileHeroCarousel extends StatefulWidget {
  const _MobileHeroCarousel({required this.items, required this.onSearch});

  final List<AnimeMedia> items;
  final VoidCallback onSearch;

  @override
  State<_MobileHeroCarousel> createState() => _MobileHeroCarouselState();
}

class _MobileHeroCarouselState extends State<_MobileHeroCarousel> {
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void didUpdateWidget(covariant _MobileHeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length ||
        (oldWidget.items.isNotEmpty &&
            widget.items.isNotEmpty &&
            oldWidget.items.first.id != widget.items.first.id)) {
      _index = 0;
      _startTimer();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || widget.items.length < 2) return;
      _select((_index + 1) % widget.items.length);
    });
  }

  void _select(int value) {
    if (value == _index) return;
    setState(() => _index = value);
    _startTimer();
  }

  void _step(int delta) {
    if (widget.items.length < 2) return;
    _select((_index + delta) % widget.items.length);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.items.isEmpty ? 0 : _index % widget.items.length;
    final media = widget.items[index];
    final size = MediaQuery.sizeOf(context);
    final compact = MobileUi.compact(size.width);
    final gutter = mobileGutter(size.width);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = context.animePalette;
    final scrim = isDark ? Colors.black : const Color(0xFFEAF0FA);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -160) _step(1);
        if (velocity > 160) _step(-1);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 520),
              switchInCurve: Curves.easeOut,
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: Image.network(
                media.heroImage,
                key: ValueKey(media.id),
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                alignment: const Alignment(0, -0.42),
                filterQuality: FilterQuality.medium,
                cacheWidth:
                    (size.width *
                            MediaQuery.devicePixelRatioOf(context) *
                            (compact ? 1.3 : 1.0))
                        .round(),
                errorBuilder: (_, _, _) => _HeroFallback(mediaId: media.id),
              ),
            ),
          ),
          // Top scrim keeps the status icons and app bar legible; the long
          // bottom fade melts the artwork into the pure-black page.
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scrim.withValues(alpha: 0.56),
                    scrim.withValues(alpha: 0.14),
                    Colors.transparent,
                    Colors.transparent,
                    scrim.withValues(alpha: 0.30),
                    scrim.withValues(alpha: 0.72),
                    scrim.withValues(alpha: 0.94),
                    palette.background,
                  ],
                  stops: const [0, 0.2, 0.38, 0.48, 0.63, 0.78, 0.91, 1],
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomLeft,
                  end: Alignment.centerRight,
                  colors: isDark
                      ? const [
                          Color(0x99000000),
                          Color(0x52000000),
                          Color(0x00000000),
                        ]
                      : const [
                          Color(0x66EAF0FA),
                          Color(0x26EAF0FA),
                          Color(0x00EAF0FA),
                        ],
                  stops: const [0, 0.48, 0.95],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _HeroTopBar(gutter: gutter, onSearch: widget.onSearch),
          ),
          Positioned(
            left: gutter,
            right: gutter,
            bottom: 0,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 420),
              switchInCurve: const Cubic(0.2, 0.75, 0.25, 1),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.035),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: _HeroCopy(
                key: ValueKey('copy-${media.id}'),
                media: media,
                index: index,
                count: widget.items.length,
                compact: compact,
                onSelect: _select,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroTopBar extends StatelessWidget {
  const _HeroTopBar({required this.gutter, required this.onSearch});

  final double gutter;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final mq = MediaQuery.of(context);
    final top = mq.padding.top + 8;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, top, gutter, 0),
      child: Row(
        children: [
          Image.asset(
            'assets/kitsune-logo.png',
            width: 34,
            height: 34,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'AnimeWatcher',
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                color: p.text,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.45,
                shadows: const [
                  Shadow(blurRadius: 14, color: Color(0x99000000)),
                ],
              ),
            ),
          ),
          MobileCircleButton(
            icon: Icons.search_rounded,
            tooltip: 'Search anime',
            size: 44,
            onTap: onSearch,
          ),
          const SizedBox(width: 10),
          ListenableBuilder(
            listenable: ProfileStore.instance,
            builder: (context, _) {
              final profile = ProfileStore.instance.active;
              return Semantics(
                button: true,
                label: profile == null ? 'Profile and sign in' : 'Profile menu',
                child: InkWell(
                  onTap: () => showMobileProfileSheet(context),
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.glass.withValues(alpha: 0.72),
                      border: Border.all(color: p.glassBorder),
                    ),
                    alignment: Alignment.center,
                    child: ProfileAvatar(
                      profile: profile,
                      size: 36,
                      palette: p,
                      selected: profile != null,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _HeroCopy extends StatefulWidget {
  const _HeroCopy({
    required this.media,
    required this.index,
    required this.count,
    required this.compact,
    required this.onSelect,
    super.key,
  });

  final AnimeMedia media;
  final int index;
  final int count;
  final bool compact;
  final ValueChanged<int> onSelect;

  @override
  State<_HeroCopy> createState() => _HeroCopyState();
}

class _HeroCopyState extends State<_HeroCopy> {
  late bool _inList = widget.media.isOnList;

  @override
  void didUpdateWidget(covariant _HeroCopy oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.id != widget.media.id) {
      _inList = widget.media.isOnList;
    }
  }

  Future<void> _addToList() async {
    final result = await showAniListEntryEditor(context, widget.media);
    if (result != null && mounted) setState(() => _inList = true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final media = widget.media;
    final compact = widget.compact;
    final titleSize = compact ? 31.0 : 40.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (media.nativeTitle.isNotEmpty)
            Text(
              media.nativeTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.textSecondary.withValues(alpha: 0.88),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5,
                shadows: const [
                  Shadow(blurRadius: 10, color: Color(0x99000000)),
                ],
              ),
            ),
          if (media.nativeTitle.isNotEmpty) const SizedBox(height: 7),
          Text(
            media.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFFFAFAFA),
              fontSize: titleSize,
              fontWeight: FontWeight.w800,
              height: 1.07,
              letterSpacing: -0.9,
              shadows: const [Shadow(blurRadius: 24, color: Color(0xB3000000))],
            ),
          ),
          const SizedBox(height: 10),
          _HeroMeta(media: media),
          const SizedBox(height: 15),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () => context.push('/view/${media.id}'),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text(
                  'View anime',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.fromLTRB(14, 0, 18, 0),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: p.accent,
                  foregroundColor: const Color(0xFF101827),
                  textStyle: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: _inList ? 'Edit list entry' : 'Add to list',
                child: Semantics(
                  button: true,
                  label: _inList ? 'Edit list entry' : 'Add to list',
                  child: OutlinedButton(
                    onPressed: _addToList,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(46, 46),
                      fixedSize: const Size(46, 46),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: p.text,
                      backgroundColor: Colors.black.withValues(alpha: 0.34),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.24),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Icon(
                      _inList ? Icons.edit_outlined : Icons.add_rounded,
                      size: 21,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (var dot = 0; dot < widget.count; dot++)
                Semantics(
                  button: true,
                  selected: dot == widget.index,
                  label: 'Featured anime ${dot + 1} of ${widget.count}',
                  child: InkWell(
                    onTap: () => widget.onSelect(dot),
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 34,
                      height: 44,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOut,
                          width: dot == widget.index ? 22 : 6,
                          height: 4.5,
                          decoration: BoxDecoration(
                            color: dot == widget.index
                                ? p.accent
                                : p.textSecondary.withValues(alpha: 0.48),
                            borderRadius: BorderRadius.circular(5),
                            boxShadow: dot == widget.index
                                ? [
                                    BoxShadow(
                                      color: p.accent.withValues(alpha: 0.45),
                                      blurRadius: 10,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroMeta extends StatelessWidget {
  const _HeroMeta({required this.media});

  final AnimeMedia media;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final items = <Widget>[
      if (media.score != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_rounded, size: 15, color: p.star),
            const SizedBox(width: 4),
            Text((media.score! / 10).toStringAsFixed(1), style: _style(p)),
          ],
        ),
      if (media.format.isNotEmpty) Text(media.format, style: _style(p)),
      if (media.episodes != null)
        Text('${media.episodes} eps', style: _style(p)),
      if (media.seasonLabel.isNotEmpty)
        Text(media.seasonLabel, style: _style(p)),
    ];
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 0,
      runSpacing: 4,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0)
            Container(
              width: 3.5,
              height: 3.5,
              margin: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: 0.85),
                shape: BoxShape.circle,
              ),
            ),
          items[i],
        ],
      ],
    );
  }

  TextStyle _style(AnimePalette p) => const TextStyle(
    color: Color(0xFFE2E2E6),
    fontSize: 11.8,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
    shadows: [Shadow(blurRadius: 10, color: Color(0xAA000000))],
  );
}

class _HeroFallback extends StatelessWidget {
  const _HeroFallback({required this.mediaId});

  final int mediaId;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final shift = ((mediaId % 7) - 3) * 0.08;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.55 + shift, -0.5),
          radius: 1.15,
          colors: [
            p.accent.withValues(alpha: 0.34),
            const Color(0xFF101114),
            p.background,
          ],
        ),
      ),
    );
  }
}

class _HomeHeroPlaceholder extends StatelessWidget {
  const _HomeHeroPlaceholder({
    required this.loading,
    required this.onRetry,
    required this.onSearch,
  });

  final bool loading;
  final VoidCallback onRetry;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final gutter = mobileGutter(MediaQuery.sizeOf(context).width);
    return Stack(
      fit: StackFit.expand,
      children: [
        const _HeroFallback(mediaId: 2),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _HeroTopBar(gutter: gutter, onSearch: onSearch),
        ),
        if (loading)
          Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: p.accent,
              ),
            ),
          ),
        if (!loading)
          Positioned(
            left: gutter,
            right: gutter,
            bottom: 18,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'AniList could not be reached.',
                    style: TextStyle(color: p.textSecondary, fontSize: 13),
                  ),
                ),
                TextButton(onPressed: onRetry, child: const Text('Retry')),
              ],
            ),
          ),
      ],
    );
  }
}

/* =========================================================
   LOADING / ERROR
========================================================= */

class _HomeRailsSkeleton extends StatelessWidget {
  const _HomeRailsSkeleton();

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final cardWidth = MobileUi.compact(width) ? 140.0 : 164.0;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var section = 0; section < 2; section++) ...[
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: _Skeleton(width: section == 0 ? 176 : 130, height: 20),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: cardWidth * 1.5 + 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(horizontal: gutter),
                itemCount: 4,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Skeleton(
                      width: cardWidth,
                      height: cardWidth * 1.5,
                      radius: 12,
                    ),
                    const SizedBox(height: 9),
                    _Skeleton(width: cardWidth * 0.78, height: 12),
                    const SizedBox(height: 6),
                    _Skeleton(width: cardWidth * 0.42, height: 10),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 30),
          ],
        ],
      ),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.width, required this.height, this.radius = 6});

  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [p.surface2, p.surface3, p.surface2]),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class _HomeLoadError extends StatelessWidget {
  const _HomeLoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final gutter = mobileGutter(MediaQuery.sizeOf(context).width);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 18, 12, 14),
        decoration: BoxDecoration(
          color: p.surface1,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.wifi_off_rounded, color: p.textMuted, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Could not load AniList',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.textMuted, fontSize: 12, height: 1.45),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 48,
              child: FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
