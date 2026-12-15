import 'package:material_ui/material_ui.dart';

import '../models/anime_media.dart';
import '../theme/app_theme.dart';

/// The reference's inline metadata line:
/// `★ 8.5 · TV · 25 EPISODES · SPRING 2013`.
class MediaMetadataLine extends StatelessWidget {
  const MediaMetadataLine({
    required this.media,
    this.showLive = false,
    this.fontSize = 10,
    super.key,
  });

  final AnimeMedia media;
  final bool showLive;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = isDark ? const Color(0xD1F4F4F4) : palette.textSecondary;
    final style = TextStyle(
      color: color,
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.9,
    );

    final items = <Widget>[
      if (media.score != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_rounded, size: fontSize + 2, color: palette.star),
            const SizedBox(width: 5),
            Text((media.score! / 10).toStringAsFixed(1), style: style),
          ],
        ),
      if (media.format.isNotEmpty)
        Text(media.format.toUpperCase(), style: style),
      if (media.episodes != null)
        Text('${media.episodes} EPISODES', style: style),
      if (media.seasonLabel.isNotEmpty)
        Text(media.seasonLabel.toUpperCase(), style: style),
      if (showLive && media.status == 'RELEASING')
        Text('AIRING NOW', style: style.copyWith(color: palette.accent)),
      if (showLive && media.status == 'NOT YET RELEASED')
        Text('UPCOMING', style: style.copyWith(color: palette.accent)),
    ];

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0)
            Container(
              width: 3,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: palette.accent,
                shape: BoxShape.circle,
              ),
            ),
          items[i],
        ],
      ],
    );
  }
}
