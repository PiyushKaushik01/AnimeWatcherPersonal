import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Opens the platform "save file" dialog, writes [bytes] to the chosen file and
/// returns a path or URI for the saved file. Returns null when cancelled.
Future<String?> saveFile({
  required String title,
  required String fileName,
  required List<int> bytes,
  String filter = 'All files|*.*',
  String mimeType = 'application/octet-stream',
}) async {
  if (!Platform.isWindows) {
    try {
      final uri = await FilePicker.saveFile(
        dialogTitle: title,
        fileName: fileName,
        bytes: Uint8List.fromList(bytes),
        mimeType: mimeType,
      );
      if (uri == null) return null;
      return uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    } on Object {
      return null;
    }
  }
  final path = _savePath(title, fileName, filter);
  if (path == null) return null;
  try {
    await File(path).writeAsBytes(bytes, flush: true);
  } on Object {
    return null;
  }
  return path;
}

String? _savePath(String title, String fileName, String filter) {
  final open = calloc.allocate<_OpenFileNameW>(sizeOf<_OpenFileNameW>());
  final file = calloc.allocate<Uint16>(_maxPath * 2).cast<Utf16>();
  final filterPtr = _filterToNative(filter);
  final titlePtr = title.toNativeUtf16(allocator: calloc);
  final nameUnits = fileName.codeUnits;
  final dot = fileName.lastIndexOf('.');
  final extension = dot <= 0 ? '' : fileName.substring(dot + 1);
  final extensionPtr = extension.isEmpty
      ? nullptr.cast<Utf16>()
      : extension.toNativeUtf16(allocator: calloc);
  try {
    open.ref
      ..size = sizeOf<_OpenFileNameW>()
      ..owner = _foregroundWindow()
      ..filter = filterPtr
      ..file = file
      ..maxFile = _maxPath
      ..title = titlePtr
      ..defaultExtension = extensionPtr
      ..flags =
          _ofnExplorer |
          _ofnPathMustExist |
          _ofnOverwritePrompt |
          _ofnNoChangeDir |
          _ofnHideReadOnly;
    final buffer = file.cast<Uint16>().asTypedList(nameUnits.length + 1);
    for (var i = 0; i < nameUnits.length; i++) {
      buffer[i] = nameUnits[i];
    }
    buffer[nameUnits.length] = 0;
    if (_getSaveFileName(open) == 0) return null;
    final path = file.toDartString().trim();
    return path.isEmpty ? null : path;
  } on Object {
    return null;
  } finally {
    calloc.free(open);
    calloc.free(file);
    calloc.free(filterPtr);
    calloc.free(titlePtr);
    if (extensionPtr != nullptr.cast<Utf16>()) calloc.free(extensionPtr);
  }
}

/// Opens the platform "open file" dialog and returns the chosen path.
///
/// Windows keeps the in-process native Comdlg32 dialog (with the exact filter
/// syntax the app already passes). Android and other platforms use the system
/// document picker through `file_picker`, translating the same filter string
/// into allowed extensions.
Future<String?> pickFile({
  String title = 'Choose a file',
  String filter = 'Supported files|*.xml;*.csv|All files|*.*',
}) async {
  if (!Platform.isWindows) {
    try {
      final extensions = _extensionsFromFilter(filter);
      final picked = await FilePicker.pickFile(
        dialogTitle: title,
        type: extensions == null ? FileType.any : FileType.custom,
        allowedExtensions: extensions,
      );
      if (picked == null) return null;
      final direct = picked.path;
      if (direct != null && direct.isNotEmpty) return direct;
      // Android document pickers hand back a `content://` URI. Copy the bytes
      // into the app cache so the rest of the app can treat it like a file.
      final bytes = await picked.readAsBytes();
      final temp = await getTemporaryDirectory();
      final safeName = picked.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final target = File(
        '${temp.path}${Platform.pathSeparator}'
        'picked_${DateTime.now().microsecondsSinceEpoch}_$safeName',
      );
      await target.writeAsBytes(bytes, flush: true);
      return target.path;
    } on Object {
      return null;
    }
  }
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

/// `'MAL XML / AniList CSV|*.xml;*.csv|All files|*.*'` becomes `['xml', 'csv']`,
/// or null when any file is accepted.
List<String>? _extensionsFromFilter(String filter) {
  final parts = filter.split('|');
  if (parts.length < 2) return null;
  final extensions = parts[1]
      .split(';')
      .map((item) => item.trim().replaceAll('*', '').replaceAll('.', ''))
      .where((item) => item.isNotEmpty && item != '*')
      .toList();
  return extensions.isEmpty ? null : extensions;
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
const _ofnOverwritePrompt = 0x00000002;

typedef _GetOpenFileNameNative = Int32 Function(Pointer<_OpenFileNameW>);
typedef _GetOpenFileNameDart = int Function(Pointer<_OpenFileNameW>);
typedef _GetSaveFileNameNative = Int32 Function(Pointer<_OpenFileNameW>);
typedef _GetSaveFileNameDart = int Function(Pointer<_OpenFileNameW>);
typedef _GetForegroundWindowNative = IntPtr Function();
typedef _GetForegroundWindowDart = int Function();

final _comdlg32 = DynamicLibrary.open('comdlg32.dll');
final _user32 = DynamicLibrary.open('user32.dll');

final _getOpenFileName = _comdlg32
    .lookupFunction<_GetOpenFileNameNative, _GetOpenFileNameDart>(
      'GetOpenFileNameW',
    );
final _getSaveFileName = _comdlg32
    .lookupFunction<_GetSaveFileNameNative, _GetSaveFileNameDart>(
      'GetSaveFileNameW',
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
