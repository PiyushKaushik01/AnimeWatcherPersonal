import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/app_update_service.dart';
import '../services/connection_test.dart';
import '../services/watch_party_service.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';

class AniListSettingsPage extends StatefulWidget {
  const AniListSettingsPage({super.key});

  @override
  State<AniListSettingsPage> createState() => _AniListSettingsPageState();
}

class _AniListSettingsPageState extends State<AniListSettingsPage> {
  late final TextEditingController _partyUrl;
  late final TextEditingController _partyKey;
  bool _testing = false;
  bool _finished = false;
  int _done = 0;
  int _total = ConnectionTestService.probes.length;
  String _label = '';
  String? _testError;
  List<ConnectionProbeResult> _results = const [];

  bool _partySaved = false;
  bool _updateBusy = false;
  bool _updateChecked = false;
  bool _updateOk = true;
  bool _updateAvailable = false;
  String? _updateMessage;
  AppRelease? _release;

  @override
  void initState() {
    super.initState();
    final prefs = context.read<AppPreferences>();
    _partyUrl = TextEditingController(text: prefs.supabaseUrl);
    _partyKey = TextEditingController(text: prefs.supabaseAnonKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkUpdates(silent: true);
    });
  }

  @override
  void dispose() {
    _partyUrl.dispose();
    _partyKey.dispose();
    super.dispose();
  }

  Future<void> _runConnectionTest() async {
    if (_testing) return;
    final prefs = context.read<AppPreferences>();
    setState(() {
      _testing = true;
      _finished = false;
      _done = 0;
      _label = ConnectionTestService.probes.first.title;
      _testError = null;
      _results = const [];
    });
    try {
      final results = await const ConnectionTestService().run(
        baseUrl: prefs.streamingApiBase,
        autoStart: prefs.autoStartServer,
        projectDir: prefs.serverProjectDir,
        onProgress: (done, total, label, result) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
            _label = label;
            if (result != null) {
              _results = [..._results, result];
            }
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _testing = false;
        _finished = true;
        _results = results;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _finished = true;
        _testError = error.toString();
      });
    }
  }

  Future<void> _saveParty() async {
    await context.read<AppPreferences>().saveWatchPartyConfig(
      url: _partyUrl.text,
      anonKey: _partyKey.text,
    );
    if (!mounted) return;
    watchPartyService.configure(url: _partyUrl.text, key: _partyKey.text);
    setState(() => _partySaved = true);
  }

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
            ? 'Version ${release.version} is available. You are on v$appVersion.'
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

  int get _passed => _results.where((result) => result.ok).length;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final prefs = context.watch<AppPreferences>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final progress = _total == 0 ? null : (_done / _total).clamp(0.0, 1.0);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(53, 50, 53, 72),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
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
              'Check that the app can reach its sources, and keep your watch '
              'party and desktop build up to date.',
              style: TextStyle(
                color: p.textSecondary,
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 30),
            _SettingsCard(
              palette: p,
              icon: Icons.wifi_tethering_rounded,
              title: 'Connection test',
              subtitle:
                  'Plays nothing. It opens five well-known anime through the '
                  'same source order as the player (ReAnime → AniHQ → AniZone '
                  '→ AnimeGG → KickAssAnime), resolves an episode, and fetches '
                  'the first video bytes through the local proxy.',
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: _finished && _testError == null ? 1 : progress,
                    minHeight: 6,
                    backgroundColor: p.surface3,
                    color: _testError != null ? p.danger : p.accent,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _testing
                      ? 'Testing ${(_done + 1).clamp(1, _total)} of $_total · '
                            '$_label'
                      : _testError != null
                      ? 'Test failed: $_testError'
                      : _finished
                      ? (_passed == _total
                            ? 'All $_total titles are playable.'
                            : '$_passed of $_total titles are playable.')
                      : 'Run the test to check every source.',
                  style: TextStyle(
                    color: _testError != null
                        ? p.danger
                        : _finished && _passed < _total
                        ? p.text
                        : p.textSecondary,
                    fontSize: 12.5,
                    height: 1.5,
                    fontWeight: _finished ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                if (_results.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  for (final result in _results) ...[
                    _ProbeRow(palette: p, result: result),
                    const SizedBox(height: 8),
                  ],
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _testing ? null : _runConnectionTest,
                      icon: _testing
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 19),
                      label: Text(
                        _testing
                            ? 'Testing…'
                            : _finished
                            ? 'Test again'
                            : 'Test connection',
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 22),
            _SettingsCard(
              palette: p,
              icon: Icons.groups_outlined,
              title: 'Watch party',
              subtitle:
                  'A room shows who is in it (profile picture and name) and a '
                  'live chat. Messages are deleted 24 hours after they are '
                  'sent. Nothing about playback is shared.',
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _partyUrl,
                        decoration: const InputDecoration(
                          labelText: 'Supabase project URL',
                          hintText: 'https://abcdefgh.supabase.co',
                        ),
                        onChanged: (_) => setState(() => _partySaved = false),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _partyKey,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Supabase anon (public) key',
                          hintText: 'eyJhbGciOi…',
                        ),
                        onChanged: (_) => setState(() => _partySaved = false),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Use the anon key only. It is designed to live in an '
                        'app; row-level security protects the tables. The setup '
                        'SQL ships in supabase/watch_party.sql.',
                        style: TextStyle(
                          color: p.textMuted,
                          fontSize: 11.5,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _saveParty,
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: Text(
                        _partySaved ? 'Saved' : 'Save party settings',
                      ),
                    ),
                    Text(
                      prefs.supabaseUrl.isEmpty
                          ? 'Not configured yet'
                          : (prefs.supabaseAnonKey.isEmpty
                                ? 'Add the anon key to finish'
                                : 'Ready · ${Uri.tryParse(prefs.supabaseUrl)?.host ?? prefs.supabaseUrl}'),
                      style: TextStyle(
                        color: prefs.supabaseAnonKey.isEmpty
                            ? p.textMuted
                            : const Color(0xFF6EE7A8),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 22),
            _SettingsCard(
              palette: p,
              icon: Icons.system_update_alt_rounded,
              title: 'App updates',
              subtitle:
                  'New builds are published as GitHub releases. Check here to '
                  'see whether a newer version is available, then download it '
                  'from the release page.',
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

class _ProbeRow extends StatelessWidget {
  const _ProbeRow({required this.palette, required this.result});

  final AnimePalette palette;
  final ConnectionProbeResult result;

  @override
  Widget build(BuildContext context) {
    final ok = result.ok;
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 10, 15, 10),
      decoration: BoxDecoration(
        color: palette.surface2,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            size: 16,
            color: ok ? const Color(0xFF6EE7A8) : palette.danger,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.probe.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  ok
                      ? '${result.providerLabel} · EP ${result.episode} · '
                            '${result.message}'
                      : result.message,
                  style: TextStyle(
                    color: palette.textMuted,
                    fontSize: 11,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '${result.seconds.toStringAsFixed(1)} s',
            style: TextStyle(
              color: palette.textMuted,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A titled group of related settings, framed like the other glass panels.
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

/// Inline status strip used for the update check.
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
