/// AniList returns HTML in descriptions; collapse it to readable plain text.
String cleanAniListText(String value) => value
    .replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]*\)'),
      (match) => match[1] ?? '',
    )
    .replaceAllMapped(
      RegExp(r'~!(.+?)!~', dotAll: true),
      (match) => match[1] ?? '',
    )
    .replaceAll('__', '')
    .replaceAll('**', '')
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAll('&quot;', '"')
    .replaceAll('&#039;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll('&mdash;', '—')
    .replaceAll('&ndash;', '–')
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

class AnimeMedia {
  const AnimeMedia({
    required this.id,
    this.malId,
    required this.title,
    required this.nativeTitle,
    this.romajiTitle = '',
    required this.coverImage,
    required this.bannerImage,
    required this.description,
    required this.format,
    required this.status,
    this.source = '',
    required this.score,
    required this.episodes,
    required this.season,
    required this.year,
    required this.genres,
    required this.coverColor,
    this.country = '',
    this.synonyms = const [],
    this.duration,
    this.listStatus,
    this.listProgress,
    this.listScore,
    this.listUpdatedAt,
  });

  final int id;
  final int? malId;
  final String title;
  final String nativeTitle;
  final String romajiTitle;
  final String coverImage;
  final String bannerImage;
  final String description;
  final String format;
  final String status;
  final String source;
  final int? score;
  final int? episodes;
  final String season;
  final int? year;
  final List<String> genres;
  final String? coverColor;
  final String country;
  final List<String> synonyms;
  final int? duration;
  final String? listStatus;
  final int? listProgress;
  final double? listScore;
  final DateTime? listUpdatedAt;

  bool get isOnList => listStatus != null;

  String get heroImage => bannerImage.isNotEmpty ? bannerImage : coverImage;

  /// `FALL 2026` — the reference's hero metadata format.
  String get seasonLabel {
    if (season.isEmpty) return year == null ? '' : '$year';
    final pretty = season[0] + season.substring(1).toLowerCase();
    return year == null ? pretty : '$pretty $year';
  }

  String get listStatusLabel => switch (listStatus) {
    'CURRENT' => 'Watching',
    'PLANNING' => 'Planning',
    'COMPLETED' => 'Completed',
    'PAUSED' => 'Paused',
    'DROPPED' => 'Dropped',
    'REPEATING' => 'Rewatching',
    _ => 'On your list',
  };

  AnimeMedia copyWith({
    String? listStatus,
    int? listProgress,
    double? listScore,
    DateTime? listUpdatedAt,
    bool clearEntry = false,
  }) => AnimeMedia(
    id: id,
    malId: malId,
    title: title,
    nativeTitle: nativeTitle,
    romajiTitle: romajiTitle,
    coverImage: coverImage,
    bannerImage: bannerImage,
    description: description,
    format: format,
    status: status,
    source: source,
    score: score,
    episodes: episodes,
    season: season,
    year: year,
    genres: genres,
    coverColor: coverColor,
    country: country,
    synonyms: synonyms,
    duration: duration,
    listStatus: clearEntry ? null : (listStatus ?? this.listStatus),
    listProgress: clearEntry ? null : (listProgress ?? this.listProgress),
    listScore: clearEntry ? null : (listScore ?? this.listScore),
    listUpdatedAt: clearEntry ? null : (listUpdatedAt ?? this.listUpdatedAt),
  );

  factory AnimeMedia.fromJson(Map<String, dynamic> json) {
    final titles = json['title'] as Map<String, dynamic>? ?? const {};
    final cover = json['coverImage'] as Map<String, dynamic>? ?? const {};
    final date = json['startDate'] as Map<String, dynamic>? ?? const {};
    final banner = json['bannerImage'] as String? ?? '';
    final entry = json['mediaListEntry'] as Map<String, dynamic>?;
    final description = cleanAniListText(json['description'] as String? ?? '');

    return AnimeMedia(
      id: json['id'] as int? ?? 0,
      malId: json['idMal'] as int?,
      title:
          (titles['english'] as String?) ??
          (titles['romaji'] as String?) ??
          (titles['native'] as String?) ??
          'Untitled',
      nativeTitle: (titles['native'] as String?) ?? '',
      romajiTitle: (titles['romaji'] as String?) ?? '',
      coverImage:
          (cover['extraLarge'] as String?) ?? (cover['large'] as String?) ?? '',
      bannerImage: banner,
      description: description,
      format: (json['format'] as String? ?? '').replaceAll('_', ' '),
      status: (json['status'] as String? ?? '').replaceAll('_', ' '),
      source: (json['source'] as String? ?? '').replaceAll('_', ' '),
      score: json['averageScore'] as int?,
      episodes: json['episodes'] as int?,
      season: json['season'] as String? ?? '',
      year: (json['seasonYear'] as int?) ?? (date['year'] as int?),
      genres: (json['genres'] as List<dynamic>? ?? const []).cast<String>(),
      coverColor: cover['color'] as String?,
      country: json['countryOfOrigin'] as String? ?? '',
      synonyms: (json['synonyms'] as List<dynamic>? ?? const []).cast<String>(),
      duration: json['duration'] as int?,
      listStatus: entry?['status'] as String?,
      listProgress: entry?['progress'] as int?,
      listScore: (entry?['score'] as num?)?.toDouble(),
      listUpdatedAt: switch (entry?['updatedAt']) {
        final int seconds => DateTime.fromMillisecondsSinceEpoch(
          seconds * 1000,
        ),
        _ => null,
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'idMal': malId,
    'title': {'english': title, 'native': nativeTitle, 'romaji': romajiTitle},
    'description': description,
    'bannerImage': bannerImage,
    'coverImage': {'extraLarge': coverImage, 'color': coverColor},
    'format': format,
    'status': status,
    'source': source,
    'averageScore': score,
    'episodes': episodes,
    'season': season,
    'seasonYear': year,
    'genres': genres,
    'synonyms': synonyms,
    'duration': duration,
    'mediaListEntry': {
      'status': listStatus,
      'progress': listProgress,
      'score': listScore,
      'updatedAt': listUpdatedAt == null
          ? null
          : listUpdatedAt!.millisecondsSinceEpoch ~/ 1000,
    },
  };
}

class MediaCharacter {
  const MediaCharacter({
    required this.id,
    required this.name,
    required this.nativeName,
    required this.image,
    required this.role,
    this.voiceActor,
  });

  final int id;
  final String name;
  final String nativeName;
  final String image;
  final String role;
  final String? voiceActor;

  String get subtitle =>
      voiceActor?.isNotEmpty == true ? 'CV · $voiceActor' : _roleLabel;

  String get _roleLabel {
    if (role.isEmpty) return '';
    final lower = role.toLowerCase();
    return lower[0].toUpperCase() + lower.substring(1);
  }
}

class AnimeDetails {
  const AnimeDetails({
    required this.media,
    required this.characters,
    required this.related,
    required this.recommendations,
    required this.studio,
  });

  final AnimeMedia media;
  final List<MediaCharacter> characters;
  final List<AnimeMedia> related;
  final List<AnimeMedia> recommendations;
  final String? studio;
}

class AniListPage {
  const AniListPage({
    required this.items,
    required this.hasNextPage,
    required this.total,
    this.nextPage,
  });

  final List<AnimeMedia> items;
  final bool hasNextPage;
  final int total;

  /// Page to request next (studio mode consumes several pages per request).
  final int? nextPage;
}

class HomeCatalogue {
  const HomeCatalogue({
    required this.trending,
    required this.popular,
    required this.seasonal,
    required this.continueWatching,
  });

  final List<AnimeMedia> trending;
  final List<AnimeMedia> popular;
  final List<AnimeMedia> seasonal;
  final List<AnimeMedia> continueWatching;
}

/// Full character record fetched lazily when a character card is opened.
class CharacterDetails {
  const CharacterDetails({
    required this.id,
    required this.name,
    required this.nativeName,
    required this.image,
    required this.description,
    required this.favourites,
  });

  final int id;
  final String name;
  final String nativeName;
  final String image;
  final String description;
  final int favourites;
}
