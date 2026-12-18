import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Opens the native Windows "open file" dialog inside this process.
///
/// The dialog used to be shown by a child `powershell -STA` running a WinForms
/// `OpenFileDialog`. Twice that path left the app process gone while the
/// dialog was still on screen: the app had no window to come back to once the
/// child finally exited. Comdlg32 keeps the dialog in our own process, so
/// there is no child to outlive us and no PowerShell dependency at all.
Future<String?> pickFile({
  String title = 'Choose a file',
  String filter = 'Supported files|*.xml;*.csv|All files|*.*',
}) async {
  if (!Platform.isWindows) return null;
  final open = calloc.allocate<_OpenFileNameW>(sizeOf<_OpenFileNameW>());
  final file = calloc.allocate<Uint16>(_maxPath * 2).cast<Utf16>();
  final filterPtr = _filterToNative(filter);
  final titlePtr = title.toNativeUtf16(allocator: calloc);
  try {
    open.ref
      ..size = sizeOf<_OpenFileNameW>()
      ..owner = _foregroundWindow()
      ..filter = filterPtr
      ..file = file
      ..maxFile = _maxPath
      ..title = titlePtr
      ..flags =
          _ofnExplorer |
          _ofnFileMustExist |
          _ofnPathMustExist |
          _ofnNoChangeDir |
          _ofnHideReadOnly;
    if (_getOpenFileName(open) == 0) return null;
    final path = file.toDartString().trim();
    return path.isEmpty ? null : path;
  } on Object {
    return null;
  } finally {
    calloc.free(open);
    calloc.free(file);
    calloc.free(filterPtr);
    calloc.free(titlePtr);
  }
}

/// An `OPENFILENAMEW` filter is label/pattern pairs separated by NULs and
/// terminated by a second NUL. The app's labels use `|` instead.
Pointer<Utf16> _filterToNative(String filter) {
  final buffer = StringBuffer();
  for (final part in filter.split('|')) {
    buffer
      ..write(part)
      ..write('\u0000');
  }
  buffer.write('\u0000');
  return buffer.toString().toNativeUtf16(allocator: calloc);
}

const _maxPath = 4096;

const _ofnHideReadOnly = 0x00000004;
const _ofnNoChangeDir = 0x00000008;
const _ofnPathMustExist = 0x00000800;
const _ofnFileMustExist = 0x00001000;
const _ofnExplorer = 0x00080000;

typedef _GetOpenFileNameNative = Int32 Function(Pointer<_OpenFileNameW>);
typedef _GetOpenFileNameDart = int Function(Pointer<_OpenFileNameW>);
typedef _GetForegroundWindowNative = IntPtr Function();
typedef _GetForegroundWindowDart = int Function();

final _comdlg32 = DynamicLibrary.open('comdlg32.dll');
final _user32 = DynamicLibrary.open('user32.dll');

final _getOpenFileName = _comdlg32
    .lookupFunction<_GetOpenFileNameNative, _GetOpenFileNameDart>(
      'GetOpenFileNameW',
    );
final _getForegroundWindow = _user32
    .lookupFunction<_GetForegroundWindowNative, _GetForegroundWindowDart>(
      'GetForegroundWindow',
    );

int _foregroundWindow() => _getForegroundWindow();

/// The subset of OPENFILENAMEW the app fills in. Dart lays the fields out with
/// the same alignment as the C struct, so `sizeOf` is what Windows expects.
final class _OpenFileNameW extends Struct {
  @Uint32()
  external int size;

  @IntPtr()
  external int owner;

  @IntPtr()
  external int instance;

  external Pointer<Utf16> filter;
  external Pointer<Utf16> customFilter;

  @Uint32()
  external int maxCustomFilter;

  @Uint32()
  external int filterIndex;

  external Pointer<Utf16> file;

  @Uint32()
  external int maxFile;

  external Pointer<Utf16> fileTitle;

  @Uint32()
  external int maxFileTitle;

  external Pointer<Utf16> initialDir;
  external Pointer<Utf16> title;

  @Uint32()
  external int flags;

  @Uint16()
  external int fileOffset;

  @Uint16()
  external int fileExtension;

  external Pointer<Utf16> defaultExtension;

  @IntPtr()
  external int customData;

  external Pointer<Void> hook;
  external Pointer<Utf16> templateName;
  external Pointer<Void> reserved;
  @Uint32()
  external int reservedLength;
  @Uint32()
  external int extendedFlags;
}
