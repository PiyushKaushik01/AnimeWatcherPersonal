import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/anime_media.dart';
import '../../services/anilist_service.dart';
import '../../state/app_preferences.dart';
import '../../state/user_library.dart';
import '../../theme/app_theme.dart';
import '../../widgets/list_entry_editor.dart';
import '../widgets/mobile_sheet.dart';

const _statuses = <String, String>{
  'CURRENT': 'Watching',
  'PLANNING': 'Planning',
  'COMPLETED': 'Completed',
  'PAUSED': 'Paused',
  'DROPPED': 'Dropped',
  'REPEATING': 'Rewatching',
};

/// Touch-first list entry editor. Works with a linked AniList account (saves
/// remotely and folds the result into [UserLibrary]) and with a local-only
/// profile (updates [AppPreferences.myList]).
Future<AniListEntryResult?> showMobileEntryEditor(
  BuildContext context,
  AnimeMedia media, {
  String? defaultStatus,
}) {
  return showMobileSheet<AniListEntryResult>(
    context,
    builder: (_) => _MobileEntryEditor(media: media, defaultStatus: defaultStatus),
  );
}

class _MobileEntryEditor extends StatefulWidget {
  const _MobileEntryEditor({required this.media, this.defaultStatus});

  final AnimeMedia media;
  final String? defaultStatus;

  @override
  State<_MobileEntryEditor> createState() => _MobileEntryEditorState();
}

class _MobileEntryEditorState extends State<_MobileEntryEditor> {
  late String _status;
  late int _progress;
  late int _score;
  bool _saving = false;
  String? _error;

  AnimeMedia get _media => widget.media;

  @override
  void initState() {
    super.initState();
    _status = _media.listStatus ?? widget.defaultStatus ?? 'PLANNING';
    _progress = _media.listProgress ?? 0;
    _score = _media.listScore?.toInt() ?? 0;
  }

  int get _episodeCap => _media.episodes ?? 0;

  int get _effectiveProgress {
    if (_status == 'COMPLETED' && _episodeCap > 0) return _episodeCap;
    if (_episodeCap > 0) return _progress.clamp(0, _episodeCap);
    return _progress < 0 ? 0 : _progress;
  }

  void _setStatus(String value) {
    setState(() {
      _status = value;
      _error = null;
      if (value == 'COMPLETED' && _episodeCap > 0) _progress = _episodeCap;
    });
  }

  void _bumpProgress(int delta) {
    if (_status == 'COMPLETED') return;
    setState(() {
      final next = _progress + delta;
      if (next < 0) return;
      _progress = _episodeCap > 0 ? next.clamp(0, _episodeCap) : next;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final progress = _effectiveProgress;
    final score = _score == 0 ? null : _score;
    final prefs = context.read<AppPreferences>();
    final library = context.read<UserLibrary>();
    try {
      if (prefs.anilistToken == null) {
        await prefs.upsertLocalEntry(
          _media,
          status: _status,
          progress: progress,
          score: _score == 0 ? null : _score.toDouble(),
        );
      } else {
        await aniListService.saveListEntry(
          mediaId: _media.id,
          status: _status,
          progress: progress,
          score: score,
        );
        library.applyLocalEntry(
          _media.id,
          status: _status,
          progress: progress,
          score: _score == 0 ? null : _score.toDouble(),
        );
      }
      if (!mounted) return;
      Navigator.pop(
        context,
        AniListEntryResult(status: _status, progress: progress, score: score),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save your entry: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final media = _media;
    final linked = context.watch<AppPreferences>().anilistToken != null;
    final completed = _status == 'COMPLETED';
    return MobileSheetShell(
      padding: const EdgeInsets.only(bottom: 16),
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom > 0 ? 16 : 0,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MobileSheetHeader(
              title: media.isOnList ? 'Edit list entry' : 'Add to list',
              subtitle: linked
                  ? 'Synced with your AniList account'
                  : 'Saved to this device',
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 42,
                      height: 60,
                      child: media.coverImage.isEmpty
                          ? ColoredBox(color: p.surface2)
                          : Image.network(
                              media.coverImage,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  ColoredBox(color: p.surface2),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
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
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                        if (media.format.isNotEmpty || media.year != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            [
                              if (media.year != null) '${media.year}',
                              if (media.format.isNotEmpty) media.format,
                            ].join(' · '),
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _Label('Status', palette: p),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _statuses.entries)
                    _Pill(
                      label: entry.value,
                      selected: _status == entry.key,
                      onTap: () => _setStatus(entry.key),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _Label(
              _episodeCap > 0
                  ? 'Progress · $_progress / $_episodeCap episodes'
                  : 'Progress · $_progress episodes',
              palette: p,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  _SquareButton(
                    icon: Icons.remove_rounded,
                    tooltip: 'One episode less',
                    onTap: completed || _progress <= 0
                        ? null
                        : () => _bumpProgress(-1),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          completed
                              ? 'Completed'
                              : 'Episode $_effectiveProgress',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            value: _episodeCap > 0
                                ? (_effectiveProgress / _episodeCap)
                                      .clamp(0.0, 1.0)
                                : 0,
                            minHeight: 5,
                            backgroundColor: p.surface3,
                            color: p.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _SquareButton(
                    icon: Icons.add_rounded,
                    tooltip: 'One episode more',
                    onTap: completed ||
                            (_episodeCap > 0 && _progress >= _episodeCap)
                        ? null
                        : () => _bumpProgress(1),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _Label(
              _score == 0 ? 'Score · Not rated' : 'Score · $_score / 10',
              palette: p,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var value = 0; value <= 10; value++)
                    _ScorePill(
                      label: value == 0 ? '–' : '$value',
                      selected: _score == value,
                      onTap: () => setState(() {
                        _score = value;
                        _error = null;
                      }),
                    ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  _error!,
                  style: TextStyle(color: p.danger, fontSize: 12.5, height: 1.4),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: OutlinedButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.of(context).maybePop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: _saving ? null : _save,
                        child: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(media.isOnList ? 'Save changes' : 'Add to list'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {required this.palette});

  final String text;
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: palette.textMuted,
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accent : p.surface2,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 15),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? p.accent : p.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? const Color(0xFF0A1020) : p.text,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _ScorePill extends StatelessWidget {
  const _ScorePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accent : p.surface2,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? const Color(0xFF0A1020) : p.text,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: p.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: p.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: SizedBox(
            width: 52,
            height: 52,
            child: Icon(
              icon,
              size: 24,
              color: enabled ? p.text : p.textMuted.withValues(alpha: 0.45),
            ),
          ),
        ),
      ),
    );
  }
}
