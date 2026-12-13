import 'dart:async';

import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [PodcastPlaybackSettingsRepository] for player and widget
/// tests; validates like the real one and records every write.
class FakePodcastPlaybackSettingsRepository
    implements PodcastPlaybackSettingsRepository {
  final _values = <Uri, PodcastPlaybackSettings>{};
  final _changes = StreamController<Uri>.broadcast();
  final speedCalls = <(Uri, double?)>[];
  final skipIntroCalls = <(Uri, int)>[];
  final skipOutroCalls = <(Uri, int)>[];
  final trimCalls = <(Uri, TrimLevel?)>[];
  final boostCalls = <(Uri, bool?)>[];
  final sponsorCalls = <(Uri, bool?)>[];
  final autoTranscribeCalls = <(Uri, AutoTranscribe?)>[];
  final episodeSortCalls = <(Uri, EpisodeSort?)>[];

  /// Number of [watch] streams currently listened to.
  int get activeWatchers => _watchers;
  var _watchers = 0;

  PodcastPlaybackSettings of(Uri feedUrl) =>
      _values[normalizeFeedUrl(feedUrl)] ?? const PodcastPlaybackSettings();

  /// Stores [settings] as if another device (or an earlier write) had.
  void seed(Uri feedUrl, PodcastPlaybackSettings settings) {
    final key = normalizeFeedUrl(feedUrl);
    _values[key] = settings;
    _changes.add(key);
  }

  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) {
    final key = normalizeFeedUrl(feedUrl);
    late final StreamController<PodcastPlaybackSettings> controller;
    StreamSubscription<Uri>? sub;
    controller = StreamController<PodcastPlaybackSettings>(
      onListen: () {
        _watchers++;
        controller.add(of(key));
        sub = _changes.stream
            .where((k) => k == key)
            .listen((_) => controller.add(of(key)));
      },
      onCancel: () {
        _watchers--;
        unawaited(sub?.cancel());
      },
    );
    return controller.stream;
  }

  @override
  Future<void> setSpeed(Uri feedUrl, double? speed) async {
    speedCalls.add((feedUrl, speed));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: speed == null ? null : normalizeSpeed(speed),
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: old.trimLevel,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: old.autoTranscribe,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setSkipIntro(Uri feedUrl, int seconds) async {
    skipIntroCalls.add((feedUrl, seconds));
    if (!isSkipSeconds(seconds)) throw ArgumentError.value(seconds);
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: seconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: old.trimLevel,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: old.autoTranscribe,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setSkipOutro(Uri feedUrl, int seconds) async {
    skipOutroCalls.add((feedUrl, seconds));
    if (!isSkipSeconds(seconds)) throw ArgumentError.value(seconds);
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: seconds,
        trimLevel: old.trimLevel,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: old.autoTranscribe,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setTrimLevel(Uri feedUrl, TrimLevel? level) async {
    trimCalls.add((feedUrl, level));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: level,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: old.autoTranscribe,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setVoiceBoost(Uri feedUrl, bool? enabled) async {
    boostCalls.add((feedUrl, enabled));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: old.trimLevel,
        voiceBoost: enabled,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: old.autoTranscribe,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setSkipSponsorChapters(Uri feedUrl, bool? enabled) async {
    sponsorCalls.add((feedUrl, enabled));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: old.trimLevel,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: enabled,
        autoTranscribe: old.autoTranscribe,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setAutoTranscribe(Uri feedUrl, AutoTranscribe? choice) async {
    autoTranscribeCalls.add((feedUrl, choice));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: old.trimLevel,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: choice,
        episodeSort: old.episodeSort,
      ),
    );
  }

  @override
  Future<void> setEpisodeSort(Uri feedUrl, EpisodeSort? sort) async {
    episodeSortCalls.add((feedUrl, sort));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
        trimLevel: old.trimLevel,
        voiceBoost: old.voiceBoost,
        skipSponsorChapters: old.skipSponsorChapters,
        autoTranscribe: old.autoTranscribe,
        episodeSort: sort,
      ),
    );
  }
}
