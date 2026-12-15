import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/profile.dart';
import '../services/profile_store.dart';
import '../theme/app_theme.dart';

/// Avatar for a profile: a local file, the AniList picture, or initials when
/// neither exists. One widget so the sidebar, dialogs and party all match.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    required this.profile,
    this.size = 30,
    this.palette,
    this.selected = false,
    super.key,
  });

  final AppProfile? profile;
  final double size;
  final AnimePalette? palette;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = palette ?? context.animePalette;
    final avatar = profile;
    final file = avatar == null
        ? null
        : ProfileStore.instance.avatarFile(avatar);
    Widget content;
    if (file != null) {
      content = Image.file(
        file,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _initials(p, avatar!),
      );
    } else if (avatar != null && avatar.avatarUrl.isNotEmpty) {
      content = Image.network(
        avatar.avatarUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _initials(p, avatar),
      );
    } else if (avatar != null) {
      content = _initials(p, avatar);
    } else {
      content = Center(
        child: Icon(
          Icons.person_outline_rounded,
          size: size * 0.5,
          color: p.textMuted,
        ),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.surface2,
        border: Border.all(
          color: selected ? p.accent : p.borderStrong,
          width: selected ? 1.6 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _initials(AnimePalette p, AppProfile avatar) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [p.accent.withValues(alpha: 0.85), p.accentStrong],
      ),
    ),
    child: Center(
      child: Text(
        avatar.initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.38,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    ),
  );
}

/// Small helper so widgets can show a profile picture from a path without
/// caring whether the file still exists.
bool avatarFileExists(AppProfile profile) {
  if (profile.avatarPath.isEmpty) return false;
  return File(profile.avatarPath).existsSync();
}
