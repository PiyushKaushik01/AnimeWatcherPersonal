import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../state/user_library.dart';
import '../theme/app_scroll.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import '../widgets/app_motion.dart';
import '../widgets/hero_fade.dart';
import '../widgets/list_entry_editor.dart';
import '../widgets/media_metadata.dart';
import '../widgets/quick_search.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Future<HomeCatalogue> _catalogue = aniListService.fetchHome();
  final SmoothScrollController _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _load() => setState(() {
    _catalogue = aniListService.fetchHome();
  });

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

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final library = context.watch<UserLibrary>();
    return FutureBuilder<HomeCatalogue>(
      future: _catalogue,
      builder: (context, snapshot) {
        final home = snapshot.data;
        final heroItems =
            home?.trending.take(6).toList() ?? const <AnimeMedia>[];
        final continueWatching = _continueWatching(home, library);

        return Stack(
          children: [
            Positioned.fill(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.only(bottom: 50),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: _heroHeight(context),
                      child: AppFadeSwitcher(
                        child: heroItems.isEmpty
                            ? _HeroLoading(
                                key: const ValueKey('home-hero-loading'),
                                palette: palette,
                              )
                            : _HeroCarousel(
                                key: const ValueKey('home-hero'),
                                items: heroItems,
                              ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(53, 26, 53, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (snapshot.hasError)
                            _LoadError(
                              message: snapshot.error.toString(),
                              onRetry: _load,
                            )
                          else
                            AppFadeSwitcher(
                              child: snapshot.connectionState !=
                                      ConnectionState.done
                                  ? const _SectionLoading(
                                      key: ValueKey('home-sections-loading'),
                                    )
                                  : Column(
                                      key: const ValueKey('home-sections'),
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (continueWatching.isNotEmpty)
                                          _MediaSection(
                                            title: 'Continue watching',
                                            media: continueWatching,
                                            continueWatching: true,
                                          ),
                                        _MediaSection(
                                          title: 'Trending now',
                                          media: home!.trending,
                                        ),
                                        _MediaSection(
                                          title: 'Popular anime',
                                          media: home.popular,
                                        ),
                                        _MediaSection(
                                          title: 'This season',
                                          media: home.seasonal,
                                        ),
                                      ],
                                    ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 17,
              right: 53,
              child: _SearchShortcut(palette: palette),
            ),
          ],
        );
      },
    );
  }

  double _heroHeight(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.68).clamp(560.0, 760.0).toDouble();
}

/// Owns the auto-advance timer so rotating the hero never rebuilds the
/// carousels below it.
class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({required this.items, super.key});

  final List<AnimeMedia> items;

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted) return;
      setState(() => _index++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.items.isEmpty ? 0 : _index % widget.items.length;
    return _HomeHero(
      media: widget.items[index],
      index: index,
      count: widget.items.length,
      onSelect: (value) => setState(() => _index = value),
    );
  }
}

class _HomeHero extends StatelessWidget {
  const _HomeHero({
    required this.media,
    required this.index,
    required this.count,
    required this.onSelect,
  });

  final AnimeMedia media;
  final int index;
  final int count;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Artwork and scrims share one fade so the hero dissolves into the
        // page instead of ending on a hard edge.
        Positioned.fill(
          child: HeroFade(
            fadeStart: 0.88,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (media.heroImage.isEmpty)
                  _heroFallback(palette)
                else
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 1100),
                    child: Image.network(
                      media.heroImage,
                      key: ValueKey(media.id),
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.cover,
                      cacheWidth:
                          (MediaQuery.sizeOf(context).width *
                                  MediaQuery.devicePixelRatioOf(context) *
                                  0.9)
                              .round(),
                      alignment: const Alignment(0, -0.35),
                      errorBuilder: (_, _, _) => _heroFallback(palette),
                    ),
                  ),
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          (isDark ? Colors.black : const Color(0xFFEAF0FA))
                              .withValues(alpha: 0.5),
                          (isDark ? Colors.black : const Color(0xFFEAF0FA))
                              .withValues(alpha: 0.12),
                          Colors.transparent,
                          Colors.transparent,
                          palette.background.withValues(alpha: 0.35),
                          palette.background.withValues(alpha: 0.82),
                          palette.background,
                          palette.background,
                        ],
                        stops: const [0, 0.12, 0.3, 0.52, 0.7, 0.84, 0.94, 1],
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: isDark
                            ? const [
                                Color(0xC7000000),
                                Color(0x8A000000),
                                Color(0x42000000),
                                Color(0x14000000),
                                Colors.transparent,
                              ]
                            : const [
                                Color(0xA6EAF0FA),
                                Color(0x75EAF0FA),
                                Color(0x3DEAF0FA),
                                Color(0x12EAF0FA),
                                Colors.transparent,
                              ],
                        stops: const [0, 0.25, 0.45, 0.66, 0.88],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(53, 44, 53, 54),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 550),
                switchInCurve: const Cubic(0.2, 0.75, 0.25, 1),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.025),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: Column(
                  key: ValueKey(media.id),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (media.nativeTitle.isNotEmpty)
                      Text(
                        media.nativeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 11,
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    const SizedBox(height: 13),
                    Text(
                      media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: isDark
                                ? const Color(0xFFFAFAFA)
                                : palette.text,
                            fontSize: 56,
                            height: 1.08,
                            letterSpacing: -2.1,
                            shadows: isDark
                                ? const [
                                    Shadow(
                                      blurRadius: 34,
                                      color: Color(0xCC000000),
                                    ),
                                  ]
                                : null,
                          ),
                    ),
                    const SizedBox(height: 15),
                    if (media.description.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Text(
                          media.description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark
                                ? const Color(0xFFE8E8E8)
                                : palette.textSecondary,
                            fontSize: 13.5,
                            height: 1.62,
                            shadows: isDark
                                ? const [
                                    Shadow(
                                      blurRadius: 18,
                                      color: Color(0xB3000000),
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      ),
                    const SizedBox(height: 19),
                    MediaMetadataLine(media: media),
                    const SizedBox(height: 25),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: () => context.go('/view/${media.id}'),
                          icon: const Icon(Icons.play_arrow_rounded, size: 20),
                          label: const Text('View anime'),
                        ),
                        const SizedBox(width: 21),
                        _HeroListButton(media: media, palette: palette),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 22,
          left: 53,
          child: Row(
            children: List.generate(
              count,
              (dot) => Padding(
                padding: const EdgeInsets.only(right: 7),
                child: InkWell(
                  onTap: () => onSelect(dot),
                  borderRadius: BorderRadius.circular(4),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    width: dot == index ? 25 : 7,
                    height: 4,
                    decoration: BoxDecoration(
                      color: dot == index
                          ? palette.accent
                          : palette.textSecondary.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _heroFallback(AnimePalette palette) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(0.72, -0.42),
        radius: 1.15,
        colors: [palette.accent.withValues(alpha: 0.26), palette.background],
      ),
    ),
  );
}

/// `â˜… 8.8 Â· TV Â· 12 EPISODES Â· FALL 2026` â€” see `MediaMetadataLine`.
class _HeroListButton extends StatefulWidget {
  const _HeroListButton({required this.media, required this.palette});
  final AnimeMedia media;
  final AnimePalette palette;

  @override
  State<_HeroListButton> createState() => _HeroListButtonState();
}

class _HeroListButtonState extends State<_HeroListButton> {
  late bool _inList = widget.media.isOnList;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () async {
      final result = await showAniListEntryEditor(context, widget.media);
      if (result != null && mounted) setState(() => _inList = true);
    },
    icon: Icon(_inList ? Icons.edit_outlined : Icons.add_rounded, size: 18),
    label: Text(_inList ? 'Edit list entry' : 'Add to list'),
    style: OutlinedButton.styleFrom(
      foregroundColor: widget.palette.text,
      side: BorderSide(color: widget.palette.borderStrong),
      backgroundColor: widget.palette.glass.withValues(alpha: 0.5),
      minimumSize: const Size(0, 43),
      padding: const EdgeInsets.symmetric(horizontal: 17),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
  );
}

class _HeroLoading extends StatelessWidget {
  const _HeroLoading({required this.palette, super.key});
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0.6, -0.5),
            radius: 0.9,
            colors: [
              palette.accent.withValues(alpha: 0.18),
              palette.background,
            ],
          ),
        ),
      ),
      const Positioned(
        left: 53,
        right: 53,
        bottom: 46,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ShimmerBox(width: 124, height: 12, radius: 6),
            SizedBox(height: 16),
            ShimmerBox(width: 380, height: 48, radius: 12),
            SizedBox(height: 16),
            ShimmerBox(width: 270, height: 13, radius: 6),
            SizedBox(height: 8),
            ShimmerBox(width: 210, height: 13, radius: 6),
            SizedBox(height: 24),
            Row(
              children: [
                ShimmerBox(width: 142, height: 46, radius: 10),
                SizedBox(width: 12),
                ShimmerBox(width: 126, height: 46, radius: 10),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}

class _MediaSection extends StatefulWidget {
  const _MediaSection({
    required this.title,
    required this.media,
    this.continueWatching = false,
  });
  final String title;
  final List<AnimeMedia> media;
  final bool continueWatching;

  @override
  State<_MediaSection> createState() => _MediaSectionState();
}

class _MediaSectionState extends State<_MediaSection> {
  final SmoothScrollController _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _move(double direction) {
    final target = (_scroll.offset + 597 * direction)
        .clamp(0, _scroll.position.maxScrollExtent)
        .toDouble();
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 480),
      curve: const Cubic(0.2, 0.75, 0.25, 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 42),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontSize: 21,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              _CarouselButton(
                icon: Icons.chevron_left_rounded,
                palette: palette,
                onTap: () => _move(-1),
              ),
              const SizedBox(width: 7),
              _CarouselButton(
                icon: Icons.chevron_right_rounded,
                palette: palette,
                onTap: () => _move(1),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 264,
            child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              itemCount: widget.media.length,
              separatorBuilder: (_, _) => const SizedBox(width: 18),
              itemBuilder: (context, index) {
                final item = widget.media[index];
                final progress = widget.continueWatching
                    ? (item.listProgress ?? 0)
                    : null;
                return AnimeCard(
                  media: item,
                  width: 180,
                  progress: progress,
                  subtitle: widget.continueWatching
                      ? 'EP $progress${item.episodes == null ? '' : ' / ${item.episodes}'}'
                      : null,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CarouselButton extends StatelessWidget {
  const _CarouselButton({
    required this.icon,
    required this.palette,
    required this.onTap,
  });
  final IconData icon;
  final AnimePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface2,
    borderRadius: BorderRadius.circular(8),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 33,
        height: 33,
        child: Icon(icon, size: 19, color: palette.textSecondary),
      ),
    ),
  );
}

class _SearchShortcut extends StatelessWidget {
  const _SearchShortcut({required this.palette});
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface2.withValues(alpha: 0.92),
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: () => showQuickSearch(context),
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 190,
        height: 39,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Row(
            children: [
              Icon(Icons.search, size: 17, color: palette.textSecondary),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Search anime',
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surface3,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  child: Text(
                    'CTRL K',
                    style: TextStyle(
                      color: palette.textMuted,
                      fontSize: 8,
                      fontWeight: FontWeight.w600,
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

class _SectionLoading extends StatelessWidget {
  const _SectionLoading({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const ShimmerBox(width: 196, height: 22, radius: 7),
      const SizedBox(height: 18),
      SizedBox(
        height: 264,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 5,
          separatorBuilder: (_, _) => const SizedBox(width: 18),
          itemBuilder: (_, _) => const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: 180, height: 214, radius: 14),
              SizedBox(height: 11),
              ShimmerBox(width: 132, height: 12, radius: 6),
              SizedBox(height: 7),
              ShimmerBox(width: 78, height: 10, radius: 6),
            ],
          ),
        ),
      ),
    ],
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off_rounded, color: palette.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Could not load AniList: $message',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.textSecondary, fontSize: 12),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
