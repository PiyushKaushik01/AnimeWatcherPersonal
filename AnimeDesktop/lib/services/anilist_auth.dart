import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../mobile/mobile_ui.dart';
import 'anilist_service.dart';
import 'supabase_client.dart';

class AniListAuthSession {
  const AniListAuthSession({required this.token, required this.viewer});

  final String token;
  final AniListViewer viewer;
}

/// AniList's authorisation-code flow.
///
/// The browser asks the person to approve the app, redirects to this app's
/// loopback listener with a short-lived code, and the code is traded for a
/// token. AniList has no PKCE and no implicit grant, so that trade always
/// needs the app's client secret.
///
/// The secret is kept server-side in the `anilist-token` Supabase function, so
/// signing in is one click: browser → approve → back, with nothing to paste.
/// A local build can bypass the function with
/// `--dart-define=ANILIST_CLIENT_SECRET=…`.
class AniListAuthService {
  static const port = 43821;

  /// Loopback redirect on desktop; the `animewatcher://` scheme on Android,
  /// which the browser cannot reach over loopback to another app.
  static String get redirect => MobileUi.isAndroid
      ? AppConfig.anilistMobileRedirect
      : AppConfig.anilistRedirect;

  Completer<String>? _mobileCompleter;

  /// Completes a pending Android sign-in when the browser redirects back with
  /// `animewatcher://anilist-callback?code=…`. Returns true when a sign-in was
  /// waiting for this callback.
  bool handleMobileCallback(Uri uri) {
    final completer = _mobileCompleter;
    if (completer == null) return false;
    final code = uri.queryParameters['code'] ?? '';
    final error =
        uri.queryParameters['error_description'] ??
        uri.queryParameters['error'] ??
        '';
    if (completer.isCompleted) return true;
    if (code.isNotEmpty) {
      completer.complete(code);
    } else {
      completer.completeError(
        Exception(
          error.isEmpty
              ? 'AniList sign-in was cancelled.'
              : 'AniList sign-in failed: $error',
        ),
      );
    }
    return true;
  }

  Future<AniListAuthSession> authorize({
    String? clientId,
    void Function(String status)? onProgress,
  }) async {
    final id = (clientId ?? AppConfig.anilistClientId).trim();
    if (id.isEmpty) {
      throw Exception('This build has no AniList application id.');
    }
    if (MobileUi.isAndroid) {
      return _authorizeMobile(id, onProgress: onProgress);
    }
    HttpServer? server;
    try {
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      } on SocketException {
        throw Exception(
          'Port $port is already in use. Close the other Anime window and '
          'try again.',
        );
      }
      final auth = Uri.https('anilist.co', '/api/v2/oauth/authorize', {
        'client_id': id,
        'redirect_uri': redirect,
        'response_type': 'code',
      });
      if (!await _openBrowser(auth)) {
        throw Exception('Could not open a browser. Visit $auth');
      }
      onProgress?.call(
        'AniList will redirect you back here after you approve.',
      );
      final code = await _waitForCode(
        server,
      ).timeout(const Duration(minutes: 5));
      onProgress?.call('Finishing the sign-in…');
      return await _finish(id, code, onProgress: onProgress);
    } on TimeoutException {
      throw Exception(
        'AniList sign-in timed out. Start again and finish it in the browser.',
      );
    } finally {
      await server?.close(force: true);
    }
  }

  /// Android flow: open AniList in the browser and wait for the
  /// `animewatcher://anilist-callback` deep link to deliver the code.
  Future<AniListAuthSession> _authorizeMobile(
    String id, {
    void Function(String status)? onProgress,
  }) async {
    final auth = Uri.https('anilist.co', '/api/v2/oauth/authorize', {
      'client_id': id,
      'redirect_uri': redirect,
      'response_type': 'code',
    });
    final completer = Completer<String>();
    _mobileCompleter = completer;
    try {
      if (!await _openBrowser(auth)) {
        throw Exception('Could not open a browser. Visit $auth');
      }
      onProgress?.call(
        'Approve access in your browser and return to AnimeWatcher.',
      );
      final code = await completer.future.timeout(const Duration(minutes: 5));
      onProgress?.call('Finishing the sign-in…');
      return await _finish(id, code, onProgress: onProgress);
    } on TimeoutException {
      throw Exception(
        'AniList sign-in timed out. Start again and finish it in the browser.',
      );
    } finally {
      if (identical(_mobileCompleter, completer)) _mobileCompleter = null;
    }
  }

  Future<AniListAuthSession> _finish(
    String id,
    String code, {
    void Function(String status)? onProgress,
  }) async {
    final token = await _exchange(id, code);
    onProgress?.call('Reading your AniList profile…');
    final viewer = await aniListService.verifyViewer(token);
    return AniListAuthSession(token: token, viewer: viewer);
  }

  Future<String> _waitForCode(HttpServer server) {
    final completer = Completer<String>();
    late StreamSubscription<HttpRequest> subscription;
    subscription = server.listen(
      (request) async {
        if (request.uri.path == '/callback') {
          final code = request.uri.queryParameters['code'] ?? '';
          final error =
              request.uri.queryParameters['error_description'] ??
              request.uri.queryParameters['error'] ??
              '';
          await _respond(request, _pageFor(code, error));
          if (completer.isCompleted) return;
          if (code.isNotEmpty) {
            completer.complete(code);
          } else {
            completer.completeError(
              Exception(
                error.isEmpty
                    ? 'AniList sign-in was cancelled.'
                    : 'AniList sign-in failed: $error',
              ),
            );
          }
          return;
        }
        await _respond(request, 'Not found', status: 404);
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    return completer.future.whenComplete(() => subscription.cancel());
  }

  Future<String> _exchange(String clientId, String code) {
    final secret = AppConfig.anilistClientSecret.trim();
    return secret.isEmpty
        ? _exchangeThroughBackend(code)
        : _exchangeDirect(clientId, secret, code);
  }

  /// The normal path: the function holds the secret and answers with AniList's
  /// token response.
  Future<String> _exchangeThroughBackend(String code) async {
    final remote = SupabaseClient();
    if (!remote.configured) {
      throw Exception(
        'This build is not connected to its backend, so AniList sign-in '
        'cannot finish.',
      );
    }
    final text = await remote.callFunction(AppConfig.anilistTokenFunction, {
      'code': code,
    });
    Map<String, dynamic> payload = const {};
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on Object {
      // Fall through to the setup message below.
    }
    final token = payload['access_token'] as String?;
    if (token != null && token.isNotEmpty) return token;
    final reason =
        (payload['hint'] ?? payload['message'] ?? payload['error'] ?? '')
            .toString()
            .trim();
    throw Exception(
      'AniList did not return a token'
      '${reason.isEmpty ? '.' : ': $reason'}',
    );
  }

  Future<String> _exchangeDirect(
    String clientId,
    String secret,
    String code,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(
        Uri.https('anilist.co', '/api/v2/oauth/token'),
      );
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..contentType = ContentType('application', 'x-www-form-urlencoded');
      // AniList rejects a JSON body here with `unsupported_grant_type`; the
      // token endpoint expects form encoding.
      request.write(
        Uri(
          queryParameters: {
            'grant_type': 'authorization_code',
            'client_id': clientId,
            'client_secret': secret,
            'redirect_uri': redirect,
            'code': code,
          },
        ).query,
      );
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      Map<String, dynamic> payload = const {};
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) payload = decoded;
      } on Object {
        // AniList usually answers with JSON; fall back to the raw body.
      }
      final token = payload['access_token'] as String?;
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          token != null &&
          token.isNotEmpty) {
        return token;
      }
      final reason =
          (payload['hint'] ??
                  payload['message'] ??
                  payload['error_description'] ??
                  payload['error'] ??
                  text)
              .toString()
              .trim();
      throw Exception(
        'AniList refused the sign-in (HTTP ${response.statusCode})'
        '${reason.isEmpty ? '.' : ': $reason'}',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _respond(
    HttpRequest request,
    String body, {
    int status = 200,
  }) async {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..write(body);
    await request.response.close();
  }

  Future<bool> _openBrowser(Uri url) async {
    if (!Platform.isWindows) {
      try {
        return await launchUrl(url, mode: LaunchMode.externalApplication);
      } on Object {
        return false;
      }
    }
    try {
      final result = await Process.run('rundll32', [
        'url.dll,FileProtocolHandler',
        url.toString(),
      ]);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  static String _pageFor(String code, String error) {
    final ok = code.isNotEmpty;
    final title = ok ? 'You are signed in' : 'Sign-in cancelled';
    final body = ok
        ? 'Close this window and return to Anime.'
        : (error.isEmpty
              ? 'Close this window and try again.'
              : error.replaceAll('<', '&lt;').replaceAll('>', '&gt;'));
    return '<!doctype html><html><head><meta charset="utf-8">'
        '<title>Anime · AniList sign-in</title>'
        '<style>'
        ':root{color-scheme:dark}'
        'body{margin:0;min-height:100vh;display:grid;place-items:center;'
        'background:#050608;color:#f2f3f7;'
        'font:16px/1.6 "Segoe UI Variable",system-ui,sans-serif}'
        '.card{max-width:440px;padding:38px 40px;border:1px solid #1e222b;'
        'border-radius:20px;background:#0b0d12;text-align:center}'
        '.mark{width:38px;height:38px;margin:0 auto 18px;border-radius:50%;'
        'display:grid;place-items:center;font-size:20px;'
        'background:${ok ? '#12251b' : '#2a1418'};'
        'color:${ok ? '#6ee7a8' : '#ff8f9a'}}'
        'h1{font-size:22px;margin:0 0 10px;font-weight:600}'
        'p{color:#9aa3b2;margin:0;font-size:14px}'
        '</style></head><body><div class="card">'
        '<div class="mark">${ok ? '✓' : '!'}</div>'
        '<h1>$title</h1><p>$body</p></div></body></html>';
  }
}

final aniListAuthService = AniListAuthService();
