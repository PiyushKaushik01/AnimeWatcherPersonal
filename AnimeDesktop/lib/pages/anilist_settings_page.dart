import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import '../services/anilist_service.dart';
import '../services/app_update_service.dart';
import '../services/local_server.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';

class AniListSettingsPage extends StatefulWidget {
  const AniListSettingsPage({super.key});
  @override
  State<AniListSettingsPage> createState() => _AniListSettingsPageState();
}

class _AniListSettingsPageState extends State<AniListSettingsPage> {
  late final TextEditingController _client;
  late final TextEditingController _api;
  late final TextEditingController _serverDir;
  final _secret = TextEditingController();
  bool _busy = false;
  bool _apiBusy = false;
  String? _message;
  String? _apiMessage;
  bool _apiOk = true;
  bool _updateBusy = false;
  bool _updateChecked = false;
  bool _updateOk = true;
  bool _updateAvailable = false;
  String? _updateMessage;
  AppRelease? _release;
  static const _redirect = 'http://127.0.0.1:43821/callback';
  @override
  void initState() {
    super.initState();
    final prefs = context.read<AppPreferences>();
    _client = TextEditingController(text: prefs.anilistClientId);
    _api = TextEditingController(text: prefs.streamingApiBase);
    _serverDir = TextEditingController(text: prefs.serverProjectDir);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkUpdates(silent: true);
    });
  }

  @override
  void dispose() {
    _client.dispose();
    _secret.dispose();
    _api.dispose();
    _serverDir.dispose();
    super.dispose();
  }

  Future<void> _saveApi() async {
    final prefs = context.read<AppPreferences>();
    await prefs.saveStreamingApiBase(_api.text);
    await prefs.saveServerProjectDir(_serverDir.text);
    if (!mounted) return;
    _api.text = prefs.streamingApiBase;
    _serverDir.text = prefs.serverProjectDir;
    setState(() {
      _apiMessage = 'Saved · ${prefs.streamingApiBase}';
      _apiOk = true;
    });
  }

  Future<void> _testApi() => _checkServer(autoStart: null);

  Future<void> _startServer() => _checkServer(autoStart: true);

  /// Saves the current server fields, then asks the lifecycle manager to
  /// check the API and (when allowed) start `node server.js`.
  Future<void> _checkServer({required bool? autoStart}) async {
    setState(() {
      _apiBusy = true;
      _apiMessage = null;
    });
    final prefs = context.read<AppPreferences>();
    await prefs.saveStreamingApiBase(_api.text);
    await prefs.saveServerProjectDir(_serverDir.text);
    if (!mounted) return;
    _api.text = prefs.streamingApiBase;
    _serverDir.text = prefs.serverProjectDir;
    final result = await LocalServerManager.instance.ensureRunning(
      baseUrl: prefs.streamingApiBase,
      autoStart: autoStart ?? prefs.autoStartServer,
      projectDir: prefs.serverProjectDir,
    );
    if (!mounted) return;
    setState(() {
      _apiBusy = false;
      _apiOk = result.running;
      _apiMessage =
          result.message ??
          (result.running
              ? 'Streaming server reachable at ${prefs.streamingApiBase}'
              : 'No response from ${prefs.streamingApiBase}.');
    });
  }

  /// Asks GitHub for the latest release and compares it with this build.
  Future<void> _checkUpdates({bool silent = false}) async {
    if (_updateBusy) return;
    setState(() {
      _updateBusy = true;
      if (!silent) _updateMessage = null;
    });
    try {
      final release = await appUpdateService.fetchLatest();
      if (!mounted) return;
      final available =
          release != null && AppUpdateService.isNewer(release.version);
      setState(() {
        _updateBusy = false;
        _updateChecked = true;
        _updateOk = true;
        _release = release;
        _updateAvailable = available;
        _updateMessage = release == null
            ? 'No releases have been published yet. '
                  'You are on v$appVersion, the latest build.'
            : available
            ? 'Version ${release.version} is available. '
                  'You are on v$appVersion.'
            : 'You are up to date on v$appVersion. '
                  'The latest release is ${release.version}.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _updateBusy = false;
        _updateChecked = true;
        _updateOk = false;
        _updateAvailable = false;
        _updateMessage = 'Could not check GitHub: $error';
      });
    }
  }

  Future<void> _openUrl(String url) async {
    try {
      await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
    } on Object {
      if (!mounted) return;
      setState(() {
        _updateOk = false;
        _updateMessage = 'Could not open a browser. Visit $url';
      });
    }
  }

  Future<void> _authorize() async {
    final id = _client.text.trim(), secret = _secret.text.trim();
    if (id.isEmpty || secret.isEmpty) {
      setState(
        () => _message = 'Enter both AniList client ID and client secret.',
      );
      return;
    }
    final prefs = context.read<AppPreferences>();
    await prefs.saveAniListClientId(id);
    HttpServer? server;
    setState(() => _busy = true);
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        43821,
        shared: false,
      );
      final auth = Uri.https('anilist.co', '/api/v2/oauth/authorize', {
        'client_id': id,
        'redirect_uri': _redirect,
        'response_type': 'code',
      });
      await Process.run('rundll32', [
        'url.dll,FileProtocolHandler',
        auth.toString(),
      ]);
      if (mounted) {
        setState(
          () => _message = 'Waiting for AniList approval in your browser…',
        );
      }
      final request = await server.first.timeout(const Duration(minutes: 3));
      final code = request.uri.queryParameters['code'];
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<html><body style="font:18px sans-serif;background:#101010;color:white;padding:48px">AniList linked. You may close this window.</body></html>',
      );
      await request.response.close();
      if (code == null) {
        throw Exception(
          'AniList authorization was cancelled or returned no code.',
        );
      }
      final tokenResult = await _exchangeToken(id, secret, code);
      final payload = tokenResult.$1;
      if (tokenResult.$2 < 200 || tokenResult.$2 >= 300) {
        throw Exception(
          'AniList token exchange HTTP ${tokenResult.$2}; Content-Type: ${payload['_contentType']}; ${payload['message'] ?? payload['error'] ?? 'Unknown response'}',
        );
      }
      final token = payload['access_token'] as String?;
      if (token == null) {
        throw Exception('AniList did not return an access token.');
      }
      final user = await aniListService.verifyToken(token);
      await prefs.saveAniListAuth(clientId: id, token: token, user: user);
      if (mounted) setState(() => _message = 'Connected as $user');
    } catch (e) {
      if (mounted) {
        setState(() => _message = 'AniList authorization failed: $e');
      }
    } finally {
      await server?.close(force: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(Map<String, dynamic>, int)> _exchangeToken(
    String id,
    String secret,
    String code,
  ) async {
    final client = HttpClient();
    Future<(Map<String, dynamic>, int)> send({required bool json}) async {
      final req = await client.postUrl(
        Uri.https('anilist.co', '/api/v2/oauth/token'),
      );
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final data = {
        'grant_type': 'authorization_code',
        'client_id': id,
        'client_secret': secret,
        'redirect_uri': _redirect,
        'code': code,
      };
      if (json) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(data));
      } else {
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        req.write(Uri(queryParameters: data).query);
      }
      final response = await req.close();
      final text = await response.transform(utf8.decoder).join();
      final payload = (jsonDecode(text) as Map<String, dynamic>)
        ..['_contentType'] = json
            ? 'application/json'
            : 'application/x-www-form-urlencoded';
      return (payload, response.statusCode);
    }

    try {
      var result = await send(json: true);
      if (result.$1['error'] == 'unsupported_grant_type') {
        result = await send(json: false);
      }
      return result;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final prefs = context.watch<AppPreferences>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(53, 50, 53, 72),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Settings',
              style: TextStyle(
                color: isDark ? const Color(0xFFFAFAFA) : p.text,
                fontSize: 52,
                height: 1.05,
                fontWeight: FontWeight.w800,
                letterSpacing: -2.1,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Manage your AniList connection and the local streaming API '
              'that powers episode playback.',
              style: TextStyle(
                color: p.textSecondary,
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 30),
            _SettingsCard(
              palette: p,
              icon: Icons.account_circle_outlined,
              title: 'AniList account',
              subtitle: prefs.anilistUser == null
                  ? 'Link AniList to view your list and sync status changes.'
                  : 'Connected as ${prefs.anilistUser}',
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _client,
                        decoration: const InputDecoration(
                          labelText: 'AniList OAuth client ID',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _secret,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'AniList OAuth client secret',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Register this exact redirect URL in your AniList app: '
                        '$_redirect',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _authorize,
                      icon: const Icon(Icons.open_in_browser, size: 18),
                      label: Text(
                        _busy ? 'Waiting for AniList…' : 'Link AniList',
                      ),
                    ),
                    if (prefs.anilistUser != null)
                      TextButton(
                        onPressed: () =>
                            context.read<AppPreferences>().unlinkAniList(),
                        child: const Text('Unlink account'),
                      ),
                  ],
                ),
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      _message!,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 22),
            _SettingsCard(
              palette: p,
              icon: Icons.dns_outlined,
              title: 'Streaming server',
              subtitle:
                  'Episodes are resolved and proxied by the local Anivexa '
                  'API. The app can start "node server.js" with the app and '
                  'stop it on quit, or you can run it yourself in the project '
                  'folder.',
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _api,
                        decoration: const InputDecoration(
                          labelText: 'API base URL',
                          hintText: 'http://localhost:4000',
                        ),
                        onSubmitted: (_) => _saveApi(),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Used for /episodes, /watch, /map and the /proxy '
                        'stream relay.',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _serverDir,
                        decoration: const InputDecoration(
                          labelText: 'Project folder containing server.js',
                          hintText: 'Auto-detected from the app location',
                        ),
                        onSubmitted: (_) => _saveApi(),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Only needed when the server folder is not a parent '
                        'of the app.',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _SettingsSwitch(
                  palette: p,
                  icon: Icons.play_circle_outline,
                  title: 'Start the local server with the app',
                  subtitle:
                      'Only for localhost. The app stops the server it '
                      'started; a server you started yourself is never '
                      'stopped.',
                  value: prefs.autoStartServer,
                  onChanged: (value) =>
                      context.read<AppPreferences>().setAutoStartServer(value),
                ),
                const SizedBox(height: 14),
                ListenableBuilder(
                  listenable: LocalServerManager.instance,
                  builder: (context, _) {
                    final status = LocalServerManager.instance.status;
                    if (status.phase == LocalServerPhase.unknown) {
                      return const SizedBox.shrink();
                    }
                    final color = switch (status.phase) {
                      LocalServerPhase.managed ||
                      LocalServerPhase.running => const Color(0xFF6EE7A8),
                      LocalServerPhase.failed => p.danger,
                      _ => p.textMuted,
                    };
                    return _StatusPanel(
                      palette: p,
                      color: color,
                      icon: switch (status.phase) {
                        LocalServerPhase.managed ||
                        LocalServerPhase.running => Icons.check_circle_outline,
                        LocalServerPhase.failed => Icons.error_outline,
                        _ => Icons.dns_outlined,
                      },
                      text:
                          status.message ??
                          'Streaming server: ${status.phase.name}',
                    );
                  },
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _apiBusy ? null : _saveApi,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Save server'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _apiBusy ? null : _testApi,
                      icon: _apiBusy
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering, size: 18),
                      label: Text(_apiBusy ? 'Checking…' : 'Test connection'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _apiBusy ? null : _startServer,
                      icon: const Icon(Icons.play_arrow_rounded, size: 19),
                      label: const Text('Start server'),
                    ),
                  ],
                ),
                if (_apiMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: _StatusPanel(
                      palette: p,
                      color: _apiOk ? const Color(0xFF6EE7A8) : p.danger,
                      icon: _apiOk
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      text: _apiMessage!,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 22),
            _SettingsCard(
              palette: p,
              icon: Icons.system_update_alt_rounded,
              title: 'App updates',
              subtitle:
                  'New builds are published as GitHub releases. Check here '
                  'to see whether a newer version is available, then download '
                  'it from the release page.',
              children: [
                _StatusPanel(
                  palette: p,
                  color: !_updateChecked
                      ? p.textMuted
                      : !_updateOk
                      ? p.danger
                      : _updateAvailable
                      ? p.accent
                      : const Color(0xFF6EE7A8),
                  icon: _updateBusy
                      ? Icons.sync_rounded
                      : !_updateChecked
                      ? Icons.info_outline
                      : !_updateOk
                      ? Icons.error_outline
                      : _updateAvailable
                      ? Icons.arrow_circle_up_rounded
                      : Icons.check_circle_outline,
                  text: _updateMessage ?? 'Current version: v$appVersion',
                ),
                if (_release != null &&
                    _release!.notes.isNotEmpty &&
                    _updateAvailable) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 170),
                    padding: const EdgeInsets.fromLTRB(13, 11, 15, 11),
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: p.border),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        _release!.notes,
                        maxLines: 8,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 11.5,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _updateBusy ? null : () => _checkUpdates(),
                      icon: _updateBusy
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(
                        _updateBusy ? 'Checking GitHub…' : 'Check for updates',
                      ),
                    ),
                    if (_updateAvailable && _release != null)
                      OutlinedButton.icon(
                        onPressed: () => _openUrl(
                          _release!.downloadUrl ?? _release!.pageUrl,
                        ),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(
                          _release!.assetName == null
                              ? 'Open download'
                              : 'Download ${_release!.version}',
                        ),
                      ),
                    if (_release != null)
                      TextButton.icon(
                        onPressed: () => _openUrl(_release!.pageUrl),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Release notes'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Repository: github.com/${AppUpdateService.repository}',
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A titled group of related settings, framed like the other glass panels so
/// the page reads as two clear sections instead of one long form.
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.palette,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final AnimePalette palette;
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(26, 24, 26, 26),
    decoration: BoxDecoration(
      color: palette.glass,
      border: Border.all(color: palette.glassBorder),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: palette.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 18, color: palette.accent),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 12.5,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        ...children,
      ],
    ),
  );
}

/// A switch row with an icon well and descriptive subtitle, sized to sit
/// inside a settings card rather than a full-width list tile.
class _SettingsSwitch extends StatelessWidget {
  const _SettingsSwitch({
    required this.palette,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final AnimePalette palette;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      children: [
        Icon(icon, size: 18, color: palette.textSecondary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 11.5,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Switch(value: value, onChanged: onChanged),
      ],
    ),
  );
}

/// Inline status strip used for both the lifecycle message and the result of
/// the last connection test.
class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.palette,
    required this.color,
    required this.icon,
    required this.text,
  });

  final AnimePalette palette;
  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(13, 11, 15, 11),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ),
      ],
    ),
  );
}
