import 'dart:convert';
import 'dart:io';

/// The build's own version. Keep in sync with `version:` in pubspec.yaml.
const String appVersion = '0.3.0';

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
  });

  final String tag;
  final String name;
  final String notes;
  final String pageUrl;
  final String? downloadUrl;
  final String? assetName;

  /// `v0.2.0` → `0.2.0`.
  String get version => tag.replaceFirst(RegExp(r'^[vV]'), '');
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads the latest release of this app from the public GitHub repository.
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

  Future<AppRelease?> fetchLatest() async {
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
      final assets = payload['assets'];
      String? downloadUrl;
      String? assetName;
      if (assets is List) {
        final candidates = assets.whereType<Map<String, dynamic>>().toList();
        candidates.sort((a, b) {
          final left = _windowsScore(a['name'] as String?);
          final right = _windowsScore(b['name'] as String?);
          return right.compareTo(left);
        });
        for (final asset in candidates) {
          final url = asset['browser_download_url'] as String?;
          final name = asset['name'] as String?;
          if (url == null || url.isEmpty) continue;
          downloadUrl = url;
          assetName = name;
          break;
        }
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
        downloadUrl: downloadUrl,
        assetName: assetName,
      );
    } on SocketException catch (error) {
      throw AppUpdateException('No connection to GitHub (${error.message}).');
    } on HttpException catch (error) {
      throw AppUpdateException('GitHub request failed (${error.message}).');
    } finally {
      client.close(force: true);
    }
  }

  /// Prefers the Windows zip this app publishes, then any zip, then anything.
  static int _windowsScore(String? name) {
    if (name == null) return 0;
    final lower = name.toLowerCase();
    var score = 1;
    if (lower.contains('win')) score += 2;
    if (lower.endsWith('.zip')) score += 2;
    if (lower.endsWith('.exe')) score += 1;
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

  static bool isNewer(String releaseVersion, [String current = appVersion]) =>
      compareVersions(releaseVersion, current) > 0;
}

const AppUpdateService appUpdateService = AppUpdateService();
