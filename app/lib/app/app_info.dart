/// Version name from `pubspec.yaml` (without the build number); a test keeps
/// both in sync.
const appVersion = '0.1.0';

/// `User-Agent` of every request to feed servers.
const userAgent = 'BlackholeCast/$appVersion';

/// Base URL of our server, set with
/// `--dart-define=BLACKHOLECAST_API_URL=http://<host>:8080`. Empty means no
/// server: search goes straight to iTunes.
const searchApiUrl = String.fromEnvironment('BLACKHOLECAST_API_URL');
