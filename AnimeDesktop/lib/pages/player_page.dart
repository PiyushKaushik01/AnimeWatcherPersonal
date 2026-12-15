import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../services/local_server.dart';
import '../services/player_store.dart';
import '../services/streaming_service.dart';
import '../state/app_preferences.dart';
import '../theme/app_theme.dart';
import '../widgets/app_select.dart';

/// Native Flutter player.
///
/// The stream itself is resolved by the local Anivexa API (`node server.js`)
/// exactly like the browser player: `/episodes`, `/watch` and `/proxy`.
class PlayerPage extends StatefulWidget {
  const PlayerPage({required this.mediaId, this.startEpisode, super.key});

  final String mediaId;
  final int? startEpisode;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final PlayerStore _store = PlayerStore();
  final FocusNode _focus = FocusNode(debugLabel: 'player');
  final ValueNotifier<Duration> _position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _duration = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> _buffered = ValueNotifier(Duration.zero);
  final ValueNotifier<bool> _playing = ValueNotifier(false);
  final ValueNotifier<bool> _buffering = ValueNotifier(false);

  late final Player _player;
  late final VideoController _controller;
  late final StreamingService _api;

  final List<StreamSubscription<Object?>> _subscriptions = [];

  int _mediaId = 0;
  AnimeMedia? _media;
  String? _mediaError;

  String _provider = 'reanime';
  String _audio = 'sub';
  List<StreamEpisode> _episodes = const [];
  int _episode = 1;
  int? _malId;
  List<StreamSource> _sources = const [];
  StreamSource? _source;

  bool _loadingStream = false;
  String? _loadingNote;
  String? _streamError;
  bool _hasPlayback = false;

  /// Playing a stream is automatic until the viewer pauses it themselves.
  bool _autoplayPending = true;

  SkipInterval? _intro;
  SkipInterval? _outro;
  bool _introSkipped = false;
  bool _outroSkipped = false;
  String? _skipKind;

  bool _autoSkip = false;
  bool _autoNext = true;
  double _volume = 1;
  bool _muted = false;
  double _rate = 1;
  bool _subtitlesOn = true;
  List<SubtitleSource> _subtitles = const [];
  int _subtitleIndex = -1;

  bool _drawerOpen = false;
  bool _theatre = false;
  bool _controlsVisible = false;
  bool _cursorOverStage = false;
  bool _cursorOverControls = false;
  Timer? _hideTimer;
  Timer? _toastTimer;
  String? _toast;

  bool _nextVisible = false;
  bool _nextCancelled = false;
  int _nextSeconds = 10;
  Timer? _nextTimer;

  DateTime _lastProgressSave = DateTime.fromMillisecondsSinceEpoch(0);
  int _loadToken = 0;
  bool _disposed = false;

  /// How long the pointer can rest over the video before the controls hide.
  static const _controlsIdle = Duration(seconds: 4);

  int get _nextEpisode {
    final total = math.max(
      _episodes.isEmpty ? 0 : _episodes.last.number,
      _media?.episodes ?? 0,
    );
    return total > _episode ? _episode + 1 : 0;
  }

  @override
  void initState() {
    super.initState();
    _mediaId = int.tryParse(widget.mediaId) ?? 0;
    _episode = widget.startEpisode ?? 1;
    _player = Player();
    _controller = VideoController(_player);
    _api = StreamingService();
    _listen();
    _boot();
  }

  void _listen() {
    _subscriptions.add(
      _player.stream.position.listen((value) {
        if (_disposed) return;
        _position.value = value;
        _maybeSaveProgress(value);
        _checkSkip(value);
        _checkNext(value);
      }),
    );
    _subscriptions.add(
      _player.stream.duration.listen((value) {
        if (_disposed) return;
        _duration.value = value;
        if (value > Duration.zero) _hasPlayback = true;
      }),
    );
    _subscriptions.add(
      _player.stream.buffer.listen((value) {
        if (!_disposed) _buffered.value = value;
      }),
    );
    _subscriptions.add(
      _player.stream.playing.listen((value) {
        if (_disposed) return;
        _playing.value = value;
        _wakeControls();
      }),
    );
    _subscriptions.add(
      _player.stream.buffering.listen((value) {
        if (_disposed) return;
        if (_buffering.value != value) {
          _buffering.value = value;
          if (mounted) setState(() {});
        }
        if (value) _wakeControls();
      }),
    );
    _subscriptions.add(
      _player.stream.completed.listen((value) {
        if (_disposed || !value) return;
        _saveProgress(force: true);
        final next = _nextEpisode;
        if (_autoNext && next > 0 && !_nextCancelled) {
          _playEpisode(next);
        } else {
          _wakeControls();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.error.listen((message) {
        if (_disposed) return;
        if (!_hasPlayback && !_loadingStream) {
          setState(() {
            _streamError =
                'The player could not start this stream. '
                'Try another source or episode.\n\n$message';
          });
        } else {
          _showToast('Playback hiccup — the stream will retry.');
        }
      }),
    );
  }

  Future<void> _boot() async {
    await _store.load();
    if (!mounted) return;
    final prefs = context.read<AppPreferences>();
    // A player can be the first screen after a cold launch; make sure the
    // local API is up before asking it for episodes.
    if (LocalServerManager.isLocalBase(prefs.streamingApiBase)) {
      await LocalServerManager.instance.ensureRunning(
        baseUrl: prefs.streamingApiBase,
        autoStart: prefs.autoStartServer,
        projectDir: prefs.serverProjectDir,
      );
      if (!mounted) return;
    }
    _api.baseUrl = prefs.streamingApiBase;
    // Older builds stored sources that no longer exist; normalise to the
    // current best-first list so playback never starts on a dead source.
    final savedProvider = StreamProviderOption.byId(_store.provider).id;
    _provider = savedProvider;
    if (_store.provider != savedProvider) {
      _store.provider = savedProvider;
      unawaited(_store.save());
    }
    _audio = _store.audio;
    _autoSkip = _store.autoSkip;
    _autoNext = _store.autoNext;
    _rate = _store.rate;
    _volume = _store.volume;
    _muted = _store.muted;
    _subtitlesOn = _store.subtitlesOn;
    _theatre = _store.theatre;
    await _player.setVolume(_muted ? 0 : _volume * 100);
    await _player.setRate(_rate);
    if (!mounted) return;
    // Apply the restored settings (theatre, volume, speed) to the first frame.
    setState(() {});

    if (_mediaId <= 0) {
      setState(() {
        _mediaError = 'No anime was selected.';
        _streamError = 'Open the player from an anime page.';
      });
      return;
    }

    try {
      _media = await aniListService.fetchPlayerMedia(_mediaId);
      _malId = _media?.malId;
    } on AniListException catch (error) {
      _mediaError = error.message;
    } on Object catch (error) {
      _mediaError = '$error';
    }
    if (!mounted) return;
    setState(() {});

    await _loadEpisodeList();
    if (!mounted) return;
    await _playEpisode(_episode);
  }

  Future<void> _loadEpisodeList() async {
    try {
      final catalogue = await _api.fetchEpisodes(
        anilistId: _mediaId,
        provider: _provider,
        audio: _audio,
      );
      _malId = catalogue.malId ?? _malId ?? _media?.malId;
      _episodes = catalogue.episodes.isNotEmpty
          ? catalogue.episodes
          : _fallbackEpisodes();
    } on StreamingException {
      _episodes = _fallbackEpisodes();
    } on Object {
      _episodes = _fallbackEpisodes();
    }
    if (_episodes.isNotEmpty) {
      final total = _episodes.last.number;
      if (_episode > total) _episode = total;
      if (_episode < 1) _episode = 1;
    }
    if (mounted) setState(() {});
  }

  List<StreamEpisode> _fallbackEpisodes() {
    final count = math.max(_media?.episodes ?? 1, _episode);
    return [
      for (var number = 1; number <= count; number++)
        StreamEpisode(number: number, title: 'Episode $number'),
    ];
  }

  Future<void> _playEpisode(
    int episode, {
    bool resume = true,
    bool allowFallback = true,
  }) async {
    if (_disposed || _mediaId <= 0) return;
    _saveProgress(force: true);
    final token = ++_loadToken;
    setState(() {
      _episode = math.max(1, episode);
      _loadingStream = true;
      _loadingNote = null;
      _hasPlayback = false;
      _autoplayPending = true;
      _streamError = null;
      _sources = const [];
      _source = null;
      _subtitles = const [];
      _subtitleIndex = -1;
      _intro = null;
      _outro = null;
      _introSkipped = false;
      _outroSkipped = false;
      _skipKind = null;
      _nextVisible = false;
      _nextCancelled = false;
      _nextTimer?.cancel();
    });
    _duration.value = Duration.zero;
    _position.value = Duration.zero;
    _buffered.value = Duration.zero;
    _wakeControls();

    final initialProvider = _provider;
    final initialAudio = _audio;
    final failures = <String>{};
    WatchResult? result;
    StreamProviderOption? selectedProvider;
    String? selectedAudio;

    // Try the chosen source first, then the other sources. A provider that is
    // rate limited (AniHQ currently returns 429 for its search burst) or does
    // not carry the show should not block an episode another source can play.
    final audioOptions = _audio == 'dub' ? const ['dub', 'sub'] : const ['sub'];
    for (final audio in audioOptions) {
      if (result != null || token != _loadToken) break;
      for (final option in _providerCandidates(allowFallback: allowFallback)) {
        if (token != _loadToken) return;
        final retrying = failures.isNotEmpty;
        setState(() {
          _loadingNote = retrying
              ? '${StreamProviderOption.byId(_provider).label} unavailable — '
                    'trying ${option.label}…'
              : 'Loading from ${option.label}…';
        });
        try {
          final candidate = await _api.fetchWatch(
            anilistId: _mediaId,
            provider: option.id,
            audio: audio,
            episode: _episode,
          );
          if (token != _loadToken) return;
          if (_playable(candidate).isEmpty) {
            failures.add('${option.label}: no playable stream');
            continue;
          }
          result = candidate;
          selectedProvider = option;
          selectedAudio = audio;
          break;
        } on StreamingException catch (error) {
          if (token != _loadToken) return;
          failures.add('${option.label}: ${_shortError(error.message)}');
        } on Object catch (error) {
          if (token != _loadToken) return;
          failures.add('${option.label}: ${_shortError('$error')}');
        }
      }
    }

    if (token != _loadToken) return;
    if (result == null || selectedProvider == null) {
      setState(() {
        _loadingStream = false;
        _loadingNote = null;
        _streamError = _noSourceMessage(failures);
      });
      return;
    }

    final provider = selectedProvider;
    final audio = selectedAudio ?? _audio;
    if (audio != _audio) {
      _audio = audio;
      _store.audio = audio;
      unawaited(_store.save());
    }
    if (provider.id != _provider) {
      _provider = provider.id;
      _store.provider = provider.id;
      unawaited(_store.save());
    }

    final playable = _playable(result);
    final source = playable.firstWhere(
      (item) => item.type == 'hls',
      orElse: () => playable.first,
    );
    setState(() {
      _sources = playable;
      _source = source;
      _subtitles = source.subtitles;
    });

    try {
      await _player.open(
        Media(
          _api.proxyUrl(
            source.url,
            provider: _provider,
            playlistKey: source.playlistKey,
          ),
        ),
        play: true,
      );
    } on Object catch (error) {
      if (token != _loadToken) return;
      setState(() {
        _loadingStream = false;
        _loadingNote = null;
        _streamError = 'Could not open the stream.\n\n$error';
      });
      return;
    }
    if (token != _loadToken) return;

    if (provider.id != initialProvider) {
      unawaited(_loadEpisodeList());
    }
    final notes = <String>[];
    if (provider.id != initialProvider) {
      notes.add(
        '${StreamProviderOption.byId(initialProvider).label} unavailable — '
        'switched to ${provider.label}',
      );
    }
    if (audio != initialAudio) notes.add('Dub unavailable — playing sub');

    final saved = _store.progressFor(_mediaId, _episode);
    final resumed =
        resume &&
        saved != null &&
        saved.seconds > 15 &&
        (saved.duration <= 0 || saved.seconds < saved.duration - 20);
    if (resumed) {
      final position = Duration(milliseconds: (saved.seconds * 1000).round());
      await _player.seek(position);
      notes.add('Resumed at ${_fmt(position)}');
    }
    if (notes.isNotEmpty) _showToast('${notes.join(' · ')}.');

    await _applySubtitleTrack();
    if (token != _loadToken) return;
    // "Watch now" should start the episode immediately; opening a stream does
    // not always begin playback on every mpv backend.
    if (_autoplayPending) {
      try {
        await _player.play();
      } on Object {
        // The stream may still be buffering; the play button remains usable.
      }
    }
    if (token != _loadToken) return;
    setState(() {
      _loadingStream = false;
      _loadingNote = null;
    });
    _focus.requestFocus();
    unawaited(_loadSkipTimes(token));
  }

  List<StreamProviderOption> _providerCandidates({
    required bool allowFallback,
  }) {
    final current = StreamProviderOption.byId(_provider);
    if (!allowFallback) return [current];
    return [
      current,
      ...StreamProviderOption.options.where(
        (option) => option.id != current.id,
      ),
    ];
  }

  static String _shortError(String message) {
    final text = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length > 160 ? '${text.substring(0, 160)}…' : text;
  }

  static String _noSourceMessage(Set<String> failures) {
    if (failures.isEmpty) {
      return 'No playable source was found for this episode.';
    }
    final shown = failures.take(4).join('\n');
    final more = failures.length > 4 ? '\n…' : '';
    return 'No source could play this episode.\n\n$shown$more';
  }

  List<StreamSource> _playable(WatchResult result) =>
      result.sources.where((source) => source.isPlayable).toList();

  Future<void> _loadSkipTimes(int token) async {
    var malId = _malId;
    try {
      malId ??= await _api.fetchMalId(_mediaId);
    } on Object {
      return;
    }
    if (malId == null) return;
    final times = await _api.fetchSkipTimes(malId: malId, episode: _episode);
    if (token != _loadToken || !mounted) return;
    if (times.isEmpty) return;
    setState(() {
      _intro = times['op'];
      _outro = times['ed'];
    });
    _showToast('Skip timestamps loaded.');
  }

  Future<void> _applySubtitleTrack() async {
    if (_subtitles.isEmpty || !_subtitlesOn) {
      _subtitleIndex = -1;
      await _player.setSubtitleTrack(SubtitleTrack.no());
      if (mounted) setState(() {});
      return;
    }
    // Prefer English, then the provider's default track, then the first one.
    var index = _subtitles.indexWhere((track) => track.isEnglish);
    if (index < 0) {
      index = _subtitles.indexWhere((track) => track.isDefault);
    }
    if (index < 0) index = 0;
    _subtitleIndex = index;
    final track = _subtitles[index];
    await _player.setSubtitleTrack(
      SubtitleTrack.uri(
        _api.proxyUrl(track.url, provider: _provider),
        title: track.label,
        language: track.language,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _selectSubtitle(int index) async {
    _subtitleIndex = index;
    _subtitlesOn = index >= 0;
    _store.subtitlesOn = _subtitlesOn;
    unawaited(_store.save());
    if (index < 0 || index >= _subtitles.length) {
      await _player.setSubtitleTrack(SubtitleTrack.no());
    } else {
      final track = _subtitles[index];
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(
          _api.proxyUrl(track.url, provider: _provider),
          title: track.label,
          language: track.language,
        ),
      );
    }
    setState(() {});
  }

  /// Switch between mirrors of the same provider (VOE, etc.) without
  /// re-resolving the whole episode.
  Future<void> _switchSource(StreamSource source) async {
    if (identical(source, _source)) return;
    final position = _player.state.position;
    setState(() {
      _source = source;
      _subtitles = source.subtitles;
      _subtitleIndex = -1;
    });
    try {
      await _player.open(
        Media(
          _api.proxyUrl(
            source.url,
            provider: _provider,
            playlistKey: source.playlistKey,
          ),
        ),
        play: true,
      );
      if (position > const Duration(seconds: 2)) {
        await _player.seek(position);
      }
      await _applySubtitleTrack();
      if (_autoplayPending) {
        try {
          await _player.play();
        } on Object {
          // Mirror switching should not fail because playback is buffering.
        }
      }
      _showToast(
        'Source switched · ${source.server.isEmpty ? 'mirror' : source.server}',
      );
    } on Object {
      _showToast('That mirror did not load.');
    }
  }

  Future<void> _selectProvider(String provider) async {
    if (provider == _provider) return;
    _provider = provider;
    _store.provider = provider;
    unawaited(_store.save());
    setState(() {
      _loadingStream = true;
      _streamError = null;
    });
    await _loadEpisodeList();
    if (!mounted) return;
    // A source chosen by hand should report its own error rather than silently
    // hopping to a different source.
    await _playEpisode(_episode, resume: false, allowFallback: false);
  }

  Future<void> _selectAudio(String audio) async {
    if (audio == _audio) return;
    _audio = audio;
    _store.audio = audio;
    unawaited(_store.save());
    setState(() {
      _loadingStream = true;
      _streamError = null;
    });
    await _loadEpisodeList();
    if (!mounted) return;
    await _playEpisode(_episode, resume: false);
  }

  Future<void> _retry() => _playEpisode(_episode);

  void _togglePlay() {
    if (_player.state.playing) {
      _autoplayPending = false;
      _player.pause();
    } else {
      _player.play();
    }
    _wakeControls();
  }

  void _seekBy(Duration delta) {
    final duration = _player.state.duration;
    var target = _player.state.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) {
      target = duration - const Duration(milliseconds: 250);
    }
    _player.seek(target);
    _wakeControls();
  }

  void _seekTo(Duration target) {
    final duration = _player.state.duration;
    if (duration > Duration.zero && target > duration) target = duration;
    if (target < Duration.zero) target = Duration.zero;
    _player.seek(target);
    _wakeControls();
  }

  void _checkSkip(Duration position) {
    String? kind;
    if (_intro != null &&
        !_introSkipped &&
        position >= _intro!.start - const Duration(seconds: 1) &&
        position < _intro!.end - const Duration(milliseconds: 400)) {
      kind = 'intro';
    } else if (_outro != null &&
        !_outroSkipped &&
        position >= _outro!.start - const Duration(seconds: 1) &&
        position < _outro!.end - const Duration(milliseconds: 400)) {
      kind = 'outro';
    }
    if (kind != _skipKind) {
      setState(() => _skipKind = kind);
    }
    if (kind != null && _autoSkip) _skipTo(kind);
  }

  void _skipTo(String kind) {
    final interval = kind == 'intro' ? _intro : _outro;
    if (interval == null) return;
    _player.seek(interval.end);
    setState(() {
      if (kind == 'intro') {
        _introSkipped = true;
      } else {
        _outroSkipped = true;
      }
      _skipKind = null;
    });
    _showToast(kind == 'intro' ? 'Skipped intro' : 'Skipped ending');
  }

  void _checkNext(Duration position) {
    if (!_autoNext || _nextCancelled) return;
    final duration = _player.state.duration;
    final next = _nextEpisode;
    if (duration <= Duration.zero || next <= 0) return;
    final remaining = duration - position;
    final window =
        remaining <= const Duration(seconds: 20) &&
        remaining > const Duration(milliseconds: 500);
    if (window && !_nextVisible) {
      _startNextPrompt(next);
    } else if (!window && _nextVisible) {
      _nextTimer?.cancel();
      setState(() => _nextVisible = false);
    }
  }

  void _startNextPrompt(int next) {
    setState(() {
      _nextVisible = true;
      _nextSeconds = 10;
    });
    _nextTimer?.cancel();
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_nextSeconds <= 1) {
        timer.cancel();
        setState(() => _nextVisible = false);
        _playEpisode(next);
        return;
      }
      setState(() => _nextSeconds -= 1);
    });
  }

  void _cancelNextPrompt() {
    _nextTimer?.cancel();
    _nextCancelled = true;
    setState(() => _nextVisible = false);
  }

  void _maybeSaveProgress(Duration position) {
    final duration = _duration.value;
    if (duration <= Duration.zero || position <= Duration.zero) return;
    final now = DateTime.now();
    if (now.difference(_lastProgressSave) < const Duration(seconds: 5)) {
      return;
    }
    _lastProgressSave = now;
    _store.setProgress(
      mediaId: _mediaId,
      episode: _episode,
      seconds: position.inMilliseconds / 1000,
      duration: duration.inMilliseconds / 1000,
    );
    unawaited(_store.save());
  }

  void _saveProgress({bool force = false}) {
    final duration = _duration.value;
    final position = _position.value;
    if (duration <= Duration.zero) return;
    if (!force &&
        DateTime.now().difference(_lastProgressSave) <
            const Duration(seconds: 5)) {
      return;
    }
    _lastProgressSave = DateTime.now();
    _store.setProgress(
      mediaId: _mediaId,
      episode: _episode,
      seconds: position.inMilliseconds / 1000,
      duration: duration.inMilliseconds / 1000,
    );
    unawaited(_store.save());
  }

  Future<void> _setVolume(double value) async {
    _volume = value.clamp(0, 1);
    _muted = _volume == 0;
    _store.volume = _volume;
    _store.muted = _muted;
    unawaited(_store.save());
    await _player.setVolume(_muted ? 0 : _volume * 100);
    if (mounted) setState(() {});
  }

  Future<void> _toggleMute() async {
    _muted = !_muted;
    if (!_muted && _volume == 0) _volume = 0.6;
    _store.muted = _muted;
    _store.volume = _volume;
    unawaited(_store.save());
    await _player.setVolume(_muted ? 0 : _volume * 100);
    if (mounted) setState(() {});
  }

  Future<void> _setRate(double rate) async {
    _rate = rate;
    _store.rate = rate;
    unawaited(_store.save());
    await _player.setRate(rate);
    if (mounted) setState(() {});
  }

  /// Shows the bar and restarts the idle countdown. Pointer movement over the
  /// video wakes the controls; after four seconds at rest they hide, unless the
  /// pointer is resting on the bar itself so it can still be clicked.
  void _wakeControls() {
    if (!_cursorOverStage) {
      _setControlsVisible(false);
      return;
    }
    _setControlsVisible(true);
    _hideTimer?.cancel();
    _hideTimer = Timer(_controlsIdle, () {
      if (!mounted) return;
      // Keep the bar while the pointer is on it, so a click never lands on the
      // video because the button disappeared under the cursor.
      if (_cursorOverControls) return;
      _setControlsVisible(false);
    });
  }

  void _onStageHover() {
    _cursorOverStage = true;
    _wakeControls();
  }

  /// The pointer left the video, so the controls leave with it.
  void _onStageExit() {
    _cursorOverStage = false;
    _cursorOverControls = false;
    _hideTimer?.cancel();
    _setControlsVisible(false);
  }

  void _setControlsVisible(bool visible) {
    if (_controlsVisible == visible || !mounted) return;
    setState(() => _controlsVisible = visible);
  }

  void _showToast(String message) {
    if (!mounted) return;
    setState(() => _toast = message);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  Future<void> _screenshot() async {
    try {
      final Uint8List? bytes = await _player.screenshot(
        format: 'image/png',
        includeLibassSubtitles: true,
      );
      if (bytes == null || bytes.isEmpty) {
        _showToast('Nothing to capture yet.');
        return;
      }
      final root =
          Platform.environment['USERPROFILE'] ??
          Platform.environment['APPDATA'] ??
          Directory.current.path;
      final folder = Directory(
        '$root${Platform.pathSeparator}Pictures'
        '${Platform.pathSeparator}Anivexa',
      );
      await folder.create(recursive: true);
      final title = (_media?.title ?? 'Anime')
          .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '')
          .trim()
          .replaceAll(RegExp(r'\s+'), '-');
      final stamp = _fmt(_position.value).replaceAll(':', '-');
      final name =
          '${title.isEmpty ? 'Anime' : title}-E${_episode.toString().padLeft(2, '0')}-$stamp.png';
      final file = File('${folder.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      _showToast('Screenshot saved · $name');
    } on Object {
      _showToast('Screenshot failed for this stream.');
    }
  }

  void _toggleTheatre() {
    setState(() => _theatre = !_theatre);
    _store.theatre = _theatre;
    unawaited(_store.save());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(const Duration(seconds: 5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(const Duration(seconds: -5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL) {
      _seekBy(const Duration(seconds: 30));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      _seekBy(const Duration(seconds: -30));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _setVolume(math.min(1, _volume + 0.05));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _setVolume(math.max(0, _volume - 0.05));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.keyT) {
      _toggleTheatre();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyE) {
      setState(() => _drawerOpen = !_drawerOpen);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN) {
      if (_nextEpisode > 0) _playEpisode(_nextEpisode);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP) {
      if (_episode > 1) _playEpisode(_episode - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyI) {
      if (_skipKind != null) _skipTo(_skipKind!);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      _screenshot();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyC) {
      _selectSubtitle(_subtitleIndex >= 0 ? -1 : 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_drawerOpen) {
        setState(() => _drawerOpen = false);
      } else if (_theatre) {
        _toggleTheatre();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _disposed = true;
    _saveProgress(force: true);
    unawaited(_store.save());
    _hideTimer?.cancel();
    _toastTimer?.cancel();
    _nextTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _focus.dispose();
    _player.dispose();
    _position.dispose();
    _duration.dispose();
    _buffered.dispose();
    _playing.dispose();
    _buffering.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Stack(
        children: [
          Positioned.fill(
            child: _theatre ? _buildTheatre(palette) : _buildPage(palette),
          ),
          if (_drawerOpen) _buildDrawer(palette),
          _buildToast(palette),
        ],
      ),
    );
  }

  Widget _buildPage(AnimePalette palette) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(24, 22, 24, 48),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 2400),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopBar(palette),
            const SizedBox(height: 16),
            _buildStage(palette, theatre: false),
            const SizedBox(height: 24),
            _buildMeta(palette),
          ],
        ),
      ),
    ),
  );

  Widget _buildTheatre(AnimePalette palette) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
    child: Column(
      children: [
        _buildTopBar(palette),
        const SizedBox(height: 12),
        Expanded(child: _buildStage(palette, theatre: true)),
      ],
    ),
  );

  Widget _buildTopBar(AnimePalette palette) {
    final title = _media?.title ?? 'Player';
    final apiOk = _episodes.isNotEmpty || _media != null;
    return Row(
      children: [
        _SoftButton(
          palette: palette,
          icon: Icons.chevron_left_rounded,
          label: 'Back',
          onTap: () {
            _saveProgress(force: true);
            if (_mediaId > 0) {
              context.go('/view/$_mediaId');
            } else {
              context.go('/');
            }
          },
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PLAYER · EPISODE ${_episode.toString().padLeft(2, '0')}',
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.8,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Tooltip(
          message: 'Streaming API · ${_api.baseUrl}',
          child: Container(
            height: 31,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: palette.surface2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: apiOk ? const Color(0xFF6EE7A8) : palette.danger,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  apiOk ? 'API ONLINE' : 'API OFFLINE',
                  style: TextStyle(
                    color: palette.textMuted,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        _SoftButton(
          palette: palette,
          icon: Icons.video_library_outlined,
          label: 'Episodes',
          onTap: () => setState(() => _drawerOpen = true),
        ),
      ],
    );
  }

  Widget _buildStage(AnimePalette palette, {required bool theatre}) {
    final stage = ClipRRect(
      borderRadius: BorderRadius.circular(theatre ? 0 : 14),
      child: ColoredBox(
        color: Colors.black,
        child: MouseRegion(
          onEnter: (_) => _onStageHover(),
          onHover: (_) => _onStageHover(),
          onExit: (_) => _onStageExit(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _focus.requestFocus();
                  _togglePlay();
                },
                child: Video(
                  controller: _controller,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                  pauseUponEnteringBackgroundMode: false,
                  subtitleViewConfiguration: const SubtitleViewConfiguration(
                    padding: EdgeInsets.fromLTRB(24, 0, 24, 112),
                    style: TextStyle(
                      height: 1.36,
                      fontSize: 22,
                      letterSpacing: 0.1,
                      color: Color(0xFFFFFFFF),
                      fontWeight: FontWeight.w600,
                      backgroundColor: Color(0x00000000),
                      shadows: [
                        Shadow(blurRadius: 12, color: Color(0xE6000000)),
                        Shadow(blurRadius: 3, color: Color(0xCC000000)),
                      ],
                    ),
                  ),
                ),
              ),
              if (_loadingStream && !_hasPlayback)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 36,
                        height: 36,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Color(0xFF9CB9FF),
                        ),
                      ),
                      if (_loadingNote != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _loadingNote!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              else if (_buffering.value && _hasPlayback)
                Positioned(
                  top: 16,
                  left: 0,
                  right: 0,
                  child: Center(child: _buildBufferingPill(palette)),
                ),
              if (_streamError != null) _buildErrorOverlay(palette),
              if (!_loadingStream &&
                  _streamError == null &&
                  !_playing.value &&
                  _duration.value > Duration.zero)
                _buildBigPlay(),
              if (_skipKind != null && _streamError == null)
                Positioned(
                  right: 18,
                  bottom: 96,
                  child: _buildSkipButton(palette),
                ),
              if (_nextVisible && _streamError == null)
                Positioned(
                  right: 18,
                  bottom: 96,
                  child: _buildNextCard(palette),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: MouseRegion(
                  onEnter: (_) => _cursorOverControls = true,
                  onExit: (_) => _cursorOverControls = false,
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: _buildControls(palette),
                    ),
                  ),
                ),
              ),
              if (theatre)
                Positioned(
                  left: 12,
                  top: 12,
                  child: _RoundIcon(
                    palette: palette,
                    icon: Icons.close_fullscreen_rounded,
                    tooltip: 'Exit theatre (F)',
                    onTap: _toggleTheatre,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (theatre) return stage;
    // The video fills the page width (bounded by the page's own max width)
    // instead of being capped at a small fixed stage.
    return AspectRatio(aspectRatio: 16 / 9, child: stage);
  }

  Widget _buildBufferingPill(AnimePalette palette) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xC2000000),
      borderRadius: BorderRadius.circular(50),
      border: Border.all(color: const Color(0x24FFFFFF)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Color(0xFF9CB9FF),
          ),
        ),
        const SizedBox(width: 9),
        Text(
          'Buffering…',
          style: TextStyle(
            color: palette.textSecondary,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _buildBigPlay() => Center(
    child: GestureDetector(
      onTap: () {
        _focus.requestFocus();
        _player.play();
      },
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          color: const Color(0xCC101014),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x33FFFFFF)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 30,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: const Icon(
          Icons.play_arrow_rounded,
          size: 40,
          color: Colors.white,
        ),
      ),
    ),
  );

  Widget _buildErrorOverlay(AnimePalette palette) => Container(
    color: const Color(0xF20A0A0C),
    padding: const EdgeInsets.all(24),
    alignment: Alignment.center,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Couldn't play this episode",
            style: TextStyle(
              color: palette.text,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            _streamError ?? '',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 12.5,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              _ProviderPicker(
                palette: palette,
                value: _provider,
                onChanged: _selectProvider,
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/settings'),
                icon: const Icon(Icons.settings_outlined, size: 17),
                label: const Text('API settings'),
              ),
              FilledButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _buildSkipButton(AnimePalette palette) => Material(
    color: const Color(0xD90A0A0D),
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: () => _skipTo(_skipKind ?? 'intro'),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: palette.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.skip_next_rounded, size: 18, color: palette.accent),
            const SizedBox(width: 8),
            Text(
              _skipKind == 'outro' ? 'Skip ending' : 'Skip intro',
              style: TextStyle(
                color: palette.text,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildNextCard(AnimePalette palette) {
    final next = _nextEpisode;
    String? label;
    for (final episode in _episodes) {
      if (episode.number == next) {
        label = episode.title;
        break;
      }
    }
    return Container(
      width: 320,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xE60B0B0E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.borderStrong),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 40,
            offset: Offset(0, 16),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'UP NEXT',
            style: TextStyle(
              color: palette.textMuted,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.8,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            'Episode $next${label == null || label == 'Episode $next' ? '' : ' · $label'}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.text,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 13),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: _nextSeconds / 10,
              minHeight: 3,
              backgroundColor: palette.borderStrong,
              valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
            ),
          ),
          const SizedBox(height: 13),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _cancelNextPrompt,
                style: TextButton.styleFrom(
                  foregroundColor: palette.textSecondary,
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: () {
                  _nextTimer?.cancel();
                  setState(() => _nextVisible = false);
                  _playEpisode(next);
                },
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: Text('Play now · $_nextSeconds'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildControls(AnimePalette palette) {
    final hidden = _streamError != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 34, 16, 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Color(0xF0000000),
            Color(0xB8000000),
            Color(0x40000000),
            Color(0x00000000),
          ],
          stops: [0, 0.45, 0.78, 1],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!hidden)
            AnimatedBuilder(
              animation: Listenable.merge([_position, _duration, _buffered]),
              builder: (context, _) => _SeekBar(
                position: _position.value,
                duration: _duration.value,
                buffered: _buffered.value,
                intro: _intro,
                outro: _outro,
                palette: palette,
                onSeek: _seekTo,
                onScrub: () => _wakeControls(),
              ),
            ),
          Row(
            children: [
              _IconButton(
                palette: palette,
                icon: Icons.skip_previous_rounded,
                tooltip: 'Previous episode (P)',
                onTap: _episode > 1 ? () => _playEpisode(_episode - 1) : null,
              ),
              ValueListenableBuilder<bool>(
                valueListenable: _playing,
                builder: (context, playing, _) => _IconButton(
                  palette: palette,
                  icon: playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  tooltip: 'Play / pause (K)',
                  big: true,
                  onTap: _togglePlay,
                ),
              ),
              _IconButton(
                palette: palette,
                icon: Icons.skip_next_rounded,
                tooltip: 'Next episode (N)',
                onTap: _nextEpisode > 0
                    ? () => _playEpisode(_nextEpisode)
                    : null,
              ),
              _IconButton(
                palette: palette,
                icon: Icons.replay_10_rounded,
                tooltip: 'Back 10s (J)',
                onTap: () => _seekBy(const Duration(seconds: -10)),
              ),
              _IconButton(
                palette: palette,
                icon: Icons.forward_10_rounded,
                tooltip: 'Forward 10s (L)',
                onTap: () => _seekBy(const Duration(seconds: 10)),
              ),
              const SizedBox(width: 6),
              _IconButton(
                palette: palette,
                icon: _muted || _volume == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                tooltip: 'Mute (M)',
                onTap: _toggleMute,
              ),
              SizedBox(
                width: 84,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: palette.accent,
                    inactiveTrackColor: palette.borderStrong,
                    thumbColor: Colors.white,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 10,
                    ),
                  ),
                  child: Slider(
                    value: _muted ? 0 : _volume.clamp(0, 1),
                    onChanged: _setVolume,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              AnimatedBuilder(
                animation: Listenable.merge([_position, _duration]),
                builder: (context, _) => Text(
                  '${_fmt(_position.value)} / ${_fmt(_duration.value)}',
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const Spacer(),
              _speedButton(palette),
              _subtitleButton(palette),
              _IconButton(
                palette: palette,
                icon: Icons.photo_camera_outlined,
                tooltip: 'Screenshot (S)',
                onTap: _screenshot,
              ),
              _IconButton(
                palette: palette,
                icon: Icons.view_sidebar_outlined,
                tooltip: 'Episodes (E)',
                onTap: () => setState(() => _drawerOpen = true),
              ),
              _IconButton(
                palette: palette,
                icon: Icons.crop_16_9_rounded,
                tooltip: 'Theatre (F)',
                onTap: _toggleTheatre,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _subtitleButton(AnimePalette palette) {
    if (_subtitles.isEmpty) {
      return _IconButton(
        palette: palette,
        icon: Icons.closed_caption_off_rounded,
        tooltip: 'No subtitles for this source',
        onTap: () => _showToast('This source has no subtitle track.'),
      );
    }
    return AppSelect<int>(
      value: _subtitleIndex,
      menuWidth: 210,
      tooltip: 'Subtitles (C)',
      items: [
        for (var index = 0; index < _subtitles.length; index++)
          AppSelectItem(value: index, label: _subtitles[index].label),
        const AppSelectItem(value: -1, label: 'Off'),
      ],
      onChanged: _selectSubtitle,
      triggerBuilder: (context, isOpen, toggle) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: toggle,
          child: _ChipButton(
            palette: palette,
            icon: _subtitleIndex >= 0
                ? Icons.closed_caption_rounded
                : Icons.closed_caption_off_rounded,
            active: _subtitleIndex >= 0,
          ),
        ),
      ),
    );
  }

  Widget _speedButton(AnimePalette palette) => AppSelect<double>(
    value: _rate,
    menuWidth: 160,
    items: [
      for (final value in const [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
        AppSelectItem(
          value: value,
          label: value == 1 ? 'Normal' : '${_trimRate(value)}×',
        ),
    ],
    onChanged: _setRate,
    triggerBuilder: (context, isOpen, toggle) => _IconButton(
      palette: palette,
      icon: Icons.speed_rounded,
      tooltip: 'Playback speed',
      onTap: toggle,
      trailing: _rate == 1 ? null : '${_trimRate(_rate)}×',
    ),
  );

  Widget _buildMeta(AnimePalette palette) {
    final media = _media;
    final facts = <String>[
      if (media?.year != null) '${media!.year}',
      if (media?.format.isNotEmpty == true) media!.format,
      if ((media?.episodes ?? 0) > 0) '${media!.episodes} episodes',
      if ((media?.duration ?? 0) > 0) '${media!.duration}m',
      if (media?.status.isNotEmpty == true) media!.status.toLowerCase(),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (media != null && media.coverImage.isNotEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              media.coverImage,
              width: 104,
              height: 156,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 104,
                height: 156,
                color: palette.surface2,
                child: Icon(Icons.movie_outlined, color: palette.textMuted),
              ),
            ),
          )
        else
          Container(
            width: 104,
            height: 156,
            decoration: BoxDecoration(
              color: palette.surface2,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.movie_outlined, color: palette.textMuted),
          ),
        const SizedBox(width: 22),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (media?.nativeTitle.isNotEmpty == true)
                Text(
                  media!.nativeTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.textMuted,
                    fontSize: 10.5,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: 5),
              Text(
                media?.title ??
                    (_mediaError == null ? 'Loading…' : 'Anime #$_mediaId'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 29,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 9),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final fact in facts) ...[
                    Text(
                      fact,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('·', style: TextStyle(color: palette.borderStrong)),
                  ],
                  if ((media?.score ?? 0) > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded, size: 13, color: palette.star),
                        const SizedBox(width: 3),
                        Text(
                          (media!.score! / 10).toStringAsFixed(1),
                          style: TextStyle(
                            color: palette.star,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  Text(
                    'Episode $_episode',
                    style: TextStyle(
                      color: palette.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              if (_mediaError != null) ...[
                const SizedBox(height: 8),
                Text(
                  'AniList metadata unavailable · $_mediaError',
                  style: TextStyle(color: palette.danger, fontSize: 11.5),
                ),
              ],
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _AudioToggle(
                    palette: palette,
                    audio: _audio,
                    onChanged: _selectAudio,
                  ),
                  _ProviderPicker(
                    palette: palette,
                    value: _provider,
                    onChanged: _selectProvider,
                  ),
                  if (_sources.length > 1)
                    _SourcePicker(
                      palette: palette,
                      sources: _sources,
                      value: _source,
                      onChanged: _switchSource,
                    ),
                  _SwitchChip(
                    palette: palette,
                    label: 'Auto-skip intro',
                    value: _autoSkip,
                    onChanged: (value) {
                      setState(() => _autoSkip = value);
                      _store.autoSkip = value;
                      unawaited(_store.save());
                    },
                  ),
                  _SwitchChip(
                    palette: palette,
                    label: 'Auto-next',
                    value: _autoNext,
                    onChanged: (value) {
                      setState(() {
                        _autoNext = value;
                        if (!value) _nextVisible = false;
                      });
                      _store.autoNext = value;
                      unawaited(_store.save());
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDrawer(AnimePalette palette) => Positioned.fill(
    child: Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => setState(() => _drawerOpen = false),
            child: const ColoredBox(color: Color(0x99000000)),
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          width: 356,
          child: Material(
            color: palette.surface1,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 12, 14),
                  child: Row(
                    children: [
                      Text(
                        'Episodes',
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${_episodes.length} episodes',
                        style: TextStyle(
                          color: palette.textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 10),
                      _IconButton(
                        palette: palette,
                        icon: Icons.close_rounded,
                        tooltip: 'Close',
                        onTap: () => setState(() => _drawerOpen = false),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: palette.border),
                Expanded(
                  child: _episodes.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'No episodes found for this source.\n'
                              'Try another source from the bar below the video.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: palette.textMuted,
                                fontSize: 12,
                                height: 1.6,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(8),
                          itemCount: _episodes.length,
                          itemBuilder: (context, index) {
                            final episode = _episodes[index];
                            final active = episode.number == _episode;
                            return Material(
                              color: active
                                  ? palette.accentSoft
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () {
                                  setState(() => _drawerOpen = false);
                                  if (episode.number != _episode) {
                                    _playEpisode(episode.number);
                                  } else {
                                    _togglePlay();
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 32,
                                        child: Text(
                                          '${episode.number}',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: active
                                                ? palette.accent
                                                : palette.textMuted,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          episode.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: active
                                                ? palette.text
                                                : palette.textSecondary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                      if (active)
                                        Text(
                                          'NOW',
                                          style: TextStyle(
                                            color: palette.accent,
                                            fontSize: 8,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 1,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _buildToast(AnimePalette palette) => Positioned(
    left: 0,
    right: 0,
    bottom: 26,
    child: IgnorePointer(
      child: AnimatedOpacity(
        opacity: _toast == null ? 0 : 1,
        duration: const Duration(milliseconds: 200),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 560),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: palette.surface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.borderStrong),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 30,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: Text(
              _toast ?? '',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.text, fontSize: 12, height: 1.4),
            ),
          ),
        ),
      ),
    ),
  );
}

String _fmt(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

String _trimRate(double value) =>
    value == value.roundToDouble() ? '${value.toInt()}' : '$value';

class _SeekBar extends StatefulWidget {
  const _SeekBar({
    required this.position,
    required this.duration,
    required this.buffered,
    required this.palette,
    required this.onSeek,
    required this.onScrub,
    this.intro,
    this.outro,
  });

  final Duration position;
  final Duration duration;
  final Duration buffered;
  final SkipInterval? intro;
  final SkipInterval? outro;
  final AnimePalette palette;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onScrub;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragRatio;
  double? _hoverRatio;
  bool _hovering = false;

  double _ratioFor(Offset local, double width) {
    if (width <= 0) return 0;
    return (local.dx / width).clamp(0.0, 1.0);
  }

  Duration _durationAt(double ratio) =>
      Duration(milliseconds: (widget.duration.inMilliseconds * ratio).round());

  @override
  Widget build(BuildContext context) {
    final duration = widget.duration;
    final ratio = duration > Duration.zero
        ? (widget.position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final shown = _dragRatio ?? ratio;
    final bufferedRatio = duration > Duration.zero
        ? (widget.buffered.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final tooltipRatio = _dragRatio ?? _hoverRatio;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() {
            _hovering = false;
            _hoverRatio = null;
          }),
          onHover: (event) => setState(
            () => _hoverRatio = _ratioFor(event.localPosition, width),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              final target = _durationAt(
                _ratioFor(details.localPosition, width),
              );
              widget.onSeek(target);
              widget.onScrub();
            },
            onHorizontalDragStart: (details) {
              widget.onScrub();
              setState(
                () => _dragRatio = _ratioFor(details.localPosition, width),
              );
            },
            onHorizontalDragUpdate: (details) {
              final next = _ratioFor(details.localPosition, width);
              setState(() => _dragRatio = next);
              widget.onSeek(_durationAt(next));
            },
            onHorizontalDragEnd: (_) {
              setState(() => _dragRatio = null);
              widget.onScrub();
            },
            onHorizontalDragCancel: () => setState(() => _dragRatio = null),
            child: SizedBox(
              height: 22,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _SeekPainter(
                        palette: widget.palette,
                        progress: shown,
                        buffered: bufferedRatio,
                        intro: _span(widget.intro, duration),
                        outro: _span(widget.outro, duration),
                        active: _hovering || _dragRatio != null,
                        thumbRatio: shown,
                      ),
                    ),
                  ),
                  if (tooltipRatio != null)
                    Positioned(
                      left: (tooltipRatio * width).clamp(0.0, width - 44),
                      bottom: 24,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xE6000000),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: widget.palette.border),
                        ),
                        child: Text(
                          _fmt(_durationAt(tooltipRatio)),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  ({double start, double end})? _span(SkipInterval? interval, Duration total) {
    if (interval == null || total <= Duration.zero) return null;
    final start = interval.start.inMilliseconds / total.inMilliseconds;
    final end = interval.end.inMilliseconds / total.inMilliseconds;
    return (start: start.clamp(0.0, 1.0), end: end.clamp(0.0, 1.0));
  }
}

class _SeekPainter extends CustomPainter {
  _SeekPainter({
    required this.palette,
    required this.progress,
    required this.buffered,
    required this.active,
    required this.thumbRatio,
    this.intro,
    this.outro,
  });

  final AnimePalette palette;
  final double progress;
  final double buffered;
  final bool active;
  final double thumbRatio;
  final ({double start, double end})? intro;
  final ({double start, double end})? outro;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final height = active ? 6.0 : 4.0;
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, centerY - height / 2, size.width, height),
      Radius.circular(height),
    );
    canvas.drawRRect(track, Paint()..color = const Color(0x33FFFFFF));

    final bufferWidth = size.width * buffered.clamp(0.0, 1.0);
    if (bufferWidth > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, centerY - height / 2, bufferWidth, height),
          Radius.circular(height),
        ),
        Paint()..color = const Color(0x3DFFFFFF),
      );
    }

    void span(({double start, double end})? range, Color color) {
      if (range == null) return;
      final left = size.width * range.start;
      final right = size.width * range.end;
      if (right <= left) return;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, centerY - height / 2, right - left, height),
          Radius.circular(height),
        ),
        Paint()..color = color,
      );
    }

    span(intro, palette.accent.withValues(alpha: 0.35));
    span(outro, palette.star.withValues(alpha: 0.28));

    final progressWidth = size.width * progress.clamp(0.0, 1.0);
    if (progressWidth > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, centerY - height / 2, progressWidth, height),
          Radius.circular(height),
        ),
        Paint()..color = palette.accent,
      );
    }

    if (active) {
      final x = (size.width * thumbRatio).clamp(0.0, size.width);
      canvas.drawCircle(Offset(x, centerY), 5.5, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_SeekPainter old) =>
      old.progress != progress ||
      old.buffered != buffered ||
      old.active != active ||
      old.thumbRatio != thumbRatio ||
      old.intro != intro ||
      old.outro != outro;
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.big = false,
    this.trailing,
  });

  final AnimePalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool big;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    waitDuration: const Duration(milliseconds: 450),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          width: trailing == null ? (big ? 48 : 40) : null,
          height: big ? 46 : 40,
          padding: trailing == null
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 10),
          decoration: big
              ? BoxDecoration(
                  color: const Color(0x14FFFFFF),
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: big ? 26 : 20,
                color: onTap == null
                    ? palette.textMuted.withValues(alpha: 0.4)
                    : const Color(0xFFECECF2),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 5),
                Text(
                  trailing!,
                  style: TextStyle(
                    color: palette.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.palette,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final AnimePalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: const Color(0xB30A0A0D),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(icon, size: 18, color: palette.text),
        ),
      ),
    ),
  );
}

class _SoftButton extends StatelessWidget {
  const _SoftButton({
    required this.palette,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final AnimePalette palette;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.surface2,
    borderRadius: BorderRadius.circular(9),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 0, 13, 0),
        child: SizedBox(
          height: 36,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: palette.textSecondary),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.palette,
    required this.icon,
    required this.active,
  });

  final AnimePalette palette;
  final IconData icon;
  final bool active;

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    alignment: Alignment.center,
    child: Icon(
      icon,
      size: 19,
      color: active ? palette.accent : const Color(0xFFECECF2),
    ),
  );
}

class _AudioToggle extends StatelessWidget {
  const _AudioToggle({
    required this.palette,
    required this.audio,
    required this.onChanged,
  });

  final AnimePalette palette;
  final String audio;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 38,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final value in const ['sub', 'dub'])
          GestureDetector(
            onTap: () => onChanged(value),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(horizontal: 13),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: audio == value ? palette.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: audio == value
                      ? palette.accent.withValues(alpha: 0.45)
                      : Colors.transparent,
                ),
              ),
              child: Text(
                value.toUpperCase(),
                style: TextStyle(
                  color: audio == value ? palette.accent : palette.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _ProviderPicker extends StatelessWidget {
  const _ProviderPicker({
    required this.palette,
    required this.value,
    required this.onChanged,
  });

  final AnimePalette palette;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 38,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: palette.border),
    ),
    child: AppSelect<String>(
      value: value,
      menuWidth: 170,
      items: [
        for (final option in StreamProviderOption.options)
          AppSelectItem(value: option.id, label: option.label),
      ],
      onChanged: onChanged,
      triggerBuilder: (context, isOpen, toggle) => InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              StreamProviderOption.byId(value).label,
              style: TextStyle(
                color: palette.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 7),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: isOpen ? palette.accent : palette.textMuted,
            ),
          ],
        ),
      ),
    ),
  );
}

class _SourcePicker extends StatelessWidget {
  const _SourcePicker({
    required this.palette,
    required this.sources,
    required this.value,
    required this.onChanged,
  });

  final AnimePalette palette;
  final List<StreamSource> sources;
  final StreamSource? value;
  final ValueChanged<StreamSource> onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = value != null && sources.contains(value)
        ? value
        : (sources.isEmpty ? null : sources.first);
    String labelOf(StreamSource source) =>
        '${source.server.isEmpty ? source.type.toUpperCase() : source.server}'
        '${source.type == 'hls' ? ' · HLS' : ''}';
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.surface2,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.border),
      ),
      child: AppSelect<StreamSource>(
        value: selected,
        menuWidth: 220,
        items: [
          for (final source in sources)
            AppSelectItem(value: source, label: labelOf(source)),
        ],
        onChanged: onChanged,
        triggerBuilder: (context, isOpen, toggle) => InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                selected == null ? 'Source' : labelOf(selected),
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 7),
              Icon(
                Icons.swap_horiz_rounded,
                size: 16,
                color: isOpen ? palette.accent : palette.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchChip extends StatelessWidget {
  const _SwitchChip({
    required this.palette,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final AnimePalette palette;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 38,
    padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
    decoration: BoxDecoration(
      color: palette.surface2,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: palette.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: palette.textSecondary,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        Transform.scale(
          scale: 0.72,
          child: Switch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: palette.accentStrong,
            activeThumbColor: Colors.white,
          ),
        ),
      ],
    ),
  );
}
