# AnimeWatcher 1.0.3

AnimeWatcher now runs entirely on your device — no Supabase backend, no cloud account, and your lists are yours to export and restore.

## What's new in 1.0.3

- **No more Supabase:** all Supabase code and dependencies are removed. Features that previously relied on the cloud now run client-side, on your device.
- **AniList sign-in works on-device:** signing in uses the AniList OAuth implicit grant with a loopback callback, and your token is never synced to Supabase — or anywhere else.
- **Local profiles stay local:** profiles and accounts are stored only on your device.
- **Export and restore your list:** export your anime list to CSV, XML or JSON, and import or restore it offline.
- **Sign-in fix:** resolved the AniList sign-in error `unsupported_grant_type` by no longer sending `redirect_uri` in the authorize URL.

## Download

| Platform | File | Notes |
| --- | --- | --- |
| **Windows 10/11 (64-bit)** | `AnimeWatcher-1.0.3-Setup.exe` | **Recommended.** Installs the app, sets up Node.js if needed, and creates shortcuts. |
| **Windows (portable)** | `AnimeWatcher-1.0.3-win64.zip` | Unzip and run `anime_desktop.exe`. Requires Node.js 20 or newer on the PC. |
| **Android (64-bit ARM, 7.0+)** | `AnimeWatcher-1.0.3-android-arm64.apk` | Everything needed for streaming and manga is built into the app. |

Checksums for every download are in `SHA256SUMS-1.0.3.txt` on the [Releases page](https://github.com/PiyushKaushik01/AnimeWatcherPersonal/releases/latest).
