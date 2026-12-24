import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'app/anime_app.dart';
import 'mobile/mobile_ui.dart';
import 'services/app_paths.dart';
import 'services/app_update_service.dart';
import 'services/local_server.dart';
import 'services/profile_store.dart';
import 'services/supabase_auth.dart';
import 'state/app_preferences.dart';
import 'state/user_library.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android draws the mobile presentation edge to edge (hero art behind the
  // status bar). The player switches to immersiveSticky in fullscreen and
  // restores this mode when it closes.
  if (MobileUi.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarContrastEnforced: false,
      ),
    );
  }
  // libmpv is bundled by media_kit_libs_windows_video; initialise it before
  // any player widget can be opened.
  MediaKit.ensureInitialized();
  // Keep decoded cover art bounded on long browsing sessions. Network images
  // are also decoded near their rendered size in the card and hero widgets.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 64 * 1024 * 1024;
  if (MobileUi.isAndroid) {
    // Android has no %APPDATA%. Resolve the app-private support folder before
    // any store reads AppPaths.dataDirectory.
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    AppPaths.overrideDirectory = support;
  }
  final preferences = AppPreferences();
  await preferences.load();
  await SupabaseAuth.instance.load();
  await ProfileStore.instance.load();
  // The active profile decides which account this session belongs to. A local
  // account never carries an AniList token; an AniList account reuses the token
  // it stored when it was first connected.
  final active = ProfileStore.instance.active;
  if (active != null && active.isAniList && active.anilistUserId != null) {
    final restored = await preferences.restoreAniListSession(
      userId: active.anilistUserId!,
      user: active.name,
    );
    if (!restored) {
      await preferences.clearAniListSession();
      // Without its token the account cannot sign in on this run; show the
      // login entry instead of an AniList profile that cannot load a list.
      await ProfileStore.instance.setActive(null);
    }
  } else if (preferences.hasAniListSession) {
    await preferences.clearAniListSession();
  }

  await loadInstalledAppVersion();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppPreferences>.value(value: preferences),
        ChangeNotifierProvider<UserLibrary>(create: (_) => UserLibrary()),
      ],
      child: const AnimeApp(),
    ),
  );

  // Bring up the local Anivexa API in the background. A server that is already
  // listening (including one the user started by hand) is reused untouched.
  // Android runs the same server through bundled nodejs-mobile libnode.so.
  unawaited(
    LocalServerManager.instance.ensureRunning(
      baseUrl: preferences.streamingApiBase,
      autoStart: preferences.autoStartServer,
      projectDir: preferences.serverProjectDir,
    ),
  );
}
