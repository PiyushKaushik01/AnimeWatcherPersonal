namespace AnimeDesktop_App.Services;

public sealed record AniListHomeFeed(
    string UserName,
    IReadOnlyList<AniListListEntry> CurrentlyWatching,
    IReadOnlyList<AniListListState> ListStates,
    IReadOnlyList<AniListMedia> CurrentlyAiring,
    IReadOnlyList<AniListMedia> Trending,
    IReadOnlyList<AniListMedia> Popular,
    IReadOnlyList<AniListMedia> Seasonal);

public sealed record AniListListEntry(int EntryId, int Progress, string Status, AniListMedia Media);

public sealed record AniListListState(int EntryId, int MediaId, string Status, int Progress);

public sealed record AniListSearchResult(AniListMedia Media, AniListListState? ListState);

public sealed record AniListMedia(
    int Id,
    AniListTitle Title,
    string? Description,
    string? CoverImageUrl,
    string? BannerImageUrl,
    int? Episodes,
    int? AverageScore,
    string? Format,
    int? SeasonYear,
    string? Season);

public sealed record AniListTitle(string? English, string? Romaji, string? Native)
{
    public string Display => English ?? Romaji ?? Native ?? "Untitled anime";

    public string Secondary => English is not null && Native is not null && English != Native
        ? Native
        : English is not null && Romaji is not null && English != Romaji
            ? Romaji
            : string.Empty;
}
