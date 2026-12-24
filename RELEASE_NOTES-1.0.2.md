# AnimeWatcher 1.0.2

In-app updates now work on Android too, and the version shown in Settings always matches the build you just installed.

## What's new in 1.0.2

- **Android updates install inside the app:** open **Settings → App updates**, tap **Check for updates**, then **Install 1.0.2**. The APK downloads in the app, its SHA-256 checksum is verified against the release, and Android's installer opens to finish the update. The first time, Android asks you to allow installs from AnimeWatcher once.
- **Version number always updates:** Settings now reads the version from the installed app itself instead of a built-in label. After updating on Windows or Android, it immediately shows the new version (and build number).
- **Safer Windows updates:** the installer restarts the app from its install folder, and the updated build reports its real installed version.

## Download

| Platform | File | Notes |
| --- | --- | --- |
| **Windows 10/11 (64-bit)** | `AnimeWatcher-1.0.2-Setup.exe` | **Recommended.** Installs the app, sets up Node.js if needed, and creates shortcuts. |
| **Windows (portable)** | `AnimeWatcher-1.0.2-win64.zip` | Unzip and run `anime_desktop.exe`. Requires Node.js 20 or newer on the PC. |
| **Android (64-bit ARM, 7.0+)** | `AnimeWatcher-1.0.2-android-arm64.apk` | Everything needed for streaming and manga is built into the app. |

Checksums for every download are in `SHA256SUMS-1.0.2.txt` on the [Releases page](https://github.com/PiyushKaushik01/AnimeWatcherPersonal/releases/latest).
