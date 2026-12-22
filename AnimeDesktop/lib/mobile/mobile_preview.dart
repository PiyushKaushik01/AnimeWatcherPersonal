import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/fullscreen_state.dart';
import '../theme/app_theme.dart';

enum MobilePreviewDevice {
  phone('Phone', Size(412, 915), 40, 24, 34),
  tablet('Tablet', Size(1280, 800), 22, 18, 26);

  const MobilePreviewDevice(
    this.label,
    this.size,
    this.safeTop,
    this.safeBottom,
    this.radius,
  );

  final String label;
  final Size size;
  final double safeTop;
  final double safeBottom;
  final double radius;
}

/// Windows-only, debug-only shell around the mobile presentation.
///
/// It draws the Android viewport inside a device-sized logical box so the
/// router, MediaQuery, safe areas and breakpoints behave exactly as they do on
/// a phone or tablet. The app underneath still uses the real services and the
/// real player; only its presentation is mobile.
class MobilePreviewFrame extends StatefulWidget {
  const MobilePreviewFrame({required this.child, super.key});

  final Widget child;

  @override
  State<MobilePreviewFrame> createState() => _MobilePreviewFrameState();
}

class _MobilePreviewFrameState extends State<MobilePreviewFrame> {
  MobilePreviewDevice _device = MobilePreviewDevice.phone;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maximizeWindow();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      _setDevice(MobilePreviewDevice.phone);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.f3) {
      _setDevice(MobilePreviewDevice.tablet);
      return true;
    }
    return false;
  }

  void _setDevice(MobilePreviewDevice device) {
    if (_device == device) return;
    setState(() => _device = device);
  }

  void _maximizeWindow() {
    if (!Platform.isWindows) return;
    try {
      final user32 = ffi.DynamicLibrary.open('user32.dll');
      final findWindow = user32.lookupFunction<
          ffi.IntPtr Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>),
          int Function(ffi.Pointer<Utf16>, ffi.Pointer<Utf16>)>('FindWindowW');
      final showWindow = user32.lookupFunction<
          ffi.Int32 Function(ffi.IntPtr, ffi.Int32),
          int Function(int, int)>('ShowWindow');
      final className = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
      final title = 'ANIME'.toNativeUtf16();
      try {
        final hwnd = findWindow(className, title);
        if (hwnd != 0) showWindow(hwnd, 3); // SW_MAXIMIZE
      } finally {
        calloc.free(className);
        calloc.free(title);
      }
    } on Object {
      // Preview still works in the normal window when the win32 call is not
      // available (for example under a test runner).
    }
  }

  @override
  Widget build(BuildContext context) {
    const p = AnimePalette.dark;

    final screen = MediaQuery.sizeOf(context);
    final compactPanel = screen.width < 760;

    return Scaffold(
      backgroundColor: const Color(0xFF121317),
      body: Row(
        children: [
          Expanded(
            child: ColoredBox(
              color: const Color(0xFF181A20),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Center(
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: _DeviceViewport(
                          device: _device,
                          child: widget.child,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Container(
            width: compactPanel ? 116 : 142,
            decoration: BoxDecoration(
              color: p.surface1,
              border: Border(
                left: BorderSide(color: p.borderStrong),
              ),
            ),
            padding: EdgeInsets.fromLTRB(
              compactPanel ? 10 : 14,
              18,
              compactPanel ? 10 : 14,
              16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: p.accent,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: p.accent.withValues(alpha: 0.5),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'MOBILE PREVIEW',
                        style: TextStyle(
                          color: p.text,
                          fontSize: compactPanel ? 9 : 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  'Debug-only Windows view of the Android layout.',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 10.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'DEVICE',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 9),
                for (final device in MobilePreviewDevice.values) ...[
                  _DeviceButton(
                    device: device,
                    selected: device == _device,
                    compact: compactPanel,
                    onTap: () => _setDevice(device),
                  ),
                  const SizedBox(height: 8),
                ],
                const SizedBox(height: 8),
                Divider(color: p.border, height: 20),
                Text(
                  '${_device.size.width.round()} × ${_device.size.height.round()} dp',
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _device == MobilePreviewDevice.phone
                      ? 'Compact layout · bottom bar'
                      : 'Tablet layout · navigation rail',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 10.5,
                    height: 1.4,
                  ),
                ),
                const Spacer(),
                if (!compactPanel) ...[
                  Text(
                    'F2  Phone\nF3  Tablet',
                    style: TextStyle(
                      color: p.textMuted,
                      fontSize: 10.5,
                      height: 1.7,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(
                  'Same routes, services and player as Android. Release desktop builds never show this frame.',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 10,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceButton extends StatelessWidget {
  const _DeviceButton({
    required this.device,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final MobilePreviewDevice device;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.animePalette;
    return Material(
      color: selected ? p.accentSoft : p.surface2,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 48,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? p.accent.withValues(alpha: 0.55)
                  : p.borderStrong,
            ),
          ),
          child: Row(
            children: [
              Icon(
                device == MobilePreviewDevice.phone
                    ? Icons.smartphone_rounded
                    : Icons.tablet_android_rounded,
                size: 17,
                color: selected ? p.accent : p.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  device.label,
                  maxLines: 1,
                  style: TextStyle(
                    color: selected ? p.accent : p.textSecondary,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeviceViewport extends StatelessWidget {
  const _DeviceViewport({required this.device, required this.child});

  final MobilePreviewDevice device;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final outer = MediaQuery.of(context);
    final size = device.size;
    return ValueListenableBuilder<bool>(
      valueListenable: appFullscreen,
      builder: (context, fullscreen, _) {
        final top = fullscreen ? 0.0 : device.safeTop;
        final bottom = fullscreen ? 0.0 : device.safeBottom;
        final data = outer.copyWith(
          size: size,
          padding: EdgeInsets.only(top: top, bottom: bottom),
          viewPadding: EdgeInsets.only(top: top, bottom: bottom),
          viewInsets: EdgeInsets.zero,
          systemGestureInsets: EdgeInsets.only(bottom: bottom),
          displayFeatures: const [],
          devicePixelRatio: 2.0,
        );
        return Container(
          width: size.width + 14,
          height: size.height + 14,
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: const Color(0xFF090A0C),
            borderRadius: BorderRadius.circular(device.radius + 8),
            border: Border.all(color: const Color(0x26FFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 46,
                offset: Offset(0, 18),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(device.radius),
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: MediaQuery(
                data: data,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: outer.platformBrightness == Brightness.dark
                          ? Colors.black
                          : const Color(0xFFEAF0FA),
                      child: child,
                    ),
                    if (!fullscreen)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: _SimulatedSystemBars(
                            device: device,
                            palette: context.animePalette,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Android draws the system status and gesture bars over an edge-to-edge app.
/// The preview has no Android system UI, so draw the same safe-area guides on
/// top of the viewport; the app itself only reacts to the MediaQuery padding.
class _SimulatedSystemBars extends StatelessWidget {
  const _SimulatedSystemBars({required this.device, required this.palette});

  final MobilePreviewDevice device;
  final AnimePalette palette;

  @override
  Widget build(BuildContext context) {
    final phone = device == MobilePreviewDevice.phone;
    final light = Theme.of(context).brightness == Brightness.dark;
    final foreground = light ? Colors.white : const Color(0xFF19263D);
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: device.safeTop,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              phone ? 22 : 18,
              phone ? 11 : 5,
              phone ? 20 : 18,
              0,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '9:41',
                  style: TextStyle(
                    color: foreground,
                    fontSize: phone ? 13 : 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.1,
                    shadows: light
                        ? const [Shadow(blurRadius: 8, color: Colors.black)]
                        : null,
                  ),
                ),
                const Spacer(),
                Icon(
                  Icons.signal_cellular_alt_rounded,
                  size: 14,
                  color: foreground,
                ),
                const SizedBox(width: 4),
                Icon(Icons.wifi_rounded, size: 14, color: foreground),
                const SizedBox(width: 4),
                Icon(Icons.battery_full_rounded, size: 15, color: foreground),
              ],
            ),
          ),
        ),
        if (phone)
          Positioned(
            top: 9,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 13,
                height: 13,
                decoration: const BoxDecoration(
                  color: Colors.black,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        Positioned(
          bottom: phone ? 8 : 5,
          left: 0,
          right: 0,
          child: Center(
            child: Container(
              width: phone ? 112 : 126,
              height: 4,
              decoration: BoxDecoration(
                color: foreground.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
