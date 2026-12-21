/// Publishes what the home-screen widgets show (Android, S2 and S4 of
/// `odd/tasks/widgets.md`; iOS, S2 to S5 of `odd/tasks/ios-widgets.md`).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../../domain/episode_list.dart' show displayEpisodeTitle;
import '../../domain/episode_player.dart';
import '../../domain/playback_settings.dart' show defaultSkipForward;
import '../../l10n/generated/app_localizations.dart';
import '../../domain/queue_repository.dart';
import 'widget_artwork.dart';

export 'widget_artwork.dart'
    show FileWidgetArtwork, WidgetArtwork, appGroupDirectory;

/// Preference keys shared with the Kotlin widget providers
/// (`app/android/.../widget/WidgetData.kt`) and the Swift widget extension
/// (`app/ios/BlackholeCastWidgets/WidgetData.swift`). Only these are ever
/// stored.
abstract final class WidgetKeys {
  static const hasEpisode = 'has_episode';
  static const title = 'title';
  static const podcast = 'podcast';
  static const playing = 'playing';
  static const positionMs = 'position_ms';
  static const durationMs = 'duration_ms';
  static const nextTitle = 'next_title';
  static const skipForwardSeconds = 'skip_forward_s';
  static const artworkPath = 'artwork_path';
  static const publishedAtMs = 'published_at_ms';

  /// A live station is loaded (D52): the widget shows `title` (the station)
  /// over `podcast` (the stream's title, or "En directo"), with play and
  /// pause only and no progress. Stored only while live: the publish that
  /// ends it removes the key (a null value removes it).
  static const live = 'live';

  // The words the iOS widget shows, in the app's language (from the ARB
  // files): the extension has no user-facing strings of its own.
  static const labelNothingPlaying = 'label_nothing_playing';
  static const labelOpenApp = 'label_open_app';
  static const labelUpNext = 'label_up_next';
  static const labelPlaying = 'label_playing';
  static const labelPaused = 'label_paused';
  static const labelPlay = 'label_play';
  static const labelPause = 'label_pause';
  static const labelSkipForward = 'label_skip_forward';
  static const labelElapsed = 'label_elapsed';

  /// A template: the widget replaces `{time}` with the formatted time.
  static const labelRemaining = 'label_remaining';
}

/// The App Group the app and the iOS widget extension share
/// (`ios/Runner/Runner.entitlements`, `ios/BlackholeCastWidgets/`).
const iosAppGroupId = 'group.com.blackholecast.app';

/// The `kind` of the one iOS widget (all sizes and lock-screen accessories).
const iosWidgetKind = 'BlackholeCastPlayer';

/// Where the widget's data goes.
abstract interface class WidgetSink {
  /// Stores [values]; a null value removes the key.
  Future<void> save(Map<String, Object?> values);

  /// Whether at least one BlackholeCast widget is on a home screen. While
  /// none is, nothing is downloaded or stored.
  Future<bool> hasWidgets();

  /// Asks the launcher to redraw the widgets.
  Future<void> refresh();
}

/// The widget providers' Kotlin class names (package-qualified).
const widgetProviders = [
  'com.blackholecast.app.widget.CompactWidgetProvider',
  'com.blackholecast.app.widget.LargeWidgetProvider',
];

const _appPackage = 'com.blackholecast.app';

/// Whether [className] (as home_widget reports it: Android's
/// `ComponentName.shortClassName`, which drops the package prefix when the
/// class is inside it, e.g. `.widget.CompactWidgetProvider`) is one of ours.
bool isOurWidgetProvider(String? className) {
  if (className == null) return false;
  final qualified = className.startsWith('.')
      ? '$_appPackage$className'
      : className;
  return widgetProviders.contains(qualified);
}

/// [WidgetSink] over the `home_widget` plugin. On iOS the data goes to the
/// App Group's `UserDefaults` and a refresh reloads the WidgetKit timelines
/// of [iosWidgetKind].
class HomeWidgetSink implements WidgetSink {
  const HomeWidgetSink({this.platform});

  /// The platform to act for; the one the app runs on when null.
  final TargetPlatform? platform;

  bool get _ios => (platform ?? defaultTargetPlatform) == TargetPlatform.iOS;

  @override
  Future<void> save(Map<String, Object?> values) async {
    if (_ios) await HomeWidget.setAppGroupId(iosAppGroupId);
    for (final entry in values.entries) {
      await HomeWidget.saveWidgetData<Object?>(entry.key, entry.value);
    }
  }

  @override
  Future<bool> hasWidgets() async {
    final installed = await HomeWidget.getInstalledWidgets();
    if (_ios) return installed.any((w) => w.iOSKind == iosWidgetKind);
    return installed.any((w) => isOurWidgetProvider(w.androidClassName));
  }

  @override
  Future<void> refresh() async {
    if (_ios) {
      await HomeWidget.updateWidget(iOSName: iosWidgetKind);
      return;
    }
    for (final name in widgetProviders) {
      await HomeWidget.updateWidget(qualifiedAndroidName: name);
    }
  }
}

/// How often progress alone is published while playing.
const widgetProgressInterval = Duration(seconds: 15);

/// Watches the player, the queue head and the skip-forward setting and keeps
/// the widget's data current.
///
/// Published at once: a load, play, pause, seek, a new queue head, a new skip
/// setting and the empty state. Progress alone goes out at most once per
/// [progressInterval] and only while playing. Only the title, podcast title,
/// playing flag, position, duration, next title, skip seconds and the artwork
/// file path are stored: never a feed, enclosure or image URL, or a token.
/// Failures of the widget side are ignored; a publish that failed is retried
/// at the next state change. While no widget is installed nothing is
/// downloaded or stored: the installation is checked again at each publish
/// (no timer polls) and when the app resumes ([onAppResumed]).
class WidgetPublisher {
  WidgetPublisher({
    required EpisodePlayer player,
    required Stream<List<QueueEntry>> queue,
    required Stream<int> skipForward,
    Stream<AppLocalizations>? labels,
    required this.sink,
    required this.artwork,
    DateTime Function()? now,
    this.progressInterval = widgetProgressInterval,
    this.progressReloadInterval,
  }) : _now = now ?? DateTime.now {
    _subs = [
      queue.listen((entries) {
        final head = entries.firstOrNull;
        _nextGuid = head?.episode.guid;
        _nextTitle = head == null
            ? null
            : displayEpisodeTitle(head.podcast.title, head.episode.title);
        _changed();
      }, onError: (_) {}),
      skipForward.listen((s) {
        _skip = s;
        _changed();
      }, onError: (_) {}),
      if (labels != null)
        labels.listen((l) {
          _l10n = l;
          _changed();
        }, onError: (_) {}),
      player.states.listen((s) {
        _state = s;
        _changed();
      }),
    ];
    _state = player.state;
    _changed();
  }

  final WidgetSink sink;
  final WidgetArtwork artwork;
  final DateTime Function() _now;
  final Duration progressInterval;

  /// How often progress alone asks the widget to redraw. Null: at every
  /// publish (Android's RemoteViews cannot move on by themselves). On iOS the
  /// widget moves the ring and the times on by itself from the published
  /// position (time-based views), so a progress publish only saves the data
  /// and a reload is spent every [progressReloadInterval], enough to keep the
  /// widget's idea of "still playing" fresh: WidgetKit budgets reloads, and a
  /// pause must find one left. Play, pause, seek, load, queue and language
  /// changes always reload.
  final Duration? progressReloadInterval;
  DateTime? _reloadedAt;
  late final List<StreamSubscription<Object?>> _subs;

  PlaybackState _state = PlaybackState.idle;
  String? _nextGuid;
  String? _nextTitle;
  int? _skip;
  AppLocalizations? _l10n;

  /// The widget may hold `live`: the last save that reached it set it, or a
  /// previous run of the app did (the native prefs outlive the process), so it
  /// starts true. Decided when the write runs, not when it is queued.
  var _liveStored = true;

  Map<String, Object?>? _published;
  DateTime? _publishedAt;
  Uri? _artworkUrl;
  String? _artworkPath;
  var _artworkLoad = 0;
  var _artworkStarted = false;
  var _disposed = false;
  Future<void> _writes = Future.value();

  Uri? get _wantedArtwork {
    final e = _state.episode;
    if (e == null) return null;
    return e.imageUrl ?? _state.podcast?.imageUrl;
  }

  /// The widget's words in the app's language; empty until [labels] gave one
  /// (the Android widget has its own resources and passes none).
  Map<String, Object?> _labels() {
    final l = _l10n;
    if (l == null) return const {};
    return {
      WidgetKeys.labelNothingPlaying: l.widgetNothingPlaying,
      WidgetKeys.labelOpenApp: l.widgetOpenApp,
      WidgetKeys.labelUpNext: l.widgetUpNext,
      WidgetKeys.labelPlaying: l.widgetPlaying,
      WidgetKeys.labelPaused: l.widgetPaused,
      WidgetKeys.labelPlay: l.playerPlay,
      WidgetKeys.labelPause: l.playerPause,
      WidgetKeys.labelSkipForward: l.playerForward(_skip ?? defaultSkipForward),
      WidgetKeys.labelElapsed: l.widgetElapsed,
      WidgetKeys.labelRemaining: l.widgetRemaining('{time}'),
    };
  }

  Map<String, Object?> _content() {
    return {..._episodeContent(), ..._labels()};
  }

  Map<String, Object?> _episodeContent() {
    final episode = _state.episode;
    if (episode != null && _state.live) {
      return {
        WidgetKeys.hasEpisode: true,
        WidgetKeys.title: episode.title,
        // Without labels (Android) the widget says "Live" in its own language.
        WidgetKeys.podcast: _state.liveTitle ?? _l10n?.playerLive,
        WidgetKeys.playing: _state.playing,
        WidgetKeys.positionMs: null,
        WidgetKeys.durationMs: null,
        WidgetKeys.nextTitle: null,
        WidgetKeys.skipForwardSeconds: null,
        WidgetKeys.artworkPath: _artworkPath,
        WidgetKeys.live: true,
      };
    }
    if (episode == null) {
      return {
        WidgetKeys.hasEpisode: false,
        WidgetKeys.title: null,
        WidgetKeys.podcast: null,
        WidgetKeys.playing: false,
        WidgetKeys.positionMs: null,
        WidgetKeys.durationMs: null,
        WidgetKeys.nextTitle: null,
        WidgetKeys.artworkPath: null,
        if (_skip != null) WidgetKeys.skipForwardSeconds: _skip,
      };
    }
    return {
      WidgetKeys.hasEpisode: true,
      WidgetKeys.title: displayEpisodeTitle(
        _state.podcast?.title ?? '',
        episode.title,
      ),
      WidgetKeys.podcast: _state.podcast?.title,
      WidgetKeys.playing: _state.playing,
      WidgetKeys.positionMs: _state.position.inMilliseconds,
      WidgetKeys.durationMs: _state.duration?.inMilliseconds,
      WidgetKeys.nextTitle: _nextGuid == episode.guid ? null : _nextTitle,
      WidgetKeys.skipForwardSeconds: _skip,
      WidgetKeys.artworkPath: _artworkPath,
    };
  }

  /// Everything but the progress: a difference here is published at once.
  static bool _sameShape(Map<String, Object?> a, Map<String, Object?> b) {
    for (final key in {...a.keys, ...b.keys}) {
      if (key == WidgetKeys.positionMs) continue;
      if (a[key] != b[key]) return false;
    }
    return true;
  }

  void _changed() {
    if (_disposed) return;
    final wanted = _wantedArtwork;
    if (wanted != _artworkUrl) {
      _artworkUrl = wanted;
      _artworkPath = null;
      _artworkStarted = false;
      _artworkLoad++;
    }
    final content = _content();
    final previous = _published;
    final seeked = previous != null && _lastSeek != _state.seekCount;
    _lastSeek = _state.seekCount;
    // A new load is a change even when every displayed field is the same (a
    // "Bonus" episode after another): told by the player's load id, which is
    // never published.
    final newLoad = _lastLoadId != _state.loadId;
    _lastLoadId = _state.loadId;
    final immediate =
        previous == null || !_sameShape(previous, content) || seeked || newLoad;
    var reload = true;
    if (!immediate) {
      final due =
          _state.playing &&
          _publishedAt != null &&
          _now().difference(_publishedAt!) >= progressInterval &&
          (_state.live ||
              previous[WidgetKeys.positionMs] !=
                  content[WidgetKeys.positionMs]);
      if (!due) return;
      final every = progressReloadInterval;
      reload =
          every == null ||
          _reloadedAt == null ||
          _now().difference(_reloadedAt!) >= every;
    }
    _publish(content, reload: reload);
  }

  int _lastSeek = 0;
  int _lastLoadId = 0;

  void _publish(Map<String, Object?> content, {required bool reload}) {
    _published = content;
    _publishedAt = _now();
    final publishedAtMs = _publishedAt!.millisecondsSinceEpoch;
    _writes = _writes.then((_) async {
      try {
        if (_disposed) return;
        final stamped = {
          ...content,
          WidgetKeys.publishedAtMs: publishedAtMs,
          // The widget may still hold `live`: remove it.
          if (_liveStored && content[WidgetKeys.live] != true)
            WidgetKeys.live: null,
        };
        // Nothing to feed: no timer looks again. The next publish asks the
        // system anew (a state change, progress while playing) and so does
        // [onAppResumed].
        if (!await sink.hasWidgets()) return;
        _startArtwork();
        await sink.save(stamped);
        _liveStored = content[WidgetKeys.live] == true;
        if (reload) {
          await sink.refresh();
          _reloadedAt = _now();
        }
      } catch (e) {
        debugPrint('Widget update failed (${e.runtimeType}).');
        // Not delivered: the next change publishes again.
        if (identical(_published, content)) _published = null;
      }
    });
  }

  /// Starts the download of the wanted image, once, and only when a widget
  /// exists to show it.
  void _startArtwork() {
    final url = _artworkUrl;
    if (url == null || _artworkStarted) return;
    _artworkStarted = true;
    unawaited(_loadArtwork(url, _artworkLoad));
  }

  Future<void> _loadArtwork(Uri url, int load) async {
    String? path;
    try {
      path = await artwork.fetch(
        url,
        isCurrent: () => !_disposed && load == _artworkLoad,
      );
    } catch (_) {}
    if (_disposed || load != _artworkLoad) return;
    _artworkPath = path;
    if (path != null) _changed();
  }

  /// Completes once what the player has done so far is saved and its reload
  /// asked for (a short pause lets the player's state event arrive first).
  /// For the widget buttons: the system reloads the widget when an intent
  /// ends, and by then the new state must already be stored.
  Future<void> settled() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await _writes;
  }

  /// Asks the system again whether a widget exists and, when one does,
  /// publishes the current state. A widget is added from the launcher, so the
  /// app is in the background and then resumes; this is the trigger for a
  /// widget added while nothing was playing.
  void onAppResumed() {
    if (_disposed) return;
    _published = null;
    _changed();
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final s in _subs) {
      await s.cancel();
    }
  }
}
