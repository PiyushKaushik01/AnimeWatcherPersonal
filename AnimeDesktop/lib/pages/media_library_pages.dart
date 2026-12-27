import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../state/app_preferences.dart';
import '../state/navigation_state.dart';
import '../state/user_library.dart';
import '../theme/app_scroll.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import '../widgets/app_motion.dart';
import '../widgets/app_select.dart';
import '../widgets/hero_fade.dart';
import '../widgets/list_entry_editor.dart';
import '../widgets/media_metadata.dart';
import '../widgets/profile_menu.dart';
import '../widgets/quick_search.dart';

/* =========================================================
   DETAILS
========================================================= */

class AnimeDetailsPage extends StatefulWidget {
  const AnimeDetailsPage({required this.id, super.key});

  final String id;

  @override
  State<AnimeDetailsPage> createState() => _AnimeDetailsPageState();
}

class _AnimeDetailsPageState extends State<AnimeDetailsPage> {
  late Future<AnimeDetails> _future;

  int get _id => int.tryParse(widget.id) ?? 0;

  @override
  void initState() {
    super.initState();
    _future = aniListService.fetchMediaDetails(_id);
  }

  @override
  void didUpdateWidget(covariant AnimeDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      setState(() {
        _future = aniListService.fetchMediaDetails(_id);
      });
    }
  }

  void _reload() => setState(() {
    _future = aniListService.fetchMediaDetails(_id);
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AnimeDetails>(
      future: _future,
      builder: (context, snapshot) {
        final Widget child;
        String stateKey;
        if (snapshot.hasData) {
          stateKey = 'details-${snapshot.data!.media.id}';
          child = _DetailsBody(
            key: ValueKey(stateKey),
            details: snapshot.data!,
          );
        } else if (snapshot.hasError) {
          stateKey = 'error';
          child = _DetailsMessage(
            key: const ValueKey('details-error'),
            title: 'Could not load this anime',
            text: snapshot.error.toString(),
            onRetry: _reload,
          );
        } else {
          stateKey = 'loading';
          child = const _DetailsSkeleton(key: ValueKey('details-loading'));
        }
        return AppFadeSwitcher(child: KeyedSubtree(key: ValueKey(stateKey), child: child));
      },
    );
  }
}

class _DetailsSkeleton extends StatelessWidget {
  const _DetailsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final heroHeight = _heroHeight(context);
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.7, -0.6),
                radius: 1,
                colors: [
                  palette.accent.withValues(alpha: 0.13),
                  palette.background,
                ],
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1720),
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(53, 0, 53, 46),
                child: SizedBox(
                  height: heroHeight,
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        ShimmerBox(
                          width: (MediaQuery.sizeOf(context).width * 0.145)
                              .clamp(150.0, 218.0),
                          height:
                              (MediaQuery.sizeOf(context).width * 0.145).clamp(
                                    150.0,
                                    218.0,
                                  ) *
                                  1.5,
                          radius: 16,
                        ),
                        const SizedBox(width: 42),
                        const Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ShimmerBox(width: 210, height: 13),
                              SizedBox(height: 18),
                              ShimmerBox(width: 460, height: 46),
                              SizedBox(height: 18),
                              ShimmerBox(width: 320, height: 13),
                            ],
                          ),
                        ),
                      ],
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
}

class _DetailsMessage extends StatelessWidget {
  const _DetailsMessage({
    required this.title,
    required this.text,
    this.onRetry,
    super.key,
  });

  final String title;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return Center(
      child: Container(
        width: 440,
        padding: const EdgeInsets.fromLTRB(32, 38, 32, 30),
        decoration: BoxDecoration(
          color: palette.glass,
          border: Border.all(color: palette.glassBorder),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sentiment_dissatisfied_outlined,
              size: 27,
              color: palette.accent,
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.text,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 9),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.textMuted,
                fontSize: 13,
                height: 1.7,
              ),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 14,
              alignment: WrapAlignment.center,
              children: [
                if (onRetry != null)
                  FilledButton(
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
                OutlinedButton(
                  onPressed: () => context.go('/browse'),
                  child: const Text('Browse anime'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailsBody extends StatefulWidget {
  const _DetailsBody({required this.details, super.key});

  final AnimeDetails details;

  @override
  State<_DetailsBody> createState() => _DetailsBodyState();
}

class _DetailsBodyState extends State<_DetailsBody> {
  late AnimeMedia _media = widget.details.media;
  bool _synopsisExpanded = false;

  /// A fresh controller per title keeps PageStorage from restoring the scroll
  /// offset of a previously opened detail page.
  final ScrollController _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _openEditor() async {
    final result = await showAniListEntryEditor(context, _media);
    if (result == null || !mounted) return;
    setState(() {
      _media = _media.copyWith(
        listStatus: result.status,
        listProgress: result.progress,
        listScore: result.score?.toDouble(),
        listUpdatedAt: DateTime.now(),
      );
    });
  }

  Future<void> _stepProgress() async {
    final current = _media.listProgress ?? 0;
    final total = _media.episodes;
    final next = current + 1;
    if (total != null && next > total) return;
    final finishes = total != null && total > 0 && next >= total;
    final status = finishes ? 'COMPLETED' : (_media.listStatus ?? 'CURRENT');
    try {
      await aniListService.saveListEntry(
        mediaId: _media.id,
        status: status,
        progress: next,
        score: (_media.listScore ?? 0) > 0 ? _media.listScore!.toInt() : null,
      );
      if (!mounted) return;
      setState(() {
        _media = _media.copyWith(
          listStatus: status,
          listProgress: next,
          listUpdatedAt: DateTime.now(),
        );
      });
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('AniList update failed: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final details = widget.details;
    return SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: double.infinity,
            height: _heroHeight(context),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _DetailsHero(
                  media: _media,
                  showLive: true,
                  onEditList: _openEditor,
                  onStep: _stepProgress,
                ),
                // The top bar floats over the artwork instead of stacking above
                // it, so the hero starts at the very top edge with no band. It
                // shares the body's centred 1720 column, keeping the back
                // button on the same left edge as the poster and synopsis.
                Positioned(
                  top: 16,
                  left: 0,
                  right: 0,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1720),
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 53),
                          child: _ViewTopBar(palette: palette),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1720),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(53, 32, 53, 76),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SynopsisSection(
                      media: _media,
                      studio: details.studio,
                      expanded: _synopsisExpanded,
                      onToggle: () => setState(
                        () => _synopsisExpanded = !_synopsisExpanded,
                      ),
                    ),
                    if (details.related.isNotEmpty) ...[
                      const SizedBox(height: 34),
                      _AnimeRow(title: 'Related anime', items: details.related),
                    ],
                    if (details.recommendations.isNotEmpty) ...[
                      const SizedBox(height: 34),
                      _AnimeRow(
                        title: 'If you liked this',
                        items: details.recommendations,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewTopBar extends StatelessWidget {
  const _ViewTopBar({required this.palette});

  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Row(
      children: [
        _BackButton(palette: palette),
        const Spacer(),
        _SearchShortcut(palette: palette),
      ],
    ),
  );
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.palette});

  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface2,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: () {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(context.read<NavigationState>().lastSection);
        }
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 39,
        padding: const EdgeInsets.only(left: 9, right: 14),
        decoration: BoxDecoration(
          border: Border.all(color: palette.borderStrong),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chevron_left_rounded,
              size: 18,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              'Back',
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SearchShortcut extends StatelessWidget {
  const _SearchShortcut({required this.palette});

  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface2,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: () => showQuickSearch(context),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 39,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: palette.borderStrong),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search, size: 16, color: palette.textMuted),
            const SizedBox(width: 8),
            Text(
              'Search anime',
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              decoration: BoxDecoration(
                color: palette.surface3,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                'CTRL K',
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 8,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

double _heroHeight(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * 0.58).clamp(460.0, 610.0).toDouble();

class _DetailsHero extends StatelessWidget {
  const _DetailsHero({
    required this.media,
    required this.showLive,
    required this.onEditList,
    required this.onStep,
  });

  final AnimeMedia media;
  final bool showLive;
  final VoidCallback onEditList;
  final VoidCallback onStep;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;
    final posterWidth = (width * 0.145).clamp(150.0, 218.0).toDouble();
    final gap = (width * 0.032).clamp(24.0, 48.0).toDouble();

    return SizedBox(
      height: _heroHeight(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The banner and both scrims fade out together, so the hero hands
          // over to the page without the dark band a solid stop leaves
          // behind. ClipRect keeps the artwork inside the hero's bounds.
          Positioned.fill(
            child: ClipRect(
              child: HeroFade(
                fadeStart: 0.85,
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  fit: StackFit.expand,
                  children: [
                    // Only a real wide banner fills the hero. Titles without
                    // one get a quiet accent glow instead of a portrait
                    // stretched and blurred into a wide band.
                    if (media.bannerImage.isNotEmpty)
                      Image.network(
                        media.bannerImage,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -0.45),
                        filterQuality: FilterQuality.high,
                        errorBuilder: (_, _, _) => _heroFallback(palette),
                      )
                    else
                      _heroFallback(palette),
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
                              palette.background.withValues(alpha: 0.38),
                              palette.background.withValues(alpha: 0.82),
                              palette.background.withValues(alpha: 0.98),
                              palette.background,
                              palette.background,
                            ],
                            stops: const [
                              0,
                              0.1,
                              0.26,
                              0.5,
                              0.66,
                              0.8,
                              0.91,
                              0.99,
                              1,
                            ],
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
                                    Color(0xA6000000),
                                    Color(0x66000000),
                                    Color(0x2E000000),
                                    Color(0x0F000000),
                                    Colors.transparent,
                                  ]
                                : const [
                                    Color(0x99EAF0FA),
                                    Color(0x5CEAF0FA),
                                    Color(0x29EAF0FA),
                                    Color(0x0DEAF0FA),
                                    Colors.transparent,
                                  ],
                            stops: const [0, 0.24, 0.46, 0.66, 0.86],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1720),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(53, 0, 53, 46),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _Poster(
                          media: media,
                          width: posterWidth,
                          palette: palette,
                        ),
                        SizedBox(width: gap),
                        Expanded(
                          child: _HeroInfo(
                            media: media,
                            showLive: showLive,
                            onEditList: onEditList,
                            onStep: onStep,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroFallback(AnimePalette palette) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(0.66, -0.5),
        radius: 1.15,
        colors: [palette.accent.withValues(alpha: 0.24), palette.background],
      ),
    ),
  );
}

class _Poster extends StatelessWidget {
  const _Poster({
    required this.media,
    required this.width,
    required this.palette,
  });

  final AnimeMedia media;
  final double width;
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: AspectRatio(
      aspectRatio: 2 / 3,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface2,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Color(0x8C000000),
              blurRadius: 80,
              offset: Offset(0, 34),
            ),
            BoxShadow(color: Color(0x1AFFFFFF), spreadRadius: 1),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: media.coverImage.isEmpty
            ? Icon(Icons.movie_outlined, size: 42, color: palette.textMuted)
            : Image.network(
                media.coverImage,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => Icon(
                  Icons.movie_outlined,
                  size: 42,
                  color: palette.textMuted,
                ),
              ),
      ),
    ),
  );
}

class _HeroInfo extends StatelessWidget {
  const _HeroInfo({
    required this.media,
    required this.showLive,
    required this.onEditList,
    required this.onStep,
  });

  final AnimeMedia media;
  final bool showLive;
  final VoidCallback onEditList;
  final VoidCallback onStep;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final alt = _altTitles(media);
    final total = media.episodes ?? 0;
    final progress = media.listProgress ?? 0;
    final notReleased = media.status == 'NOT YET RELEASED';
    final finished =
        media.listStatus == 'COMPLETED' || (total > 0 && progress >= total);
    final episode = finished
        ? 1
        : (progress > 0
              ? (total > 0 ? (progress + 1).clamp(1, total) : progress + 1)
              : 1);
    final watchLabel = notReleased
        ? 'Not released yet'
        : finished
        ? 'Watch again'
        : progress > 0
        ? 'Continue · EP $episode'
        : 'Watch now';

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 700),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (media.nativeTitle.isNotEmpty) ...[
            _ScriptText(
              text: media.nativeTitle,
              maxLines: 1,
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 11.5,
                letterSpacing: 1.4,
                fontWeight: FontWeight.w600,
                shadows: isDark
                    ? const [Shadow(blurRadius: 12, color: Colors.black)]
                    : null,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            media.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isDark ? const Color(0xFFFAFAFA) : palette.text,
              fontSize: 46,
              height: 1.08,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.9,
              shadows: isDark
                  ? const [Shadow(blurRadius: 30, color: Color(0x73000000))]
                  : null,
            ),
          ),
          if (alt.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final name in alt)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: _ScriptText(
                  text: name,
                  maxLines: 1,
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 16),
          MediaMetadataLine(media: media, showLive: showLive),
          if (media.genres.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final genre in media.genres.take(6))
                  _GenreChip(label: genre, palette: palette),
              ],
            ),
          ],
          const SizedBox(height: 22),
          Row(
            children: [
              FilledButton.icon(
                onPressed: notReleased
                    ? null
                    : () => context.go('/player/${media.id}?ep=$episode'),
                icon: const Icon(Icons.play_arrow_rounded, size: 19),
                label: Text(watchLabel),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 52),
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 21),
              OutlinedButton.icon(
                onPressed: onEditList,
                icon: Icon(
                  media.isOnList ? Icons.edit_outlined : Icons.add_rounded,
                  size: 18,
                ),
                label: Text(media.isOnList ? 'Edit list entry' : 'Add to list'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.text,
                  side: BorderSide(color: palette.borderStrong),
                  backgroundColor: palette.glass.withValues(alpha: 0.5),
                  minimumSize: const Size(0, 43),
                  padding: const EdgeInsets.symmetric(horizontal: 17),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
              ),
            ],
          ),
          if (media.isOnList) ...[
            const SizedBox(height: 22),
            _ListStrip(media: media, onStep: onStep),
          ],
        ],
      ),
    );
  }

  static List<String> _altTitles(AnimeMedia media) {
    final seen = <String>{media.title, media.nativeTitle};
    final result = <String>[];
    for (final name in [media.romajiTitle, ...media.synonyms]) {
      final clean = name.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      result.add(clean);
      if (result.length == 3) break;
    }
    return result;
  }
}

/// A title line in whichever direction its own script reads, so a Japanese,
/// Arabic or Cyrillic alternate title never gets reordered against the Latin
/// name beside it.
class _ScriptText extends StatelessWidget {
  const _ScriptText({
    required this.text,
    required this.style,
    this.maxLines = 1,
  });

  final String text;
  final TextStyle style;
  final int maxLines;

  static TextDirection _directionFor(String value) {
    for (final rune in value.runes) {
      if ((rune >= 0x0590 && rune <= 0x08FF) ||
          (rune >= 0xFB1D && rune <= 0xFDFF) ||
          (rune >= 0xFE70 && rune <= 0xFEFF)) {
        return TextDirection.rtl;
      }
      final latin =
          (rune >= 0x0041 && rune <= 0x005A) ||
          (rune >= 0x0061 && rune <= 0x007A) ||
          (rune >= 0x0400 && rune <= 0x04FF) ||
          (rune >= 0x3040 && rune <= 0x30FF) ||
          (rune >= 0x4E00 && rune <= 0x9FFF) ||
          (rune >= 0xAC00 && rune <= 0xD7AF);
      if (latin) return TextDirection.ltr;
    }
    return TextDirection.ltr;
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: _directionFor(text),
    child: Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: _directionFor(text) == TextDirection.rtl
          ? TextAlign.right
          : TextAlign.left,
      style: style,
    ),
  );
}

class _GenreChip extends StatefulWidget {
  const _GenreChip({required this.label, required this.palette});

  final String label;
  final AnimePalette palette;

  @override
  State<_GenreChip> createState() => _GenreChipState();
}

class _GenreChipState extends State<_GenreChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      transform: Matrix4.translationValues(0, _hovered ? -2 : 0, 0),
      decoration: BoxDecoration(
        color: _hovered
            ? widget.palette.accentSoft
            : widget.palette.text.withValues(alpha: 0.09),
        border: Border.all(
          color: _hovered
              ? widget.palette.accent.withValues(alpha: 0.45)
              : widget.palette.text.withValues(alpha: 0.13),
        ),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          widget.label,
          style: TextStyle(
            color: _hovered
                ? widget.palette.accent
                : widget.palette.textSecondary,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}

class _ListStrip extends StatelessWidget {
  const _ListStrip({required this.media, required this.onStep});

  final AnimeMedia media;
  final VoidCallback onStep;

  static const _statusColors = <String, Color>{
    'PLANNING': Color(0xFFB79CFF),
    'COMPLETED': Color(0xFF7BD6AE),
    'PAUSED': Color(0xFFF2C46D),
    'REPEATING': Color(0xFF6FD3E0),
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final total = media.episodes ?? 0;
    final progress = media.listProgress ?? 0;
    final percent = total > 0 ? (progress / total).clamp(0.0, 1.0) : 0.0;
    final status = media.listStatus ?? '';
    final canStep =
        (status == 'CURRENT' || status == 'REPEATING') &&
        (total == 0 || progress < total);
    final score = media.listScore ?? 0;
    final dot = status == 'DROPPED'
        ? palette.danger
        : _statusColors[status] ?? palette.accent;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 18,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: dot, blurRadius: 12)],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                media.listStatusLabel,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'EP $progress${total > 0 ? ' / $total' : ''}',
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (total > 0) ...[
                const SizedBox(width: 10),
                Container(
                  width: 96,
                  height: 3,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: percent,
                    child: Container(
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (score > 0)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, size: 12, color: palette.star),
                const SizedBox(width: 5),
                Text(
                  '${score.toInt()}',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          if (canStep)
            TextButton(
              onPressed: onStep,
              style: TextButton.styleFrom(
                foregroundColor: palette.accent,
                backgroundColor: palette.accentSoft,
                minimumSize: const Size(36, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
                textStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              child: const Text('+1 EP'),
            ),
        ],
      ),
    );
  }
}

class _SynopsisSection extends StatelessWidget {
  const _SynopsisSection({
    required this.media,
    required this.studio,
    required this.expanded,
    required this.onToggle,
  });

  final AnimeMedia media;
  final String? studio;
  final bool expanded;
  final VoidCallback onToggle;

  static const _statusLabels = <String, String>{
    'FINISHED': 'Finished',
    'RELEASING': 'Airing',
    'NOT YET RELEASED': 'Not yet released',
    'CANCELLED': 'Cancelled',
    'HIATUS': 'Hiatus',
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final text = media.description.isEmpty
        ? 'No synopsis is available for this anime yet.'
        : media.description;
    final canExpand = text.length > 420;

    final facts = <MapEntry<String, String>>[
      if (studio != null && studio!.isNotEmpty) MapEntry('Studio', studio!),
      if (media.status.isNotEmpty)
        MapEntry(
          'Status',
          _statusLabels[media.status] ?? _prettyEnum(media.status),
        ),
      if (media.duration != null && media.duration! > 0)
        MapEntry('Duration', '${media.duration} min per episode'),
      if (media.source.isNotEmpty)
        MapEntry('Source', _prettyEnum(media.source)),
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Synopsis',
            style: TextStyle(
              color: palette.text,
              fontSize: 21,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 14),
          AnimatedSize(
            duration: const Duration(milliseconds: 420),
            curve: const Cubic(0.2, 0.75, 0.25, 1),
            alignment: Alignment.topCenter,
            child: Text(
              text,
              maxLines: canExpand && !expanded ? 4 : null,
              overflow: canExpand && !expanded
                  ? TextOverflow.ellipsis
                  : TextOverflow.clip,
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 14.5,
                height: 1.75,
              ),
            ),
          ),
          if (canExpand) ...[
            const SizedBox(height: 12),
            TextButton(
              onPressed: onToggle,
              style: TextButton.styleFrom(
                foregroundColor: palette.accent,
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 24),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(expanded ? 'Show less' : 'Read more'),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 360),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (facts.isNotEmpty) ...[
            const SizedBox(height: 36),
            Container(
              padding: const EdgeInsets.only(top: 28),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.border)),
              ),
              child: Wrap(
                spacing: 46,
                runSpacing: 26,
                children: [
                  for (final fact in facts)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fact.key.toUpperCase(),
                          style: TextStyle(
                            color: palette.textMuted,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.7,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          fact.value,
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _prettyEnum(String value) {
    if (value.isEmpty) return '';
    final lower = value.toLowerCase();
    return lower[0].toUpperCase() + lower.substring(1);
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: context.animePalette.text,
            fontSize: 21,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.4,
          ),
        ),
      ),
      ?trailing,
    ],
  );
}

class _AnimeRow extends StatefulWidget {
  const _AnimeRow({required this.title, required this.items});

  final String title;
  final List<AnimeMedia> items;

  @override
  State<_AnimeRow> createState() => _AnimeRowState();
}

class _AnimeRowState extends State<_AnimeRow> {
  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _move(double direction) {
    if (!_scroll.hasClients) return;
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeading(
          title: widget.title,
          trailing: Row(
            children: [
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
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 264,
          child: ListView.separated(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            itemCount: widget.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 18),
            itemBuilder: (context, index) =>
                AnimeCard(media: widget.items[index], width: 180),
          ),
        ),
      ],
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

/* =========================================================
   MY LIST
========================================================= */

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
    emptyText: 'Anime you pause will show up here.',
  ),
  _ListTab(
    status: 'DROPPED',
    label: 'Dropped',
    emptyTitle: 'Nothing dropped',
    emptyText: 'Anime you stop watching will land here.',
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

class MyListPage extends StatefulWidget {
  const MyListPage({super.key});

  @override
  State<MyListPage> createState() => _MyListPageState();
}

class _MyListPageState extends State<MyListPage> {
  final _search = TextEditingController();
  final _scroll = SmoothScrollController();
  Timer? _debounce;

  int _tabIndex = 0;
  String _query = '';
  String _genre = '';
  String _sort = 'updated';

  UserLibrary get _library => context.read<UserLibrary>();

  /// AniList entries plus anything imported locally, so an imported MAL or
  /// AniList list is usable before (or without) linking an account.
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
      if (mounted) _library.ensureLoaded();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() => _library.reload();

  List<AnimeMedia> get _tabEntries {
    final status = _listTabs[_tabIndex].status;
    return _entries.where((item) => item.listStatus == status).toList();
  }

  List<String> get _genres {
    final set = <String>{};
    for (final item in _entries) {
      set.addAll(item.genres);
    }
    final list = set.toList()..sort();
    return list;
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('AniList update failed: $error')));
    }
  }

  Future<void> _openAdd() async {
    final media = await showDialog<AnimeMedia>(
      context: context,
      builder: (_) => _AddAnimeDialog(entries: _entries),
    );
    if (media == null || !mounted) return;
    final result = await showAniListEntryEditor(
      context,
      media,
      defaultStatus: _listTabs[_tabIndex].status,
    );
    if (result != null && mounted) await _reload();
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _genre = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final preferences = context.watch<AppPreferences>();
    final library = context.watch<UserLibrary>();
    final token = preferences.anilistToken;

    final loading = library.loading && !library.loaded;
    final error = library.error;
    final visible = _visible;
    final tabTotal = _tabEntries.length;
    final filtered = _query.isNotEmpty || _genre.isNotEmpty;

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(53, 48, 53, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        'My List',
                        style: TextStyle(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFFFAFAFA)
                              : palette.text,
                          fontSize: 52,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -2.1,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _entries.isEmpty
                          ? null
                          : () => showExportListFlow(context),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Export'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 43),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: token == null ? null : _openAdd,
                      icon: const Icon(Icons.add_rounded, size: 19),
                      label: const Text('Add anime'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 43),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _ReloadButton(
                      palette: palette,
                      loading: library.loading,
                      onTap: token == null ? null : _reload,
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                if (_entries.isNotEmpty) _buildTabs(palette),
                const SizedBox(height: 14),
                if (_entries.isNotEmpty) _buildToolbar(palette),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Text(
                      _entries.isEmpty || loading
                          ? ''
                          : filtered
                          ? '${visible.length} of $tabTotal'
                          : '${visible.length} anime',
                      style: TextStyle(
                        color: palette.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (filtered)
                      Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: TextButton(
                          onPressed: _clearFilters,
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 20),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: palette.textSecondary,
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: const Text('Clear filters'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
            ),
          ),
        ),
        ..._buildBody(
          context,
          palette,
          token,
          visible,
          tabTotal,
          filtered,
          loading,
          error,
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 60)),
      ],
    );
  }

  Widget _buildTabs(AnimePalette palette) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(15),
        boxShadow: const [
          BoxShadow(
            color: Color(0x47000000),
            blurRadius: 40,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < _listTabs.length; i++)
            _StatusTab(
              label: _listTabs[i].label,
              count: _entries
                  .where((item) => item.listStatus == _listTabs[i].status)
                  .length,
              selected: _tabIndex == i,
              palette: palette,
              onTap: () => setState(() => _tabIndex = i),
            ),
        ],
      ),
    ),
  );

  Widget _buildToolbar(AnimePalette palette) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 360,
            height: 42,
            child: TextField(
              controller: _search,
              style: TextStyle(color: palette.text, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search your list',
                hintStyle: TextStyle(color: palette.textMuted),
                prefixIcon: Icon(
                  Icons.search,
                  color: palette.textMuted,
                  size: 17,
                ),
                suffixIcon: _search.text.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(11),
                        child: Text(
                          'CTRL K',
                          style: TextStyle(
                            color: palette.textMuted,
                            fontSize: 9,
                          ),
                        ),
                      )
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: _search.clear,
                        icon: Icon(
                          Icons.close,
                          color: palette.textMuted,
                          size: 15,
                        ),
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
          ),
          _LibrarySelect(
            value: _genre,
            placeholder: 'All genres',
            entries: {for (final genre in _genres) genre: genre},
            palette: palette,
            onChanged: (value) => setState(() => _genre = value ?? ''),
          ),
          _LibrarySelect(
            value: _sort,
            placeholder: 'Recently updated',
            entries: _listSorts,
            palette: palette,
            onChanged: (value) => setState(() => _sort = value ?? 'updated'),
          ),
        ],
      ),
    ),
  );

  List<Widget> _buildBody(
    BuildContext context,
    AnimePalette palette,
    String? token,
    List<AnimeMedia> visible,
    int tabTotal,
    bool filtered,
    bool loading,
    String? error,
  ) {
    if (token == null && _entries.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 53),
          sliver: SliverToBoxAdapter(
            child: _ListNotice(
              title: 'Your list lives here',
              text:
                  'Sign in with AniList from the profile button, or import a '
                  'MAL XML / AniList CSV / JSON list to fill this page.',
              action: 'Import a list',
              onAction: () => showImportListFlow(context),
              palette: palette,
            ),
          ),
        ),
      ];
    }
    if (loading) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 53),
          sliver: SliverGrid.builder(
            itemCount: 12,
            gridDelegate: _portraitGrid,
            itemBuilder: (context, index) => _SkeletonPoster(palette: palette),
          ),
        ),
      ];
    }
    if (error != null && _entries.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 53),
          sliver: SliverToBoxAdapter(
            child: _ListNotice(
              title: "Couldn't load your AniList list",
              text: '$error Check that your list is public and try again.',
              action: 'Retry',
              onAction: _reload,
              palette: palette,
            ),
          ),
        ),
      ];
    }
    Widget cardFor(AnimeMedia item) {
      final total = item.episodes ?? 0;
      final progress = item.listProgress ?? 0;
      final status = item.listStatus;
      final showBar =
          total > 0 &&
          progress > 0 &&
          status != 'COMPLETED' &&
          status != 'PLANNING';
      final canStep =
          (status == 'CURRENT' || status == 'REPEATING') &&
          (total == 0 || progress < total);
      return AnimeCard(
        media: item,
        style: AnimeCardStyle.portrait,
        subtitle: _subtitle(item),
        progress: showBar ? progress : null,
        scoreOverride: (item.listScore ?? 0) > 0 ? item.listScore : null,
        showAverageScore: false,
        showStep: canStep,
        onStepProgress: () => _step(item),
        onEntrySaved: _reload,
      );
    }

    if (visible.isEmpty) {
      final tab = _listTabs[_tabIndex];
      if (tabTotal == 0) {
        return [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 53),
            sliver: SliverToBoxAdapter(
              child: _ListNotice(
                title: tab.emptyTitle,
                text: tab.emptyText,
                action: 'Add anime',
                onAction: _openAdd,
                palette: palette,
              ),
            ),
          ),
        ];
      }
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 53),
          sliver: SliverToBoxAdapter(
            child: _ListNotice(
              title: 'No matches',
              text: 'Nothing in ${tab.label} fits your search or genre.',
              action: 'Clear filters',
              onAction: _clearFilters,
              palette: palette,
            ),
          ),
        ),
      ];
    }

    if (visible.length <= 3) {
      final tab = _listTabs[_tabIndex];
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 53),
          sliver: SliverToBoxAdapter(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final cards = [
                  for (final item in visible)
                    SizedBox(width: 196, child: cardFor(item)),
                ];
                if (constraints.maxWidth < 780) {
                  return Wrap(spacing: 18, runSpacing: 18, children: cards);
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final card in cards) ...[
                      card,
                      const SizedBox(width: 18),
                    ],
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ListSummaryPanel(
                        palette: palette,
                        tab: tab,
                        visibleCount: visible.length,
                        entries: _entries,
                        onAdd: _openAdd,
                        onBrowse: () => context.go('/browse'),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 53),
        sliver: SliverGrid.builder(
          itemCount: visible.length,
          gridDelegate: _portraitGrid,
          itemBuilder: (context, index) => cardFor(visible[index]),
        ),
      ),
    ];
  }
}

const _portraitGrid = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 210,
  childAspectRatio: 2 / 3,
  crossAxisSpacing: 20,
  mainAxisSpacing: 28,
);

class _ReloadButton extends StatelessWidget {
  const _ReloadButton({
    required this.palette,
    required this.loading,
    required this.onTap,
  });

  final AnimePalette palette;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Reload from AniList',
    child: Material(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: BorderRadius.circular(9),
        child: SizedBox(
          width: 43,
          height: 43,
          child: Center(
            child: loading
                ? SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.accent,
                    ),
                  )
                : Icon(
                    Icons.refresh_rounded,
                    size: 19,
                    color: palette.textSecondary,
                  ),
          ),
        ),
      ),
    ),
  );
}

class _StatusTab extends StatelessWidget {
  const _StatusTab({
    required this.label,
    required this.count,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final AnimePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? palette.text.withValues(alpha: 0.09) : Colors.transparent,
    borderRadius: BorderRadius.circular(11),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: SizedBox(
        height: 38,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected ? palette.text : palette.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(minWidth: 20),
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? palette.accentSoft
                      : palette.text.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: selected ? palette.accent : palette.textMuted,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class _LibrarySelect extends StatelessWidget {
  const _LibrarySelect({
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
    constraints: const BoxConstraints(minWidth: 140),
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: value.isEmpty ? palette.surface2 : palette.accentSoft,
      border: Border.all(
        color: value.isEmpty
            ? palette.borderStrong
            : palette.accent.withValues(alpha: 0.55),
      ),
      borderRadius: BorderRadius.circular(10),
    ),
    child: AppSelect<String>(
      value: value.isEmpty ? null : value,
      menuWidth: 220,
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
              constraints: const BoxConstraints(maxWidth: 190),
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

class _ListNotice extends StatelessWidget {
  const _ListNotice({
    required this.title,
    required this.text,
    required this.action,
    required this.onAction,
    required this.palette,
    this.icon = Icons.sentiment_dissatisfied_outlined,
    this.minHeight = 320,
  });

  final String title;
  final String text;
  final String action;
  final VoidCallback onAction;
  final AnimePalette palette;
  final IconData icon;
  final double minHeight;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.center,
    child: Container(
      constraints: BoxConstraints(minHeight: minHeight, maxWidth: 760),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: palette.glass,
        border: Border.all(color: palette.glassBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: palette.accentSoft,
              shape: BoxShape.circle,
              border: Border.all(color: palette.accent.withValues(alpha: 0.28)),
            ),
            child: Icon(icon, size: 24, color: palette.accent),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.text,
              fontSize: 21,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 13.5,
                height: 1.6,
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );
}

class _ListSummaryPanel extends StatelessWidget {
  const _ListSummaryPanel({
    required this.palette,
    required this.tab,
    required this.visibleCount,
    required this.entries,
    required this.onAdd,
    required this.onBrowse,
  });

  final AnimePalette palette;
  final _ListTab tab;
  final int visibleCount;
  final List<AnimeMedia> entries;
  final VoidCallback onAdd;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 294),
    padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
    decoration: BoxDecoration(
      color: palette.glass,
      border: Border.all(color: palette.glassBorder),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'IN ${tab.label.toUpperCase()}',
          style: TextStyle(
            color: palette.textMuted,
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.7,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '$visibleCount',
              style: TextStyle(
                color: palette.text,
                fontSize: 42,
                height: 1,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.6,
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                visibleCount == 1
                    ? 'title in this view'
                    : 'titles in this view',
                style: TextStyle(color: palette.textSecondary, fontSize: 12.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Divider(color: palette.border, height: 1),
        const SizedBox(height: 14),
        for (final status in _listTabs)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    status.label,
                    style: TextStyle(
                      color: status.status == tab.status
                          ? palette.text
                          : palette.textSecondary,
                      fontSize: 12.5,
                      fontWeight: status.status == tab.status
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  '${entries.where((item) => item.listStatus == status.status).length}',
                  style: TextStyle(
                    color: palette.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(onPressed: onAdd, child: const Text('Add anime')),
            OutlinedButton(
              onPressed: onBrowse,
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.textSecondary,
                side: BorderSide(color: palette.borderStrong),
                minimumSize: const Size(0, 40),
              ),
              child: const Text('Browse anime'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _SkeletonPoster extends StatelessWidget {
  const _SkeletonPoster({required this.palette});

  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => const AspectRatio(
    aspectRatio: 2 / 3,
    child: ShimmerBox(radius: 14),
  );
}

class _AddAnimeDialog extends StatefulWidget {
  const _AddAnimeDialog({required this.entries});

  final List<AnimeMedia> entries;

  @override
  State<_AddAnimeDialog> createState() => _AddAnimeDialogState();
}

class _AddAnimeDialogState extends State<_AddAnimeDialog> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<AnimeMedia> _results = const [];
  bool _searching = false;
  String? _hint;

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
        _hint = 'Search AniList to add something to your list.';
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 380), () => _run(query));
  }

  Future<void> _run(String query) async {
    setState(() {
      _searching = true;
      _hint = null;
    });
    try {
      final results = await aniListService.searchMedia(query);
      if (!mounted || _search.text.trim() != query) return;
      setState(() {
        _results = results;
        _searching = false;
        _hint = results.isEmpty ? 'No results for “$query”.' : null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _hint = 'Search failed: $error';
      });
    }
  }

  String? _statusLabelFor(int id) {
    for (final item in widget.entries) {
      if (item.id == id) return item.listStatusLabel;
    }
    return null;
  }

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
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 24, 26, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ADD TO LIST',
                          style: TextStyle(
                            color: palette.accent,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.6,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Find an anime',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: palette.textMuted, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 44,
                child: TextField(
                  controller: _search,
                  autofocus: true,
                  onChanged: _onChanged,
                  style: TextStyle(color: palette.text, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Search AniList',
                    hintStyle: TextStyle(color: palette.textMuted),
                    prefixIcon: Icon(
                      Icons.search,
                      color: palette.textMuted,
                      size: 18,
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
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 340,
                child: _searching
                    ? Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        ),
                      )
                    : _hint != null
                    ? Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          _hint!,
                          style: TextStyle(
                            color: palette.textMuted,
                            fontSize: 12.5,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _results.length,
                        separatorBuilder: (_, _) =>
                            Divider(color: palette.border, height: 1),
                        itemBuilder: (context, index) {
                          final media = _results[index];
                          final tag = _statusLabelFor(media.id);
                          final meta = [
                            if (media.format.isNotEmpty) media.format,
                            if (media.year != null) '${media.year}',
                            if (media.episodes != null) '${media.episodes} eps',
                          ].join(' · ');
                          return InkWell(
                            onTap: () => Navigator.pop(context, media),
                            borderRadius: BorderRadius.circular(10),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SizedBox(
                                      width: 42,
                                      height: 58,
                                      child: media.coverImage.isEmpty
                                          ? ColoredBox(color: palette.surface2)
                                          : Image.network(
                                              media.coverImage,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) =>
                                                  ColoredBox(
                                                    color: palette.surface2,
                                                  ),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 13),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          media.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.text,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          meta.isEmpty ? 'Anime' : meta,
                                          style: TextStyle(
                                            color: palette.textMuted,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (tag != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.accentSoft,
                                        borderRadius: BorderRadius.circular(50),
                                      ),
                                      child: Text(
                                        tag,
                                        style: TextStyle(
                                          color: palette.accent,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    )
                                  else
                                    Icon(
                                      Icons.add_rounded,
                                      size: 19,
                                      color: palette.textSecondary,
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* =========================================================
   HISTORY
========================================================= */

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final SmoothScrollController _scroll = SmoothScrollController();
  Timer? _armTimer;
  bool _armed = false;

  @override
  void dispose() {
    _armTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _clearHistory(AppPreferences prefs) {
    if (!_armed) {
      setState(() => _armed = true);
      _armTimer?.cancel();
      _armTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _armed = false);
      });
      return;
    }
    _armTimer?.cancel();
    setState(() => _armed = false);
    prefs.clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final prefs = context.watch<AppPreferences>();
    final items = prefs.history;

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(53, 48, 53, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'History',
                        style: TextStyle(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFFFAFAFA)
                              : palette.text,
                          fontSize: 52,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -2.1,
                        ),
                      ),
                    ),
                    if (items.isNotEmpty)
                      OutlinedButton(
                        onPressed: () => _clearHistory(prefs),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _armed
                              ? const Color(0xFFE8899A)
                              : palette.textSecondary,
                          side: BorderSide(
                            color: _armed
                                ? const Color(0x80E8899A)
                                : palette.borderStrong,
                          ),
                          backgroundColor: palette.surface2,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Text(
                          _armed ? 'Click again to clear' : 'Clear history',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  items.isEmpty
                      ? ''
                      : '${items.length} '
                            '${items.length == 1 ? 'title' : 'titles'} '
                            'watched here',
                  style: TextStyle(color: palette.textMuted, fontSize: 13),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
        if (items.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(53, 28, 53, 0),
            sliver: SliverToBoxAdapter(
              child: _ListNotice(
                title: 'Nothing watched yet',
                text:
                    'Anime you watch in this app shows up here, so you can '
                    'jump back in.',
                action: 'Discover anime',
                onAction: () => context.go('/browse'),
                palette: palette,
                icon: Icons.history,
                minHeight: 380,
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 53),
            sliver: SliverGrid.builder(
              itemCount: items.length,
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 190,
                childAspectRatio: 2 / 3,
                crossAxisSpacing: 18,
                mainAxisSpacing: 18,
              ),
              itemBuilder: (context, index) => _HistoryCard(
                media: items[index],
                onRemove: () => prefs.removeHistory(items[index].id),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 72)),
      ],
    );
  }
}

class _HistoryCard extends StatefulWidget {
  const _HistoryCard({required this.media, required this.onRemove});

  final AnimeMedia media;
  final VoidCallback onRemove;

  @override
  State<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<_HistoryCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final media = widget.media;
    final meta = [
      if (media.year != null) '${media.year}',
      if (media.format.isNotEmpty) media.format,
    ].join(' · ');

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => context.go('/view/${media.id}'),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 380),
          curve: const Cubic(0.2, 0.75, 0.25, 1),
          transform: Matrix4.translationValues(0, _hovered ? -6 : 0, 0),
          decoration: BoxDecoration(
            color: palette.surface2,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: _hovered ? 0.5 : 0.35),
                blurRadius: _hovered ? 64 : 44,
                offset: const Offset(0, 24),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (media.coverImage.isNotEmpty)
                AnimatedScale(
                  scale: _hovered ? 1.05 : 1,
                  duration: const Duration(milliseconds: 700),
                  curve: const Cubic(0.2, 0.75, 0.25, 1),
                  child: Image.network(
                    media.coverImage,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        ColoredBox(color: palette.surface3),
                  ),
                )
              else
                ColoredBox(color: palette.surface3),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.82),
                      Colors.transparent,
                    ],
                    stops: const [0, 0.58],
                  ),
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        shadows: [Shadow(blurRadius: 12, color: Colors.black)],
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        meta,
                        style: const TextStyle(
                          color: Color(0xB8FFFFFF),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: AnimatedOpacity(
                  opacity: _hovered ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: IgnorePointer(
                    ignoring: !_hovered,
                    child: Material(
                      color: const Color(0x8C0A0A0C),
                      shape: const CircleBorder(
                        side: BorderSide(color: Color(0x24FFFFFF)),
                      ),
                      child: InkWell(
                        onTap: widget.onRemove,
                        customBorder: const CircleBorder(),
                        child: const SizedBox(
                          width: 30,
                          height: 30,
                          child: Icon(
                            Icons.close,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
