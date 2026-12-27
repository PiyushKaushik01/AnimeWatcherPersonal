import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/file_dialogs.dart';
import '../services/list_import.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';
import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';

/// Pick a MAL XML / AniList CSV / AnimeWatcher export, resolve it, then ask
/// how to apply it.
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
        filter:
            'MAL XML / AniList CSV / JSON|*.xml;*.csv;*.json|All files|*.*',
      );
  if (path == null || !context.mounted) return;
  final mobile = MobileUi.enabled;

  final progress = ValueNotifier<String>('Reading the file…');
  final navigator = Navigator.of(context, rootNavigator: true);
  var dialogOpen = true;
  Future<void> showProgress() {
    if (mobile) {
      return showMobileSheet<void>(
        context,
        dismissible: false,
        builder: (sheetContext) => MobileSheetShell(
          padding: const EdgeInsets.fromLTRB(22, 10, 22, 26),
          child: ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (context, text, _) => Row(
              children: [
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 16),
                Expanded(child: Text(text)),
              ],
            ),
          ),
        ),
      );
    }
    return showDialog<void>(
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
    );
  }

  unawaited(showProgress().whenComplete(() => dialogOpen = false));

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
  // The progress sheet fades out over a few frames, so keep the notifier
  // alive until its route has finished animating away.
  unawaited(
    Future<void>.delayed(const Duration(milliseconds: 400), progress.dispose),
  );
  if (!context.mounted) return;

  if (failure != null) {
    await _notice(context, mobile, 'Could not read that file', failure);
    return;
  }
  if (summary == null || summary.entries.isEmpty) {
    await _notice(
      context,
      mobile,
      'Nothing to import',
      summary == null
          ? 'No entries were found in that file.'
          : '${summary.parsed} entries were found but none could be '
                'matched to AniList.',
    );
    return;
  }

  final apply = mobile
      ? await _mobileApplyChoice(context, summary)
      : await _desktopApplyChoice(context, summary);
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

Future<bool?> _mobileApplyChoice(BuildContext context, ImportSummary data) {
  String summaryText() =>
      '${data.sourceName} · ${data.parsed} rows'
      '${data.unresolved > 0 ? ' · ${data.unresolved} not matched' : ''}';

  return showMobileSheet<bool>(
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
              'Import ${data.entries.length} titles',
              style: TextStyle(
                color: p.text,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              summaryText(),
              style: TextStyle(
                color: p.textSecondary,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Merge keeps what you already have and takes the further '
              'progress on conflicts. Replace makes this import your '
              'whole list.',
              style: TextStyle(
                color: p.textMuted,
                fontSize: 12.5,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: () => Navigator.pop(sheetContext, true),
                child: const Text('Merge with my list'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 50,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(sheetContext, false),
                child: const Text('Replace list'),
              ),
            ),
            const SizedBox(height: 6),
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

Future<bool?> _desktopApplyChoice(BuildContext context, ImportSummary data) {
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = context.animePalette;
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
}
