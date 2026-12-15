import 'dart:convert';
import 'dart:io';

class SavedProgress {
  const SavedProgress({
    required this.seconds,
    required this.duration,
    required this.savedAt,
  });

  final double seconds;
  final double duration;
  final DateTime savedAt;
}

/// Player preferences and per-episode progress, kept in
/// `%APPDATA%/AnimeDesktop/player.json` next to the app's preferences file.
class PlayerStore {
  static const _fileName = 'player.json';
  static const _providerKey = 'provider';
  static const _audioKey = 'audio';
  static const _volumeKey = 'volume';
  static const _mutedKey = 'muted';
  static const _rateKey = 'rate';
  static const _autoSkipKey = 'auto-skip';
  static const _autoNextKey = 'auto-next';
  static const _subtitlesKey = 'subtitles';
  static const _theatreKey = 'theatre';
  static const _progressKey = 'progress';

  String provider = 'reanime';
  String audio = 'sub';
  double volume = 1;
  bool muted = false;
  double rate = 1;
  bool autoSkip = false;
  bool autoNext = true;
  bool subtitlesOn = true;
  bool theatre = false;

  final Map<String, SavedProgress> _progress = {};

  SavedProgress? progressFor(int mediaId, int episode) =>
      _progress['$mediaId:$episode'];

  void setProgress({
    required int mediaId,
    required int episode,
    required double seconds,
    required double duration,
  }) {
    _progress['$mediaId:$episode'] = SavedProgress(
      seconds: seconds,
      duration: duration,
      savedAt: DateTime.now(),
    );
  }

  Future<void> load() async {
    try {
      final values =
          jsonDecode(await _file().readAsString()) as Map<String, dynamic>;
      provider = values[_providerKey] as String? ?? provider;
      audio = (values[_audioKey] as String?) == 'dub' ? 'dub' : 'sub';
      volume = (values[_volumeKey] as num?)?.toDouble().clamp(0, 1) ?? volume;
      muted = values[_mutedKey] as bool? ?? muted;
      rate = (values[_rateKey] as num?)?.toDouble().clamp(0.5, 2) ?? rate;
      autoSkip = values[_autoSkipKey] as bool? ?? autoSkip;
      autoNext = values[_autoNextKey] as bool? ?? autoNext;
      subtitlesOn = values[_subtitlesKey] as bool? ?? subtitlesOn;
      theatre = values[_theatreKey] as bool? ?? theatre;
      final rawProgress = values[_progressKey];
      if (rawProgress is Map<String, dynamic>) {
        for (final entry in rawProgress.entries) {
          final value = entry.value;
          if (value is! Map<String, dynamic>) continue;
          final seconds = (value['t'] as num?)?.toDouble();
          final duration = (value['d'] as num?)?.toDouble();
          final savedAt = (value['at'] as num?)?.toInt();
          if (seconds == null || duration == null || savedAt == null) continue;
          _progress[entry.key] = SavedProgress(
            seconds: seconds,
            duration: duration,
            savedAt: DateTime.fromMillisecondsSinceEpoch(savedAt),
          );
        }
      }
    } on Object {
      // First run or an unreadable file: defaults are fine.
    }
  }

  Future<void> save() async {
    try {
      final file = _file();
      await file.parent.create(recursive: true);
      final entryKeys = _progress.keys.toList()
        ..sort(
          (a, b) => _progress[b]!.savedAt.compareTo(_progress[a]!.savedAt),
        );
      // Keep the file small: the 300 most recently touched episodes.
      final keep = entryKeys.take(300).toSet();
      await file.writeAsString(
        jsonEncode({
          _providerKey: provider,
          _audioKey: audio,
          _volumeKey: volume,
          _mutedKey: muted,
          _rateKey: rate,
          _autoSkipKey: autoSkip,
          _autoNextKey: autoNext,
          _subtitlesKey: subtitlesOn,
          _theatreKey: theatre,
          _progressKey: {
            for (final key in keep)
              key: {
                't': _progress[key]!.seconds,
                'd': _progress[key]!.duration,
                'at': _progress[key]!.savedAt.millisecondsSinceEpoch,
              },
          },
        }),
      );
    } on Object {
      // Playback must not break because the progress file is unavailable.
    }
  }

  File _file() {
    final root =
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return File(
      '$root${Platform.pathSeparator}AnimeDesktop'
      '${Platform.pathSeparator}$_fileName',
    );
  }
}
