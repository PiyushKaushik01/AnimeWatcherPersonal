import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../mobile/mobile_ui.dart';
import '../mobile/widgets/mobile_sheet.dart';
import '../models/anime_media.dart';
import '../services/anilist_service.dart';
import '../services/local_server.dart';
import '../services/player_store.dart';
import '../services/streaming_service.dart';
import '../services/watch_party_service.dart';
import '../services/window_fullscreen.dart';
import '../state/app_preferences.dart';
import '../state/fullscreen_state.dart';
import '../theme/app_theme.dart';
import '../widgets/app_select.dart';
import '../widgets/party_chat_panel.dart';
import '../widgets/party_ui.dart';

/// Native Flutter player.
///
/// The stream itself is resolved by the local Anivexa API (`node server.js`)
/// exactly like the browser player: `/episodes`, `/watch` and `/proxy`.
class PlayerPage extends StatefulWidget {
  const PlayerPage({
    required this.mediaId,
    this.startEpisode,
    this.partyCode,
    this.partyRoom,
    this.partyReactions,
    this.partyOverlay,
    this.onHostControls,
    this.onStartStream,
    super.key,
  });

  final String mediaId;
  final int? startEpisode;

  /// When set, playback is shared with this watch party room: the host drives
  /// play/pause/seek/episode and everyone else follows.
  final String? partyCode;

  /// Room info in watch party layout. The room reuses this player's stage,
  /// controls, top bar and anime details, with chat beside it and reactions
  /// integrated into the details block.
  final PartyRoom? partyRoom;

  /// Reaction bar shown inside the anime details block in place of the
  /// regular player's details (watch party only).
  final Widget? partyReactions;

  /// Pointer-ignoring layer over the video (floating emoji reactions).
  final Widget? partyOverlay;

  /// Mobile watch party host entry shown in the room header. Desktop keeps
  /// the floating host controls next to the player.
  final VoidCallback? onHostControls;

  /// Mobile watch party host shortcut shown on the pre-show stage: starts the
  /// shared stream directly without opening the host controls sheet.
  final VoidCallback? onStartStream;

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
  Map<int, EpisodePreview> _episodePreviews = const {};
  bool _episodePreviewsRequested = false;
  bool _mobileEpisodesCollapsed = false;
  int _episode = 1;
  int _mobileEpisodeGroupStart = 1;
  final ScrollController _mobileEpisodeScroll = ScrollController();
  final Map<int, GlobalKey> _mobileGroupKeys = {};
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
  bool _fullscreen = false;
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
  bool _storeLoaded = false;

  Timer? _partyTimer;
  DateTime _lastPartySeek = DateTime.fromMillisecondsSinceEpoch(0);
  bool _partyEnded = false;
  bool _leavingParty = false;

  Timer? _seekTimer;
  DateTime _lastSeekFlush = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? _pendingSeekTarget;

  Timer? _volumeTimer;
  double? _pendingVolume;

  /// Mobile presentation (real Android or the debug Windows preview).
  final bool _mobile = MobileUi.enabled;

  // Touch stage gestures: brightness dim, live seek preview and HUD feedback.
  double _brightness = 1;
  double _dragStartY = 0;
  double _dragStartVolume = 0;
  double _dragStartBrightness = 1;
  bool _dragVerticalIsVolume = false;
  Duration? _seekPreviewTarget;
  Offset _doubleTapPosition = Offset.zero;
  String? _hudKind;
  String _hudText = '';
  double _hudValue = 0;
  Timer? _hudTimer;

  bool get _inParty => (widget.partyCode ?? '').isNotEmpty;

  /// The watch party room layout reuses this player's stage, controls, top bar
  /// and anime details, with reactions folded into the details block.
  bool get _partyLayout => _inParty && widget.partyRoom != null;

  /// True until the host starts the shared stream. The pre-show keeps the
  /// live room's page, chat and details around a soft waiting stage.
  bool get _partyWaiting =>
      widget.partyRoom != null && !widget.partyRoom!.hasStarted;

  /// Everyone but the host watches a shared stream: no local controls.
  bool get _partyGuest =>
      _inParty && watchPartyService.joined && !watchPartyService.isHost;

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
    _mobileEpisodeGroupStart = _episodeGroupStartFor(_episode);
    _player = Player();
    _controller = VideoController(_player);
    _api = StreamingService();
    _listen();
    if (_inParty) {
      watchPartyService.addListener(_onPartyChanged);
      _partyTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _partyTick(),
      );
    }
    if (_partyWaiting) {
      unawaited(_bootWaiting());
    } else {
      _boot();
    }
  }

  @override
  void didUpdateWidget(covariant PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasWaiting =
        oldWidget.partyRoom != null && !oldWidget.partyRoom!.hasStarted;
    final waiting = _partyWaiting;
    if (waiting) {
      final nextEpisode = widget.partyRoom?.episode ?? widget.startEpisode;
      if (nextEpisode != null && nextEpisode != _episode) {
        _episode = nextEpisode;
      }
    }
    if (wasWaiting && !waiting && !_disposed) {
      if (widget.partyRoom != null) _episode = widget.partyRoom!.episode;
      _boot();
    }
  }

  /// The pre-show only needs the anime's public details. Playback, episode
  /// lists and the local streaming API wait until the host goes live.
  Future<void> _bootWaiting() async {
    if (_mediaId <= 0) return;
    _ensureEpisodePreviews();
    try {
      final media = await aniListService.fetchPlayerMedia(_mediaId);
      if (!mounted) return;
      setState(() {
        _media = media;
        _malId = media.malId;
        _mediaError = null;
      });
    } on AniListException catch (error) {
      if (!mounted) return;
      setState(() => _mediaError = error.message);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _mediaError = '$error');
    }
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
    _storeLoaded = true;
    final prefs = context.read<AppPreferences>();
    // A player can be the first screen after a cold launch; make sure the
    // local API is up before asking it for episodes. Android has no Node
    // runtime, so it only ever talks to the configured API URL.
    if (!MobileUi.isAndroid &&
        LocalServerManager.isLocalBase(prefs.streamingApiBase)) {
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
    _theatre = _mobile ? false : _store.theatre;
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
      _ensureEpisodePreviews();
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

  void _ensureEpisodePreviews() {
    if (_episodePreviewsRequested || _mediaId <= 0) return;
    _episodePreviewsRequested = true;
    unawaited(_loadEpisodePreviews());
  }

  Future<void> _loadEpisodePreviews() async {
    try {
      final previews = await aniListService.fetchEpisodePreviews(_mediaId);
      if (!mounted) return;
      setState(() => _episodePreviews = previews);
    } on Object {
      // AniList may not provide streaming episode metadata for every title.
      _episodePreviewsRequested = false;
    }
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
    if (mounted) {
      setState(() {});
      _syncMobileEpisodeGroup();
    }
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
    final targetEpisode = math.max(1, episode);
    final groupChanged =
        _mobile &&
        !_episodeGroupContains(_mobileEpisodeGroupStart, targetEpisode);
    setState(() {
      _episode = targetEpisode;
      if (groupChanged) {
        _mobileEpisodeGroupStart = _episodeGroupStartFor(targetEpisode);
      }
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
    if (_mobile) {
      _revealPlayingEpisode();
      if (groupChanged) _ensureActiveGroupChipVisible();
    }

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
        !_partyGuest &&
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
    if (_inParty && token == _loadToken) {
      if (watchPartyService.isHost) {
        _pushPartyState();
      } else {
        // A guest joins the room where it already is instead of starting at
        // the beginning of the episode.
        final info = watchPartyService.info;
        if (info != null && info.episode == _episode) {
          final target = info.positionAt(DateTime.now());
          if (target > const Duration(seconds: 1)) {
            await _player.seek(target);
          }
          if (!info.playing) await _player.pause();
        }
      }
    }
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

  /// The party service pushed new shared state (or the host closed the room).
  void _onPartyChanged() {
    if (!mounted || !_inParty) return;
    if (watchPartyService.ended &&
        watchPartyService.endedRoom == (widget.partyCode ?? '').toLowerCase() &&
        !_partyEnded) {
      setState(() => _partyEnded = true);
      _showToast('The host ended the party.');
      return;
    }
    if (mounted) setState(() {});
  }

  /// One second of party sync.
  ///
  /// The host republishes where playback is; a guest lines the local player up
  /// with the room's state, changing episode before correcting drift.
  void _partyTick() {
    if (_disposed || !mounted || _partyEnded) return;
    final party = watchPartyService;
    if (!party.joined) return;
    final info = party.info;
    if (info == null) return;

    if (party.isHost) {
      if (!info.hasStarted) return;
      if (info.episode != _episode) {
        unawaited(_playEpisode(info.episode, resume: false));
        return;
      }
      if (_loadingStream || _streamError != null) return;
      unawaited(
        party.reportState(
          position: _position.value,
          playing: _playing.value,
          episode: _episode,
        ),
      );
      return;
    }

    if (!info.hasStarted) return;
    if (_loadingStream || _streamError != null) return;
    if (info.episode != _episode) {
      unawaited(_playEpisode(info.episode, resume: false));
      return;
    }
    // Nothing is open yet (first boot or a stream change mid-load).
    if (!_hasPlayback) return;

    final now = DateTime.now();
    final target = info.positionAt(now);
    final drift = (target - _position.value).abs();
    final canSeek =
        now.difference(_lastPartySeek) > const Duration(milliseconds: 900);
    if (info.playing) {
      if (!_playing.value) unawaited(_player.play());
      if (drift > const Duration(milliseconds: 1500) && canSeek) {
        _lastPartySeek = now;
        unawaited(_player.seek(target));
      }
    } else {
      if (_playing.value) unawaited(_player.pause());
      if (drift > const Duration(milliseconds: 1200) && canSeek) {
        _lastPartySeek = now;
        unawaited(_player.seek(target));
      }
    }
  }

  /// The host's own play/pause/seek pushes the room state straight away.
  void _pushPartyState({
    Duration? position,
    bool? playing,
    bool immediate = true,
  }) {
    if (!_inParty || !watchPartyService.isHost) return;
    final info = watchPartyService.info;
    if (info == null || !info.hasStarted) return;
    unawaited(
      watchPartyService.reportState(
        position: position ?? _player.state.position,
        playing: playing ?? _player.state.playing,
        episode: _episode,
        immediate: immediate,
      ),
    );
  }

  void _leaveParty() {
    _leavingParty = true;
    if (mounted) context.go('/party');
  }

  void _togglePlay() {
    if (_partyGuest) {
      _showToast('The host controls playback.');
      _wakeControls();
      return;
    }
    final next = !_player.state.playing;
    if (next) {
      _player.play();
    } else {
      _autoplayPending = false;
      _player.pause();
    }
    _wakeControls();
    _pushPartyState(playing: next);
  }

  void _seekBy(Duration delta, {bool immediatePartyPush = true}) {
    if (_partyGuest) {
      _showToast('The host controls playback.');
      _wakeControls();
      return;
    }
    final duration = _player.state.duration;
    // Accumulate on the last requested target so fast key repeats don't stack
    // stale player positions, and commit at most every ~70 ms for a smooth
    // scrub instead of one queued backend seek per event.
    var target = (_pendingSeekTarget ?? _player.state.position) + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) {
      target = duration - const Duration(milliseconds: 250);
    }
    _pendingSeekTarget = target;
    _wakeControls();
    _pushPartyState(position: target, immediate: immediatePartyPush);

    final since = DateTime.now().difference(_lastSeekFlush);
    const interval = Duration(milliseconds: 70);
    if (since >= interval) {
      _seekTimer?.cancel();
      _seekTimer = null;
      _flushSeek();
    } else if (_seekTimer == null || !_seekTimer!.isActive) {
      _seekTimer = Timer(interval - since, () {
        _seekTimer = null;
        _flushSeek();
      });
    }
  }

  void _flushSeek() {
    final target = _pendingSeekTarget;
    if (target == null || _disposed) return;
    _pendingSeekTarget = null;
    _lastSeekFlush = DateTime.now();
    unawaited(_player.seek(target));
  }

  void _seekTo(Duration target) {
    if (_partyGuest) return;
    _seekTimer?.cancel();
    _seekTimer = null;
    _pendingSeekTarget = null;
    final duration = _player.state.duration;
    if (duration > Duration.zero && target > duration) target = duration;
    if (target < Duration.zero) target = Duration.zero;
    unawaited(_player.seek(target));
    _wakeControls();
    // Scrubbing fires continuously, so let the service's own rate limit
    // decide when the room hears about it.
    _pushPartyState(position: target, immediate: false);
  }

  void _checkSkip(Duration position) {
    if (_partyGuest) return;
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
    if (_partyGuest) {
      _showToast('The host controls playback.');
      return;
    }
    final interval = kind == 'intro' ? _intro : _outro;
    if (interval == null) return;
    _player.seek(interval.end);
    _pushPartyState();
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
    if (_partyGuest) return;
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
    _pendingVolume = null;
    _volumeTimer?.cancel();
    _volumeTimer = null;
    _volume = value.clamp(0, 1);
    _muted = _volume == 0;
    _store.volume = _volume;
    _store.muted = _muted;
    unawaited(_store.save());
    await _player.setVolume(_muted ? 0 : _volume * 100);
    if (mounted) setState(() {});
  }

  Future<void> _toggleMute() async {
    _pendingVolume = null;
    _volumeTimer?.cancel();
    _volumeTimer = null;
    _muted = !_muted;
    if (!_muted && _volume == 0) _volume = 0.6;
    _store.muted = _muted;
    _store.volume = _volume;
    unawaited(_store.save());
    await _player.setVolume(_muted ? 0 : _volume * 100);
    if (mounted) setState(() {});
  }

  /// Key-repeat friendly volume steps: the meter moves immediately and the
  /// backend is told at most every ~60 ms.
  void _stepVolume(double delta) {
    final next = ((_pendingVolume ?? _volume) + delta).clamp(0.0, 1.0);
    _pendingVolume = next;
    _volume = next;
    _muted = next == 0;
    _store.volume = _volume;
    _store.muted = _muted;
    unawaited(_store.save());
    if (mounted) setState(() {});
    if (_volumeTimer == null) {
      _flushVolume();
      _volumeTimer = Timer(const Duration(milliseconds: 60), () {
        _volumeTimer = null;
        _flushVolume();
      });
    }
  }

  void _flushVolume() {
    final target = _pendingVolume;
    if (target == null || _disposed) return;
    _pendingVolume = null;
    unawaited(_player.setVolume(target == 0 ? 0 : target * 100));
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
    if (_mobile) {
      _setControlsVisible(true);
      _hideTimer?.cancel();
      // Paused playback keeps the bar up; while playing it leaves after idle.
      if (!_playing.value) return;
      _hideTimer = Timer(_controlsIdle, () {
        if (!mounted || !_playing.value) return;
        _setControlsVisible(false);
      });
      return;
    }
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

  /// Touch has no hover: a tap on the video shows or hides the controls.
  void _toggleControls() {
    if (_controlsVisible) {
      _hideTimer?.cancel();
      _setControlsVisible(false);
    } else {
      _wakeControls();
    }
  }

  void _onStageHover() {
    if (_mobile) return;
    _cursorOverStage = true;
    _wakeControls();
  }

  /// The pointer left the video, so the controls leave with it.
  void _onStageExit() {
    if (_mobile) return;
    _cursorOverStage = false;
    _cursorOverControls = false;
    _hideTimer?.cancel();
    _setControlsVisible(false);
  }

  void _setControlsVisible(bool visible) {
    if (_controlsVisible == visible || !mounted) return;
    setState(() => _controlsVisible = visible);
  }

  void _showGestureHud(
    String kind,
    String text,
    double value, {
    bool autoHide = true,
  }) {
    _hudTimer?.cancel();
    if (mounted) {
      setState(() {
        _hudKind = kind;
        _hudText = text;
        _hudValue = value.clamp(0.0, 1.0);
      });
    }
    if (autoHide) _scheduleHudHide();
  }

  void _scheduleHudHide() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted) setState(() => _hudKind = null);
    });
  }

  void _onStageDoubleTap(Size size) {
    if (_partyGuest) {
      _showToast('The host controls playback.');
      _wakeControls();
      return;
    }
    final forward = _doubleTapPosition.dx >= size.width / 2;
    _seekBy(Duration(seconds: forward ? 10 : -10));
    final duration = _duration.value;
    final target = _pendingSeekTarget ?? _position.value;
    final ratio = duration > Duration.zero
        ? (target.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    _showGestureHud(
      'seek',
      '${forward ? '+' : '-'}10s   ${_fmt(target)}',
      ratio,
    );
  }

  void _onStageHorizontalStart(DragStartDetails details, Size size) {
    if (_partyGuest || _duration.value <= Duration.zero) return;
    _hideTimer?.cancel();
    _updateSeekPreview(details.localPosition.dx / size.width);
  }

  void _onStageHorizontalUpdate(DragUpdateDetails details, Size size) {
    if (_partyGuest || _duration.value <= Duration.zero) return;
    _updateSeekPreview(details.localPosition.dx / size.width);
  }

  void _updateSeekPreview(double ratio) {
    final duration = _duration.value;
    if (duration <= Duration.zero) return;
    final clamped = ratio.clamp(0.0, 1.0);
    final target = Duration(
      milliseconds: (duration.inMilliseconds * clamped).round(),
    );
    _seekPreviewTarget = target;
    _showGestureHud(
      'seek',
      '${_fmt(target)} / ${_fmt(duration)}',
      clamped,
      autoHide: false,
    );
  }

  void _onStageHorizontalEnd({bool cancelled = false}) {
    final target = _seekPreviewTarget;
    _seekPreviewTarget = null;
    if (!cancelled && target != null) _seekTo(target);
    _scheduleHudHide();
  }

  void _onStageVerticalStart(DragStartDetails details, Size size) {
    if (_partyGuest) return;
    _hideTimer?.cancel();
    _dragStartY = details.localPosition.dy;
    _dragVerticalIsVolume = details.localPosition.dx >= size.width / 2;
    _dragStartVolume = _muted ? 0 : _volume;
    _dragStartBrightness = _brightness;
    if (_dragVerticalIsVolume) {
      _showHudForVolume(_dragStartVolume, autoHide: false);
    } else {
      _showHudForBrightness(_dragStartBrightness, autoHide: false);
    }
  }

  void _onStageVerticalUpdate(DragUpdateDetails details, Size size) {
    if (_partyGuest) return;
    final span = math.max(size.height * 0.65, 120.0);
    final delta = (_dragStartY - details.localPosition.dy) / span;
    if (_dragVerticalIsVolume) {
      _applyGestureVolume((_dragStartVolume + delta).clamp(0.0, 1.0));
    } else {
      // In-app dim: never darkens all the way to black.
      _applyGestureBrightness((_dragStartBrightness + delta).clamp(0.25, 1.0));
    }
  }

  void _onStageVerticalEnd() {
    if (_partyGuest) return;
    if (_dragVerticalIsVolume) {
      _store.volume = _volume;
      _store.muted = _muted;
      unawaited(_player.setVolume(_muted ? 0 : _volume * 100));
      unawaited(_store.save());
    }
    _scheduleHudHide();
  }

  void _applyGestureVolume(double value) {
    _volume = value.clamp(0.0, 1.0);
    _muted = _volume == 0;
    unawaited(_player.setVolume(_muted ? 0 : _volume * 100));
    _showHudForVolume(_volume, autoHide: false);
  }

  void _applyGestureBrightness(double value) {
    _brightness = value.clamp(0.25, 1.0);
    _showHudForBrightness(_brightness, autoHide: false);
  }

  void _showHudForVolume(double value, {bool autoHide = true}) {
    _showGestureHud(
      'volume',
      'Volume   ${(value * 100).round()}%',
      value,
      autoHide: autoHide,
    );
  }

  void _showHudForBrightness(double value, {bool autoHide = true}) {
    _showGestureHud(
      'brightness',
      'Brightness   ${(value * 100).round()}%',
      (value - 0.25) / 0.75,
      autoHide: autoHide,
    );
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
      final Directory folder;
      if (MobileUi.isAndroid) {
        Directory? base;
        try {
          base = await getExternalStorageDirectory();
        } on Object {
          base = null;
        }
        base ??= await getApplicationDocumentsDirectory();
        // App-specific external storage needs no runtime permission.
        folder = Directory('${base.path}${Platform.pathSeparator}Screenshots');
      } else {
        final root =
            Platform.environment['USERPROFILE'] ??
            Platform.environment['APPDATA'] ??
            Directory.current.path;
        folder = Directory(
          '$root${Platform.pathSeparator}Pictures'
          '${Platform.pathSeparator}Anivexa',
        );
      }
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
    // Theatre is a desktop framing mode; phones and tablets use fullscreen.
    if (_mobile || _fullscreen) return;
    setState(() => _theatre = !_theatre);
    _store.theatre = _theatre;
    unawaited(_store.save());
  }

  Future<void> _setAndroidFullscreen(bool fullscreen) async {
    if (!MobileUi.isAndroid) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } on Object {
      // Cosmetic: the in-app fullscreen layout still applies.
    }
  }

  /// Expands the app window over the current monitor (regular player and
  /// watch party alike). Falls back to the in-app theatre when Windows does
  /// not let the window change frames. On mobile this is an in-app fullscreen
  /// with immersive system bars; the debug Windows preview hides its simulated
  /// status bar through [appFullscreen].
  void _toggleFullscreen() {
    if (_mobile) {
      if (_fullscreen) {
        _fullscreen = false;
        appFullscreen.value = false;
        unawaited(_setAndroidFullscreen(false));
        if (!mounted) return;
        setState(() {});
        _focus.requestFocus();
        _wakeControls();
        return;
      }
      _fullscreen = true;
      appFullscreen.value = true;
      unawaited(_setAndroidFullscreen(true));
      if (!mounted) return;
      setState(() {});
      _focus.requestFocus();
      _wakeControls();
      return;
    }
    if (_fullscreen) {
      WindowFullscreen.exit();
      appFullscreen.value = false;
      if (!mounted) return;
      setState(() => _fullscreen = false);
      _focus.requestFocus();
      return;
    }
    final entered = WindowFullscreen.enter();
    if (!mounted) {
      if (entered) WindowFullscreen.exit();
      appFullscreen.value = false;
      return;
    }
    if (!entered) {
      _showToast('Fullscreen is not available on this window.');
      if (!_theatre) _toggleTheatre();
      return;
    }
    appFullscreen.value = true;
    setState(() => _fullscreen = true);
    _focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) return KeyEventResult.ignored;
    // The player is idle while the room waits for the host: ignore player
    // shortcuts so nothing seeks, pauses or leaves the waiting layout.
    if (_partyWaiting) return KeyEventResult.ignored;
    // Typing in the party chat should never pause or seek the video.
    if (_isTyping(FocusManager.instance.primaryFocus)) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_partyGuest) {
      final locked = <LogicalKeyboardKey>{
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.keyJ,
        LogicalKeyboardKey.keyL,
        LogicalKeyboardKey.keyN,
        LogicalKeyboardKey.keyP,
        LogicalKeyboardKey.keyI,
        LogicalKeyboardKey.keyE,
      };
      if (locked.contains(key)) {
        if (isDown) _showToast('The host controls playback.');
        return KeyEventResult.handled;
      }
    }
    // Seek and volume shortcuts repeat while held, in smaller steps, and are
    // throttled so the video scrubs smoothly instead of lagging behind.
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(
        Duration(milliseconds: isRepeat ? 1000 : 5000),
        immediatePartyPush: !isRepeat,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(
        Duration(milliseconds: isRepeat ? -1000 : -5000),
        immediatePartyPush: !isRepeat,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL) {
      _seekBy(
        Duration(milliseconds: isRepeat ? 5000 : 30000),
        immediatePartyPush: !isRepeat,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      _seekBy(
        Duration(milliseconds: isRepeat ? -5000 : -30000),
        immediatePartyPush: !isRepeat,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _stepVolume(isRepeat ? 0.02 : 0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _stepVolume(isRepeat ? -0.02 : -0.05);
      return KeyEventResult.handled;
    }
    // Toggles only fire once per physical press, not again on repeats.
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      if (isDown) _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      if (isDown) _toggleMute();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.keyT) {
      if (isDown) _toggleTheatre();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f11) {
      if (isDown) _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyE) {
      if (isDown) setState(() => _drawerOpen = !_drawerOpen);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN) {
      if (isDown && _nextEpisode > 0) _playEpisode(_nextEpisode);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP) {
      if (isDown && _episode > 1) _playEpisode(_episode - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyI) {
      if (isDown && _skipKind != null) _skipTo(_skipKind!);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      if (isDown) _screenshot();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyC) {
      if (isDown) _selectSubtitle(_subtitleIndex >= 0 ? -1 : 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (isDown) {
        if (_fullscreen) {
          _toggleFullscreen();
        } else if (_drawerOpen) {
          setState(() => _drawerOpen = false);
        } else if (_theatre) {
          _toggleTheatre();
        }
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static bool _isTyping(FocusNode? node) {
    final context = node?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  void dispose() {
    _mobileEpisodeScroll.dispose();
    _disposed = true;
    if (_fullscreen) {
      _fullscreen = false;
      if (_mobile) {
        unawaited(_setAndroidFullscreen(false));
        // Route disposal can run during a frame; tell the shell after it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          appFullscreen.value = false;
        });
      } else {
        WindowFullscreen.exit();
        // Route disposal can run during a frame; tell the shell after it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          appFullscreen.value = false;
        });
      }
    }
    _saveProgress(force: true);
    // A pre-show room never loads the store; saving then would overwrite the
    // saved preferences and watch progress with defaults.
    if (_storeLoaded) unawaited(_store.save());
    _hideTimer?.cancel();
    _toastTimer?.cancel();
    _nextTimer?.cancel();
    _hudTimer?.cancel();
    _partyTimer?.cancel();
    _seekTimer?.cancel();
    _volumeTimer?.cancel();
    if (_inParty) {
      watchPartyService.removeListener(_onPartyChanged);
      // Inside the watch party layout, Back returns to the lobby while the
      // room stays joined (it can be resumed from there). Only a standalone
      // player that was opened with a party code leaves on dispose.
      if (!_partyLayout &&
          !_leavingParty &&
          watchPartyService.joined &&
          watchPartyService.room == (widget.partyCode ?? '').toLowerCase()) {
        unawaited(watchPartyService.leave());
      }
    }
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
    final inParty = _inParty && watchPartyService.joined;
    final waiting = _partyWaiting;
    final Widget content;
    if (_fullscreen && !waiting) {
      content = _buildFullscreen(palette);
    } else if (_theatre && !waiting && !_mobile) {
      content = _buildTheatre(palette, party: inParty);
    } else if (inParty && !_mobile) {
      // The party chat sits beside the page, with the reaction pill above
      // the composer. On phones and tablets the chat stacks under the details.
      content = Row(
        children: [
          Expanded(child: _buildPage(palette)),
          SizedBox(
            width: 340,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 22, 24, 24),
              child: _buildChatStack(),
            ),
          ),
        ],
      );
    } else {
      content = _buildPage(palette);
    }
    final body = Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Stack(
        children: [
          Positioned.fill(child: content),
          if (_drawerOpen || _theatre || _fullscreen) _buildDrawer(palette),
          if (_partyEnded) _buildPartyEnded(palette),
          _buildToast(palette),
        ],
      ),
    );
    if (!_mobile) return body;
    return PopScope(
      canPop: !_fullscreen && !_drawerOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_fullscreen) {
          _toggleFullscreen();
        } else if (_drawerOpen) {
          setState(() => _drawerOpen = false);
        }
      },
      child: Scaffold(
        backgroundColor: palette.background,
        resizeToAvoidBottomInset: true,
        body: body,
      ),
    );
  }

  /// Reactions sit as a slim pill directly above the chat composer, so the
  /// panel owns that slot itself.
  Widget _buildChatStack() => PartyChatPanel(reactions: widget.partyReactions);

  Widget _buildPage(AnimePalette palette) {
    if (_mobile) return _buildMobilePage(palette);
    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = (width * 0.27).clamp(310.0, 410.0).toDouble();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 28),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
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
          const SizedBox(width: 22),
          SizedBox(width: panelWidth, child: _buildEpisodeSidebar(palette)),
        ],
      ),
    );
  }

  Widget _buildEpisodeSidebar(AnimePalette palette) {
    final episodes = [..._episodes]
      ..sort((first, second) => first.number.compareTo(second.number));
    return Container(
      height: MediaQuery.sizeOf(context).height - 44,
      decoration: BoxDecoration(
        color: palette.surface1,
        border: Border(left: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 12, 14),
            child: Row(
              children: [
                Icon(
                  Icons.video_library_outlined,
                  size: 18,
                  color: palette.accent,
                ),
                const SizedBox(width: 9),
                Text(
                  'Episodes',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '${episodes.length}',
                  style: TextStyle(
                    color: palette.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.border),
          Expanded(
            child: episodes.isEmpty
                ? Center(
                    child: Text(
                      'Loading episodes…',
                      style: TextStyle(color: palette.textMuted, fontSize: 12),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(10),
                    itemCount: episodes.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      color: palette.border.withValues(alpha: 0.6),
                    ),
                    itemBuilder: (context, index) {
                      final episode = episodes[index];
                      final active = episode.number == _episode;
                      final preview = _episodePreviews[episode.number];
                      final still = preview?.thumbnail ?? '';
                      final title = _episodeDisplayTitle(
                        episode.number,
                        episode.title,
                        preview,
                      );
                      final poster = _media?.coverImage ?? '';
                      return Material(
                        color: active
                            ? palette.accent.withValues(alpha: 0.11)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            if (_partyGuest) {
                              _showToast('The host controls playback.');
                            } else if (active) {
                              _togglePlay();
                            } else {
                              _playEpisode(episode.number);
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                _episodeThumb(
                                  palette,
                                  cover: still.isNotEmpty ? still : poster,
                                  fallbackCover: poster,
                                  number: episode.number,
                                  width: 106,
                                  height: 60,
                                  radius: 7,
                                  fade: false,
                                  centered: still.isNotEmpty,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Episode ${episode.number}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: active
                                              ? palette.accent
                                              : palette.text,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if (title.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.textSecondary,
                                            fontSize: 11,
                                            height: 1.25,
                                          ),
                                        ),
                                      ],
                                      if (preview?.site.isNotEmpty ??
                                          false) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          preview!.site,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.textMuted,
                                            fontSize: 9.5,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Icon(
                                  active
                                      ? (_playing.value
                                            ? Icons.equalizer_rounded
                                            : Icons.pause_circle_filled_rounded)
                                      : Icons.play_circle_outline_rounded,
                                  color: active
                                      ? palette.accent
                                      : palette.textMuted,
                                  size: 21,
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
    );
  }

  /// Touch-first player page. On phones and tablets the video opens the page
  /// as a tall, full-bleed stage with one overlay of glass playback controls
  /// (back, subtitles, screenshot and playback settings up top, transport in
  /// the centre, time and seek bar at the bottom). The regular detail block
  /// stays directly underneath, and both stay pinned while the episode list
  /// scrolls below. Episodes are grouped in blocks of 100 for long series and
  /// the list scrolls to the episode that is playing. Watch parties keep one
  /// scrolling page so the live chat stays reachable under the list.
  Widget _buildMobilePage(AnimePalette palette) {
    final mq = MediaQuery.of(context);
    final party = widget.partyRoom;
    final inParty = _inParty && watchPartyService.joined;
    final gutter = MobileUi.compact(mq.size.width) ? 16.0 : 32.0;
    final left = mq.padding.left + gutter;
    final right = mq.padding.right + gutter;
    final data = _mobileEpisodeData();
    if (inParty) {
      return _buildMobilePartyPage(
        palette,
        data,
        mq: mq,
        left: left,
        right: right,
      );
    }
    if (mq.size.width > mq.size.height) {
      return _buildMobileWidePage(palette, data, party: party, mq: mq);
    }
    return _buildMobilePortraitPage(
      palette,
      data,
      party: party,
      mq: mq,
      left: left,
      right: right,
    );
  }

  /// Portrait phone/tablet layout: stage, details and the episode header stay
  /// fixed while only the episode list scrolls beneath them.
  Widget _buildMobilePortraitPage(
    AnimePalette palette,
    ({int total, List<({int number, String title})> entries, String cover})
    data, {
    required PartyRoom? party,
    required MediaQueryData mq,
    required double left,
    required double right,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildMobileStage(palette),
        Padding(
          padding: EdgeInsets.fromLTRB(left, 16, right, 0),
          child: _buildMeta(palette),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(left, 16, right, 0),
          child: _buildMobileEpisodesHeader(palette, data.total),
        ),
        if (data.total > 100)
          Padding(
            padding: EdgeInsets.fromLTRB(left, 0, right, 0),
            child: _buildMobileEpisodeGroups(palette, data.total),
          ),
        Expanded(
          child: CustomScrollView(
            controller: _mobileEpisodeScroll,
            slivers: _buildMobileEpisodeBodySlivers(
              palette,
              data,
              left: left,
              right: right,
              bottomInset: mq.padding.bottom,
              includeAbout: true,
            ),
          ),
        ),
      ],
    );
  }

  /// Landscape layout: video and details on the left, the episode browser
  /// with its own fixed-height scroll area on the right.
  Widget _buildMobileWidePage(
    AnimePalette palette,
    ({int total, List<({int number, String title})> entries, String cover})
    data, {
    required PartyRoom? party,
    required MediaQueryData mq,
  }) {
    final compact = MobileUi.compact(mq.size.width);
    final gutter = compact ? 18.0 : 28.0;
    final leftWidth = (mq.size.width * 0.52).clamp(0.0, 760.0);
    final stageHeight = leftWidth * 9 / 16 + 3;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: leftWidth,
          child: SingleChildScrollView(
            padding: EdgeInsets.only(bottom: 24 + mq.padding.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildMobileStage(palette, height: stageHeight),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    gutter + (compact ? 0 : 8),
                    16,
                    gutter,
                    0,
                  ),
                  child: _buildMeta(palette),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              mq.padding.top + 14,
              gutter + mq.padding.right,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildMobileEpisodesHeader(palette, data.total),
                if (data.total > 100)
                  _buildMobileEpisodeGroups(palette, data.total),
                Expanded(
                  child: CustomScrollView(
                    controller: _mobileEpisodeScroll,
                    slivers: _buildMobileEpisodeBodySlivers(
                      palette,
                      data,
                      left: 0,
                      right: 0,
                      bottomInset: mq.padding.bottom,
                      includeAbout: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Watch party layout keeps one scrolling page: the stage, anime details,
  /// live chat and then the episode browser (which can be collapsed).
  Widget _buildMobilePartyPage(
    AnimePalette palette,
    ({int total, List<({int number, String title})> entries, String cover})
    data, {
    required MediaQueryData mq,
    required double left,
    required double right,
  }) {
    final chatHeight = (mq.size.height * 0.42).clamp(320.0, 430.0);
    // Keep the bottom of the page clear of the floating host controls button.
    final bottomInset = mq.padding.bottom + 84.0;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _buildMobileStage(palette)),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(left, 16, right, 0),
            child: _buildMeta(palette),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(left, 14, right, 0),
            child: SizedBox(
              height: chatHeight.toDouble(),
              child: _buildChatStack(),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(left, 22, right, 0),
            child: _buildMobileEpisodesHeader(
              palette,
              data.total,
              collapsible: true,
              collapsed: _mobileEpisodesCollapsed,
              onToggle: () => setState(
                () => _mobileEpisodesCollapsed = !_mobileEpisodesCollapsed,
              ),
            ),
          ),
        ),
        if (_mobileEpisodesCollapsed)
          SliverToBoxAdapter(child: SizedBox(height: 28 + bottomInset))
        else ...[
          if (data.total > 100)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(left, 0, right, 0),
                child: _buildMobileEpisodeGroups(palette, data.total),
              ),
            ),
          ..._buildMobileEpisodeBodySlivers(
            palette,
            data,
            left: left,
            right: right,
            bottomInset: bottomInset,
            includeAbout: false,
          ),
        ],
      ],
    );
  }

  /// The mobile stage is the 16:9 player frame plus a thin 3dp bezel, so the
  /// video fills its exact vertical length instead of a taller letterboxed
  /// band. Both layouts keep the same proportion.
  Widget _buildMobileStage(AnimePalette palette, {double? height}) {
    final size = MediaQuery.sizeOf(context);
    return SizedBox(
      height: height ?? (size.width * 9 / 16 + 3),
      child: _buildStage(palette, theatre: false),
    );
  }

  /// A short synopsis fills the space under the episode strip for regular
  /// players so the page ends on useful content instead of empty background.
  Widget _buildMobileAbout(AnimePalette palette) {
    final media = _media;
    if (media == null) return const SizedBox.shrink();
    final description = media.description.trim();
    if (description.isEmpty) return const SizedBox.shrink();
    final genres = media.genres.take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'About this anime',
          style: TextStyle(
            color: palette.text,
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
          decoration: BoxDecoration(
            color: palette.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                description,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 13.2,
                  height: 1.55,
                ),
              ),
              if (genres.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final genre in genres)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surface2,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: palette.border),
                        ),
                        child: Text(
                          genre,
                          style: TextStyle(
                            color: palette.textSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// True while the stage and details are pinned above a dedicated episode
  /// scroll area (standalone playback). Watch parties keep one scrolling page.
  bool get _mobilePinnedEpisodeList =>
      _mobile && !(_inParty && watchPartyService.joined);

  /// Episode list data for the mobile page: every episode in ascending
  /// numeric order plus the artwork used as the fallback thumbnail. Without a
  /// fetched episode list it falls back to the episode count so the section is
  /// never empty while loading.
  ({int total, List<({int number, String title})> entries, String cover})
  _mobileEpisodeData() {
    final room = widget.partyRoom;
    final media = _media;
    String pick(String first, String second) {
      if (first.isNotEmpty) return first;
      if (second.isNotEmpty) return second;
      return '';
    }

    final cover = room != null
        ? pick(
            room.coverUrl,
            pick(media?.coverImage ?? '', media?.bannerImage ?? ''),
          )
        : pick(media?.coverImage ?? '', media?.bannerImage ?? '');
    final currentNumber = _mobilePlayingEpisode;
    final entries = <({int number, String title})>[];
    if (_episodes.isNotEmpty) {
      for (final episode in _episodes) {
        entries.add((number: episode.number, title: episode.title));
      }
    } else {
      final fallback = room != null
          ? (room.episodeTotal ?? media?.episodes ?? currentNumber)
          : (media?.episodes ?? currentNumber);
      final total = fallback < 1 ? 1 : fallback;
      for (var number = 1; number <= total; number++) {
        entries.add((number: number, title: 'Episode $number'));
      }
    }
    if (entries.isEmpty) {
      return (total: 0, entries: const [], cover: cover);
    }
    entries.sort((a, b) => a.number.compareTo(b.number));
    return (total: entries.length, entries: entries, cover: cover);
  }

  /// The episode currently loaded (or queued, while a party room waits).
  int get _mobilePlayingEpisode =>
      _partyWaiting ? (widget.partyRoom?.episode ?? _episode) : _episode;

  int _episodeGroupStartFor(int number) =>
      ((math.max(1, number) - 1) ~/ 100) * 100 + 1;

  bool _episodeGroupContains(int start, int number) =>
      number >= start && number <= start + 99;

  /// Episodes of the displayed block (100 per block once a series runs past
  /// 100 episodes) in ascending order, so the list reads top-down from the
  /// lowest episode number to the highest.
  List<({int number, String title})> _mobileVisibleEpisodes(
    ({int total, List<({int number, String title})> entries, String cover})
    data,
  ) {
    final all = data.entries;
    if (all.isEmpty) return const [];
    final visible = data.total > 100
        ? all
              .where(
                (entry) =>
                    entry.number >= _mobileEpisodeGroupStart &&
                    entry.number <= _mobileEpisodeGroupStart + 99,
              )
              .toList(growable: false)
        : all;
    return [...visible]..sort((a, b) => a.number.compareTo(b.number));
  }

  /// Aligns the displayed episode block with the playing episode when it moves
  /// to another block (booting, next episode, play-party sync).
  void _syncMobileEpisodeGroup() {
    if (!_mobile) return;
    final playing = _mobilePlayingEpisode;
    final start = _episodeGroupStartFor(playing);
    if (start != _mobileEpisodeGroupStart) {
      setState(() => _mobileEpisodeGroupStart = start);
    }
    _revealPlayingEpisode();
    _ensureActiveGroupChipVisible();
  }

  /// Jumps the episode list so the playing episode is on screen. Skipped in
  /// the watch-party page where the list is not its own scrollable.
  void _revealPlayingEpisode() {
    if (!_mobile) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mobileEpisodeScroll.hasClients) return;
      final data = _mobileEpisodeData();
      final visible = _mobileVisibleEpisodes(data);
      final playing = _mobilePlayingEpisode;
      final index = visible.indexWhere((entry) => entry.number == playing);
      if (index < 0) return;
      final extent = _mobileEpisodeRowExtent(MediaQuery.sizeOf(context).width);
      final position = _mobileEpisodeScroll.position;
      final top = index * extent;
      final bottom = top + extent;
      final viewport = position.viewportDimension;
      if (top >= position.pixels + 4 &&
          bottom <= position.pixels + viewport - 4) {
        return;
      }
      final target = (top - (viewport - extent) * 0.32).clamp(
        0.0,
        position.maxScrollExtent,
      );
      _mobileEpisodeScroll.jumpTo(target.toDouble());
    });
  }

  GlobalKey _mobileGroupKey(int start) =>
      _mobileGroupKeys.putIfAbsent(start, () => GlobalKey());

  void _ensureActiveGroupChipVisible() {
    if (!_mobilePinnedEpisodeList) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final chip = _mobileGroupKey(_mobileEpisodeGroupStart).currentContext;
      if (chip != null) {
        Scrollable.ensureVisible(chip, alignment: 0.5);
      }
    });
  }

  void _selectMobileEpisodeGroup(int start) {
    if (start == _mobileEpisodeGroupStart) return;
    setState(() => _mobileEpisodeGroupStart = start);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_mobileEpisodeScroll.hasClients) _mobileEpisodeScroll.jumpTo(0);
      final chip = _mobileGroupKey(start).currentContext;
      if (chip != null) Scrollable.ensureVisible(chip, alignment: 0.5);
    });
  }

  /// Section header above the list: title, episode count, the current
  /// episode chip and, in watch parties, a collapse/expand control.
  Widget _buildMobileEpisodesHeader(
    AnimePalette palette,
    int count, {
    bool collapsible = false,
    bool collapsed = false,
    VoidCallback? onToggle,
  }) {
    final currentNumber = _mobilePlayingEpisode;
    final compact = MobileUi.compact(MediaQuery.sizeOf(context).width);
    return Row(
      children: [
        Text(
          'Episodes',
          style: TextStyle(
            color: palette.text,
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$count',
          style: TextStyle(
            color: palette.textMuted,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const Spacer(),
        if (!collapsed)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              compact
                  ? 'EP ${currentNumber.toString().padLeft(2, '0')}'
                  : 'Episode ${currentNumber.toString().padLeft(2, '0')}',
              style: TextStyle(
                color: palette.accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        if (collapsible) ...[
          const SizedBox(width: 8),
          Material(
            color: palette.surface2,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onToggle,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      collapsed ? 'Expand' : 'Collapse',
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      collapsed
                          ? Icons.expand_more_rounded
                          : Icons.expand_less_rounded,
                      size: 16,
                      color: palette.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Horizontal block picker shown only for series with more than 100
  /// episodes: 1–100, 101–200 and so on.
  Widget _buildMobileEpisodeGroups(AnimePalette palette, int total) {
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Row(
        children: [
          for (var start = 1; start <= total; start += 100)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Material(
                key: _mobileGroupKey(start),
                color: start == _mobileEpisodeGroupStart
                    ? palette.accent
                    : palette.surface2,
                borderRadius: BorderRadius.circular(999),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _selectMobileEpisodeGroup(start),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: start == _mobileEpisodeGroupStart
                            ? palette.accent
                            : palette.border,
                      ),
                    ),
                    child: Text(
                      '$start–${math.min(start + 99, total)}',
                      style: TextStyle(
                        color: start == _mobileEpisodeGroupStart
                            ? onAccent
                            : palette.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  double _mobileEpisodeThumbWidth(double screenWidth) {
    final compact = MobileUi.compact(screenWidth);
    return compact ? (screenWidth < 380 ? 92.0 : 110.0) : 148.0;
  }

  /// One row's fixed height: the 16:9 thumbnail, vertical padding, the 1dp
  /// divider and a small slack so larger system text never overflows a row.
  double _mobileEpisodeRowExtent(double screenWidth) =>
      _mobileEpisodeThumbWidth(screenWidth) * 9 / 16 + 12 + 1 + 4;

  /// Scrollable body under the episode controls: fixed-height episode rows in
  /// the displayed block, the optional About card and bottom breathing room.
  List<Widget> _buildMobileEpisodeBodySlivers(
    AnimePalette palette,
    ({int total, List<({int number, String title})> entries, String cover})
    data, {
    required double left,
    required double right,
    required double bottomInset,
    required bool includeAbout,
  }) {
    final visible = _mobileVisibleEpisodes(data);
    final playing = _mobilePlayingEpisode;
    final extent = _mobileEpisodeRowExtent(MediaQuery.sizeOf(context).width);
    final about =
        includeAbout && (_media?.description.trim().isNotEmpty ?? false);
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(left, 8, right, 0),
        sliver: SliverFixedExtentList(
          itemExtent: extent,
          delegate: SliverChildBuilderDelegate((context, index) {
            final entry = visible[index];
            final preview = _episodePreviews[entry.number];
            final still = preview?.thumbnail ?? '';
            return Column(
              children: [
                _buildEpisodeRow(
                  palette,
                  entry,
                  still.isNotEmpty ? still : data.cover,
                  fallbackCover: data.cover,
                  centered: still.isNotEmpty,
                  playing: entry.number == playing,
                  preview: preview,
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 2,
                  endIndent: 2,
                  color: palette.border.withValues(alpha: 0.55),
                ),
              ],
            );
          }, childCount: visible.length),
        ),
      ),
      if (about)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(left, 22, right, 0),
            child: _buildMobileAbout(palette),
          ),
        ),
      SliverToBoxAdapter(child: SizedBox(height: 24 + bottomInset)),
    ];
  }

  /// Creates the artwork thumbnail used by the list rows. Real per-episode
  /// stills stay centred; when only the series cover is available the crop is
  /// shifted with the episode number so each thumbnail stays distinct.
  Widget _episodeThumb(
    AnimePalette palette, {
    required String cover,
    String fallbackCover = '',
    required int number,
    required double width,
    required double height,
    double radius = 11,
    bool playBadge = false,
    bool fade = true,
    bool centered = false,
  }) {
    const alignments = [
      Alignment(0, 0),
      Alignment(-0.6, 0.25),
      Alignment(0.6, -0.2),
      Alignment(-0.25, -0.5),
      Alignment(0.35, 0.5),
      Alignment(-0.75, -0.1),
      Alignment(0.75, 0.15),
    ];
    final alignment = cover.isEmpty || centered
        ? Alignment.center
        : alignments[number % alignments.length];
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cover.isNotEmpty)
              Image.network(
                cover,
                fit: BoxFit.cover,
                alignment: alignment,
                filterQuality: FilterQuality.medium,
                cacheWidth: (width * dpr).round(),
                errorBuilder: (_, _, _) =>
                    fallbackCover.isNotEmpty && fallbackCover != cover
                    ? Image.network(
                        fallbackCover,
                        fit: BoxFit.cover,
                        alignment: alignment,
                        filterQuality: FilterQuality.medium,
                        cacheWidth: (width * dpr).round(),
                        errorBuilder: (_, _, _) =>
                            _episodeCoverFallback(palette),
                      )
                    : _episodeCoverFallback(palette),
              )
            else
              _episodeCoverFallback(palette),
            if (fade)
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0x73000000)],
                    stops: [0.45, 1],
                  ),
                ),
              ),
            if (playBadge)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: const BoxDecoration(
                    color: Color(0x99000000),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    size: 17,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Catalogue titles are sometimes just "Episode N". Prefer the real title
  /// from either source, with the AniList streaming title filling the gap.
  String _episodeDisplayTitle(
    int number,
    String catalogueTitle,
    EpisodePreview? preview,
  ) {
    final raw = catalogueTitle.trim();
    final standard = 'Episode $number'.toLowerCase();
    final padded = 'Episode ${number.toString().padLeft(2, '0')}'.toLowerCase();
    final generic =
        raw.isEmpty ||
        raw.toLowerCase() == standard ||
        raw.toLowerCase() == padded;
    if (!generic) return raw;
    return preview?.title.trim() ?? '';
  }

  /// One episode in the vertical list: thumbnail on the left, episode number
  /// and title in the middle, play/pause action on the right. The episode
  /// that is currently playing is highlighted with an accent frame, a status
  /// pill and an accent action button.
  Widget _buildEpisodeRow(
    AnimePalette palette,
    ({int number, String title}) entry,
    String cover, {
    String fallbackCover = '',
    bool centered = false,
    bool playing = false,
    EpisodePreview? preview,
  }) {
    final screen = MediaQuery.sizeOf(context).width;
    final thumbWidth = _mobileEpisodeThumbWidth(screen);
    final thumbHeight = thumbWidth * 9 / 16;
    final standard = 'Episode ${entry.number}';
    final displayTitle = _episodeDisplayTitle(
      entry.number,
      entry.title,
      preview,
    );
    final hasTitle = displayTitle.isNotEmpty;
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    return Material(
      color: playing
          ? palette.accent.withValues(alpha: 0.11)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _onEpisodeCardTap(entry.number),
        child: Container(
          padding: EdgeInsets.symmetric(
            vertical: 6,
            horizontal: playing ? 7 : 2,
          ),
          foregroundDecoration: playing
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: palette.accent.withValues(alpha: 0.45),
                  ),
                )
              : null,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: Row(
              children: [
                _episodeThumb(
                  palette,
                  cover: cover,
                  fallbackCover: fallbackCover,
                  number: entry.number,
                  width: thumbWidth,
                  height: thumbHeight,
                  radius: 10,
                  fade: false,
                  centered: centered,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              standard,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: playing ? palette.accent : palette.text,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          if (playing) ...[
                            const SizedBox(width: 7),
                            ValueListenableBuilder<bool>(
                              valueListenable: _playing,
                              builder: (context, isPlaying, _) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  isPlaying ? 'PLAYING' : 'PAUSED',
                                  style: TextStyle(
                                    color: onAccent,
                                    fontSize: 8.8,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (hasTitle) ...[
                        const SizedBox(height: 3),
                        Text(
                          displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: playing
                                ? palette.textSecondary
                                : palette.textMuted,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      if (preview?.site.isNotEmpty ?? false) ...[
                        const SizedBox(height: 1),
                        Text(
                          preview!.site,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.textMuted.withValues(alpha: 0.85),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: playing ? palette.accent : palette.surface2,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: playing ? palette.accent : palette.border,
                    ),
                  ),
                  child: playing
                      ? ValueListenableBuilder<bool>(
                          valueListenable: _playing,
                          builder: (context, isPlaying, _) => Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 21,
                            color: onAccent,
                          ),
                        )
                      : Icon(
                          Icons.play_arrow_rounded,
                          size: 21,
                          color: palette.text,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _episodeCoverFallback(AnimePalette palette) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          palette.accent.withValues(alpha: 0.24),
          palette.surface2,
          palette.background,
        ],
      ),
    ),
    child: Center(
      child: Icon(Icons.movie_outlined, size: 22, color: palette.textMuted),
    ),
  );

  void _onEpisodeCardTap(int number) {
    if (_partyWaiting) {
      _showToast('Waiting for the host to start the stream.');
      return;
    }
    if (_partyGuest) {
      _showToast('The host controls playback.');
      return;
    }
    if (number == _episode) {
      _togglePlay();
    } else {
      _playEpisode(number);
    }
  }

  /// Minimal top overlay for stages without the full playback controls (the
  /// pre-show room and the guest view): one glass back button in the corner.
  Widget _buildStageOverlay(AnimePalette palette) {
    final mq = MediaQuery.of(context);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xA6000000), Color(0x4D000000), Color(0x00000000)],
            stops: [0, 0.55, 1],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            mq.padding.left + 14,
            mq.padding.top + 10,
            mq.padding.right + 14,
            26,
          ),
          child: Row(
            children: [
              _GlassCircleButton(
                palette: palette,
                icon: Icons.arrow_back_rounded,
                tooltip: _inParty ? 'Watch party' : 'Back',
                onTap: _handleBack,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Theatre mode keeps the video at the top and lets the page scroll down to
  /// the anime details and (in a watch party) the chat, like YouTube.
  Widget _buildTheatre(AnimePalette palette, {required bool party}) {
    final chatHeight = (MediaQuery.sizeOf(context).height * 0.62).clamp(
      420.0,
      620.0,
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
            child: _buildTopBar(palette),
          ),
          _buildStage(palette, theatre: true),
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: party
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _buildMeta(palette)),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 340,
                        height: chatHeight.toDouble(),
                        child: _buildChatStack(),
                      ),
                    ],
                  )
                : _buildMeta(palette),
          ),
        ],
      ),
    );
  }

  Widget _buildFullscreen(AnimePalette palette) => ColoredBox(
    color: Colors.black,
    child: _buildStage(palette, theatre: true, fullscreen: true),
  );

  void _handleBack() {
    _saveProgress(force: true);
    if (_inParty) {
      context.go('/party');
    } else if (_mediaId > 0) {
      context.go('/view/$_mediaId');
    } else {
      context.go('/');
    }
  }

  Widget _buildTopBar(AnimePalette palette) {
    final party = widget.partyRoom;
    final title = _media?.title ?? party?.animeTitle ?? 'Player';
    final apiOk = _episodes.isNotEmpty || _media != null;
    final label = party != null
        ? 'Watch party · ${partyCode(party.code)}'
        : 'Episode ${_episode.toString().padLeft(2, '0')}';
    return Row(
      children: [
        _SoftButton(
          palette: palette,
          icon: Icons.chevron_left_rounded,
          label: _inParty ? 'Watch party' : 'Back',
          onTap: _handleBack,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (!_partyWaiting) ...[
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
                    apiOk ? 'API online' : 'API offline',
                    style: TextStyle(
                      color: palette.textMuted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          _SoftButton(
            palette: palette,
            icon: Icons.fullscreen_rounded,
            label: 'Fullscreen',
            onTap: _toggleFullscreen,
          ),
          if (!_partyGuest && _theatre) ...[
            const SizedBox(width: 10),
            _SoftButton(
              palette: palette,
              icon: Icons.video_library_outlined,
              label: 'Episodes',
              onTap: _openEpisodes,
            ),
          ],
        ],
      ],
    );
  }

  /// Mobile pre-show: the room's real cover art fills the 16:9 stage, with the
  /// state, title and episode laid over the lower edge so the waiting screen
  /// clearly shows what everyone is about to watch. Short stages collapse the
  /// copy into a bottom band clear of the back button, and the host gets a
  /// direct Start button instead of having to find Host controls first.
  Widget _buildMobilePartyWaitingStage(AnimePalette palette) {
    final room = widget.partyRoom!;
    final cover = room.coverUrl.isNotEmpty
        ? room.coverUrl
        : (_media?.bannerImage.isNotEmpty == true
              ? _media!.bannerImage
              : (_media?.coverImage ?? ''));
    final canStart = watchPartyService.isHost && widget.onStartStream != null;
    final startLabel = room.isScheduled ? 'Start now' : 'Start stream';
    final mq = MediaQuery.of(context);
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette.accent.withValues(alpha: 0.32),
            palette.surface2,
            const Color(0xFF070A10),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: 46,
          color: Colors.white.withValues(alpha: 0.28),
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.zero,
      child: ColoredBox(
        color: const Color(0xFF070A10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cover.isNotEmpty)
              Image.network(
                cover,
                fit: BoxFit.cover,
                alignment: Alignment.center,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, _, _) => fallback,
              )
            else
              fallback,
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x99070A10),
                    Color(0x26070A10),
                    Color(0xBF070A10),
                    Color(0xF2070A10),
                  ],
                  stops: [0, 0.30, 0.68, 1],
                ),
              ),
            ),
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 300;
                  final edge = compact ? 12.0 : 16.0;
                  return Align(
                    alignment: Alignment.bottomLeft,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        mq.padding.left + edge,
                        0,
                        mq.padding.right + edge,
                        compact ? 10 : 18,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (compact) ...[
                            Row(
                              children: [
                                const Spacer(),
                                if (canStart) ...[
                                  _partyStartButton(palette, startLabel),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              room.animeTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                height: 1.16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                shadows: [
                                  Shadow(
                                    blurRadius: 12,
                                    color: Color(0xB3000000),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Episode ${room.episode}'
                              '${room.episodeTotal != null ? ' of ${room.episodeTotal}' : ''}'
                              '  ·  Hosted by ${room.hostName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ] else ...[
                            Text(
                              room.animeTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                height: 1.16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                shadows: [
                                  Shadow(
                                    blurRadius: 14,
                                    color: Color(0xB3000000),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Episode ${room.episode}'
                              '${room.episodeTotal != null ? ' of ${room.episodeTotal}' : ''}'
                              '  ·  Hosted by ${room.hostName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.74),
                                fontSize: 13.2,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 9),
                            if (canStart) ...[
                              const SizedBox(height: 12),
                              _partyStartButton(palette, startLabel),
                            ],
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (widget.partyOverlay != null)
              Positioned.fill(
                child: IgnorePointer(child: widget.partyOverlay!),
              ),
            if (!_fullscreen) _buildStageOverlay(palette),
          ],
        ),
      ),
    );
  }

  /// Accent call-to-action on the pre-show stage that starts the shared
  /// stream for the host in one tap.
  Widget _partyStartButton(AnimePalette palette, String label) => Material(
    color: palette.accent,
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      onTap: widget.onStartStream,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.play_arrow_rounded,
              size: 17,
              color: Color(0xFF0A0A12),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFF0A0A12),
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// The pre-show stage: a softly blurred cover with only the room's state,
  /// title and episode, sharing the live player's frame and page around it.
  Widget _buildPartyWaitingStage(AnimePalette palette) {
    if (_mobile) return _buildMobilePartyWaitingStage(palette);
    final room = widget.partyRoom!;
    final cover = room.coverUrl.isNotEmpty
        ? room.coverUrl
        : (_media?.coverImage ?? '');
    final scheduled = room.isScheduled;
    final start = room.startAt;
    final remaining = scheduled && start != null
        ? start.difference(DateTime.now())
        : null;
    final passed = remaining != null && remaining <= Duration.zero;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_mobile ? 0 : 14),
        child: ColoredBox(
          color: const Color(0xFF070A10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cover.isNotEmpty)
                ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 28,
                    sigmaY: 28,
                    tileMode: TileMode.clamp,
                  ),
                  child: Transform.scale(
                    scale: 1.2,
                    child: Image.network(
                      cover,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: Color(0xFF070A10)),
                    ),
                  ),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x9905080E),
                      Color(0xB8070A10),
                      Color(0xE6070A10),
                    ],
                  ),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        room.animeTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.6,
                          height: 1.18,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Episode ${room.episode}'
                        '${room.episodeTotal != null ? ' of ${room.episodeTotal}' : ''}'
                        '  ·  Hosted by ${room.hostName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.66),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (scheduled &&
                          start != null &&
                          remaining != null &&
                          !passed) ...[
                        const SizedBox(height: 16),
                        Text(
                          partyCountdown(remaining),
                          style: TextStyle(
                            color: palette.star,
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Starts ${partyStartLabel(start)}',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.56),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (widget.partyOverlay != null)
                Positioned.fill(
                  child: IgnorePointer(child: widget.partyOverlay!),
                ),
              if (_mobile && !_fullscreen) _buildStageOverlay(palette),
            ],
          ),
        ),
      ),
    );
  }

  /// Immersive art behind the mobile stage: the banner or cover, blurred and
  /// darkened, so the 16:9 video sits on a full-bleed frame that melts into
  /// the page background along the bottom edge.
  Widget _buildMobileStageBackdrop(AnimePalette palette) {
    final media = _media;
    final room = widget.partyRoom;
    final art = room != null && room.coverUrl.isNotEmpty
        ? room.coverUrl
        : media == null
        ? ''
        : media.heroImage;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (art.isNotEmpty)
            ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: 26,
                sigmaY: 26,
                tileMode: TileMode.clamp,
              ),
              child: Transform.scale(
                scale: 1.18,
                child: Image.network(
                  art,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.low,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            )
          else
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.accent.withValues(alpha: 0.24),
                    const Color(0xFF0B0E15),
                    const Color(0xFF05070B),
                  ],
                ),
              ),
            ),
          const ColoredBox(color: Color(0x9905080D)),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xD905070B),
                  Color(0x6605070B),
                  Color(0xE605070B),
                  Color(0xFA05070B),
                ],
                stops: [0, 0.34, 0.76, 1],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      palette.background.withValues(alpha: 0),
                      palette.background,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStage(
    AnimePalette palette, {
    required bool theatre,
    bool fullscreen = false,
  }) {
    if (_partyWaiting) return _buildPartyWaitingStage(palette);
    final immersive = theatre || fullscreen;
    final skipVisible =
        !_partyGuest && _skipKind != null && _streamError == null;
    final nextVisible = !_partyGuest && _nextVisible && _streamError == null;
    // Keeps the skip pill and the up-next card clear of the mobile bottom bar.
    final mobileLift = _controlsVisible ? 108.0 : 24.0;
    final stage = ClipRRect(
      borderRadius: BorderRadius.circular(immersive || _mobile ? 0 : 14),
      child: ColoredBox(
        color: _mobile ? const Color(0xFF070A10) : Colors.black,
        child: MouseRegion(
          onEnter: (_) => _onStageHover(),
          onHover: (_) => _onStageHover(),
          onExit: (_) => _onStageExit(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_mobile)
                Positioned.fill(child: _buildMobileStageBackdrop(palette)),
              LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  final video = Video(
                    controller: _controller,
                    controls: NoVideoControls,
                    fit: BoxFit.contain,
                    pauseUponEnteringBackgroundMode: false,
                    subtitleViewConfiguration: SubtitleViewConfiguration(
                      padding: EdgeInsets.fromLTRB(
                        _mobile ? 16 : 24,
                        0,
                        _mobile ? 16 : 24,
                        _mobile ? 20 : 112,
                      ),
                      style: TextStyle(
                        height: 1.36,
                        fontSize: _mobile ? 18 : 22,
                        letterSpacing: 0.1,
                        color: const Color(0xFFFFFFFF),
                        fontWeight: FontWeight.w600,
                        backgroundColor: const Color(0x00000000),
                        shadows: const [
                          Shadow(blurRadius: 12, color: Color(0xE6000000)),
                          Shadow(blurRadius: 3, color: Color(0xCC000000)),
                        ],
                      ),
                    ),
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (_mobile) {
                        _toggleControls();
                      } else {
                        _focus.requestFocus();
                        _togglePlay();
                      }
                    },
                    onDoubleTapDown: _mobile
                        ? (details) =>
                              _doubleTapPosition = details.localPosition
                        : null,
                    onDoubleTap: _mobile ? () => _onStageDoubleTap(size) : null,
                    onHorizontalDragStart: _mobile
                        ? (details) => _onStageHorizontalStart(details, size)
                        : null,
                    onHorizontalDragUpdate: _mobile
                        ? (details) => _onStageHorizontalUpdate(details, size)
                        : null,
                    onHorizontalDragEnd: _mobile
                        ? (_) => _onStageHorizontalEnd()
                        : null,
                    onHorizontalDragCancel: _mobile
                        ? () => _onStageHorizontalEnd(cancelled: true)
                        : null,
                    onVerticalDragStart: _mobile
                        ? (details) => _onStageVerticalStart(details, size)
                        : null,
                    onVerticalDragUpdate: _mobile
                        ? (details) => _onStageVerticalUpdate(details, size)
                        : null,
                    onVerticalDragEnd: _mobile
                        ? (_) => _onStageVerticalEnd()
                        : null,
                    onVerticalDragCancel: _mobile ? _onStageVerticalEnd : null,
                    // The tall mobile stage centres the uncropped 16:9 video
                    // inside the full-bleed backdrop.
                    child: _mobile
                        ? Center(
                            child: SizedBox(
                              width: size.width,
                              height: math.min(
                                size.width * 9 / 16,
                                size.height,
                              ),
                              child: video,
                            ),
                          )
                        : video,
                  );
                },
              ),
              if (_mobile && _brightness < 1)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(
                        alpha: (1 - _brightness) * 0.85,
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
              if (!_mobile &&
                  !_partyGuest &&
                  !_loadingStream &&
                  _streamError == null &&
                  !_playing.value &&
                  _duration.value > Duration.zero)
                _buildBigPlay(),
              if (skipVisible && !(_mobile && nextVisible))
                Positioned(
                  right: _mobile ? 14 : 18,
                  bottom: _mobile ? mobileLift : 96,
                  child: _buildSkipButton(palette),
                ),
              if (nextVisible)
                Positioned(
                  left: _mobile ? 14 : null,
                  right: _mobile ? 14 : 18,
                  bottom: _mobile ? mobileLift : 96,
                  child: _buildNextCard(palette),
                ),
              if (widget.partyOverlay != null)
                Positioned.fill(
                  child: IgnorePointer(child: widget.partyOverlay!),
                ),
              if (!_mobile)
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
                        child: _partyGuest
                            ? _buildGuestBar(palette)
                            : _buildControls(palette),
                      ),
                    ),
                  ),
                ),
              if (!_mobile && immersive)
                Positioned(
                  left: 12,
                  top: 12,
                  child: _RoundIcon(
                    palette: palette,
                    icon: Icons.close_fullscreen_rounded,
                    tooltip: fullscreen
                        ? 'Exit fullscreen (F11)'
                        : 'Exit theatre (F)',
                    onTap: fullscreen ? _toggleFullscreen : _toggleTheatre,
                  ),
                ),
              if (_mobile && _partyGuest) ...[
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(child: _buildGuestBar(palette)),
                ),
                _buildStageOverlay(palette),
              ] else if (_mobile)
                _buildMobileOverlay(palette),
              if (_mobile && _hudKind != null)
                Center(child: _buildGestureHud(palette)),
            ],
          ),
        ),
      ),
    );

    if (fullscreen) return stage;
    // Phones and tablets size the stage explicitly in [_buildMobileStage] so
    // it can be taller than the bare 16:9 frame; desktop keeps the 16:9 block.
    if (_mobile) return stage;
    return AspectRatio(aspectRatio: 16 / 9, child: stage);
  }

  Widget _buildGestureHud(AnimePalette palette) {
    final icon = switch (_hudKind) {
      'volume' => Icons.volume_up_rounded,
      'brightness' => Icons.brightness_6_rounded,
      _ => Icons.fast_forward_rounded,
    };
    return IgnorePointer(
      child: Container(
        constraints: const BoxConstraints(minWidth: 150, maxWidth: 250),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xE00B0B0E),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.borderStrong),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 26,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_hudKind != 'seek') ...[
                  Icon(icon, size: 18, color: palette.accent),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    _hudText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: _hudValue,
                minHeight: 4,
                backgroundColor: palette.borderStrong,
                valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
              ),
            ),
          ],
        ),
      ),
    );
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
      width: _mobile ? null : 320,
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

  Widget _buildGuestBar(AnimePalette palette) {
    final host = watchPartyService.info?.hostName ?? 'the host';
    final bottomInset = _fullscreen
        ? MediaQuery.paddingOf(context).bottom
        : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        // The 16:9 stage on phones is short; collapse the guest bar so it
        // never crowds the video or the back button.
        final compact = constraints.maxHeight < 320;
        final pad = compact ? 12.0 : 16.0;
        return Container(
          padding: EdgeInsets.fromLTRB(
            pad,
            compact ? 16 : 30,
            pad,
            (compact ? 6 : 12) + bottomInset,
          ),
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
              Row(
                children: [
                  Container(
                    width: compact ? 18 : 20,
                    height: compact ? 18 : 20,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0x246EE7A8),
                    ),
                    child: Icon(
                      Icons.groups_rounded,
                      size: compact ? 11 : 12,
                      color: const Color(0xFF6EE7A8),
                    ),
                  ),
                  SizedBox(width: compact ? 6 : 9),
                  Expanded(
                    child: Text(
                      'Following $host · only the host controls playback',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: compact ? 10.5 : 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(width: compact ? 8 : 12),
                  AnimatedBuilder(
                    animation: Listenable.merge([_position, _duration]),
                    builder: (context, _) => Text(
                      '${_fmt(_position.value)} / ${_fmt(_duration.value)}',
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: compact ? 10.5 : 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 2 : 6),
              Row(
                children: [
                  _IconButton(
                    palette: palette,
                    icon: _muted || _volume == 0
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    tooltip: 'Mute (M)',
                    touch: _mobile,
                    compact: compact,
                    onTap: _toggleMute,
                  ),
                  SizedBox(
                    width: compact ? 66 : 84,
                    height: compact ? 32 : null,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        activeTrackColor: palette.accent,
                        inactiveTrackColor: palette.borderStrong,
                        thumbColor: Colors.white,
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: compact ? 4.5 : 5,
                        ),
                        overlayShape: RoundSliderOverlayShape(
                          overlayRadius: compact ? 9 : 10,
                        ),
                      ),
                      child: Slider(
                        value: _muted ? 0 : _volume.clamp(0, 1),
                        onChanged: _setVolume,
                      ),
                    ),
                  ),
                  const Spacer(),
                  _subtitleButton(palette, compact: compact),
                  _IconButton(
                    palette: palette,
                    icon: Icons.photo_camera_outlined,
                    tooltip: 'Screenshot (S)',
                    touch: _mobile,
                    compact: compact,
                    onTap: _screenshot,
                  ),
                  if (!_mobile)
                    _IconButton(
                      palette: palette,
                      icon: Icons.crop_16_9_rounded,
                      tooltip: 'Theatre (F)',
                      onTap: _toggleTheatre,
                    ),
                  _IconButton(
                    palette: palette,
                    icon: Icons.fullscreen_rounded,
                    tooltip: 'Fullscreen (F11)',
                    touch: _mobile,
                    compact: compact,
                    onTap: _toggleFullscreen,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _openEpisodes() {
    setState(() => _drawerOpen = true);
  }

  /// Touch settings sheet: one grouped place for audio, source/quality and
  /// playback speed so the page below stays calm.
  void _openMobileOptionsSheet() {
    if (!mounted) return;
    _hideTimer?.cancel();
    showMobileSheet<void>(
      context,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final p = sheetContext.animePalette;
            void refresh(VoidCallback change) {
              change();
              if (mounted) setState(() {});
              setSheetState(() {});
            }

            Widget sectionLabel(String text) => Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Text(
                text.toUpperCase(),
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.3,
                ),
              ),
            );

            final source = _source;
            final sourceLabel = source == null
                ? ''
                : '${source.server.isEmpty ? source.type.toUpperCase() : source.server}'
                      '${source.type == 'hls' ? ' · HLS' : ''}';
            return MobileSheetShell(
              maxHeightFactor: 0.9,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MobileSheetHeader(
                    title: 'Playback settings',
                    subtitle: 'Audio, source and playback speed',
                    onClose: () => Navigator.of(sheetContext).pop(),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 26),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          sectionLabel('Audio'),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _AudioToggle(
                                palette: p,
                                audio: _audio,
                                onChanged: (value) => refresh(() {
                                  unawaited(_selectAudio(value));
                                }),
                              ),
                              Text(
                                'Sub or dub track for this stream',
                                style: TextStyle(
                                  color: p.textMuted,
                                  fontSize: 12.3,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          sectionLabel('Source & quality'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _ProviderPicker(
                                palette: p,
                                value: _provider,
                                onChanged: (value) => refresh(() {
                                  unawaited(_selectProvider(value));
                                }),
                              ),
                              if (_sources.length > 1)
                                _SourcePicker(
                                  palette: p,
                                  sources: _sources,
                                  value: _source,
                                  onChanged: (next) => refresh(() {
                                    unawaited(_switchSource(next));
                                  }),
                                )
                              else if (sourceLabel.isNotEmpty)
                                Text(
                                  sourceLabel,
                                  style: TextStyle(
                                    color: p.textMuted,
                                    fontSize: 12.3,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          sectionLabel('Playback'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final value in const [
                                0.5,
                                0.75,
                                1.0,
                                1.25,
                                1.5,
                                1.75,
                                2.0,
                              ])
                                ChoiceChip(
                                  label: Text(
                                    value == 1
                                        ? 'Normal'
                                        : '${_trimRate(value)}×',
                                  ),
                                  selected: _rate == value,
                                  onSelected: (_) => refresh(() {
                                    unawaited(_setRate(value));
                                  }),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      if (mounted && _playing.value) _wakeControls();
    });
  }

  /// Touch subtitle sheet: Off or one of the tracks this source exposes.
  void _openMobileSubtitlesSheet() {
    if (!mounted) return;
    _hideTimer?.cancel();
    showMobileSheet<void>(
      context,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final p = sheetContext.animePalette;
            void refresh(VoidCallback change) {
              change();
              if (mounted) setState(() {});
              setSheetState(() {});
            }

            return MobileSheetShell(
              maxHeightFactor: 0.84,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MobileSheetHeader(
                    title: 'Subtitles',
                    subtitle: _subtitles.isEmpty
                        ? 'No tracks for this source'
                        : '${_subtitles.length} tracks available',
                    onClose: () => Navigator.of(sheetContext).pop(),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                      child: _subtitles.isEmpty
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'This source has no subtitle track.',
                                style: TextStyle(
                                  color: p.textSecondary,
                                  fontSize: 13.5,
                                ),
                              ),
                            )
                          : Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('Off'),
                                  selected: _subtitleIndex < 0,
                                  onSelected: (_) => refresh(() {
                                    unawaited(_selectSubtitle(-1));
                                  }),
                                ),
                                for (
                                  var index = 0;
                                  index < _subtitles.length;
                                  index++
                                )
                                  ChoiceChip(
                                    label: Text(_subtitles[index].label),
                                    selected: _subtitleIndex == index,
                                    onSelected: (_) => refresh(() {
                                      unawaited(_selectSubtitle(index));
                                    }),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      if (mounted && _playing.value) _wakeControls();
    });
  }

  /// Full-stage glass controls over the mobile video, following the touch-first
  /// player layout: a simple back button top-left, subtitles and playback
  /// settings top-right, transport in the centre, and time plus a fullscreen
  /// toggle with the seek bar along the bottom edge. Fades with
  /// [_controlsVisible] so the video can play unobstructed.
  /// Full-stage glass controls over the mobile video, following the touch-first
  /// player layout: a simple back button top-left, subtitles and playback
  /// settings top-right, transport in the centre, and time plus a fullscreen
  /// toggle with the seek bar along the bottom edge. The short 16:9 phone stage
  /// uses a tighter compact variant that still clears the centre transport;
  /// taller tablet stages keep the roomy layout. Fades with [_controlsVisible]
  /// so the video can play unobstructed.
  Widget _buildMobileOverlay(AnimePalette palette) {
    final mq = MediaQuery.of(context);
    final topInset = mq.padding.top;
    final bottomInset = _fullscreen ? mq.padding.bottom : 0.0;
    final hidden = _streamError != null;
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 300;
          final edge = compact
              ? 10.0
              : (MobileUi.compact(mq.size.width) ? 14.0 : 22.0);
          final topSize = compact ? 32.0 : 44.0;
          final topIcon = compact ? 18.0 : 22.0;
          final topGap = compact ? 6.0 : 10.0;
          final sideSize = compact ? 42.0 : 54.0;
          final sideIcon = compact ? 22.0 : 27.0;
          final playSize = compact ? 56.0 : 80.0;
          final playIcon = compact ? 32.0 : 44.0;
          final transportGap = compact ? 14.0 : 24.0;
          return IgnorePointer(
            ignoring: !_controlsVisible,
            child: AnimatedOpacity(
              opacity: _controlsVisible ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: (compact ? 78 : 124) + topInset,
                    child: const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0xB3000000),
                              Color(0x4D000000),
                              Color(0x00000000),
                            ],
                            stops: [0, 0.55, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: (compact ? 96 : 200) + bottomInset,
                    child: const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Color(0xF0000000),
                              Color(0xCC000000),
                              Color(0x33000000),
                              Color(0x00000000),
                            ],
                            stops: [0, 0.42, 0.78, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: topInset + (compact ? 6 : 10),
                    left: mq.padding.left + edge,
                    right: mq.padding.right + edge,
                    child: Row(
                      children: [
                        _GlassCircleButton(
                          palette: palette,
                          icon: _fullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.arrow_back_rounded,
                          tooltip: _fullscreen
                              ? 'Exit fullscreen'
                              : (_inParty ? 'Watch party' : 'Back'),
                          size: topSize,
                          iconSize: topIcon,
                          onTap: _fullscreen ? _toggleFullscreen : _handleBack,
                        ),
                        const Spacer(),
                        _GlassCircleButton(
                          palette: palette,
                          icon: _subtitleIndex >= 0
                              ? Icons.closed_caption_rounded
                              : Icons.closed_caption_off_rounded,
                          tooltip: 'Subtitles',
                          size: topSize,
                          iconSize: topIcon,
                          active: _subtitleIndex >= 0,
                          onTap: _openMobileSubtitlesSheet,
                        ),
                        SizedBox(width: topGap),
                        _GlassCircleButton(
                          palette: palette,
                          icon: Icons.photo_camera_outlined,
                          tooltip: 'Save screenshot',
                          size: topSize,
                          iconSize: topIcon,
                          onTap: () => unawaited(_screenshot()),
                        ),
                        SizedBox(width: topGap),
                        _GlassCircleButton(
                          palette: palette,
                          icon: Icons.tune_rounded,
                          tooltip: 'Playback settings',
                          size: topSize,
                          iconSize: topIcon,
                          onTap: _openMobileOptionsSheet,
                        ),
                      ],
                    ),
                  ),
                  if (!hidden)
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _GlassCircleButton(
                            palette: palette,
                            icon: Icons.replay_10_rounded,
                            tooltip: 'Back 10s',
                            size: sideSize,
                            iconSize: sideIcon,
                            onTap: () => _seekBy(const Duration(seconds: -10)),
                          ),
                          SizedBox(width: transportGap),
                          ValueListenableBuilder<bool>(
                            valueListenable: _playing,
                            builder: (context, playing, _) =>
                                _GlassCircleButton(
                                  palette: palette,
                                  icon: playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  tooltip: playing ? 'Pause' : 'Play',
                                  size: playSize,
                                  iconSize: playIcon,
                                  onTap: _togglePlay,
                                ),
                          ),
                          SizedBox(width: transportGap),
                          _GlassCircleButton(
                            palette: palette,
                            icon: Icons.forward_10_rounded,
                            tooltip: 'Forward 10s',
                            size: sideSize,
                            iconSize: sideIcon,
                            onTap: () => _seekBy(const Duration(seconds: 10)),
                          ),
                        ],
                      ),
                    ),
                  if (compact)
                    Positioned(
                      left: mq.padding.left + edge,
                      right: mq.padding.right + edge,
                      bottom: 8 + bottomInset,
                      child: Row(
                        children: [
                          AnimatedBuilder(
                            animation: Listenable.merge([_position, _duration]),
                            builder: (context, _) => Text(
                              '${_fmt(_position.value)} / ${_fmt(_duration.value)}',
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              softWrap: false,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                                shadows: [
                                  Shadow(
                                    blurRadius: 8,
                                    color: Color(0xB3000000),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: hidden
                                ? const SizedBox.shrink()
                                : AnimatedBuilder(
                                    animation: Listenable.merge([
                                      _position,
                                      _duration,
                                      _buffered,
                                    ]),
                                    builder: (context, _) => _SeekBar(
                                      position: _position.value,
                                      duration: _duration.value,
                                      buffered: _buffered.value,
                                      intro: _intro,
                                      outro: _outro,
                                      palette: palette,
                                      touch: true,
                                      onSeek: _seekTo,
                                      onScrub: () => _wakeControls(),
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 4),
                          _GlassCircleButton(
                            palette: palette,
                            icon: _fullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            tooltip: _fullscreen
                                ? 'Exit fullscreen'
                                : 'Fullscreen',
                            size: 32,
                            iconSize: 18,
                            flat: true,
                            onTap: _toggleFullscreen,
                          ),
                        ],
                      ),
                    )
                  else
                    Positioned(
                      left: mq.padding.left + edge,
                      right: mq.padding.right + edge,
                      bottom: 20 + bottomInset,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              AnimatedBuilder(
                                animation: Listenable.merge([
                                  _position,
                                  _duration,
                                ]),
                                builder: (context, _) => Text(
                                  '${_fmt(_position.value)} / ${_fmt(_duration.value)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  softWrap: false,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                    shadows: [
                                      Shadow(
                                        blurRadius: 8,
                                        color: Color(0xB3000000),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Spacer(),
                              _GlassCircleButton(
                                palette: palette,
                                icon: _fullscreen
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                tooltip: _fullscreen
                                    ? 'Exit fullscreen'
                                    : 'Fullscreen',
                                size: 40,
                                iconSize: 22,
                                flat: true,
                                onTap: _toggleFullscreen,
                              ),
                            ],
                          ),
                          if (!hidden)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: AnimatedBuilder(
                                animation: Listenable.merge([
                                  _position,
                                  _duration,
                                  _buffered,
                                ]),
                                builder: (context, _) => _SeekBar(
                                  position: _position.value,
                                  duration: _duration.value,
                                  buffered: _buffered.value,
                                  intro: _intro,
                                  outro: _outro,
                                  palette: palette,
                                  touch: true,
                                  onSeek: _seekTo,
                                  onScrub: () => _wakeControls(),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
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
                touch: _mobile,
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
              if (_fullscreen)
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
              _IconButton(
                palette: palette,
                icon: Icons.fullscreen_rounded,
                tooltip: 'Fullscreen (F11)',
                onTap: _toggleFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _subtitleButton(AnimePalette palette, {bool compact = false}) {
    if (_mobile) {
      return _IconButton(
        palette: palette,
        icon: _subtitleIndex >= 0
            ? Icons.closed_caption_rounded
            : Icons.closed_caption_off_rounded,
        tooltip: 'Subtitles',
        touch: true,
        compact: compact,
        active: _subtitleIndex >= 0,
        onTap: _openMobileSubtitlesSheet,
      );
    }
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

  /// Compact Auto-skip and Auto-next toggles under the details, kept small
  /// enough to sit side by side on one line on phones.
  Widget _buildMobileQuickToggles(AnimePalette palette) {
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    Widget pill({
      required IconData icon,
      required String label,
      required bool value,
      required VoidCallback onTap,
    }) {
      return Material(
        color: value ? palette.accent : palette.surface2,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: value ? palette.accent : palette.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13,
                  color: value ? onAccent : palette.textMuted,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: value ? onAccent : palette.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          pill(
            icon: Icons.skip_next_rounded,
            label: 'Auto-skip',
            value: _autoSkip,
            onTap: () {
              setState(() {
                _autoSkip = !_autoSkip;
                _store.autoSkip = _autoSkip;
              });
              unawaited(_store.save());
            },
          ),
          const SizedBox(width: 7),
          pill(
            icon: Icons.playlist_play_rounded,
            label: 'Auto-next',
            value: _autoNext,
            onTap: () {
              setState(() {
                _autoNext = !_autoNext;
                if (!_autoNext) _nextVisible = false;
                _store.autoNext = _autoNext;
              });
              unawaited(_store.save());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMeta(AnimePalette palette) {
    final media = _media;
    final party = widget.partyRoom;
    final waiting = _partyWaiting;
    final mediaFacts = <String>[
      if (media?.year != null) '${media!.year}',
      if (media?.format.isNotEmpty == true) media!.format,
      if ((media?.episodes ?? 0) > 0) '${media!.episodes} episodes',
      if ((media?.duration ?? 0) > 0) '${media!.duration}m',
      if (media?.status.isNotEmpty == true) media!.status.toLowerCase(),
    ];
    final cover = (media?.coverImage.isNotEmpty ?? false)
        ? media!.coverImage
        : (party?.coverUrl ?? '');
    final title =
        media?.title ??
        party?.animeTitle ??
        (_mediaError == null ? 'Loading…' : 'Anime #$_mediaId');
    final shownEpisode = waiting ? (party?.episode ?? _episode) : _episode;
    final native = media?.nativeTitle.trim() ?? '';
    final showNative =
        native.isNotEmpty && native.toLowerCase() != title.trim().toLowerCase();
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showNative)
          Text(
            native,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.textMuted,
              fontSize: _mobile ? 12.8 : 12,
              height: 1.35,
              letterSpacing: 0.2,
              fontWeight: FontWeight.w500,
            ),
          ),
        SizedBox(height: showNative ? (_mobile ? 4 : 5) : 0),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.text,
            fontSize: _mobile ? 23 : 29,
            height: 1.16,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 9),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            for (var index = 0; index < mediaFacts.length; index++) ...[
              if (index > 0)
                Text('·', style: TextStyle(color: palette.borderStrong)),
              Text(
                mediaFacts[index],
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: _mobile ? 12.8 : 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if ((media?.score ?? 0) > 0) ...[
              if (mediaFacts.isNotEmpty)
                Text('·', style: TextStyle(color: palette.borderStrong)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.star_rounded, size: 13, color: palette.star),
                  const SizedBox(width: 3),
                  Text(
                    (media!.score! / 10).toStringAsFixed(1),
                    style: TextStyle(
                      color: palette.star,
                      fontSize: _mobile ? 12.8 : 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
            if (mediaFacts.isNotEmpty || (media?.score ?? 0) > 0)
              Text('·', style: TextStyle(color: palette.borderStrong)),
            Text(
              'Episode $shownEpisode',
              style: TextStyle(
                color: palette.accent,
                fontSize: _mobile ? 12.8 : 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        if (_mobile && !_partyGuest) ...[
          const SizedBox(height: 10),
          _buildMobileQuickToggles(palette),
        ],
        if (_mediaError != null && !waiting) ...[
          const SizedBox(height: 8),
          Text(
            'AniList metadata unavailable · $_mediaError',
            style: TextStyle(color: palette.danger, fontSize: 11.5),
          ),
        ],
        if (party?.publicRoom == true) ...[
          const SizedBox(height: 10),
          PartyTag(text: 'Public watch party', tone: palette.accent),
        ],
        // Desktop shows audio, source and auto-play inline. On phones
        // and tablets those live in the grouped Playback settings sheet
        // opened from the stage controls.
        if (!_partyGuest && !waiting && !_mobile) ...[
          const SizedBox(height: 18),
          _buildPlayerOptions(palette),
        ],
      ],
    );
    if (_mobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: cover.isEmpty
                    ? Container(width: 76, height: 114, color: palette.surface2)
                    : Image.network(
                        cover,
                        width: 76,
                        height: 114,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 76,
                          height: 114,
                          color: palette.surface2,
                        ),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(child: details),
            ],
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cover.isNotEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.network(
              cover,
              width: 136,
              height: 204,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 136,
                height: 204,
                color: palette.surface2,
                child: Icon(Icons.movie_outlined, color: palette.textMuted),
              ),
            ),
          )
        else
          Container(
            width: 136,
            height: 204,
            decoration: BoxDecoration(
              color: palette.surface2,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.movie_outlined, color: palette.textMuted),
          ),
        const SizedBox(width: 24),
        Expanded(child: details),
      ],
    );
  }

  /// Audio, source and auto-play controls shared by the regular meta block
  /// and the watch party host strip.
  Widget _buildPlayerOptions(AnimePalette palette) => Wrap(
    spacing: 10,
    runSpacing: 10,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _AudioToggle(palette: palette, audio: _audio, onChanged: _selectAudio),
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
      if (!_mobile)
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
      if (!_mobile)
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
  );

  Widget _buildDrawer(AnimePalette palette) => Positioned.fill(
    child: Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_drawerOpen,
            child: AnimatedOpacity(
              opacity: _drawerOpen ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: GestureDetector(
                onTap: () => setState(() => _drawerOpen = false),
                child: const ColoredBox(color: Color(0x99000000)),
              ),
            ),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          top: 0,
          right: _drawerOpen ? 0 : -356,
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
                            final preview = _episodePreviews[episode.number];
                            final still = preview?.thumbnail ?? '';
                            final title = _episodeDisplayTitle(
                              episode.number,
                              episode.title,
                              preview,
                            );
                            final thumb = still.isNotEmpty
                                ? still
                                : (_media?.coverImage ?? '');
                            return Material(
                              color: active
                                  ? palette.accentSoft
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () {
                                  if (_partyGuest) {
                                    setState(() => _drawerOpen = false);
                                    _showToast('The host controls playback.');
                                    return;
                                  }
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
                                      _episodeThumb(
                                        palette,
                                        cover: thumb,
                                        fallbackCover: _media?.coverImage ?? '',
                                        number: episode.number,
                                        width: 64,
                                        height: 36,
                                        radius: 7,
                                        fade: false,
                                        centered: still.isNotEmpty,
                                      ),
                                      const SizedBox(width: 10),
                                      SizedBox(
                                        width: 26,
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
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              title.isEmpty
                                                  ? 'Episode ${episode.number}'
                                                  : title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: active
                                                    ? palette.text
                                                    : palette.textSecondary,
                                                fontSize: 12,
                                                fontWeight: active
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                            ),
                                            if (title.isNotEmpty &&
                                                (preview?.site.isNotEmpty ??
                                                    false))
                                              Text(
                                                preview!.site,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: palette.textMuted,
                                                  fontSize: 10,
                                                ),
                                              ),
                                          ],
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

  Widget _buildPartyEnded(AnimePalette palette) => Positioned.fill(
    child: ColoredBox(
      color: const Color(0xCC000000),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 430),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.fromLTRB(28, 26, 28, 26),
          decoration: BoxDecoration(
            color: palette.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 40,
                offset: Offset(0, 18),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.group_off_rounded, size: 28, color: palette.textMuted),
              const SizedBox(height: 14),
              Text(
                'The host ended the party',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Everyone was sent back. You can keep watching this '
                'episode on your own, or start a new room.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 13,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => setState(() => _partyEnded = false),
                    child: const Text('Keep watching'),
                  ),
                  FilledButton(
                    onPressed: _leaveParty,
                    child: const Text('Back to watch party'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Desktop keeps the mid-edge toast card. On phones and tablets the toast
  /// is a temporary bottom snackbar that slides up over the home-indicator
  /// inset, mirroring the platform pattern instead of floating mid-screen.
  Widget _buildToast(AnimePalette palette) {
    final mq = MediaQuery.of(context);
    if (_mobile) {
      final visible = _toast != null;
      return Positioned(
        left: 16,
        right: 16,
        bottom: mq.padding.bottom + 16,
        child: IgnorePointer(
          child: AnimatedSlide(
            offset: visible ? Offset.zero : const Offset(0, 0.6),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 560),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.borderStrong),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x99000000),
                        blurRadius: 28,
                        offset: Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 17,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          _toast ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Positioned(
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
                style: TextStyle(
                  color: palette.text,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
    this.touch = false,
  });

  final Duration position;
  final Duration duration;
  final Duration buffered;
  final SkipInterval? intro;
  final SkipInterval? outro;
  final AnimePalette palette;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onScrub;
  final bool touch;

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
              height: widget.touch ? 34 : 22,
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
                        touch: widget.touch,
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
    this.touch = false,
  });

  final AnimePalette palette;
  final double progress;
  final double buffered;
  final bool active;
  final double thumbRatio;
  final ({double start, double end})? intro;
  final ({double start, double end})? outro;
  final bool touch;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final height = touch ? (active ? 6.5 : 5.0) : (active ? 6.0 : 4.0);
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, centerY - height / 2, size.width, height),
      Radius.circular(height),
    );
    canvas.drawRRect(
      track,
      Paint()
        ..color = touch ? const Color(0x40FFFFFF) : const Color(0x33FFFFFF),
    );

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

    final x = (size.width * thumbRatio.clamp(0.0, 1.0)).clamp(0.0, size.width);
    if (touch) {
      const radius = 9.5;
      canvas.drawCircle(
        Offset(x, centerY),
        radius + (active ? 2.5 : 1.5),
        Paint()..color = const Color(0x4D000000),
      );
      canvas.drawCircle(
        Offset(x, centerY),
        active ? radius + 1 : radius,
        Paint()..color = palette.accent,
      );
      canvas.drawCircle(
        Offset(x, centerY),
        active ? 3.2 : 2.6,
        Paint()..color = const Color(0xCCFFFFFF),
      );
    } else if (active) {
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
      old.outro != outro ||
      old.touch != touch;
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.big = false,
    this.touch = false,
    this.compact = false,
    this.active = false,
    this.trailing,
  });

  final AnimePalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool big;
  final bool touch;

  /// Dense variant used inside the short 16:9 guest bar on phones.
  final bool compact;
  final bool active;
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
          width: trailing == null
              ? (compact ? 32 : (big ? (touch ? 52 : 48) : (touch ? 44 : 40)))
              : null,
          height: compact ? 32 : (big ? (touch ? 50 : 46) : (touch ? 44 : 40)),
          padding: trailing == null
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 10),
          decoration: big && !compact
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
                size: compact
                    ? 19
                    : (big ? (touch ? 30 : 26) : (touch ? 23 : 20)),
                color: onTap == null
                    ? palette.textMuted.withValues(alpha: 0.4)
                    : active
                    ? palette.accent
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

/// Round frosted button floating over the mobile video, with an optional
/// accent state for active settings (such as subtitles on) and a flat variant
/// for edge-mounted controls that should not carry a visible disc.
class _GlassCircleButton extends StatelessWidget {
  const _GlassCircleButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 44,
    this.iconSize = 22,
    this.active = false,
    this.flat = false,
  });

  final AnimePalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool active;
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final tint = active
        ? palette.accent
        : onTap == null
        ? Colors.white.withValues(alpha: 0.35)
        : Colors.white;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Material(
        color: flat ? Colors.transparent : const Color(0x73141820),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: flat
                  ? null
                  : Border.all(
                      color: active
                          ? palette.accent.withValues(alpha: 0.72)
                          : const Color(0x24FFFFFF),
                    ),
            ),
            child: Icon(icon, size: iconSize, color: tint),
          ),
        ),
      ),
    );
  }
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
