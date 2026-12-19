# AnimeWatcher Windows installer

`AnimeWatcher-<version>-Setup.exe` installs the full app, its bundled streaming server and the Supabase setup files into any folder you choose.

## What the installer does

- Checks for Node.js 20 or newer as soon as Setup opens.
- If Node.js is missing or older than 20, Setup downloads the pinned Node.js LTS MSI (`24.24.0`) from nodejs.org, verifies its SHA-256 hash and installs it silently. If the download or install fails, Setup shows a clear message and still installs the app so you can install Node.js manually later.
- Welcome page explains that Node.js is set up automatically.
- Directory page lets you pick any install folder (default `C:\Program Files\AnimeWatcher`).
- Optional components: Desktop shortcut and Start Menu shortcut (both on by default). The Node.js runtime section is required.
- Copies everything from `dist\AnimeWatcher-<version>-win64` (player, Flutter runtime, `node_modules`, providers, SQL files, readme) and adds `app_icon.ico` and `Uninstall.exe`.
- Registers AnimeWatcher in Add or Remove Programs, adds an App Paths entry, and creates the shortcuts.
- Finish page can launch the app or open the readme, and links to the Node.js download page only as a fallback if automatic setup failed.
- Uninstall removes the app, shortcuts and registry entries. It keeps your profiles and settings in `%APPDATA%\AnimeDesktop`. Node.js stays installed, since other apps may use it.

The installer asks for administrator rights (needed for `Program Files`, all-users shortcuts and the machine-wide uninstall entry).

## Build

1. Stage the release in `dist\AnimeWatcher-<version>-win64` (see repository root workflow) and make sure `dist\AnimeWatcher-<version>-win64` is current.
2. Run from the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File installer\build-installer.ps1
```

The script reads the version from `AnimeDesktop\pubspec.yaml`, finds NSIS (`$env:MAKENSIS`, normal install folders, or an existing portable copy), and downloads portable NSIS 3.11 into `installer\.tools` on first use if needed. Output: `dist\AnimeWatcher-<version>-Setup.exe`.

The source script is `installer\AnimeWatcher.nsi` (NSIS 3, Unicode, LZMA solid).

## Release checklist

- Rebuild the Flutter Windows release and refresh `dist\AnimeWatcher-<version>-win64` before running the installer build, because the installer embeds that folder as-is.
- The install folder must include `server.js`, `index.js`, `api/`, `core/`, `extractors/`, `providers/`, `node_modules/` and `data/` next to `anime_desktop.exe`.
- Nothing is published or uploaded by the build script.
