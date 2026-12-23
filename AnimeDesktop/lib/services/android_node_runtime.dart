import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Result of asking the Android host to start the bundled Node runtime.
class AndroidNodeStartResult {
  const AndroidNodeStartResult({
    required this.ok,
    this.alreadyRunning = false,
    this.serverDir,
    this.logPath,
    this.error,
  });

  factory AndroidNodeStartResult.fromMap(Map<Object?, Object?> raw) {
    return AndroidNodeStartResult(
      ok: raw['ok'] == true,
      alreadyRunning: raw['alreadyRunning'] == true,
      serverDir: raw['serverDir'] as String?,
      logPath: raw['logPath'] as String?,
    );
  }

  const AndroidNodeStartResult.failed(String message)
    : ok = false,
      alreadyRunning = false,
      serverDir = null,
      logPath = null,
      error = message;

  final bool ok;
  final bool alreadyRunning;
  final String? serverDir;
  final String? logPath;
  final String? error;
}

/// Starts nodejs-mobile's libnode.so inside the Android app process through
/// MainActivity's `animewatcher/node` channel.
class AndroidNodeRuntime {
  const AndroidNodeRuntime._();

  static const MethodChannel _channel = MethodChannel('animewatcher/node');

  static Future<AndroidNodeStartResult> start({
    required int port,
    required String basePath,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('start', {
        'port': port,
        'basePath': basePath,
      });
      if (raw == null) {
        return const AndroidNodeStartResult.failed(
          'The bundled Node runtime returned no result.',
        );
      }
      final result = AndroidNodeStartResult.fromMap(raw);
      if (!result.ok) {
        return AndroidNodeStartResult.failed(
          result.error ?? 'The bundled Node runtime did not start.',
        );
      }
      return result;
    } on MissingPluginException {
      return const AndroidNodeStartResult.failed(
        'This Android build is missing its bundled Node runtime.',
      );
    } on PlatformException catch (error) {
      return _failedWithLog(
        error.message ??
            error.details?.toString() ??
            'The bundled Node runtime could not start.',
      );
    } on Object catch (error) {
      return AndroidNodeStartResult.failed(
        'The bundled Node runtime could not start: $error',
      );
    }
  }

  static Future<AndroidNodeStartResult> _failedWithLog(String message) async {
    String? logPath;
    try {
      final status = await _channel.invokeMapMethod<Object?, Object?>(
        'status',
      );
      logPath = status?['logPath'] as String?;
    } on Object {
      // The runtime may have failed before a log path existed.
    }
    final tail = readLogTail(logPath);
    return AndroidNodeStartResult.failed(
      tail.isEmpty ? message : '$message\n\nNode log:\n$tail',
    );
  }

  /// Reads the last [maxLines] non-empty lines from the Node log.
  static String readLogTail(String? path, {int maxLines = 16}) {
    if (path == null || path.isEmpty) return '';
    try {
      final file = File(path);
      if (!file.existsSync()) return '';
      final bytes = file.readAsBytesSync();
      final start = bytes.length > 16 * 1024 ? bytes.length - 16 * 1024 : 0;
      final text = utf8.decode(
        bytes.sublist(start),
        allowMalformed: true,
      );
      final lines = const LineSplitter()
          .convert(text)
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      if (lines.length <= maxLines) return lines.join('\n');
      return lines.sublist(lines.length - maxLines).join('\n');
    } on Object {
      return '';
    }
  }
}
