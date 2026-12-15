import 'dart:convert';
import 'dart:io';

import 'anilist_service.dart';

class AniListAuthSession {
  const AniListAuthSession({required this.token, required this.viewer});

  final String token;
  final AniListViewer viewer;
}

/// The authorise-app flow AniList uses for third-party clients: the browser
/// shows AniList's own "authorise this app" screen, and the redirect comes
/// back to a loopback listener this app owns.
///
/// AniList does not offer PKCE, so the client secret has to be presented at
/// the token exchange. The secret never leaves this machine.
class AniListAuthService {
  static const redirect = 'http://127.0.0.1:43821/callback';

  Future<AniListAuthSession> authorize({
    required String clientId,
    required String clientSecret,
    void Function(String status)? onProgress,
  }) async {
    HttpServer? server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        43821,
        shared: false,
      );
      final auth = Uri.https('anilist.co', '/api/v2/oauth/authorize', {
        'client_id': clientId,
        'redirect_uri': redirect,
        'response_type': 'code',
      });
      await Process.run('rundll32', [
        'url.dll,FileProtocolHandler',
        auth.toString(),
      ]);
      onProgress?.call('Waiting for you to authorise Anime on AniList…');
      final request = await server.first.timeout(const Duration(minutes: 3));
      final code = request.uri.queryParameters['code'];
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(
          '<html><body style="font:18px system-ui;background:#0f1014;'
          'color:#f2f3f7;padding:56px">AniList is linked. '
          'You can close this window and return to Anime.</body></html>',
        );
      await request.response.close();
      if (code == null) {
        throw Exception('AniList returned no authorisation code.');
      }
      onProgress?.call('Exchanging the code for a token…');
      final token = await _exchange(clientId, clientSecret, code);
      onProgress?.call('Reading your AniList profile…');
      final viewer = await aniListService.verifyViewer(token);
      return AniListAuthSession(token: token, viewer: viewer);
    } finally {
      await server?.close(force: true);
    }
  }

  Future<String> _exchange(
    String clientId,
    String clientSecret,
    String code,
  ) async {
    final client = HttpClient();
    Future<(Map<String, dynamic>, int)> send({required bool json}) async {
      final request = await client.postUrl(
        Uri.https('anilist.co', '/api/v2/oauth/token'),
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final data = {
        'grant_type': 'authorization_code',
        'client_id': clientId,
        'client_secret': clientSecret,
        'redirect_uri': redirect,
        'code': code,
      };
      if (json) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(data));
      } else {
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        request.write(Uri(queryParameters: data).query);
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      final payload = jsonDecode(text) as Map<String, dynamic>;
      return (payload, response.statusCode);
    }

    try {
      var result = await send(json: true);
      if (result.$1['error'] == 'unsupported_grant_type') {
        result = await send(json: false);
      }
      final payload = result.$1;
      if (result.$2 < 200 || result.$2 >= 300) {
        throw Exception(
          payload['message'] ??
              payload['error_description'] ??
              payload['error'] ??
              'Token exchange failed (HTTP ${result.$2}).',
        );
      }
      final token = payload['access_token'] as String?;
      if (token == null || token.isEmpty) {
        throw Exception('AniList did not return an access token.');
      }
      return token;
    } finally {
      client.close(force: true);
    }
  }
}

final aniListAuthService = AniListAuthService();
