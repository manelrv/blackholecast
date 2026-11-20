# BlackholeCast app

Flutter client for iOS and Android. See the [root README](../README.md) for setup and [lib/README.md](lib/README.md) for the code layout.

```sh
flutter pub get   # also generates lib/l10n/generated from the ARB files
flutter analyze
flutter test
flutter run
```

Podcast search uses iTunes by default. To search through our server, pass its URL and, when the server requires one, the app token as dart-defines (never commit a real token; it ships inside the app, so it is not a private secret):

```sh
export BLACKHOLECAST_API_URL='https://your-server.example'
export BLACKHOLECAST_APP_TOKEN='your-app-token'   # never commit a real value

flutter run \
  --dart-define=BLACKHOLECAST_API_URL="$BLACKHOLECAST_API_URL" \
  --dart-define=BLACKHOLECAST_APP_TOKEN="$BLACKHOLECAST_APP_TOKEN"
flutter build apk --release \
  --dart-define=BLACKHOLECAST_API_URL="$BLACKHOLECAST_API_URL" \
  --dart-define=BLACKHOLECAST_APP_TOKEN="$BLACKHOLECAST_APP_TOKEN"
```

Without `BLACKHOLECAST_API_URL` the app never calls our server. If the server answers 401 (missing or wrong token) the app falls back to iTunes like any other server failure.
