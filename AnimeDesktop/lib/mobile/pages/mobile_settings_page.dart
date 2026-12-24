import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_update_service.dart';
import '../../services/connection_test.dart';
import '../../services/profile_store.dart';
import '../../state/app_preferences.dart';
import '../../theme/app_theme.dart';
import '../../widgets/login_sheet.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/profile_menu.dart';
import '../mobile_ui.dart';
import '../sheets/mobile_profile_dialogs.dart';
import '../widgets/mobile_common.dart';

/// Touch Settings: profile actions, appearance, streaming API base, the real
/// connection test and GitHub update check. Mirrors the desktop
/// `AniListSettingsPage` logic with phone-sized cards and 48dp controls.
class MobileSettingsPage extends StatefulWidget {
  const MobileSettingsPage({super.key});

  @override
  State<MobileSettingsPage> createState() => _MobileSettingsPageState();
}

class _MobileSettingsPageState extends State<MobileSettingsPage> {
  late final TextEditingController _apiBase;
  late final TextEditingController _mangaUrl;
  bool _savingBase = false;
  String? _baseMessage;
  bool _baseOk = true;
  bool _savingMangaUrl = false;
  String? _mangaUrlMessage;
  bool _mangaUrlOk = true;

  bool _testing = false;
  bool _finished = false;
  int _done = 0;
  int _total = ConnectionTestService.probes.length;
  String _label = '';
  String? _testError;
  List<ConnectionProbeResult> _results = const [];

  bool _updateBusy = false;
  bool _updateChecked = false;
  bool _updateOk = true;
  bool _updateAvailable = false;
  bool _installingUpdate = false;
  double? _updateProgress;
  String? _updateMessage;
  AppRelease? _release;

  @override
  void initState() {
    super.initState();
    _apiBase = TextEditingController(
      text: context.read<AppPreferences>().streamingApiBase,
    );
    _mangaUrl = TextEditingController(
      text: context.read<AppPreferences>().mangaWebsiteUrl,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkUpdates(silent: true);
    });
  }

  @override
  void dispose() {
    _apiBase.dispose();
    _mangaUrl.dispose();
    super.dispose();
  }

  Future<void> _saveMangaUrl() async {
    if (_savingMangaUrl) return;
    setState(() {
      _savingMangaUrl = true;
      _mangaUrlMessage = null;
    });
    try {
      final prefs = context.read<AppPreferences>();
      await prefs.saveMangaWebsiteUrl(_mangaUrl.text);
      if (!mounted) return;
      setState(() {
        _savingMangaUrl = false;
        _mangaUrlOk = true;
        _mangaUrl.text = prefs.mangaWebsiteUrl;
        _mangaUrlMessage = 'Saved. Manga opens ${prefs.mangaWebsiteUrl}.';
      });
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() {
        _savingMangaUrl = false;
        _mangaUrlOk = false;
        _mangaUrlMessage = error.message;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _savingMangaUrl = false;
        _mangaUrlOk = false;
        _mangaUrlMessage = 'Could not save website URL: $error';
      });
    }
  }

  Future<void> _saveBase() async {
    if (_savingBase) return;
    final prefs = context.read<AppPreferences>();
    final value = _apiBase.text.trim();
    if (value.isEmpty) {
      setState(() {
        _baseOk = false;
        _baseMessage = 'Enter the streaming API address.';
      });
      return;
    }
    setState(() {
      _savingBase = true;
      _baseMessage = null;
    });
    await prefs.saveStreamingApiBase(value);
    if (!mounted) return;
    setState(() {
      _savingBase = false;
      _baseOk = true;
      _apiBase.text = prefs.streamingApiBase;
      _baseMessage = 'Saved. The player now uses ${prefs.streamingApiBase}.';
    });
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

  Future<void> _checkUpdates({bool silent = false}) async {
    if (_updateBusy || _installingUpdate) return;
    setState(() {
      _updateBusy = true;
      if (!silent) _updateMessage = null;
    });
    try {
      final release = await appUpdateService.fetchLatest(android: true);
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
            ? 'Version ${release.version} is available. You are on '
                  'v$appVersion.'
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

  Future<void> _installUpdate() async {
    final release = _release;
    if (release == null || _installingUpdate) return;
    if (!MobileUi.isAndroid || !release.canInstallAndroid) {
      await _openUrl(release.downloadUrl ?? release.pageUrl);
      return;
    }
    setState(() {
      _installingUpdate = true;
      _updateOk = true;
      _updateProgress = 0;
      _updateMessage = 'Preparing update…';
    });
    try {
      final result = await appUpdateService.downloadAndInstallAndroidUpdate(
        release,
        onStatus: (status) {
          if (!mounted) return;
          setState(() => _updateMessage = status);
        },
        onProgress: (received, total) {
          if (!mounted) return;
          final megabytes = (received / (1024 * 1024)).toStringAsFixed(1);
          setState(() {
            _updateProgress = total > 0
                ? (received / total).clamp(0.0, 1.0)
                : null;
            _updateMessage = total > 0
                ? 'Downloading v${release.version} — $megabytes / '
                      '${(total / (1024 * 1024)).toStringAsFixed(1)} MB'
                : 'Downloading v${release.version} — $megabytes MB';
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _installingUpdate = false;
        _updateProgress = null;
        _updateMessage = result == AndroidUpdateResult.needsPermission
            ? 'Allow AnimeWatcher to install apps on the screen that just '
                  'opened, then tap Install ${release.version} again.'
            : 'Install prompt opened. Confirm it to finish updating to '
                  'v${release.version}.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _installingUpdate = false;
        _updateProgress = null;
        _updateOk = false;
        _updateMessage = 'Update failed: $error';
      });
    }
  }

  Future<void> _openUrl(String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('No browser accepted the link.');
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
    final width = MediaQuery.sizeOf(context).width;
    final gutter = mobileGutter(width);
    final store = ProfileStore.instance;

    return Scaffold(
      backgroundColor: p.background,
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.only(bottom: mobileBottomInset(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MobilePageTitle(
              leading: MobileGlassBackButton(),
              title: 'Settings',
              subtitle:
                  'Account, appearance, streaming server and app updates.',
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _MobileSettingsCard(
                    palette: p,
                    icon: Icons.person_rounded,
                    title: 'Account',
                    subtitle:
                        'Profiles keep each viewer’s list and history '
                        'separate on this device.',
                    children: [
                      ListenableBuilder(
                        listenable: store,
                        builder: (context, _) {
                          final active = store.active;
                          if (active == null) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'No profile is signed in.',
                                  style: TextStyle(
                                    color: p.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                SizedBox(
                                  height: 50,
                                  child: FilledButton.icon(
                                    onPressed: () => showLoginSheet(context),
                                    icon: const Icon(
                                      Icons.login_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Sign in or create'),
                                  ),
                                ),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  ProfileAvatar(
                                    profile: active,
                                    size: 52,
                                    palette: p,
                                    selected: true,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          active.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: p.text,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          active.label,
                                          style: TextStyle(
                                            color: p.textMuted,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              _AccountActionGroup(
                                actions: [
                                  _AccountAction(
                                    icon: Icons.edit_outlined,
                                    label: 'Edit profile',
                                    onTap: () =>
                                        showProfileEditor(context, active),
                                  ),
                                  _AccountAction(
                                    icon: Icons.swap_horiz_rounded,
                                    label: 'Switch profile',
                                    onTap: () => showProfileSwitcher(context),
                                  ),
                                  _AccountAction(
                                    icon: Icons.person_add_alt_rounded,
                                    label: 'Add account',
                                    onTap: () => showLoginSheet(context),
                                  ),
                                  _AccountAction(
                                    icon: Icons.logout_rounded,
                                    label: 'Sign out',
                                    onTap: () => signOut(context),
                                  ),
                                  _AccountAction(
                                    icon: Icons.delete_outline_rounded,
                                    label: 'Remove profile',
                                    danger: true,
                                    onTap: () =>
                                        removeMobileProfile(context, active),
                                  ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _MobileSettingsCard(
                    palette: p,
                    icon: Icons.menu_book_rounded,
                    title: 'Manga website',
                    subtitle:
                        'Choose the website opened inside the Manga section.',
                    children: [
                      TextField(
                        controller: _mangaUrl,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _saveMangaUrl(),
                        style: TextStyle(color: p.text, fontSize: 14),
                        decoration: InputDecoration(
                          labelText: 'Website URL',
                          hintText: 'https://comix.ws',
                          hintStyle: TextStyle(color: p.textMuted),
                          labelStyle: TextStyle(color: p.textSecondary),
                          prefixIcon: Icon(
                            Icons.link_rounded,
                            size: 19,
                            color: p.textMuted,
                          ),
                          filled: true,
                          fillColor: p.surface2,
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: p.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: p.accent, width: 1.4),
                          ),
                        ),
                      ),
                      if (_mangaUrlMessage != null) ...[
                        const SizedBox(height: 9),
                        Text(
                          _mangaUrlMessage!,
                          style: TextStyle(
                            color: _mangaUrlOk ? p.textSecondary : p.danger,
                            fontSize: 12,
                            height: 1.45,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: _savingMangaUrl ? null : _saveMangaUrl,
                          icon: const Icon(Icons.save_outlined, size: 18),
                          label: Text(
                            _savingMangaUrl ? 'Saving…' : 'Save manga website',
                          ),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _MobileSettingsCard(
                    palette: p,
                    icon: Icons.dark_mode_rounded,
                    title: 'Appearance',
                    subtitle:
                        'Switch between the dark and light palettes. Every '
                        'screen follows this choice.',
                    children: [
                      _ToggleRow(
                        icon: prefs.themeMode == ThemeMode.dark
                            ? Icons.dark_mode_outlined
                            : Icons.light_mode_outlined,
                        title: prefs.themeMode == ThemeMode.dark
                            ? 'Dark theme'
                            : 'Light theme',
                        subtitle: prefs.themeMode == ThemeMode.dark
                            ? 'Pure black with periwinkle accents'
                            : 'Warm paper palette',
                        value: prefs.themeMode == ThemeMode.dark,
                        onChanged: (_) => prefs.toggleTheme(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _MobileSettingsCard(
                    palette: p,
                    icon: Icons.dns_rounded,
                    title: 'Streaming API',
                    subtitle: MobileUi.isAndroid
                        ? 'AnimeWatcher runs its local Node streaming server '
                              'on this phone. Keep localhost for on-device '
                              'playback, or enter another server URL below.'
                        : 'The player reads episodes and streams from this '
                              'Anivexa API address.',
                    children: [
                      TextField(
                        controller: _apiBase,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _saveBase(),
                        style: TextStyle(color: p.text, fontSize: 14),
                        decoration: InputDecoration(
                          labelText: 'API base URL',
                          hintText: 'https://anime-api.example.com',
                          hintStyle: TextStyle(
                            color: p.textMuted,
                            fontSize: 14,
                          ),
                          labelStyle: TextStyle(color: p.textSecondary),
                          prefixIcon: Icon(
                            Icons.link_rounded,
                            size: 19,
                            color: p.textMuted,
                          ),
                          filled: true,
                          fillColor: p.surface2,
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: p.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: p.accent, width: 1.4),
                          ),
                        ),
                      ),
                      if (_baseMessage != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _baseMessage!,
                          style: TextStyle(
                            color: _baseOk ? p.textSecondary : p.danger,
                            fontSize: 12,
                            height: 1.45,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: _savingBase || _testing ? null : _saveBase,
                          icon: const Icon(Icons.save_outlined, size: 18),
                          label: const Text('Save API address'),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _MobileSettingsCard(
                    palette: p,
                    icon: Icons.wifi_tethering_rounded,
                    title: 'Connection test',
                    subtitle:
                        'Plays nothing. It opens five well-known anime through '
                        'the same source order as the player (ReAnime → AniHQ '
                        '→ AniZone → AnimeGG → KickAssAnime), resolves an '
                        'episode, and fetches the first video bytes.',
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _finished && _testError == null
                              ? 1
                              : (_total == 0
                                    ? null
                                    : (_done / _total).clamp(0.0, 1.0)),
                          minHeight: 6,
                          backgroundColor: p.surface3,
                          color: _testError != null ? p.danger : p.accent,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _testing
                            ? 'Testing ${(_done + 1).clamp(1, _total)} of '
                                  '$_total · $_label'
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
                          fontWeight: _finished
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      if (_results.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        for (final result in _results) ...[
                          _MobileProbeRow(palette: p, result: result),
                          const SizedBox(height: 8),
                        ],
                      ],
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: _testing ? null : _runConnectionTest,
                          icon: _testing
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.play_arrow_rounded, size: 19),
                          label: Text(
                            _testing
                                ? 'Testing…'
                                : _finished
                                ? 'Test again'
                                : 'Test connection',
                          ),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _MobileSettingsCard(
                    palette: p,
                    icon: Icons.system_update_alt_rounded,
                    title: 'App updates',
                    subtitle: MobileUi.isAndroid
                        ? 'New builds are published as GitHub releases. '
                              'Check here for a newer version, then install '
                              'it right inside the app: the APK is downloaded, '
                              'verified and handed to the Android installer.'
                        : 'New builds are published as GitHub releases. Check '
                              'here to see whether a newer version is '
                              'available, then open it from the release page.',
                    children: [
                      _MobileStatusPanel(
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
                      if (_installingUpdate) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: _updateProgress,
                            minHeight: 6,
                            backgroundColor: p.surface3,
                            color: p.accent,
                          ),
                        ),
                      ],
                      if (_release != null &&
                          _release!.notes.isNotEmpty &&
                          _updateAvailable) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(13, 11, 15, 11),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: p.border),
                          ),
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
                      ],
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: _updateBusy || _installingUpdate
                              ? null
                              : () => _checkUpdates(),
                          icon: _updateBusy
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(
                            _updateBusy
                                ? 'Checking GitHub…'
                                : 'Check for updates',
                          ),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      if (_updateAvailable && _release != null) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: _installingUpdate
                                ? null
                                : (MobileUi.isAndroid &&
                                      _release!.canInstallAndroid)
                                ? _installUpdate
                                : () => _openUrl(
                                    _release!.downloadUrl ??
                                        _release!.pageUrl,
                                  ),
                            icon: _installingUpdate
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(
                                    MobileUi.isAndroid &&
                                            _release!.canInstallAndroid
                                        ? Icons.system_update_alt_rounded
                                        : Icons.download_rounded,
                                    size: 18,
                                  ),
                            label: Text(
                              _installingUpdate
                                  ? 'Updating…'
                                  : (MobileUi.isAndroid &&
                                        _release!.canInstallAndroid)
                                  ? 'Install ${_release!.version}'
                                  : _release!.assetName == null
                                  ? 'Open release page'
                                  : 'Download ${_release!.version}',
                            ),
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (_release != null) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _installingUpdate
                                ? null
                                : () => _openUrl(_release!.pageUrl),
                            icon: const Icon(
                              Icons.open_in_new_rounded,
                              size: 16,
                            ),
                            label: const Text('Release notes'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 44),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        'Repository: github.com/${AppUpdateService.repository}',
                        style: TextStyle(color: p.textMuted, fontSize: 11.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Center(
                    child: Text(
                      'AnimeWatcher · v$appVersion'
                      '${appBuildNumber.isEmpty ? '' : ' (build $appBuildNumber)'}',
                      style: TextStyle(color: p.textMuted, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountAction {
  const _AccountAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;
}

/// Compact grouped rows used on every width so profile actions stay plainly
/// readable instead of stretching into oversized tiles or buttons.
class _AccountActionGroup extends StatelessWidget {
  const _AccountActionGroup({required this.actions});

  final List<_AccountAction> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: p.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: p.border),
            _AccountActionRow(action: actions[i]),
          ],
        ],
      ),
    );
  }
}

class _AccountActionRow extends StatelessWidget {
  const _AccountActionRow({required this.action});

  final _AccountAction action;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final color = action.danger ? p.danger : p.text;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: action.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  action.icon,
                  size: 19,
                  color: action.danger ? p.danger : p.textSecondary,
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    action.label,
                    style: TextStyle(
                      color: color,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: action.danger
                      ? p.danger.withValues(alpha: 0.65)
                      : p.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: p.surface2,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(13),
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: p.border),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: p.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(color: p.textMuted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: const Color(0xFF0A1020),
                activeTrackColor: p.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSettingsCard extends StatelessWidget {
  const _MobileSettingsCard({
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
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.border),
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
                  color: p.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 18, color: p.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}

class _MobileStatusPanel extends StatelessWidget {
  const _MobileStatusPanel({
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
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(13, 11, 14, 11),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: color),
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

class _MobileProbeRow extends StatelessWidget {
  const _MobileProbeRow({required this.palette, required this.result});

  final AnimePalette palette;
  final ConnectionProbeResult result;

  @override
  Widget build(BuildContext context) {
    final ok = result.ok;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: palette.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            size: 17,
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
                      ? '${result.providerLabel} · ${result.message}'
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
          const SizedBox(width: 8),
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
