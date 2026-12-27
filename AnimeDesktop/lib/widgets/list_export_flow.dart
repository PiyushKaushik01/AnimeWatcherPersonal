import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../models/anime_media.dart';
import '../services/file_dialogs.dart';
import '../services/list_export.dart';
import '../state/app_preferences.dart';
import '../state/user_library.dart';
import '../theme/app_theme.dart';

/// Pick JSON, CSV or XML, then save the list currently shown in My List.
Future<void> showExportListFlow(BuildContext context) async {
  final prefs = context.read<AppPreferences>();
  final library = context.read<UserLibrary>();
  final entries = _merged(library.entries, prefs.myList);
  final mobile = MobileUi.enabled;

  if (entries.isEmpty) {
    await _notice(
      context,
      mobile,
      'Nothing to export',
      'Add anime to your list first, then export it as CSV, XML or JSON.',
    );
    return;
  }

  final format = mobile
      ? await _mobileFormatChoice(context, entries.length)
      : await _desktopFormatChoice(context, entries.length);
  if (format == null || !context.mounted) return;

  final date = DateTime.now().toIso8601String().substring(0, 10);
  final fileName = 'animewatcher-list-$date.${format.extension}';
  final text = listExportService.encode(entries, format);
  final saved = await saveFile(
    title: 'Export anime list',
    fileName: fileName,
    bytes: utf8.encode(text),
    filter: '${format.label} file|*.${format.extension}|All files|*.*',
    mimeType: format.mimeType,
  );
  if (saved == null || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text('Exported ${entries.length} titles as ${format.label}.'),
    ),
  );
}

List<AnimeMedia> _merged(List<AnimeMedia> remote, List<AnimeMedia> local) {
  if (local.isEmpty) return List.of(remote);
  final ids = {for (final item in remote) item.id};
  return [
    ...remote,
    for (final item in local)
      if (!ids.contains(item.id)) item,
  ];
}

Future<ListExportFormat?> _mobileFormatChoice(
  BuildContext context,
  int count,
) {
  return showMobileSheet<ListExportFormat>(
    context,
    builder: (sheetContext) {
      final p = context.animePalette;
      return MobileSheetShell(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Export $count titles',
              style: TextStyle(
                color: p.text,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Choose a file format. Everything is written from this device.',
              style: TextStyle(
                color: p.textSecondary,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            for (final format in ListExportFormat.values) ...[
              _formatTile(
                context,
                format,
                filled: format == ListExportFormat.json,
                onTap: () => Navigator.pop(sheetContext, format),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
    },
  );
}

Future<ListExportFormat?> _desktopFormatChoice(
  BuildContext context,
  int count,
) {
  return showDialog<ListExportFormat>(
    context: context,
    builder: (dialogContext) {
      final p = context.animePalette;
      return AlertDialog(
        title: Text('Export $count titles'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose a file format. Everything is written from this device.',
                style: TextStyle(
                  color: p.textSecondary,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 14),
              for (final format in ListExportFormat.values) ...[
                _formatTile(
                  context,
                  format,
                  filled: format == ListExportFormat.json,
                  onTap: () => Navigator.pop(dialogContext, format),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      );
    },
  );
}

Widget _formatTile(
  BuildContext context,
  ListExportFormat format, {
  required bool filled,
  required VoidCallback onTap,
}) {
  final p = context.animePalette;
  final content = Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: filled ? p.accent : p.surface2,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            format.extension.toUpperCase(),
            style: TextStyle(
              color: filled ? Colors.white : p.textSecondary,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                format.label,
                style: TextStyle(
                  color: p.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                format.description,
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 11.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded, size: 18, color: p.textMuted),
      ],
    ),
  );
  return Material(
    color: p.surface2,
    borderRadius: BorderRadius.circular(13),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(13),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: filled ? p.accent : p.borderStrong),
        ),
        child: content,
      ),
    ),
  );
}

Future<void> _notice(
  BuildContext context,
  bool mobile,
  String title,
  String text,
) async {
  if (mobile) {
    await showMobileSheet<void>(
      context,
      builder: (sheetContext) {
        final p = context.animePalette;
        return MobileSheetShell(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: p.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                text,
                style: TextStyle(
                  color: p.textSecondary,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
