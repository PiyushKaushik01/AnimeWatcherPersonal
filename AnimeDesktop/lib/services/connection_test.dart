import 'dart:async';
import 'dart:io';

import 'local_server.dart';
import 'streaming_service.dart';

/// One fixed title used to prove the source stack still resolves episodes.
class ConnectionProbe {
  const ConnectionProbe({required this.title, required this.anilistId});

  final String title;
  final int anilistId;
}

class ConnectionProbeResult {
  const ConnectionProbeResult({
    required this.probe,
    required this.ok,
    required this.providerLabel,
    required this.episode,
    required this.millis,
    required this.message,
  });

  final ConnectionProbe probe;
  final bool ok;
  final String providerLabel;
  final int episode;
  final int millis;
  final String message;

  double get seconds => millis / 1000;
}

/// Proves the app can actually play: for each title it walks the same source
/// order the player uses, resolves episodes, resolves a stream URL and then
/// fetches the first bytes through the local `/proxy` relay.
class ConnectionTestService {
  const ConnectionTestService();

  /// Well-known, long-running shows so a failure means the source stack broke,
  /// not that a niche title is missing from a provider.
  static const probes = <ConnectionProbe>[
    ConnectionProbe(title: 'One Piece', anilistId: 21),
    ConnectionProbe(title: 'Frieren: Beyond Journey’s End', anilistId: 52991),
    ConnectionProbe(title: 'Attack on Titan', anilistId: 16498),
    ConnectionProbe(title: 'Demon Slayer: Kimetsu no Yaiba', anilistId: 101922),
    ConnectionProbe(title: 'Jujutsu Kaisen', anilistId: 113415),
  ];

  static const _providerTimeout = Duration(seconds: 20);
  static const _proxyTimeout = Duration(seconds: 20);

  Future<List<ConnectionProbeResult>> run({
    required String baseUrl,
    required bool autoStart,
    required String projectDir,
    void Function(
      int done,
      int total,
      String label,
      ConnectionProbeResult? result,
    )?
    onProgress,
  }) async {
    final total = probes.length;
    onProgress?.call(0, total, 'Starting the local API…', null);
    await LocalServerManager.instance.ensureRunning(
      baseUrl: baseUrl,
      autoStart: autoStart,
      projectDir: projectDir,
    );
    final api = StreamingService(baseUrl: baseUrl);
    final results = <ConnectionProbeResult>[];
    for (var index = 0; index < total; index++) {
      final probe = probes[index];
      onProgress?.call(index, total, probe.title, null);
      final result = await _probe(api, probe);
      results.add(result);
      onProgress?.call(index + 1, total, probe.title, result);
    }
    return results;
  }

  Future<ConnectionProbeResult> _probe(
    StreamingService api,
    ConnectionProbe probe,
  ) async {
    final watch = Stopwatch()..start();
    final failures = <String>[];
    for (final provider in StreamProviderOption.options) {
      try {
        final result = await _attempt(
          api,
          probe,
          provider,
        ).timeout(_providerTimeout);
        watch.stop();
        if (result != null) {
          return ConnectionProbeResult(
            probe: probe,
            ok: true,
            providerLabel: provider.label,
            episode: result.episode,
            millis: watch.elapsedMilliseconds,
            message: result.detail,
          );
        }
        failures.add('${provider.label}: no playable stream');
      } on TimeoutException {
        failures.add('${provider.label}: timed out');
      } on Object catch (error) {
        failures.add('${provider.label}: ${_short(error)}');
      }
    }
    watch.stop();
    return ConnectionProbeResult(
      probe: probe,
      ok: false,
      providerLabel: '',
      episode: 0,
      millis: watch.elapsedMilliseconds,
      message: failures.isEmpty
          ? 'No source returned a stream.'
          : failures.join(' · '),
    );
  }

  Future<_Attempt?> _attempt(
    StreamingService api,
    ConnectionProbe probe,
    StreamProviderOption provider,
  ) async {
    final catalogue = await api.fetchEpisodes(
      anilistId: probe.anilistId,
      provider: provider.id,
      audio: 'sub',
    );
    if (catalogue.episodes.isEmpty) return null;
    final episode = catalogue.episodes.first.number;
    final watch = await api.fetchWatch(
      anilistId: probe.anilistId,
      provider: provider.id,
      audio: 'sub',
      episode: episode,
    );
    StreamSource? source;
    for (final candidate in watch.sources) {
      if (candidate.isPlayable) {
        source = candidate;
        break;
      }
    }
    if (source == null) return null;
    final bytes = await _fetchBytes(
      api.proxyUrl(
        source.url,
        provider: provider.id,
        playlistKey: source.playlistKey,
      ),
    );
    if (bytes <= 0) return null;
    final kind = source.type.isEmpty
        ? (source.url.contains('.m3u8') ? 'hls' : 'mp4')
        : source.type;
    return _Attempt(
      episode: episode,
      detail: 'EP $episode · $kind · ${_size(bytes)} verified',
    );
  }

  Future<int> _fetchBytes(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-4095');
      final response = await request.close().timeout(_proxyTimeout);
      var total = 0;
      await for (final chunk in response.timeout(_proxyTimeout)) {
        total += chunk.length;
        if (total >= 1024) break;
      }
      final ok = response.statusCode == 200 || response.statusCode == 206;
      return ok ? total : 0;
    } finally {
      client.close(force: true);
    }
  }

  static String _size(int bytes) =>
      bytes >= 1024 ? '${(bytes / 1024).toStringAsFixed(1)} KB' : '$bytes B';

  static String _short(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '');
    return text.length <= 90 ? text : '${text.substring(0, 90)}…';
  }
}

class _Attempt {
  const _Attempt({required this.episode, required this.detail});

  final int episode;
  final String detail;
}
