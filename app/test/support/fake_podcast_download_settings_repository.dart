import 'dart:async';

import 'package:blackholecast/domain/podcast_download_settings.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [PodcastDownloadSettingsRepository] for widget tests; the call
/// lists record every write.
class FakePodcastDownloadSettingsRepository
    implements PodcastDownloadSettingsRepository {
  final _values = <Uri, PodcastDownloadSettings>{};
  final _changes = StreamController<Uri>.broadcast();
  final autoDownloadCalls = <(Uri, bool)>[];
  final keepLimitCalls = <(Uri, int)>[];

  PodcastDownloadSettings of(Uri feedUrl) =>
      _values[normalizeFeedUrl(feedUrl)] ?? const PodcastDownloadSettings();

  void seed(Uri feedUrl, PodcastDownloadSettings settings) {
    _values[normalizeFeedUrl(feedUrl)] = settings;
    _changes.add(normalizeFeedUrl(feedUrl));
  }

  @override
  Stream<PodcastDownloadSettings> watch(Uri feedUrl) {
    final key = normalizeFeedUrl(feedUrl);
    late final StreamController<PodcastDownloadSettings> controller;
    StreamSubscription<Uri>? sub;
    controller = StreamController<PodcastDownloadSettings>(
      onListen: () {
        controller.add(of(key));
        sub = _changes.stream
            .where((k) => k == key)
            .listen((_) => controller.add(of(key)));
      },
      // Not returned: a future from the root zone would never complete under
      // the test clock, so `watch(...).first` would hang.
      onCancel: () => unawaited(sub?.cancel()),
    );
    return controller.stream;
  }

  @override
  Future<void> setAutoDownload(Uri feedUrl, bool enabled) async {
    autoDownloadCalls.add((feedUrl, enabled));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastDownloadSettings(autoDownload: enabled, keepLimit: old.keepLimit),
    );
  }

  @override
  Future<void> setKeepLimit(Uri feedUrl, int limit) async {
    keepLimitCalls.add((feedUrl, limit));
    if (!keepLimitOptions.contains(limit)) throw ArgumentError.value(limit);
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastDownloadSettings(autoDownload: old.autoDownload, keepLimit: limit),
    );
  }
}
