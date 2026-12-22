import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/anime_media.dart';
import '../../state/app_preferences.dart';
import '../../theme/app_theme.dart';
import '../mobile_ui.dart';
import '../widgets/mobile_common.dart';

/// Touch History: same two-step clear as desktop (arm, confirm within 3s),
/// poster grid with an always-visible remove control (no hover on touch).
class MobileHistoryPage extends StatefulWidget {
  const MobileHistoryPage({super.key});

  @override
  State<MobileHistoryPage> createState() => _MobileHistoryPageState();
}

class _MobileHistoryPageState extends State<MobileHistoryPage> {
  Timer? _armTimer;
  bool _armed = false;

  @override
  void dispose() {
    _armTimer?.cancel();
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
    final p = context.animePalette;
    final prefs = context.watch<AppPreferences>();
    final items = prefs.history;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final compact = MobileUi.compact(width);
    final cols = compact ? 2 : ((width - gutter * 2 + 14) / 190).floor().clamp(3, 7);
    final spacing = compact ? 12.0 : 18.0;
    final contentWidth = width - (MobileUi.useRail(width) ? 88 : 0);
    final gridWidth = contentWidth - gutter * 2;
    final cellWidth = (gridWidth - spacing * (cols - 1)) / cols;
    final cellHeight = cellWidth * 1.5 + 62;
    final aspect = cellWidth / cellHeight;

    return Scaffold(
      backgroundColor: p.background,
      body: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: MobilePageTitle(
                title: 'History',
                subtitle: items.isEmpty
                    ? 'Anime you watch shows up here'
                    : '${items.length} '
                          '${items.length == 1 ? 'title' : 'titles'} watched '
                          'here',
                trailing: items.isEmpty
                    ? null
                    : OutlinedButton(
                        onPressed: () => _clearHistory(prefs),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _armed
                              ? const Color(0xFFE8899A)
                              : p.textSecondary,
                          side: BorderSide(
                            color: _armed
                                ? const Color(0x80E8899A)
                                : p.borderStrong,
                          ),
                          backgroundColor: p.surface2,
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Text(
                          _armed ? 'Tap again to clear' : 'Clear history',
                        ),
                      ),
              ),
            ),
          ),
          if (items.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 42),
                child: MobileEmptyState(
                  icon: Icons.history_rounded,
                  title: 'Nothing watched yet',
                  text:
                      'Anime you watch in this app shows up here, so you can '
                      'jump back in.',
                  actionLabel: 'Discover anime',
                  onAction: () => context.go('/browse'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 0),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  childAspectRatio: aspect,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: spacing,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final media = items[index];
                    return _MobileHistoryCard(
                      key: ValueKey(media.id),
                      media: media,
                      onOpen: () => context.push('/view/${media.id}'),
                      onRemove: () => prefs.removeHistory(media.id),
                    );
                  },
                  childCount: items.length,
                ),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: mobileBottomInset(context))),
        ],
      ),
    );
  }
}

class _MobileHistoryCard extends StatelessWidget {
  const _MobileHistoryCard({
    required this.media,
    required this.onOpen,
    required this.onRemove,
    super.key,
  });

  final AnimeMedia media;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final meta = [
      if (media.year != null) '${media.year}',
      if (media.format.isNotEmpty) media.format,
    ].join(' · ');
    final total = media.episodes ?? 0;
    final progress = media.listProgress ?? 0;
    final percent = total > 0 ? (progress / total).clamp(0.0, 1.0) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: 'Open ${media.title}',
            child: InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(13),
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
                        errorBuilder: (_, _, _) => _fallback(p),
                      )
                    else
                      _fallback(p),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.86),
                            Colors.transparent,
                          ],
                          stops: const [0, 0.55],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: const Color(0xB30A0A0C),
                        shape: const CircleBorder(
                          side: BorderSide(color: Color(0x33FFFFFF)),
                        ),
                        child: InkWell(
                          onTap: onRemove,
                          customBorder: const CircleBorder(),
                          child: const Tooltip(
                            message: 'Remove from history',
                            child: SizedBox(
                              width: 38,
                              height: 38,
                              child: Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (percent != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          height: 4,
                          color: Colors.black.withValues(alpha: 0.55),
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
          meta.isEmpty ? 'Anime' : meta,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.textMuted,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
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
