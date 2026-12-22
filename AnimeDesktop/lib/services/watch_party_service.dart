import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/anime_media.dart';
import '../models/profile.dart';
import 'supabase_auth.dart';
import 'supabase_client.dart';

/// Where a room is in its life.
enum PartyRoomStatus {
  live,
  scheduled,
  ended;

  static PartyRoomStatus fromWire(Object? value) => switch (value) {
    'scheduled' => PartyRoomStatus.scheduled,
    'ended' => PartyRoomStatus.ended,
    _ => PartyRoomStatus.live,
  };

  String get wire => name;
}

/// A room's shared state: which anime and episode, who hosts, whether it is
/// live or scheduled, and where playback should be. The host writes it; guests
/// read it and follow.
class PartyRoom {
  const PartyRoom({
    required this.code,
    required this.name,
    required this.publicRoom,
    required this.hostProfileId,
    required this.hostName,
    required this.animeId,
    required this.animeTitle,
    required this.coverUrl,
    required this.episode,
    required this.positionMs,
    required this.playing,
    required this.stateAt,
    required this.updatedAt,
    this.status = PartyRoomStatus.live,
    this.episodeTotal,
    this.startAt,
    this.startedAt,
    this.endedAt,
    this.createdAt,
  });

  final String code;
  final String name;
  final bool publicRoom;
  final String hostProfileId;
  final String hostName;
  final int animeId;
  final String animeTitle;
  final String coverUrl;
  final int episode;
  final int positionMs;
  final bool playing;
  final DateTime stateAt;
  final DateTime updatedAt;
  final PartyRoomStatus status;
  final int? episodeTotal;
  final DateTime? startAt;

  /// When the host actually started the shared stream. Null while the room is
  /// waiting on its blurred pre-show stage (live but not started, or scheduled).
  final DateTime? startedAt;
  final DateTime? endedAt;
  final DateTime? createdAt;

  bool get isLive => status == PartyRoomStatus.live;
  bool get isScheduled => status == PartyRoomStatus.scheduled;
  bool get isEnded => status == PartyRoomStatus.ended;

  /// True once the host started the stream, so playback is shared and visible.
  bool get hasStarted => startedAt != null;

  /// Where the room should be right now, allowing for time since the host's
  /// last update while playing.
  Duration positionAt(DateTime now) {
    final base = Duration(milliseconds: max(0, positionMs));
    if (!playing) return base;
    final elapsed = now.difference(stateAt);
    return elapsed.isNegative ? base : base + elapsed;
  }

  PartyRoom copyWith({
    String? name,
    bool? publicRoom,
    String? hostProfileId,
    String? hostName,
    int? episode,
    int? positionMs,
    bool? playing,
    DateTime? stateAt,
    DateTime? updatedAt,
    PartyRoomStatus? status,
    int? episodeTotal,
    DateTime? startAt,
    DateTime? startedAt,
    DateTime? endedAt,
  }) => PartyRoom(
    code: code,
    name: name ?? this.name,
    publicRoom: publicRoom ?? this.publicRoom,
    hostProfileId: hostProfileId ?? this.hostProfileId,
    hostName: hostName ?? this.hostName,
    animeId: animeId,
    animeTitle: animeTitle,
    coverUrl: coverUrl,
    episode: episode ?? this.episode,
    positionMs: positionMs ?? this.positionMs,
    playing: playing ?? this.playing,
    stateAt: stateAt ?? this.stateAt,
    updatedAt: updatedAt ?? this.updatedAt,
    status: status ?? this.status,
    episodeTotal: episodeTotal ?? this.episodeTotal,
    startAt: startAt ?? this.startAt,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt ?? this.endedAt,
    createdAt: createdAt,
  );

  static PartyRoom fromRow(Map<String, dynamic> row) => PartyRoom(
    code: row['code'] as String? ?? '',
    name: row['name'] as String? ?? 'Watch party',
    publicRoom: (row['visibility'] as String? ?? 'code') == 'public',
    hostProfileId: row['host_profile_id'] as String? ?? '',
    hostName: row['host_name'] as String? ?? 'Host',
    animeId: _asInt(row['anime_id']),
    animeTitle: row['anime_title'] as String? ?? 'Anime',
    coverUrl: row['cover_url'] as String? ?? '',
    episode: max(1, _asInt(row['episode'])),
    positionMs: _asInt(row['position_ms']),
    playing: row['playing'] == true,
    stateAt: _parseDate(row['state_at']),
    updatedAt: _parseDate(row['updated_at']),
    status: PartyRoomStatus.fromWire(row['status']),
    episodeTotal: _asIntOrNull(row['episode_total']),
    startAt: _parseDateOrNull(row['start_at']),
    startedAt: _parseDateOrNull(row['started_at']),
    endedAt: _parseDateOrNull(row['ended_at']),
    createdAt: _parseDateOrNull(row['created_at']),
  );

  static int _asInt(Object? value) => switch (value) {
    final int number => number,
    final num number => number.toInt(),
    final String text => int.tryParse(text) ?? 0,
    _ => 0,
  };

  static int? _asIntOrNull(Object? value) => switch (value) {
    final int number => number,
    final num number => number.toInt(),
    final String text => int.tryParse(text),
    _ => null,
  };

  static DateTime _parseDate(Object? value) =>
      _parseDateOrNull(value) ?? DateTime.now();

  static DateTime? _parseDateOrNull(Object? value) {
    if (value is String) return DateTime.tryParse(value)?.toLocal();
    return null;
  }
}

class PartyMember {
  const PartyMember({
    required this.profileId,
    required this.name,
    required this.avatarUrl,
    required this.lastSeen,
    required this.isSelf,
    required this.isHost,
    this.role = 'guest',
    this.joinedAt,
    this.typingAt,
  });

  final String profileId;
  final String name;
  final String avatarUrl;
  final DateTime lastSeen;
  final bool isSelf;
  final bool isHost;
  final String role;
  final DateTime? joinedAt;
  final DateTime? typingAt;

  bool get isOnline =>
      DateTime.now().difference(lastSeen) < const Duration(seconds: 15);

  bool get isTyping {
    final at = typingAt;
    return at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 5);
  }
}

class PartyMessage {
  const PartyMessage({
    required this.id,
    required this.profileId,
    required this.name,
    required this.avatarUrl,
    required this.body,
    required this.createdAt,
    required this.isSelf,
    this.system = false,
  });

  final int id;
  final String profileId;
  final String name;
  final String avatarUrl;
  final String body;
  final DateTime createdAt;
  final bool isSelf;
  final bool system;
}

class PartyReaction {
  const PartyReaction({
    required this.id,
    required this.profileId,
    required this.name,
    required this.emoji,
    required this.createdAt,
  });

  final int id;
  final String profileId;
  final String name;
  final String emoji;
  final DateTime createdAt;
}

/// Everything the lobby needs in one read: public live/scheduled rooms, recent
/// public ended rooms, rooms this profile belongs to, and online viewer counts.
class PartyLobby {
  const PartyLobby({
    required this.publicLive,
    required this.publicEnded,
    required this.mine,
    required this.viewerCounts,
  });

  final List<PartyRoom> publicLive;
  final List<PartyRoom> publicEnded;
  final List<PartyRoom> mine;
  final Map<String, int> viewerCounts;

  int viewersOf(String code) => viewerCounts[code] ?? 0;
}

/// Watch party over Supabase REST and database functions.
///
/// A room is a row in `party_rooms`. Identity comes from the signed-in
/// Supabase session: every `party_*` function in
/// `supabase/watch_party_rooms.sql` checks `auth.uid()` on the server, and
/// direct table writes are revoked. Presence, chat and reactions live in
/// `party_members`, `party_messages` and `party_reactions`.
class WatchPartyService extends ChangeNotifier {
  WatchPartyService._();

  static final WatchPartyService instance = WatchPartyService._();

  static const _roomColumns =
      'code,name,visibility,host_profile_id,host_name,anime_id,anime_title,'
      'cover_url,episode,position_ms,playing,state_at,created_at,updated_at,'
      'status,start_at,started_at,ended_at,episode_total';
  static const _memberColumns =
      'room,profile_id,display_name,avatar_url,last_seen,role,joined_at,'
      'typing_at';
  static const _messageColumns =
      'id,room,profile_id,display_name,avatar_url,body,created_at,system';

  final SupabaseClient _remote = SupabaseClient();

  String _room = '';
  PartyRoom? _info;
  AppProfile? _me;
  List<PartyMember> _members = const [];
  List<PartyMessage> _messages = const [];
  List<PartyReaction> _reactions = const [];
  int _lastReactionId = 0;
  String? _error;
  bool _joining = false;
  bool _joined = false;
  bool _ended = false;
  bool _removed = false;
  String _endedRoom = '';
  String _removedRoom = '';
  bool _typing = false;
  bool _beating = false;
  bool _pollingRoom = false;
  bool _pollingChat = false;
  bool _pollingReactions = false;

  Timer? _roomTimer;
  Timer? _chatTimer;
  Timer? _heartbeatTimer;
  Timer? _reactionTimer;
  String _presenceAvatar = '';
  DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);

  bool get configured => _remote.configured;
  String get host => _remote.host;
  bool get joined => _joined;
  bool get joining => _joining;
  String get room => _room;
  PartyRoom? get info => _info;
  String? get error => _error;
  List<PartyMember> get members => _members;
  List<PartyMessage> get messages => _messages;
  List<PartyReaction> get reactions => _reactions;
  AppProfile? get me => _me;
  bool get typing => _typing;

  /// True when the host ended the room while this client was inside it.
  bool get ended => _ended;
  String get endedRoom => _endedRoom;

  /// True when the host removed this client.
  bool get removed => _removed;
  String get removedRoom => _removedRoom;

  bool get missingRoom => _ended && _info == null;

  /// The verified Supabase user id of the active profile.
  String get _selfId => supabaseAuth.userId;

  bool get isHost {
    final info = _info;
    final uid = _selfId;
    return info != null && uid.isNotEmpty && info.hostProfileId == uid;
  }

  int get onlineCount => _members.where((member) => member.isOnline).length;

  List<String> get typingNames => [
    for (final member in _members)
      if (!member.isSelf && member.isTyping) member.name,
  ];

  /// Reads the lobby in one pass: public rooms, this profile's rooms and live
  /// viewer counts for every card on screen.
  Future<PartyLobby> fetchLobby({required AppProfile profile}) async {
    if (!configured) {
      return const PartyLobby(
        publicLive: [],
        publicEnded: [],
        mine: [],
        viewerCounts: {},
      );
    }
    supabaseAuth.useProfile(profile.id);
    await supabaseAuth.ensureSession();
    final uid = _selfId;
    final liveRows = await _remote.select(
      'party_rooms',
      query: {
        'select': _roomColumns,
        'visibility': 'eq.public',
        'status': 'in.(live,scheduled)',
        'order': 'updated_at.desc',
        'limit': '24',
      },
    );
    final endedSince = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 7))
        .toIso8601String();
    final endedRows = await _remote.select(
      'party_rooms',
      query: {
        'select': _roomColumns,
        'visibility': 'eq.public',
        'status': 'eq.ended',
        'ended_at': 'gt.$endedSince',
        'order': 'ended_at.desc',
        'limit': '12',
      },
    );
    final membership = uid.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _remote.select(
            'party_members',
            query: {
              'select': 'room',
              'profile_id': 'eq.$uid',
              'order': 'last_seen.desc',
              'limit': '60',
            },
          );
    final codes = <String>{
      for (final row in membership)
        if ((row['room'] as String? ?? '').isNotEmpty) row['room'] as String,
    }.toList();
    final mineRows = codes.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _remote.select(
            'party_rooms',
            query: {
              'select': _roomColumns,
              'code': 'in.(${codes.join(',')})',
              'order': 'updated_at.desc',
              'limit': '60',
            },
          );

    final publicLive = [for (final row in liveRows) PartyRoom.fromRow(row)];
    final publicEnded = [for (final row in endedRows) PartyRoom.fromRow(row)];
    final mine = [for (final row in mineRows) PartyRoom.fromRow(row)];
    final allCodes = <String>{
      for (final room in [
        ...publicLive,
        ...publicEnded,
        ...mine.where((room) => !room.isEnded),
      ])
        room.code,
    };
    final endedCodes = <String>{
      for (final room in publicEnded) room.code,
      for (final room in mine)
        if (room.isEnded) room.code,
    };
    final counts = Map<String, int>.of(await _viewerCounts(allCodes));
    counts.addAll(await _memberCounts(endedCodes));
    return PartyLobby(
      publicLive: publicLive,
      publicEnded: publicEnded,
      mine: mine,
      viewerCounts: counts,
    );
  }

  /// Ended rooms show how many viewers took part, not how many are online now.
  Future<Map<String, int>> _memberCounts(Set<String> codes) =>
      _partyCounts(codes, onlineOnly: false);

  Future<Map<String, int>> _viewerCounts(Set<String> codes) =>
      _partyCounts(codes, onlineOnly: true);

  Future<Map<String, int>> _partyCounts(
    Set<String> codes, {
    required bool onlineOnly,
  }) async {
    if (codes.isEmpty) return <String, int>{};
    final result = await _remote.rpc('party_member_counts', {
      'p_codes': codes.toList(),
      'p_online_only': onlineOnly,
    });
    final rows = result['result'];
    final counts = <String, int>{};
    if (rows is! List) return counts;
    for (final row in rows) {
      if (row is! Map) continue;
      final code = row['room'] as String? ?? '';
      if (code.isEmpty) continue;
      counts[code] = _asInt(row['viewers']);
    }
    return counts;
  }

  /// The room this profile currently hosts (live or scheduled), if any.
  /// Checks the joined session first and then the backend so a room opened on
  /// another device is still caught before a new one is created.
  Future<PartyRoom?> fetchActiveHostedRoom({
    required AppProfile profile,
  }) async {
    if (_joined && isHost && _info != null && !_info!.isEnded) return _info;
    if (!configured) return null;
    try {
      supabaseAuth.useProfile(profile.id);
      await supabaseAuth.ensureSession();
      final uid = _selfId;
      if (uid.isEmpty) {
        throw StateError('The profile could not be authenticated.');
      }
      final rows = await _remote.select(
        'party_rooms',
        query: {
          'select': _roomColumns,
          'host_profile_id': 'eq.$uid',
          'status': 'in.(live,scheduled)',
          'order': 'updated_at.desc',
          'limit': '1',
        },
      );
      if (rows.isEmpty) return null;
      return PartyRoom.fromRow(rows.first);
    } on Object {
      throw StateError(
        'Could not check for an existing room. Try again before creating another one.',
      );
    }
  }

  /// Creates the room and joins it as the host. A future [startAt] creates a
  /// scheduled room; otherwise the room is live immediately. One profile can
  /// only hold one room: any room it already hosts is ended first.
  Future<String?> createRoom({
    required AppProfile profile,
    required AnimeMedia media,
    required String name,
    required bool publicRoom,
    int episode = 1,
    int? episodeTotal,
    DateTime? startAt,
    List<int>? avatarBytes,
  }) async {
    if (!configured) return 'Watch party needs an internet connection.';
    if (_joined) await leave();
    _joining = true;
    _error = null;
    _ended = false;
    _removed = false;
    notifyListeners();
    final title = name.trim().isEmpty ? media.title : name.trim();
    try {
      supabaseAuth.useProfile(profile.id);
      // The create RPC ends the previous room and inserts this one in a
      // single database transaction. Keep the old room intact if creation
      // fails, and serialize concurrent create requests for this profile.
      await supabaseAuth.ensureSession();
      var code = '';
      for (var attempt = 0; attempt < 6 && code.isEmpty; attempt++) {
        final candidate = _newCode();
        final result = await _remote.rpc('party_create_room', {
          'p_code': candidate,
          'p_name': title.length > 80 ? title.substring(0, 80) : title,
          'p_visibility': publicRoom ? 'public' : 'code',
          'p_anime_id': media.id,
          'p_anime_title': media.title,
          'p_cover_url': media.coverImage,
          'p_episode': max(1, episode),
          'p_episode_total': episodeTotal,
          'p_start_at': startAt?.toUtc().toIso8601String(),
          'p_display_name': profile.name,
        });
        if (result['ok'] == true) {
          code = result['code'] as String? ?? candidate;
          break;
        }
        if (result['error'] != 'taken') {
          _joining = false;
          final failure = _rpcFailure(result);
          notifyListeners();
          return failure ?? 'The room could not be created. Try again.';
        }
      }
      if (code.isEmpty) {
        _joining = false;
        notifyListeners();
        return 'Could not reserve a room code. Try again.';
      }
      _joining = false;
      return await join(room: code, profile: profile, avatarBytes: avatarBytes);
    } on Object catch (error) {
      _joining = false;
      _error = friendlyError(error);
      notifyListeners();
      return _error;
    }
  }

  Future<String?> join({
    required String room,
    required AppProfile profile,
    List<int>? avatarBytes,
  }) async {
    if (!configured) return 'Watch party needs an internet connection.';
    final code = cleanRoomCode(room);
    if (code.length < 3) return 'Enter the room code your friend shared.';
    if (_joined && _room != code && isHost) {
      return 'End your current room before joining another one.';
    }
    // Moving to another room should not leave stale presence behind.
    if (_joined && _room != code) await leave(closeRoom: false);
    _joining = true;
    _error = null;
    _ended = false;
    _removed = false;
    notifyListeners();
    try {
      supabaseAuth.useProfile(profile.id);
      var avatarUrl = profile.avatarUrl;
      if (avatarBytes != null && avatarBytes.isNotEmpty) {
        final uploaded = await _uploadAvatar(avatarBytes);
        if (uploaded != null) avatarUrl = uploaded;
      }
      final result = await _remote.rpc('party_join', {
        'p_room': code,
        'p_display_name': profile.name,
        'p_avatar_url': avatarUrl,
      });
      final failure = _rpcFailure(result);
      if (failure != null) {
        _joining = false;
        notifyListeners();
        return failure;
      }
      final rows = await _remote.select(
        'party_rooms',
        query: {'select': _roomColumns, 'code': 'eq.$code', 'limit': '1'},
      );
      if (rows.isEmpty) {
        _joining = false;
        notifyListeners();
        return 'No room with the code ${code.toUpperCase()}. '
            'Check the code and try again.';
      }
      _room = code;
      _me = profile;
      _info = PartyRoom.fromRow(rows.first);
      _presenceAvatar = avatarUrl;
      _joined = true;
      _joining = false;
      _typing = false;
      _ended = false;
      _removed = false;
      _endedRoom = '';
      _removedRoom = '';
      _reactions = const [];
      _lastReactionId = 0;
      notifyListeners();
      await _refreshChat();
      await _seedReactions();
      _startTimers();
      return null;
    } on Object catch (error) {
      _joining = false;
      _error = friendlyError(error);
      notifyListeners();
      return _error;
    }
  }

  /// Leaves the current room. A host leaving also ends the room, unless the
  /// caller explicitly keeps it open.
  Future<void> leave({bool closeRoom = true}) async {
    final code = _room;
    final me = _me;
    final wasHost = isHost;
    _cancelTimers();
    _clearLocal();
    notifyListeners();
    if (code.isEmpty || me == null) return;
    try {
      if (wasHost && closeRoom) {
        await _remote.rpc('party_end_room', {'p_room': code});
      } else {
        await _remote.rpc('party_leave', {'p_room': code});
      }
    } on Object {
      // Presence and ended rooms expire on their own if this call fails.
    }
  }

  /// Host action: end the room for everyone. The local state becomes the
  /// ended screen so the host sees the same result as every guest.
  Future<String?> endRoom() async {
    final me = _me;
    if (!_joined || me == null) return 'Join a room first.';
    final code = _room;
    try {
      final result = await _remote.rpc('party_end_room', {'p_room': code});
      final failure = _rpcFailure(result);
      if (failure != null) return failure;
      _markEnded(code);
      return null;
    } on Object catch (error) {
      final message = friendlyError(error);
      _setError(message);
      return message;
    }
  }

  /// Host action: start a room that is waiting for its host (live waiting
  /// rooms and scheduled rooms alike).
  Future<String?> goLive() async {
    final failure = await _hostAction('party_go_live', {});
    if (failure != null) return failure;
    if (_info?.hasStarted != true) {
      const message =
          'The room did not start. Run the latest '
          'supabase/watch_party_rooms.sql in Supabase, then try again.';
      _setError(message);
      return message;
    }
    return null;
  }

  Future<String?> setEpisode(int episode) =>
      _hostAction('party_set_episode', {'p_episode': episode});

  Future<String?> setVisibility({required bool publicRoom}) => _hostAction(
    'party_set_visibility',
    {'p_visibility': publicRoom ? 'public' : 'code'},
  );

  Future<String?> setStartAt(DateTime? startAt) => _hostAction(
    'party_set_start',
    {'p_start_at': startAt?.toUtc().toIso8601String()},
  );

  Future<String?> transferHost(String profileId) =>
      _hostAction('party_transfer_host', {'p_new_host_id': profileId});

  Future<String?> removeMember(String profileId) =>
      _hostAction('party_remove_member', {'p_target': profileId});

  Future<String?> _hostAction(
    String function,
    Map<String, dynamic> params,
  ) async {
    final me = _me;
    if (!_joined || me == null) return 'Join a room first.';
    try {
      final result = await _remote.rpc(function, {'p_room': _room, ...params});
      final failure = _rpcFailure(result);
      if (failure != null) return failure;
      // Refresh directly rather than through the poll timer's guard so the UI
      // always reflects the action that was just taken.
      await _refreshRoom();
      await _pollChat();
      return null;
    } on Object catch (error) {
      final message = friendlyError(error);
      _setError(message);
      return message;
    }
  }

  /// Called by the host's player: publishes position, play state and episode.
  Future<void> reportState({
    required Duration position,
    required bool playing,
    required int episode,
    bool immediate = false,
  }) async {
    final info = _info;
    if (!_joined ||
        info == null ||
        !isHost ||
        !info.isLive ||
        !info.hasStarted) {
      return;
    }
    final now = DateTime.now().toUtc();
    if (!immediate &&
        now.difference(_lastPush) < const Duration(milliseconds: 900)) {
      return;
    }
    _lastPush = now;
    _info = info.copyWith(
      positionMs: position.inMilliseconds,
      playing: playing,
      episode: episode,
      stateAt: now,
      updatedAt: now,
    );
    try {
      final result = await _remote.rpc('party_set_playback', {
        'p_room': info.code,
        'p_position_ms': position.inMilliseconds,
        'p_playing': playing,
        'p_episode': episode,
      });
      final failure = _rpcFailure(result);
      if (failure != null) {
        if (result['error'] == 'ended') _markEnded(info.code);
        if (result['error'] == 'not_host') unawaited(_pollRoom());
      }
    } on Object catch (error) {
      _setError(friendlyError(error));
    }
  }

  Future<String?> send(String text) async {
    final body = text.trim();
    if (!_joined || body.isEmpty) return null;
    final profile = _me;
    if (profile == null) return null;
    try {
      final result = await _remote.rpc('party_send_message', {
        'p_room': _room,
        'p_body': body.length > 1000 ? body.substring(0, 1000) : body,
      });
      final failure = _rpcFailure(result);
      if (failure != null) {
        _setError(failure);
        return failure;
      }
      await _pollChat();
      return null;
    } on Object catch (error) {
      final message = friendlyError(error);
      _setError(message);
      return message;
    }
  }

  /// Marks this client as typing. The flag is stored on the member row by the
  /// next heartbeat, so other viewers can show "X is typing…".
  void setTyping(bool typing) {
    if (!_joined || _typing == typing) return;
    _typing = typing;
    if (!typing) unawaited(_clearTyping());
  }

  Future<void> _clearTyping() async {
    final me = _me;
    if (!_joined || me == null) return;
    try {
      await _remote.rpc('party_heartbeat', {
        'p_room': _room,
        'p_typing': false,
        'p_clear_typing': true,
        'p_avatar_url': _avatarFor(me),
      });
    } on Object {
      // The next heartbeat will keep the member present.
    }
  }

  Future<String?> sendReaction(String emoji) async {
    final me = _me;
    if (!_joined || me == null) return 'Join a room first.';
    try {
      final result = await _remote.rpc('party_send_reaction', {
        'p_room': _room,
        'p_emoji': emoji,
      });
      final failure = _rpcFailure(result);
      if (failure != null) return failure;
      unawaited(_pollReactions());
      return null;
    } on Object catch (error) {
      final message = friendlyError(error);
      _setError(message);
      return message;
    }
  }

  void _startTimers() {
    _cancelTimers();
    _roomTimer = Timer.periodic(
      const Duration(milliseconds: 1000),
      (_) => unawaited(_pollRoom()),
    );
    _chatTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_pollChat()),
    );
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => unawaited(_beat()),
    );
    _reactionTimer = Timer.periodic(
      const Duration(milliseconds: 1000),
      (_) => unawaited(_pollReactions()),
    );
    unawaited(_beat());
  }

  void _cancelTimers() {
    _roomTimer?.cancel();
    _chatTimer?.cancel();
    _heartbeatTimer?.cancel();
    _reactionTimer?.cancel();
    _roomTimer = null;
    _chatTimer = null;
    _heartbeatTimer = null;
    _reactionTimer = null;
  }

  Future<void> _pollRoom() async {
    if (!_joined || _pollingRoom) return;
    _pollingRoom = true;
    try {
      await _refreshRoom();
    } finally {
      _pollingRoom = false;
    }
  }

  Future<void> _refreshRoom() async {
    if (!_joined) return;
    final code = _room;
    try {
      final rows = await _remote.select(
        'party_rooms',
        query: {'select': _roomColumns, 'code': 'eq.$code', 'limit': '1'},
      );
      if (!_joined || _room != code) return;
      if (rows.isEmpty) {
        _markEnded(code, keepInfo: false);
        return;
      }
      final room = PartyRoom.fromRow(rows.first);
      _info = room;
      if (room.isEnded) {
        _markEnded(room.code);
        return;
      }
      notifyListeners();
    } on Object catch (error) {
      if (friendlyError(error).contains('latest setup')) {
        _setError(friendlyError(error));
      }
      // A dropped poll is not an error worth showing; the next one catches up.
    }
  }

  Future<void> _pollChat() async {
    if (!_joined || _pollingChat) return;
    _pollingChat = true;
    try {
      final roomCode = _room;
      final since = DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 24))
          .toIso8601String();
      final memberRows = await _remote.select(
        'party_members',
        query: {
          'select': _memberColumns,
          'room': 'eq.$roomCode',
          'order': 'joined_at.asc',
        },
      );
      final messageRows = await _remote.select(
        'party_messages',
        query: {
          'select': _messageColumns,
          'room': 'eq.$roomCode',
          'created_at': 'gt.$since',
          'order': 'created_at.asc',
          'limit': '300',
        },
      );
      final selfId = _selfId;
      final hostId = _info?.hostProfileId ?? '';
      final members = <PartyMember>[
        for (final row in memberRows)
          PartyMember(
            profileId: row['profile_id'] as String? ?? '',
            name: row['display_name'] as String? ?? 'Guest',
            avatarUrl: row['avatar_url'] as String? ?? '',
            lastSeen: _parseDate(row['last_seen']),
            isSelf:
                selfId.isNotEmpty &&
                (row['profile_id'] as String? ?? '') == selfId,
            isHost:
                (row['profile_id'] as String? ?? '') == hostId ||
                row['role'] == 'host',
            role: row['role'] as String? ?? 'guest',
            joinedAt: _parseDateOrNull(row['joined_at']),
            typingAt: _parseDateOrNull(row['typing_at']),
          ),
      ];
      members.sort((a, b) {
        if (a.isHost != b.isHost) return a.isHost ? -1 : 1;
        if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      _members = members;
      _messages = [
        for (final row in messageRows)
          PartyMessage(
            id: _asInt(row['id']),
            profileId: row['profile_id'] as String? ?? '',
            name: row['display_name'] as String? ?? 'Guest',
            avatarUrl: row['avatar_url'] as String? ?? '',
            body: row['body'] as String? ?? '',
            createdAt: _parseDate(row['created_at']),
            isSelf:
                selfId.isNotEmpty &&
                (row['profile_id'] as String? ?? '') == selfId,
            system: row['system'] == true,
          ),
      ];
      _error = null;
      notifyListeners();
    } on Object catch (error) {
      final message = friendlyError(error);
      if (message.contains('latest setup')) _setError(message);
    } finally {
      _pollingChat = false;
    }
  }

  Future<void> _refreshChat() async {
    _pollingChat = false;
    await _pollChat();
  }

  Future<void> _seedReactions() async {
    try {
      final rows = await _remote.select(
        'party_reactions',
        query: {
          'select': 'id',
          'room': 'eq.$_room',
          'order': 'id.desc',
          'limit': '1',
        },
      );
      if (rows.isNotEmpty) _lastReactionId = _asInt(rows.first['id']);
    } on Object {
      // The next poll will seed itself when the first id is unknown.
    }
  }

  Future<void> _pollReactions() async {
    if (!_joined || _pollingReactions) return;
    _pollingReactions = true;
    try {
      final rows = await _remote.select(
        'party_reactions',
        query: {
          'select': 'id,room,profile_id,display_name,emoji,created_at',
          'room': 'eq.$_room',
          'id': 'gt.$_lastReactionId',
          'order': 'id.asc',
          'limit': '50',
        },
      );
      if (rows.isEmpty) return;
      final me = _me;
      final fresh = <PartyReaction>[];
      for (final row in rows) {
        final id = _asInt(row['id']);
        if (id <= _lastReactionId) continue;
        _lastReactionId = id;
        fresh.add(
          PartyReaction(
            id: id,
            profileId: row['profile_id'] as String? ?? '',
            name: row['display_name'] as String? ?? 'Guest',
            emoji: row['emoji'] as String? ?? '',
            createdAt: _parseDate(row['created_at']),
          ),
        );
      }
      if (fresh.isEmpty) return;
      final merged = [..._reactions, ...fresh];
      _reactions = merged.length > 40
          ? merged.sublist(merged.length - 40)
          : merged;
      // Keep a marker so a client that joins an old room never floats every
      // historical emoji on its first poll.
      if (me == null) _reactions = const [];
      notifyListeners();
    } on Object {
      // Reactions are decorative; a dropped poll is not worth an error banner.
    } finally {
      _pollingReactions = false;
    }
  }

  Future<void> _beat() async {
    final me = _me;
    if (!_joined || me == null || _beating) return;
    _beating = true;
    try {
      final result = await _remote.rpc('party_heartbeat', {
        'p_room': _room,
        'p_typing': _typing,
        'p_clear_typing': false,
        'p_avatar_url': _avatarFor(me),
      });
      final error = result['error'] as String?;
      if (error == 'ended') {
        _markEnded(_room);
        return;
      }
      if (error == 'removed' || error == 'missing') {
        _markRemoved(_room);
        return;
      }
      if (result['host_changed'] == true) {
        await _pollRoom();
        await _pollChat();
      }
    } on Object catch (error) {
      final message = friendlyError(error);
      if (message.contains('latest setup')) _setError(message);
    } finally {
      _beating = false;
    }
  }

  void _markEnded(String code, {bool keepInfo = true}) {
    _cancelTimers();
    _joined = false;
    _typing = false;
    _ended = true;
    _endedRoom = code;
    _removed = false;
    _members = const [];
    if (!keepInfo) _info = null;
    if (_info != null) {
      _info = _info!.copyWith(
        status: PartyRoomStatus.ended,
        endedAt: DateTime.now(),
        playing: false,
      );
    }
    notifyListeners();
  }

  void _markRemoved(String code) {
    _cancelTimers();
    _joined = false;
    _typing = false;
    _removed = true;
    _removedRoom = code;
    _ended = false;
    _members = const [];
    notifyListeners();
  }

  void _clearLocal() {
    _joined = false;
    _room = '';
    _info = null;
    _me = null;
    _presenceAvatar = '';
    _members = const [];
    _messages = const [];
    _reactions = const [];
    _lastReactionId = 0;
    _error = null;
    _ended = false;
    _removed = false;
    _endedRoom = '';
    _removedRoom = '';
    _typing = false;
  }

  void _setError(String message) {
    if (_error == message) return;
    _error = message;
    notifyListeners();
  }

  String _avatarFor(AppProfile profile) =>
      _presenceAvatar.isNotEmpty ? _presenceAvatar : profile.avatarUrl;

  Future<String?> _uploadAvatar(List<int> bytes) async {
    try {
      final session = await supabaseAuth.ensureSession();
      if (session == null) return null;
      return await _remote.uploadImage(
        'avatars',
        '${session.userId}/party.png',
        bytes,
      );
    } on Object {
      return null;
    }
  }

  static String? _rpcFailure(Map<String, dynamic> result) {
    if (result['ok'] == true) return null;
    return switch (result['error'] as String? ?? '') {
      'not_authenticated' =>
        'The app could not confirm who you are. Check the Supabase SQL '
            'files are up to date and anonymous sign-in is enabled, then try '
            'again.',
      'taken' => 'That room code is already in use. Try another code.',
      'bad_code' => 'Enter a room code made of letters and numbers.',
      'bad_anime' => 'That title could not be used to create a room.',
      'bad_body' => 'Type a message before sending.',
      'missing' => 'That room no longer exists. Ask the host for a new code.',
      'ended' => 'The host ended this party.',
      'removed' => 'You were removed from this room.',
      'not_member' => 'Join the room again to keep watching.',
      'not_host' => 'Only the host can do that.',
      'host_must_end' => 'A host leaves by ending the room.',
      'scheduled' => 'This room has not gone live yet.',
      'bad_episode' => 'Pick an episode inside this season.',
      'past' => 'Choose a start time in the future.',
      'no_member' => 'That viewer is no longer in the room.',
      'hosting_other' =>
        'That viewer already hosts another room. Ask them to end it first.',
      'self' => 'You cannot remove yourself. End the room instead.',
      'bad_visibility' => 'Choose Public or Private.',
      'bad_emoji' => 'That reaction could not be sent.',
      _ => 'The room did not accept that action. Try again.',
    };
  }

  static String cleanRoomCode(String value) {
    var text = value.trim();
    final marker = text.lastIndexOf('/');
    if (marker >= 0 && marker < text.length - 1) {
      text = text.substring(marker + 1);
    }
    text = text.split('?').first.split('#').first;
    return text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '');
  }

  static String inviteLink(String code) =>
      'animewatcher://party/${code.toUpperCase()}';

  static String _newCode() {
    const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    return List.generate(
      6,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
  }

  static DateTime _parseDate(Object? value) =>
      _parseDateOrNull(value) ?? DateTime.now();

  static DateTime? _parseDateOrNull(Object? value) {
    if (value is String) return DateTime.tryParse(value)?.toLocal();
    return null;
  }

  static int _asInt(Object? value) => switch (value) {
    final int number => number,
    final num number => number.toInt(),
    final String text => int.tryParse(text) ?? 0,
    _ => 0,
  };

  /// Turns a backend failure into a sentence for the party pages.
  static String friendlyError(Object error) {
    final text = error
        .toString()
        .replaceFirst('SupabaseException: ', '')
        .trim();
    final lower = text.toLowerCase();
    if (lower.contains('latest setup') ||
        lower.contains('pgrst202') ||
        lower.contains('pgrst204') ||
        lower.contains('42883') ||
        lower.contains('42703') ||
        lower.contains('could not find the function') ||
        lower.contains('not set up yet')) {
      return 'Watch party needs its latest database setup. Run '
          'supabase/watch_party_rooms.sql in Supabase, then try again.';
    }
    if (lower.contains('socketexception') ||
        lower.contains('timeoutexception') ||
        lower.contains('failed host lookup')) {
      return 'Could not reach the watch party server. Check your connection '
          'and try again.';
    }
    if (error is SupabaseAuthException) return text;
    if (error is! SupabaseException || text.isEmpty) {
      return 'Something went wrong with the watch party. Try again.';
    }
    return text;
  }
}

/// The one service the pages talk to.
final watchPartyService = WatchPartyService.instance;
