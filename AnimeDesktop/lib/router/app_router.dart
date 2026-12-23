import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../mobile/mobile_shell.dart';
import '../mobile/mobile_ui.dart';
import '../mobile/pages/mobile_browse_page.dart';
import '../mobile/pages/mobile_details_page.dart';
import '../mobile/pages/mobile_history_page.dart';
import '../mobile/pages/mobile_home_page.dart';
import '../mobile/pages/mobile_library_page.dart';
import '../mobile/pages/mobile_settings_page.dart';
import '../pages/browse_page.dart';
import '../pages/home_page.dart';
import '../pages/manga_page.dart';
import '../pages/media_library_pages.dart';
import '../pages/anilist_settings_page.dart';
import '../pages/player_page.dart';

GoRouter buildAppRouter() =>
    MobileUi.enabled ? _buildMobileRouter() : _buildDesktopRouter();

GoRouter _buildDesktopRouter() => GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      pageBuilder: (context, state) => _page(state, const HomePage()),
    ),
    GoRoute(
      path: '/browse',
      pageBuilder: (context, state) => _page(state, const BrowsePage()),
    ),
    GoRoute(
      path: '/my-list',
      pageBuilder: (context, state) => _page(state, const MyListPage()),
    ),
    GoRoute(
      path: '/manga',
      pageBuilder: (context, state) => _page(state, const MangaPage()),
    ),
    GoRoute(
      path: '/history',
      pageBuilder: (context, state) => _page(state, const HistoryPage()),
    ),
    GoRoute(
      path: '/view/:id',
      pageBuilder: (context, state) =>
          _page(state, AnimeDetailsPage(id: state.pathParameters['id'] ?? '0')),
    ),
    GoRoute(
      path: '/player/:id',
      pageBuilder: (context, state) => _page(
        state,
        PlayerPage(
          mediaId: state.pathParameters['id'] ?? '0',
          startEpisode: int.tryParse(state.uri.queryParameters['ep'] ?? ''),
        ),
      ),
    ),
    GoRoute(
      path: '/settings',
      pageBuilder: (context, state) =>
          _page(state, const AniListSettingsPage()),
    ),
    GoRoute(path: '/search', redirect: (context, state) => '/browse'),
  ],
);

/// Mobile routes share one adaptive shell: a frosted bottom bar on phones and
/// a navigation rail from 600dp. The shell itself decides when chrome is
/// hidden (detail pushes, player) from the current location.
GoRouter _buildMobileRouter() {
  late final GoRouter router;
  router = GoRouter(
    initialLocation: '/',
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            MobileShell(router: router, location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MobileHomePage()),
          ),
          GoRoute(
            path: '/browse',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MobileBrowsePage()),
          ),
          GoRoute(
            path: '/my-list',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MobileMyListPage()),
          ),
          GoRoute(
            path: '/history',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MobileHistoryPage()),
          ),
          GoRoute(
            path: '/manga',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MangaPage()),
          ),
          GoRoute(
            path: '/view/:id',
            pageBuilder: (context, state) => _mobilePage(
              state,
              MobileDetailsPage(id: state.pathParameters['id'] ?? '0'),
            ),
          ),
          GoRoute(
            path: '/player/:id',
            pageBuilder: (context, state) => _mobilePage(
              state,
              PlayerPage(
                mediaId: state.pathParameters['id'] ?? '0',
                startEpisode: int.tryParse(
                  state.uri.queryParameters['ep'] ?? '',
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MobileSettingsPage()),
          ),
          GoRoute(path: '/search', redirect: (context, state) => '/browse'),
        ],
      ),
    ],
  );
  return router;
}

/// Mobile pushes use a platform-style slide/fade so tapping a poster feels
/// native; root tabs get a quick cross-fade instead of a hard cut.
Page<void> _mobilePage(GoRouterState state, Widget child) {
  final path = state.uri.path;
  final root =
      path == '/' ||
      path == '/browse' ||
      path == '/my-list' ||
      path == '/history' ||
      path == '/manga';
  if (root) {
    return _FadePage<void>(key: state.pageKey, child: child);
  }
  return MaterialPage<void>(
    key: state.pageKey,
    name: state.name ?? path,
    child: child,
  );
}

/// Desktop switches fade and lift a couple of pixels so pages settle in
/// instead of snapping, while staying fast enough for repeated navigation.
Page<void> _page(GoRouterState state, Widget child) => _FadePage<void>(
  key: state.pageKey,
  distance: 10,
  duration: const Duration(milliseconds: 240),
  child: child,
);

class _FadePage<T> extends CustomTransitionPage<T> {
  _FadePage({
    required super.child,
    super.key,
    double distance = 0,
    Duration duration = const Duration(milliseconds: 180),
  }) : super(
         transitionDuration: duration,
         reverseTransitionDuration: const Duration(milliseconds: 160),
         transitionsBuilder: (context, animation, secondaryAnimation, child) {
           final curved = CurvedAnimation(
             parent: animation,
             curve: Curves.easeOutCubic,
             reverseCurve: Curves.easeInCubic,
           );
           final fade = FadeTransition(opacity: curved, child: child);
           if (distance == 0) return fade;
           return SlideTransition(
             position: Tween<Offset>(
               begin: Offset(0, distance / 1000),
               end: Offset.zero,
             ).animate(curved),
             child: fade,
           );
         },
       );
}
