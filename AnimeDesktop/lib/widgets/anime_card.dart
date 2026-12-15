import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../models/anime_media.dart';
import '../theme/app_theme.dart';
import 'list_entry_editor.dart';

/// The reference ships two card shapes:
///   * `anime-card`       — 265 px wide, 1.62:1 artwork, title overlaid.
///   * `list-card`        — portrait 2:3 posters on My List.
enum AnimeCardStyle { landscape, portrait }

class AnimeCard extends StatefulWidget {
  const AnimeCard({
    required this.media,
    this.style = AnimeCardStyle.portrait,
    this.width,
    this.subtitle,
    this.progress,
    this.scoreOverride,
    this.showAverageScore = true,
    this.showStep = false,
    this.onStepProgress,
    this.onEntrySaved,
    super.key,
  });

  final AnimeMedia media;
  final AnimeCardStyle style;

  /// Fixed width for carousels. Grids leave this null and fill their cell.
  final double? width;

  /// Overrides the default `year · format` subtitle (e.g. `EP 12 / 24 · TV`).
  final String? subtitle;

  /// Episode progress; when non-null a progress bar is drawn.
  final int? progress;

  /// `list-card` shows the viewer's own score instead of the average score.
  final double? scoreOverride;

  /// My List cards hide the AniList average score entirely.
  final bool showAverageScore;

  /// Shows the hover `+1 EP` step button (My List only).
  final bool showStep;
  final VoidCallback? onStepProgress;
  final VoidCallback? onEntrySaved;

  @override
  State<AnimeCard> createState() => _AnimeCardState();
}

class _AnimeCardState extends State<AnimeCard> {
  bool _hovered = false;
  late bool _inList = widget.media.isOnList;

  bool get _portrait => widget.style == AnimeCardStyle.portrait;

  @override
  void didUpdateWidget(covariant AnimeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.id != widget.media.id ||
        oldWidget.media.listStatus != widget.media.listStatus) {
      _inList = widget.media.isOnList;
    }
  }

  String get _subtitle {
    if (widget.subtitle != null) return widget.subtitle!;
    final media = widget.media;
    if (widget.progress != null) {
      final total = media.episodes;
      return 'EP ${widget.progress}${total == null ? '' : ' / $total'}';
    }
    return [
      if (media.year != null) '${media.year}',
      if (media.format.isNotEmpty) media.format,
    ].join(' · ');
  }

  double? get _percent {
    final total = widget.media.episodes;
    final progress = widget.progress;
    if (progress == null || total == null || total <= 0 || progress <= 0) {
      return null;
    }
    return (progress / total).clamp(0.0, 1.0);
  }

  bool get _canStep {
    final total = widget.media.episodes;
    final progress = widget.progress ?? 0;
    return widget.showStep &&
        widget.onStepProgress != null &&
        (widget.media.listStatus == 'CURRENT' ||
            widget.media.listStatus == 'REPEATING') &&
        (total == null || progress < total);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final media = widget.media;
    final accent = _parseColor(media.coverColor) ?? palette.accent;
    final imageWidth = widget.width ?? 265.0;
    final scoreValue =
        widget.scoreOverride ??
        (widget.showAverageScore && media.score != null
            ? media.score! / 10
            : null);

    final art = AspectRatio(
      aspectRatio: _portrait ? 2 / 3 : 1.62,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_portrait ? 14 : 13),
          boxShadow: _hovered
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 30,
                    offset: const Offset(0, 14),
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: palette.surface2,
          borderRadius: BorderRadius.circular(_portrait ? 14 : 13),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => context.go('/view/${media.id}'),
            onHover: (value) {
              if (_hovered != value) setState(() => _hovered = value);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (media.coverImage.isNotEmpty)
                  AnimatedScale(
                    scale: _hovered ? 1.07 : 1,
                    duration: const Duration(milliseconds: 600),
                    curve: const Cubic(0.2, 0.75, 0.25, 1),
                    child: Image.network(
                      media.coverImage,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                      cacheWidth:
                          (imageWidth *
                                  MediaQuery.devicePixelRatioOf(context) *
                                  1.2)
                              .round(),
                      errorBuilder: (_, _, _) => _artFallback(accent),
                    ),
                  )
                else
                  _artFallback(accent),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.02),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.9),
                      ],
                      stops: const [0, 0.3, 1],
                    ),
                  ),
                ),
                if (scoreValue != null && scoreValue > 0)
                  Positioned(
                    top: 10,
                    left: 10,
                    child: _ScoreBadge(value: scoreValue, palette: palette),
                  ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: AnimatedOpacity(
                    opacity: _hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: IgnorePointer(
                      ignoring: !_hovered,
                      child: _CircleButton(
                        tooltip: _inList ? 'Edit list entry' : 'Add to list',
                        onTap: () async {
                          final result = await showAniListEntryEditor(
                            context,
                            media,
                          );
                          if (result != null) {
                            if (mounted) setState(() => _inList = true);
                            widget.onEntrySaved?.call();
                          }
                        },
                        child: Icon(
                          _inList ? Icons.edit_outlined : Icons.add,
                          color: Colors.white,
                          size: 19,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_canStep)
                  Positioned(
                    top: 52,
                    right: 10,
                    child: AnimatedOpacity(
                      opacity: _hovered ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: IgnorePointer(
                        ignoring: !_hovered,
                        child: _CircleButton(
                          tooltip: 'Mark one more episode watched',
                          onTap: widget.onStepProgress!,
                          child: const Text(
                            '+1',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: _portrait ? 15 : 14,
                  right: _portrait ? 15 : 14,
                  bottom: _percent != null
                      ? (_portrait ? 26 : 24)
                      : (_portrait ? 15 : 13),
                  child: AnimatedSlide(
                    offset: _hovered ? const Offset(0, -0.02) : Offset.zero,
                    duration: const Duration(milliseconds: 450),
                    curve: const Cubic(0.2, 0.75, 0.25, 1),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          media.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _hovered
                                ? palette.accent
                                : const Color(0xFFFAFAFA),
                            fontSize: _portrait ? 15.5 : 15,
                            height: 1.3,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.15,
                            shadows: const [
                              Shadow(blurRadius: 12, color: Colors.black),
                            ],
                          ),
                        ),
                        if (_subtitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            _subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFF2F2F2),
                              fontSize: 10.5,
                              letterSpacing: 0.3,
                              fontWeight: FontWeight.w600,
                              shadows: [
                                Shadow(blurRadius: 10, color: Colors.black),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_percent case final percent?)
                  Positioned(
                    left: _portrait ? 15 : 14,
                    right: _portrait ? 15 : 14,
                    bottom: 11,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        height: 3,
                        child: LinearProgressIndicator(
                          value: percent,
                          backgroundColor: Colors.white.withValues(alpha: 0.28),
                          valueColor: const AlwaysStoppedAnimation(
                            Color(0xFFA8C3FF),
                          ),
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

    if (widget.width == null) return art;
    return SizedBox(width: widget.width, child: art);
  }

  Widget _artFallback(Color accent) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accent.withValues(alpha: 0.44), const Color(0xFF10131B)],
      ),
    ),
    child: Center(
      child: Icon(
        Icons.movie_outlined,
        size: 36,
        color: Colors.white.withValues(alpha: 0.42),
      ),
    ),
  );

  Color? _parseColor(String? value) {
    if (value == null || !value.startsWith('#')) return null;
    final hex = value.substring(1);
    final parsed = int.tryParse(hex, radix: 16);
    if (parsed == null) return null;
    return Color(hex.length == 6 ? 0xFF000000 | parsed : parsed);
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.value, required this.palette});
  final double value;
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0x94000000),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 11, color: palette.star),
          const SizedBox(width: 5),
          Text(
            value.toStringAsFixed(1),
            style: const TextStyle(
              color: Color(0xFFF8F8F8),
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.tooltip,
    required this.onTap,
    required this.child,
  });
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: const Color(0xB3000000),
      shape: CircleBorder(
        side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(width: 36, height: 36, child: Center(child: child)),
      ),
    ),
  );
}
