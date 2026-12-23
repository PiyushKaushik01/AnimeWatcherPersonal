import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_node_runtime.dart';
import 'streaming_service.dart';

/// Lifecycle state of the local Node streaming server.
enum LocalServerPhase {
  /// No check has run yet.
  unknown,

  /// A health request is in flight.
  checking,

  /// The server is answering but was already running before this app.
  running,

  /// The app launched `node server.js` and is waiting for it to answer.
  starting,

  /// The app launched the server and it is answering.
  managed,

  /// The server is not running and auto-start did not launch it.
  stopped,

  /// The server could not be started or never answered.
  failed,

  /// The API base points somewhere other than this machine.
  remote,
}

class LocalServerStatus {
  const LocalServerStatus({
    required this.phase,
    this.baseUrl = '',
    this.pid,
    this.projectDir,
    this.message,
  });

  final LocalServerPhase phase;
  final String baseUrl;
  final int? pid;
  final String? projectDir;
  final String? message;

  bool get running =>
      phase == LocalServerPhase.running ||
      phase == LocalServerPhase.managed ||
      phase == LocalServerPhase.remote;

  bool get managed =>
      phase == LocalServerPhase.managed || phase == LocalServerPhase.starting;
}

/// Starts the streaming server alongside the app and stops only the instance
/// this app launched.
///
/// On Windows the server runs as a detached `node server.js` process with the
/// app's PID in `ANIVEXA_PARENT_PID`; the watchdog in `server.js` exits the
/// server when that process disappears, so a crash or a Task Manager kill still
/// releases the port. A manually started server is never killed: only a
/// process recorded through [ensureRunning] is stopped.
///
/// On Android the same `server.js` runs in-process through bundled
/// nodejs-mobile `libnode.so`. The runtime and app share a process, so Android
/// teardown ends the server with the app; it cannot leave an orphan behind.
class LocalServerManager extends ChangeNotifier {
  LocalServerManager._();

  static final LocalServerManager instance = LocalServerManager._();

  Process? _managed;
  bool _androidManaged = false;
  Future<LocalServerStatus>? _pending;
  LocalServerStatus _status = const LocalServerStatus(
    phase: LocalServerPhase.unknown,
  );

  LocalServerStatus get status => _status;

  /// True when the API base points at this machine, so starting a local server
  /// makes sense. External URLs are left alone.
  static bool isLocalBase(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '[::1]';
  }

  /// Checks the server, and starts it when it is a local address, auto-start
  /// is enabled and nothing is listening.
  ///
  /// Concurrent calls share one attempt so a player opening while the app is
  /// booting cannot launch two servers.
  Future<LocalServerStatus> ensureRunning({
    required String baseUrl,
    bool autoStart = true,
    String projectDir = '',
  }) {
    final pending = _pending;
    if (pending != null) return pending;
    final future = _guard(
      baseUrl: baseUrl,
      autoStart: autoStart,
      projectDir: projectDir,
    );
    _pending = future;
    return future.whenComplete(() {
      if (identical(_pending, future)) _pending = null;
    });
  }

  Future<LocalServerStatus> _guard({
    required String baseUrl,
    required bool autoStart,
    required String projectDir,
  }) async {
    try {
      return await _ensure(
        baseUrl: baseUrl,
        autoStart: autoStart,
        projectDir: projectDir,
      );
    } on Object catch (error) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.failed,
          baseUrl: baseUrl,
          message: 'Could not start the streaming server: $error',
        ),
      );
      return _status;
    }
  }

  Future<LocalServerStatus> _ensure({
    required String baseUrl,
    required bool autoStart,
    required String projectDir,
  }) async {
    final service = StreamingService(baseUrl: baseUrl);
    final clean = service.baseUrl;

    if (!isLocalBase(clean)) {
      final healthy = await service.ping();
      _set(
        LocalServerStatus(
          phase: healthy ? LocalServerPhase.remote : LocalServerPhase.failed,
          baseUrl: clean,
          message: healthy
              ? 'Using the external streaming server at $clean. '
                    'The app does not start or stop it.'
              : 'No response from the external streaming server at $clean.',
        ),
      );
      return _status;
    }

    _set(
      LocalServerStatus(
        phase: LocalServerPhase.checking,
        baseUrl: clean,
        message: 'Checking $clean…',
      ),
    );
    if (await service.ping()) {
      final process = _managed;
      final managed = process != null || _androidManaged;
      _set(
        LocalServerStatus(
          phase: managed
              ? LocalServerPhase.managed
              : LocalServerPhase.running,
          baseUrl: clean,
          pid: process?.pid,
          message: managed
              ? 'Streaming server started by this app at $clean.'
              : 'Streaming server is already running at $clean.',
        ),
      );
      return _status;
    }

    if (!autoStart) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.stopped,
          baseUrl: clean,
          message:
              'No streaming server is running at $clean. '
              'Auto-start is off; enable auto-start or start the server.',
        ),
      );
      return _status;
    }

    if (Platform.isAndroid) {
      return _startAndroid(service, clean);
    }

    if (!Platform.isWindows) {
      // Local Node startup is implemented for Windows (bundled Node.js) and
      // Android (bundled nodejs-mobile libnode.so).
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.failed,
          baseUrl: clean,
          message:
              'No streaming server is answering at $clean. This platform cannot '
              'start the local Node server; use a hosted API URL in Settings → '
              'Streaming server.',
        ),
      );
      return _status;
    }

    _set(
      LocalServerStatus(
        phase: LocalServerPhase.starting,
        baseUrl: clean,
        message: 'Starting the streaming server…',
      ),
    );

    final directory = _resolveProjectDir(projectDir);
    if (directory == null) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.failed,
          baseUrl: clean,
          message:
              'Could not find server.js. Open Settings → Streaming server '
              'and set the project folder that contains it.',
        ),
      );
      return _status;
    }

    final node = _resolveNodeExe();
    final uri = Uri.tryParse(clean);
    final environment = <String, String>{
      'ANIVEXA_PARENT_PID': '$pid',
      if (uri != null && uri.hasPort) 'PORT': '${uri.port}',
      if (uri != null && uri.path.isNotEmpty && uri.path != '/')
        'BASE_PATH': uri.path,
    };

    Process process;
    try {
      process = await Process.start(
        node,
        const ['server.js'],
        workingDirectory: directory,
        environment: environment,
        mode: ProcessStartMode.detached,
      );
    } on ProcessException catch (error) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.failed,
          baseUrl: clean,
          projectDir: directory,
          message:
              'Could not launch Node ("$node") in $directory: '
              '${error.message}. Install Node.js or set NODE_EXE.',
        ),
      );
      return _status;
    }

    _managed = process;
    final healthy = await _waitUntilHealthy(service);
    if (healthy) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.managed,
          baseUrl: clean,
          pid: process.pid,
          projectDir: directory,
          message:
              'Streaming server started at $clean '
              '(pid ${process.pid}).',
        ),
      );
      return _status;
    }

    try {
      process.kill();
    } on Object {
      // The process may already be gone.
    }
    _managed = null;
    _set(
      LocalServerStatus(
        phase: LocalServerPhase.failed,
        baseUrl: clean,
        projectDir: directory,
        message:
            'Started "node server.js" in $directory, but $clean did not '
            'answer within 12 seconds. Check that Node is installed and the '
            'port is free.',
      ),
    );
    return _status;
  }

  Future<LocalServerStatus> _startAndroid(
    StreamingService service,
    String clean,
  ) async {
    _set(
      LocalServerStatus(
        phase: LocalServerPhase.starting,
        baseUrl: clean,
        message: 'Starting the bundled Node server…',
      ),
    );

    final uri = Uri.tryParse(clean);
    final port = uri != null && uri.hasPort
        ? uri.port
        : (uri?.scheme == 'https' ? 443 : 80);
    var basePath = uri?.path ?? '';
    while (basePath.endsWith('/') && basePath.isNotEmpty) {
      basePath = basePath.substring(0, basePath.length - 1);
    }

    final start = await AndroidNodeRuntime.start(
      port: port,
      basePath: basePath,
    );
    if (!start.ok) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.failed,
          baseUrl: clean,
          message:
              start.error ??
              'Could not start the bundled Node runtime on this phone.',
        ),
      );
      return _status;
    }

    _androidManaged = true;
    final healthy = await _waitUntilHealthy(service);
    if (healthy) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.managed,
          baseUrl: clean,
          projectDir: start.serverDir,
          message: 'Bundled Node server started at $clean.',
        ),
      );
      return _status;
    }

    _androidManaged = false;
    final tail = AndroidNodeRuntime.readLogTail(start.logPath);
    _set(
      LocalServerStatus(
        phase: LocalServerPhase.failed,
        baseUrl: clean,
        projectDir: start.serverDir,
        message:
            'The bundled Node server did not answer at $clean within 12 '
            'seconds.'
            '${tail.isEmpty ? '' : '\n\nNode log:\n$tail'}',
      ),
    );
    return _status;
  }

  /// Detached processes expose no usable `exitCode` on Windows (reading it
  /// throws `Bad state: Process is detached`), so health checks are the only
  /// reliable signal that the server came up.
  Future<bool> _waitUntilHealthy(StreamingService service) async {
    for (var attempt = 0; attempt < 30; attempt++) {
      await Future<void>.delayed(
        Duration(milliseconds: attempt == 0 ? 250 : 400),
      );
      if (await service.ping()) return true;
    }
    return false;
  }

  /// Stops the desktop server only when this app launched it. A server the
  /// user started by hand is left running. On Android the server runs inside
  /// this app process, so Android ends it together with the app.
  Future<void> stop() async {
    if (Platform.isAndroid) {
      _androidManaged = false;
      if (_status.phase == LocalServerPhase.managed ||
          _status.phase == LocalServerPhase.starting) {
        _set(
          LocalServerStatus(
            phase: LocalServerPhase.stopped,
            baseUrl: _status.baseUrl,
            message: 'The streaming server stops when the app closes.',
          ),
        );
      }
      return;
    }
    final process = _managed;
    _managed = null;
    if (process != null) {
      try {
        process.kill();
      } on Object {
        // Already stopped.
      }
      // Detached processes have no usable exitCode on Windows. Give the port
      // a moment to release, then escalate once if it still answers.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final service = StreamingService(baseUrl: _status.baseUrl);
      if (isLocalBase(service.baseUrl) && await service.ping()) {
        try {
          process.kill(ProcessSignal.sigkill);
        } on Object {
          // Already stopped.
        }
      }
    }
    if (_status.phase == LocalServerPhase.managed ||
        _status.phase == LocalServerPhase.starting) {
      _set(
        LocalServerStatus(
          phase: LocalServerPhase.stopped,
          baseUrl: _status.baseUrl,
          message: 'The streaming server was stopped.',
        ),
      );
    }
  }

  /// Resolves the folder that contains `server.js`:
  /// 1. the folder saved in Settings,
  /// 2. `ANIVEXA_SERVER_DIR`,
  /// 3. walking up from the executable and the working directory.
  static String? _resolveProjectDir(String saved) {
    final candidates = <String>[];
    if (saved.trim().isNotEmpty) candidates.add(saved.trim());
    final fromEnv = Platform.environment['ANIVEXA_SERVER_DIR'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      candidates.add(fromEnv.trim());
    }
    for (final candidate in candidates) {
      if (File(_join(candidate, 'server.js')).existsSync()) {
        return Directory(candidate).absolute.path;
      }
    }

    final starts = <Directory>[
      File(Platform.resolvedExecutable).parent,
      Directory.current,
    ];
    for (final start in starts) {
      var directory = start.absolute;
      for (var depth = 0; depth < 10; depth++) {
        if (File(_join(directory.path, 'server.js')).existsSync()) {
          return directory.path;
        }
        final parent = directory.parent;
        if (parent.path == directory.path) break;
        directory = parent;
      }
    }
    return null;
  }

  static String _join(String directory, String name) {
    final separator = Platform.pathSeparator;
    final base = directory.endsWith(separator)
        ? directory.substring(0, directory.length - 1)
        : directory;
    return '$base$separator$name';
  }

  static String _resolveNodeExe() {
    final override = Platform.environment['NODE_EXE'];
    if (override != null &&
        override.trim().isNotEmpty &&
        File(override.trim()).existsSync()) {
      return override.trim();
    }

    try {
      final result = Process.runSync('where.exe', const ['node.exe']);
      if (result.exitCode == 0) {
        for (final line in result.stdout.toString().split(RegExp(r'\r?\n'))) {
          final path = line.trim();
          if (path.isNotEmpty && File(path).existsSync()) return path;
        }
      }
    } on Object {
      // Fall through to the usual install locations.
    }

    final programFiles = Platform.environment['ProgramFiles'];
    final programFilesX86 = Platform.environment['ProgramFiles(x86)'];
    final candidates = <String>[
      if (programFiles != null) _join(programFiles, 'nodejs\\node.exe'),
      if (programFilesX86 != null) _join(programFilesX86, 'nodejs\\node.exe'),
      'C:\\Program Files\\nodejs\\node.exe',
      'C:\\Program Files (x86)\\nodejs\\node.exe',
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return candidate;
    }
    // Let the OS resolve "node" through PATH as a last resort.
    return 'node';
  }

  void _set(LocalServerStatus status) {
    _status = status;
    notifyListeners();
  }
}
