import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/anime_media.dart';
import '../../theme/app_theme.dart';
import '../mobile_ui.dart';

/// Horizontal page padding for phone (16) and tablet (32) content.
double mobileGutter(double width) => MobileUi.compact(width) ? 16 : 32;

/// Room left below scrolling content so the translucent bottom bar never hides
/// the last row. On the tablet rail there is no bottom bar, so only a small
/// safe-area pad is needed.
double mobileBottomInset(BuildContext context) {
  final mq = MediaQuery.of(context);
  if (MobileUi.useRail(mq.size.width)) return mq.padding.bottom + 28;
  return 64 + mq.padding.bottom + 28;
}

/// A 2:3 poster card with optional episode progress, used by every phone rail
/// and grid. Desktop `AnimeCard` stays hover-driven and unchanged.
class MobilePosterCard extends StatelessWidget {
  const MobilePosterCard({
    required this.media,
    this.width = 140,
    this.progress,
    this.subtitle,
    this.showScore = true,
    this.onTap,
    super.key,
  });

  final AnimeMedia media;
  final double width;
  final int? progress;
  final String? subtitle;
  final bool showScore;
  final VoidCallback? onTap;

  String get _label {
    if (subtitle != null) return subtitle!;
    if (progress != null) {
      final total = media.episodes;
      return 'EP $progress${total == null ? '' : ' / $total'}';
    }
    return media.title;
  }

  double? get _percent {
    final total = media.episodes;
    final value = progress;
    if (value == null || total == null || total <= 0) return null;
    return (value / total).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final showEpisodeLabel = progress != null;
    final label = showEpisodeLabel ? _label : (subtitle ?? media.title);
    final score = showScore && !showEpisodeLabel && media.score != null
        ? (media.score! / 10).toStringAsFixed(1)
        : null;
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        label: 'Open ${media.title}',
        child: InkWell(
          onTap: onTap ?? () => context.push('/view/${media.id}'),
          borderRadius: BorderRadius.circular(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: Container(
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 18,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (media.coverImage.isNotEmpty)
                        Image.network(
                          media.coverImage,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          cacheWidth:
                              (width *
                                      MediaQuery.devicePixelRatioOf(context) *
                                      1.25)
                                  .round(),
                          errorBuilder: (_, _, _) => _fallback(p),
                        )
                      else
                        _fallback(p),
                      if (_percent != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            height: 4,
                            color: Colors.black.withValues(alpha: 0.62),
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: _percent!,
                              child: Container(color: p.accent),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (score != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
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
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.star_rounded, size: 14, color: p.star),
                    const SizedBox(width: 2),
                    Text(
                      score,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                )
              else if (showEpisodeLabel) ...[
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
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ] else
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallback(AnimePalette p) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          p.accent.withValues(alpha: 0.26),
          p.surface2,
          p.background,
        ],
      ),
    ),
    child: Center(
      child: Icon(Icons.movie_outlined, size: 28, color: p.textMuted),
    ),
  );
}

class MobileSectionHeader extends StatelessWidget {
  const MobileSectionHeader({
    required this.title,
    this.onSeeAll,
    this.seeAllLabel = 'See all',
    super.key,
  });

  final String title;
  final VoidCallback? onSeeAll;
  final String seeAllLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter - 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: p.text,
                fontSize: MobileUi.compact(width) ? 20 : 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
              ),
            ),
          ),
          if (onSeeAll != null)
            TextButton(
              onPressed: onSeeAll,
              style: TextButton.styleFrom(
                foregroundColor: p.textMuted,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(seeAllLabel),
            ),
        ],
      ),
    );
  }
}

/// A horizontally scrolling poster rail. Cards begin at the page gutter and
/// continue past the right edge of the screen so the next item always peeks.
class MobileRail extends StatelessWidget {
  const MobileRail({
    required this.title,
    required this.items,
    this.continueWatching = false,
    this.onSeeAll,
    super.key,
  });

  final String title;
  final List<AnimeMedia> items;
  final bool continueWatching;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final cardWidth = MobileUi.compact(width) ? 140.0 : 164.0;
    final tablet = !MobileUi.compact(width);
    final cardHeight = cardWidth * 1.5 + 52;
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MobileSectionHeader(title: title, onSeeAll: onSeeAll),
          const SizedBox(height: 8),
          SizedBox(
            height: cardHeight,
            child: ListView.separated(
              key: PageStorageKey('mobile-rail-$title'),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: EdgeInsets.only(left: gutter, right: gutter),
              itemCount: items.length,
              separatorBuilder: (_, _) => SizedBox(width: tablet ? 16 : 12),
              itemBuilder: (context, index) {
                final item = items[index];
                return MobilePosterCard(
                  media: item,
                  width: cardWidth,
                  progress: continueWatching ? (item.listProgress ?? 0) : null,
                  showScore: !continueWatching,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class MobileCircleButton extends StatelessWidget {
  const MobileCircleButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.size = 44,
    this.child,
    super.key,
  });

  final IconData? icon;
  final VoidCallback onTap;
  final String? tooltip;
  final double size;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final button = Material(
      color: p.glass.withValues(alpha: 0.72),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: p.glassBorder),
          ),
          alignment: Alignment.center,
          child:
              child ??
              Icon(icon ?? Icons.more_horiz_rounded, size: 21, color: p.text),
        ),
      ),
    );
    final labelled = tooltip == null
        ? button
        : Tooltip(message: tooltip!, child: button);
    return labelled;
  }
}

class MobileGlassBackButton extends StatelessWidget {
  const MobileGlassBackButton({this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MobileCircleButton(
      icon: Icons.arrow_back_rounded,
      tooltip: 'Back',
      onTap:
          onTap ??
          () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/');
            }
          },
    );
  }
}

class MobileEmptyState extends StatelessWidget {
  const MobileEmptyState({
    required this.icon,
    required this.title,
    required this.text,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final IconData icon;
  final String title;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            decoration: BoxDecoration(
              color: p.surface1,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: p.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: p.accentSoft,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: p.accent, size: 25),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: onAction,
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(actionLabel!),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Standard phone page header used by the tab roots (Discover, My List,
/// History, Watch Party, Settings).
class MobilePageTitle extends StatelessWidget {
  const MobilePageTitle({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.topPadding,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final double? topPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final mq = MediaQuery.of(context);
    final top =
        topPadding ??
        (MobileUi.compact(width) ? mq.padding.top + 14 : 22);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, top, gutter, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: p.text,
                    fontSize: MobileUi.compact(width) ? 28 : 32,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.9,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}
