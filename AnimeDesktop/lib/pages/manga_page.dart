import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

import '../theme/app_theme.dart';

/// The Comix view is created only while the Manga route is active. Leaving the
/// route disposes the controller and its native WebView2 instance.
///
/// The page is deliberately full-bleed: the site is the interface, so the app
/// only contributes the sidebar and an ad blocker injected into every
/// document before the site's own scripts run.
class MangaPage extends StatefulWidget {
  const MangaPage({super.key});

  @override
  State<MangaPage> createState() => _MangaPageState();
}

class _MangaPageState extends State<MangaPage> {
  static const _home = 'https://comix.ws';

  /// Injected before the document is parsed, so ad frames never get a chance
  /// to load. It hides the usual ad containers, removes ad scripts and frames
  /// as they appear, and neutralises pop-up windows and alert-style redirects.
  static const _adBlockScript = '''
(function () {
  if (window.__animeAdBlock) return;
  window.__animeAdBlock = true;

  var AD_HOSTS = [
    'doubleclick.net', 'googlesyndication.com', 'googletagservices.com',
    'googletagmanager.com', 'google-analytics.com', 'adservice.google.com',
    'amazon-adsystem.com', 'adnxs.com', 'criteo.com', 'scorecardresearch.com',
    'popads.net', 'popcash.net', 'propellerads.com', 'propellerads.net',
    'onclickalgo.com', 'onclickads.net', 'onclckds.com', 'adsterra.com',
    'exoclick.com', 'exosrv.com', 'juicyads.com', 'hilltopads.net',
    'trafficjunky.net', 'trafficfactory.biz', 'mgid.com', 'taboola.com',
    'outbrain.com', 'zedo.com', 'revcontent.com', 'bidvertiser.com',
    'clickadu.com', 'adcash.com', 'a-ads.com', 'tsyndicate.com',
    'pushnami.com', 'push.house', 'sendpulse.com', 'onesignal.com',
    'histats.com', 'mc.yandex.ru', 'top100.im', 'adcolony.com',
    'adroll.com', 'smartadserver.com', 'pubmatic.com', 'rubiconproject.com',
    'sharethrough.com', 'spotxchange.com', 'teads.tv', 'tremorhub.com',
    'undertone.com', 'vidoomy.com', 'yieldmo.com'
  ];

  function isAdUrl(url) {
    if (!url) return false;
    try {
      var host = new URL(url, location.href).hostname.toLowerCase();
      for (var i = 0; i < AD_HOSTS.length; i++) {
        var blocked = AD_HOSTS[i];
        if (host === blocked || host.endsWith('.' + blocked)) return true;
      }
      return false;
    } catch (error) {
      return false;
    }
  }

  var SELECTORS = [
    'ins.adsbygoogle',
    '[id^="google_ads"]', '[id^="div-gpt-ad"]', '[id^="aswift_"]',
    '[id^="ad-slot"]', '[id^="ad_slot"]', '[id^="ads-"]', '[id^="ad-"]',
    '[id^="ads_"]', '[id^="ad_"]', '[id^="advert"]', '[id^="banner-ad"]',
    '[class^="ad-slot"]', '[class^="ad_slot"]', '[class*=" ad-slot"]',
    '[class^="adsbygoogle"]', '[class*=" adsbygoogle"]',
    '[class*="ad-banner"]', '[class*="ad_banner"]',
    '[class*="ad-container"]', '[class*="ad_container"]',
    '[class*="ad-wrapper"]', '[class*="ad_wrapper"]',
    '[class*="ad-placement"]', '[class*="advertisement"]',
    '[class*="sponsored-ad"]', '[aria-label="Advertisement"]',
    '[aria-label="advertisement"]', '[data-ad-slot]', '[data-ad-unit]',
    '[data-ad-client]', 'iframe[src*="doubleclick.net"]',
    'iframe[src*="googlesyndication.com"]', 'iframe[src*="adservice"]',
    'iframe[src*="adsterra"]', 'iframe[src*="exoclick"]',
    'iframe[src*="propellerads"]', 'iframe[src*="popads"]',
    'iframe[src*="mgid.com"]', 'iframe[src*="taboola"]',
    'iframe[id^="google_ads"]', 'iframe[name^="google_ads"]',
    'iframe[aria-label="Advertisement"]'
  ];

  function installCss() {
    if (document.getElementById('__anime_adblock_css')) return;
    var style = document.createElement('style');
    style.id = '__anime_adblock_css';
    style.textContent =
      SELECTORS.join(',') +
      '{display:none!important;visibility:hidden!important;' +
      'opacity:0!important;pointer-events:none!important;' +
      'width:0!important;height:0!important;}' +
      'body{overflow-x:hidden!important;}';
    (document.head || document.documentElement).appendChild(style);
  }

  function removeNode(node) {
    try {
      if (node && node.parentNode) node.parentNode.removeChild(node);
    } catch (error) {}
  }

  function sweep(root) {
    var scope = root && root.querySelectorAll ? root : document;
    try {
      var frames = scope.querySelectorAll('iframe, ins, embed, object');
      for (var i = 0; i < frames.length; i++) {
        var frame = frames[i];
        if (frame.__animeAdChecked) continue;
        frame.__animeAdChecked = true;
        var src = frame.src || frame.data || frame.getAttribute('data-src') || '';
        var isAdFrame =
          isAdUrl(src) ||
          frame.tagName === 'INS' ||
          frame.getAttribute('aria-label') === 'Advertisement' ||
          (frame.tagName === 'IFRAME' &&
            (frame.width === '0' || frame.height === '0'));
        if (isAdFrame) removeNode(frame);
      }

      var scripts = scope.querySelectorAll('script[src]');
      for (var s = 0; s < scripts.length; s++) {
        if (isAdUrl(scripts[s].src)) removeNode(scripts[s]);
      }

      var marked = scope.querySelectorAll(
        '[id^="ad-"], [id^="ads-"], [class^="ad-slot"], [class*="ad-banner"]'
      );
      for (var m = 0; m < marked.length; m++) {
        if (marked[m] !== document.body && marked[m] !== document.documentElement) {
          removeNode(marked[m]);
        }
      }
    } catch (error) {}
  }

  function boot() {
    installCss();
    sweep(document);
    try {
      var observer = new MutationObserver(function (records) {
        for (var i = 0; i < records.length; i++) {
          var added = records[i].addedNodes;
          for (var n = 0; n < added.length; n++) {
            var node = added[n];
            if (node.nodeType !== 1) continue;
            var tag = node.tagName;
            if (tag === 'SCRIPT') {
              if (isAdUrl(node.src)) removeNode(node);
              continue;
            }
            if (tag === 'IFRAME' || tag === 'INS' || tag === 'EMBED') {
              if (isAdUrl(node.src) || tag === 'INS') removeNode(node);
              continue;
            }
            if (isAdUrl(node.getAttribute && node.getAttribute('src'))) {
              removeNode(node);
              continue;
            }
            sweep(node);
          }
        }
      });
      observer.observe(document.documentElement, {
        childList: true,
        subtree: true
      });
    } catch (error) {}

    setInterval(function () {
      sweep(document);
    }, 1500);
  }

  // Pop-up windows are the most common ad vector on manga sites.
  try {
    window.open = function (url) {
      if (url && !isAdUrl(url)) {
        try {
          window.location.href = url;
        } catch (error) {}
      }
      return {
        closed: true,
        focus: function () {},
        blur: function () {},
        close: function () {},
        postMessage: function () {},
        location: { href: '', assign: function () {}, replace: function () {} }
      };
    };
  } catch (error) {}

  // Keep the site from navigating the reader away on a stray ad click.
  try {
    window.onbeforeunload = null;
  } catch (error) {}

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
    installCss();
  } else {
    boot();
  }
})();
''';

  late final WebviewController _controller = WebviewController();
  StreamSubscription<String>? _urlSub;
  StreamSubscription<LoadingState>? _loadingSub;
  String _currentUrl = _home;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_openComix());
  }

  Future<void> _openComix() async {
    try {
      await _controller.initialize();
      if (!mounted) return;
      _urlSub ??= _controller.url.listen((url) {
        if (url.isEmpty || url == 'about:blank') return;
        if (mounted) setState(() => _currentUrl = url);
      });
      _loadingSub ??= _controller.loadingState.listen((state) {
        if (!mounted) return;
        setState(() => _loading = state != LoadingState.none);
      });
      // Registered before the first navigation so the blocker also runs on
      // every page the reader opens inside the site.
      await _controller.addScriptToExecuteOnDocumentCreated(_adBlockScript);
      await _controller.loadUrl(_home);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _reload() async {
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      if (!_controller.value.isInitialized) {
        await _openComix();
        return;
      }
      await _controller.loadUrl(_currentUrl);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  /// The ad blocker is also attached to the live document, which covers a
  /// WebView2 session that was already initialised before the script existed.
  Future<void> _reapplyBlocker() async {
    try {
      if (_controller.value.isInitialized) {
        await _controller.executeScript(_adBlockScript);
      }
    } on Object {
      // The blocker is best-effort; never break the reader for it.
    }
  }

  @override
  void dispose() {
    unawaited(_urlSub?.cancel());
    unawaited(_loadingSub?.cancel());
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.animePalette;
    return ColoredBox(
      color: palette.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<WebviewValue>(
            valueListenable: _controller,
            builder: (context, value, _) {
              if (value.isInitialized) {
                return Webview(_controller);
              }
              if (_error != null) {
                return _MangaMessage(
                  palette: palette,
                  title: 'Could not open Comix',
                  text: _error!,
                  action: 'Retry',
                  onAction: _reload,
                );
              }
              return Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent,
                  ),
                ),
              );
            },
          ),
          if (_loading)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: palette.accent,
                  backgroundColor: Colors.transparent,
                ),
              ),
            ),
          if (_error != null && _controller.value.isInitialized)
            Positioned(
              left: 0,
              right: 0,
              bottom: 18,
              child: Center(
                child: _RetryPill(
                  palette: palette,
                  onTap: () {
                    _reapplyBlocker();
                    _reload();
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MangaMessage extends StatelessWidget {
  const _MangaMessage({
    required this.palette,
    required this.title,
    required this.text,
    required this.action,
    required this.onAction,
  });

  final AnimePalette palette;
  final String title;
  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.language_rounded, size: 30, color: palette.textMuted),
          const SizedBox(height: 12),
          Text(
            title,
            style: TextStyle(
              color: palette.text,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.textMuted,
              fontSize: 11.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );
}

class _RetryPill extends StatelessWidget {
  const _RetryPill({required this.palette, required this.onTap});

  final AnimePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xD90A0A0D),
    borderRadius: BorderRadius.circular(50),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.refresh_rounded, size: 16, color: palette.accent),
            const SizedBox(width: 8),
            Text(
              'Reload page',
              style: TextStyle(
                color: palette.text,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
