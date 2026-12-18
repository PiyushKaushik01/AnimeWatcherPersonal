import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Native window fullscreen for the Windows desktop player.
///
/// Flutter does not expose its window handle, so this finds the top-level
/// window owned by the current process, saves its frame, and swaps the frame
/// for the monitor's full rect. Every call is best-effort: when Windows says
/// no, the player falls back to its in-app theatre layout.
class WindowFullscreen {
  WindowFullscreen._();

  static _Win32? _api;
  static bool _active = false;
  static int _handle = 0;
  static int _style = 0;
  static int _left = 0;
  static int _top = 0;
  static int _right = 0;
  static int _bottom = 0;

  static bool get active => _active;

  /// Expands the app window over the current monitor. Returns false when the
  /// window could not be found or resized.
  static bool enter() {
    if (_active) return true;
    if (!Platform.isWindows) return false;
    final api = _api ??= _Win32();
    final hwnd = _findWindow(api);
    if (hwnd == 0) return false;

    final style = api.getWindowLongPtr(hwnd, _gwlStyle);
    final rect = calloc<_Rect>();
    final info = calloc<_MonitorInfo>();
    try {
      api.getWindowRect(hwnd, rect);
      info.ref.cbSize = sizeOf<_MonitorInfo>();
      final monitor = api.monitorFromWindow(hwnd, _monitorDefaultToNearest);
      var left = 0;
      var top = 0;
      var width = 0;
      var height = 0;
      if (api.getMonitorInfo(monitor, info) != 0) {
        left = info.ref.rcMonitor.left;
        top = info.ref.rcMonitor.top;
        width = info.ref.rcMonitor.right - info.ref.rcMonitor.left;
        height = info.ref.rcMonitor.bottom - info.ref.rcMonitor.top;
      }
      if (width <= 0 || height <= 0) {
        left = 0;
        top = 0;
        width = api.getSystemMetrics(_smCxScreen);
        height = api.getSystemMetrics(_smCyScreen);
      }
      if (width <= 0 || height <= 0) return false;

      _handle = hwnd;
      _style = style;
      _left = rect.ref.left;
      _top = rect.ref.top;
      _right = rect.ref.right;
      _bottom = rect.ref.bottom;

      api.setWindowLongPtr(
        hwnd,
        _gwlStyle,
        (style & ~_wsOverlappedWindow) | _wsPopup | _wsVisible,
      );
      api.setWindowPos(
        hwnd,
        0,
        left,
        top,
        width,
        height,
        _swpFrameChanged | _swpShowWindow | _swpNoOwnerZOrder,
      );
      _active = true;
      return true;
    } on Object {
      return false;
    } finally {
      calloc.free(rect);
      calloc.free(info);
    }
  }

  /// Restores the frame saved by [enter].
  static bool exit() {
    if (!_active) return true;
    final api = _api;
    final hwnd = _handle;
    final style = _style;
    final left = _left;
    final top = _top;
    final width = _right - _left;
    final height = _bottom - _top;
    _active = false;
    _handle = 0;
    if (api == null || hwnd == 0) return false;
    try {
      api.setWindowLongPtr(hwnd, _gwlStyle, style);
      api.setWindowPos(
        hwnd,
        0,
        left,
        top,
        width,
        height,
        _swpFrameChanged | _swpNoZOrder | _swpNoOwnerZOrder,
      );
      return true;
    } on Object {
      return false;
    }
  }

  static int _findWindow(_Win32 api) {
    var found = 0;
    var fallback = 0;
    final pid = calloc<Uint32>();
    final buffer = calloc<Uint16>(256);
    final className = buffer.cast<Utf16>();
    try {
      pid.value = api.getCurrentProcessId();
      final callback = NativeCallable<_EnumWindowsProc>.isolateLocal((
        int hwnd,
        int lParam,
      ) {
        final owner = calloc<Uint32>();
        api.getWindowThreadProcessId(hwnd, owner);
        final sameProcess = owner.value == pid.value;
        calloc.free(owner);
        if (!sameProcess || api.isWindowVisible(hwnd) == 0) return 1;
        if (fallback == 0) fallback = hwnd;
        final length = api.getClassName(hwnd, className, 256);
        if (length > 0 && className.toDartString() == _windowClass) {
          found = hwnd;
          return 0;
        }
        return 1;
      }, exceptionalReturn: 0);
      api.enumWindows(callback.nativeFunction, 0);
      callback.close();
    } on Object {
      // Fall through to the fallback window below.
    } finally {
      calloc.free(pid);
      calloc.free(buffer);
    }
    return found != 0 ? found : fallback;
  }
}

const int _gwlStyle = -16;
const int _wsOverlappedWindow = 0x00CF0000;
const int _wsPopup = 0x80000000;
const int _wsVisible = 0x10000000;
const int _swpNoZOrder = 0x0004;
const int _swpFrameChanged = 0x0020;
const int _swpShowWindow = 0x0040;
const int _swpNoOwnerZOrder = 0x0200;
const int _monitorDefaultToNearest = 0x00000002;
const int _smCxScreen = 0;
const int _smCyScreen = 1;
const String _windowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';

typedef _EnumWindowsProc = Int32 Function(IntPtr hwnd, IntPtr lParam);
typedef _EnumWindowsNative =
    Int32 Function(
      Pointer<NativeFunction<_EnumWindowsProc>> callback,
      IntPtr lParam,
    );
typedef _EnumWindowsDart =
    int Function(
      Pointer<NativeFunction<_EnumWindowsProc>> callback,
      int lParam,
    );
typedef _GetWindowThreadProcessIdNative =
    Uint32 Function(IntPtr hwnd, Pointer<Uint32> processId);
typedef _GetWindowThreadProcessIdDart =
    int Function(int hwnd, Pointer<Uint32> processId);
typedef _IsWindowVisibleNative = Int32 Function(IntPtr hwnd);
typedef _IsWindowVisibleDart = int Function(int hwnd);
typedef _GetClassNameNative =
    Int32 Function(IntPtr hwnd, Pointer<Utf16> name, Int32 max);
typedef _GetClassNameDart =
    int Function(int hwnd, Pointer<Utf16> name, int max);
typedef _GetWindowLongPtrNative = IntPtr Function(IntPtr hwnd, Int32 index);
typedef _GetWindowLongPtrDart = int Function(int hwnd, int index);
typedef _SetWindowLongPtrNative =
    IntPtr Function(IntPtr hwnd, Int32 index, IntPtr value);
typedef _SetWindowLongPtrDart = int Function(int hwnd, int index, int value);
typedef _SetWindowPosNative =
    Int32 Function(
      IntPtr hwnd,
      IntPtr insertAfter,
      Int32 x,
      Int32 y,
      Int32 width,
      Int32 height,
      Uint32 flags,
    );
typedef _SetWindowPosDart =
    int Function(
      int hwnd,
      int insertAfter,
      int x,
      int y,
      int width,
      int height,
      int flags,
    );
typedef _GetWindowRectNative = Int32 Function(IntPtr hwnd, Pointer<_Rect> rect);
typedef _GetWindowRectDart = int Function(int hwnd, Pointer<_Rect> rect);
typedef _MonitorFromWindowNative = IntPtr Function(IntPtr hwnd, Uint32 flags);
typedef _MonitorFromWindowDart = int Function(int hwnd, int flags);
typedef _GetMonitorInfoNative =
    Int32 Function(IntPtr monitor, Pointer<_MonitorInfo> info);
typedef _GetMonitorInfoDart =
    int Function(int monitor, Pointer<_MonitorInfo> info);
typedef _GetSystemMetricsNative = Int32 Function(Int32 index);
typedef _GetSystemMetricsDart = int Function(int index);
typedef _GetCurrentProcessIdNative = Uint32 Function();
typedef _GetCurrentProcessIdDart = int Function();

final class _Rect extends Struct {
  @Int32()
  external int left;

  @Int32()
  external int top;

  @Int32()
  external int right;

  @Int32()
  external int bottom;
}

final class _MonitorInfo extends Struct {
  @Uint32()
  external int cbSize;

  external _Rect rcMonitor;

  external _Rect rcWork;

  @Uint32()
  external int dwFlags;
}

class _Win32 {
  _Win32() {
    final user32 = DynamicLibrary.open('user32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    enumWindows = user32.lookupFunction<_EnumWindowsNative, _EnumWindowsDart>(
      'EnumWindows',
    );
    getWindowThreadProcessId = user32
        .lookupFunction<
          _GetWindowThreadProcessIdNative,
          _GetWindowThreadProcessIdDart
        >('GetWindowThreadProcessId');
    isWindowVisible = user32
        .lookupFunction<_IsWindowVisibleNative, _IsWindowVisibleDart>(
          'IsWindowVisible',
        );
    getClassName = user32
        .lookupFunction<_GetClassNameNative, _GetClassNameDart>(
          'GetClassNameW',
        );
    getWindowLongPtr = user32
        .lookupFunction<_GetWindowLongPtrNative, _GetWindowLongPtrDart>(
          'GetWindowLongPtrW',
        );
    setWindowLongPtr = user32
        .lookupFunction<_SetWindowLongPtrNative, _SetWindowLongPtrDart>(
          'SetWindowLongPtrW',
        );
    setWindowPos = user32
        .lookupFunction<_SetWindowPosNative, _SetWindowPosDart>('SetWindowPos');
    getWindowRect = user32
        .lookupFunction<_GetWindowRectNative, _GetWindowRectDart>(
          'GetWindowRect',
        );
    monitorFromWindow = user32
        .lookupFunction<_MonitorFromWindowNative, _MonitorFromWindowDart>(
          'MonitorFromWindow',
        );
    getMonitorInfo = user32
        .lookupFunction<_GetMonitorInfoNative, _GetMonitorInfoDart>(
          'GetMonitorInfoW',
        );
    getSystemMetrics = user32
        .lookupFunction<_GetSystemMetricsNative, _GetSystemMetricsDart>(
          'GetSystemMetrics',
        );
    getCurrentProcessId = kernel32
        .lookupFunction<_GetCurrentProcessIdNative, _GetCurrentProcessIdDart>(
          'GetCurrentProcessId',
        );
  }

  late final _EnumWindowsDart enumWindows;
  late final _GetWindowThreadProcessIdDart getWindowThreadProcessId;
  late final _IsWindowVisibleDart isWindowVisible;
  late final _GetClassNameDart getClassName;
  late final _GetWindowLongPtrDart getWindowLongPtr;
  late final _SetWindowLongPtrDart setWindowLongPtr;
  late final _SetWindowPosDart setWindowPos;
  late final _GetWindowRectDart getWindowRect;
  late final _MonitorFromWindowDart monitorFromWindow;
  late final _GetMonitorInfoDart getMonitorInfo;
  late final _GetSystemMetricsDart getSystemMetrics;
  late final _GetCurrentProcessIdDart getCurrentProcessId;
}
