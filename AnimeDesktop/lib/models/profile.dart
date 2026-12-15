enum ProfileKind { local, anilist }

/// A person using this install. Profiles are local records: the app stores a
/// display name and an avatar file, nothing is verified.
class AppProfile {
  const AppProfile({
    required this.id,
    required this.name,
    this.kind = ProfileKind.local,
    this.avatarPath = '',
    this.avatarUrl = '',
    this.anilistUserId,
  });

  final String id;
  final String name;
  final ProfileKind kind;

  /// Absolute path to a local avatar copy inside the app data folder.
  final String avatarPath;

  /// Remote avatar (the AniList account's own picture).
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

  String get label => isAniList ? 'AniList · @$name' : 'Local profile';

  AppProfile copyWith({
    String? name,
    String? avatarPath,
    String? avatarUrl,
    int? anilistUserId,
  }) => AppProfile(
    id: id,
    name: name ?? this.name,
    kind: kind,
    avatarPath: avatarPath ?? this.avatarPath,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    anilistUserId: anilistUserId ?? this.anilistUserId,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'avatarPath': avatarPath,
    'avatarUrl': avatarUrl,
    if (anilistUserId != null) 'anilistUserId': anilistUserId,
  };

  factory AppProfile.fromJson(Map<String, dynamic> json) => AppProfile(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? 'Profile',
    kind: json['kind'] == 'anilist' ? ProfileKind.anilist : ProfileKind.local,
    avatarPath: json['avatarPath'] as String? ?? '',
    avatarUrl: json['avatarUrl'] as String? ?? '',
    anilistUserId: json['anilistUserId'] as int?,
  );
}
