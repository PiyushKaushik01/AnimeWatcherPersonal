enum ProfileKind { local, anilist }

/// A person using the app. Profiles are the same on every install: a local
/// account is identified by its username and mirrored to the app's backend so
/// another PC can pick the name and picture up again.
class AppProfile {
  const AppProfile({
    required this.id,
    required this.name,
    this.username = '',
    this.kind = ProfileKind.local,
    this.avatarPath = '',
    this.avatarUrl = '',
    this.anilistUserId,
  });

  /// Stable id: `u:<username>` for a local account, `a:<anilist id>` for an
  /// AniList account.
  final String id;
  final String name;

  /// Backend key for the account. Empty on profiles created before accounts
  /// were mirrored.
  final String username;
  final ProfileKind kind;

  /// Absolute path to a local avatar copy inside the app data folder.
  final String avatarPath;

  /// Remote avatar (the account's own picture, or the uploaded copy).
  final String avatarUrl;
  final int? anilistUserId;

  bool get isAniList => kind == ProfileKind.anilist;

  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    String first(String value) {
      final runes = value.runes.toList();
      return runes.isEmpty ? '' : String.fromCharCodes(runes.take(1));
    }

    if (parts.length == 1) return first(parts.first).toUpperCase();
    return (first(parts.first) + first(parts.last)).toUpperCase();
  }

  String get label {
    if (isAniList) return 'AniList · @$name';
    return username.isEmpty ? 'Local account' : 'Local · @$username';
  }

  AppProfile copyWith({
    String? id,
    String? name,
    String? username,
    ProfileKind? kind,
    String? avatarPath,
    String? avatarUrl,
    int? anilistUserId,
  }) => AppProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    username: username ?? this.username,
    kind: kind ?? this.kind,
    avatarPath: avatarPath ?? this.avatarPath,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    anilistUserId: anilistUserId ?? this.anilistUserId,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'username': username,
    'kind': kind.name,
    'avatarPath': avatarPath,
    'avatarUrl': avatarUrl,
    if (anilistUserId != null) 'anilistUserId': anilistUserId,
  };

  factory AppProfile.fromJson(Map<String, dynamic> json) => AppProfile(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? 'Profile',
    username: json['username'] as String? ?? '',
    kind: json['kind'] == 'anilist' ? ProfileKind.anilist : ProfileKind.local,
    avatarPath: json['avatarPath'] as String? ?? '',
    avatarUrl: json['avatarUrl'] as String? ?? '',
    anilistUserId: json['anilistUserId'] as int?,
  );
}
