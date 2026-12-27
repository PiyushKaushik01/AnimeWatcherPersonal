import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/profile_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/login_sheet.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/profile_menu.dart';

/// Touch-sized account sheet opened from the Home avatar and tablet rail.
Future<void> showMobileProfileSheet(BuildContext pageContext) async {
  await showModalBottomSheet<void>(
    context: pageContext,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xB3000000),
    builder: (sheetContext) => _MobileProfileSheet(pageContext: pageContext),
  );
}

void _afterSheet(VoidCallback action) {
  Future<void>.delayed(const Duration(milliseconds: 220), action);
}

class _MobileProfileSheet extends StatelessWidget {
  const _MobileProfileSheet({required this.pageContext});

  final BuildContext pageContext;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final store = ProfileStore.instance;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: p.glassBorder)),
      ),
      padding: EdgeInsets.fromLTRB(16, 10, 16, bottom + 18),
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final profile = store.active;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: p.textMuted.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              if (profile == null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your profile',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Sign in with AniList to sync your list, or use a '
                        'local profile on this device.',
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                _SheetAction(
                  icon: Icons.login_rounded,
                  label: 'Log in or create a profile',
                  primary: true,
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => showLoginSheet(pageContext));
                  },
                ),
                const SizedBox(height: 8),
                _SheetAction(
                  icon: Icons.upload_file_rounded,
                  label: 'Import list (XML / CSV / JSON)',
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => showImportListFlow(pageContext));
                  },
                ),
                _SheetAction(
                  icon: Icons.download_rounded,
                  label: 'Export list (CSV / XML / JSON)',
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => showExportListFlow(pageContext));
                  },
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
                  child: Row(
                    children: [
                      ProfileAvatar(
                        profile: profile,
                        size: 54,
                        palette: p,
                        selected: true,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.text,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              profile.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                _SheetAction(
                  icon: Icons.edit_outlined,
                  label: 'Edit profile',
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => showProfileEditor(pageContext, profile));
                  },
                ),
                if (store.profiles.length > 1)
                  _SheetAction(
                    icon: Icons.switch_account_outlined,
                    label: 'Switch profile',
                    onTap: () {
                      Navigator.pop(context);
                      _afterSheet(() => showProfileSwitcher(pageContext));
                    },
                  ),
                if (!profile.isAniList)
                  _SheetAction(
                    icon: Icons.link_rounded,
                    label: 'Connect AniList',
                    onTap: () {
                      Navigator.pop(context);
                      _afterSheet(() => linkAniListToProfile(pageContext, profile));
                    },
                  ),
                _SheetAction(
                  icon: Icons.upload_file_rounded,
                  label: 'Import list (XML / CSV / JSON)',
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => showImportListFlow(pageContext));
                  },
                ),
                _SheetAction(
                  icon: Icons.download_rounded,
                  label: 'Export list (CSV / XML / JSON)',
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => showExportListFlow(pageContext));
                  },
                ),
                _SheetAction(
                  icon: Icons.settings_outlined,
                  label: 'Settings',
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => pageContext.push('/settings'));
                  },
                ),
                const SizedBox(height: 4),
                _SheetAction(
                  icon: Icons.logout_rounded,
                  label: 'Sign out',
                  danger: true,
                  onTap: () {
                    Navigator.pop(context);
                    _afterSheet(() => signOut(pageContext));
                  },
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: primary ? p.accent : p.surface2,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: primary ? Colors.transparent : p.borderStrong,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: primary
                      ? Theme.of(context).colorScheme.onPrimary
                      : danger
                      ? p.danger
                      : p.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: primary
                          ? Theme.of(context).colorScheme.onPrimary
                          : danger
                          ? p.danger
                          : p.text,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!primary)
                  Icon(Icons.chevron_right_rounded, size: 18, color: p.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
