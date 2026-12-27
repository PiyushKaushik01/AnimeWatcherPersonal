import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/sheets/mobile_profile_dialogs.dart';
import '../models/profile.dart';
import '../services/file_dialogs.dart';
import '../services/profile_store.dart';
import '../state/app_preferences.dart';
import '../state/user_library.dart';
import '../theme/app_theme.dart';
import 'list_export_flow.dart';
import 'list_import_flow.dart';
import 'login_sheet.dart';
import 'profile_avatar.dart';

export 'list_export_flow.dart';
export 'list_import_flow.dart';

/// The sidebar identity chip. Signed out it is the way in; signed in it shows
/// the profile picture and name and opens the profile menu.
class ProfileMenuButton extends StatefulWidget {
  const ProfileMenuButton({
    required this.expanded,
    required this.palette,
    this.router,
    super.key,
  });

  final bool expanded;
  final AnimePalette palette;

  /// The shell sits above the Navigator, so dialogs and menu routes have to be
  /// opened through the router's navigator instead of this widget's context.
  final GoRouter? router;

  @override
  State<ProfileMenuButton> createState() => _ProfileMenuButtonState();
}

class _ProfileMenuButtonState extends State<ProfileMenuButton> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ProfileStore.instance,
    builder: (context, _) => _buildChip(context),
  );

  Widget _buildChip(BuildContext context) {
    final store = ProfileStore.instance;
    final profile = store.active;
    final p = widget.palette;
    final expanded = widget.expanded;
    // Any overlay (dialog, menu route) must be anchored inside the Navigator,
    // not on the sidebar's own context.
    final host =
        widget.router?.routerDelegate.navigatorKey.currentContext ?? context;

    if (profile == null) {
      return Tooltip(
        message: 'Log in',
        waitDuration: const Duration(milliseconds: 500),
        child: _chip(
          palette: p,
          expanded: expanded,
          onTap: () => showLoginSheet(host),
          child: Row(
            mainAxisAlignment: expanded
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              const ProfileAvatar(profile: null, size: 30, selected: false),
              if (expanded) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Log in',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'AniList or local',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 9.5,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.login_rounded, size: 14, color: p.textMuted),
              ],
            ],
          ),
        ),
      );
    }

    return MenuAnchor(
      style: _menuStyle(p),
      alignmentOffset: const Offset(0, 8),
      menuChildren: [
        _item(
          context,
          p,
          icon: Icons.edit_outlined,
          label: 'Edit profile',
          onPressed: () => showProfileEditor(host, profile),
        ),
        if (store.profiles.length > 1)
          _item(
            context,
            p,
            icon: Icons.switch_account_outlined,
            label: 'Switch profile',
            onPressed: () => showProfileSwitcher(host),
          ),
        _item(
          context,
          p,
          icon: Icons.upload_file_rounded,
          label: 'Import list (XML / CSV / JSON)',
          onPressed: () => showImportListFlow(host),
        ),
        _item(
          context,
          p,
          icon: Icons.download_rounded,
          label: 'Export list (CSV / XML / JSON)',
          onPressed: () => showExportListFlow(host),
        ),
        if (!profile.isAniList)
          _item(
            context,
            p,
            icon: Icons.link_rounded,
            label: 'Connect AniList',
            onPressed: () => linkAniListToProfile(host, profile),
          ),
        const Divider(height: 9),
        _item(
          context,
          p,
          icon: Icons.logout_rounded,
          label: 'Sign out',
          onPressed: () => signOut(host),
        ),
        _item(
          context,
          p,
          icon: Icons.person_remove_outlined,
          label: 'Remove from this PC',
          onPressed: () => _removeProfile(host, profile),
        ),
      ],
      builder: (context, controller, child) => _chip(
        palette: p,
        expanded: expanded,
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        child: Row(
          mainAxisAlignment: expanded
              ? MainAxisAlignment.start
              : MainAxisAlignment.center,
          children: [
            ProfileAvatar(
              profile: profile,
              size: 30,
              palette: p,
              selected: true,
            ),
            if (expanded) ...[
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      profile.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textMuted,
                        fontSize: 9.5,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.unfold_more_rounded,
                size: 14,
                color: controller.isOpen ? p.accent : p.textMuted,
              ),
            ],
          ],
        ),
      ),
    );
  }

  static Widget _chip({
    required AnimePalette palette,
    required bool expanded,
    required VoidCallback onTap,
    required Widget child,
  }) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(9),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      hoverColor: palette.text.withValues(alpha: 0.055),
      child: Container(
        height: 46,
        padding: EdgeInsets.symmetric(horizontal: expanded ? 8 : 0),
        decoration: BoxDecoration(
          border: Border.all(color: palette.border),
          borderRadius: BorderRadius.circular(9),
        ),
        child: child,
      ),
    ),
  );
}

MenuStyle _menuStyle(AnimePalette p) => MenuStyle(
  backgroundColor: WidgetStatePropertyAll(p.surface1),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: const WidgetStatePropertyAll(Color(0x66000000)),
  elevation: const WidgetStatePropertyAll(14),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(vertical: 6, horizontal: 6),
  ),
  minimumSize: const WidgetStatePropertyAll(Size(232, 0)),
  maximumSize: const WidgetStatePropertyAll(Size(280, 460)),
  side: WidgetStatePropertyAll(BorderSide(color: p.borderStrong)),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  ),
);

Widget _item(
  BuildContext context,
  AnimePalette palette, {
  required IconData icon,
  required String label,
  required VoidCallback onPressed,
}) => MenuItemButton(
  onPressed: onPressed,
  style: ButtonStyle(
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    ),
    minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused) ||
          states.contains(WidgetState.pressed)) {
        return palette.accentSoft;
      }
      return Colors.transparent;
    }),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  ),
  leadingIcon: Icon(icon, size: 16, color: palette.textMuted),
  child: Text(
    label,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: palette.textSecondary,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
    ),
  ),
);

/* =========================================================
   ACTIONS
========================================================= */

Future<void> signOut(BuildContext context) async {
  final prefs = context.read<AppPreferences>();
  final library = context.read<UserLibrary>();
  await prefs.clearAniListSession();
  library.clear();
  await ProfileStore.instance.setActive(null);
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('Signed out.')));
}

/// Makes [profile] the active account, restoring its AniList token when it has
/// one. A profile whose token is gone is handed to the login sheet instead.
Future<void> activateProfile(BuildContext context, AppProfile profile) async {
  final prefs = context.read<AppPreferences>();
  final library = context.read<UserLibrary>();
  if (profile.isAniList) {
    final id = profile.anilistUserId;
    final restored = id != null
        ? await prefs.restoreAniListSession(userId: id, user: profile.name)
        : false;
    if (!restored) {
      if (!context.mounted) return;
      await linkAniListToProfile(context, profile);
      return;
    }
    await ProfileStore.instance.setActive(profile.id);
    library.clear();
    await library.ensureLoaded(force: true).catchError((_) {});
    return;
  }
  await prefs.clearAniListSession();
  await ProfileStore.instance.setActive(profile.id);
  library.clear();
}

/* =========================================================
   DIALOGS
========================================================= */

Future<void> showProfileEditor(
  BuildContext context, [
  AppProfile? profile,
]) async {
  if (MobileUi.enabled) {
    await showMobileProfileEditor(context, profile);
    return;
  }
  final store = ProfileStore.instance;
  final name = TextEditingController(text: profile?.name ?? '');
  String? pickedAvatar;
  var saving = false;

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final p = context.animePalette;
        return AlertDialog(
          title: Text(profile == null ? 'Create a profile' : 'Edit profile'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ProfileAvatar(
                      profile: profile,
                      size: 58,
                      palette: p,
                      selected: true,
                    ),
                    const SizedBox(width: 16),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final file = await pickFile(
                          title: 'Choose a profile picture',
                          filter: 'Images|*.png;*.jpg;*.jpeg;*.webp;*.bmp',
                        );
                        if (file != null) setState(() => pickedAvatar = file);
                      },
                      icon: const Icon(Icons.image_outlined, size: 17),
                      label: Text(
                        pickedAvatar == null ? 'Change picture' : 'Picture set',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: 'Display name',
                    counterText: '',
                  ),
                  onSubmitted: (_) => Navigator.pop(dialogContext, true),
                ),
                const SizedBox(height: 6),
                Text(
                  profile?.isAniList == true
                      ? 'Your AniList picture is used unless you choose one.'
                      : 'The name and picture are saved on this device with '
                            'this account.',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11.5,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () {
                      setState(() => saving = true);
                      Navigator.pop(dialogContext, true);
                    },
              child: Text(profile == null ? 'Create profile' : 'Save'),
            ),
          ],
        );
      },
    ),
  );

  final value = name.text.trim();
  // The dialog's exit animation still paints the field, so the controller can
  // only be released once the route is gone.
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

Future<void> showProfileSwitcher(BuildContext context) async {
  if (MobileUi.enabled) {
    await showMobileProfileSwitcher(context);
    return;
  }
  final store = ProfileStore.instance;
  var addRequested = false;
  final picked = await showDialog<AppProfile>(
    context: context,
    builder: (dialogContext) {
      final p = context.animePalette;
      final active = store.active;
      return AlertDialog(
        title: const Text('Switch profile'),
        content: SizedBox(
          width: 390,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final profile in store.profiles)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  leading: ProfileAvatar(
                    profile: profile,
                    size: 38,
                    palette: p,
                    selected: profile.id == active?.id,
                  ),
                  title: Text(profile.name),
                  subtitle: Text(
                    profile.label,
                    style: TextStyle(color: p.textMuted, fontSize: 11.5),
                  ),
                  trailing: profile.id == active?.id
                      ? Icon(Icons.check_rounded, color: p.accent, size: 18)
                      : null,
                  onTap: () => Navigator.pop(dialogContext, profile),
                ),
              const Divider(height: 18),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                leading: Icon(Icons.person_add_alt_rounded, color: p.accent),
                title: const Text('Add an account'),
                onTap: () {
                  addRequested = true;
                  Navigator.pop(dialogContext);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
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

Future<void> _removeProfile(BuildContext context, AppProfile profile) async {
  if (MobileUi.enabled) {
    final prefs = context.read<AppPreferences>();
    final wasActive = ProfileStore.instance.active?.id == profile.id;
    final confirmed = await showMobileRemoveProfileConfirm(context, profile);
    if (!confirmed || !context.mounted) return;
    if (wasActive && profile.isAniList && profile.anilistUserId != null) {
      await prefs.unlinkAniList(userId: profile.anilistUserId);
    }
    await ProfileStore.instance.remove(profile.id);
    return;
  }
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Remove this profile?'),
      content: Text(
        profile.isAniList
            ? '${profile.name} is removed from this device and its saved '
                  'AniList sign-in is forgotten. Your AniList account itself '
                  'is not changed.'
            : '${profile.name} is removed from this device. The name and '
                  'picture saved here are forgotten.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  if (!context.mounted) return;
  final prefs = context.read<AppPreferences>();
  final wasActive = ProfileStore.instance.active?.id == profile.id;
  if (wasActive && profile.isAniList && profile.anilistUserId != null) {
    await prefs.unlinkAniList(userId: profile.anilistUserId);
  }
  await ProfileStore.instance.remove(profile.id);
}
