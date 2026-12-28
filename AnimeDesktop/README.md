# AnimeWatcher

**Your anime, all in one place — for Windows PC and Android.**

AnimeWatcher is a native app for discovering anime, syncing your AniList list, watching episodes in a reliable player, and reading manga. Version **1.0.3** is the latest release for both Windows and Android.

> Looking for downloads and the full feature tour? Start with the [main README](../README.md) or the [1.0.3 release notes](../RELEASE_NOTES-1.0.3.md).

## Install

Every release is published on [GitHub Releases](https://github.com/PiyushKaushik01/AnimeWatcherPersonal/releases/latest).

- **Windows 10/11 (64-bit):** run `AnimeWatcher-<version>-Setup.exe`. It sets up what the app needs, creates shortcuts, and supports in-app updates. A portable `win64.zip` is also available.
- **Android 7.0+ (64-bit ARM):** install `AnimeWatcher-<version>-android-arm64.apk`. Everything needed to play video is bundled inside the app, and later updates install from **Settings → App updates → Install**.

## Features

- **Home:** cinematic spotlight, trending, popular, this season and continue watching.
- **Discover:** search the AniList catalogue and filter by genre, year, season, status, country, source, format and minimum score, with a full details page for every title.
- **My List:** sign in to AniList, browse status tabs, search, sort and filter, update scores and progress, and add or edit entries from any details page.
- **Player:** automatic source selection and fallback, subtitles, sub/dub, mirror and episode switching, auto-next, resume, speed, volume and screenshots.
- **Skip intros and outros:** AniSkip markers with optional automatic skipping.
- **History:** day-grouped viewing history with quick resume and removal.
- **Manga:** edge-to-edge reader for your chosen manga website (Comix by default) with built-in ad blocking.
- **Personal touches:** dark and light themes, a collapsible Windows sidebar, adaptive phone and tablet layouts on Android, and local profiles with names and avatars.
- **Updates:** Windows can check, download, verify and install new releases from Settings; Android checks for new releases and provides the APK download.
- **Privacy:** no analytics or telemetry. Settings, history and local profiles stay on your device.

## Player shortcuts (Windows)

| Key | Action |
| --- | --- |
| `Space` / `K` | Play or pause |
| `←` / `→` | Seek 5 seconds |
| `J` / `L` | Seek 30 seconds |
| `↑` / `↓` | Volume |
| `M` | Mute |
| `F` / `T` | Theatre mode |
| `F11` | Fullscreen |
| `E` | Episodes drawer |
| `N` / `P` | Next / previous episode |
| `C` | Toggle subtitles |
| `S` | Screenshot |
| `I` | Skip current intro or outro |
| `Esc` | Close drawer or leave theatre mode |

## For developers

Build requirements: Flutter (SDK 3.9+), Visual Studio Build Tools with the Desktop C++ workload for Windows, and Android SDK/NDK for Android.

From `AnimeDesktop/`:

```powershell
flutter pub get
flutter run -d windows        # run on Windows
flutter build windows --release

flutter build apk --release   # builds the arm64 bundle with the embedded runtime
```

- Keep the version in sync across `pubspec.yaml` (`version: 1.0.3+10`), `lib/services/app_update_service.dart` (`fallbackAppVersion`), `windows/runner/Runner.rc` (fallback numeric and string versions) and `installer/AnimeWatcher.nsi`. Release tags use `v<version>`.
- Windows release staging and the NSIS installer scripts live in the repository root (`installer/AnimeWatcher.nsi`, `installer/build-installer.ps1`).
- Everything runs on-device. AniList sign-in uses the OAuth implicit grant directly (no client secret or backend), and local profiles, lists and history stay in the app data folder. Lists can be exported and imported as CSV, XML or JSON from the profile menu.
