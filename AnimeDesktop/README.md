# Mangazine

Mangazine is a personal Windows anime desktop application built with WinUI 3 and XAML.
The application is developed independently in this folder; the API project at the repository root is not part of its build.

## Requirements

- Windows 10 2004 (build 19041) or later
- .NET 11 SDK
- Windows App SDK 2.7
- Windows App Development CLI 0.8 for launch and UI inspection
- Windows SDK build tools restored through NuGet

## Project layout

```text
AnimeDesktop/
├── AnimeDesktop.sln
├── src/AnimeDesktop.App/   WinUI 3 shell, views, view models, and theme tokens
├── assets/                 Project-owned artwork and icons
└── documentation/          Architecture and implementation notes
```

## Build and run

From this directory:

```powershell
dotnet build .\AnimeDesktop.sln
winapp run .\src\AnimeDesktop.App\AnimeDesktop.App.csproj
```

The initial desktop foundation runs unpackaged so it can be developed on this machine without requiring Developer Mode. An MSIX distribution profile can be added in the packaging stage.

## Current implementation

The desktop shell includes the custom title bar, dark and light themes, compact navigation, and section transitions. Home uses a responsive cinematic hero that fades into the page, followed by vertically ordered Continue Watching, Trending, Popular, and Current Season shelves. Shelf titles, metadata, and cover art come from AniList. The dark foundation uses neutral black and grey, and the sidebar uses Windows Acrylic. The configured public AniList profile supplies the current list. The feed is read-only until sign-in is implemented. Playback and manga services are still pending.

The configured AniList username is in `src/AnimeDesktop.App/Configuration/AppSettings.cs`. It is a public account name, not an access token. The app uses AniList's public GraphQL endpoint and CDN image URLs, and does not modify the profile.

Media playback will use a replaceable provider interface and local or otherwise authorized sources. The existing API player and its media resolution routes are kept separate and are not used by this desktop application.
