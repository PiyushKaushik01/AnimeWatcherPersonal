import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Fallback used only when platform metadata cannot be read (for example in
/// tests). Keep in sync with `version:` in pubspec.yaml.
const String fallbackAppVersion = '1.0.3';

/// The running installed package's version (for example `1.0.3`).
///
/// [loadInstalledAppVersion] fills this from the platform's package metadata so
/// the version shown in the app always matches the binary that is running,
/// including right after an in-app update.
String appVersion = fallbackAppVersion;

/// The running installed package's build number (for example `10`).
String appBuildNumber = '';

/// Reads the version of the installed binary from platform package metadata.
Future<void> loadInstalledAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final version = info.version.trim().split('+').first;
    if (version.isNotEmpty) appVersion = version;
    final build = info.buildNumber.trim();
    if (build.isNotEmpty) appBuildNumber = build;
  } on Object {
    // Keep the fallback constants.
  }
}

/// One published GitHub release, reduced to what the app needs to offer an
/// update.
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.name,
    required this.notes,
    required this.pageUrl,
    required this.downloadUrl,
    required this.assetName,
    required this.checksumUrl,
    required this.checksumAssetName,
  });

  final String tag;
  final String name;
  final String notes;
  final String pageUrl;
  final String? downloadUrl;
  final String? assetName;
  final String? checksumUrl;
  final String? checksumAssetName;

  /// `v0.2.0` → `0.2.0`.
  String get version => tag.replaceFirst(RegExp(r'^[vV]'), '');

  /// True when the release has a Windows Setup installer and a checksum file
  /// this build can verify it against before running it.
  bool get canSelfUpdate {
    final name = assetName?.toLowerCase() ?? '';
    return downloadUrl != null &&
        checksumUrl != null &&
        name.endsWith('.exe') &&
        name.contains('setup');
  }

  /// True when the release has an Android APK and a checksum file this build
  /// can verify it against before installing it.
  bool get canInstallAndroid {
    final name = assetName?.toLowerCase() ?? '';
    return downloadUrl != null &&
        checksumUrl != null &&
        name.endsWith('.apk');
  }
}

/// Outcome of handing a verified APK to the Android package installer.
enum AndroidUpdateResult {
  /// The system installer was opened to confirm the update.
  installing,

  /// Android needs the user to allow installs from this app first; the app's
  /// permission screen was opened and the verified APK can be reused.
  needsPermission,
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

/// Reads the latest public release of this app from GitHub and, on Windows,
/// verifies and runs its Setup installer so the app can restart itself on the
/// new version.
///
/// No token is used: the endpoint is public, and an unpublished repository
/// simply answers 404, which is reported as "no releases yet".
class AppUpdateService {
  const AppUpdateService();

  static const repository = 'PiyushKaushik01/AnimeWatcherPersonal';
  static const releasesPage = 'https://github.com/$repository/releases/latest';

  static final Uri _latestRelease = Uri.parse(
    'https://api.github.com/repos/$repository/releases/latest',
  );

  /// [android] selects an APK asset when one is published. Windows selects the
  /// Setup installer and never the source/zip asset.
  Future<AppRelease?> fetchLatest({bool android = false}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(_latestRelease);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'AnimeWatcher/$appVersion',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      if (response.statusCode == HttpStatus.notFound) return null;
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppUpdateException(
          'GitHub answered HTTP ${response.statusCode}.',
        );
      }
      final payload = jsonDecode(body);
      if (payload is! Map<String, dynamic>) {
        throw const AppUpdateException('Unexpected response from GitHub.');
      }
      final tag = (payload['tag_name'] as String?)?.trim();
      if (tag == null || tag.isEmpty) {
        throw const AppUpdateException('The latest release has no tag.');
      }

      final assets = (payload['assets'] is List)
          ? (payload['assets'] as List)
                .whereType<Map<String, dynamic>>()
                .where((asset) {
                  final url = asset['browser_download_url'] as String?;
                  final name = asset['name'] as String?;
                  return url != null &&
                      url.isNotEmpty &&
                      name != null &&
                      name.isNotEmpty;
                })
                .toList()
          : <Map<String, dynamic>>[];

      Map<String, dynamic>? selected;
      for (final asset in assets) {
        if (selected == null ||
            _assetScore(asset['name'] as String, android: android) >
                _assetScore(selected['name'] as String, android: android)) {
          selected = asset;
        }
      }

      Map<String, dynamic>? checksumAsset;
      for (final asset in assets) {
        final lower = (asset['name'] as String).toLowerCase();
        if (lower.startsWith('sha256sums') || lower.endsWith('.sha256')) {
          checksumAsset = asset;
          break;
        }
      }

      // Never fall back to a source/zip asset: on Windows that would open a
      // browser download instead of installing an update, and on Android a
      // Windows installer is useless.
      final chosen = selected;
      if (chosen != null && _assetScore(chosen['name'] as String, android: android) <= 0) {
        selected = null;
      }

      return AppRelease(
        tag: tag,
        name: (payload['name'] as String?)?.trim().isNotEmpty == true
            ? (payload['name'] as String).trim()
            : tag,
        notes: (payload['body'] as String?)?.trim() ?? '',
        pageUrl: (payload['html_url'] as String?)?.trim().isNotEmpty == true
            ? (payload['html_url'] as String).trim()
            : releasesPage,
        downloadUrl: selected?['browser_download_url'] as String?,
        assetName: selected?['name'] as String?,
        checksumUrl: checksumAsset?['browser_download_url'] as String?,
        checksumAssetName: checksumAsset?['name'] as String?,
      );
    } on SocketException catch (error) {
      throw AppUpdateException('No connection to GitHub (${error.message}).');
    } on HttpException catch (error) {
      throw AppUpdateException('GitHub request failed (${error.message}).');
    } on TimeoutException {
      throw const AppUpdateException('GitHub did not answer in time.');
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads [release]'s installer to a temp folder, verifies its SHA-256
  /// against the release's checksum file, and starts the installer elevated
  /// in silent update mode. The installer closes this app, replaces the files
  /// and launches the new build.
  Future<void> downloadAndInstallWindowsUpdate(
    AppRelease release, {
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    if (!Platform.isWindows) {
      throw const AppUpdateException(
        'In-app updates are supported on the Windows app.',
      );
    }
    final url = release.downloadUrl;
    final rawAssetName = release.assetName;
    final checksumUrl = release.checksumUrl;
    if (url == null ||
        rawAssetName == null ||
        checksumUrl == null ||
        !release.canSelfUpdate) {
      throw const AppUpdateException(
        'This release does not include a Windows Setup installer or its '
        'checksum yet. Open the release page to download it.',
      );
    }
    final assetName = rawAssetName.split(RegExp(r'[/\\]')).last;
    if (!assetName.toLowerCase().endsWith('.exe')) {
      throw const AppUpdateException(
        'The latest release has no Windows Setup installer.',
      );
    }

    final folder = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'AnimeWatcher-Update-${release.version}',
    );
    if (!folder.existsSync()) await folder.create(recursive: true);
    final target = File(
      '${folder.path}${Platform.pathSeparator}$assetName',
    );
    final part = File('${target.path}.part');

    onStatus?.call('Reading the published checksum…');
    final expected = await _fetchChecksum(checksumUrl, assetName);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    IOSink? sink;
    try {
      onStatus?.call('Downloading $assetName…');
      final request = await client.getUrl(Uri.parse(url));
      request.followRedirects = true;
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'AnimeWatcher/$appVersion',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 40),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppUpdateException(
          'GitHub answered HTTP ${response.statusCode} for the update.',
        );
      }
      final total = response.contentLength;
      var received = 0;
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
      final digestSink = _DigestSink();
      final hashSink = sha256.startChunkedConversion(digestSink);
      final fileSink = part.openWrite();
      sink = fileSink;
      await for (final chunk in response.timeout(
        const Duration(seconds: 60),
      )) {
        fileSink.add(chunk);
        hashSink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (onProgress != null &&
            (now.difference(lastReport).inMilliseconds >= 120 ||
                (total > 0 && received >= total))) {
          lastReport = now;
          onProgress(received, total);
        }
      }
      await fileSink.flush();
      await fileSink.close();
      sink = null;
      hashSink.close();
      onProgress?.call(received, total);

      final actual = digestSink.value.toString().toLowerCase();
      if (actual != expected) {
        await _deleteIfExists(part);
        throw const AppUpdateException(
          'The downloaded installer did not match the published SHA-256 '
          'checksum, so it was not run.',
        );
      }
      await _deleteIfExists(target);
      await part.rename(target.path);

      onStatus?.call('Starting the installer…');
      await _launchInstallerElevated(target.path);
    } on SocketException catch (error) {
      await _deleteIfExists(part);
      throw AppUpdateException(
        'Could not download the update (${error.message}).',
      );
    } on HttpException catch (error) {
      await _deleteIfExists(part);
      throw AppUpdateException('Update download failed (${error.message}).');
    } on TimeoutException {
      await _deleteIfExists(part);
      throw const AppUpdateException(
        'The update download timed out. Check your connection and try again.',
      );
    } on Object {
      await _deleteIfExists(part);
      rethrow;
    } finally {
      try {
        await sink?.close();
      } on Object {
        // The stream may already be closed after a failed write.
      }
      client.close(force: true);
    }
  }

  /// Downloads [release]'s APK into the app cache, verifies its SHA-256 against
  /// the release's checksum file, and hands it to the Android package
  /// installer through the `animewatcher/updater` platform channel.
  ///
  /// Returns [AndroidUpdateResult.needsPermission] when Android still needs the
  /// user to allow installs from this app; the permission screen was opened
  /// and the caller can retry (the verified APK is reused).
  Future<AndroidUpdateResult> downloadAndInstallAndroidUpdate(
    AppRelease release, {
    void Function(int received, int total)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    if (!Platform.isAndroid) {
      throw const AppUpdateException(
        'In-app updates are available in the Android app.',
      );
    }
    final url = release.downloadUrl;
    final rawAssetName = release.assetName;
    final checksumUrl = release.checksumUrl;
    if (url == null ||
        rawAssetName == null ||
        checksumUrl == null ||
        !release.canInstallAndroid) {
      throw const AppUpdateException(
        'This release does not include an Android APK or its checksum yet. '
        'Open the release page to download it.',
      );
    }
    final assetName = rawAssetName.split(RegExp(r'[/\\]')).last;
    if (!assetName.toLowerCase().endsWith('.apk')) {
      throw const AppUpdateException(
        'The latest release has no Android APK.',
      );
    }

    final temp = await getTemporaryDirectory();
    final folder = Directory('${temp.path}${Platform.pathSeparator}updates');
    if (!folder.existsSync()) await folder.create(recursive: true);
    final target = File('${folder.path}${Platform.pathSeparator}$assetName');
    final part = File('${target.path}.part');

    onStatus?.call('Reading the published checksum…');
    final expected = await _fetchChecksum(checksumUrl, assetName);

    // Reuse a previously downloaded APK (for example after returning from the
    // install-permission screen) when it still matches the published checksum.
    if (await target.exists()) {
      if (await _sha256OfFile(target) == expected) {
        onStatus?.call('Using the downloaded update…');
        return _installAndroidApk(target.path);
      }
      await _deleteIfExists(target);
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    IOSink? sink;
    try {
      onStatus?.call('Downloading $assetName…');
      final request = await client.getUrl(Uri.parse(url));
      request.followRedirects = true;
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'AnimeWatcher/$appVersion',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 40),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppUpdateException(
          'GitHub answered HTTP ${response.statusCode} for the update.',
        );
      }
      final total = response.contentLength;
      var received = 0;
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
      final digestSink = _DigestSink();
      final hashSink = sha256.startChunkedConversion(digestSink);
      final fileSink = part.openWrite();
      sink = fileSink;
      await for (final chunk in response.timeout(
        const Duration(seconds: 60),
      )) {
        fileSink.add(chunk);
        hashSink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (onProgress != null &&
            (now.difference(lastReport).inMilliseconds >= 120 ||
                (total > 0 && received >= total))) {
          lastReport = now;
          onProgress(received, total);
        }
      }
      await fileSink.flush();
      await fileSink.close();
      sink = null;
      hashSink.close();
      onProgress?.call(received, total);

      final actual = digestSink.value.toString().toLowerCase();
      if (actual != expected) {
        await _deleteIfExists(part);
        throw const AppUpdateException(
          'The downloaded APK did not match the published SHA-256 checksum, '
          'so it was not installed.',
        );
      }
      await _deleteIfExists(target);
      await part.rename(target.path);

      onStatus?.call('Opening the Android installer…');
      return await _installAndroidApk(target.path);
    } on SocketException catch (error) {
      await _deleteIfExists(part);
      throw AppUpdateException(
        'Could not download the update (${error.message}).',
      );
    } on HttpException catch (error) {
      await _deleteIfExists(part);
      throw AppUpdateException('Update download failed (${error.message}).');
    } on TimeoutException {
      await _deleteIfExists(part);
      throw const AppUpdateException(
        'The update download timed out. Check your connection and try again.',
      );
    } on Object {
      await _deleteIfExists(part);
      rethrow;
    } finally {
      try {
        await sink?.close();
      } on Object {
        // The stream may already be closed after a failed write.
      }
      client.close(force: true);
    }
  }

  Future<AndroidUpdateResult> _installAndroidApk(String path) async {
    try {
      const channel = MethodChannel('animewatcher/updater');
      final result = await channel.invokeMapMethod<String, dynamic>(
        'installApk',
        {'path': path},
      );
      return result?['needsPermission'] == true
          ? AndroidUpdateResult.needsPermission
          : AndroidUpdateResult.installing;
    } on PlatformException catch (error) {
      throw AppUpdateException(
        error.message ?? 'Could not start the Android installer.',
      );
    } on MissingPluginException {
      throw const AppUpdateException(
        'The Android installer is not available in this build.',
      );
    }
  }

  static Future<String> _sha256OfFile(File file) async {
    final digestSink = _DigestSink();
    final hashSink = sha256.startChunkedConversion(digestSink);
    await for (final chunk in file.openRead()) {
      hashSink.add(chunk);
    }
    hashSink.close();
    return digestSink.value.toString().toLowerCase();
  }

  Future<String> _fetchChecksum(String checksumUrl, String assetName) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(checksumUrl));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'AnimeWatcher/$appVersion',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppUpdateException(
          'GitHub answered HTTP ${response.statusCode} for the update '
          'checksum.',
        );
      }
      final wanted = assetName.toLowerCase();
      for (final line in const LineSplitter().convert(text)) {
        final match = RegExp(
          r'^\s*([A-Fa-f0-9]{64})\s+\*?(.+?)\s*$',
        ).firstMatch(line);
        if (match == null) continue;
        final path = match.group(2)!.trim();
        final base = path.split(RegExp(r'[/\\]')).last.toLowerCase();
        if (base == wanted) return match.group(1)!.toLowerCase();
      }
      throw const AppUpdateException(
        'The release checksum file does not list the update file.',
      );
    } on SocketException catch (error) {
      throw AppUpdateException(
        'Could not read the update checksum (${error.message}).',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _launchInstallerElevated(String path) async {
    final escaped = path.replaceAll("'", "''");
    final command =
        "\$ErrorActionPreference = 'Stop'; "
        "try { "
        "Start-Process -FilePath '$escaped' "
        "-ArgumentList '/S','--updated' -Verb RunAs -ErrorAction Stop "
        "} catch { [Console]::Error.WriteLine(\$_.Exception.Message); exit 1 }";
    final result = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      command,
    ]);
    if (result.exitCode != 0) {
      final detail = '${result.stderr}'.trim();
      throw AppUpdateException(
        'The update installer could not start'
        '${detail.isEmpty ? '.' : ': $detail'}',
      );
    }
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // A failed cleanup should not hide the real error.
    }
  }

  /// Positive when [name] is a suitable asset. Zip/source archives score zero
  /// so the updater never chooses them.
  static int _assetScore(String name, {required bool android}) {
    final lower = name.toLowerCase();
    if (android) {
      if (!lower.endsWith('.apk')) return 0;
      var score = 2;
      if (lower.contains('arm64')) score += 3;
      if (lower.contains('universal')) score += 2;
      if (lower.contains('android')) score += 2;
      return score;
    }
    if (!lower.endsWith('.exe')) return 0;
    var score = 1;
    if (lower.contains('setup')) score += 6;
    if (lower.contains('win')) score += 2;
    return score;
  }

  /// Semantic-ish comparison of dotted versions, e.g. `0.2.0` > `0.1.9`.
  static int compareVersions(String a, String b) {
    List<int> parse(String value) => value
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[+.\-]'))
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final left = parse(a);
    final right = parse(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var index = 0; index < length; index++) {
      final x = index < left.length ? left[index] : 0;
      final y = index < right.length ? right[index] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }

  static bool isNewer(String releaseVersion, [String? current]) =>
      compareVersions(releaseVersion, current ?? appVersion) > 0;
}

const AppUpdateService appUpdateService = AppUpdateService();
