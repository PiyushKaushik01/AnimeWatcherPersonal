import 'dart:io';

import 'package:flutter/foundation.dart';

/// Layout classes used by the mobile presentation.
enum MobileBreakpoint { compact, medium, expanded }

/// One place that decides whether the app should present the touch-first UI.
///
/// * On Android the mobile UI is always on.
/// * On Windows the untouched desktop UI is the default. A debug build can opt
///   into the same mobile routes and widgets with
///   `--dart-define=MOBILE_PREVIEW=true`; see [MobilePreviewFrame].
/// * Release desktop builds can never enable the preview.
abstract final class MobileUi {
  static const bool _previewFlag = bool.fromEnvironment('MOBILE_PREVIEW');

  /// Actually running on Android (platform services, file paths and WebView
  /// differ from the Windows preview).
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  /// Debug-only Windows rendering of the mobile presentation.
  static bool get previewEnabled =>
      kDebugMode && _previewFlag && !isAndroid && Platform.isWindows;

  /// Mobile presentation is active (real Android or the Windows preview).
  static bool get enabled => isAndroid || previewEnabled;

  static MobileBreakpoint breakpointFor(double width) {
    if (width < 600) return MobileBreakpoint.compact;
    if (width <= 1000) return MobileBreakpoint.medium;
    return MobileBreakpoint.expanded;
  }

  static bool compact(double width) => width < 600;

  /// Tablet navigation rail. Widths from 600dp are treated as tablet; regular
  /// Android tablets return 800dp+ in landscape once density is accounted for.
  static bool useRail(double width) => width >= 600;

  /// Two-pane detail layouts begin at 840dp, where a 140dp poster and a full
  /// description can sit beside each other without cramped text.
  static bool twoPane(double width) => width >= 840;
}
