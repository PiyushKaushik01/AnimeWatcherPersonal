import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/file_dialogs.dart';
import '../services/list_import.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';

/// Pick a MAL XML / AniList CSV export, resolve it, then ask how to apply it.
///
/// [presetPath] skips the file picker so the login sheet can hand a list over
/// directly.
Future<void> showImportListFlow(
  BuildContext context, {
  String? presetPath,
}) async {
  final path =
      presetPath ??
      await pickFile(
        title: 'Import an anime list',
        filter: 'MAL XML / AniList CSV|*.xml;*.csv|All files|*.*',
      );
  if (path == null || !context.mounted) return;

  final progress = ValueNotifier<String>('Reading the file…');
  final navigator = Navigator.of(context, rootNavigator: true);
  var dialogOpen = true;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        content: SizedBox(
          width: 330,
          child: ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (context, text, _) => Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 16),
                Expanded(child: Text(text)),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() => dialogOpen = false),
  );

  ImportSummary? summary;
  String? failure;
  try {
    summary = await listImportService.importFile(
      path,
      onProgress: (status) => progress.value = status,
    );
  } on Object catch (error) {
    failure = error.toString().replaceFirst('Exception: ', '');
  }
  if (dialogOpen) navigator.pop();
  // The progress dialog fades out over a few frames, so keep the notifier
  // alive until its route has finished animating away.
  unawaited(
    Future<void>.delayed(const Duration(milliseconds: 400), progress.dispose),
  );
  if (!context.mounted) return;

  if (failure != null) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Could not read that file'),
        content: Text(failure!),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return;
  }
  if (summary == null || summary.entries.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nothing to import'),
        content: Text(
          summary == null
              ? 'No entries were found in that file.'
              : '${summary.parsed} entries were found but none could be '
                    'matched to AniList.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return;
  }

  final apply = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = context.animePalette;
      final data = summary!;
      return AlertDialog(
        title: Text('Import ${data.entries.length} titles'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${data.sourceName} · ${data.parsed} rows'
                '${data.unresolved > 0 ? ' · ${data.unresolved} not matched' : ''}',
                style: TextStyle(
                  color: p.textSecondary,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Merge keeps what you already have and takes the further '
                'progress on conflicts. Replace makes this import your whole '
                'list.',
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 12,
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Replace list'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Merge'),
          ),
        ],
      );
    },
  );
  if (apply == null || !context.mounted) return;

  final prefs = context.read<AppPreferences>();
  final imported = await prefs.importList(summary.entries, replace: !apply);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        '${apply ? 'Merged' : 'Replaced with'} $imported titles '
        'from ${summary.sourceName}.',
      ),
    ),
  );
}
