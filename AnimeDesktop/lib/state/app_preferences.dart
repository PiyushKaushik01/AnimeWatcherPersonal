import 'dart:convert';
import 'dart:io';
import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../services/app_paths.dart';

import 'package:material_ui/material_ui.dart';

class AppPreferences extends ChangeNotifier {
  static const _themeKey = 'anime-theme';
  static const _compactKey = 'anime-sidebar-compact';
  static const _apiBaseKey = 'streaming-api-base';
  static const _autoStartKey = 'streaming-auto-start-server';
  static const _serverDirKey = 'streaming-server-dir';
  static const _mangaWebsiteKey = 'manga-website-url';
  static const _tokensKey = 'anilist-tokens';

  ThemeMode _themeMode = ThemeMode.dark;
  bool _compactSidebar = false;
  String? anilistToken;
  String? anilistUser;

  /// One token per AniList account, so switching back to a profile does not
  /// need another trip through the browser.
  final Map<String, String> _anilistTokens = {};
  String streamingApiBase = 'http://localhost:4000';
  String mangaWebsiteUrl = 'https://comix.ws';
  bool autoStartServer = true;
  String serverProjectDir = '';
  List<AnimeMedia> _myList = [];
  List<AnimeMedia> _history = [];
  List<AnimeMedia> get myList => List.unmodifiable(_myList);
  List<AnimeMedia> get history => List.unmodifiable(_history);

  ThemeMode get themeMode => _themeMode;
  bool get compactSidebar => _compactSidebar;
  bool get hasAniListSession => anilistToken != null;

  Future<void> load() async {
    try {
      final values =
          jsonDecode(await _settingsFile().readAsString())
              as Map<String, dynamic>;
      _themeMode = values[_themeKey] == 'light'
          ? ThemeMode.light
          : ThemeMode.dark;
      _compactSidebar = values[_compactKey] == 'true';
      _myList = _decodeMedia(values['anime-list']);
      _history = _decodeMedia(values['anime-history']);
      anilistToken = values['anilist-token'] as String?;
      anilistUser = values['anilist-user'] as String?;
      final tokens = values[_tokensKey];
      if (tokens is Map) {
        _anilistTokens
          ..clear()
          ..addAll({
            for (final entry in tokens.entries)
              if (entry.key is String && entry.value is String)
                entry.key as String: entry.value as String,
          });
      }
      final apiBase = values[_apiBaseKey] as String? ?? '';
      if (apiBase.trim().isNotEmpty) streamingApiBase = cleanApiBase(apiBase);
      final mangaUrl = values[_mangaWebsiteKey] as String? ?? '';
      if (mangaUrl.trim().isNotEmpty) {
        mangaWebsiteUrl = cleanMangaWebsiteUrl(mangaUrl);
      }
      autoStartServer = values[_autoStartKey] != 'false';
      serverProjectDir = (values[_serverDirKey] as String? ?? '').trim();
      aniListService.setToken(anilistToken);
    } on Object {
      _themeMode = ThemeMode.dark;
      _compactSidebar = false;
    }
    notifyListeners();
  }

  static List<AnimeMedia> _decodeMedia(dynamic value) =>
      (value as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(AnimeMedia.fromJson)
          .toList();

  Future<void> toggleList(AnimeMedia media) async {
    if (_myList.any((item) => item.id == media.id)) {
      _myList.removeWhere((item) => item.id == media.id);
    } else {
      _myList.insert(0, media);
    }
    notifyListeners();
    await _save();
  }

  Future<void> addHistory(AnimeMedia media) async {
    if (_history.isNotEmpty && _history.first.id == media.id) return;
    _history.removeWhere((item) => item.id == media.id);
    _history.insert(0, media);
    if (_history.length > 100) _history = _history.take(100).toList();
    notifyListeners();
    await _save();
  }

  Future<void> removeHistory(int id) async {
    _history.removeWhere((item) => item.id == id);
    notifyListeners();
    await _save();
  }

  Future<void> clearHistory() async {
    _history = [];
    notifyListeners();
    await _save();
  }

  /// Stores the token of a freshly authorised AniList account.
  Future<void> saveAniListAuth({
    required int userId,
    required String token,
    required String user,
  }) async {
    _anilistTokens['$userId'] = token;
    anilistToken = token;
    anilistUser = user;
    aniListService.setToken(token);
    notifyListeners();
    await _save();
  }

  /// Reuses a token stored by an earlier sign-in with the same account.
  Future<bool> restoreAniListSession({
    required int userId,
    required String user,
  }) async {
    final token = _anilistTokens['$userId'];
    if (token == null || token.isEmpty) return false;
    anilistToken = token;
    anilistUser = user;
    aniListService.setToken(token);
    notifyListeners();
    await _save();
    return true;
  }

  /// A token kept from an earlier sign-in, so the AniList button does not need
  /// a browser round trip when one already works.
  String? savedAniListToken(int userId) => _anilistTokens['$userId'];

  /// Signs out without forgetting the account's token.
  Future<void> clearAniListSession() async {
    anilistToken = null;
    anilistUser = null;
    aniListService.setToken(null);
    notifyListeners();
    await _save();
  }

  /// Forgets the token as well, used when an AniList profile is disconnected.
  Future<void> unlinkAniList({int? userId}) async {
    if (userId != null) _anilistTokens.remove('$userId');
    anilistToken = null;
    anilistUser = null;
    aniListService.setToken(null);
    notifyListeners();
    await _save();
  }

  /// Folds an imported MAL / AniList export into the local list.
  ///
  /// [replace] makes the import authoritative. Otherwise existing entries are
  /// kept and conflicts take the imported progress when it is further along.
  Future<int> importList(
    List<AnimeMedia> entries, {
    required bool replace,
  }) async {
    if (replace) {
      _myList = List.of(entries);
    } else {
      final byId = {for (final item in _myList) item.id: item};
      for (final entry in entries) {
        final existing = byId[entry.id];
        if (existing == null) {
          byId[entry.id] = entry;
          continue;
        }
        final progress =
            (existing.listProgress ?? 0) > (entry.listProgress ?? 0)
            ? existing.listProgress
            : entry.listProgress;
        final newerUpdated =
            (entry.listUpdatedAt ?? DateTime(0)).isAfter(
              existing.listUpdatedAt ?? DateTime(0),
            )
            ? entry
            : existing;
        byId[entry.id] = existing.copyWith(
          listStatus: newerUpdated.listStatus ?? existing.listStatus,
          listProgress: progress,
          listScore: newerUpdated.listScore ?? existing.listScore,
          listUpdatedAt: newerUpdated.listUpdatedAt ?? existing.listUpdatedAt,
        );
      }
      _myList = byId.values.toList();
    }
    notifyListeners();
    await _save();
    return entries.length;
  }

  Future<void> saveStreamingApiBase(String value) async {
    streamingApiBase = cleanApiBase(value);
    notifyListeners();
    await _save();
  }

  Future<void> setAutoStartServer(bool value) async {
    autoStartServer = value;
    notifyListeners();
    await _save();
  }

  Future<void> saveServerProjectDir(String value) async {
    serverProjectDir = value.trim();
    notifyListeners();
    await _save();
  }

  /// Updates one imported/local entry (used when no AniList token exists).
  Future<void> updateListEntry(
    int id, {
    required String status,
    required int progress,
    double? score,
  }) async {
    _myList = [
      for (final item in _myList)
        if (item.id == id)
          item.copyWith(
            listStatus: status,
            listProgress: progress,
            listScore: score ?? item.listScore,
            listUpdatedAt: DateTime.now(),
          )
        else
          item,
    ];
    notifyListeners();
    await _save();
  }

  /// Adds a title to the local list or updates its existing entry. Used when
  /// no AniList account is linked (imported lists and offline profiles).
  Future<void> upsertLocalEntry(
    AnimeMedia media, {
    required String status,
    required int progress,
    double? score,
  }) async {
    final updated = media.copyWith(
      listStatus: status,
      listProgress: progress,
      listScore: score,
      listUpdatedAt: DateTime.now(),
    );
    final exists = _myList.any((item) => item.id == media.id);
    _myList = exists
        ? [
            for (final item in _myList)
              if (item.id == media.id) updated else item,
          ]
        : [..._myList, updated];
    notifyListeners();
    await _save();
  }

  /// `localhost:4000`, `http://127.0.0.1:4100/` and full URLs all end up as a
  /// scheme-qualified base without a trailing slash.
  static String cleanApiBase(String value) {
    var base = value.trim();
    if (base.isEmpty) return 'http://localhost:4000';
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      base = 'http://$base';
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  static String cleanMangaWebsiteUrl(String value) {
    final parsed = Uri.tryParse(value.trim());
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      throw const FormatException('Enter a valid HTTP or HTTPS website URL.');
    }
    final normalized = parsed.replace(fragment: '').toString();
    return normalized.replaceFirst(RegExp(r'/+$'), '');
  }

  Future<void> saveMangaWebsiteUrl(String value) async {
    mangaWebsiteUrl = cleanMangaWebsiteUrl(value);
    notifyListeners();
    await _save();
  }

  Future<void> toggleTheme() async {
    _themeMode = _themeMode == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
    notifyListeners();
    await _save();
  }

  Future<void> toggleCompactSidebar() async {
    _compactSidebar = !_compactSidebar;
    notifyListeners();
    await _save();
  }

  File _settingsFile() => AppPaths.file('preferences.json');

  Future<void> _save() async {
    try {
      final file = _settingsFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          _themeKey: _themeMode == ThemeMode.dark ? 'dark' : 'light',
          _compactKey: _compactSidebar ? 'true' : 'false',
          'anime-list': _myList.map((item) => item.toJson()).toList(),
          'anime-history': _history.map((item) => item.toJson()).toList(),
          if (anilistToken != null) 'anilist-token': anilistToken,
          if (anilistUser != null) 'anilist-user': anilistUser,
          _tokensKey: _anilistTokens,
          _apiBaseKey: streamingApiBase,
          _autoStartKey: autoStartServer ? 'true' : 'false',
          _serverDirKey: serverProjectDir,
          _mangaWebsiteKey: mangaWebsiteUrl,
        }),
      );
    } on Object {
      // Keep the current session usable if this preference file is unavailable.
    }
  }
}
