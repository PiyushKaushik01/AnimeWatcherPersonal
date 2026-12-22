import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/anime_media.dart';

/// One episode entry from AniList's streaming metadata.
class EpisodePreview {
  const EpisodePreview({
    required this.title,
    required this.thumbnail,
    this.site = '',
  });

  /// Episode title with the leading "Episode N - " marker removed.
  final String title;
  final String thumbnail;
  final String site;
}

class AniListService {
  AniListService({HttpClient? client}) : _client = client ?? HttpClient();

  static const endpoint = 'https://graphql.anilist.co';
  String? _accessToken;
  void setToken(String? token) {
    _accessToken = token;
    _cache.clear();
  }

  Future<String> verifyToken(String token) async {
    final previous = _accessToken;
    _accessToken = token;
    try {
      final data = await _request('query { Viewer { name } }', {});
      return data['Viewer']['name'] as String;
    } catch (_) {
      _accessToken = previous;
      rethrow;
    }
  }

  /// Verifies a freshly issued token and returns the profile the app shows in
  /// the sidebar (name plus the account's own avatar).
  Future<AniListViewer> verifyViewer(String token) async {
    final previous = _accessToken;
    _accessToken = token;
    try {
      final data = await _request(
        'query { Viewer { id name avatar { large medium } } }',
        {},
      );
      final viewer = data['Viewer'] as Map<String, dynamic>;
      final avatar = viewer['avatar'] as Map<String, dynamic>? ?? const {};
      return AniListViewer(
        id: viewer['id'] as int? ?? 0,
        name: viewer['name'] as String? ?? 'AniList user',
        avatarUrl:
            (avatar['large'] as String?) ?? (avatar['medium'] as String?) ?? '',
      );
    } catch (_) {
      _accessToken = previous;
      rethrow;
    }
  }

  /// Resolves a batch of AniList media ids (used by CSV exports that carry
  /// real media ids).
  Future<List<AnimeMedia>> fetchByIds(List<int> ids) async {
    if (ids.isEmpty) return const [];
    final out = <AnimeMedia>[];
    for (var start = 0; start < ids.length; start += 50) {
      final chunk = ids.skip(start).take(50).toList();
      final data = await _request(
        'query (\$ids: [Int]) { Page(perPage: 50) { media(id_in: \$ids, type: ANIME) { $_mediaFields } } }',
        {'ids': chunk},
      );
      final page = data['Page'] as Map<String, dynamic>? ?? const {};
      final list = page['media'] as List<dynamic>? ?? const [];
      out.addAll(
        list.whereType<Map<String, dynamic>>().map(AnimeMedia.fromJson),
      );
    }
    return out;
  }

  /// Adds MAL ids to a list of media, used by MAL XML imports.
  Future<List<AnimeMedia>> fetchByMalIds(List<int> malIds) async {
    if (malIds.isEmpty) return const [];
    final out = <AnimeMedia>[];
    for (var start = 0; start < malIds.length; start += 50) {
      final chunk = malIds.skip(start).take(50).toList();
      final data = await _request(
        'query (\$ids: [Int]) { Page(perPage: 50) { media(idMal_in: \$ids, type: ANIME) { $_mediaFields } } }',
        {'ids': chunk},
      );
      final page = data['Page'] as Map<String, dynamic>? ?? const {};
      final list = page['media'] as List<dynamic>? ?? const [];
      out.addAll(
        list.whereType<Map<String, dynamic>>().map(AnimeMedia.fromJson),
      );
    }
    return out;
  }

  /// Resolves a single title for CSV rows that only carry a name.
  Future<AnimeMedia?> searchFirst(String title) async {
    final cleaned = title.trim();
    if (cleaned.isEmpty) return null;
    final data = await _request(
      'query (\$search: String) { Page(perPage: 1) { media(search: \$search, type: ANIME) { $_mediaFields } } }',
      {'search': cleaned},
    );
    final page = data['Page'] as Map<String, dynamic>? ?? const {};
    final list = page['media'] as List<dynamic>? ?? const [];
    for (final item in list) {
      if (item is Map<String, dynamic>) return AnimeMedia.fromJson(item);
    }
    return null;
  }

  Future<int> _viewerId() async {
    final data = await _request('query { Viewer { id } }', {});
    return data['Viewer']['id'] as int;
  }

  Future<void> saveListEntry({
    required int mediaId,
    required String status,
    required int progress,
    int? score,
  }) async {
    if (_accessToken == null) {
      throw const AniListException('Link AniList first.');
    }
    _cache.clear();
    await _request(
      '''mutation SaveEntry(\$mediaId: Int!, \$status: MediaListStatus!, \$progress: Int!, \$score: Float) {
      SaveMediaListEntry(mediaId: \$mediaId, status: \$status, progress: \$progress, score: \$score) { id status progress score updatedAt }
    }''',
      {
        'mediaId': mediaId,
        'status': status,
        'progress': progress,
        'score': score,
      },
    );
  }

  final HttpClient _client;
  final Map<String, _CachedResponse> _cache = {};

  static const _mediaFields = '''
    id
    idMal
    title { english romaji native }
    description(asHtml: false)
    bannerImage
    coverImage { large extraLarge color }
    season
    seasonYear
    format
    status
    source
    countryOfOrigin
    episodes
    duration
    averageScore
    genres
    synonyms
    startDate { year }
    mediaListEntry { status progress score updatedAt }
  ''';

  Future<HomeCatalogue> fetchHome() async {
    final now = DateTime.now();
    final season = switch (now.month) {
      <= 3 => 'WINTER',
      <= 6 => 'SPRING',
      <= 9 => 'SUMMER',
      _ => 'FALL',
    };

    const query =
        '''
      query HomeCatalogue(\$season: MediaSeason!, \$seasonYear: Int!) {
        trending: Page(page: 1, perPage: 16) {
          media(type: ANIME, sort: TRENDING_DESC, isAdult: false) {
            $_mediaFields
          }
        }
        popular: Page(page: 1, perPage: 16) {
          media(type: ANIME, sort: POPULARITY_DESC, isAdult: false) {
            $_mediaFields
          }
        }
        seasonal: Page(page: 1, perPage: 16) {
          media(
            type: ANIME
            season: \$season
            seasonYear: \$seasonYear
            sort: POPULARITY_DESC
            isAdult: false
          ) {
            $_mediaFields
          }
        }
      }
    ''';

    final data = await _request(query, {
      'season': season,
      'seasonYear': now.year,
    });

    List<AnimeMedia> items(String key) => _mediaList(data[key]['media']);

    var watching = <AnimeMedia>[];
    try {
      if (_accessToken == null) {
        throw const AniListException('Link AniList in Settings.');
      }
      final viewerId = await _viewerId();
      const watchingQuery =
          '''
        query UserWatching(\$userId: Int!) {
          MediaListCollection(
            userId: \$userId
            type: ANIME
            status_in: [CURRENT, REPEATING]
          ) {
            lists {
              entries {
                status
                progress
                score
                updatedAt
                media { $_mediaFields }
              }
            }
          }
        }
      ''';
      final listData = await _request(watchingQuery, {'userId': viewerId});
      final lists =
          listData['MediaListCollection']?['lists'] as List<dynamic>? ??
          const [];
      final entries = lists
          .expand((list) => (list['entries'] as List<dynamic>? ?? const []))
          .toList();
      watching = [
        for (final entry in entries) _entryMedia(entry as Map<String, dynamic>),
      ];
    } on Object {
      // A private or empty AniList list should not block the public catalogue.
    }

    return HomeCatalogue(
      trending: items('trending'),
      popular: items('popular'),
      seasonal: items('seasonal'),
      continueWatching: watching,
    );
  }

  Future<AniListPage> fetchPage({
    required int page,
    required String type,
    String search = '',
    String genre = '',
    String year = '',
    String season = '',
    String sort = 'TRENDING_DESC',
    String studio = '',
    String status = '',
    String country = '',
    String source = '',
    int? minScore,
    String minScoreRaw = '',
  }) async {
    final trimmed = search.trim();
    if (studio.trim().isNotEmpty) {
      return _fetchStudioPage(
        page: page,
        studio: studio.trim(),
        sort: sort,
        search: trimmed,
        genre: genre,
        year: year,
        season: season,
        status: status,
        country: country,
        source: source,
        minScore: double.tryParse(minScoreRaw),
      );
    }

    const query =
        '''
      query Browse(
        \$page: Int!
        \$perPage: Int!
        \$type: MediaType!
        \$search: String
        \$genre: String
        \$seasonYear: Int
        \$season: MediaSeason
        \$status: MediaStatus
        \$country: CountryCode
        \$source: MediaSource
        \$minScore: Int
        \$sort: [MediaSort]
      ) {
        Page(page: \$page, perPage: \$perPage) {
          pageInfo { total hasNextPage }
          media(
            type: \$type
            isAdult: false
            search: \$search
            genre: \$genre
            seasonYear: \$seasonYear
            season: \$season
            status: \$status
            countryOfOrigin: \$country
            source: \$source
            averageScore_greater: \$minScore
            sort: \$sort
          ) {
            $_mediaFields
          }
        }
      }
    ''';

    final data = await _request(query, {
      'page': page,
      'perPage': 24,
      'type': type,
      'search': trimmed.isEmpty ? null : trimmed,
      'genre': genre.isEmpty ? null : genre,
      'seasonYear': int.tryParse(year),
      'season': season.isEmpty ? null : season,
      'status': status.isEmpty ? null : status,
      'country': country.isEmpty ? null : country,
      'source': source.isEmpty ? null : source,
      'minScore': minScore,
      'sort': [sort],
    });
    final result = data['Page'] as Map<String, dynamic>;
    final info = result['pageInfo'] as Map<String, dynamic>;
    return AniListPage(
      items: _mediaList(result['media']),
      hasNextPage: info['hasNextPage'] as bool? ?? false,
      total: info['total'] as int? ?? 0,
    );
  }

  /// AniList cannot filter the main listing by studio, so a studio search
  /// fetches that studio's own catalogue and applies the remaining filters
  /// client-side (mirrors `browse.js`).
  Future<AniListPage> _fetchStudioPage({
    required int page,
    required String studio,
    required String sort,
    String search = '',
    String genre = '',
    String year = '',
    String season = '',
    String status = '',
    String country = '',
    String source = '',
    double? minScore,
  }) async {
    const query =
        '''
      query StudioCatalogue(
        \$search: String!
        \$page: Int!
        \$perPage: Int!
        \$sort: [MediaSort]
      ) {
        Studio(search: \$search) {
          id
          name
          media(page: \$page, perPage: \$perPage, sort: \$sort, isMain: true) {
            pageInfo { total hasNextPage }
            nodes { $_mediaFields }
          }
        }
      }
    ''';

    final matches = <AnimeMedia>[];
    var current = page;
    var hasNext = true;
    var tries = 0;

    while (matches.length < 12 && hasNext && tries < 4) {
      Map<String, dynamic> data;
      try {
        data = await _request(query, {
          'search': studio,
          'page': current,
          'perPage': 50,
          'sort': [sort],
        });
      } on AniListException catch (error) {
        // AniList answers 404 when no studio matches the search term.
        if (error.message.toLowerCase().contains('not found')) {
          return const AniListPage(items: [], hasNextPage: false, total: 0);
        }
        rethrow;
      }
      final studioData = data['Studio'] as Map<String, dynamic>?;
      final media = studioData?['media'] as Map<String, dynamic>?;
      if (media == null) {
        return const AniListPage(items: [], hasNextPage: false, total: 0);
      }
      matches.addAll(
        _mediaList(media['nodes']).where(
          (item) => _matchesFilters(
            item,
            search: search,
            genre: genre,
            year: year,
            season: season,
            status: status,
            country: country,
            source: source,
            minScore: minScore,
          ),
        ),
      );
      final info = media['pageInfo'] as Map<String, dynamic>? ?? const {};
      hasNext = info['hasNextPage'] as bool? ?? false;
      current++;
      tries++;
    }

    return AniListPage(
      items: matches,
      hasNextPage: hasNext,
      total: matches.length,
      nextPage: current,
    );
  }

  static bool _matchesFilters(
    AnimeMedia media, {
    required String search,
    required String genre,
    required String year,
    required String season,
    required String status,
    required String country,
    required String source,
    required double? minScore,
  }) {
    if (search.isNotEmpty) {
      final needle = search.toLowerCase();
      final haystack = [
        media.title,
        media.romajiTitle,
        media.nativeTitle,
      ].join(' ').toLowerCase();
      if (!haystack.contains(needle)) return false;
    }
    if (genre.isNotEmpty && !media.genres.contains(genre)) return false;
    if (year.isNotEmpty && media.year != int.tryParse(year)) return false;
    if (season.isNotEmpty && media.season != season) return false;
    if (status.isNotEmpty && media.status.replaceAll(' ', '_') != status) {
      return false;
    }
    if (country.isNotEmpty && media.country != country) return false;
    if (source.isNotEmpty && media.source.replaceAll(' ', '_') != source) {
      return false;
    }
    if (minScore != null && (media.score ?? 0) < minScore * 10) return false;
    return true;
  }

  Future<AnimeMedia> fetchMedia(int id) async {
    final details = await fetchMediaDetails(id);
    return details.media;
  }

  /// Metadata for the player only: skips characters, relations and
  /// recommendations so opening an episode stays a single light request.
  Future<AnimeMedia> fetchPlayerMedia(int id) async {
    final data = await _request(
      '''query PlayerMedia(\$id: Int!) {
        Media(id: \$id, type: ANIME) {
          $_mediaFields
        }
      }''',
      {'id': id},
    );
    final media = data['Media'];
    if (media is! Map<String, dynamic>) {
      throw const AniListException('Anime not found.');
    }
    return AnimeMedia.fromJson(media);
  }

  /// The selected anime plus its prequels and sequels, oldest first.
  ///
  /// A watch party needs the whole season run so the host can pick the right
  /// entry and the right episode. AniList exposes that through PREQUEL and
  /// SEQUEL relations, so this walks the graph breadth-first and stops after
  /// eight entries. [AnimeSeason.episodeCount] falls back to the next airing
  /// episode when AniList has not filled in a total yet.
  Future<List<AnimeSeason>> fetchSeasons(int id) async {
    final nodes = <int, Map<String, dynamic>>{};
    final queue = <int>[id];
    final seen = <int>{};

    while (queue.isNotEmpty && seen.length < 8) {
      final current = queue.removeAt(0);
      if (!seen.add(current)) continue;
      final data = await _request(
        '''query PartySeasons(\$id: Int!) {
          Media(id: \$id, type: ANIME) {
            $_mediaFields
            nextAiringEpisode { episode }
            relations {
              edges {
                relationType
                node {
                  $_mediaFields
                  nextAiringEpisode { episode }
                }
              }
            }
          }
        }''',
        {'id': current},
      );
      final media = data['Media'];
      if (media is! Map<String, dynamic>) continue;
      nodes[current] = media;

      final edges = media['relations']?['edges'] as List<dynamic>? ?? const [];
      for (final raw in edges) {
        if (raw is! Map<String, dynamic>) continue;
        final relation = raw['relationType'] as String? ?? '';
        if (relation != 'PREQUEL' && relation != 'SEQUEL') continue;
        final node = raw['node'] as Map<String, dynamic>?;
        final nodeId = node?['id'] as int? ?? 0;
        if (node == null || nodeId <= 0) continue;
        nodes.putIfAbsent(nodeId, () => node);
        if (!seen.contains(nodeId)) queue.add(nodeId);
      }
    }

    if (nodes.isEmpty) {
      throw const AniListException('Anime not found.');
    }

    const seasonOrder = {'WINTER': 0, 'SPRING': 1, 'SUMMER': 2, 'FALL': 3};
    final seasons = [
      for (final node in nodes.values)
        AnimeSeason(
          media: AnimeMedia.fromJson(node),
          episodeCount: _seasonEpisodeCount(node),
        ),
    ];
    seasons.sort((a, b) {
      final year = (a.media.year ?? 9999).compareTo(b.media.year ?? 9999);
      if (year != 0) return year;
      final season = (seasonOrder[a.media.season] ?? 9).compareTo(
        seasonOrder[b.media.season] ?? 9,
      );
      if (season != 0) return season;
      return a.media.id.compareTo(b.media.id);
    });
    return seasons;
  }

  static int _seasonEpisodeCount(Map<String, dynamic> node) {
    final episodes = node['episodes'] as int?;
    if (episodes != null && episodes > 0) return episodes;
    final next =
        (node['nextAiringEpisode'] as Map<String, dynamic>?)?['episode']
            as int?;
    if (next != null && next > 1) return next - 1;
    return 1;
  }

  Future<AnimeDetails> fetchMediaDetails(int id) async {
    const query =
        '''
      query MediaDetails(\$id: Int!) {
        Media(id: \$id, type: ANIME) {
          $_mediaFields
          studios(isMain: true) { nodes { name } }
          characters(sort: [ROLE, RELEVANCE], perPage: 16) {
            edges {
              role
              voiceActors(language: JAPANESE) { name { full } }
              node { id name { full native } image { large } }
            }
          }
          relations {
            edges {
              relationType
              node { $_mediaFields }
            }
          }
          recommendations(sort: RATING_DESC, perPage: 14) {
            nodes { mediaRecommendation { $_mediaFields } }
          }
        }
      }
    ''';
    final data = await _request(query, {'id': id});
    final media = data['Media'];
    if (media is! Map<String, dynamic>) {
      throw const AniListException('Anime not found.');
    }

    final studioNodes =
        (media['studios']?['nodes'] as List<dynamic>? ?? const []);
    final characters = <MediaCharacter>[];
    final characterEdges =
        media['characters']?['edges'] as List<dynamic>? ?? const [];
    for (final raw in characterEdges) {
      final edge = raw as Map<String, dynamic>;
      final node = edge['node'] as Map<String, dynamic>?;
      if (node == null) continue;
      final voices = edge['voiceActors'] as List<dynamic>? ?? const [];
      final voiceNode = voices.isEmpty
          ? null
          : voices.first as Map<String, dynamic>?;
      characters.add(
        MediaCharacter(
          id: node['id'] as int? ?? 0,
          name: (node['name']?['full'] as String?) ?? '',
          nativeName: (node['name']?['native'] as String?) ?? '',
          image: (node['image']?['large'] as String?) ?? '',
          role: edge['role'] as String? ?? '',
          voiceActor: voiceNode?['name']?['full'] as String?,
        ),
      );
    }

    final related = <AnimeMedia>[];
    final seenRelated = <int>{};
    final relationEdges =
        media['relations']?['edges'] as List<dynamic>? ?? const [];
    for (final raw in relationEdges) {
      final edge = raw as Map<String, dynamic>;
      final node = edge['node'] as Map<String, dynamic>?;
      if (node == null) continue;
      final item = AnimeMedia.fromJson(node);
      if (item.id == id || !seenRelated.add(item.id)) continue;
      related.add(item);
    }

    final recommendations = <AnimeMedia>[];
    final seenRecommended = <int>{};
    final recNodes =
        media['recommendations']?['nodes'] as List<dynamic>? ?? const [];
    for (final raw in recNodes) {
      final node = raw as Map<String, dynamic>;
      final mediaNode = node['mediaRecommendation'] as Map<String, dynamic>?;
      if (mediaNode == null) continue;
      final item = AnimeMedia.fromJson(mediaNode);
      if (item.id == id || !seenRecommended.add(item.id)) continue;
      recommendations.add(item);
    }

    return AnimeDetails(
      media: AnimeMedia.fromJson(media),
      characters: characters,
      related: related,
      recommendations: recommendations,
      studio: studioNodes.isEmpty
          ? null
          : (studioNodes.first as Map<String, dynamic>)['name'] as String?,
    );
  }

  /// Episode previews exposed by AniList's legal streaming metadata: the
  /// episode still, a clean episode title and the streaming site. Some anime
  /// have no entries or only a subset of episodes, so callers keep the series
  /// artwork as a fallback for missing numbers.
  Future<Map<int, EpisodePreview>> fetchEpisodePreviews(int id) async {
    final data = await _request(
      '''query PlayerEpisodePreviews(\$id: Int!) {
        Media(id: \$id, type: ANIME) {
          streamingEpisodes { title thumbnail site }
        }
      }''',
      {'id': id},
    );
    final raw = data['Media']?['streamingEpisodes'];
    if (raw is! List) return const {};
    final result = <int, EpisodePreview>{};
    final prefix = RegExp(
      r'^\s*(?:episode|ep\.?|e|#)\s*(\d+)\b',
      caseSensitive: false,
    );
    final trailing = RegExp(
      r'\b(?:episode|ep\.?|e|#)\s*(\d+)\s*$',
      caseSensitive: false,
    );
    final anywhere = RegExp(
      r'\b(?:episode|ep\.?|#)\s*(\d+)\b',
      caseSensitive: false,
    );
    final separator = RegExp(r'^\s*[-–—:·|]\s*');
    for (final node in raw) {
      if (node is! Map<String, dynamic>) continue;
      final title = (node['title'] as String? ?? '').trim();
      final thumbnail = (node['thumbnail'] as String? ?? '').trim();
      final site = (node['site'] as String? ?? '').trim();
      final match =
          prefix.firstMatch(title) ??
          trailing.firstMatch(title) ??
          anywhere.firstMatch(title) ??
          RegExp(r'^\s*(\d+)\s*[-:|]').firstMatch(title);
      final parsed = int.tryParse(match?.group(1) ?? '');
      // AniList only returns selected licensed-stream entries. Never assign
      // an unnumbered item to the next episode: streamingEpisodes can be
      // sparse or out of order, and that would attach the wrong still/title.
      if (parsed == null || parsed < 1) continue;
      final number = parsed;
      var clean = title;
      if (match != null && match.start == 0) {
        clean = title.substring(match.end).replaceFirst(separator, '').trim();
      } else if (match != null) {
        clean = title.substring(0, match.start).trim();
      }
      if (thumbnail.isEmpty && clean.isEmpty) continue;
      result[number] = EpisodePreview(
        title: clean,
        thumbnail: thumbnail,
        site: site,
      );
    }
    return result;
  }

  /// Thumbnail-only view of [fetchEpisodePreviews].
  Future<Map<int, String>> fetchEpisodeThumbnails(int id) async {
    final previews = await fetchEpisodePreviews(id);
    return {
      for (final entry in previews.entries)
        if (entry.value.thumbnail.isNotEmpty) entry.key: entry.value.thumbnail,
    };
  }

  /// Loads a character's biography on demand (used by the character modal so
  /// the details grid never pre-fetches every bio).
  Future<CharacterDetails> fetchCharacter(int id) async {
    final data = await _request(
      '''query CharacterDetail(\$id: Int!) {
        Character(id: \$id) {
          id
          name { full native }
          image { large }
          description(asHtml: false)
          favourites
        }
      }''',
      {'id': id},
    );
    final node = data['Character'] as Map<String, dynamic>?;
    if (node == null) {
      throw const AniListException('Character not found.');
    }
    return CharacterDetails(
      id: node['id'] as int? ?? id,
      name: (node['name']?['full'] as String?) ?? '',
      nativeName: (node['name']?['native'] as String?) ?? '',
      image: (node['image']?['large'] as String?) ?? '',
      description: cleanAniListText(node['description'] as String? ?? ''),
      favourites: node['favourites'] as int? ?? 0,
    );
  }

  /// Lightweight trending row query used by the quick-search empty state.
  Future<List<AnimeMedia>> fetchTrending({int perPage = 5}) async {
    final data = await _request(
      '''query QuickTrending(\$perPage: Int!) {
      Page(page: 1, perPage: \$perPage) {
        media(type: ANIME, sort: TRENDING_DESC, isAdult: false) {
          $_mediaFields
        }
      }
    }''',
      {'perPage': perPage},
    );
    return _mediaList(data['Page']?['media']);
  }

  /// Searches AniList for the My List "Add anime" modal and the Ctrl+K
  /// palette. Exact/prefix title matches lead, then the most popular titles
  /// matching the typed words fill the rest, so a short query still returns
  /// recognisable anime instead of obscure entries.
  Future<List<AnimeMedia>> searchMedia(
    String search, {
    int perPage = 10,
  }) async {
    final data = await _request(
      '''query AddSearch(\$search: String!, \$perPage: Int!) {
      relevant: Page(page: 1, perPage: \$perPage) {
        media(type: ANIME, search: \$search, sort: SEARCH_MATCH, isAdult: false) {
          $_mediaFields
        }
      }
      popular: Page(page: 1, perPage: \$perPage) {
        media(type: ANIME, search: \$search, sort: POPULARITY_DESC, isAdult: false) {
          $_mediaFields
        }
      }
    }''',
      {'search': search, 'perPage': perPage},
    );

    final relevant = _mediaList(data['relevant']?['media']);
    final popular = _mediaList(data['popular']?['media']);
    final needle = search.trim().toLowerCase();
    final lead = needle.isEmpty
        ? const <AnimeMedia>[]
        : relevant
              .where((item) => item.title.toLowerCase().startsWith(needle))
              .toList();

    final seen = lead.map((item) => item.id).toSet();
    final merged = <AnimeMedia>[...lead];
    for (final item in [...relevant, ...popular]) {
      if (merged.length >= perPage) break;
      if (seen.add(item.id)) merged.add(item);
    }
    return merged;
  }

  /// Fetches every entry on the viewer's anime list (all statuses, all chunks).
  /// AniList caps `perChunk` at 500, so large libraries take a couple of calls.
  Future<List<AnimeMedia>> fetchUserList({bool fresh = false}) async {
    if (_accessToken == null) {
      throw const AniListException('Link AniList in Settings.');
    }
    final viewerId = await _viewerId();
    final items = <AnimeMedia>[];
    var chunk = 1;
    var hasNextChunk = true;
    while (hasNextChunk) {
      final data = await _request(
        '''query UserAnimeList(\$userId: Int!, \$chunk: Int) {
        MediaListCollection(userId: \$userId, type: ANIME, chunk: \$chunk, perChunk: 500) {
          hasNextChunk
          lists {
            entries {
              status
              progress
              score(format: POINT_10)
              updatedAt
              media { $_mediaFields }
            }
          }
        }
      }''',
        {'userId': viewerId, 'chunk': chunk},
        fresh: fresh,
      );
      final collection = data['MediaListCollection'] as Map<String, dynamic>?;
      final lists = collection?['lists'] as List<dynamic>? ?? const [];
      for (final list in lists) {
        final entries =
            (list as Map<String, dynamic>)['entries'] as List<dynamic>? ??
            const [];
        items.addAll(
          entries.map((entry) => _entryMedia(entry as Map<String, dynamic>)),
        );
      }
      hasNextChunk = collection?['hasNextChunk'] as bool? ?? false;
      chunk++;
      if (chunk > 20) break;
    }
    return items;
  }

  AnimeMedia _mediaFromEntry(dynamic value) =>
      AnimeMedia.fromJson(value as Map<String, dynamic>);

  AnimeMedia _entryMedia(Map<String, dynamic> entry) {
    final base = AnimeMedia.fromJson(
      entry['media'] as Map<String, dynamic>? ?? const {},
    );
    final score = (entry['score'] as num?)?.toDouble();
    return base.copyWith(
      listStatus: entry['status'] as String?,
      listProgress: entry['progress'] as int?,
      listScore: score,
      listUpdatedAt: switch (entry['updatedAt']) {
        final int seconds => DateTime.fromMillisecondsSinceEpoch(
          seconds * 1000,
        ),
        _ => null,
      },
    );
  }

  List<AnimeMedia> _mediaList(dynamic value) =>
      (value as List<dynamic>? ?? []).map(_mediaFromEntry).toList();

  Future<Map<String, dynamic>> _request(
    String query,
    Map<String, dynamic> variables, {
    bool fresh = false,
  }) async {
    // AniList rejects explicit `null` filter arguments with
    // "Illegal operator and value combination", so omit them entirely.
    final cleaned = <String, dynamic>{
      for (final entry in variables.entries)
        if (entry.value != null) entry.key: entry.value,
    };
    final cacheKey =
        '${_accessToken ?? 'public'}|$query|${jsonEncode(cleaned)}';
    final cached = _cache[cacheKey];
    if (!fresh &&
        cached != null &&
        DateTime.now().difference(cached.createdAt) <
            const Duration(minutes: 5)) {
      return cached.data;
    }

    final request = await _client.postUrl(Uri.parse(endpoint));
    if (_accessToken != null) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $_accessToken',
      );
    }
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.write(jsonEncode({'query': query, 'variables': cleaned}));
    final response = await request.close().timeout(const Duration(seconds: 18));
    final payload =
        jsonDecode(await response.transform(utf8.decoder).join())
            as Map<String, dynamic>;

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errors = payload['errors'] as List<dynamic>? ?? const [];
      final message = errors.isNotEmpty
          ? errors.first['message'] as String? ?? 'AniList request failed.'
          : 'AniList returned HTTP ${response.statusCode}.';
      throw AniListException(message);
    }
    final errors = payload['errors'] as List<dynamic>? ?? const [];
    if (errors.isNotEmpty) {
      throw AniListException(
        errors.first['message'] as String? ?? 'AniList request failed.',
      );
    }
    final data = payload['data'] as Map<String, dynamic>?;
    if (data == null) throw const AniListException('AniList returned no data.');

    _cache[cacheKey] = _CachedResponse(DateTime.now(), data);
    return data;
  }

  void dispose() => _client.close(force: true);
}

final aniListService = AniListService();

/// The signed-in AniList account as the app displays it.
class AniListViewer {
  const AniListViewer({
    required this.id,
    required this.name,
    required this.avatarUrl,
  });

  final int id;
  final String name;
  final String avatarUrl;
}

class AniListException implements Exception {
  const AniListException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One entry in a season run: the anime itself and how many episodes the room
/// can offer. [episodeCount] is AniList's total, or the episode before the
/// next airing one when the show is still running.
class AnimeSeason {
  const AnimeSeason({required this.media, required this.episodeCount});

  final AnimeMedia media;
  final int episodeCount;
}

class _CachedResponse {
  const _CachedResponse(this.createdAt, this.data);
  final DateTime createdAt;
  final Map<String, dynamic> data;
}
