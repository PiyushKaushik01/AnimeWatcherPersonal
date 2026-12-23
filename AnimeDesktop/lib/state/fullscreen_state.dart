import 'package:flutter/foundation.dart';

/// True while a player holds the window in native fullscreen.
///
/// The app shell watches this so the sidebar steps out of the way and the
/// video can use the whole window in the regular player.
final ValueNotifier<bool> appFullscreen = ValueNotifier<bool>(false);
