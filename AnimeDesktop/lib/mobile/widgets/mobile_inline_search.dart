import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/anime_media.dart';
import '../../services/anilist_service.dart';
import '../../theme/app_theme.dart';
import 'mobile_common.dart';

/// State for the inline mobile search used by Home and Details. It mirrors the
/// AniList calls and debounce of the desktop quick-search dialog but stays in
/// the page so tapping search expands a field instead of opening a popup.
class MobileInlineSearchController extends ChangeNotifier {
  final TextEditingController _text = TextEditingController();
  final FocusNode focusNode = FocusNode(debugLabel: 'mobile-inline-search');
  final ValueNotifier<bool> activeListenable = ValueNotifier(false);

  Timer? _debounce;
  List<AnimeMedia> results = const [];
  List<AnimeMedia> trending = const [];
  bool searching = false;
  bool loadingTrending = false;
  bool _trendingRequested = false;
  String? hint;
  String query = '';
  bool _disposed = false;

  TextEditingController get text => _text;
  bool get active => activeListenable.value;

  /// Shows the inline search view and loads trending titles once.
  void open() {
    if (active) {
      focusNode.requestFocus();
      return;
    }
    activeListenable.value = true;
    notifyListeners();
    unawaited(_loadTrending());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && active) focusNode.requestFocus();
    });
  }

  /// Collapses the search view and clears the current query.
  void close() {
    if (!active) return;
    _debounce?.cancel();
    query = '';
    results = const [];
    searching = false;
    hint = null;
    if (_text.text.isNotEmpty) _text.clear();
    focusNode.unfocus();
    activeListenable.value = false;
    notifyListeners();
  }

  void clearQuery() {
    if (_text.text.isEmpty) return;
    _text.clear();
    onQueryChanged('');
  }

  void onQueryChanged(String value) {
    _debounce?.cancel();
    final next = value.trim();
    query = next;
    if (next.length < 2) {
      results = const [];
      searching = false;
      hint = next.isEmpty ? null : 'Keep typing to search…';
      notifyListeners();
      return;
    }
    searching = true;
    hint = null;
    notifyListeners();
    _debounce = Timer(const Duration(milliseconds: 320), () => _run(next));
  }

  Future<void> _loadTrending() async {
    if (_trendingRequested) return;
    _trendingRequested = true;
    loadingTrending = true;
    notifyListeners();
    try {
      final items = await aniListService.fetchTrending(perPage: 5);
      if (_disposed) return;
      trending = items;
      loadingTrending = false;
      notifyListeners();
    } on Object {
      if (_disposed) return;
      _trendingRequested = false;
      loadingTrending = false;
      hint = 'Search any anime by title, romaji or Japanese name.';
      notifyListeners();
    }
  }

  Future<void> _run(String next) async {
    try {
      final list = await aniListService.searchMedia(next, perPage: 12);
      if (_disposed || query != next) return;
      results = list;
      searching = false;
      hint = list.isEmpty ? 'No anime found for “$next”.' : null;
      notifyListeners();
    } on Object catch (error) {
      if (_disposed || query != next) return;
      searching = false;
      hint = 'Search failed: $error';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _text.dispose();
    focusNode.dispose();
    activeListenable.dispose();
    super.dispose();
  }
}

/// Full-page inline search: an expanded field with clear + close actions at
/// the top and live AniList results underneath. It replaces the page content
/// while active without opening a dialog or bottom sheet.
class MobileInlineSearchView extends StatelessWidget {
  const MobileInlineSearchView({
    required this.controller,
    required this.onOpen,
    this.bottomInset,
    super.key,
  });

  final MobileInlineSearchController controller;
  final ValueChanged<AnimeMedia> onOpen;
  final double? bottomInset;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final mq = MediaQuery.of(context);
    final bottom = bottomInset ?? (mq.padding.bottom + 24);
    const maxWidth = 760.0;
    return ColoredBox(
      color: p.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              mq.padding.left + 16,
              mq.padding.top + 10,
              mq.padding.right + 8,
              10,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxWidth),
                child: Row(
                  children: [
                    Expanded(
                      child: MobileInlineSearchBar(
                        controller: controller,
                        onOpen: onOpen,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      onPressed: controller.close,
                      tooltip: 'Close search',
                      icon: const Icon(Icons.close_rounded, size: 24),
                      style: IconButton.styleFrom(
                        foregroundColor: p.text,
                        minimumSize: const Size(48, 48),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: p.border),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxWidth),
                child: MobileInlineSearchBody(
                  controller: controller,
                  onOpen: onOpen,
                  bottomInset: bottom,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The expanded glass search field. The clear action appears as soon as the
/// query has text; closing the search lives beside the field.
class MobileInlineSearchBar extends StatelessWidget {
  const MobileInlineSearchBar({
    required this.controller,
    required this.onOpen,
    super.key,
  });

  final MobileInlineSearchController controller;
  final ValueChanged<AnimeMedia> onOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final hasText = controller.text.text.isNotEmpty;
        return Container(
          height: 48,
          decoration: BoxDecoration(
            color: p.surface2,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: p.accent.withValues(alpha: 0.55),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.search_rounded, size: 20, color: p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: controller.text,
                  focusNode: controller.focusNode,
                  textInputAction: TextInputAction.search,
                  autocorrect: false,
                  onChanged: controller.onQueryChanged,
                  onSubmitted: (_) {
                    if (controller.results.isNotEmpty) {
                      onOpen(controller.results.first);
                    }
                  },
                  cursorColor: p.accent,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: 'Search anime',
                    hintStyle: TextStyle(color: p.textMuted, fontSize: 15),
                  ),
                ),
              ),
              if (hasText)
                IconButton(
                  onPressed: controller.clearQuery,
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.cancel_rounded, size: 20),
                  style: IconButton.styleFrom(
                    foregroundColor: p.textMuted,
                    minimumSize: const Size(44, 44),
                  ),
                )
              else
                const SizedBox(width: 12),
            ],
          ),
        );
      },
    );
  }
}

/// Trending and search results rendered inline below the search field.
class MobileInlineSearchBody extends StatelessWidget {
  const MobileInlineSearchBody({
    required this.controller,
    required this.onOpen,
    required this.bottomInset,
    super.key,
  });

  final MobileInlineSearchController controller;
  final ValueChanged<AnimeMedia> onOpen;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final mq = MediaQuery.of(context);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        if (controller.searching) {
          return Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: p.accent,
              ),
            ),
          );
        }
        final hPadding = mobileGutter(mq.size.width);
        if (controller.query.isEmpty) {
          if (controller.loadingTrending && controller.trending.isEmpty) {
            return Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: p.accent,
                ),
              ),
            );
          }
          if (controller.trending.isEmpty) {
            return _message(
              context,
              controller.hint ??
                  'Search any anime by title, romaji or Japanese name.',
            );
          }
          return ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              mq.padding.left + hPadding - 8,
              0,
              mq.padding.right + hPadding - 8,
              bottomInset,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 18, 12, 8),
                child: Text(
                  'TRENDING NOW',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                  ),
                ),
              ),
              for (final media in controller.trending)
                _MobileSearchResultRow(
                  media: media,
                  onTap: () => onOpen(media),
                ),
            ],
          );
        }
        if (controller.hint != null) return _message(context, controller.hint!);
        if (controller.results.isEmpty) {
          return _message(
            context,
            'No anime found for “${controller.query}”.',
          );
        }
        return ListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            mq.padding.left + hPadding - 8,
            8,
            mq.padding.right + hPadding - 8,
            bottomInset,
          ),
          itemCount: controller.results.length,
          itemBuilder: (context, index) {
            final media = controller.results[index];
            return _MobileSearchResultRow(
              media: media,
              onTap: () => onOpen(media),
            );
          },
        );
      },
    );
  }

  Widget _message(BuildContext context, String text) {
    final p = context.animePalette;
    final mq = MediaQuery.of(context);
    final hPadding = mobileGutter(mq.size.width);
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          mq.padding.left + hPadding,
          24,
          mq.padding.right + hPadding,
          24,
        ),
        child: Text(
          text,
          style: TextStyle(color: p.textMuted, fontSize: 13.5, height: 1.5),
        ),
      ),
    );
  }
}

class _MobileSearchResultRow extends StatelessWidget {
  const _MobileSearchResultRow({required this.media, required this.onTap});

  final AnimeMedia media;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final meta = [
      if (media.year != null) '${media.year}',
      if (media.format.isNotEmpty) media.format,
      if (media.episodes != null) '${media.episodes} eps',
    ].join(' · ');
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  width: 46,
                  height: 64,
                  child: media.coverImage.isEmpty
                      ? _coverFallback(p)
                      : Image.network(
                          media.coverImage,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          cacheWidth: 120,
                          errorBuilder: (_, _, _) => _coverFallback(p),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        meta,
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (media.score != null) ...[
                const SizedBox(width: 10),
                Icon(Icons.star_rounded, size: 15, color: p.star),
                const SizedBox(width: 3),
                Text(
                  (media.score! / 10).toStringAsFixed(1),
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _coverFallback(AnimePalette p) => ColoredBox(
    color: p.surface2,
    child: Icon(Icons.movie_outlined, size: 20, color: p.textMuted),
  );
}
