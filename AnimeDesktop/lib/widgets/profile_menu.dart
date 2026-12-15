import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/profile.dart';
import '../services/anilist_auth.dart';
import '../services/file_dialogs.dart';
import '../services/list_import.dart';
import '../services/profile_store.dart';
import '../state/app_preferences.dart';
import '../state/user_library.dart';
import '../theme/app_theme.dart';
import 'profile_avatar.dart';

/// The sidebar identity chip. Signed out it offers a way in; signed in it
/// shows the profile picture and name and opens the profile menu.
class ProfileMenuButton extends StatefulWidget {
  const ProfileMenuButton({
    required this.expanded,
    required this.palette,
    super.key,
  });

  final bool expanded;
  final AnimePalette palette;

  @override
  State<ProfileMenuButton> createState() => _ProfileMenuButtonState();
}

class _ProfileMenuButtonState extends State<ProfileMenuButton> {
  Future<void> _run(Future<void> Function() action) async {
    await action();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ProfileStore.instance,
    builder: (context, _) => _buildChip(context),
  );

  Widget _buildChip(BuildContext context) {
    final store = ProfileStore.instance;
    final profile = store.active;
    final linked = context.watch<AppPreferences>().anilistUser != null;
    final p = widget.palette;
    final expanded = widget.expanded;

    return MenuAnchor(
      style: _menuStyle(p),
      alignmentOffset: const Offset(0, 8),
      menuChildren: [
        if (profile == null) ...[
          _item(
            context,
            p,
            icon: Icons.login_rounded,
            label: 'Sign in with AniList',
            onPressed: () => _run(() => showAniListLink(context)),
          ),
          _item(
            context,
            p,
            icon: Icons.person_add_alt_rounded,
            label: 'Create local profile',
            onPressed: () => _run(() => showProfileEditor(context)),
          ),
          _item(
            context,
            p,
            icon: Icons.upload_file_rounded,
            label: 'Import list (XML / CSV)',
            onPressed: () => _run(() => showImportListFlow(context)),
          ),
        ] else ...[
          _item(
            context,
            p,
            icon: Icons.edit_outlined,
            label: 'Edit profile',
            onPressed: () => _run(() => showProfileEditor(context, profile)),
          ),
          if (store.profiles.length > 1)
            _item(
              context,
              p,
              icon: Icons.switch_account_outlined,
              label: 'Switch profile',
              onPressed: () => _run(() => showProfileSwitcher(context)),
            ),
          _item(
            context,
            p,
            icon: Icons.upload_file_rounded,
            label: 'Import list (XML / CSV)',
            onPressed: () => _run(() => showImportListFlow(context)),
          ),
          _item(
            context,
            p,
            icon: Icons.groups_outlined,
            label: 'Watch party',
            onPressed: () => context.go('/party'),
          ),
          const Divider(height: 9),
          if (linked)
            _item(
              context,
              p,
              icon: Icons.logout_rounded,
              label: 'Sign out of AniList',
              onPressed: () => _run(() => _signOutAniList(context, profile)),
            )
          else
            _item(
              context,
              p,
              icon: Icons.login_rounded,
              label: 'Connect AniList',
              onPressed: () => _run(() => showAniListLink(context)),
            ),
          if (!profile.isAniList)
            _item(
              context,
              p,
              icon: Icons.person_remove_outlined,
              label: 'Remove this profile',
              onPressed: () => _run(() => _removeProfile(context, profile)),
            ),
        ],
      ],
      builder: (context, controller, child) => Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          borderRadius: BorderRadius.circular(9),
          hoverColor: p.text.withValues(alpha: 0.055),
          child: Container(
            height: 46,
            padding: EdgeInsets.symmetric(horizontal: expanded ? 8 : 0),
            decoration: BoxDecoration(
              border: Border.all(color: p.border),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisAlignment: expanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                ProfileAvatar(
                  profile: profile,
                  size: 30,
                  palette: p,
                  selected: profile != null,
                ),
                if (expanded) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile?.name ?? 'Log in',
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
                          profile?.label ??
                              (linked ? 'AniList linked' : 'No profile yet'),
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
        ),
      ),
    );
  }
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
  maximumSize: const WidgetStatePropertyAll(Size(280, 420)),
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
   DIALOGS
========================================================= */

Future<void> showProfileEditor(
  BuildContext context, [
  AppProfile? profile,
]) async {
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
                      : 'A local profile is stored on this PC only.',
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
  name.dispose();
  if (saved != true) return;
  if (profile == null) {
    await store.createLocal(
      value.isEmpty ? 'My profile' : value,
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
  final store = ProfileStore.instance;
  await showDialog<void>(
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
                  onTap: () {
                    store.setActive(profile.id);
                    Navigator.pop(dialogContext);
                  },
                ),
              const Divider(height: 18),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                leading: Icon(Icons.person_add_alt_rounded, color: p.accent),
                title: const Text('New profile'),
                onTap: () {
                  Navigator.pop(dialogContext);
                  showProfileEditor(context);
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
}

Future<void> showAniListLink(BuildContext context) async {
  final prefs = context.read<AppPreferences>();
  final store = ProfileStore.instance;
  final library = context.read<UserLibrary>();
  final client = TextEditingController(text: prefs.anilistClientId);
  final secret = TextEditingController(text: prefs.anilistClientSecret);
  var busy = false;
  String? status;
  var linked = false;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final p = context.animePalette;
        final ready =
            prefs.anilistClientId.isNotEmpty &&
            prefs.anilistClientSecret.isNotEmpty;
        Future<void> authorize() async {
          final id = client.text.trim();
          final key = secret.text.trim();
          if (id.isEmpty || key.isEmpty) {
            setState(
              () => status = 'Enter your AniList app client ID and secret.',
            );
            return;
          }
          setState(() {
            busy = true;
            status = 'Opening AniList in your browser…';
          });
          try {
            await prefs.saveAniListClientId(id);
            await prefs.saveAniListClientSecret(key);
            final session = await aniListAuthService.authorize(
              clientId: id,
              clientSecret: key,
              onProgress: (message) {
                if (dialogContext.mounted) {
                  setState(() => status = message);
                }
              },
            );
            await prefs.saveAniListAuth(
              clientId: id,
              token: session.token,
              user: session.viewer.name,
            );
            await store.signInAniList(session.viewer);
            library.clear();
            if (dialogContext.mounted) {
              setState(() {
                busy = false;
                linked = true;
                status = 'Connected as ${session.viewer.name}.';
              });
              Navigator.pop(dialogContext);
            }
          } on Object catch (error) {
            if (dialogContext.mounted) {
              setState(() {
                busy = false;
                status = error.toString().replaceFirst('Exception: ', '');
              });
            }
          }
        }

        return AlertDialog(
          title: const Text('Link AniList'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AniList asks you to authorise this app, exactly like the '
                  'website does. Your list and profile name then sync here.',
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 12.5,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: client,
                  decoration: InputDecoration(
                    labelText: 'AniList app client ID',
                    hintText: ready ? 'Saved' : '1234',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: secret,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'AniList app client secret',
                    hintText: ready ? 'Saved' : '••••••••',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Register ${AniListAuthService.redirect} as the redirect URL '
                  'of your AniList app. The secret stays on this PC.',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11.5,
                    height: 1.5,
                  ),
                ),
                if (status != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    status!,
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: busy ? null : authorize,
              icon: busy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.open_in_browser, size: 17),
              label: Text(
                busy ? 'Waiting for AniList…' : 'Authorise in browser',
              ),
            ),
          ],
        );
      },
    ),
  );

  client.dispose();
  secret.dispose();
  if (linked && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('AniList linked as ${prefs.anilistUser}.')),
    );
  }
}

Future<void> _signOutAniList(BuildContext context, AppProfile profile) async {
  final prefs = context.read<AppPreferences>();
  final library = context.read<UserLibrary>();
  await prefs.unlinkAniList();
  library.clear();
  await ProfileStore.instance.demoteToLocal(profile.id);
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('AniList disconnected.')));
  }
}

Future<void> _removeProfile(BuildContext context, AppProfile profile) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Remove this profile?'),
      content: Text(
        '${profile.name} is removed from this PC. Your anime list stays.',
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
  if (confirmed == true) {
    await ProfileStore.instance.remove(profile.id);
  }
}

/// Pick a MAL XML / AniList CSV export, resolve it, then ask how to apply it.
Future<void> showImportListFlow(BuildContext context) async {
  final path = await pickFile(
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
  progress.dispose();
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
