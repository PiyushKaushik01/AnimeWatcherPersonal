/// Hosted services this build talks to.
///
/// Both values are public client credentials: a Supabase publishable key is
/// designed to be shipped inside an app, and AniList's authorisation-code flow
/// needs only the client id in the build. The app secret is never shipped: the
/// code is exchanged by the `anilist-token` Edge Function, which keeps the
/// secret in Supabase's own environment.
class AppConfig {
  const AppConfig._();

  /// Supabase project that hosts watch party presence, chat and accounts.
  static const supabaseUrl = 'https://qsltdtnsuzldgdnwapki.supabase.co';

  /// Public publishable key for [supabaseUrl].
  ///
  /// Row-level security limits this key to the app's own tables.
  static const supabaseAnonKey =
      'sb_publishable_n_qD5camIbMMDCHF0qzVTw_7uRa8Y0j';

  /// AniList application id. Register
  /// [anilistRedirect] as the redirect URL of that application.
  static const anilistClientId = '59258';

  /// Loopback address AniList sends the browser back to.
  static const anilistRedirect = 'http://127.0.0.1:43821/callback';

  /// Custom scheme Android sends the browser back to. Register this redirect
  /// URL on the AniList application in addition to the loopback address.
  static const anilistMobileRedirect = 'animewatcher://anilist-callback';

  /// Edge Function that trades an AniList code for a token server-side.
  static const anilistTokenFunction = 'anilist-token';

  /// Optional direct-exchange secret for local builds only:
  /// `flutter build windows --dart-define=ANILIST_CLIENT_SECRET=…`.
  /// Normal builds leave this empty and use [anilistTokenFunction].
  static const anilistClientSecret = String.fromEnvironment(
    'ANILIST_CLIENT_SECRET',
  );

  static bool get hasSupabase =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  static bool get hasAniList => anilistClientId.trim().isNotEmpty;
}
