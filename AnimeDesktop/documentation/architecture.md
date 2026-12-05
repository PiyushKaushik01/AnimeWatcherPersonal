# Mangazine architecture and risks

## Boundaries

- All Windows desktop application code, dependencies, build output, and documentation live under `AnimeDesktop/`.
- The existing API project and its `player.html` remain untouched and are not referenced by the desktop app.
- The playback subsystem will expose an application-owned interface and accept local or otherwise authorized media sources.

## Planned layers

| Area | Responsibility |
|---|---|
| `AnimeDesktop.App` | WinUI 3 windows, XAML views, navigation, design tokens, and view models |
| Core contracts | Domain models and replaceable service interfaces as feature work begins |
| Infrastructure | AniList GraphQL/OAuth, SQLite, secure storage, AniSkip, MPV, WebView2, and image caching |

The initial shell stays in one WinUI project. Core and infrastructure projects will be added when their contracts are needed, avoiding empty projects during the visual foundation stage.

## Data and playback boundaries

- AniList will remain the source of truth for anime metadata and the signed-in user's list.
- The Home feed reads public trending, popular, current-season metadata, the configured public user's currently watching list, and AniList cover/banner image URLs for TV-style art-led shelves.
- AniList-hosted covers and banners are loaded directly as images; there is no local image cache yet.
- Home requests are read-only. OAuth and list mutations remain separate work.
- AniList access tokens will use Windows secure storage.
- Local persistence will hold only application state and data needed for caching or offline synchronization.
- Playback will be independent of catalog navigation and will not depend on the existing API's resolver or proxy routes.
- Manga WebView2 initialization will be lazy and isolated from catalog and playback services.

## Implementation order

1. Desktop shell, title bar, design tokens, themes, compact navigation, and transitions.
2. Cinematic Home and browsing surfaces with design-time data.
3. AniList catalog, search, details, OAuth, and list synchronization after the visual frontend is approved.
4. Authorized local playback, AniSkip, capture, clip export, and playback progress.
5. Lazy Manga WebView2, settings, packaging, and performance work.

## Environment and dependency risk

- The machine has .NET SDK 11.0.100 and Windows SDK 10.0.26100.0. Visual Studio Build Tools 2022 is installed, but its WinUI application workload was not detected.
- The current Windows App SDK stable release is 2.7.0. Its package version is independent of the Windows SDK version.
- The project uses the Microsoft WinUI C# template and Windows App Development CLI to build and launch from the command line. If this Build Tools installation cannot compile or run the packaged project, the WinUI workload may need to be added through Visual Studio Installer.
- The existing media API includes third-party resolution and proxy functionality. That behavior is excluded from this application; only authorized media sources will be supported.

## Visual direction

The supplied references establish an artwork-led cinematic home and a restrained dark desktop navigation shell. Mangazine uses them only as broad direction. The app uses a neutral black-and-grey dark palette, a cool-blue light palette, a continuous canvas, selectively translucent acrylic navigation, and concise navigation. Artwork, layout details, and branding will be original rather than copied from the references.
