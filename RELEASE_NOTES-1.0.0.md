# AnimeWatcher 1.0.0 — First Official Release

**Windows PC + Android. One app, your whole anime habit.**

This is the first official release of AnimeWatcher — a fast, native anime app for Windows and Android. Browse and discover shows, keep your AniList list in sync, watch in a player that finds working streams for you, read manga, and watch episodes together in Watch Party. Both platforms ship together for the first time, with the same features and a layout built for each screen.

---

## Download

| Platform | File | Notes |
| --- | --- | --- |
| **Windows 10/11 (64-bit)** | `AnimeWatcher-1.0.0-Setup.exe` | **Recommended.** Installs the app, sets up what it needs to play video, and creates Desktop and Start Menu shortcuts. |
| **Windows (portable)** | `AnimeWatcher-1.0.0-win64.zip` | Unzip and run `anime_desktop.exe`. Requires Node.js 20 or newer on the PC. |
| **Android (64-bit ARM, 7.0+)** | `AnimeWatcher-1.0.0-android-arm64.apk` | Everything needed for streaming, Watch Party and manga is built into the app. |

---

## What's new in 1.0.0

### 🎉 AnimeWatcher comes to Android
The full AnimeWatcher experience is now on your phone and tablet. Discover, My List, the player, History, Watch Party and Manga are all there, with a touch-friendly layout: a bottom bar on phones, a navigation rail on larger screens, and sheets that stay out of the keyboard's way. Nothing extra to install — streaming works right on the device.

### ▶️ A smarter player on both PC and Android
- Starts playing as soon as you hit **Watch now** — no second click.
- Tries multiple streaming sources in order and automatically moves to the next one when a source can't play, telling you which source it's trying.
- Remembers the source that worked so your next episode starts faster.
- Subtitles default to English when available and are listed by their real language name.
- Episode drawer, sub/dub switching, mirror switching, auto-next, resume, playback speed and screenshots.
- AniSkip intro and outro skipping, with an automatic option.
- On PC: theatre mode, fullscreen and a full set of keyboard shortcuts.

### 📚 AniList that feels built in
Sign in to AniList once and your real list is ready in the app. Switch status tabs, search, sort and filter, update scores and progress with **+1 EP**, or add anime from any details page. Your list, your progress and your account stay together.

### 👥 Watch Party across Windows and Android
Create a public or private room, share a code or invite link, and watch the same episode together. The host starts the stream and controls playback while everyone follows in sync. Chat and floating reactions sit beside the video, and the lobby shows public live and ended rooms plus every room you've joined. Works between PC and Android friends — no matter who's on what.

### 🕘 History
A clean, day-by-day record of what you've watched, with quick resume and simple controls to remove an entry or clear your history.

### 📖 Manga with ad blocking
Read from your chosen manga website in a full-screen, edge-to-edge reader. Comix is the default, and you can switch sites in Settings. Ad containers, pop-ups and ad scripts are blocked automatically.

### 🔄 Updates kept simple
- **Windows:** Settings → App updates checks GitHub, shows the release notes, and can install the new version right there. The download is verified before it runs, then the app restarts on the new version.
- **Android:** Settings → App updates checks the latest release, shows what's new, and links straight to the new APK.

### 🎨 Looks and feels right at home
Dark and light themes, a collapsible sidebar on Windows, adaptive phone and tablet layouts on Android, and local profiles with names and avatars for Watch Party.

### 🔒 Private by default
No analytics and no telemetry. Your settings, history and progress stay on your device. AnimeWatcher only talks to AniList, Watch Party and your manga site when you use those features.

---

## A note on this first release

- Streaming sources are public providers, so a very new or very obscure episode may not be available everywhere. When one source fails, AnimeWatcher moves on to the next one automatically.
- The Android build supports 64-bit ARM (arm64) devices running Android 7.0 or newer.
- Watch Party needs an internet connection and a profile — you can create one in Settings.
- AniList sign-in opens in your browser and returns you to the app when you approve it.

---

Thanks for trying AnimeWatcher 1.0.0. If something looks wrong or you have an idea for what comes next, [open an issue](https://github.com/PiyushKaushik01/AnimeWatcherPersonal/issues) — it genuinely helps.
