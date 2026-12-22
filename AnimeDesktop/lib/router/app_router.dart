import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../mobile/mobile_shell.dart';
import '../mobile/mobile_ui.dart';
import '../mobile/pages/mobile_browse_page.dart';
import '../mobile/pages/mobile_details_page.dart';
import '../mobile/pages/mobile_history_page.dart';
import '../mobile/pages/mobile_home_page.dart';
import '../mobile/pages/mobile_library_page.dart';
import '../mobile/pages/mobile_party_page.dart';
import '../mobile/pages/mobile_settings_page.dart';
import '../pages/browse_page.dart';
import '../pages/home_page.dart';
import '../pages/manga_page.dart';
import '../pages/media_library_pages.dart';
import '../pages/anilist_settings_page.dart';
import '../pages/party_room_page.dart';
import '../pages/player_page.dart';
import '../pages/watch_party_page.dart';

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
      path: '/party',
      pageBuilder: (context, state) => _page(state, const WatchPartyPage()),
    ),
    GoRoute(
      path: '/party/room/:code',
      pageBuilder: (context, state) =>
          _page(state, PartyRoomPage(code: state.pathParameters['code'] ?? '')),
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
/// hidden (detail pushes, player, party room) from the current location.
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
            path: '/party',
            pageBuilder: (context, state) =>
                _mobilePage(state, const MobileWatchPartyPage()),
          ),
          GoRoute(
            path: '/party/room/:code',
            pageBuilder: (context, state) => _mobilePage(
              state,
              PartyRoomPage(code: state.pathParameters['code'] ?? ''),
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

/// Desktop pages keep the instant, no-transition switch. Mobile pushes use a
/// platform-style slide/fade so tapping a poster feels native.
Page<void> _mobilePage(GoRouterState state, Widget child) {
  final path = state.uri.path;
  final root =
      path == '/' ||
      path == '/browse' ||
      path == '/my-list' ||
      path == '/history' ||
      path == '/manga' ||
      path == '/party';
  if (root) {
    return NoTransitionPage<void>(key: state.pageKey, child: child);
  }
  return MaterialPage<void>(
    key: state.pageKey,
    name: state.name ?? path,
    child: child,
  );
}

NoTransitionPage<void> _page(GoRouterState state, Widget child) =>
    NoTransitionPage<void>(key: state.pageKey, child: child);
