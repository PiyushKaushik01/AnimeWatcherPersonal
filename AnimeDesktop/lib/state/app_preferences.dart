import 'dart:convert';
import 'dart:io';
import '../models/anime_media.dart';
import '../services/anilist_service.dart';

import 'package:material_ui/material_ui.dart';

class AppPreferences extends ChangeNotifier {
  static const _themeKey = 'anime-theme';
  static const _compactKey = 'anime-sidebar-compact';
  static const _apiBaseKey = 'streaming-api-base';
  static const _autoStartKey = 'streaming-auto-start-server';
  static const _serverDirKey = 'streaming-server-dir';

  ThemeMode _themeMode = ThemeMode.dark;
  bool _compactSidebar = false;
  String anilistClientId = '';
  String? anilistToken;
  String? anilistUser;
  String streamingApiBase = 'http://localhost:4000';
  bool autoStartServer = true;
  String serverProjectDir = '';
  List<AnimeMedia> _myList = [];
  List<AnimeMedia> _history = [];
  List<AnimeMedia> get myList => List.unmodifiable(_myList);
  List<AnimeMedia> get history => List.unmodifiable(_history);

  ThemeMode get themeMode => _themeMode;
  bool get compactSidebar => _compactSidebar;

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
      anilistClientId = values['anilist-client-id'] as String? ?? '';
      anilistToken = values['anilist-token'] as String?;
      anilistUser = values['anilist-user'] as String?;
      final apiBase = values[_apiBaseKey] as String? ?? '';
      if (apiBase.trim().isNotEmpty) streamingApiBase = cleanApiBase(apiBase);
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

  Future<void> saveAniListAuth({
    required String clientId,
    required String token,
    required String user,
  }) async {
    anilistClientId = clientId;
    anilistToken = token;
    anilistUser = user;
    aniListService.setToken(token);
    notifyListeners();
    await _save();
  }

  Future<void> saveAniListClientId(String id) async {
    anilistClientId = id;
    await _save();
    notifyListeners();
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

  Future<void> unlinkAniList() async {
    anilistToken = null;
    anilistUser = null;
    aniListService.setToken(null);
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

  File _settingsFile() {
    final root =
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return File(
      '$root${Platform.pathSeparator}AnimeDesktop'
      '${Platform.pathSeparator}preferences.json',
    );
  }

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
          'anilist-client-id': anilistClientId,
          if (anilistToken != null) 'anilist-token': anilistToken,
          if (anilistUser != null) 'anilist-user': anilistUser,
          _apiBaseKey: streamingApiBase,
          _autoStartKey: autoStartServer ? 'true' : 'false',
          _serverDirKey: serverProjectDir,
        }),
      );
    } on Object {
      // Keep the current session usable if this preference file is unavailable.
    }
  }
}
