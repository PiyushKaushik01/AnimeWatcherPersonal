import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../pages/browse_page.dart';
import '../pages/home_page.dart';
import '../pages/manga_page.dart';
import '../pages/player_page.dart';
import '../pages/media_library_pages.dart';
import '../pages/anilist_settings_page.dart';
import '../pages/party_room_page.dart';
import '../pages/watch_party_page.dart';

GoRouter buildAppRouter() => GoRouter(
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

NoTransitionPage<void> _page(GoRouterState state, Widget child) =>
    NoTransitionPage<void>(key: state.pageKey, child: child);
