import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/anime_media.dart';
import '../../services/anilist_service.dart';
import '../../state/app_preferences.dart';
import '../../state/user_library.dart';
import '../../theme/app_theme.dart';
import '../../widgets/list_entry_editor.dart';
import '../mobile_ui.dart';
import '../widgets/mobile_common.dart';
import '../widgets/mobile_inline_search.dart';

/// Touch-first anime details: full-bleed hero, primary actions, synopsis,
/// facts and horizontal rails. Phones get one scrolling column; 840dp+ layouts
/// split into a hero pane and a content pane.
class MobileDetailsPage extends StatefulWidget {
  const MobileDetailsPage({required this.id, super.key});

  final String id;

  @override
  State<MobileDetailsPage> createState() => _MobileDetailsPageState();
}

class _MobileDetailsPageState extends State<MobileDetailsPage> {
  late Future<AnimeDetails> _future;

  int get _id => int.tryParse(widget.id) ?? 0;

  @override
  void initState() {
    super.initState();
    _future = aniListService.fetchMediaDetails(_id);
  }

  @override
  void didUpdateWidget(covariant MobileDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _reload();
  }

  void _reload() {
    setState(() => _future = aniListService.fetchMediaDetails(_id));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Scaffold(
      backgroundColor: p.background,
      body: FutureBuilder<AnimeDetails>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return _MobileDetailsBody(
              key: ValueKey(snapshot.data!.media.id),
              details: snapshot.data!,
            );
          }
          if (snapshot.hasError) {
            return SafeArea(
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [MobileGlassBackButton()],
                    ),
                  ),
                  Expanded(
                    child: MobileEmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: 'Could not load this anime',
                      text: snapshot.error.toString(),
                      actionLabel: 'Try again',
                      onAction: _reload,
                    ),
                  ),
                ],
              ),
            );
          }
          return const _MobileDetailsSkeleton();
        },
      ),
    );
  }
}

class _MobileDetailsSkeleton extends StatelessWidget {
  const _MobileDetailsSkeleton();

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final top = MediaQuery.paddingOf(context).top;
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 260,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [p.surface2, p.background],
              ),
            ),
            padding: EdgeInsets.fromLTRB(12, top + 8, 12, 0),
            child: const Row(children: [MobileGlassBackButton()]),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: 116,
                      height: 174,
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _bar(p, 70, 10),
                          const SizedBox(height: 12),
                          _bar(p, double.infinity, 22),
                          const SizedBox(height: 8),
                          _bar(p, 150, 22),
                          const SizedBox(height: 14),
                          _bar(p, 120, 10),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(child: _bar(p, double.infinity, 50, radius: 13)),
                    const SizedBox(width: 10),
                    Expanded(child: _bar(p, double.infinity, 50, radius: 13)),
                  ],
                ),
                const SizedBox(height: 28),
                _bar(p, 110, 18),
                const SizedBox(height: 14),
                _bar(p, double.infinity, 12),
                const SizedBox(height: 8),
                _bar(p, double.infinity, 12),
                const SizedBox(height: 8),
                _bar(p, 240, 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar(AnimePalette p, double width, double height, {double radius = 6}) =>
      Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(radius),
        ),
      );
}

class _MobileDetailsBody extends StatefulWidget {
  const _MobileDetailsBody({required this.details, super.key});

  final AnimeDetails details;

  @override
  State<_MobileDetailsBody> createState() => _MobileDetailsBodyState();
}

class _MobileDetailsBodyState extends State<_MobileDetailsBody> {
  late AnimeMedia _media = widget.details.media;
  bool _expanded = false;
  final MobileInlineSearchController _search = MobileInlineSearchController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openSearchResult(AnimeMedia media) {
    if (media.id == _media.id) {
      _search.close();
      return;
    }
    // Leave the query and results in place so backing out returns to search.
    context.push('/view/${media.id}');
  }

  @override
  void initState() {
    super.initState();
    // Local-only lists (imported files and offline profiles) live in
    // AppPreferences; fold the matching entry into the fetched media so the
    // hero shows progress and the +1 EP action appears.
    if (_media.listStatus == null) {
      final prefs = context.read<AppPreferences>();
      final library = context.read<UserLibrary>();
      AnimeMedia? local = library.entryFor(_media.id);
      if (local == null) {
        for (final item in prefs.myList) {
          if (item.id == _media.id) {
            local = item;
            break;
          }
        }
      }
      if (local != null && local.listStatus != null) {
        _media = _media.copyWith(
          listStatus: local.listStatus,
          listProgress: local.listProgress,
          listScore: local.listScore,
          listUpdatedAt: local.listUpdatedAt,
        );
      }
    }
  }

  int get _episode {
    final total = _media.episodes ?? 0;
    final progress = _media.listProgress ?? 0;
    final finished =
        _media.listStatus == 'COMPLETED' || (total > 0 && progress >= total);
    if (finished) return 1;
    if (progress > 0) return total > 0 ? (progress + 1).clamp(1, total) : progress + 1;
    return 1;
  }

  bool get _notReleased => _media.status == 'NOT YET RELEASED';

  String get _watchLabel {
    if (_notReleased) return 'Not released yet';
    final total = _media.episodes ?? 0;
    final progress = _media.listProgress ?? 0;
    if (_media.listStatus == 'COMPLETED' || (total > 0 && progress >= total)) {
      return 'Watch again';
    }
    if (progress > 0) return 'Continue · EP $_episode';
    return 'Watch now';
  }

  Future<void> _openEditor() async {
    final result = await showAniListEntryEditor(context, _media);
    if (result == null || !mounted) return;
    setState(() {
      _media = _media.copyWith(
        listStatus: result.status,
        listProgress: result.progress,
        listScore: result.score?.toDouble() ?? _media.listScore,
        listUpdatedAt: DateTime.now(),
      );
    });
  }

  void _watch() {
    context.go('/player/${_media.id}?ep=$_episode');
  }

  List<String> get _altTitles {
    final seen = <String>{_media.title, _media.nativeTitle};
    final result = <String>[];
    for (final name in [_media.romajiTitle, ..._media.synonyms]) {
      final clean = name.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      result.add(clean);
      if (result.length == 3) break;
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final twoPane = width >= 840;
    final Widget content;
    if (twoPane) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: math.min(420, width * 0.4), child: _heroPane(context, p)),
          VerticalDivider(width: 1, color: p.border),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(32, 28, 32, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _content(context, p, wide: true),
              ),
            ),
          ),
        ],
      );
    } else {
      content = SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _phoneHero(context, p),
            Padding(
              padding: EdgeInsets.fromLTRB(mobileGutter(width), 22, mobileGutter(width), 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _content(context, p),
              ),
            ),
          ],
        ),
      );
    }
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
                        key: const ValueKey('details-inline-search'),
                        controller: _search,
                        onOpen: _openSearchResult,
                      )
                    : const SizedBox.shrink(key: ValueKey('details-content')),
              ),
            ),
          ],
        ),
      ),
      child: content,
    );
  }

  // ---------------------------------------------------------------- hero

  Widget _topBar(BuildContext context) => Row(
    children: [
      const MobileGlassBackButton(),
      const Spacer(),
      MobileCircleButton(
        icon: Icons.search_rounded,
        tooltip: 'Search anime',
        onTap: _search.open,
      ),
    ],
  );

  Widget _phoneHero(BuildContext context, AnimePalette p) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Positioned.fill(child: _Backdrop(media: _media)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: top + 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _topBar(context),
            ),
            SizedBox(height: MobileUi.compact(width) ? 132 : 168),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _Poster(media: _media, width: MobileUi.compact(width) ? 112 : 138),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _HeroHeading(media: _media, compact: true),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _heroActionsAndList(context, p),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _heroPane(BuildContext context, AnimePalette p) {
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Positioned.fill(child: _Backdrop(media: _media)),
        SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(28, top + 12, 28, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _topBar(context),
              const SizedBox(height: 22),
              Center(child: _Poster(media: _media, width: 172)),
              const SizedBox(height: 20),
              _HeroHeading(media: _media, compact: false),
              const SizedBox(height: 16),
              ..._heroActionsAndList(context, p),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _heroActionsAndList(BuildContext context, AnimePalette p) {
    final alt = _altTitles;
    final compact = MobileUi.compact(MediaQuery.sizeOf(context).width);
    return [
      if (alt.isNotEmpty && !compact) ...[
        Text(
          alt.join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.textSecondary, fontSize: 12, height: 1.45),
        ),
        const SizedBox(height: 12),
      ],
      if (_media.genres.isNotEmpty) ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final genre in _media.genres.take(6))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: p.glass,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: p.glassBorder),
                ),
                child: Text(
                  genre,
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      Row(
        children: [
          Expanded(
            flex: 3,
            child: SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: _notReleased ? null : _watch,
                icon: const Icon(Icons.play_arrow_rounded, size: 21),
                label: Text(
                  _watchLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 50,
              child: OutlinedButton.icon(
                onPressed: _openEditor,
                icon: Icon(
                  _media.isOnList ? Icons.edit_outlined : Icons.add_rounded,
                  size: 18,
                ),
                label: Text(
                  _media.isOnList ? 'Edit list' : 'Add to list',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.text,
                  backgroundColor: p.glass.withValues(alpha: 0.55),
                  side: BorderSide(color: p.glassBorder),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ];
  }

  // ------------------------------------------------------------- content

  List<Widget> _content(BuildContext context, AnimePalette p, {bool wide = false}) {
    final details = widget.details;
    final studio = details.studio;
    final text = _media.description.isEmpty
        ? 'No synopsis is available for this anime yet.'
        : _media.description;
    final canExpand = text.length > 360;
    const statusLabels = <String, String>{
      'FINISHED': 'Finished',
      'RELEASING': 'Airing',
      'NOT YET RELEASED': 'Not yet released',
      'CANCELLED': 'Cancelled',
      'HIATUS': 'On hiatus',
    };
    String pretty(String value) => value.isEmpty
        ? value
        : value.toLowerCase().replaceAll('_', ' ').replaceFirstMapped(
            RegExp(r'^[a-z]'),
            (m) => m[0]!.toUpperCase(),
          );
    final facts = <MapEntry<String, String>>[
      if (studio != null && studio.isNotEmpty) MapEntry('Studio', studio),
      if (_media.status.isNotEmpty)
        MapEntry('Status', statusLabels[_media.status] ?? pretty(_media.status)),
      if (_media.episodes != null) MapEntry('Episodes', '${_media.episodes}'),
      if (_media.duration != null && _media.duration! > 0)
        MapEntry('Length', '${_media.duration} min'),
      if (_media.source.isNotEmpty) MapEntry('Source', pretty(_media.source)),
      if (_media.year != null) MapEntry('Year', '${_media.year}'),
    ];
    return [
      Text(
        'Synopsis',
        style: TextStyle(
          color: p.text,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      const SizedBox(height: 10),
      AnimatedSize(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Text(
          text,
          maxLines: canExpand && !_expanded ? 5 : null,
          overflow: canExpand && !_expanded ? TextOverflow.ellipsis : null,
          style: TextStyle(
            color: p.textSecondary,
            fontSize: 14,
            height: 1.65,
          ),
        ),
      ),
      if (canExpand)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _expanded = !_expanded),
            style: TextButton.styleFrom(
              foregroundColor: p.accent,
              minimumSize: const Size(48, 44),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Text(_expanded ? 'Show less' : 'Read more'),
          ),
        )
      else
        const SizedBox(height: 6),
      if (facts.isNotEmpty) ...[
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          decoration: BoxDecoration(
            color: p.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          child: Wrap(
            spacing: 28,
            runSpacing: 14,
            children: [
              for (final fact in facts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fact.key.toUpperCase(),
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        fact.value,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
      if (details.related.isNotEmpty) ...[
        const SizedBox(height: 26),
        MobileRail(title: 'Related anime', items: details.related),
      ],
      if (details.recommendations.isNotEmpty) ...[
        const SizedBox(height: 8),
        MobileRail(
          title: 'If you liked this',
          items: details.recommendations,
        ),
      ],
      SizedBox(height: mobileBottomInset(context)),
    ];
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media});

  final AnimeMedia media;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final image = media.bannerImage.isNotEmpty
        ? media.bannerImage
        : media.coverImage;
    final base = dark ? Colors.black : p.background;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image.isNotEmpty)
            Image.network(
              image,
              fit: BoxFit.cover,
              alignment: media.bannerImage.isNotEmpty && !MobileUi.compact(MediaQuery.sizeOf(context).width)
                  ? const Alignment(0, -0.35)
                  : const Alignment(0, -0.55),
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => _fallback(p),
            )
          else
            _fallback(p),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  base.withValues(alpha: 0.48),
                  base.withValues(alpha: 0.06),
                  base.withValues(alpha: 0.30),
                  base.withValues(alpha: 0.86),
                  base,
                  base,
                ],
                stops: const [0, 0.24, 0.46, 0.7, 0.86, 1],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fallback(AnimePalette p) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(0.5, -0.6),
        radius: 1.2,
        colors: [p.accent.withValues(alpha: 0.28), p.background],
      ),
    ),
  );
}

class _Poster extends StatelessWidget {
  const _Poster({required this.media, required this.width});

  final AnimeMedia media;
  final double width;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Container(
      width: width,
      height: width * 1.5,
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x2EFFFFFF)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 26,
            offset: Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: media.coverImage.isEmpty
          ? Center(
              child: Icon(Icons.movie_outlined, size: 30, color: p.textMuted),
            )
          : Image.network(
              media.coverImage,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) =>
                  Center(child: Icon(Icons.movie_outlined, size: 30, color: p.textMuted)),
            ),
    );
  }
}

class _HeroHeading extends StatelessWidget {
  const _HeroHeading({required this.media, required this.compact});

  final AnimeMedia media;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = dark ? const Color(0xFFFAFAFA) : p.text;
    return Column(
      crossAxisAlignment: compact ? CrossAxisAlignment.start : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (media.nativeTitle.isNotEmpty) ...[
          Text(
            media.nativeTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.textSecondary,
              fontSize: 10.5,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
        ],
        Text(
          media.title,
          maxLines: compact ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: titleColor,
            fontSize: compact ? 22 : 28,
            height: 1.12,
            fontWeight: FontWeight.w800,
            letterSpacing: compact ? -0.7 : -1.0,
            shadows: dark
                ? const [Shadow(blurRadius: 20, color: Color(0x66000000))]
                : null,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (media.score != null) ...[
              Icon(Icons.star_rounded, size: 15, color: p.star),
              Text(
                (media.score! / 10).toStringAsFixed(1),
                style: TextStyle(
                  color: p.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            if (media.format.isNotEmpty)
              _MetaDot(label: media.format, palette: p),
            if (media.episodes != null)
              _MetaDot(label: '${media.episodes} eps', palette: p),
            if (media.seasonLabel.isNotEmpty)
              _MetaDot(label: media.seasonLabel, palette: p)
            else if (media.year != null)
              _MetaDot(label: '${media.year}', palette: p),
            if (media.status == 'RELEASING')
              _MetaDot(label: 'Airing', palette: p, highlight: true)
            else if (media.status == 'NOT YET RELEASED')
              _MetaDot(label: 'Upcoming', palette: p, highlight: true),
          ],
        ),
      ],
    );
  }
}

class _MetaDot extends StatelessWidget {
  const _MetaDot({required this.label, required this.palette, this.highlight = false});

  final String label;
  final AnimePalette palette;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 3,
        height: 3,
        margin: const EdgeInsets.only(right: 7),
        decoration: BoxDecoration(
          color: palette.accent,
          shape: BoxShape.circle,
        ),
      ),
      Text(
        label,
        style: TextStyle(
          color: highlight ? palette.accent : palette.textSecondary,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

