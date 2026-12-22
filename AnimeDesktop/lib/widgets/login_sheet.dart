import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../models/profile.dart';
import '../services/anilist_auth.dart';
import '../services/anilist_service.dart';
import '../services/file_dialogs.dart';
import '../services/profile_store.dart';
import '../state/app_preferences.dart';
import '../state/user_library.dart';
import '../theme/app_theme.dart';
import 'list_import_flow.dart';
import 'profile_avatar.dart';

/// What the sheet hands back once someone is signed in.
class LoginOutcome {
  const LoginOutcome({required this.message, this.listPath});

  final String message;
  final String? listPath;
}

/// The one way into the app: AniList, or a local account that is mirrored to
/// the app's backend by username.
///
/// [linkTo] opens the sheet focused on connecting AniList to an existing local
/// profile instead of creating a new one.
Future<void> showLoginSheet(BuildContext context, {AppProfile? linkTo}) async {
  final outcome = MobileUi.enabled
      ? await showMobileSheet<LoginOutcome>(
          context,
          builder: (_) => _LoginSheet(linkTo: linkTo, sheet: true),
        )
      : await showDialog<LoginOutcome>(
          context: context,
          barrierColor: Colors.black.withValues(alpha: 0.66),
          builder: (_) => _LoginSheet(linkTo: linkTo),
        );
  if (outcome == null || !context.mounted) return;
  if (outcome.listPath != null) {
    await showImportListFlow(context, presetPath: outcome.listPath);
    if (!context.mounted) return;
  }
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(outcome.message)));
}

Future<void> linkAniListToProfile(BuildContext context, AppProfile profile) =>
    showLoginSheet(context, linkTo: profile);

class _LoginSheet extends StatefulWidget {
  const _LoginSheet({this.linkTo, this.sheet = false});

  final AppProfile? linkTo;

  /// Present as a keyboard-aware bottom sheet instead of a desktop dialog.
  final bool sheet;

  @override
  State<_LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<_LoginSheet> {
  final _username = TextEditingController();
  AppProfile? _linkTarget;
  String? _avatarPath;
  String? _listPath;
  bool _busy = false;
  bool _busyAniList = false;
  String? _status;
  String? _error;
  String? _errorIn;

  bool get _linking => _linkTarget != null;

  @override
  void initState() {
    super.initState();
    _linkTarget = widget.linkTo;
  }

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  Future<void> _signInAniList() async {
    if (_busy) return;
    final prefs = context.read<AppPreferences>();
    setState(() {
      _busy = true;
      _busyAniList = true;
      _error = null;
      _errorIn = null;
      _status = 'Checking your saved AniList session…';
    });

    // A token from an earlier sign-in avoids the browser entirely.
    final saved = _savedToken(prefs);
    if (saved != null) {
      try {
        final viewer = await aniListService.verifyViewer(saved);
        final linkId = _linkTarget?.anilistUserId;
        if (linkId == null || linkId == viewer.id) {
          await _completeAniList(
            prefs,
            AniListAuthSession(token: saved, viewer: viewer),
          );
          return;
        }
      } on Object {
        // Expired or revoked: the browser flow below replaces it.
      }
    }

    if (!mounted) return;
    setState(() => _status = 'Opening AniList in your browser…');
    try {
      final session = await aniListAuthService.authorize(
        onProgress: (message) {
          if (mounted) setState(() => _status = message);
        },
      );
      await _completeAniList(prefs, session);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _busyAniList = false;
        _status = null;
        _error = _friendly(error);
        _errorIn = 'anilist';
      });
    }
  }

  /// The best token already on this PC: the profile being reconnected first,
  /// then any AniList profile, then the last session.
  String? _savedToken(AppPreferences prefs) {
    final ids = [
      if (_linkTarget?.anilistUserId != null) _linkTarget!.anilistUserId!,
      for (final profile in ProfileStore.instance.profiles)
        if (profile.anilistUserId != null) profile.anilistUserId!,
    ];
    for (final id in ids) {
      final token = prefs.savedAniListToken(id);
      if (token != null && token.isNotEmpty) return token;
    }
    final current = prefs.anilistToken;
    return current == null || current.isEmpty ? null : current;
  }

  Future<void> _completeAniList(
    AppPreferences prefs,
    AniListAuthSession session,
  ) async {
    if (!mounted) return;
    setState(() => _status = 'Saving your AniList profile…');
    await prefs.saveAniListAuth(
      userId: session.viewer.id,
      token: session.token,
      user: session.viewer.name,
    );
    final profile = await ProfileStore.instance.signInAniList(
      session.viewer,
      linkTo: _linkTarget,
    );
    if (!mounted) return;
    final library = context.read<UserLibrary>();
    library.clear();
    unawaited(library.ensureLoaded(force: true).catchError((_) {}));
    if (!mounted) return;
    Navigator.pop(
      context,
      LoginOutcome(
        message: 'Signed in as ${profile.name}. Your AniList list is syncing.',
      ),
    );
  }

  Future<void> _continueLocal() async {
    if (_busy) return;
    final typed = _username.text.trim();
    if (typed.length < 2) {
      setState(() {
        _error = 'Enter a username with at least 2 characters.';
        _errorIn = 'local';
      });
      return;
    }
    final key = ProfileStore.cleanUsername(typed);
    setState(() {
      _busy = true;
      _busyAniList = false;
      _error = null;
      _errorIn = null;
      _status = 'Saving your account…';
    });
    try {
      final prefs = context.read<AppPreferences>();
      await prefs.clearAniListSession();
      final profile = await ProfileStore.instance.signInLocal(
        key,
        displayName: typed,
        avatarSourcePath: _avatarPath,
      );
      if (!mounted) return;
      context.read<UserLibrary>().clear();
      Navigator.pop(
        context,
        LoginOutcome(
          message: 'Signed in as ${profile.name}.',
          listPath: _listPath,
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = null;
        _error = _friendly(error);
        _errorIn = 'local';
      });
    }
  }

  Future<void> _useProfile(AppProfile profile) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyAniList = false;
      _error = null;
      _errorIn = null;
      _status = null;
    });
    final prefs = context.read<AppPreferences>();
    final library = context.read<UserLibrary>();
    if (profile.isAniList) {
      final id = profile.anilistUserId;
      final restored = id != null
          ? await prefs.restoreAniListSession(userId: id, user: profile.name)
          : false;
      if (!restored) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _linkTarget = profile;
          _status = 'Sign in to AniList again to reconnect ${profile.name}.';
        });
        return;
      }
      await ProfileStore.instance.setActive(profile.id);
      library.clear();
      unawaited(library.ensureLoaded(force: true).catchError((_) {}));
      if (!mounted) return;
      Navigator.pop(
        context,
        LoginOutcome(
          message: 'Signed in as ${profile.name}. Syncing your AniList list.',
        ),
      );
      return;
    }
    await prefs.clearAniListSession();
    await ProfileStore.instance.setActive(profile.id);
    library.clear();
    if (!mounted) return;
    Navigator.pop(
      context,
      LoginOutcome(message: 'Signed in as ${profile.name}.'),
    );
  }

  Future<void> _pickAvatar() async {
    final file = await pickFile(
      title: 'Choose a profile picture',
      filter: 'Images|*.png;*.jpg;*.jpeg;*.webp;*.bmp',
    );
    if (file != null && mounted) setState(() => _avatarPath = file);
  }

  Future<void> _pickList() async {
    final file = await pickFile(
      title: 'Import an anime list',
      filter: 'MAL XML / AniList CSV|*.xml;*.csv|All files|*.*',
    );
    if (file != null && mounted) setState(() => _listPath = file);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    final store = ProfileStore.instance;
    final profiles = _linking ? const <AppProfile>[] : store.profiles;
    final screen = MediaQuery.sizeOf(context);
    final handle = _username.text.trim().isEmpty
        ? ''
        : ProfileStore.cleanUsername(_username.text);
    final draft = AppProfile(
      id: 'draft',
      name: _username.text.trim(),
      avatarPath: _avatarPath ?? '',
    );

    final content = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 20, 26, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _linking ? 'Connect AniList' : 'Log in',
                              style: TextStyle(
                                color: p.text,
                                fontSize: 27,
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.8,
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              _linking
                                  ? 'AniList asks you to approve this app in '
                                        'your browser, then redirects you back '
                                        'here.'
                                  : 'A profile is the name and picture a '
                                        'watch party sees. Log in with the '
                                        'same username on another PC to get '
                                        'it back.',
                              style: TextStyle(
                                color: p.textSecondary,
                                fontSize: 12.5,
                                height: 1.55,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      IconButton(
                        onPressed: _busy ? null : () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        tooltip: 'Close',
                        style: IconButton.styleFrom(
                          foregroundColor: p.textMuted,
                          backgroundColor: p.surface2,
                          minimumSize: const Size(32, 32),
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                            side: BorderSide(color: p.border),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (profiles.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    _SectionLabel(palette: p, text: 'CONTINUE AS'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final profile in profiles)
                          _ProfileChip(
                            palette: p,
                            profile: profile,
                            onTap: _busy ? null : () => _useProfile(profile),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  _AccountCard(
                    palette: p,
                    mark: const _AniListMark(),
                    title: 'AniList',
                    subtitle: 'Your list, scores and progress sync both ways.',
                    children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : _signInAniList,
                        icon: _busyAniList
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.open_in_browser_rounded,
                                size: 17,
                              ),
                        label: Text(
                          _busyAniList
                              ? 'Waiting for AniList…'
                              : _linking
                              ? 'Authorise in browser'
                              : 'Continue with AniList',
                        ),
                      ),
                      if (_status != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _status!,
                          style: TextStyle(
                            color: p.textSecondary,
                            fontSize: 11.5,
                            height: 1.5,
                          ),
                        ),
                      ],
                      if (_error != null && _errorIn == 'anilist') ...[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: p.danger,
                            fontSize: 11.5,
                            height: 1.5,
                          ),
                        ),
                      ],
                      if (_linkTarget != null && widget.linkTo == null) ...[
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _linkTarget = null;
                                  _status = null;
                                  _error = null;
                                  _errorIn = null;
                                }),
                          style: TextButton.styleFrom(
                            foregroundColor: p.textMuted,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 30),
                          ),
                          child: const Text(
                            'Back to your profiles',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (!_linking) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Row(
                        children: [
                          Expanded(child: Divider(color: p.border)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'OR A LOCAL ACCOUNT',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.3,
                              ),
                            ),
                          ),
                          Expanded(child: Divider(color: p.border)),
                        ],
                      ),
                    ),
                    _AccountCard(
                      palette: p,
                      mark: Icon(
                        Icons.person_outline_rounded,
                        size: 18,
                        color: p.accent,
                      ),
                      title: 'Local account',
                      subtitle: 'No password. Only a username and a picture.',
                      children: [
                        TextField(
                          controller: _username,
                          maxLength: 32,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: 'Username',
                            hintText: 'yourname',
                            prefixText: '@',
                            counterText: '',
                          ),
                          onChanged: (_) => setState(() {
                            _error = null;
                            _errorIn = null;
                          }),
                          onSubmitted: (_) => _continueLocal(),
                        ),
                        if (handle.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Another PC that uses @$handle finds this '
                            'account again.',
                            style: TextStyle(
                              color: p.textMuted,
                              fontSize: 11,
                              height: 1.5,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            ProfileAvatar(
                              profile: draft,
                              size: 46,
                              palette: p,
                              selected: _avatarPath != null,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _busy ? null : _pickAvatar,
                                    icon: const Icon(
                                      Icons.image_outlined,
                                      size: 16,
                                    ),
                                    label: Text(
                                      _avatarPath == null
                                          ? 'Choose picture'
                                          : 'Change picture',
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _avatarPath == null
                                        ? 'Optional. Initials are used by '
                                              'default.'
                                        : _fileName(_avatarPath!),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: p.textMuted,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Icon(
                              Icons.upload_file_rounded,
                              size: 16,
                              color: p.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _listPath == null
                                    ? 'Bring a MAL XML or AniList CSV later'
                                    : _fileName(_listPath!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _listPath == null
                                      ? p.textMuted
                                      : p.textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (_listPath != null)
                              IconButton(
                                onPressed: _busy
                                    ? null
                                    : () => setState(() => _listPath = null),
                                icon: const Icon(Icons.close_rounded, size: 15),
                                tooltip: 'Remove list',
                                style: IconButton.styleFrom(
                                  foregroundColor: p.textMuted,
                                  minimumSize: const Size(26, 26),
                                  padding: EdgeInsets.zero,
                                ),
                              ),
                            TextButton(
                              onPressed: _busy ? null : _pickList,
                              style: TextButton.styleFrom(
                                foregroundColor: p.accent,
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              child: Text(
                                _listPath == null ? 'Add list' : 'Change',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                        if (_error != null && _errorIn == 'local') ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: TextStyle(
                              color: p.danger,
                              fontSize: 11.5,
                              height: 1.5,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: _busy ? null : _continueLocal,
                            child: _busy && !_busyAniList
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text('Continue'),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  Text(
                    'Profiles are shared through the app, so signing in on '
                    'another PC finds the same name and picture. Watch party '
                    'messages delete themselves after 24 hours.',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 10.5,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            );
    if (widget.sheet) {
      return MobileSheetShell(
        maxWidth: 640,
        maxHeightFactor: 0.94,
        child: content,
      );
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: screen.height - 52,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.surface1,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: p.borderStrong),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 48,
                offset: Offset(0, 22),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: content,
          ),
        ),
      ),
    );
  }

  static String _fileName(String path) =>
      path.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty).last;

  static String _friendly(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    // AniList answers some failures with JSON; never show that to a person.
    if (text.startsWith('{') || text.contains('"error"')) {
      return 'AniList did not accept the sign-in. Check the app secret and '
          'try again.';
    }
    return text;
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.palette,
    required this.mark,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final AnimePalette palette;
  final Widget mark;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(17, 15, 17, 15),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: palette.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: mark,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: palette.textMuted,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 15),
        ...children,
      ],
    ),
  );
}

class _ProfileChip extends StatelessWidget {
  const _ProfileChip({
    required this.palette,
    required this.profile,
    required this.onTap,
  });

  final AnimePalette palette;
  final AppProfile profile;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(11),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      hoverColor: palette.accentSoft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 236),
        padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: palette.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ProfileAvatar(profile: profile, size: 28, palette: palette),
            const SizedBox(width: 9),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    profile.isAniList ? 'AniList' : 'Local',
                    style: TextStyle(color: palette.textMuted, fontSize: 9.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.palette, required this.text});

  final AnimePalette palette;
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: palette.textMuted,
      fontSize: 9,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.3,
    ),
  );
}

class _AniListMark extends StatelessWidget {
  const _AniListMark();

  @override
  Widget build(BuildContext context) => Container(
    width: 20,
    height: 20,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF3FA9FF), Color(0xFF1D4ED8)],
      ),
    ),
    alignment: Alignment.center,
    child: const Text(
      'A',
      style: TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w800,
        height: 1,
      ),
    ),
  );
}
