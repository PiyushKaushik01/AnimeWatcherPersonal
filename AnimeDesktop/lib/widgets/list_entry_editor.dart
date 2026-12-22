import 'package:material_ui/material_ui.dart';
import '../mobile/mobile_ui.dart';
import '../mobile/sheets/mobile_entry_editor.dart';
import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../theme/app_theme.dart';
import 'app_select.dart';

/// The values a user picked in the entry editor, echoed back after a
/// successful AniList mutation so callers can update their local state.
class AniListEntryResult {
  const AniListEntryResult({
    required this.status,
    required this.progress,
    required this.score,
  });

  final String status;
  final int progress;
  final int? score;
}

Future<AniListEntryResult?> showAniListEntryEditor(
  BuildContext context,
  AnimeMedia media, {
  String? defaultStatus,
}) async {
  if (MobileUi.enabled) {
    return showMobileEntryEditor(context, media, defaultStatus: defaultStatus);
  }
  var status = media.listStatus ?? defaultStatus ?? 'PLANNING';
  var progress = media.listProgress ?? 0;
  var score = media.listScore?.toInt() ?? 0;
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final palette = context.animePalette;
        return AlertDialog(
          title: Text(
            media.listStatus == null ? 'Add to AniList' : 'Edit AniList entry',
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(media.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 14),
                _StatusField(
                  value: status,
                  palette: palette,
                  onChanged: (value) => setState(() => status = value),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: '$progress',
                  decoration: InputDecoration(
                    labelText: media.episodes == null
                        ? 'Progress'
                        : 'Progress (${media.episodes} episodes)',
                  ),
                  keyboardType: TextInputType.number,
                  onChanged: (v) => progress = int.tryParse(v) ?? 0,
                ),
                TextFormField(
                  initialValue: score == 0 ? '' : '$score',
                  decoration: const InputDecoration(labelText: 'Score (0–10)'),
                  keyboardType: TextInputType.number,
                  onChanged: (v) => score = int.tryParse(v) ?? 0,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    ),
  );
  if (saved != true) return null;

  var resolvedProgress = progress;
  if (media.episodes != null) {
    resolvedProgress = status == 'COMPLETED'
        ? media.episodes!
        : progress.clamp(0, media.episodes!);
  }
  try {
    await aniListService.saveListEntry(
      mediaId: media.id,
      status: status,
      progress: resolvedProgress,
      score: score == 0 ? null : score,
    );
    return AniListEntryResult(
      status: status,
      progress: resolvedProgress,
      score: score == 0 ? null : score,
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('AniList update failed: $e')));
    }
    return null;
  }
}

class _StatusField extends StatelessWidget {
  const _StatusField({
    required this.value,
    required this.palette,
    required this.onChanged,
  });

  static const _entries = <String, String>{
    'CURRENT': 'Watching',
    'PLANNING': 'Planning',
    'COMPLETED': 'Completed',
    'PAUSED': 'Paused',
    'DROPPED': 'Dropped',
    'REPEATING': 'Rewatching',
  };

  final String value;
  final AnimePalette palette;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Status',
        style: TextStyle(
          color: palette.textMuted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Container(
        height: 43,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: palette.surface2,
          border: Border.all(color: palette.borderStrong),
          borderRadius: BorderRadius.circular(10),
        ),
        child: AppSelect<String>(
          value: value,
          items: [
            for (final entry in _entries.entries)
              AppSelectItem(value: entry.key, label: entry.value),
          ],
          onChanged: onChanged,
          triggerBuilder: (context, isOpen, toggle) => InkWell(
            onTap: toggle,
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _entries[value] ?? value,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: isOpen ? palette.accent : palette.textMuted,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}
