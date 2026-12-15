import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/profile.dart';
import 'anilist_service.dart';

/// Local profile bookkeeping: who is using this install and which avatar and
/// display name the sidebar (and a watch party) should show.
///
/// No account verification happens here. An AniList profile is created only
/// after AniList itself approved the app.
class ProfileStore extends ChangeNotifier {
  ProfileStore._();

  static final ProfileStore instance = ProfileStore._();

  List<AppProfile> _profiles = const [];
  String? _activeId;
  bool _loaded = false;

  List<AppProfile> get profiles => List.unmodifiable(_profiles);
  bool get loaded => _loaded;
  bool get hasProfiles => _profiles.isNotEmpty;

  AppProfile? get active {
    if (_activeId == null) return null;
    for (final profile in _profiles) {
      if (profile.id == _activeId) return profile;
    }
    return _profiles.isEmpty ? null : _profiles.first;
  }

  Future<void> load() async {
    try {
      final file = _file();
      if (await file.exists()) {
        final values =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        _profiles = (values['profiles'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AppProfile.fromJson)
            .where((profile) => profile.id.isNotEmpty)
            .toList();
        _activeId = values['activeId'] as String?;
      }
    } on Object {
      _profiles = const [];
      _activeId = null;
    }
    _loaded = true;
    notifyListeners();
  }

  Future<AppProfile> createLocal(
    String name, {
    String? avatarSourcePath,
  }) async {
    final profile = AppProfile(
      id: _newId(),
      name: name.trim().isEmpty ? 'My profile' : name.trim(),
    );
    _profiles = [..._profiles, profile];
    _activeId = profile.id;
    notifyListeners();
    await _save();
    if (avatarSourcePath != null) {
      await setAvatarFromFile(profile.id, avatarSourcePath);
    }
    return profile;
  }

  /// Creates or refreshes the AniList profile for a freshly authorised account.
  Future<AppProfile> signInAniList(AniListViewer viewer) async {
    AppProfile? existing;
    for (final profile in _profiles) {
      if (profile.isAniList &&
          profile.anilistUserId != null &&
          profile.anilistUserId == viewer.id) {
        existing = profile;
        break;
      }
    }
    final updated =
        existing?.copyWith(
          name: viewer.name,
          avatarUrl: viewer.avatarUrl,
          anilistUserId: viewer.id,
        ) ??
        AppProfile(
          id: _newId(),
          name: viewer.name,
          kind: ProfileKind.anilist,
          avatarUrl: viewer.avatarUrl,
          anilistUserId: viewer.id,
        );
    if (existing == null) {
      _profiles = [..._profiles, updated];
    } else {
      _profiles = [
        for (final profile in _profiles)
          if (profile.id == updated.id) updated else profile,
      ];
    }
    _activeId = updated.id;
    notifyListeners();
    await _save();
    return updated;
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
        '${directory.path}${Platform.pathSeparator}$id$extension',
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
    } on Object {
      // An unreadable image should never block editing the rest of the profile.
    }
  }

  /// Keeps the person and their picture after AniList is disconnected.
  Future<void> demoteToLocal(String id) async {
    _profiles = [
      for (final profile in _profiles)
        if (profile.id == id)
          AppProfile(
            id: profile.id,
            name: profile.name,
            avatarPath: profile.avatarPath,
          )
        else
          profile,
    ];
    notifyListeners();
    await _save();
  }

  Future<void> setActive(String? id) async {
    _activeId = id;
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

  String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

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
