import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/profile.dart';

class PartyMember {
  const PartyMember({
    required this.profileId,
    required this.name,
    required this.avatarUrl,
    required this.lastSeen,
    required this.isSelf,
  });

  final String profileId;
  final String name;
  final String avatarUrl;
  final DateTime lastSeen;
  final bool isSelf;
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
  });

  final int id;
  final String profileId;
  final String name;
  final String avatarUrl;
  final String body;
  final DateTime createdAt;
  final bool isSelf;
}

/// Watch party over Supabase REST: a presence table with heartbeats and a chat
/// table whose rows are deleted 24 hours after they are written.
///
/// Polling is deliberate. It needs no realtime client dependency, it survives
/// dropped connections, and a 2 second cadence is plenty for chat.
class WatchPartyService extends ChangeNotifier {
  WatchPartyService._();

  static final WatchPartyService instance = WatchPartyService._();

  String _baseUrl = '';
  String _anonKey = '';
  String _room = '';
  AppProfile? _me;
  List<PartyMember> _members = const [];
  List<PartyMessage> _messages = const [];
  String? _error;
  bool _joining = false;
  bool _joined = false;
  Timer? _poll;
  Timer? _heartbeat;
  String _presenceAvatar = '';

  bool get configured => _baseUrl.isNotEmpty && _anonKey.isNotEmpty;
  bool get joined => _joined;
  bool get joining => _joining;
  String get room => _room;
  String? get error => _error;
  List<PartyMember> get members => _members;
  List<PartyMessage> get messages => _messages;
  AppProfile? get me => _me;

  void configure({required String url, required String key}) {
    _baseUrl = _cleanUrl(url);
    _anonKey = key.trim();
    notifyListeners();
  }

  Future<String?> join({
    required String room,
    required AppProfile profile,
    List<int>? avatarBytes,
  }) async {
    if (!configured) return 'Watch party is not configured yet.';
    final code = _cleanRoom(room);
    if (code.isEmpty) return 'Enter a room code first.';
    _joining = true;
    _error = null;
    notifyListeners();
    try {
      var avatarUrl = profile.avatarUrl;
      if (avatarBytes != null && avatarBytes.isNotEmpty) {
        final uploaded = await _uploadAvatar(code, profile.id, avatarBytes);
        if (uploaded != null) avatarUrl = uploaded;
      }
      _room = code;
      _me = profile;
      _presenceAvatar = avatarUrl;
      await _upsertMember(code, profile, avatarUrl);
      _joined = true;
      _joining = false;
      notifyListeners();
      await _refresh();
      _poll?.cancel();
      _heartbeat?.cancel();
      _poll = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => _refresh(),
      );
      _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) => _beat());
      return null;
    } on Object catch (error) {
      _joining = false;
      _joined = false;
      _error = _friendly(error);
      notifyListeners();
      return _error;
    }
  }

  Future<void> leave() async {
    _poll?.cancel();
    _heartbeat?.cancel();
    _poll = null;
    _heartbeat = null;
    final roomCode = _room;
    final profile = _me;
    _joined = false;
    _room = '';
    _presenceAvatar = '';
    _members = const [];
    _messages = const [];
    _error = null;
    notifyListeners();
    if (roomCode.isNotEmpty && profile != null) {
      try {
        await _delete(
          'party_members',
          'room=eq.${Uri.encodeComponent(roomCode)}'
              '&profile_id=eq.${Uri.encodeComponent(profile.id)}',
        );
      } on Object {
        // Leaving locally is enough; stale presence expires by heartbeat.
      }
    }
  }

  Future<String?> send(String text) async {
    final body = text.trim();
    if (!_joined || body.isEmpty) return null;
    final profile = _me;
    if (profile == null) return null;
    try {
      await _post('party_messages', {
        'room': _room,
        'profile_id': profile.id,
        'display_name': profile.name,
        'avatar_url': _avatarFor(profile),
        'body': body.length > 1000 ? body.substring(0, 1000) : body,
      }, prefer: 'return=minimal');
      await _refresh();
      return null;
    } on Object catch (error) {
      final message = _friendly(error);
      _error = message;
      notifyListeners();
      return message;
    }
  }

  Future<void> _refresh() async {
    if (!_joined) return;
    try {
      final roomCode = _room;
      final since = DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 24))
          .toIso8601String();
      final memberRows = await _get('party_members', {
        'select': '*',
        'room': 'eq.$roomCode',
        'order': 'last_seen.desc',
      });
      final messageRows = await _get('party_messages', {
        'select': '*',
        'room': 'eq.$roomCode',
        'created_at': 'gt.$since',
        'order': 'created_at.asc',
        'limit': '300',
      });
      final now = DateTime.now().toUtc();
      final me = _me;
      _members = [
        for (final row in memberRows)
          if (row is Map<String, dynamic> &&
              _seenRecently(row['last_seen'], now))
            PartyMember(
              profileId: row['profile_id'] as String? ?? '',
              name: row['display_name'] as String? ?? 'Guest',
              avatarUrl: row['avatar_url'] as String? ?? '',
              lastSeen: _parseDate(row['last_seen']),
              isSelf:
                  me != null && (row['profile_id'] as String? ?? '') == me.id,
            ),
      ];
      _messages = [
        for (final row in messageRows)
          if (row is Map<String, dynamic>)
            PartyMessage(
              id: _asInt(row['id']),
              profileId: row['profile_id'] as String? ?? '',
              name: row['display_name'] as String? ?? 'Guest',
              avatarUrl: row['avatar_url'] as String? ?? '',
              body: row['body'] as String? ?? '',
              createdAt: _parseDate(row['created_at']),
              isSelf:
                  me != null && (row['profile_id'] as String? ?? '') == me.id,
            ),
      ];
      _error = null;
      notifyListeners();
    } on Object catch (error) {
      _error = _friendly(error);
      notifyListeners();
    }
  }

  Future<void> _beat() async {
    final me = _me;
    if (!_joined || me == null) return;
    try {
      await _upsertMember(_room, me, _avatarFor(me));
    } on Object {
      // The next poll reports a persistent problem.
    }
  }

  Future<void> _upsertMember(
    String roomCode,
    AppProfile profile,
    String avatarUrl,
  ) => _post(
    'party_members',
    {
      'room': roomCode,
      'profile_id': profile.id,
      'display_name': profile.name,
      'avatar_url': avatarUrl,
      'last_seen': DateTime.now().toUtc().toIso8601String(),
    },
    query: {'on_conflict': 'room,profile_id'},
    prefer: 'resolution=merge-duplicates,return=minimal',
  );

  String _avatarFor(AppProfile profile) =>
      _presenceAvatar.isNotEmpty ? _presenceAvatar : profile.avatarUrl;

  Future<String?> _uploadAvatar(
    String roomCode,
    String profileId,
    List<int> bytes,
  ) async {
    try {
      final path = '$roomCode/$profileId.png';
      final uri = Uri.parse(
        '$_baseUrl/storage/v1/object/avatars/${Uri.encodeComponent(roomCode)}'
        '/${Uri.encodeComponent(profileId)}.png',
      );
      final request = await _client.putUrl(uri);
      request.headers
        ..set('apikey', _anonKey)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $_anonKey')
        ..set('x-upsert', 'true')
        ..contentType = ContentType('image', 'png');
      request.add(bytes);
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      return '$_baseUrl/storage/v1/object/public/avatars/$path';
    } on Object {
      return null;
    }
  }

  Future<List<dynamic>> _get(String table, Map<String, String> query) async {
    final uri = _uri(table, query);
    final request = await _client.getUrl(uri);
    _headers(request);
    final response = await request.close().timeout(const Duration(seconds: 15));
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _httpError(response.statusCode, text);
    }
    final decoded = jsonDecode(text);
    return decoded is List<dynamic> ? decoded : const [];
  }

  Future<void> _post(
    String table,
    Object body, {
    Map<String, String>? query,
    String? prefer,
  }) async {
    final request = await _client.postUrl(_uri(table, query));
    _headers(request, prefer: prefer);
    request.write(jsonEncode(body));
    final response = await request.close().timeout(const Duration(seconds: 15));
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _httpError(response.statusCode, text);
    }
  }

  Future<void> _delete(String table, String query) async {
    final request = await _client.deleteUrl(
      Uri.parse('$_baseUrl/rest/v1/$table?$query'),
    );
    _headers(request);
    final response = await request.close().timeout(const Duration(seconds: 12));
    await response.drain<void>();
  }

  void _headers(HttpClientRequest request, {String? prefer}) {
    request.headers
      ..set('apikey', _anonKey)
      ..set(HttpHeaders.authorizationHeader, 'Bearer $_anonKey')
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..contentType = ContentType.json;
    if (prefer != null) request.headers.set('Prefer', prefer);
  }

  Uri _uri(String table, [Map<String, String>? query]) {
    final uri = Uri.parse('$_baseUrl/rest/v1/$table');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  static String _cleanUrl(String value) {
    var url = value.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  static String _cleanRoom(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '');

  static bool _seenRecently(Object? value, DateTime now) {
    final seen = _parseDate(value);
    return now.difference(seen) < const Duration(seconds: 45);
  }

  static DateTime _parseDate(Object? value) {
    if (value is String) {
      return DateTime.tryParse(value)?.toLocal() ?? DateTime.now();
    }
    return DateTime.now();
  }

  static int _asInt(Object? value) => switch (value) {
    final int number => number,
    final num number => number.toInt(),
    final String text => int.tryParse(text) ?? 0,
    _ => 0,
  };

  static Exception _httpError(int status, String body) {
    final hint = switch (status) {
      401 || 403 =>
        'Supabase rejected the key. Check the anon key and the table policies.',
      404 => 'The party tables are missing. Run the setup SQL in Supabase.',
      _ => '',
    };
    final detail = body.trim();
    final short = detail.length > 160 ? '${detail.substring(0, 160)}…' : detail;
    return Exception(
      'Supabase HTTP $status${hint.isEmpty ? '' : ' · $hint'}'
      '${short.isEmpty ? '' : ' · $short'}',
    );
  }

  static String _friendly(Object error) =>
      error.toString().replaceFirst('Exception: ', '');

  @override
  void dispose() {
    _poll?.cancel();
    _heartbeat?.cancel();
    _client.close(force: true);
    super.dispose();
  }
}

final watchPartyService = WatchPartyService.instance;
