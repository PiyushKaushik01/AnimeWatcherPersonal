import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/profile.dart';
import '../../services/file_dialogs.dart';
import '../../services/profile_store.dart';
import '../../state/app_preferences.dart';
import '../../theme/app_theme.dart';
import '../../widgets/login_sheet.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/profile_menu.dart';
import '../widgets/mobile_sheet.dart';

/// Touch version of the shared profile editor (`showProfileEditor`).
Future<void> showMobileProfileEditor(
  BuildContext context, [
  AppProfile? profile,
]) async {
  final store = ProfileStore.instance;
  final name = TextEditingController(text: profile?.name ?? '');
  String? pickedAvatar;
  var saving = false;

  final saved = await showMobileSheet<bool>(
    context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setState) {
        final p = context.animePalette;
        return MobileSheetShell(
          padding: const EdgeInsets.only(bottom: 20),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 0, right: 0, bottom: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          profile == null ? 'Create a profile' : 'Edit profile',
                          style: TextStyle(
                            color: p.text,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: saving
                            ? null
                            : () => Navigator.pop(sheetContext),
                        tooltip: 'Close',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        style: IconButton.styleFrom(
                          foregroundColor: p.textSecondary,
                          backgroundColor: p.surface2,
                          minimumSize: const Size(44, 44),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    ProfileAvatar(
                      profile: pickedAvatar == null
                          ? profile
                          : AppProfile(
                              id: profile?.id ?? 'draft',
                              name: name.text.trim(),
                              avatarPath: pickedAvatar!,
                            ),
                      size: 64,
                      palette: p,
                      selected: true,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final file = await pickFile(
                            title: 'Choose a profile picture',
                            filter: 'Images|*.png;*.jpg;*.jpeg;*.webp;*.bmp',
                          );
                          if (file != null) setState(() => pickedAvatar = file);
                        },
                        icon: const Icon(Icons.image_outlined, size: 18),
                        label: Text(
                          pickedAvatar == null
                              ? 'Change picture'
                              : 'Picture selected',
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: name,
                  maxLength: 32,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Display name',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (!saving) {
                      setState(() => saving = true);
                      Navigator.pop(sheetContext, true);
                    }
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  profile?.isAniList == true
                      ? 'Your AniList picture is used unless you choose one.'
                      : 'The name and picture are saved on this device with '
                            'this account.',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  height: 50,
                  child: FilledButton(
                    onPressed: saving
                        ? null
                        : () {
                            setState(() => saving = true);
                            Navigator.pop(sheetContext, true);
                          },
                    child: Text(profile == null ? 'Create profile' : 'Save'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  final value = name.text.trim();
  unawaited(
    Future<void>.delayed(const Duration(milliseconds: 400), name.dispose),
  );
  if (saved != true) return;
  if (profile == null) {
    if (value.isEmpty) return;
    await store.signInLocal(
      value,
      displayName: value,
      avatarSourcePath: pickedAvatar,
    );
  } else {
    await store.updateProfile(profile.id, name: value);
    if (pickedAvatar != null) {
      await store.setAvatarFromFile(profile.id, pickedAvatar!);
    }
  }
}

/// Touch version of the shared profile switcher (`showProfileSwitcher`).
Future<void> showMobileProfileSwitcher(BuildContext context) async {
  final store = ProfileStore.instance;
  var addRequested = false;
  final picked = await showMobileSheet<AppProfile>(
    context,
    builder: (sheetContext) {
      final p = context.animePalette;
      final active = store.active;
      return MobileSheetShell(
        padding: const EdgeInsets.only(bottom: 14),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MobileSheetHeader(
                title: 'Switch profile',
                onClose: () => Navigator.pop(sheetContext),
              ),
              for (final profile in store.profiles)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  minVerticalPadding: 10,
                  leading: ProfileAvatar(
                    profile: profile,
                    size: 42,
                    palette: p,
                    selected: profile.id == active?.id,
                  ),
                  title: Text(profile.name),
                  subtitle: Text(
                    profile.label,
                    style: TextStyle(color: p.textMuted, fontSize: 12),
                  ),
                  trailing: profile.id == active?.id
                      ? Icon(Icons.check_rounded, color: p.accent, size: 20)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, profile),
                ),
              Divider(color: p.border, height: 18, indent: 20, endIndent: 20),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                minVerticalPadding: 10,
                leading: Icon(Icons.person_add_alt_rounded, color: p.accent),
                title: const Text('Add an account'),
                onTap: () {
                  addRequested = true;
                  Navigator.pop(sheetContext);
                },
              ),
            ],
          ),
        ),
      );
    },
  );
  if (!context.mounted) return;
  if (picked != null) {
    await activateProfile(context, picked);
  } else if (addRequested) {
    await showLoginSheet(context);
  }
}

/// Touch confirmation for removing a local profile.
Future<bool> showMobileRemoveProfileConfirm(
  BuildContext context,
  AppProfile profile,
) async {
  final confirmed = await showMobileSheet<bool>(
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
              'Remove ${profile.name}?',
              style: TextStyle(
                color: p.text,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              profile.isAniList
                  ? '${profile.name} is removed from this device and its '
                        'saved AniList sign-in is forgotten. Your AniList '
                        'account itself is not changed.'
                  : '${profile.name} is removed from this device. The name '
                        'and picture saved here are forgotten.',
              style: TextStyle(
                color: p.textSecondary,
                fontSize: 13,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 50,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheetContext, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheetContext, true),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.danger,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Remove'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
  return confirmed == true;
}

/// Used by [showMobileProfileSwitcher] callers that also want the shared
/// active-account cleanup after a removal.
Future<void> removeMobileProfile(
  BuildContext context,
  AppProfile profile,
) async {
  final confirmed = await showMobileRemoveProfileConfirm(context, profile);
  if (!confirmed || !context.mounted) return;
  final prefs = context.read<AppPreferences>();
  final wasActive = ProfileStore.instance.active?.id == profile.id;
  if (wasActive && profile.isAniList && profile.anilistUserId != null) {
    await prefs.unlinkAniList(userId: profile.anilistUserId);
  }
  await ProfileStore.instance.remove(profile.id);
}
