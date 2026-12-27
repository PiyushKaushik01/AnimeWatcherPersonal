import 'dart:convert';

import 'package:xml/xml.dart';

import '../models/anime_media.dart';

enum ListExportFormat { json, csv, xml }

extension ListExportFormatDetails on ListExportFormat {
  String get label => switch (this) {
    ListExportFormat.json => 'JSON',
    ListExportFormat.csv => 'CSV',
    ListExportFormat.xml => 'XML',
  };

  String get extension => switch (this) {
    ListExportFormat.json => 'json',
    ListExportFormat.csv => 'csv',
    ListExportFormat.xml => 'xml',
  };

  String get mimeType => switch (this) {
    ListExportFormat.json => 'application/json',
    ListExportFormat.csv => 'text/csv',
    ListExportFormat.xml => 'application/xml',
  };

  String get description => switch (this) {
    ListExportFormat.json =>
      'Complete backup. Keeps every field and imports without a connection.',
    ListExportFormat.csv =>
      'Spreadsheet-friendly list with titles, status and progress.',
    ListExportFormat.xml =>
      'MAL-compatible XML for backups and other trackers.',
  };
}

/// Writes the local anime list as JSON, CSV (AniList-compatible) or MAL XML.
class ListExportService {
  const ListExportService();

  String encode(List<AnimeMedia> entries, ListExportFormat format) =>
      switch (format) {
        ListExportFormat.json => _encodeJson(entries),
        ListExportFormat.csv => _encodeCsv(entries),
        ListExportFormat.xml => _encodeXml(entries),
      };

  String _encodeJson(List<AnimeMedia> entries) {
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'AnimeWatcher',
      'format': 'anime-list',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'entries': entries.map((entry) => entry.toJson()).toList(),
    });
  }

  String _encodeCsv(List<AnimeMedia> entries) {
    final buffer = StringBuffer()
      ..writeln(
        'id,malId,title,status,progress,score,episodes,format,year,updatedAt',
      );
    for (final entry in entries) {
      final cells = [
        '${entry.id}',
        entry.malId?.toString() ?? '',
        entry.title,
        entry.listStatus ?? '',
        '${entry.listProgress ?? 0}',
        _scoreText(entry.listScore),
        entry.episodes?.toString() ?? '',
        entry.format,
        entry.year?.toString() ?? '',
        entry.listUpdatedAt?.toIso8601String() ?? '',
      ];
      buffer.writeln(cells.map(_csvCell).join(','));
    }
    return buffer.toString();
  }

  String _encodeXml(List<AnimeMedia> entries) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element(
      'myanimelist',
      nest: () {
        builder.element(
          'myinfo',
          nest: () {
            builder.element('user_id', nest: 0);
            builder.element('user_name', nest: 'local');
            builder.element('user_export_type', nest: 1);
          },
        );
        for (final entry in entries) {
          final repeating = entry.listStatus == 'REPEATING';
          final updated = entry.listUpdatedAt;
          builder.element(
            'anime',
            nest: () {
              builder.element(
                'series_animedb_id',
                nest: entry.malId ?? 0,
              );
              builder.element('series_title', nest: entry.title);
              builder.element('series_type', nest: entry.format);
              builder.element('series_episodes', nest: entry.episodes ?? 0);
              builder.element(
                'my_watched_episodes',
                nest: entry.listProgress ?? 0,
              );
              builder.element('my_start_date', nest: '0000-00-00');
              builder.element('my_finish_date', nest: '0000-00-00');
              builder.element('my_score', nest: _scoreText(entry.listScore));
              builder.element('my_status', nest: _malStatus(entry.listStatus));
              builder.element('my_rewatching', nest: repeating ? 1 : 0);
              builder.element('my_rewatching_ep', nest: 0);
              builder.element(
                'my_last_updated',
                nest: updated == null
                    ? 0
                    : updated.millisecondsSinceEpoch ~/ 1000,
              );
              builder.element('my_tags', nest: '');
            },
          );
        }
      },
    );
    return builder.buildDocument().toXmlString(pretty: true);
  }

  static int _malStatus(String? status) => switch (status) {
    'CURRENT' || 'REPEATING' => 1,
    'COMPLETED' => 2,
    'PAUSED' => 3,
    'DROPPED' => 4,
    'PLANNING' => 6,
    _ => 6,
  };

  static String _scoreText(double? score) {
    if (score == null) return '';
    if (score == score.roundToDouble()) return score.toInt().toString();
    return score.toString();
  }

  static String _csvCell(String value) {
    if (!value.contains(RegExp(r'[",\r\n]'))) return value;
    return '"${value.replaceAll('"', '""')}"';
  }
}

const listExportService = ListExportService();
