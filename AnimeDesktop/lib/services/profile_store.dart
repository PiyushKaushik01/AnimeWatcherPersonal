import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/profile.dart';
import 'anilist_service.dart';
import 'supabase_client.dart';

/// Local profile bookkeeping plus the backend mirror of local accounts.
///
/// A local account is identified by a username instead of a random id, so the
/// same name entered on another install restores the display name and picture
/// from Supabase. An AniList profile is created only after AniList itself
/// approved the sign-in.
class ProfileStore extends ChangeNotifier {
  ProfileStore._();

  static final ProfileStore instance = ProfileStore._();

  final SupabaseClient _remote = SupabaseClient();

  List<AppProfile> _profiles = const [];
  String? _activeId;
  bool _loaded = false;

  List<AppProfile> get profiles => List.unmodifiable(_profiles);
  bool get loaded => _loaded;
  bool get hasProfiles => _profiles.isNotEmpty;
  bool get canSync => _remote.configured;

  AppProfile? get active {
    if (_activeId == null) return null;
    for (final profile in _profiles) {
      if (profile.id == _activeId) return profile;
    }
    return null;
  }

  AppProfile? byId(String id) {
    for (final profile in _profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  Future<void> load() async {
    var dirty = false;
    try {
      final file = _file();
      if (await file.exists()) {
        final values =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final stored = (values['profiles'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AppProfile.fromJson)
            .where((profile) => profile.id.isNotEmpty)
            .toList();
        _profiles = [
          for (final profile in stored)
            _normalise(profile, onMigrate: () => dirty = true),
        ];
        _activeId = values['activeId'] as String?;
        if (active == null && _activeId != null) _activeId = null;
      }
    } on Object {
      _profiles = const [];
      _activeId = null;
    }
    _loaded = true;
    notifyListeners();
    if (dirty) await _save();
  }

  /// Looks up a local account by its username on the backend.
  ///
  /// Returns null when the account does not exist or the backend is
  /// unreachable; the caller can still create the account locally.
  Future<AppProfile?> findAccount(String username) async {
    final key = cleanUsername(username);
    if (key.isEmpty || !_remote.configured) return null;
    try {
      final rows = await _remote.select(
        'app_profiles',
        query: {
          'select': 'username,display_name,avatar_url,anilist_id',
          'username': 'eq.$key',
          'limit': '1',
        },
      );
      if (rows.isEmpty) return null;
      return _fromRow(rows.first);
    } on Object {
      return null;
    }
  }

  /// Signs in (or creates) a local account and makes it the active profile.
  ///
  /// Re-entering an existing username restores the display name and picture
  /// that were stored on the backend.
  Future<AppProfile> signInLocal(
    String username, {
    String? displayName,
    String? avatarSourcePath,
  }) async {
    final key = cleanUsername(username);
    if (key.isEmpty) throw Exception('Choose a username first.');
    final name = (displayName ?? '').trim();

    var profile = _findByUsername(key);
    if (profile == null) {
      final remote = await findAccount(key);
      if (remote != null && !remote.isAniList) {
        profile = remote;
      } else {
        profile = AppProfile(
          id: 'u:$key',
          name: name.isEmpty ? key : name,
          username: key,
        );
      }
      _profiles = [..._profiles, profile];
    } else if (name.isNotEmpty && name != profile.name) {
      final updated = profile.copyWith(name: name);
      _profiles = [
        for (final item in _profiles)
          if (item.id == updated.id) updated else item,
      ];
      profile = updated;
    }
    _activeId = profile.id;
    notifyListeners();
    await _save();

    if (avatarSourcePath != null) {
      await setAvatarFromFile(profile.id, avatarSourcePath);
    }
    final current = byId(profile.id) ?? profile;
    await publish(current);
    return byId(profile.id) ?? current;
  }

  /// Creates or refreshes the profile for a freshly authorised AniList account.
  ///
  /// If a local account already used that AniList name it is upgraded in place,
  /// so the person keeps the picture and does not end up with two entries.
  Future<AppProfile> signInAniList(
    AniListViewer viewer, {
    AppProfile? linkTo,
  }) async {
    final key = cleanUsername(viewer.name, fallback: 'anilist_${viewer.id}');
    final id = 'a:${viewer.id}';
    final existing =
        linkTo ??
        byId(id) ??
        _profiles
            .where(
              (profile) =>
                  profile.anilistUserId == viewer.id ||
                  (!profile.isAniList && profile.username == key),
            )
            .firstOrNull;
    final updated = AppProfile(
      id: id,
      name: viewer.name,
      username: key,
      kind: ProfileKind.anilist,
      avatarPath: existing?.avatarPath ?? '',
      avatarUrl: viewer.avatarUrl,
      anilistUserId: viewer.id,
    );
    _profiles = [
      for (final profile in _profiles)
        if (profile.id != existing?.id && profile.anilistUserId != viewer.id)
          profile
        else if (profile.id == existing?.id)
          updated,
      if (existing == null) updated,
    ];
    _activeId = updated.id;
    notifyListeners();
    await _save();
    await publish(updated);
    return byId(updated.id) ?? updated;
  }

  Future<void> updateProfile(String id, {String? name}) async {
    _profiles = [
      for (final profile in _profiles)
        if (profile.id == id)
          profile.copyWith(
            name: (name ?? profile.name).trim().isEmpty
                ? profile.name
                : name!.trim(),
          )
        else
          profile,
    ];
    notifyListeners();
    await _save();
    final profile = byId(id);
    if (profile != null) await publish(profile);
  }

  Future<void> setAvatarFromFile(String id, String sourcePath) async {
    try {
      final source = File(sourcePath);
      if (!await source.exists()) return;
      final directory = Directory(
        '${_root().path}${Platform.pathSeparator}avatars',
      );
      await directory.create(recursive: true);
      final extension = _extensionOf(sourcePath);
      final target = File(
        '${directory.path}${Platform.pathSeparator}${id.replaceAll(':', '_')}'
        '$extension',
      );
      await source.copy(target.path);
      _profiles = [
        for (final profile in _profiles)
          if (profile.id == id)
            profile.copyWith(avatarPath: target.path)
          else
            profile,
      ];
      notifyListeners();
      await _save();
      final profile = byId(id);
      if (profile != null) await publish(profile, refreshAvatar: true);
    } on Object {
      // An unreadable image should never block editing the rest of the profile.
    }
  }

  Future<void> setActive(String? id) async {
    _activeId = id == null ? null : (byId(id) == null ? null : id);
    notifyListeners();
    await _save();
  }

  Future<void> remove(String id) async {
    _profiles = [
      for (final profile in _profiles)
        if (profile.id != id) profile,
    ];
    if (_activeId == id) {
      _activeId = _profiles.isEmpty ? null : _profiles.first.id;
    }
    notifyListeners();
    await _save();
  }

  /// Mirrors the account to Supabase so another install can find it.
  ///
  /// Failures are ignored: an offline login must still work on this PC.
  Future<void> publish(AppProfile profile, {bool refreshAvatar = false}) async {
    if (!_remote.configured || profile.username.isEmpty) return;
    var avatarUrl = profile.avatarUrl;
    if (refreshAvatar) {
      final bytes = await avatarBytes(profile);
      if (bytes != null) {
        try {
          final uploaded = await _remote.uploadImage(
            'avatars',
            'profiles/${profile.username}.png',
            bytes,
          );
          if (uploaded != null && uploaded.isNotEmpty) {
            avatarUrl = uploaded;
            _profiles = [
              for (final item in _profiles)
                if (item.id == profile.id)
                  item.copyWith(avatarUrl: uploaded)
                else
                  item,
            ];
            notifyListeners();
            await _save();
          }
        } on Object {
          // Keep the local picture even when the upload is refused.
        }
      }
    }
    try {
      await _remote.upsert('app_profiles', {
        'username': profile.username,
        'display_name': profile.name,
        'avatar_url': avatarUrl,
        'anilist_id': profile.anilistUserId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'username');
    } on Object {
      // The account is still usable on this PC.
    }
  }

  File? avatarFile(AppProfile profile) {
    if (profile.avatarPath.isEmpty) return null;
    final file = File(profile.avatarPath);
    return file.existsSync() ? file : null;
  }

  Future<List<int>?> avatarBytes(AppProfile profile) async {
    final file = avatarFile(profile);
    if (file == null) return null;
    try {
      final bytes = await file.readAsBytes();
      return bytes.isEmpty || bytes.length > 3 * 1024 * 1024 ? null : bytes;
    } on Object {
      return null;
    }
  }

  AppProfile? _findByUsername(String key) {
    for (final profile in _profiles) {
      if (profile.username == key) return profile;
    }
    return null;
  }

  AppProfile _fromRow(Map<String, dynamic> row) {
    final username = (row['username'] as String? ?? '').trim();
    final anilistId = switch (row['anilist_id']) {
      final int value => value,
      final num value => value.toInt(),
      final String value => int.tryParse(value),
      _ => null,
    };
    return AppProfile(
      id: anilistId == null ? 'u:$username' : 'a:$anilistId',
      name: (row['display_name'] as String? ?? '').trim().isEmpty
          ? username
          : (row['display_name'] as String).trim(),
      username: username,
      kind: anilistId == null ? ProfileKind.local : ProfileKind.anilist,
      avatarUrl: row['avatar_url'] as String? ?? '',
      anilistUserId: anilistId,
    );
  }

  /// Backfills accounts created before usernames were mirrored.
  AppProfile _normalise(
    AppProfile profile, {
    required void Function() onMigrate,
  }) {
    if (profile.username.isNotEmpty) return profile;
    final key = cleanUsername(profile.name, fallback: 'user');
    onMigrate();
    if (profile.isAniList && profile.anilistUserId != null) {
      return profile.copyWith(id: 'a:${profile.anilistUserId}', username: key);
    }
    return profile.copyWith(id: 'u:$key', username: key);
  }

  /// Lower-case backend-safe username: 2–24 characters of `a-z0-9_`.
  static String cleanUsername(String value, {String fallback = 'user'}) {
    var key = value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    if (key.isEmpty) key = fallback;
    if (key.length < 2) key = '${key}_';
    if (key.length > 24) key = key.substring(0, 24);
    return key;
  }

  static String _extensionOf(String path) {
    final dot = path.lastIndexOf('.');
    if (dot <= 0 || dot < path.length - 6) return '.png';
    return path.substring(dot).toLowerCase();
  }

  Directory _root() {
    final root =
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return Directory('$root${Platform.pathSeparator}AnimeDesktop');
  }

  File _file() => File('${_root().path}${Platform.pathSeparator}profiles.json');

  Future<void> _save() async {
    try {
      final file = _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'activeId': _activeId,
          'profiles': _profiles.map((profile) => profile.toJson()).toList(),
        }),
      );
    } on Object {
      // Keep the session usable if the data folder is not writable.
    }
  }
}

final profileStore = ProfileStore.instance;
