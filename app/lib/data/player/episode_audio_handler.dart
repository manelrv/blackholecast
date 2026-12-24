import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
// audio_service's `subscribeToChildren` returns an rxdart stream; rxdart is
// its dependency and is not declared in our pubspec.
import 'package:rxdart/rxdart.dart' show BehaviorSubject, ValueStream;

import '../../domain/browse_source.dart';
import '../../domain/browse_tree.dart';
import '../../domain/episode_list.dart' show displayEpisodeTitle;
import '../../domain/episode_player.dart';
import '../../domain/last_station.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/radio_station.dart';
import '../../domain/queue_advancer.dart';
import '../radio/last_station_store.dart';
import 'browse_media_items.dart';
import 'radio_browse_source.dart';

/// The rewind control: audio_service's [audio.MediaControl.rewind] with a
/// circular seek-back arrow. The default double triangle reads as "previous
/// episode" in the notification (inbox I37). No number in the icon: the
/// seconds follow the user's setting.
const skipBackControl = audio.MediaControl(
  androidIcon: 'drawable/ic_notification_skip_back',
  label: 'Rewind',
  action: audio.MediaAction.rewind,
);

/// The fast-forward control, with a circular seek-forward arrow; see
/// [skipBackControl].
const skipForwardControl = audio.MediaControl(
  androidIcon: 'drawable/ic_notification_skip_forward',
  label: 'Fast Forward',
  action: audio.MediaAction.fastForward,
);

/// Name of the custom action behind the Android "next episode" control.
const nextEpisodeActionName = 'nextEpisode';

/// The Android control that plays the next queued episode. A custom action,
/// not `skipToNext`: audio_service gives `skipToNext` no origin (the
/// notification button may arrive as a media key, a car as a transport
/// command), so only a custom action cannot be mistaken for the headset or car
/// next button, which follow the buttons setting.
final nextEpisodeControl = audio.MediaControl.custom(
  androidIcon: 'drawable/audio_service_skip_next',
  label: 'Next episode',
  name: nextEpisodeActionName,
);

/// Name of the custom action behind the Android "bookmark" control.
const bookmarkActionName = 'bookmark';

/// The Android control that saves a bookmark at the current position (S4a).
/// A custom action: audio_service 0.18 never enables iOS's
/// `MPRemoteCommandCenter.bookmarkCommand` (it disables it on setup and the
/// plugin has no path to it, a `TODO` in `AudioServicePlugin.m`), and on iOS
/// every [audio.MediaControl] becomes a standard lock-screen command, so this
/// control is for Android's notification only. The label is the accessibility
/// text of the notification action, in English like [nextEpisodeControl]'s.
///
/// Visible in the notification from Android 13 only: on API 26 to 32 audio_service
/// 0.18.19 draws just the native actions (play, pause, stop, skip, ...), whose
/// key events are indistinguishable from a headset button, so a custom control
/// cannot be shown there without patching the plugin (the same limit as
/// [nextEpisodeControl]). The control still reaches the media session.
final bookmarkMediaControl = audio.MediaControl.custom(
  androidIcon: 'drawable/ic_bookmark_notification',
  label: 'Bookmark',
  name: bookmarkActionName,
);

/// Name of the custom action behind the Android "speed" control.
const speedActionName = 'cycleSpeed';

/// The Android control that cycles the playback speed through
/// [speedPresets] (S6: the car's Now Playing speed button on CarPlay, the same
/// on Android Auto). A custom action, so it reaches the media session that
/// Android Auto reads; it is never part of the compact notification view. The
/// icon draws [speed] when it is a preset (Android Auto and the notification
/// never draw the label), the plain gauge otherwise; the label (the
/// accessibility text) shows [speed] and the next press moves on. English like
/// the other custom controls.
audio.MediaControl speedMediaControl(double speed) {
  final text = speed.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  final preset = speedPresets.where((p) => (p - speed).abs() <= 0.001);
  final icon = preset.isEmpty
      ? 'ic_speed_notification'
      : 'ic_speed_${_speedIconName(preset.first)}';
  return audio.MediaControl.custom(
    androidIcon: 'drawable/$icon',
    label: 'Speed ${text}x',
    name: speedActionName,
  );
}

/// "1x", "1_5x": the drawable name part of a preset (`ic_speed_1_5x`).
String _speedIconName(double preset) =>
    '${preset.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '').replaceAll('.', '_')}x';

/// The speed after [current] in [speedPresets]: the first preset above it, the
/// first preset when none is.
double nextSpeedPreset(double current) {
  for (final preset in speedPresets) {
    if (preset > current + 0.001) return preset;
  }
  return speedPresets.first;
}

/// The system media item for [state]; null while nothing is loaded.
///
/// The id is the episode's browse id (`browseEpisodeId`: no URL, so no token
/// reaches the system), the artist the podcast title and the album the
/// podcast author, left out when it is empty or the podcast title again: the
/// iPhone lock screen shows only the title and the artist, so the podcast must
/// be the artist. A file of My files keeps its tags (its podcast's title is
/// the album tag and its author the artist tag). The art is the episode
/// image, else the podcast cover (`browseArtUri`: none when its URL carries a
/// login or a token). The title is the episode's with a leading podcast name
/// dropped, as in the lists (`displayEpisodeTitle`); while a chapter with a
/// title plays (S8) it is "Chapter \u2014 Episode". The chapter's own image is
/// not used: the art would flicker on every chapter.
///
/// A station (D52) is the station's name over the title the stream sends (the
/// artist line), or [liveLabel] ("Live") while it sends none; its logo is the
/// art; no album, no duration.
audio.MediaItem? mediaItemFor(
  PlaybackState state, {
  String liveLabel = 'Live',
}) {
  final episode = state.episode;
  if (episode == null) return null;
  final station = state.station;
  if (station != null) {
    return audio.MediaItem(
      id: radioMediaId(station.id),
      title: station.name,
      artist: state.liveTitle ?? liveLabel,
      artUri: browseArtUri(episode.imageUrl),
    );
  }
  final podcast = state.podcast;
  final chapter = state.chapter;
  final title = displayEpisodeTitle(podcast?.title ?? '', episode.title);
  final author = podcast?.author?.trim();
  final repeatsPodcast =
      author != null &&
      author.toLowerCase() == podcast?.title.trim().toLowerCase();
  final byline = author == null || author.isEmpty || repeatsPodcast
      ? null
      : author;
  final localFile = isLocalFeedUrl(podcast?.feedUrl);
  return audio.MediaItem(
    // The browse id of the episode (Android Auto marks the playing item by
    // it), never the enclosure URL, which may carry a token.
    id: browseEpisodeId(podcast?.feedUrl ?? Uri(), episode.guid),
    title: chapter == null || chapter.title.isEmpty
        ? title
        : '${chapter.title} \u2014 $title',
    album: localFile ? podcast?.title : byline,
    artist: localFile ? byline : podcast?.title,
    artUri: _artFor(episode.imageUrl ?? podcast?.imageUrl, podcast),
    duration: state.duration,
  );
}

/// The art of the system's now-playing item. The cover saved from a file of My
/// files (I42) is the app's own `file:` URL, which the media session reads;
/// [browseArtUri] drops such URLs because a car (another process) cannot.
Uri? _artFor(Uri? url, Podcast? podcast) =>
    url != null && url.scheme == 'file' && isLocalFeedUrl(podcast?.feedUrl)
    ? url
    : browseArtUri(url);

/// `PlaybackStateCompat.PLAYBACK_POSITION_UNKNOWN` (-1 ms): the session has no
/// position to show.
const positionUnknown = Duration(milliseconds: -1);

/// The system playback state for [state]: controls, actions, processing state
/// and position. Nothing loaded is idle, without controls.
///
/// With [nextControl] the [nextEpisodeControl] (a custom action) follows
/// fast-forward. With [bookmarkControl] the [bookmarkMediaControl] follows and
/// with [speedControl] the [speedMediaControl] is last. All are Android only:
/// on iOS a control turns into a lock-screen command, and the lock screen
/// stays on ±seconds. With [queueControl] the session accepts
/// skip-to-queue-item (the Android Auto queue); it adds no button.
///
/// With [liveUnknownPosition] a station publishes `PLAYBACK_POSITION_UNKNOWN`
/// (-1) as its position: Android's media session otherwise extrapolates a
/// position from 0 and Android Auto draws a progress bar ("0:05 / 0:00") for a
/// stream with no duration. Android only: iOS would take -1 as elapsed time.
///
/// The system may always ask for a speed ([audio.MediaAction.setSpeed]): on
/// iOS that enables `changePlaybackRateCommand`, which CarPlay's Now Playing
/// speed button drives; Android adds no button for it.
audio.PlaybackState playbackStateFor(
  PlaybackState state, {
  bool nextControl = false,
  bool bookmarkControl = false,
  bool speedControl = false,
  bool queueControl = false,
  bool liveUnknownPosition = false,
}) {
  if (state.episode == null) {
    return audio.PlaybackState(
      processingState: audio.AudioProcessingState.idle,
    );
  }
  final waiting = state.waitingForNetwork;
  final failed = !waiting && state.error != null;
  final playing = waiting || (state.playing && !failed);
  if (state.live) {
    // Live: play or pause only. No seek, skip, speed, queue, bookmark.
    return audio.PlaybackState(
      controls: [
        if (playing) audio.MediaControl.pause else audio.MediaControl.play,
      ],
      systemActions: const {},
      androidCompactActionIndices: const [0],
      processingState: waiting
          ? audio.AudioProcessingState.buffering
          : failed
          ? audio.AudioProcessingState.error
          : state.loading
          ? audio.AudioProcessingState.loading
          : audio.AudioProcessingState.ready,
      playing: playing,
      updatePosition: liveUnknownPosition ? positionUnknown : Duration.zero,
      errorMessage: failed ? '${state.error}' : null,
    );
  }
  final processingState = waiting
      ? audio.AudioProcessingState.buffering
      : failed
      ? audio.AudioProcessingState.error
      : state.completed
      ? audio.AudioProcessingState.completed
      : state.loading
      ? audio.AudioProcessingState.loading
      : audio.AudioProcessingState.ready;
  final stalled =
      state.stalled ||
      processingState == audio.AudioProcessingState.buffering ||
      processingState == audio.AudioProcessingState.loading;
  return audio.PlaybackState(
    controls: [
      skipBackControl,
      if (playing) audio.MediaControl.pause else audio.MediaControl.play,
      skipForwardControl,
      if (nextControl) nextEpisodeControl,
      if (bookmarkControl) bookmarkMediaControl,
      if (speedControl) speedMediaControl(state.speed),
    ],
    systemActions: {
      audio.MediaAction.seek,
      audio.MediaAction.seekBackward,
      audio.MediaAction.seekForward,
      audio.MediaAction.setSpeed,
      if (queueControl) audio.MediaAction.skipToQueueItem,
    },
    androidCompactActionIndices: const [0, 1, 2],
    processingState: processingState,
    playing: playing,
    updatePosition: state.position,
    // Freeze the system clock without dropping Android's foreground service.
    speed: stalled ? 0 : state.speed,
    errorMessage: failed ? '${state.error}' : null,
  );
}

/// Exposes an [EpisodePlayer] to the system: lock screen, notification and
/// headset buttons. It owns no audio; it mirrors the player's state and turns
/// system commands into player calls.
///
/// [flush] saves the listening position right away; it runs on [stop].
///
/// Rewind and fast-forward skip by the intervals in [settings], read at the
/// moment of each skip; without [settings] the defaults (15 s back, 30 s
/// ahead) apply.
///
/// Every next/previous command from the system follows the "headset buttons"
/// setting, read at each press: [click] with `MediaButton.next` / `previous`
/// (headset keys, and on Android 8–12 the notification buttons), and
/// [skipToNext] / [skipToPrevious] (car and transport controls, which carry no
/// origin). "Skip seconds" (default): next = fast-forward, previous = rewind.
/// "Change episode": next = the next queued episode through [queue] (nothing
/// if the queue is empty), previous = [QueueAdvancer.previous] (the item played before when the current one
/// is under [previousRestartThreshold] in, else a restart).
///
/// With [nextTrackControl] (Android only) and a non-empty queue the
/// notification shows the [nextEpisodeControl]; its custom action
/// ([nextEpisodeActionName]) always plays the next queued episode, whatever the
/// setting.
///
/// With [bookmarkControl] (Android only) the notification also shows the
/// [bookmarkMediaControl]; its custom action ([bookmarkActionName]) calls
/// [onBookmark], which saves a bookmark at the current position. A failure is
/// swallowed: a system button must not throw.
///
/// With [speedControl] (Android only) the media session also carries the
/// [speedMediaControl]; its custom action ([speedActionName]) moves the speed
/// to the next of [speedPresets]. A speed asked by the system ([setSpeed]:
/// CarPlay's rate button) goes to the player as is.
///
/// With [queueInSession] (Android only, needs a [browse] source) the media
/// session's queue is the Up Next node (Android Auto shows its queue button),
/// and [skipToQueueItem] plays the chosen item like [playFromMediaId].
///
/// With [coverFile] the item's art becomes the cached cover file (`file:` URI)
/// as soon as the lookup answers, so the lock screen and notification show it
/// without a network fetch; until then, and when it answers null, the remote
/// URL stays.
///
/// With a [browse] source the handler is an Android Auto media app (S2): the
/// car browses the tree of `domain/browse_tree.dart` ([getChildren],
/// [getMediaItem], [search]), plays an item with [playFromMediaId] (through
/// [queue]'s `playNow`, the phone tap's path, so the saved position and the
/// podcast's settings apply; the loaded episode just resumes) or by voice with
/// [playFromSearch] (a blank query resumes Up Next). When what a visited node
/// shows changes (queue, library, states, lists, the loaded episode) the car
/// is told to reload it; with a [radio] source the Library tab starts with
/// the Emisoras folder (favourite stations, Destacadas), and a station plays
/// live through [playFromMediaId]; changes are coalesced for [browseDebounce] because a
/// playing episode saves its position every few seconds. [browseStrings] gives
/// the tree's texts, by default in the device language.
///
/// The recent root ([audio.AudioService.recentRootId], which Android asks for
/// after a car restart and for system playback resumption, I58) answers one
/// playable item, the last thing played ([BrowseTree.recent]); with nothing
/// loaded, [play] starts that item. A [lastStation] store tells which station
/// played last (D49, S4.8).
class EpisodeAudioHandler extends audio.BaseAudioHandler
    with audio.SeekHandler {
  EpisodeAudioHandler(
    this._player, {
    required this._flush,
    this._settings,
    this._queue,
    this._nextTrackControl = false,
    this._bookmarkControl = false,
    this._speedControl = false,
    this._queueInSession = false,
    bool? liveUnknownPosition,
    this._onBookmark,
    this._browse,
    this._radio,
    this._lastStation,
    this._recordLastStation = false,
    this._coverFile,
    BrowseStrings Function()? browseStrings,
    this._browseDebounce = const Duration(seconds: 1),
  }) : _liveUnknownPosition =
           liveUnknownPosition ??
           defaultTargetPlatform == TargetPlatform.android,
       _browseStrings =
           browseStrings ??
           (() => browseStringsFor(PlatformDispatcher.instance.locale)) {
    _publish(_player.state);
    _sub = _player.states.listen(_publish);
    _queueSub = _queue?.hasNextChanges.listen((_) => _publish(_player.state));
    final store = _lastStation;
    if (_recordLastStation && store != null) {
      final observer = LastStationObserver(_player.state);
      _lastSub = _player.states.listen((s) {
        final change = observer.observe(s);
        if (change != null) _recordLast(store, change.station);
      });
    }
  }

  final EpisodePlayer _player;
  final Future<void> Function() _flush;
  final PlaybackSettingsRepository? _settings;
  final QueueAdvancer? _queue;
  final bool _nextTrackControl;
  final bool _bookmarkControl;
  final bool _speedControl;
  final bool _queueInSession;
  final bool _liveUnknownPosition;
  final Future<void> Function()? _onBookmark;
  final BrowseSource? _browse;
  final RadioBrowseSource? _radio;
  final LastStationStore? _lastStation;
  final bool _recordLastStation;
  final Future<Uri?> Function(Uri remote)? _coverFile;
  final BrowseStrings Function() _browseStrings;
  final Duration _browseDebounce;
  late final StreamSubscription<PlaybackState> _sub;
  StreamSubscription<bool>? _queueSub;
  StreamSubscription<PlaybackState>? _lastSub;
  Future<void> _lastWrites = Future<void>.value();
  Timer? _sessionQueueTimer;
  String _sessionQueueSignature = '';
  StreamSubscription<void>? _browseSub;
  StreamSubscription<void>? _radioSub;
  Timer? _browseTimer;
  String? _nowKey;

  /// The title the playing station sends (null for a podcast): a change is
  /// shown in the car's station list.
  String? _liveTitleKey;

  /// The remote art of the published item and, once [_coverFile] found it,
  /// the `file:` URI that replaces it (the system then needs no network).
  Uri? _artRemote;
  Uri? _artFile;

  /// One stream per node the car visited; an event tells it to reload.
  final _children = <String, BehaviorSubject<Map<String, dynamic>>>{};

  /// What each visited node showed when the car last loaded it.
  final _signatures = <String, String>{};

  bool get _queued => _queue?.hasNext ?? false;

  void _publish(PlaybackState state) {
    final episode = state.episode;
    final key = episode == null
        ? null
        : '${state.podcast?.feedUrl}\n${episode.guid}';
    final episodeChanged = key != _nowKey;
    if (episodeChanged) {
      _nowKey = key;
      _scheduleBrowseRefresh();
      _scheduleSessionQueue();
    }
    final liveTitleKey = state.live ? state.liveTitle : null;
    if (liveTitleKey != _liveTitleKey) {
      _liveTitleKey = liveTitleKey;
      if (!episodeChanged) _scheduleBrowseRefresh();
    }
    var item = mediaItemFor(
      state,
      liveLabel: state.live ? _browseStrings().live : 'Live',
    );
    final remote = item?.artUri;
    if (remote != _artRemote) {
      _artRemote = remote;
      _artFile = null;
      if (remote != null) unawaited(_useCachedArt(remote));
    } else if (item != null && _artFile != null) {
      item = item.copyWith(artUri: _artFile);
    }
    // Position moves on every tick but is not part of the item: only a
    // change of what the system shows (a new chapter title, a duration that
    // became known) is published. `MediaItem ==` compares the id alone.
    if (!_sameItem(item, mediaItem.value)) mediaItem.add(item);
    final next = playbackStateFor(
      state,
      nextControl: _nextTrackControl && _queued,
      bookmarkControl: _bookmarkControl,
      speedControl: _speedControl,
      queueControl: _queueInSession,
      liveUnknownPosition: _liveUnknownPosition,
    );
    if (episodeChanged || _worthPublishing(playbackState.value, next)) {
      playbackState.add(next);
    }
  }

  /// Swaps [remote] for the cached cover file in the published item, once
  /// known. The item is already published with the remote URL: playback never
  /// waits for the lookup, and a failure just keeps the remote URL.
  Future<void> _useCachedArt(Uri remote) async {
    final lookup = _coverFile;
    if (lookup == null) return;
    // Already a file of the app: nothing to look up.
    if (remote.scheme == 'file') return;
    final Uri? file;
    try {
      file = await lookup(remote);
    } catch (_) {
      return;
    }
    if (file == null || _artRemote != remote) return;
    _artFile = file;
    final current = mediaItem.value;
    if (current != null && current.artUri == remote) {
      mediaItem.add(current.copyWith(artUri: file));
    }
  }

  /// How far the player's position may stray from what Android extrapolates
  /// from the last published state before a new one is sent. Android moves the
  /// notification and lock-screen progress on its own from `updatePosition`,
  /// `updateTime` and `speed`, and shows whole seconds, so one second is
  /// invisible; a seek, skip or chapter jump is larger, and a slow drift
  /// (stall, speed rounding) is corrected once it exceeds it.
  static const positionTolerance = Duration(seconds: 1);

  /// Whether [next] differs from [last] in anything Android shows, other than
  /// a position it would reach by itself. The player ticks every ~200 ms and
  /// each published state crosses the platform channel on the UI thread, which
  /// the system's media session then re-processes. `bufferedPosition` is not
  /// set by [playbackStateFor], so it cannot trigger a publish.
  static bool _worthPublishing(
    audio.PlaybackState last,
    audio.PlaybackState next,
  ) {
    if (last.playing != next.playing ||
        last.processingState != next.processingState ||
        last.speed != next.speed ||
        last.errorMessage != next.errorMessage ||
        last.systemActions.length != next.systemActions.length ||
        !last.systemActions.containsAll(next.systemActions) ||
        !_sameList(
          last.androidCompactActionIndices,
          next.androidCompactActionIndices,
        ) ||
        !_sameList(_controlKeys(last), _controlKeys(next))) {
      return true;
    }
    // No position (a station on Android): nothing to drift from.
    if (next.updatePosition == positionUnknown) return false;
    // `position` extrapolates from updateTime only while playing and ready;
    // otherwise it is the last published position, which only a seek moves.
    final drift = (next.updatePosition - last.position).abs();
    return last.playing &&
            last.processingState == audio.AudioProcessingState.ready
        ? drift > positionTolerance
        : drift > Duration.zero;
  }

  static List<String> _controlKeys(audio.PlaybackState s) => [
    for (final c in s.controls)
      '${c.action.name}/${c.customAction?.name}/${c.label}',
  ];

  static bool _sameList<T>(List<T>? a, List<T>? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameItem(audio.MediaItem? a, audio.MediaItem? b) =>
      a == b &&
      (a == null ||
          (a.title == b!.title &&
              a.album == b.album &&
              a.artist == b.artist &&
              a.artUri == b.artUri &&
              a.duration == b.duration));

  /// Keeps [station] as the last item played (null: an episode played after
  /// it), one write after the other, like the shell tracker does; the tracker
  /// then only keeps its in-memory state (`playbackRecordsLastStationProvider`).
  /// A failed write is dropped: the next load tries again.
  void _recordLast(LastStationStore store, RadioStation? station) {
    _lastWrites = _lastWrites.then((_) async {
      try {
        if (station == null) {
          await store.clear();
        } else {
          await store.write(LastStation(station, DateTime.now()));
        }
      } catch (_) {
        // Nothing to do for a failed save of a convenience.
      }
    });
  }

  /// Stops mirroring the player.
  Future<void> dispose() async {
    await _lastSub?.cancel();
    _browseTimer?.cancel();
    _sessionQueueTimer?.cancel();
    await _sub.cancel();
    await _queueSub?.cancel();
    await _browseSub?.cancel();
    await _radioSub?.cancel();
    for (final subject in _children.values) {
      await subject.close();
    }
    _children.clear();
  }

  bool get _loaded => _player.state.episode != null;

  /// A station is playing: nothing to skip or seek in.
  bool get _live => _player.state.live;

  /// What the player is doing now and every change (CarPlay's playback
  /// options follow its speed).
  PlaybackState get playerState => _player.state;
  Stream<PlaybackState> get playerStates => _player.states;

  /// The browse-tree podcast node of the loaded episode (its id and title);
  /// null while nothing is loaded.
  ({String id, String title})? get nowPlayingPodcast {
    final state = _player.state;
    final podcast = state.podcast;
    if (state.episode == null || podcast == null || state.live) return null;
    return (id: browsePodcastId(podcast.feedUrl), title: podcast.title);
  }

  @override
  Future<void> play() async {
    final request = ++_selection;
    if (_loaded) {
      await _player.resume();
    } else {
      await _playRecent(request);
    }
  }

  /// The item [prepare] showed: the next [play] with nothing loaded starts it
  /// instead of the recent one.
  String? _prepared;

  /// Counts the commands that choose what plays or stop it. A start that
  /// waits for the browse tree (the recent item) is stale once a later command
  /// arrived, and then does nothing.
  int _selection = 0;

  /// A command that chooses what plays: it supersedes every earlier one and
  /// whatever [prepare] showed.
  int _choose() {
    _prepared = null;
    return ++_selection;
  }

  /// Starts the item of the recent root: the system's resume control and a
  /// headset's play button reach [play] with nothing loaded after a restart.
  Future<void> _playRecent(int request) async {
    try {
      var id = _prepared;
      if (id == null) {
        id = (await _tree())?.recent()?.id;
        if (request != _selection) return;
      }
      if (id != null) {
        _prepared = null;
        await _playMediaId(id, request);
      }
    } catch (_) {
      // A system command must not throw; nothing started.
    }
  }

  /// Android asks the session to get ready (Android 11+ resumption, a car):
  /// with nothing loaded, the recent item is shown in the session, paused at
  /// its saved position. The player loads nothing and no audio or network is
  /// used until [play]: the player has no paused load of a fresh episode.
  @override
  Future<void> prepare() => _prepare(_selection, null);

  @override
  Future<void> prepareFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _prepare(_selection, mediaId);

  /// Shows [mediaId] (null: the recent item) in the session unless something
  /// loaded, or a later command arrived, while the tree was loading.
  Future<void> _prepare(int request, String? mediaId) async {
    if (_loaded) return;
    try {
      final tree = mediaId == null ? await _tree() : await _treeFor(mediaId);
      if (tree == null || request != _selection || _loaded) return;
      final id = mediaId ?? tree.recent()?.id;
      if (id == null) return;
      final station = tree.station(id);
      final PlaybackState shown;
      if (station != null) {
        final (podcast, episode) = liveItemOf(station);
        shown = PlaybackState(
          podcast: podcast,
          episode: episode,
          station: station,
          streaming: true,
        );
      } else {
        final target = tree.resolve(id);
        if (target == null) return;
        shown = PlaybackState(
          podcast: target.$1,
          episode: target.$2,
          position: tree.savedPosition(target.$1, target.$2),
          duration: target.$2.duration,
        );
      }
      _prepared = id;
      _publish(shown);
    } catch (_) {
      // A system command must not throw; nothing shown.
    }
  }

  @override
  Future<void> pause() {
    _selection++;
    return _player.pause();
  }

  @override
  Future<void> stop() async {
    _selection++;
    await _player.pause();
    await _flush();
  }

  /// Android: the app was swiped away from recents (or "close all"). The
  /// sound stops, as a force quit does on iOS (inbox I37, D48).
  @override
  Future<void> onTaskRemoved() => stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  Future<PlaybackSettings> _currentSettings() async {
    final settings = _settings;
    if (settings == null) return const PlaybackSettings();
    try {
      return await settings.watch().first;
    } catch (_) {
      return const PlaybackSettings();
    }
  }

  Future<void> _skip({required bool forward}) async {
    if (!_loaded || _live) return;
    final settings = await _currentSettings();
    if (!_loaded) return;
    final delta = forward
        ? settings.skipForwardDuration
        : -settings.skipBackDuration;
    final state = _player.state;
    await _player.seek(skipBy(state.position, delta, state.duration));
  }

  @override
  Future<void> rewind() => _skip(forward: false);

  @override
  Future<void> fastForward() => _skip(forward: true);

  /// Plays the next queued episode; nothing if there is none.
  Future<void> _nextEpisode() async {
    if (_live) return;
    try {
      await _queue?.playNext();
    } catch (_) {
      // A system button must not throw; the queue just did not advance.
    }
  }

  Future<void> _headsetNext() async {
    if (_live) return;
    final settings = await _currentSettings();
    if (settings.headsetButtons == HeadsetButtonsMode.episode) {
      await _nextEpisode();
    } else {
      await _skip(forward: true);
    }
  }

  Future<void> _headsetPrevious() async {
    if (_live) return;
    final settings = await _currentSettings();
    if (settings.headsetButtons == HeadsetButtonsMode.episode) {
      try {
        final queue = _queue;
        if (queue != null) {
          await queue.previous();
        } else if (_loaded) {
          await _player.seek(Duration.zero);
        }
      } catch (_) {
        // A system button must not throw; nothing moved.
      }
    } else {
      await _skip(forward: false);
    }
  }

  @override
  Future<void> click([audio.MediaButton button = audio.MediaButton.media]) =>
      switch (button) {
        audio.MediaButton.next => _headsetNext(),
        audio.MediaButton.previous => _headsetPrevious(),
        audio.MediaButton.media => _toggle(),
      };

  /// The headset or media-key toggle: pauses what plays, resumes what is
  /// loaded, and does nothing with nothing loaded. Android also sends a Pause
  /// key here, so only an explicit [play] cold-resumes (I58).
  Future<void> _toggle() async {
    if (playbackState.value.playing) {
      await pause();
    } else if (_loaded) {
      await play();
    }
  }

  @override
  Future<void> skipToPrevious() => _headsetPrevious();

  @override
  Future<void> skipToNext() => _headsetNext();

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (_live) return;
    if (name == nextEpisodeActionName) {
      await _nextEpisode();
    } else if (name == speedActionName) {
      try {
        await _player.setSpeed(nextSpeedPreset(_player.state.speed));
      } catch (_) {
        // A system button must not throw; the speed just stayed.
      }
    } else if (name == bookmarkActionName) {
      try {
        await _onBookmark?.call();
      } catch (_) {
        // A system button must not throw; the bookmark was just not saved.
      }
    }
  }

  /// A speed asked by the system (CarPlay's rate button, a transport control).
  /// A live stream has no speed: the command is dropped, not kept for the next
  /// podcast.
  @override
  Future<void> setSpeed(double speed) =>
      _live ? Future.value() : _player.setSpeed(speed);

  // ---- Android Auto (S2) ----

  /// Like the tree, the session queue starts with the first visit of the car
  /// (`_browseSub`): loading the library on every database change would cost
  /// a phone that never meets a car (it slowed a large import 2.5x).
  void _scheduleSessionQueue() {
    if (!_queueInSession || _browseSub == null) return;
    _sessionQueueTimer?.cancel();
    _sessionQueueTimer = Timer(
      _browseDebounce,
      () => unawaited(_refreshSessionQueue()),
    );
  }

  /// Publishes the Up Next node as the session queue when it changed.
  Future<void> _refreshSessionQueue() async {
    final items = (await _tree())?.children(browseTabId(BrowseTab.upNext));
    if (items == null) return;
    final signature = _signature(items);
    if (signature == _sessionQueueSignature) return;
    _sessionQueueSignature = signature;
    queue.add([for (final i in items) browseMediaItem(i)]);
  }

  /// Android Auto's queue button: plays the chosen item of [queue] by the same
  /// path as a tap in the tree.
  @override
  Future<void> skipToQueueItem(int index) async {
    final items = queue.value;
    if (index < 0 || index >= items.length) return;
    await playFromMediaId(items[index].id);
  }

  /// The tree for now. [featured] asks for the featured stations too (a
  /// network lookup, so only for the Destacadas node and a station id).
  Future<BrowseTree?> _tree({bool featured = false}) async {
    final source = _browse;
    if (source == null) return null;
    try {
      var data = await source.load();
      final state = _player.state;
      final podcast = state.podcast;
      final episode = state.episode;
      data = data.withNowPlaying(
        podcast == null || episode == null || state.live
            ? null
            : (podcast, episode),
      );
      final radio = _radio;
      if (radio != null) {
        List<RadioStation> stations;
        try {
          stations = await radio.favourites();
        } catch (_) {
          stations = const [];
        }
        data = data.withRadio(
          stations: stations,
          featured: featured ? await radio.featured() : const [],
          playing: state.station,
          liveTitle: state.liveTitle,
        );
        data = data.withLastStation(await _lastStationOrNull());
      }
      return BrowseTree(data, _browseStrings());
    } catch (_) {
      return null;
    }
  }

  /// The station that played last, null when none or unreadable.
  Future<RadioStation?> _lastStationOrNull() async {
    try {
      return (await _lastStation?.read())?.station;
    } catch (_) {
      return null;
    }
  }

  /// The tree for [id]: a station that is not a favourite or the playing one
  /// is looked up among the featured stations (a network lookup, kept for a
  /// while by the radio source), so the others never ask for them.
  Future<BrowseTree?> _treeFor(String id) async {
    final tree = await _tree();
    if (tree == null ||
        parseBrowseId(id) is! BrowseStationRef ||
        tree.station(id) != null) {
      return tree;
    }
    return _tree(featured: true);
  }

  /// What makes a node's items differ. The Android Auto browse nodes show the
  /// release date as the row subtitle ([browseDates]), so a date-only feed
  /// correction must reload them; the session queue does not show it.
  static String _signature(
    List<BrowseItem> items, {
    bool browseDates = false,
  }) => [
    for (final i in items)
      '${i.id}|${i.title}|${i.subtitle}|${i.playbackStatus}'
          '${browseDates ? '|${i.dateLabel}' : ''}',
  ].join('\n');

  void _scheduleBrowseRefresh() {
    if (_browse == null || _children.isEmpty) return;
    _browseTimer?.cancel();
    _browseTimer = Timer(_browseDebounce, () => unawaited(_refreshBrowse()));
  }

  /// Tells the car to reload every visited node whose items changed. The
  /// Destacadas node waits for its network lookup; no other node waits for it.
  Future<void> _refreshBrowse() async {
    if (_children.isEmpty) return;
    final tree = await _tree();
    if (tree == null) return;
    _notifyChanged(tree, (id) => id != browseFeaturedId);
    if (_children.containsKey(browseFeaturedId)) {
      final withFeatured = await _tree(featured: true);
      if (withFeatured != null) {
        _notifyChanged(withFeatured, (id) => id == browseFeaturedId);
      }
    }
  }

  void _notifyChanged(BrowseTree tree, bool Function(String id) visit) {
    for (final entry in _children.entries.toList()) {
      // The recent root is answered by [getChildren] alone, not a tree node.
      if (entry.key == audio.AudioService.recentRootId || !visit(entry.key)) {
        continue;
      }
      final items = tree.children(entry.key) ?? const <BrowseItem>[];
      final signature = _signature(items, browseDates: true);
      if (_signatures[entry.key] == signature) continue;
      _signatures[entry.key] = signature;
      if (!entry.value.isClosed) entry.value.add(const <String, dynamic>{});
    }
  }

  @override
  Future<List<audio.MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    if (parentMediaId == audio.AudioService.recentRootId) {
      final item = (await _tree())?.recent();
      return [if (item != null) browseMediaItem(item, dateSubtitle: true)];
    }
    final items = (await _tree(featured: parentMediaId == browseFeaturedId))
        ?.children(parentMediaId);
    if (items == null) return const [];
    _signatures[parentMediaId] = _signature(items, browseDates: true);
    return [for (final i in items) browseMediaItem(i, dateSubtitle: true)];
  }

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    // Watching the database starts with the first visit of the car, not with
    // the app: a phone that never meets a car pays nothing. The recent root
    // is no node (nothing to reload), so asking for it starts nothing.
    if (parentMediaId != audio.AudioService.recentRootId &&
        _browseSub == null &&
        _browse != null) {
      _browseSub = _browse.changes.listen((_) {
        _scheduleBrowseRefresh();
        _scheduleSessionQueue();
      }, onError: (Object _) {});
      _radioSub = _radio?.changes.listen(
        (_) => _scheduleBrowseRefresh(),
        onError: (Object _) {},
      );
      _scheduleSessionQueue();
    }
    return _children.putIfAbsent(parentMediaId, BehaviorSubject.new);
  }

  @override
  Future<audio.MediaItem?> getMediaItem(String mediaId) async {
    final item = (await _treeFor(mediaId))?.item(mediaId);
    return item == null ? null : browseMediaItem(item, dateSubtitle: true);
  }

  @override
  Future<List<audio.MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final tree = await _tree();
    if (tree == null) return const [];
    return [
      for (final i in tree.search(query))
        browseMediaItem(i, dateSubtitle: true),
    ];
  }

  /// Plays [episode] as a tap on the phone does; the loaded one just resumes
  /// (a finished one starts again).
  Future<void> _playEpisode(Podcast podcast, Episode episode) async {
    final state = _player.state;
    final current = state.episode;
    final currentPodcast = state.podcast;
    final same =
        current != null &&
        currentPodcast != null &&
        current.guid == episode.guid &&
        browseFeedKey(currentPodcast.feedUrl) == browseFeedKey(podcast.feedUrl);
    if (same && !state.completed && state.error == null) {
      await _player.resume();
    } else if (_queue != null) {
      await _queue.playNow(podcast, episode);
    } else {
      await _player.play(podcast, episode);
    }
  }

  /// Plays [station] live as a tap on the phone does; the playing one just
  /// resumes.
  Future<void> _playStation(RadioStation station) async {
    final state = _player.state;
    if (state.station?.id == station.id &&
        !state.completed &&
        state.error == null) {
      await _player.resume();
    } else {
      await _player.playStation(station);
    }
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _playMediaId(mediaId, _choose());

  /// Plays [mediaId] unless a later command ([request] is no longer the
  /// latest [_selection]) arrived while the tree was loading.
  Future<void> _playMediaId(String mediaId, int request) async {
    try {
      final tree = await _treeFor(mediaId);
      if (request != _selection) return;
      final station = tree?.station(mediaId);
      if (station != null) {
        await _playStation(station);
        return;
      }
      final target = tree?.resolve(mediaId) ?? tree?.firstOf(mediaId);
      if (target != null) await _playEpisode(target.$1, target.$2);
    } catch (_) {
      // A car command must not throw; nothing started.
    }
  }

  /// Resumes the loaded episode, else starts the next queued one, else the
  /// episode to continue listening.
  Future<void> _resumeUpNext(BrowseTree? tree) async {
    if (_loaded) {
      await _player.resume();
    } else if (_queued && await _queue!.playNext()) {
      return;
    } else {
      final first = tree?.firstOf(browseTabId(BrowseTab.continueListening));
      if (first != null) await _playEpisode(first.$1, first.$2);
    }
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final request = _choose();
    try {
      final tree = await _tree();
      if (request != _selection) return;
      if (query.trim().isEmpty) {
        await _resumeUpNext(tree);
        return;
      }
      final match = tree?.bestMatch(query);
      if (match != null) await _playEpisode(match.$1, match.$2);
    } catch (_) {
      // A voice command must not throw; nothing started.
    }
  }
}
