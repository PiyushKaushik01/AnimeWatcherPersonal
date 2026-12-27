import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import 'anilist_service.dart';

class AniListAuthSession {
  const AniListAuthSession({required this.token, required this.viewer});

  final String token;
  final AniListViewer viewer;
}

/// AniList sign-in using the OAuth implicit grant, entirely on the device.
///
/// The browser asks the person to approve the app, then AniList redirects back
/// to this app's loopback listener with the access token in the URL fragment.
/// Fragments are not sent to the server, so the callback page reads the
/// fragment in the browser and hands the token to the local listener. No
/// client secret or backend is involved.
class AniListAuthService {
  static const port = 43821;

  /// Both Windows and Android use the loopback redirect registered on the
  /// AniList application. The phone browser reaches 127.0.0.1 in this app's
  /// own process, so no custom URL scheme is needed (and AniList rejects one
  /// that is not registered on the application).
  static String get redirect => AppConfig.anilistRedirect;

  Future<AniListAuthSession> authorize({
    String? clientId,
    void Function(String status)? onProgress,
  }) async {
    final id = (clientId ?? AppConfig.anilistClientId).trim();
    if (id.isEmpty) {
      throw Exception('This build has no AniList application id.');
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
      // AniList's implicit grant takes only client_id and response_type; the
      // redirect comes from the URL registered on the AniList application.
      // Sending redirect_uri here makes AniList reject the request with
      // unsupported_grant_type.
      final auth = Uri.https('anilist.co', '/api/v2/oauth/authorize', {
        'client_id': id,
        'response_type': 'token',
      });
      if (!await _openBrowser(auth)) {
        throw Exception('Could not open a browser. Visit $auth');
      }
      onProgress?.call(
        'AniList will redirect you back here after you approve.',
      );
      final token = await _waitForToken(
        server,
      ).timeout(const Duration(minutes: 5));
      onProgress?.call('Reading your AniList profile…');
      final viewer = await aniListService.verifyViewer(token);
      return AniListAuthSession(token: token, viewer: viewer);
    } on TimeoutException {
      throw Exception(
        'AniList sign-in timed out. Start again and finish it in the browser.',
      );
    } finally {
      await server?.close(force: true);
    }
  }

  Future<String> _waitForToken(HttpServer server) {
    final completer = Completer<String>();
    late StreamSubscription<HttpRequest> subscription;

    void finish(String token) {
      if (!completer.isCompleted) completer.complete(token);
    }

    void fail(String message) {
      if (!completer.isCompleted) completer.completeError(Exception(message));
    }

    subscription = server.listen(
      (request) async {
        final uri = request.uri;
        if (uri.path == '/token' && request.method == 'POST') {
          var token = '';
          var error = '';
          try {
            final body = await utf8.decoder.bind(request).join();
            final decoded = jsonDecode(body);
            if (decoded is Map) {
              token = (decoded['access_token'] as String? ?? '').trim();
              error =
                  (decoded['error_description'] ?? decoded['error'] ?? '')
                      .toString()
                      .trim();
            }
          } on Object {
            // Treated as a failed sign-in below.
          }
          final ok = token.isNotEmpty;
          await _respondJson(request, {'ok': ok});
          if (ok) {
            finish(token);
          } else {
            fail(
              error.isEmpty
                  ? 'AniList sign-in was cancelled.'
                  : 'AniList sign-in failed: $error',
            );
          }
          return;
        }
        if (uri.path == '/callback') {
          final query = uri.queryParameters;
          final token = (query['access_token'] ?? '').trim();
          final error =
              (query['error_description'] ?? query['error'] ?? '').trim();
          if (token.isNotEmpty) {
            await _respond(request, _pageFor(ok: true, error: ''));
            finish(token);
            return;
          }
          if (error.isNotEmpty) {
            await _respond(request, _pageFor(ok: false, error: error));
            fail('AniList sign-in failed: $error');
            return;
          }
          await _respond(request, _bridgePage);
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

  Future<void> _respondJson(
    HttpRequest request,
    Map<String, dynamic> body,
  ) async {
    request.response
      ..statusCode = 200
      ..headers.contentType = ContentType.json
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..write(jsonEncode(body));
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

  static String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static const _style = '''
:root{color-scheme:dark}
body{margin:0;min-height:100vh;display:grid;place-items:center;
background:#050608;color:#f2f3f7;
font:16px/1.6 "Segoe UI Variable",system-ui,sans-serif}
.card{max-width:440px;padding:38px 40px;border:1px solid #1e222b;
border-radius:20px;background:#0b0d12;text-align:center}
.mark{width:38px;height:38px;margin:0 auto 18px;border-radius:50%;
display:grid;place-items:center;font-size:20px;background:#1b2030;
color:#9aa3b2}
.mark.ok{background:#12251b;color:#6ee7a8}
.mark.err{background:#2a1418;color:#ff8f9a}
h1{font-size:22px;margin:0 0 10px;font-weight:600}
p{color:#9aa3b2;margin:0;font-size:14px}
''';

  static String _pageFor({required bool ok, required String error}) {
    final title = ok ? 'You are signed in' : 'Sign-in cancelled';
    final body = ok
        ? 'Close this window and return to Anime.'
        : (error.isEmpty
              ? 'Close this window and try again.'
              : _escapeHtml(error));
    return '<!doctype html><html><head><meta charset="utf-8">'
        '<title>Anime · AniList sign-in</title>'
        '<style>$_style</style></head><body><div class="card">'
        '<div class="mark ${ok ? 'ok' : 'err'}">${ok ? '✓' : '!'}</div>'
        '<h1>$title</h1><p>$body</p></div></body></html>';
  }

  /// Serves the callback page: the token arrives in the URL fragment, which
  /// only the browser can read, so this page relays it to `/token` on the
  /// local listener.
  static const _bridgePage =
      r'''<!doctype html><html><head><meta charset="utf-8">
<title>Anime · AniList sign-in</title><style>
:root{color-scheme:dark}
body{margin:0;min-height:100vh;display:grid;place-items:center;
background:#050608;color:#f2f3f7;
font:16px/1.6 "Segoe UI Variable",system-ui,sans-serif}
.card{max-width:440px;padding:38px 40px;border:1px solid #1e222b;
border-radius:20px;background:#0b0d12;text-align:center}
.mark{width:38px;height:38px;margin:0 auto 18px;border-radius:50%;
display:grid;place-items:center;font-size:20px;background:#1b2030;
color:#9aa3b2}
.mark.ok{background:#12251b;color:#6ee7a8}
.mark.err{background:#2a1418;color:#ff8f9a}
h1{font-size:22px;margin:0 0 10px;font-weight:600}
p{color:#9aa3b2;margin:0;font-size:14px}
</style></head><body><div class="card">
<div class="mark" id="mark">…</div>
<h1 id="title">Finishing sign-in…</h1>
<p id="body">Return to Anime once this finishes.</p>
</div><script>
(function () {
  var mark = document.getElementById('mark');
  var title = document.getElementById('title');
  var body = document.getElementById('body');
  function show(ok, message) {
    mark.textContent = ok ? '✓' : '!';
    mark.className = 'mark ' + (ok ? 'ok' : 'err');
    title.textContent = ok ? 'You are signed in' : 'Sign-in failed';
    body.textContent = message;
  }
  var params = new URLSearchParams(location.hash.slice(1));
  new URLSearchParams(location.search).forEach(function (value, key) {
    if (!params.has(key)) params.set(key, value);
  });
  var token = params.get('access_token') || '';
  var error = params.get('error_description') || params.get('error') || '';
  if (!token && !error) error = 'AniList did not return a token.';
  fetch('/token', {
    method: 'POST',
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({access_token: token, error: error})
  }).then(function (response) {
    return response.json().catch(function () { return {ok: false}; });
  }).then(function (result) {
    if (result.ok) {
      show(true, 'Close this window and return to Anime.');
    } else {
      show(false, error || 'Close this window and try again.');
    }
  }).catch(function () {
    show(false, 'Could not reach Anime. Close this window and try again.');
  });
})();
</script></body></html>''';
}

final aniListAuthService = AniListAuthService();
