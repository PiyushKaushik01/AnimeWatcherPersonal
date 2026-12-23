import 'package:flutter/foundation.dart';

import '../models/anime_media.dart';
import '../services/anilist_service.dart';

/// Single owner of the connected account's anime list. Preloaded once at
/// startup so My List, Continue watching and the editor share one cached copy
/// instead of every page firing its own `fetchUserList` request.
class UserLibrary extends ChangeNotifier {
  List<AnimeMedia> _entries = const [];
  Map<int, AnimeMedia> _byId = const {};
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  Future<void>? _inflight;

  List<AnimeMedia> get entries => _entries;
  bool get loading => _loading;
  bool get loaded => _loaded;
  String? get error => _error;

  AnimeMedia? entryFor(int id) => _byId[id];
  bool isOnList(int id) => _byId.containsKey(id);

  List<AnimeMedia> get watching => [
    for (final item in _entries)
      if (item.listStatus == 'CURRENT' || item.listStatus == 'REPEATING') item,
  ];

  /// Loads the list (deduped). Safe to call from any page build.
  Future<void> ensureLoaded({bool force = false}) {
    if (!force && _loaded) return Future<void>.value();
    final existing = _inflight;
    if (existing != null) return existing;
    final future = _load();
    _inflight = future;
    return future;
  }

  Future<void> reload() {
    final existing = _inflight;
    if (existing != null) return existing;
    final future = _load(fresh: true);
    _inflight = future;
    return future;
  }

  Future<void> _load({bool fresh = false}) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final items = await aniListService.fetchUserList(fresh: fresh);
      _entries = List.unmodifiable(items);
      _byId = {for (final item in items) item.id: item};
      _loaded = true;
      _error = null;
    } on Object catch (error) {
      _error = error.toString();
    } finally {
      _loading = false;
      _inflight = null;
      notifyListeners();
    }
  }

  /// Optimistically folds a saved entry back into the cache so `+1 EP` and the
  /// editor reflect instantly without a full refetch.
  void applyLocalEntry(
    int id, {
    required String status,
    required int progress,
    double? score,
    AnimeMedia? media,
  }) {
    final current = _byId[id] ?? (media?.id == id ? media : null);
    if (current == null) return;
    final updated = current.copyWith(
      listStatus: status,
      listProgress: progress,
      listScore: score ?? current.listScore,
      listUpdatedAt: DateTime.now(),
    );
    final exists = _byId.containsKey(id);
    _entries = List.unmodifiable([
      if (exists)
        for (final item in _entries)
          if (item.id == id) updated else item
      else ...[updated, ..._entries],
    ]);
    _byId = {..._byId, id: updated};
    notifyListeners();
  }

  void clear() {
    _entries = const [];
    _byId = const {};
    _loaded = false;
    _error = null;
    notifyListeners();
  }
}
