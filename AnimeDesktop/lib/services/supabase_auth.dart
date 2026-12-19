import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/app_config.dart';

/// A failed Supabase Auth call with a sentence that is safe to show a person.
class SupabaseAuthException implements Exception {
  const SupabaseAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A signed-in Supabase session. [accessToken] authenticates REST, Storage and
/// Edge Function calls; [refreshToken] renews it without interrupting the app.
class SupabaseSession {
  const SupabaseSession({
    required this.userId,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String userId;
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;

  bool get needsRefresh => DateTime.now()
      .toUtc()
      .add(const Duration(seconds: 45))
      .isAfter(expiresAt);

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };

  static SupabaseSession? fromJson(Object? value) {
    if (value is! Map) return null;
    final userId = value['userId'];
    final accessToken = value['accessToken'];
    final refreshToken = value['refreshToken'];
    final expiresAt = DateTime.tryParse(value['expiresAt'] as String? ?? '');
    if (userId is! String ||
        userId.isEmpty ||
        accessToken is! String ||
        accessToken.isEmpty ||
        refreshToken is! String ||
        refreshToken.isEmpty ||
        expiresAt == null) {
      return null;
    }
    return SupabaseSession(
      userId: userId,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: expiresAt.toUtc(),
    );
  }
}

/// Supabase Auth for the desktop app.
///
/// Every profile — and the device itself, before a profile is chosen — signs
/// in as its own anonymous Supabase user. The database checks `auth.uid()` on
/// every read and write, so the app no longer tells the backend who it is by
/// sending a profile id; the signed access token is the identity.
class SupabaseAuth {
  SupabaseAuth._();

  static final SupabaseAuth instance = SupabaseAuth._();

  static const _deviceKey = '__device__';

  final Map<String, SupabaseSession> _sessions = {};
  final Map<String, Future<SupabaseSession?>> _pending = {};
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  String? _activeProfileId;
  bool _loaded = false;

  bool get configured => AppConfig.hasSupabase;

  /// The verified auth user id of the active profile, or empty before the
  /// first sign-in.
  String get userId => _sessions[_key]?.userId ?? '';

  String get _key => _activeProfileId ?? _deviceKey;

  /// Points the client at the session that belongs to [profileId], or the
  /// device session when null.
  void useProfile(String? profileId) {
    final next = (profileId == null || profileId.isEmpty) ? null : profileId;
    if (_activeProfileId == next) return;
    _activeProfileId = next;
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = _storeFile();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        if (entry.key is! String) continue;
        final session = SupabaseSession.fromJson(entry.value);
        if (session != null) _sessions[entry.key as String] = session;
      }
    } on Object {
      // A corrupt cache only means the next call signs in again.
    }
  }

  /// A valid access token for the active profile, signing in anonymously or
  /// refreshing when needed. Null when the backend is not configured.
  Future<String?> accessToken() async {
    if (!configured) return null;
    final session = await _session();
    return session?.accessToken;
  }

  /// Makes sure the active profile has a backend user before its data is
  /// written. Null when the backend is not configured or sign-in is refused.
  Future<SupabaseSession?> ensureSession() async {
    if (!configured) return null;
    try {
      return await _session();
    } on SupabaseAuthException {
      return null;
    }
  }

  Future<SupabaseSession?> _session() {
    final key = _key;
    final existing = _sessions[key];
    if (existing != null && !existing.needsRefresh) {
      return Future.value(existing);
    }
    final inFlight = _pending[key];
    if (inFlight != null) return inFlight;
    final future = _resolve(key, existing);
    _pending[key] = future;
    void clear() {
      if (identical(_pending[key], future)) _pending.remove(key);
    }

    future.then((_) => clear(), onError: (Object _) => clear());
    return future;
  }

  Future<SupabaseSession?> _resolve(
    String key,
    SupabaseSession? existing,
  ) async {
    if (existing != null) {
      try {
        final renewed = await _refresh(existing.refreshToken);
        if (renewed != null) {
          await _save(key, renewed);
          return renewed;
        }
      } on Object {
        // The refresh token expired or the user was removed; sign in again.
      }
    }
    final created = await _signInAnonymously();
    await _save(key, created);
    return created;
  }

  Future<void> _save(String key, SupabaseSession session) async {
    _sessions[key] = session;
    try {
      final file = _storeFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          for (final entry in _sessions.entries)
            entry.key: entry.value.toJson(),
        }),
      );
    } on Object {
      // The session still works for this run if the folder is read-only.
    }
  }

  Future<SupabaseSession> _signInAnonymously() async {
    final response = await _post('/auth/v1/signup', {
      'data': const <String, dynamic>{},
      'gotrue_meta_security': const <String, dynamic>{},
    });
    final payload = response.body;
    if (response.status >= 200 && response.status < 300) {
      final session = _parseSession(payload);
      if (session != null) return session;
      throw const SupabaseAuthException(
        'The backend did not start a session. Try again in a moment.',
      );
    }
    final detail = [
      payload['error_code'],
      payload['msg'],
      payload['error'],
      payload['message'],
    ].whereType<Object>().join(' ').toLowerCase();
    if (detail.contains('anonymous') && detail.contains('disabled') ||
        detail.contains('anonymous_provider_disabled')) {
      throw const SupabaseAuthException(
        'This backend has anonymous sign-in turned off. In Supabase, open '
        'Authentication, Sign In / Providers, and turn on Anonymous sign-ins.',
      );
    }
    if (response.status == 429) {
      throw const SupabaseAuthException(
        'Too many sign-in attempts from this network. Wait a few minutes, '
        'then try again.',
      );
    }
    throw const SupabaseAuthException(
      'Could not sign in to the app backend. Check your connection and try '
      'again.',
    );
  }

  Future<SupabaseSession?> _refresh(String refreshToken) async {
    final response = await _post('/auth/v1/token?grant_type=refresh_token', {
      'refresh_token': refreshToken,
    });
    if (response.status < 200 || response.status >= 300) return null;
    return _parseSession(response.body);
  }

  SupabaseSession? _parseSession(Map<String, dynamic> payload) {
    final nested = payload['session'];
    final source = nested is Map<String, dynamic> ? nested : payload;
    final rawUser = source['user'] ?? payload['user'];
    final user = rawUser is Map ? rawUser : null;
    final userId = user?['id'];
    final accessToken = source['access_token'];
    final refreshToken = source['refresh_token'];
    if (userId is! String ||
        userId.isEmpty ||
        accessToken is! String ||
        accessToken.isEmpty ||
        refreshToken is! String ||
        refreshToken.isEmpty) {
      return null;
    }
    final rawExpiry = source['expires_at'] ?? payload['expires_at'];
    DateTime? expiresAt;
    if (rawExpiry is num) {
      expiresAt = DateTime.fromMillisecondsSinceEpoch(
        rawExpiry.toInt() * 1000,
        isUtc: true,
      );
    } else if (rawExpiry is String) {
      final seconds = int.tryParse(rawExpiry);
      expiresAt = seconds != null
          ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
          : DateTime.tryParse(rawExpiry)?.toUtc();
    }
    if (expiresAt == null) {
      final expiresIn = source['expires_in'] ?? payload['expires_in'];
      final seconds = switch (expiresIn) {
        final num value => value.toInt(),
        final String value => int.tryParse(value) ?? 3600,
        _ => 3600,
      };
      expiresAt = DateTime.now().toUtc().add(Duration(seconds: seconds));
    }
    return SupabaseSession(
      userId: userId,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: expiresAt,
    );
  }

  Future<({int status, Map<String, dynamic> body})> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final request = await _client.postUrl(Uri.parse('$_baseUrl$path'));
      request.headers
        ..set('apikey', AppConfig.supabaseAnonKey)
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await response.transform(utf8.decoder).join();
      var decoded = const <String, dynamic>{};
      try {
        final value = jsonDecode(text);
        if (value is Map<String, dynamic>) decoded = value;
      } on FormatException {
        // Not JSON; the status code below is all we need.
      }
      return (status: response.statusCode, body: decoded);
    } on SupabaseAuthException {
      rethrow;
    } on Object {
      throw const SupabaseAuthException(
        'Could not reach the app backend. Check your connection and try '
        'again.',
      );
    }
  }

  static String get _baseUrl {
    var url = AppConfig.supabaseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  File _storeFile() {
    final root =
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return File(
      '$root${Platform.pathSeparator}AnimeDesktop'
      '${Platform.pathSeparator}supabase-auth.json',
    );
  }
}

/// The one auth state the app talks to.
final supabaseAuth = SupabaseAuth.instance;
