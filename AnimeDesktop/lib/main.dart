import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';

import 'app/anime_app.dart';
import 'services/local_server.dart';
import 'services/profile_store.dart';
import 'services/watch_party_service.dart';
import 'state/app_preferences.dart';
import 'state/user_library.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // libmpv is bundled by media_kit_libs_windows_video; initialise it before
  // any player widget can be opened.
  MediaKit.ensureInitialized();
  // Keep decoded cover art bounded on long browsing sessions. Network images
  // are also decoded near their rendered size in the card and hero widgets.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 64 * 1024 * 1024;
  final preferences = AppPreferences();
  await preferences.load();
  await ProfileStore.instance.load();
  if (preferences.supabaseUrl.isNotEmpty &&
      preferences.supabaseAnonKey.isNotEmpty) {
    watchPartyService.configure(
      url: preferences.supabaseUrl,
      key: preferences.supabaseAnonKey,
    );
  }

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
  unawaited(
    LocalServerManager.instance.ensureRunning(
      baseUrl: preferences.streamingApiBase,
      autoStart: preferences.autoStartServer,
      projectDir: preferences.serverProjectDir,
    ),
  );
}
