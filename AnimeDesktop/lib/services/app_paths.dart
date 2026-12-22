import 'dart:io';

/// Single owner of the folder where preferences, profiles, cached auth and
/// player progress live.
///
/// Windows keeps the historical `%APPDATA%\AnimeDesktop` location. Android has
/// no `APPDATA`, so `main()` resolves the app-support directory through
/// `path_provider` and stores it in [overrideDirectory] before any store loads.
abstract final class AppPaths {
  static Directory? overrideDirectory;

  static Directory get dataDirectory {
    final override = overrideDirectory;
    if (override != null) return override;
    final root =
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return Directory('$root${Platform.pathSeparator}AnimeDesktop');
  }

  static File file(String name) =>
      File('${dataDirectory.path}${Platform.pathSeparator}$name');
}
