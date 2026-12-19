# ANIME desktop

Native Flutter for Windows, rebuilt from the supplied `Frontend example/` pages. The app does not embed the HTML app in a WebView.

## Features

- Shared dark and light design tokens based on `styles.css`.
- Persistent native sidebar with compact and hover-expanded states, a hover-reactive brand mark and an AniList account chip.
- Ambient bloom, grid, vignette, sheen, and grain background layers.
- GoRouter routes for Home, Discover, My List, Manga, History, Details, Player, and Settings.
- Home with a cinematic hero, `Add to list` / `Edit list entry`, and portrait carousels for trending, popular, seasonal and continue-watching.
- A branded boot splash while preferences and the linked AniList library load, plus a Ctrl+K quick-search palette from anywhere that seeds with trending anime and favours popular matches.
- Details with poster hero, alternate titles, genre chips, synopsis, facts and related/recommendation rows.
- Discover with a portrait results grid, sort and format filters plus a More-filters dialog for studio, status, country, source and minimum score. Studio searches load that studio's catalogue and apply the remaining filters client-side.
- My List driven by the signed-in AniList list, preloaded once at startup: status tabs with counts, search, genre and sort controls, portrait cards, `+1 EP` stepping, the add-anime flow and a reload button that bypasses the 5-minute response cache.
- Details with poster hero, alternate titles, genre chips, synopsis, facts and related/recommendation rows.
- History with day grouping, a two-step clear and per-title removal.
- Native player powered by `media_kit` (libmpv) — no WebView and no HTML player. It resolves streams through the local Anivexa API (`node server.js`), proxies manifests, segments and subtitles through `/proxy`, and offers episode switching, sub/dub, five sources, mirror switching, AniSkip skip-intro/ending with auto-skip, auto-next, resume, subtitles, speed, volume, screenshots, theatre mode and keyboard shortcuts.
- Sources are ordered best to worst — ReAnime, AniHQ, AniZone, AnimeGG, KickAssAnime — and the player tries them in that order. AnimeNoSub, AniKoto and AniWaves were removed because they could not return a playable stream.
- Clicking **Watch now**, **Continue** or **Watch again** starts playback without a second play click. Subtitles default to the English track when one exists, and every menu shows the real language name (for example `English (OCR)`) instead of a generic "Subtitle" label.
- Every selection menu (Discover filters, More filters, My List sort/genre, the AniList entry status, player source, mirror, subtitle and speed pickers) uses the same app-styled popup with the palette background, border, radius, hover and selected states, and opens at its own field width.
- Manga is the only embedded site: `comix.ws` fills the page edge to edge with no app header, frame or padding, and an ad blocker is injected into every document before the site's own scripts run (it hides ad containers, removes ad frames and scripts, and neutralises pop-up windows).
- When a source cannot play an episode (rate limited, no match, or only embed players), the player automatically tries the other sources in order, says which one it is trying, then remembers the one that worked and tells you about the switch. Picking a source by hand disables the automatic switch for that attempt.
- Automatic streaming-server lifecycle: the app starts `node server.js` when it is not already running and stops only the instance it launched, including a parent-process watchdog for crashes.
- Theme and compact-sidebar preferences stored in `%APPDATA%/AnimeDesktop/preferences.json`, using the reference storage keys. Player settings and per-episode progress live in `%APPDATA%/AnimeDesktop/player.json`.

## Streaming server

Playback needs the Node API. The app manages it for local addresses:

- **On launch**, it checks the API base. If a server is already answering, the app uses it and leaves it alone.
- **If nothing is listening**, it runs `node server.js` from the project folder and waits up to 12 seconds for the server to answer.
- **On quit**, it stops only the server it started. A server you started by hand is never stopped.
- **On a crash or Task Manager kill**, the server notices its parent app process is gone (`ANIVEXA_PARENT_PID`) and exits within a few seconds so port 4000 is released.

The server listens on `http://localhost:4000` by default. Under **Settings → Streaming server** you can change the API base, disable auto-start, or set the project folder that contains `server.js`. Use **Test connection** to check and start it, or **Start server** to launch it immediately. If the folder is blank, the app looks for `server.js` in each parent of the executable and the working directory.

Two environment variables are available for unusual layouts:

| Variable | Purpose |
| --- | --- |
| `ANIVEXA_SERVER_DIR` | Folder containing `server.js` |
| `NODE_EXE` | Full path to `node.exe` |

The app only calls the existing routes (`/episodes`, `/watch`, `/map`, `/proxy`) — it never scrapes a provider itself.

## Backend (Supabase)

Accounts and watch parties use the project configured in `lib/config/app_config.dart`. Run these SQL files once in the Supabase SQL Editor, in order, and again after updating:

1. `supabase/accounts.sql`
2. `supabase/watch_party.sql`
3. `supabase/watch_party_rooms.sql`

Then enable **Authentication → Sign In / Providers → Anonymous sign-ins** so the app can sign each profile in. Deploy the AniList helper with its JWT check on:

```powershell
npx supabase functions deploy anilist-token --project-ref qsltdtnsuzldgdnwapki
npx supabase secrets set ANILIST_CLIENT_SECRET=<app secret> --project-ref qsltdtnsuzldgdnwapki
```

Rows are owned by the verified `auth.uid()`. Profiles are private to their owner; only the cosmetic name and avatar are readable through `public_profiles`. Watch party tables are readable only by room members (public rooms by any signed-in user), direct writes are revoked, and all room changes go through `party_*` RPCs. Avatars may only be written under `avatars/<auth.uid()>/`. The AniList function requires a signed-in session and pins its redirect URI to `ANILIST_REDIRECT_URI` or `http://127.0.0.1:43821/callback`.

## Player shortcuts

| Key | Action |
| --- | --- |
| Space / K | Play or pause |
| ← / → | Seek 5 seconds |
| J / L | Seek 30 seconds |
| ↑ / ↓ | Volume |
| M | Mute |
| F / T | Theatre mode |
| E | Episodes drawer |
| N / P | Next / previous episode |
| C | Toggle subtitles |
| S | Screenshot to `Pictures/Anivexa` |
| I | Skip the current intro/ending marker |
| Esc | Close the drawer or leave theatre mode |

## Player controls

The control bar follows the pointer instead of sitting on screen permanently:

- **Pointer moves over the video** — the full control bar appears and every button is clickable.
- **Pointer rests over the video for 4 seconds** — the bar fades out so the picture is unobstructed.
- **Pointer leaves the video** — the bar hides immediately; it does not stay on the page.
- **Pointer rests on the control bar itself** — the bar stays visible, so a button never disappears under the cursor mid-click.

The video and the bar share one hover area, so moving from the picture onto the bar does not count as leaving and cannot cause flicker.

## Playback reliability test

`scripts/player-reliability.js` scores every source against ten popular shows in different genres, each with a seeded random episode:

```powershell
npm run test:playback
```

Useful variants:

```powershell
npm run test:playback -- --provider kaa,reanime
npm run test:playback -- --anime 16498,9253 --episode 5
npm run test:playback -- --all --seed 42
```

Each attempt walks the same path the player uses: `/watch` → `/proxy` manifest → one real media segment. A success scores **+1**; any failure scores **-1** with the stage, HTTP status, provider error, catalog note and the server console lines that produced it.

- The test starts `node server.js` itself when port 4000 is free and captures its console output; if a server is already running it reuses it (that server's console cannot be captured) and never stops it.
- Reports are written to `reports/player-reliability-<timestamp>.md` and `.json`.
- Episodes are identical across sources for a given seed, so scores are comparable.
- `--all` adds the six API-only providers; without it the five app sources are tested.

## Run on Windows

Install Flutter and Visual Studio Build Tools with the Desktop development with C++ workload, then run:

```powershell
flutter pub get
flutter run -d windows
```

Current local Flutter SDK: `C:\Users\Piyush\develop\flutter`.

## Install the prebuilt app

Every release on [github.com/PiyushKaushik01/AnimeWatcherPersonal/releases](https://github.com/PiyushKaushik01/AnimeWatcherPersonal/releases/latest) ships `AnimeWatcher-<version>-win64.zip`, which contains the Windows build **and** the Anivexa API:

1. Install Node.js 20 or newer.
2. Unzip the archive and keep the files together — `server.js` sits next to `anime_desktop.exe`.
3. Run `anime_desktop.exe`.

The archive already contains `node_modules`; if it is removed, run `npm install` once in that folder. The bundled `README-WINDOWS.txt` repeats these steps.

## App updates

**Settings → App updates** shows the running version (`v0.2.0`), checks the public GitHub `releases/latest` endpoint, reports whether a newer release exists, and links to the download and the release notes. A repository with no published release is reported as "no releases yet" rather than an error, and a network failure is shown inline.

Keep the version in `pubspec.yaml` and `lib/services/app_update_service.dart` (`appVersion`) in step when tagging a release: the tag is `v<version>`.

