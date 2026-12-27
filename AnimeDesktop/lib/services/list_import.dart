import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import '../models/anime_media.dart';
import 'anilist_service.dart';

class ImportRow {
  ImportRow({
    this.anilistId,
    this.malId,
    required this.title,
    this.status = 'CURRENT',
    this.progress = 0,
    this.score,
  });

  final int? anilistId;
  final int? malId;
  final String title;
  final String status;
  final int progress;
  final double? score;
}

class ImportSummary {
  const ImportSummary({
    required this.entries,
    required this.sourceName,
    required this.parsed,
    required this.unresolved,
  });

  final List<AnimeMedia> entries;
  final String sourceName;
  final int parsed;
  final int unresolved;

  bool get isEmpty => entries.isEmpty;
}

/// Reads MyAnimeList XML, AniList CSV and AnimeWatcher CSV/XML/JSON exports.
/// XML and CSV rows are resolved against AniList so imported entries get real
/// artwork and ids; AnimeWatcher JSON exports already hold complete entries.
class ListImportService {
  const ListImportService();

  Future<ImportSummary> importFile(
    String path, {
    void Function(String status)? onProgress,
  }) async {
    final file = File(path);
    final text = await file.readAsString();
    final name = file.uri.pathSegments.isEmpty
        ? path
        : file.uri.pathSegments.last;
    final trimmed = text.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final entries = _parseJson(trimmed);
      if (entries != null) {
        return ImportSummary(
          entries: entries,
          sourceName: name,
          parsed: entries.length,
          unresolved: 0,
        );
      }
    }
    final looksXml = trimmed.startsWith('<');
    final rows = looksXml ? _parseMalXml(text) : _parseCsv(text);
    onProgress?.call('Matching ${rows.length} entries with AniList…');
    return _resolve(rows, name, onProgress);
  }

  /// AnimeWatcher JSON exports already contain full entries, so they restore
  /// offline without matching anything through AniList.
  List<AnimeMedia>? _parseJson(String text) {
    try {
      final decoded = jsonDecode(text);
      final raw = decoded is List
          ? decoded
          : decoded is Map<String, dynamic> && decoded['entries'] is List
          ? decoded['entries'] as List
          : null;
      if (raw == null) return null;
      final entries = <AnimeMedia>[];
      for (final item in raw) {
        if (item is! Map<String, dynamic>) continue;
        if (item['title'] is Map || item['mediaListEntry'] is Map) {
          final media = AnimeMedia.fromJson(item);
          if (media.id > 0) entries.add(media);
        }
      }
      return entries;
    } on Object {
      return null;
    }
  }

  List<ImportRow> _parseMalXml(String text) {
    final document = XmlDocument.parse(text);
    final rows = <ImportRow>[];
    for (final node in document.findAllElements('anime')) {
      String child(String tag) => node.getElement(tag)?.innerText.trim() ?? '';
      final rawMalId = int.tryParse(child('series_animedb_id'));
      final malId = rawMalId != null && rawMalId > 0 ? rawMalId : null;
      final title = child('series_title');
      if (title.isEmpty && malId == null) continue;
      var status = _mapStatus(child('my_status'));
      if (child('my_rewatching') == '1') status = 'REPEATING';
      rows.add(
        ImportRow(
          malId: malId,
          title: title,
          status: status,
          progress: int.tryParse(child('my_watched_episodes')) ?? 0,
          score: double.tryParse(child('my_score')),
        ),
      );
    }
    return rows;
  }

  List<ImportRow> _parseCsv(String text) {
    final lines = const LineSplitter().convert(text);
    if (lines.isEmpty) return const [];
    final header = _splitCsvLine(lines.first);
    final index = <String, int>{};
    for (var i = 0; i < header.length; i++) {
      index[_normalise(header[i])] = i;
    }
    if (index.isEmpty) return const [];
    final rows = <ImportRow>[];
    for (var line = 1; line < lines.length; line++) {
      if (lines[line].trim().isEmpty) continue;
      final cells = _splitCsvLine(lines[line]);
      String cell(List<String> keys) {
        for (final key in keys) {
          final at = index[key];
          if (at != null && at < cells.length) return cells[at].trim();
        }
        return '';
      }

      final rawId = cell(const ['id', 'mediaid', 'anilistid']);
      final rawMal = cell(const ['malid', 'seriesanimedbid']);
      final title = cell(const ['title', 'series_title', 'name']);
      final id = int.tryParse(rawId);
      final malId = int.tryParse(rawMal);
      if (title.isEmpty && id == null && malId == null) continue;
      rows.add(
        ImportRow(
          anilistId: rawId.isNotEmpty ? id : null,
          malId: rawMal.isNotEmpty ? malId : null,
          title: title,
          status: _mapStatus(cell(const ['status', 'mystatus'])),
          progress:
              int.tryParse(
                cell(const [
                  'progress',
                  'episodeswatched',
                  'mywatchedepisodes',
                ]),
              ) ??
              0,
          score: double.tryParse(cell(const ['score', 'myscore'])),
        ),
      );
    }
    return rows;
  }

  /// AniList CSV exports are not consistent about `id`: some builds write the
  /// media id, others the list-entry id. Rows that carry a title are therefore
  /// confirmed through AniList before they are used.
  Future<ImportSummary> _resolve(
    List<ImportRow> rows,
    String sourceName,
    void Function(String status)? onProgress,
  ) async {
    if (rows.isEmpty) {
      return ImportSummary(
        entries: const [],
        sourceName: sourceName,
        parsed: 0,
        unresolved: 0,
      );
    }
    final malIds = <int>{
      for (final row in rows)
        if (row.malId != null) row.malId!,
    };
    final anilistIds = <int>{
      for (final row in rows)
        if (row.malId == null && row.anilistId != null) row.anilistId!,
    };
    final byMal = <int, AnimeMedia>{};
    if (malIds.isNotEmpty) {
      try {
        for (final media in await aniListService.fetchByMalIds(
          malIds.toList(),
        )) {
          if (media.malId != null) byMal[media.malId!] = media;
        }
      } on Object {
        // A failed batch only costs artwork quality, not the import itself.
      }
    }
    final byId = <int, AnimeMedia>{};
    if (anilistIds.isNotEmpty) {
      try {
        for (final media in await aniListService.fetchByIds(
          anilistIds.toList(),
        )) {
          byId[media.id] = media;
        }
      } on Object {
        // Fall back to title search below.
      }
    }
    final entries = <AnimeMedia>[];
    var unresolved = 0;
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      if (index % 5 == 0) {
        onProgress?.call('Matching titles · ${index + 1} of ${rows.length}');
      }
      AnimeMedia? media = row.malId == null ? null : byMal[row.malId];
      media ??= row.anilistId == null ? null : byId[row.anilistId];
      if (media == null && row.title.isNotEmpty) {
        try {
          final found = await aniListService.searchFirst(row.title);
          if (found != null) media = found;
        } on Object {
          media = null;
        }
      }
      if (media == null) {
        unresolved++;
        continue;
      }
      entries.add(_applyRow(media, row));
    }
    return ImportSummary(
      entries: entries,
      sourceName: sourceName,
      parsed: rows.length,
      unresolved: unresolved,
    );
  }

  AnimeMedia _applyRow(AnimeMedia media, ImportRow row) => media.copyWith(
    listStatus: row.status,
    listProgress: row.progress,
    listScore: row.score,
    listUpdatedAt: DateTime.now(),
  );

  static String _mapStatus(String raw) {
    final value = raw.trim().toLowerCase();
    if (value.isEmpty) return 'PLANNING';
    if (value == '1' || value.contains('watching') || value == 'current') {
      return 'CURRENT';
    }
    if (value == '2' || value.contains('complet') || value == 'completed') {
      return 'COMPLETED';
    }
    if (value == '3' || value.contains('hold') || value.contains('pause')) {
      return 'PAUSED';
    }
    if (value == '4' || value.contains('drop')) return 'DROPPED';
    if (value == '6' || value.contains('plan')) return 'PLANNING';
    if (value.contains('repeat') || value.contains('rewatch')) {
      return 'REPEATING';
    }
    return 'CURRENT';
  }

  static String _normalise(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static List<String> _splitCsvLine(String line) {
    final cells = <String>[];
    final buffer = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < line.length && line[i + 1] == '"') {
            buffer.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          buffer.write(char);
        }
      } else if (char == '"') {
        quoted = true;
      } else if (char == ',') {
        cells.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    cells.add(buffer.toString());
    return cells;
  }
}

const listImportService = ListImportService();
