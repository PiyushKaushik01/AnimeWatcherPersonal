import 'package:flutter/foundation.dart';

/// Remembers the last top-level tab the viewer visited so the Details "Back"
/// button returns to where they actually came from instead of always falling
/// back to Discover.
class NavigationState extends ChangeNotifier {
  static const Set<String> sections = {
    '/',
    '/browse',
    '/my-list',
    '/manga',
    '/history',
    '/settings',
  };

  String _lastSection = '/';
  String get lastSection => _lastSection;

  void record(String path) {
    if (!sections.contains(path) || path == _lastSection) return;
    _lastSection = path;
    notifyListeners();
  }
}
