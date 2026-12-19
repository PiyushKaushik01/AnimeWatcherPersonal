import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/app_config.dart';
import 'supabase_auth.dart';

/// A refused or failed Supabase request with a message that can be shown to a
/// person instead of a JSON body.
class SupabaseException implements Exception {
  const SupabaseException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Minimal Supabase REST/Storage client.
///
/// The publishable key is public by design, so it ships in the build
/// ([AppConfig]). It only selects the project; every request is signed with a
/// Supabase Auth access token for the active profile, and row-level security
/// checks `auth.uid()` on the server.
class SupabaseClient {
  SupabaseClient({String? url, String? key, SupabaseAuth? auth})
    : _url = _cleanUrl(url ?? AppConfig.supabaseUrl),
      _key = (key ?? AppConfig.supabaseAnonKey).trim(),
      _auth = auth ?? supabaseAuth;

  final String _url;
  final String _key;
  final SupabaseAuth _auth;

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  bool get configured => _url.isNotEmpty && _key.isNotEmpty;

  String get host => Uri.tryParse(_url)?.host ?? _url;

  Future<List<Map<String, dynamic>>> select(
    String table, {
    Map<String, String> query = const {},
  }) async {
    final response = await _send('GET', _rest(table, query));
    final decoded = response.isEmpty ? null : jsonDecode(response);
    if (decoded is! List) return const [];
    return [
      for (final row in decoded)
        if (row is Map<String, dynamic>) row,
    ];
  }

  Future<void> upsert(
    String table,
    Map<String, dynamic> row, {
    required String onConflict,
  }) => _send(
    'POST',
    _rest(table, {'on_conflict': onConflict}),
    body: row,
    prefer: 'resolution=merge-duplicates,return=minimal',
  );

  Future<void> insert(String table, Map<String, dynamic> row) =>
      _send('POST', _rest(table), body: row, prefer: 'return=minimal');

  /// Calls a database function (`/rest/v1/rpc/<name>`) and returns its JSON
  /// object. The watch party's host rules live in these functions, so the app
  /// cannot change a room's host or playback state with a plain table write.
  Future<Map<String, dynamic>> rpc(
    String function, [
    Map<String, dynamic> params = const {},
  ]) async {
    final text = await _send(
      'POST',
      Uri.parse('$_url/rest/v1/rpc/$function'),
      body: params,
    );
    if (text.trim().isEmpty) return const {};
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is List) return {'result': decoded};
    return {'result': decoded};
  }

  /// Updates the rows matched by [query] (for example `{'code': 'eq.k3m9xp'}`).
  Future<void> update(
    String table,
    Map<String, dynamic> row,
    Map<String, String> query,
  ) => _send('PATCH', _rest(table, query), body: row, prefer: 'return=minimal');

  Future<void> remove(String table, Map<String, String> query) =>
      _send('DELETE', _rest(table, query));

  /// Calls one of the project's Edge Functions and returns its raw body.
  Future<String> callFunction(String name, Map<String, dynamic> body) async {
    if (!configured) {
      throw const SupabaseException(
        'This build is not connected to its backend.',
      );
    }
    final request = await _client.postUrl(
      Uri.parse('$_url/functions/v1/$name'),
    );
    _headers(request, token: await _token());
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    final response = await request.close().timeout(const Duration(seconds: 30));
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _error(response.statusCode, text, function: true);
    }
    return text;
  }

  /// Uploads bytes to a public bucket and returns the public URL.
  Future<String?> uploadImage(
    String bucket,
    String path,
    List<int> bytes, {
    String contentType = 'image/png',
  }) async {
    final segments = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    final uri = Uri.parse('$_url/storage/v1/object/$bucket/$segments');
    final request = await _client.putUrl(uri);
    _headers(request, token: await _token());
    request.headers
      ..set('x-upsert', 'true')
      ..set(HttpHeaders.contentTypeHeader, contentType);
    request.add(bytes);
    final response = await request.close().timeout(const Duration(seconds: 30));
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _error(response.statusCode, text);
    }
    return '$_url/storage/v1/object/public/$bucket/$segments';
  }

  Uri _rest(String table, [Map<String, String>? query]) {
    final uri = Uri.parse('$_url/rest/v1/$table');
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: query);
  }

  Future<String> _send(
    String method,
    Uri uri, {
    Object? body,
    String? prefer,
  }) async {
    if (!configured) {
      throw const SupabaseException(
        'This build is not connected to its backend.',
      );
    }
    final request = switch (method) {
      'GET' => await _client.getUrl(uri),
      'DELETE' => await _client.deleteUrl(uri),
      'PATCH' => await _client.openUrl('PATCH', uri),
      _ => await _client.postUrl(uri),
    };
    _headers(request, token: await _token(), prefer: prefer);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 15));
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _error(response.statusCode, text);
    }
    return text;
  }

  /// Signs the request as the active profile. Without a session the request
  /// would be anonymous, which no table or RPC accepts any more.
  Future<String?> _token() async {
    try {
      return await _auth.accessToken();
    } on SupabaseAuthException catch (error) {
      throw SupabaseException(error.message);
    }
  }

  HttpClientRequest _headers(
    HttpClientRequest request, {
    String? token,
    String? prefer,
  }) {
    request.headers
      ..set('apikey', _key)
      ..set(HttpHeaders.acceptHeader, 'application/json');
    // The publishable key only selects the project. Identity comes from the
    // signed-in session; legacy JWT keys are still accepted as a fallback.
    final bearer = (token ?? '').trim();
    if (bearer.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    } else if (_key.startsWith('eyJ')) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_key');
    }
    if (prefer != null) request.headers.set('Prefer', prefer);
    return request;
  }

  SupabaseException _error(int status, String body, {bool function = false}) {
    final detail = _errorDetail(body);
    final missingTable =
        detail.contains('pgrst205') ||
        detail.contains('42p01') ||
        detail.contains('could not find the table');
    final missingColumn =
        detail.contains('pgrst204') ||
        detail.contains('42703') ||
        (detail.contains('column') && detail.contains('does not exist'));
    final missingFunction =
        detail.contains('pgrst202') ||
        detail.contains('42883') ||
        detail.contains('could not find the function') ||
        detail.contains('no function matches');
    final hint = switch (status) {
      401 || 403 =>
        'The server did not accept this session. Check the Supabase SQL files '
            'are up to date and that anonymous sign-in is enabled.',
      404 when function =>
        'The AniList sign-in helper is not deployed yet. Deploy '
            'supabase/functions/anilist-token in Supabase.',
      404 || _ when missingFunction || missingColumn =>
        'The watch party database needs its latest setup. Run '
            'supabase/watch_party_rooms.sql in Supabase, then try again.',
      404 || _ when missingTable =>
        'The database is not set up yet. Run the SQL files in supabase/ once.',
      409 => 'That already exists. Try a different name or code.',
      _ =>
        'The request did not go through. Check your connection and try again.',
    };
    return SupabaseException('Supabase HTTP $status · $hint');
  }

  /// Picks the machine-readable code and message out of a Supabase error body
  /// for classifying it. The body itself is never shown to a person.
  static String _errorDetail(String body) {
    final text = body.trim();
    if (text.isEmpty) return '';
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return [
          decoded['code'],
          decoded['message'],
          decoded['error'],
          decoded['error_description'],
        ].whereType<Object>().join(' ').toLowerCase();
      }
    } on FormatException {
      // Not JSON; fall through to the plain body.
    }
    return text.length > 200
        ? text.substring(0, 200).toLowerCase()
        : text.toLowerCase();
  }

  static String _cleanUrl(String value) {
    var url = value.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  void dispose() => _client.close(force: true);
}
