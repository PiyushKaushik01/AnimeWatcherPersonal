using System.Net;
using System.Net.Http.Json;
using System.Text.Json.Serialization;

namespace AnimeDesktop_App.Services;

public sealed class AniListClient
{
    private const string Endpoint = "https://graphql.anilist.co";
    private const string HomeQuery = """
        query ($userName: String!, $season: MediaSeason!, $seasonYear: Int!) {
          user: User(name: $userName) {
            id
            name
          }
          current: MediaListCollection(userName: $userName, type: ANIME, status: CURRENT) {
            lists {
              entries {
                id
                progress
                status
                media {
                  id
                  title { english romaji native }
                  description(asHtml: false)
                  coverImage { extraLarge }
                  bannerImage
                  episodes
                  averageScore
                  format
                  season
                  seasonYear
                }
              }
            }
          }
          listStates: MediaListCollection(userName: $userName, type: ANIME) {
            lists {
              entries {
                id
                progress
                status
                media { id }
              }
            }
          }
          airing: Page(page: 1, perPage: 10) {
            media(type: ANIME, status: RELEASING, sort: POPULARITY_DESC, isAdult: false) {
              id
              title { english romaji native }
              description(asHtml: false)
              coverImage { extraLarge }
              bannerImage
              episodes
              averageScore
              format
              season
              seasonYear
            }
          }
          trending: Page(page: 1, perPage: 5) {
            media(type: ANIME, sort: TRENDING_DESC, isAdult: false) {
              id
              title { english romaji native }
              description(asHtml: false)
              coverImage { extraLarge }
              bannerImage
              episodes
              averageScore
              format
              season
              seasonYear
            }
          }
          popular: Page(page: 1, perPage: 10) {
            media(type: ANIME, sort: POPULARITY_DESC, isAdult: false) {
              id
              title { english romaji native }
              description(asHtml: false)
              coverImage { extraLarge }
              bannerImage
              episodes
              averageScore
              format
              season
              seasonYear
            }
          }
          seasonal: Page(page: 1, perPage: 10) {
            media(type: ANIME, sort: POPULARITY_DESC, season: $season, seasonYear: $seasonYear, isAdult: false) {
              id
              title { english romaji native }
              description(asHtml: false)
              coverImage { extraLarge }
              bannerImage
              episodes
              averageScore
              format
              season
              seasonYear
            }
          }
        }
        """;

    private static readonly HttpClient Http = new()
    {
        Timeout = TimeSpan.FromSeconds(20)
    };

    public async Task<AniListHomeFeed> GetHomeFeedAsync(
        string userName,
        string? accessToken = null,
        CancellationToken cancellationToken = default)
    {
        using var request = CreateRequest(new GraphQlRequest(HomeQuery, CreateVariables(userName)), accessToken);
        using var response = await Http.SendAsync(request, cancellationToken);

        var payload = await response.Content.ReadFromJsonAsync<GraphQlResponse>(
            cancellationToken: cancellationToken);

        if (!response.IsSuccessStatusCode)
        {
            var message = payload?.Errors?.FirstOrDefault()?.Message
                ?? $"AniList returned HTTP {(int)response.StatusCode}.";
            throw new HttpRequestException(message, null, response.StatusCode);
        }

        if (payload?.Errors is { Length: > 0 })
        {
            throw new InvalidOperationException(payload.Errors[0].Message);
        }

        if (payload?.Data?.User is null)
        {
            throw new InvalidOperationException("That AniList username could not be found.");
        }

        var current = payload.Data.Current?.Lists?
            .SelectMany(list => list.Entries ?? [])
            .Where(entry => entry.Media is not null)
            .Select(entry => new AniListListEntry(entry.Id, entry.Progress, entry.Status, Map(entry.Media!)))
            .ToArray() ?? [];

        var listStates = payload.Data.ListStates?.Lists?
            .SelectMany(list => list.Entries ?? [])
            .Where(entry => entry.Media is not null)
            .Select(entry => new AniListListState(entry.Id, entry.Media!.Id, entry.Status, entry.Progress))
            .ToArray() ?? [];

        var trending = payload.Data.Trending?.Media?
            .Where(media => media is not null)
            .Select(Map)
            .ToArray() ?? [];

        var airing = payload.Data.Airing?.Media?
            .Where(media => media is not null)
            .Select(Map)
            .ToArray() ?? [];

        var popular = payload.Data.Popular?.Media?
            .Where(media => media is not null)
            .Select(Map)
            .ToArray() ?? [];

        var seasonal = payload.Data.Seasonal?.Media?
            .Where(media => media is not null)
            .Select(Map)
            .ToArray() ?? [];

        return new AniListHomeFeed(payload.Data.User.Name, current, listStates, airing, trending, popular, seasonal);
    }

    public async Task<AniListListState> SaveListStatusAsync(
        string accessToken,
        int mediaId,
        int? entryId,
        string status,
        CancellationToken cancellationToken = default)
    {
        const string mutation = """
            mutation ($entryId: Int, $mediaId: Int, $status: MediaListStatus!) {
              SaveMediaListEntry(id: $entryId, mediaId: $mediaId, status: $status) {
                id
                mediaId
                status
                progress
              }
            }
            """;

        using var request = CreateRequest(
            new GraphQlRequest(mutation, new { entryId, mediaId, status }),
            accessToken);
        using var response = await Http.SendAsync(request, cancellationToken);
        var payload = await response.Content.ReadFromJsonAsync<GraphQlResponse>(cancellationToken: cancellationToken);
        ThrowIfFailed(response, payload);

        var saved = payload?.Data?.SavedEntry
            ?? throw new InvalidOperationException("AniList did not return the updated list entry.");
        return new AniListListState(saved.Id, saved.MediaId, saved.Status, saved.Progress);
    }

    public async Task<IReadOnlyList<AniListSearchResult>> SearchAnimeAsync(
        string? search, string? season, int? year, string? status, string? format,
        string sort, int page = 1, string? accessToken = null,
        CancellationToken cancellationToken = default)
    {
        var filterValues = new Dictionary<string, (string Type, object Value)>();
        if (!string.IsNullOrWhiteSpace(search)) filterValues["search"] = ("String", search.Trim());
        if (!string.IsNullOrWhiteSpace(season)) filterValues["season"] = ("MediaSeason", season);
        if (year.HasValue) filterValues["seasonYear"] = ("Int", year.Value);
        if (!string.IsNullOrWhiteSpace(status)) filterValues["status"] = ("MediaStatus", status);
        if (!string.IsNullOrWhiteSpace(format)) filterValues["format"] = ("MediaFormat", format);

        var variables = new Dictionary<string, object> { ["sort"] = sort, ["page"] = page };
        var declarations = new List<string> { "$sort: [MediaSort]!", "$page: Int!" };
        var arguments = new List<string> { "sort: $sort" };
        foreach (var (key, definition) in filterValues)
        {
            declarations.Add($"${key}: {definition.Type}!");
            arguments.Add($"{key}: ${key}");
            variables[key] = definition.Value;
        }

        var query = $"query ({string.Join(", ", declarations)}) {{ Page(page: $page, perPage: 24) {{ media(type: ANIME, {string.Join(", ", arguments)}, isAdult: false) {{ id title {{ english romaji native }} description(asHtml: false) coverImage {{ extraLarge }} bannerImage episodes averageScore format season seasonYear mediaListEntry {{ id status progress }} }} }} }}";
        using var request = CreateRequest(new GraphQlRequest(query, variables), accessToken);
        using var response = await Http.SendAsync(request, cancellationToken);
        var payload = await response.Content.ReadFromJsonAsync<GraphQlResponse>(cancellationToken: cancellationToken);
        ThrowIfFailed(response, payload);

        return payload?.Data?.SearchPage?.Media?
            .Where(media => media is not null)
            .Select(media => new AniListSearchResult(
                Map(media),
                media.MediaListEntry is null
                    ? null
                    : new AniListListState(media.MediaListEntry.Id, media.Id, media.MediaListEntry.Status, media.MediaListEntry.Progress)))
            .ToArray() ?? [];
    }

    private static HttpRequestMessage CreateRequest(GraphQlRequest query, string? accessToken)
    {
        var request = new HttpRequestMessage(HttpMethod.Post, Endpoint)
        {
            Content = JsonContent.Create(query)
        };
        if (!string.IsNullOrWhiteSpace(accessToken))
        {
            request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", accessToken);
        }

        return request;
    }

    private static void ThrowIfFailed(HttpResponseMessage response, GraphQlResponse? payload)
    {
        if (!response.IsSuccessStatusCode)
        {
            var message = payload?.Errors?.FirstOrDefault()?.Message
                ?? $"AniList returned HTTP {(int)response.StatusCode}.";
            throw new HttpRequestException(message, null, response.StatusCode);
        }

        if (payload?.Errors is { Length: > 0 })
        {
            throw new InvalidOperationException(payload.Errors[0].Message);
        }
    }

    private static GraphQlVariables CreateVariables(string userName)
    {
        var currentDate = DateTime.UtcNow;
        var season = currentDate.Month switch
        {
            <= 3 => "WINTER",
            <= 6 => "SPRING",
            <= 9 => "SUMMER",
            _ => "FALL"
        };

        return new GraphQlVariables(userName, season, currentDate.Year);
    }

    private static AniListMedia Map(MediaDto media) => new(
        media.Id,
        new AniListTitle(media.Title?.English, media.Title?.Romaji, media.Title?.Native),
        media.Description,
        media.CoverImage?.ExtraLarge,
        media.BannerImage,
        media.Episodes,
        media.AverageScore,
        media.Format,
        media.SeasonYear,
        media.Season);

    private sealed record GraphQlRequest(string Query, object Variables);

    private sealed record GraphQlVariables(string UserName, string Season, int SeasonYear);

    private sealed class GraphQlResponse
    {
        [JsonPropertyName("data")]
        public GraphQlData? Data { get; init; }

        [JsonPropertyName("errors")]
        public GraphQlError[]? Errors { get; init; }
    }

    private sealed class GraphQlError
    {
        [JsonPropertyName("message")]
        public string Message { get; init; } = "AniList could not complete the request.";
    }

    private sealed class GraphQlData
    {
        [JsonPropertyName("user")]
        public UserDto? User { get; init; }

        [JsonPropertyName("current")]
        public MediaListCollectionDto? Current { get; init; }

        [JsonPropertyName("listStates")]
        public MediaListCollectionDto? ListStates { get; init; }

        [JsonPropertyName("trending")]
        public PageDto? Trending { get; init; }

        [JsonPropertyName("airing")]
        public PageDto? Airing { get; init; }

        [JsonPropertyName("popular")]
        public PageDto? Popular { get; init; }

        [JsonPropertyName("seasonal")]
        public PageDto? Seasonal { get; init; }

        [JsonPropertyName("Page")]
        public PageDto? SearchPage { get; init; }

        [JsonPropertyName("SaveMediaListEntry")]
        public SavedEntryDto? SavedEntry { get; init; }
    }

    private sealed class UserDto
    {
        [JsonPropertyName("name")]
        public string Name { get; init; } = string.Empty;
    }

    private sealed class MediaListCollectionDto
    {
        [JsonPropertyName("lists")]
        public MediaListGroupDto[]? Lists { get; init; }
    }

    private sealed class MediaListGroupDto
    {
        [JsonPropertyName("entries")]
        public MediaListEntryDto[]? Entries { get; init; }
    }

    private sealed class MediaListEntryDto
    {
        [JsonPropertyName("id")]
        public int Id { get; init; }

        [JsonPropertyName("progress")]
        public int Progress { get; init; }

        [JsonPropertyName("status")]
        public string Status { get; init; } = "PLANNING";

        [JsonPropertyName("media")]
        public MediaDto? Media { get; init; }
    }

    private sealed class PageDto
    {
        [JsonPropertyName("media")]
        public MediaDto[]? Media { get; init; }
    }

    private sealed class SavedEntryDto
    {
        [JsonPropertyName("id")]
        public int Id { get; init; }

        [JsonPropertyName("mediaId")]
        public int MediaId { get; init; }

        [JsonPropertyName("status")]
        public string Status { get; init; } = string.Empty;

        [JsonPropertyName("progress")]
        public int Progress { get; init; }
    }

    private sealed class MediaDto
    {
        [JsonPropertyName("id")]
        public int Id { get; init; }

        [JsonPropertyName("title")]
        public TitleDto? Title { get; init; }

        [JsonPropertyName("description")]
        public string? Description { get; init; }

        [JsonPropertyName("coverImage")]
        public CoverImageDto? CoverImage { get; init; }

        [JsonPropertyName("bannerImage")]
        public string? BannerImage { get; init; }

        [JsonPropertyName("episodes")]
        public int? Episodes { get; init; }

        [JsonPropertyName("averageScore")]
        public int? AverageScore { get; init; }

        [JsonPropertyName("format")]
        public string? Format { get; init; }

        [JsonPropertyName("season")]
        public string? Season { get; init; }

        [JsonPropertyName("seasonYear")]
        public int? SeasonYear { get; init; }

        [JsonPropertyName("mediaListEntry")]
        public MediaListEntryStateDto? MediaListEntry { get; init; }
    }

    private sealed class MediaListEntryStateDto
    {
        [JsonPropertyName("id")]
        public int Id { get; init; }
        [JsonPropertyName("status")]
        public string Status { get; init; } = "PLANNING";
        [JsonPropertyName("progress")]
        public int Progress { get; init; }
    }

    private sealed class CoverImageDto
    {
        [JsonPropertyName("extraLarge")]
        public string? ExtraLarge { get; init; }
    }

    private sealed class TitleDto
    {
        [JsonPropertyName("english")]
        public string? English { get; init; }

        [JsonPropertyName("romaji")]
        public string? Romaji { get; init; }

        [JsonPropertyName("native")]
        public string? Native { get; init; }
    }
}
