/// Version name from `pubspec.yaml` (without the build number); a test keeps
/// both in sync.
const appVersion = '0.1.0';

/// Build number from `pubspec.yaml` (the part after `+`); a test keeps both in
/// sync.
const appBuild = 11;

/// Where "Report a problem" sends the message.
const reportAddress = 'hola@blackholecast.com';

/// `User-Agent` of every request to feed servers.
const userAgent = 'BlackholeCast/$appVersion';

/// Base URL of our server, set with
/// `--dart-define=BLACKHOLECAST_API_URL=http://<host>:8080`. Empty means no
/// server: search goes straight to iTunes.
const searchApiUrl = String.fromEnvironment('BLACKHOLECAST_API_URL');

/// App token for our server, set with
/// `--dart-define=BLACKHOLECAST_APP_TOKEN=<token>` and sent as `X-App-Token`
/// when non-empty. It ships inside the app, so it is not a private secret; it
/// is never logged.
const searchAppToken = String.fromEnvironment('BLACKHOLECAST_APP_TOKEN');

/// `--dart-define=BLACKHOLECAST_ALLOW_CLEARTEXT_ACCOUNTS=true` lets *debug*
/// builds use accounts with an `http` API URL (a development server on the
/// local network). Ignored in profile and release builds.
const accountsAllowCleartextRequested = bool.fromEnvironment(
  'BLACKHOLECAST_ALLOW_CLEARTEXT_ACCOUNTS',
);
