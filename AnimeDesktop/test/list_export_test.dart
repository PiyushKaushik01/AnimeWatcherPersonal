import 'dart:convert';
import 'dart:io';

import 'package:anime_desktop/models/anime_media.dart';
import 'package:anime_desktop/services/list_export.dart';
import 'package:anime_desktop/services/list_import.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeMedia _entry({
  required int id,
  int? malId,
  required String title,
  required String status,
  required int progress,
  double? score,
}) => AnimeMedia(
  id: id,
  malId: malId,
  title: title,
  nativeTitle: '日本語',
  romajiTitle: 'Romaji $id',
  coverImage: 'https://img.example/$id.jpg',
  bannerImage: '',
  description: 'Description $id',
  format: 'TV',
  status: 'FINISHED',
  score: 80,
  episodes: 24,
  season: 'FALL',
  year: 2020,
  genres: const ['Action'],
  coverColor: '#123456',
  listStatus: status,
  listProgress: progress,
  listScore: score,
  listUpdatedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
);

void main() {
  final entries = [
    _entry(
      id: 101,
      malId: 202,
      title: 'First Show',
      status: 'CURRENT',
      progress: 5,
      score: 8.5,
    ),
    _entry(
      id: 102,
      title: 'Second, "Quoted" Show',
      status: 'REPEATING',
      progress: 2,
    ),
  ];

  test('JSON export keeps full entries and imports offline', () async {
    final encoded = listExportService.encode(entries, ListExportFormat.json);
    final decoded = jsonDecode(encoded) as Map<String, dynamic>;
    expect(decoded['format'], 'anime-list');
    expect((decoded['entries'] as List).length, 2);

    final dir = await Directory.systemTemp.createTemp('anime-export-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}list.json');
    await file.writeAsString(encoded);

    final summary = await listImportService.importFile(file.path);
    expect(summary.parsed, 2);
    expect(summary.unresolved, 0);
    expect(summary.entries.length, 2);
    final first = summary.entries.first;
    expect(first.id, 101);
    expect(first.malId, 202);
    expect(first.title, 'First Show');
    expect(first.listStatus, 'CURRENT');
    expect(first.listProgress, 5);
    expect(first.listScore, 8.5);
    expect(summary.entries.last.listStatus, 'REPEATING');
    expect(summary.entries.last.listProgress, 2);
  });

  test('CSV export has importable columns and quoted titles', () {
    final csv = listExportService.encode(entries, ListExportFormat.csv);
    final lines = const LineSplitter().convert(csv);
    expect(
      lines.first,
      'id,malId,title,status,progress,score,episodes,format,year,updatedAt',
    );
    expect(lines[1], startsWith('101,202,First Show,CURRENT,5,8.5,24,TV,2020,'));
    expect(lines[2], contains('"Second, ""Quoted"" Show"'));
    expect(lines[2], contains(',REPEATING,2,'));
  });

  test('XML export is MAL-compatible and marks rewatches', () {
    final xml = listExportService.encode(entries, ListExportFormat.xml);
    expect(xml, contains('<myanimelist>'));
    expect(xml, contains('<series_animedb_id>202</series_animedb_id>'));
    expect(xml, contains('<series_animedb_id>0</series_animedb_id>'));
    expect(xml, contains('<my_status>1</my_status>'));
    expect(xml, contains('<my_rewatching>1</my_rewatching>'));
    expect(xml, contains('<my_watched_episodes>5</my_watched_episodes>'));
    expect(xml, contains('<my_score>8.5</my_score>'));
  });
}
