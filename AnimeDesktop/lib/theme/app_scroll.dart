import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

/// App-wide scrolling feel: mouse/trackpad drag support plus elastic
/// overscroll on desktop, matching the mobile lists.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.unknown,
  };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }
}

/// A [ScrollController] whose mouse-wheel / trackpad scrolling glides to its
/// destination instead of jumping notch by notch.
///
/// Only wheel input is animated; touch and scrollbar drags stay 1:1 with the
/// pointer. Rapid wheel events simply retarget the running animation, so the
/// motion never piles up or overshoots.
class SmoothScrollController extends ScrollController {
  SmoothScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
  });

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _SmoothScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }
}

class _SmoothScrollPosition extends ScrollPositionWithSingleContext {
  _SmoothScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  static const _wheelDuration = Duration(milliseconds: 230);
  static const _wheelCurve = Cubic(0.18, 0.72, 0.24, 1);

  @override
  void pointerScroll(double delta) {
    if (!hasPixels || delta == 0) {
      super.pointerScroll(delta);
      return;
    }
    final target = (pixels + delta)
        .clamp(minScrollExtent, maxScrollExtent)
        .toDouble();
    if ((target - pixels).abs() < 0.5) {
      super.pointerScroll(delta);
      return;
    }
    // A wheel gesture ends any drag/ballistic motion and glides to the new
    // offset. Calling animateTo replaces the previous driven activity.
    unawaited(
      animateTo(target, duration: _wheelDuration, curve: _wheelCurve),
    );
  }
}
