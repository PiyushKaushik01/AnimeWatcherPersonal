import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../models/anime_media.dart';
import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../services/anilist_service.dart';
import '../theme/app_theme.dart';

/// Opens the quick-search sheet (Ctrl+K on desktop, tall bottom sheet on
/// mobile) and navigates to the chosen title.
Future<void> showQuickSearch(BuildContext context) async {
  final media = MobileUi.enabled
      ? await showMobileSheet<AnimeMedia>(
          context,
          builder: (_) => const _QuickSearchDialog(sheet: true),
        )
      : await showDialog<AnimeMedia>(
          context: context,
          barrierColor: const Color(0x99000000),
          builder: (_) => const _QuickSearchDialog(),
        );
  if (media != null && context.mounted) {
    if (MobileUi.enabled) {
      context.push('/view/${media.id}');
    } else {
      context.go('/view/${media.id}');
    }
  }
}

class _QuickSearchDialog extends StatefulWidget {
  const _QuickSearchDialog({this.sheet = false});

  final bool sheet;

  @override
  State<_QuickSearchDialog> createState() => _QuickSearchDialogState();
}

class _QuickSearchDialogState extends State<_QuickSearchDialog> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  List<AnimeMedia> _results = const [];
  List<AnimeMedia> _trending = const [];
  bool _searching = false;
  bool _loadingTrending = true;
  String? _hint;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadTrending();
  }

  Future<void> _loadTrending() async {
    try {
      final items = await aniListService.fetchTrending(perPage: 5);
      if (!mounted) return;
      setState(() {
        _trending = items;
        _loadingTrending = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loadingTrending = false;
        _hint = 'Search any anime by title, romaji or Japanese name.';
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    _query = query;
    if (query.length < 2) {
      setState(() {
        _results = const [];
        _searching = false;
        _hint = query.isEmpty ? null : 'Keep typing to search…';
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 320), () => _run(query));
  }

  Future<void> _run(String query) async {
    try {
      final results = await aniListService.searchMedia(query, perPage: 12);
      if (!mounted || _query != query) return;
      setState(() {
        _results = results;
        _searching = false;
        _hint = results.isEmpty ? 'No anime found for “$query”.' : null;
      });
    } on Object catch (error) {
      if (!mounted || _query != query) return;
      setState(() {
        _searching = false;
        _hint = 'Search failed: $error';
      });
    }
  }

  void _open(AnimeMedia media) => Navigator.pop(context, media);

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 12),
          child: Row(
            children: [
              Icon(Icons.search, size: 19, color: palette.textMuted),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _onChanged,
                  onSubmitted: (_) {
                    if (_results.isNotEmpty) _open(_results.first);
                  },
                  style: TextStyle(color: palette.text, fontSize: 15),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Search anime',
                    hintStyle: TextStyle(
                      color: palette.textMuted,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
              if (widget.sheet)
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  style: IconButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    minimumSize: const Size(44, 44),
                  ),
                )
              else
                _KeyCap(label: 'ESC', palette: palette),
            ],
          ),
        ),
        Divider(color: palette.border, height: 1),
        Expanded(child: _content(palette)),
      ],
    );
    if (widget.sheet) {
      final media = MediaQuery.of(context);
      final height =
          (media.size.height - media.viewInsets.bottom) * 0.86;
      return MobileSheetShell(
        maxHeightFactor: 0.94,
        child: SizedBox(height: height, child: column),
      );
    }
    return Dialog(
      backgroundColor: palette.surface1,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 60),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: palette.glassBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: column,
      ),
    );
  }

  Widget _spinner(AnimePalette palette) => Center(
    child: SizedBox(
      width: 22,
      height: 22,
      child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent),
    ),
  );

  Widget _message(AnimePalette palette, String text) => Align(
    alignment: Alignment.topLeft,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 0),
      child: Text(
        text,
        style: TextStyle(color: palette.textMuted, fontSize: 13),
      ),
    ),
  );

  Widget _content(AnimePalette palette) {
    if (_searching) return _spinner(palette);

    if (_query.isEmpty) {
      if (_loadingTrending && _trending.isEmpty) return _spinner(palette);
      if (_trending.isEmpty) {
        return _message(
          palette,
          _hint ?? 'Search any anime by title, romaji or Japanese name.',
        );
      }
      return ListView(
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 18, 8),
            child: Text(
              'TRENDING NOW',
              style: TextStyle(
                color: palette.textMuted,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.6,
              ),
            ),
          ),
          for (final media in _trending)
            _ResultRow(
              media: media,
              palette: palette,
              onTap: () => _open(media),
            ),
        ],
      );
    }

    if (_hint != null) return _message(palette, _hint!);

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final media = _results[index];
        return _ResultRow(
          media: media,
          palette: palette,
          onTap: () => _open(media),
        );
      },
    );
  }
}

class _ResultRow extends StatefulWidget {
  const _ResultRow({
    required this.media,
    required this.palette,
    required this.onTap,
  });

  final AnimeMedia media;
  final AnimePalette palette;
  final VoidCallback onTap;

  @override
  State<_ResultRow> createState() => _ResultRowState();
}

class _ResultRowState extends State<_ResultRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final media = widget.media;
    final meta = [
      if (media.year != null) '${media.year}',
      if (media.format.isNotEmpty) media.format,
      if (media.episodes != null) '${media.episodes} eps',
    ].join(' · ');
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered
                ? palette.text.withValues(alpha: 0.06)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 38,
                  height: 54,
                  child: media.coverImage.isEmpty
                      ? ColoredBox(color: palette.surface2)
                      : Image.network(
                          media.coverImage,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              ColoredBox(color: palette.surface2),
                        ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      media.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        meta,
                        style: TextStyle(
                          color: palette.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (media.score != null) ...[
                Icon(Icons.star_rounded, size: 13, color: palette.star),
                const SizedBox(width: 5),
                Text(
                  (media.score! / 10).toStringAsFixed(1),
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap({required this.label, required this.palette});
  final String label;
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: palette.surface3,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: palette.textMuted,
        fontSize: 9,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.5,
      ),
    ),
  );
}
