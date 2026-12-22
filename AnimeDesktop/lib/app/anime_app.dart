import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../router/app_router.dart';
import '../mobile/mobile_preview.dart';
import '../mobile/mobile_ui.dart';
import '../services/anilist_auth.dart';
import '../services/local_server.dart';
import '../services/watch_party_service.dart';
import '../state/app_preferences.dart';
import '../state/navigation_state.dart';
import '../state/user_library.dart';
import '../theme/app_theme.dart';
import '../widgets/app_shell.dart';
import '../widgets/quick_search.dart';

class AnimeApp extends StatefulWidget {
  const AnimeApp({super.key});

  @override
  State<AnimeApp> createState() => _AnimeAppState();
}

class _AnimeAppState extends State<AnimeApp> {
  static const _deepLinkChannel = MethodChannel('animewatcher/deeplinks');

  late final GoRouter _router = buildAppRouter();
  late final AppLifecycleListener _lifecycle;
  final NavigationState _navigation = NavigationState();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _router.routerDelegate.addListener(_recordSection);
    HardwareKeyboard.instance.addHandler(_handleKey);
    // Best-effort graceful shutdown when the platform asks the app to exit.
    // The parent-PID watchdog in server.js covers window-close and crashes.
    _lifecycle = AppLifecycleListener(onExitRequested: _handleExitRequest);
    if (MobileUi.isAndroid) {
      _deepLinkChannel.setMethodCallHandler(_onDeepLinkCall);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bootstrap();
      if (MobileUi.isAndroid) _readInitialDeepLink();
    });
  }

  @override
  void dispose() {
    if (MobileUi.isAndroid) {
      _deepLinkChannel.setMethodCallHandler(null);
    }
    _lifecycle.dispose();
    _router.routerDelegate.removeListener(_recordSection);
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _navigation.dispose();
    super.dispose();
  }

  /// MainActivity forwards `animewatcher://` intents here: the launch intent
  /// through `getInitialLink`, later ones through `onLink`.
  Future<Object?> _onDeepLinkCall(MethodCall call) async {
    switch (call.method) {
      case 'onLink':
        final link = call.arguments;
        if (link is String) _handleDeepLink(link);
        return null;
      default:
        return null;
    }
  }

  Future<void> _readInitialDeepLink() async {
    try {
      final link = await _deepLinkChannel.invokeMethod<String>(
        'getInitialLink',
      );
      if (link != null && link.isNotEmpty) _handleDeepLink(link);
    } on Object {
      // No platform channel (tests) or no launch intent.
    }
  }

  /// Routes custom-scheme links without going through Flutter's default deep
  /// linking, which would try to interpret `animewatcher://party/CODE` as an
  /// in-app path.
  ///
  /// * `animewatcher://party/CODE` (and `…/party/room/CODE`) joins a room.
  /// * `animewatcher://anilist-callback?code=…` finishes AniList sign-in.
  void _handleDeepLink(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'animewatcher') return;
    final host = uri.host.toLowerCase();
    if (host == 'anilist-callback') {
      aniListAuthService.handleMobileCallback(uri);
      return;
    }
    if (host != 'party') return;
    final segments = uri.pathSegments
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .toList();
    final rawCode = segments.isNotEmpty
        ? segments.join('/')
        : (uri.queryParameters['code'] ?? '');
    final code = WatchPartyService.cleanRoomCode(rawCode);
    if (code.length < 3) return;
    if (!mounted) return;
    _router.go('/party/room/${Uri.encodeComponent(code)}');
  }

  Future<AppExitResponse> _handleExitRequest() async {
    if (!MobileUi.isAndroid) {
      await LocalServerManager.instance.stop();
    }
    return AppExitResponse.exit;
  }

  void _recordSection() {
    final path = _router.routerDelegate.currentConfiguration.uri.path;
    _navigation.record(path);
  }

  bool _handleKey(KeyEvent event) {
    // Ctrl+K is a desktop shortcut; touch devices use the search controls.
    if (!MobileUi.enabled &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyK &&
        HardwareKeyboard.instance.isControlPressed) {
      _openSearch();
      return true;
    }
    return false;
  }

  void _openSearch() {
    final context = _router.routerDelegate.navigatorKey.currentContext;
    if (context != null) showQuickSearch(context);
  }

  Future<void> _bootstrap() async {
    final token = context.read<AppPreferences>().anilistToken;
    final library = context.read<UserLibrary>();
    if (token != null) {
      // Warm the cache but never block the shell for more than ~1.5s.
      final load = library.ensureLoaded().catchError((_) {});
      await Future.any([
        load,
        Future<void>.delayed(const Duration(seconds: 1)),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 650));
    }
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferences>();

    return ChangeNotifierProvider<NavigationState>.value(
      value: _navigation,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _openSearch,
        },
        child: MaterialApp.router(
          title: 'Anime',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: preferences.themeMode,
          routerConfig: _router,
          builder: (context, child) {
            final content = child ?? const SizedBox.shrink();
            if (MobileUi.enabled) {
              // Mobile routes carry their own adaptive shell (bottom bar or
              // rail) inside the router's Navigator. On a debug Windows build
              // the same tree is rendered inside a phone/tablet frame.
              final mobile = content;
              return MobileUi.previewEnabled
                  ? MobilePreviewFrame(child: mobile)
                  : mobile;
            }
            // The shell lives above the Navigator, so it needs an Overlay of
            // its own: tooltips and the profile menu anchor float in it.
            return Overlay.wrap(
              child: AppShell(
                router: _router,
                bootReady: _ready,
                child: content,
              ),
            );
          },
        ),
      ),
    );
  }
}
