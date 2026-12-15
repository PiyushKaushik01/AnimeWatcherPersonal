import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A streaming source the Anivexa API can play.
class StreamProviderOption {
  const StreamProviderOption({
    required this.id,
    required this.label,
    required this.referer,
  });

  final String id;
  final String label;
  final String referer;

  /// Sources ordered best to worst. The player tries them in this order, so
  /// the most reliable source is always attempted before slower ones.
  static const options = <StreamProviderOption>[
    StreamProviderOption(
      id: 'reanime',
      label: 'ReAnime',
      referer: 'https://reanime.net/',
    ),
    StreamProviderOption(
      id: 'anihq',
      label: 'AniHQ',
      referer: 'https://anihq.to/',
    ),
    StreamProviderOption(
      id: 'anizone',
      label: 'AniZone',
      referer: 'https://anizone.to/',
    ),
    StreamProviderOption(
      id: 'animegg',
      label: 'AnimeGG',
      referer: 'https://www.animegg.org/',
    ),
    StreamProviderOption(
      id: 'kaa',
      label: 'KickAssAnime',
      referer: 'https://krussdomi.com/',
    ),
  ];

  static StreamProviderOption byId(String id) => options.firstWhere(
    (option) => option.id == id,
    orElse: () => options.first,
  );
}

class StreamEpisode {
  const StreamEpisode({required this.number, required this.title});

  final int number;
  final String title;
}

class SubtitleSource {
  const SubtitleSource({
    required this.url,
    required this.label,
    this.language = 'en',
    this.isDefault = false,
  });

  final String url;
  final String label;
  final String language;
  final bool isDefault;

  bool get isEnglish => language == 'en' || language.startsWith('en-');
}

class StreamSource {
  const StreamSource({
    required this.type,
    required this.url,
    this.server = '',
    this.subtitles = const [],
    this.playlistKey = '',
  });

  final String type;
  final String url;
  final String server;
  final List<SubtitleSource> subtitles;

  /// Some providers (FlixCloud-backed ones such as ReAnime) XOR-encrypt their
  /// HLS playlists. The `/proxy` route needs this key to decode them.
  final String playlistKey;

  bool get isPlayable =>
      type == 'hls' ||
      type == 'mp4' ||
      url.contains('.m3u8') ||
      url.contains('.mp4');
}

class EpisodeCatalogue {
  const EpisodeCatalogue({required this.episodes, this.malId});

  final List<StreamEpisode> episodes;
  final int? malId;
}

class WatchResult {
  const WatchResult({required this.sources});

  final List<StreamSource> sources;
}

class SkipInterval {
  const SkipInterval({required this.start, required this.end});

  final Duration start;
  final Duration end;
}

class StreamingException implements Exception {
  const StreamingException(this.message, {this.connection = false});

  final String message;
  final bool connection;

  @override
  String toString() => message;
}

/// Thin client for the self-hosted Anivexa API (`node server.js`).
///
/// The Flutter app never scrapes a provider itself: episodes come from
/// `/episodes/<provider>/<id>` and the playable manifest from
/// `/watch/<provider>/<id>/<sub|dub>/<provider>-<ep>`. Manifests, media and
/// subtitles are passed to the local `/proxy` route so the Node server adds the
/// provider Referer and rewrites child playlist URLs.
class StreamingService {
  StreamingService({String baseUrl = 'http://localhost:4000'})
    : _baseUrl = _cleanBase(baseUrl);

  String _baseUrl;

  String get baseUrl => _baseUrl;

  set baseUrl(String value) => _baseUrl = _cleanBase(value);

  static String _cleanBase(String value) {
    var base = value.trim();
    if (base.isEmpty) return 'http://localhost:4000';
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      base = 'http://$base';
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  String proxyUrl(
    String url, {
    String provider = 'reanime',
    String playlistKey = '',
  }) {
    final referer = StreamProviderOption.byId(provider).referer;
    final key = playlistKey.trim();
    return '$_baseUrl/proxy?url=${Uri.encodeComponent(url)}'
        '&ref=${Uri.encodeComponent(referer)}'
        '${key.isEmpty ? '' : '&key=${Uri.encodeComponent(key)}'}';
  }

  Future<EpisodeCatalogue> fetchEpisodes({
    required int anilistId,
    required String provider,
    required String audio,
  }) async {
    final data = await _getJson('/episodes/$provider/$anilistId');
    final malId = _intValue(
      (data['mappings'] as Map<String, dynamic>?)?['malId'],
    );
    final node = data[provider];
    final episodes = <StreamEpisode>[];
    if (node is Map<String, dynamic>) {
      final groups = node['episodes'];
      if (groups is Map<String, dynamic>) {
        final preferred = groups[audio];
        final fallback = groups[audio == 'dub' ? 'sub' : 'dub'];
        final list = switch (preferred) {
          final List<dynamic> value when value.isNotEmpty => value,
          _ => fallback,
        };
        if (list is List<dynamic>) {
          for (final raw in list) {
            if (raw is! Map<String, dynamic>) continue;
            final number = _intValue(raw['number']);
            if (number == null || number < 1) continue;
            final title = (raw['title'] as String? ?? '').trim();
            episodes.add(
              StreamEpisode(
                number: number,
                title: title.isEmpty ? 'Episode $number' : title,
              ),
            );
          }
        }
      }
    }
    episodes.sort((a, b) => a.number.compareTo(b.number));
    return EpisodeCatalogue(episodes: episodes, malId: malId);
  }

  Future<WatchResult> fetchWatch({
    required int anilistId,
    required String provider,
    required String audio,
    required int episode,
  }) async {
    final data = await _getJson(
      '/watch/$provider/$anilistId/$audio/$provider-$episode',
    );
    final sources = <StreamSource>[];
    final sharedSubtitles = _parseSubtitles(data['subtitles']);
    final raw = data['streams'];
    if (raw is List<dynamic>) {
      for (final item in raw) {
        if (item is! Map<String, dynamic>) continue;
        final url = item['url'] as String? ?? item['src'] as String? ?? '';
        if (url.isEmpty) continue;
        final subtitles = _parseSubtitles(item['subtitles']);
        sources.add(
          StreamSource(
            type: item['type'] as String? ?? '',
            url: url,
            server: item['server'] as String? ?? '',
            subtitles: subtitles.isEmpty ? sharedSubtitles : subtitles,
            playlistKey:
                (item['playlist_key'] as String? ??
                        item['playlistKey'] as String? ??
                        item['key'] as String? ??
                        '')
                    .trim(),
          ),
        );
      }
    }
    return WatchResult(sources: sources);
  }

  /// Providers disagree on how they describe a subtitle track. ReAnime sends
  /// `language`, AniZone sends `title`, others only put a language hint in the
  /// filename. Normalise all of that into a readable language name.
  static List<SubtitleSource> _parseSubtitles(Object? raw) {
    if (raw is! List<dynamic>) return const [];
    final out = <SubtitleSource>[];
    final seenUrls = <String>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final map = item.map((key, value) => MapEntry('$key', value));
      final url =
          (map['url'] ?? map['file'] ?? map['src'] ?? map['track'] ?? '')
              .toString()
              .trim();
      if (url.isEmpty || !seenUrls.add(url)) continue;
      final rawLanguage =
          (map['language'] ??
                  map['languageCode'] ??
                  map['lang'] ??
                  map['srclang'] ??
                  map['locale'] ??
                  '')
              .toString();
      final rawLabel =
          (map['label'] ?? map['title'] ?? map['name'] ?? map['display'] ?? '')
              .toString();
      final language = _languageCode(rawLanguage, rawLabel, url);
      out.add(
        SubtitleSource(
          url: url,
          label: _cleanSubtitleLabel(rawLabel, rawLanguage, language),
          language: language,
          isDefault:
              map['default'] == true ||
              map['isDefault'] == true ||
              map['is_default'] == true,
        ),
      );
    }
    // English first, then the provider's default track, then alphabetical.
    out.sort((a, b) {
      final aEnglish = a.isEnglish ? 0 : 1;
      final bEnglish = b.isEnglish ? 0 : 1;
      if (aEnglish != bEnglish) return aEnglish.compareTo(bEnglish);
      if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    final counts = <String, int>{};
    for (var index = 0; index < out.length; index++) {
      final track = out[index];
      final count = counts.update(
        track.label,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
      if (count > 1) {
        final extension = _subtitleExtension(track.url);
        out[index] = SubtitleSource(
          url: track.url,
          label:
              '${track.label} · ${extension.isEmpty ? count : extension.toUpperCase()}',
          language: track.language,
          isDefault: track.isDefault,
        );
      }
    }
    return out;
  }

  static const _languageCodes = <String, String>{
    'en': 'en',
    'eng': 'en',
    'english': 'en',
    'es': 'es',
    'spa': 'es',
    'spanish': 'es',
    'español': 'es',
    'espanol': 'es',
    'castellano': 'es',
    'latino': 'es',
    'latin american spanish': 'es',
    'fr': 'fr',
    'fre': 'fr',
    'fra': 'fr',
    'french': 'fr',
    'français': 'fr',
    'francais': 'fr',
    'de': 'de',
    'ger': 'de',
    'deu': 'de',
    'german': 'de',
    'deutsch': 'de',
    'it': 'it',
    'ita': 'it',
    'italian': 'it',
    'italiano': 'it',
    'pt': 'pt',
    'por': 'pt',
    'portuguese': 'pt',
    'português': 'pt',
    'portugues': 'pt',
    'ru': 'ru',
    'rus': 'ru',
    'russian': 'ru',
    'русский': 'ru',
    'ar': 'ar',
    'ara': 'ar',
    'arabic': 'ar',
    'العربية': 'ar',
    'tr': 'tr',
    'tur': 'tr',
    'turkish': 'tr',
    'türkçe': 'tr',
    'turkce': 'tr',
    'id': 'id',
    'ind': 'id',
    'indonesian': 'id',
    'bahasa indonesia': 'id',
    'vi': 'vi',
    'vie': 'vi',
    'vietnamese': 'vi',
    'tiếng việt': 'vi',
    'tieng viet': 'vi',
    'th': 'th',
    'tha': 'th',
    'thai': 'th',
    'ไทย': 'th',
    'ko': 'ko',
    'kor': 'ko',
    'korean': 'ko',
    '한국어': 'ko',
    'ja': 'ja',
    'jpn': 'ja',
    'japanese': 'ja',
    '日本語': 'ja',
    'zh': 'zh',
    'chi': 'zh',
    'zho': 'zh',
    'chinese': 'zh',
    'mandarin': 'zh',
    'cantonese': 'zh',
    '中文': 'zh',
    'nl': 'nl',
    'dut': 'nl',
    'nld': 'nl',
    'dutch': 'nl',
    'pl': 'pl',
    'pol': 'pl',
    'polish': 'pl',
    'polski': 'pl',
    'uk': 'uk',
    'ukr': 'uk',
    'ukrainian': 'uk',
    'ro': 'ro',
    'ron': 'ro',
    'rum': 'ro',
    'romanian': 'ro',
    'hu': 'hu',
    'hun': 'hu',
    'hungarian': 'hu',
    'cs': 'cs',
    'cze': 'cs',
    'ces': 'cs',
    'czech': 'cs',
    'sv': 'sv',
    'swe': 'sv',
    'swedish': 'sv',
    'da': 'da',
    'dan': 'da',
    'danish': 'da',
    'fi': 'fi',
    'fin': 'fi',
    'finnish': 'fi',
    'no': 'no',
    'nor': 'no',
    'norwegian': 'no',
    'el': 'el',
    'gre': 'el',
    'ell': 'el',
    'greek': 'el',
    'he': 'he',
    'heb': 'he',
    'hebrew': 'he',
    'tl': 'tl',
    'fil': 'tl',
    'tagalog': 'tl',
    'filipino': 'tl',
    'ms': 'ms',
    'may': 'ms',
    'msa': 'ms',
    'malay': 'ms',
    'hi': 'hi',
    'hin': 'hi',
    'hindi': 'hi',
    'bn': 'bn',
    'ben': 'bn',
    'bengali': 'bn',
    'ta': 'ta',
    'tam': 'ta',
    'tamil': 'ta',
    'te': 'te',
    'tel': 'te',
    'telugu': 'te',
    'ml': 'ml',
    'mal': 'ml',
    'malayalam': 'ml',
    'ur': 'ur',
    'urd': 'ur',
    'urdu': 'ur',
    'fa': 'fa',
    'per': 'fa',
    'fas': 'fa',
    'persian': 'fa',
    'farsi': 'fa',
  };

  static const _languageNames = <String, String>{
    'en': 'English',
    'es': 'Spanish',
    'fr': 'French',
    'de': 'German',
    'it': 'Italian',
    'pt': 'Portuguese',
    'ru': 'Russian',
    'ar': 'Arabic',
    'tr': 'Turkish',
    'id': 'Indonesian',
    'vi': 'Vietnamese',
    'th': 'Thai',
    'ko': 'Korean',
    'ja': 'Japanese',
    'zh': 'Chinese',
    'nl': 'Dutch',
    'pl': 'Polish',
    'uk': 'Ukrainian',
    'ro': 'Romanian',
    'hu': 'Hungarian',
    'cs': 'Czech',
    'sv': 'Swedish',
    'da': 'Danish',
    'fi': 'Finnish',
    'no': 'Norwegian',
    'el': 'Greek',
    'he': 'Hebrew',
    'tl': 'Tagalog',
    'ms': 'Malay',
    'hi': 'Hindi',
    'bn': 'Bengali',
    'ta': 'Tamil',
    'te': 'Telugu',
    'ml': 'Malayalam',
    'ur': 'Urdu',
    'fa': 'Persian',
    'und': 'Subtitles',
  };

  static const _genericLabels = {
    'sub',
    'subs',
    'subtitle',
    'subtitles',
    'track',
    'default',
    'unknown',
    'und',
    'caption',
    'captions',
  };

  static String _languageCode(String rawLanguage, String rawLabel, String url) {
    final language = rawLanguage.trim().toLowerCase();
    final direct = _languageCodes[language];
    if (direct != null) return direct;
    // BCP-47 tags such as en-US, pt_BR or zh-Hans.
    final primary = language.split(RegExp(r'[-_]')).first;
    final primaryMatch = _languageCodes[primary];
    if (primaryMatch != null) return primaryMatch;

    final haystack = '$rawLanguage $rawLabel $url'.toLowerCase();
    final aliases = _languageCodes.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final alias in aliases) {
      if (alias.length <= 2) continue;
      if (haystack.contains(alias)) return _languageCodes[alias]!;
    }
    // Short codes only when they appear as their own token.
    final code = RegExp(
      r'(?:^|[^a-z])([a-z]{2,3})(?:[^a-z]|$)',
    ).firstMatch(language)?.group(1);
    final codeMatch = code == null ? null : _languageCodes[code];
    if (codeMatch != null) return codeMatch;
    // Filename hints such as `_eng_10.srt` or `Show.EN.srt`.
    final hint = RegExp(
      r'(?:^|[^a-z])(eng|spa|fre|fra|ger|deu|ita|por|rus|ara|tur|ind|vie|tha|kor|jpn|chi|zho|dut|nld|pol)(?:[^a-z]|$)',
    ).firstMatch(haystack)?.group(1);
    if (hint != null) return _languageCodes[hint] ?? 'und';
    return 'und';
  }

  static String _cleanSubtitleLabel(
    String rawLabel,
    String rawLanguage,
    String language,
  ) {
    var base = _languageNames[language] ?? 'Subtitles';
    final raw = (rawLabel.trim().isNotEmpty ? rawLabel : rawLanguage)
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(r'\/', '/')
        .replaceAll(RegExp(r'_\d+$'), '');
    final lower = raw.toLowerCase();
    if (language == 'zh') {
      if (lower.contains('traditional') || lower.contains('trad')) {
        base = 'Chinese (Traditional)';
      } else if (lower.contains('simplified') || lower.contains('simp')) {
        base = 'Chinese (Simplified)';
      }
    }
    if (raw.isEmpty ||
        _genericLabels.contains(lower) ||
        RegExp(r'^(sub|subtitle|track)\s*\d*$').hasMatch(lower)) {
      return base;
    }
    final descriptors = _subtitleDescriptors(raw, language);
    final existing = base.toLowerCase();
    final extra = descriptors
        .where((tag) => !existing.contains(tag.toLowerCase()))
        .toList();
    if (extra.isEmpty) return base;
    return '$base (${extra.join(' · ')})';
  }

  /// Keeps the meaningful parts of a provider's subtitle description (release
  /// group, OCR, forced, region) and drops repeated language names and codes.
  static List<String> _subtitleDescriptors(String raw, String language) {
    final split = raw
        .replaceAll(RegExp(r'[\[\]{}()]'), '|')
        .split(RegExp(r'[|,;]'));
    final out = <String>[];
    final seen = <String>{};
    for (var token in split) {
      token = token.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (token.isEmpty) continue;
      for (final alias in _languageCodes.keys) {
        if (alias.length <= 2) continue;
        token = token.replaceAll(
          RegExp('\\b${RegExp.escape(alias)}\\b', caseSensitive: false),
          ' ',
        );
      }
      token = token
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceAll(RegExp(r'^[-–—:]+|[-–—:]+$'), '')
          .trim();
      if (token.isEmpty) continue;
      final lower = token.toLowerCase();
      if (_genericLabels.contains(lower) || lower == 'language') continue;
      if (RegExp(r'^_?\d+$').hasMatch(lower)) continue;
      if (lower == language || _languageCodes[lower] == language) continue;
      // Short lowercase codes such as the `enm` in "Language (enm)" are
      // metadata, while uppercase tags (FFF, MTBB) and regions are useful.
      if (RegExp(r'^[a-z]{2,3}$').hasMatch(token) &&
          !{'br', 'la', 'us', 'uk', 'cc', 'ocr', 'sdh'}.contains(lower)) {
        continue;
      }
      if (!seen.add(lower)) continue;
      out.add(token);
    }
    return out.take(3).toList();
  }

  static String _subtitleExtension(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) return '';
    final extension = path.substring(dot + 1).toLowerCase();
    return const {'srt', 'ass', 'ssa', 'vtt', 'sup'}.contains(extension)
        ? extension
        : '';
  }

  Future<int?> fetchMalId(int anilistId) async {
    final data = await _getJson('/map/$anilistId');
    final mappings = data['mappings'];
    return _intValue(
      mappings is Map<String, dynamic> ? mappings['malId'] : data['malId'],
    );
  }

  Future<Map<String, SkipInterval>> fetchSkipTimes({
    required int malId,
    required int episode,
  }) async {
    final uri = Uri.parse(
      'https://api.aniskip.com/v2/skip-times/$malId/$episode'
      '?types[]=op&types[]=ed&episodeLength=0',
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != 200) return const {};
      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic> || json['found'] != true) {
        return const {};
      }
      final results = json['results'];
      final out = <String, SkipInterval>{};
      if (results is List<dynamic>) {
        for (final item in results) {
          if (item is! Map<String, dynamic>) continue;
          final type = item['skipType'] as String?;
          final interval = item['interval'];
          if (type == null || interval is! Map<String, dynamic>) continue;
          final start = (interval['startTime'] as num?)?.toDouble();
          final end = (interval['endTime'] as num?)?.toDouble();
          if (start == null || end == null || end <= start) continue;
          out[type] = SkipInterval(
            start: Duration(milliseconds: (start * 1000).round()),
            end: Duration(milliseconds: (end * 1000).round()),
          );
        }
      }
      return out;
    } on Object {
      return const {};
    } finally {
      client.close(force: true);
    }
  }

  /// Liveness check for the settings screen. Any HTTP response from the base
  /// URL means `node server.js` is running, even when the route itself is a
  /// plain 404.
  Future<bool> ping() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(Uri.parse('$_baseUrl/'));
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      await response.drain<void>();
      return true;
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getJson(String path) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(Uri.parse('$_baseUrl$path'));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 100),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StreamingException(
          _errorMessage(response.statusCode, path, body),
        );
      }
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) {
        throw const StreamingException('The streaming API returned no data.');
      }
      return json;
    } on StreamingException {
      rethrow;
    } on SocketException {
      throw StreamingException(
        'Could not reach the streaming API at $_baseUrl.\n'
        'Start it with "node server.js" in the project folder.',
        connection: true,
      );
    } on TimeoutException {
      throw StreamingException(
        'The streaming API at $_baseUrl timed out. '
        'Check that "node server.js" is still running.',
        connection: true,
      );
    } on FormatException {
      throw const StreamingException(
        'The streaming API returned an unexpected response.',
      );
    } on HandshakeException {
      throw StreamingException(
        'Could not open a secure connection to $_baseUrl.',
        connection: true,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Provider routes answer with `{ "error": "..." }`; show that sentence
  /// instead of the whole JSON envelope and stack trace.
  static String _errorMessage(int status, String path, String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map<String, dynamic>) {
        final error = json['error'];
        if (error is String && error.trim().isNotEmpty) {
          return _short(error.trim());
        }
        final message = json['message'];
        if (message is String && message.trim().isNotEmpty) {
          return _short(message.trim());
        }
      }
    } on Object {
      // Not JSON; fall back to the status and the shortened body.
    }
    return 'The streaming API returned HTTP $status for $path. '
        '${_short(body)}';
  }

  static String _short(String value) {
    final text = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    return text.length > 180 ? '${text.substring(0, 180)}…' : text;
  }

  static int? _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}
