/// Settings for the services this build talks to directly.
///
/// Everything runs client-side: AniList sign-in uses the OAuth implicit grant
/// with only the public application id below, and accounts and anime lists
/// stay on the device.
class AppConfig {
  const AppConfig._();

  /// AniList application id. Register
  /// [anilistRedirect] as the redirect URL of that application.
  static const anilistClientId = '59258';

  /// Loopback address AniList sends the browser back to. Both desktop and
  /// Android listen here, so the authorisation request and browser redirect
  /// use the same registered redirect URL.
  static const anilistRedirect = 'http://127.0.0.1:43821/callback';

  static bool get hasAniList => anilistClientId.trim().isNotEmpty;
}
