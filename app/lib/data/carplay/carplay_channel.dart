import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter/services.dart';

import '../../domain/browse_tree.dart';
import '../../domain/episode_player.dart' show PlaybackState;
import '../../domain/playback_settings.dart';
import '../player/browse_media_items.dart'
    show browseStringsFor, completionPercentageExtra, groupTitleExtra;
import '../player/episode_audio_handler.dart';

/// The Dart side of the CarPlay UI's `blackholecast/carplay` channel (iOS).
///
/// The native templates (`CPListTemplate`) ask for the same tree Android Auto
/// shows and play from it; this class only translates between the channel and
/// the handler's browse methods, so ids, limits, texts and the playing path
/// are the Android Auto ones. Nothing here throws across the channel.
///
/// Native to Dart:
/// - `children` `{parentId}` -> list of `{id, title, subtitle?, playable,
///   artUri?, artPath?, durationMs?, completion?, section?, emptyTitle?}`;
///   empty for an unknown node. `section` is the header the item sits under
///   (the Library tab's Emisoras and Podcasts); consecutive items with the
///   same one form a `CPListSection`.
///   `artPath` is the absolute path of the app's cached thumbnail of the
///   `artUri` cover (from the handler's cover lookup), sent only when the
///   file is known within [coverLookupTimeout]; native prefers it over the
///   network.
///   `emptyTitle` is only on the four tabs of `root`: the localized text a
///   tab shows while it has no items.
/// - `play` `{id}` -> `true` when the id is a node of the tree and playback
///   was asked for (`playFromMediaId`), `false` otherwise.
///
/// Dart to native:
/// - `ready`, once, as soon as the handlers above are registered: the native
///   side may then ask for `root` (a car launch starts Dart after the CarPlay
///   scene connected, so there is nothing to ask before this).
/// - `changed` `{parentId}`, once per visited node whose items changed (the
///   handler's debounced `subscribeToChildren` mechanism).
/// - `playbackOptions` `{skipBackSeconds, skipForwardSeconds, speeds, speed}`
///   once after `ready` and again whenever the skip intervals or the speed the
///   player runs at (the loaded episode's, else the default) change. `speeds`
///   is [speedPresets], the app's speed picker shortcuts. The native side
///   labels the skip buttons and the rate button with them; a speed chosen in
///   the car is applied by Dart through `cycleSpeed` (below). While a live
///   station is loaded the options are `{live: true, skipBackSeconds: 0,
///   skipForwardSeconds: 0, speeds: [], speed: 1.0}`: the native side shows no
///   rate button and no Up Next or album button on Now Playing (a stream has no
///   speed, no position and no queue). `live` is sent only then.
///
/// Native to Dart, besides the two above: `nowPlayingPodcast` (no arguments)
/// -> `{id, title}` of the browse-tree podcast node of the loaded episode, or
/// null when nothing is loaded; `cycleSpeed` (no arguments) -> the new speed
/// (`nextSpeedPreset` of the current one, the Android Auto speed action's
/// rule) after asking the handler's `setSpeed`, or null on failure.
class CarPlayChannel {
  CarPlayChannel(
    this._handler, {
    MethodChannel? channel,
    this._coverFile,
    this._settings,
    BrowseStrings Function()? browseStrings,
    this.coverLookupTimeout = const Duration(seconds: 1),
  }) : _channel = channel ?? const MethodChannel('blackholecast/carplay'),
       _browseStrings =
           browseStrings ??
           (() => browseStringsFor(PlatformDispatcher.instance.locale)) {
    _channel.setMethodCallHandler(_onCall);
    _playerState = _handler.playerState;
    _playerSub = _handler.playerStates.listen((s) {
      _playerState = s;
      _sendOptions();
    });
    final settings = _settings;
    if (settings == null) {
      _settingsKnown = true;
    } else {
      _settingsSub = settings.watch().listen(
        (s) {
          _current = s;
          _settingsKnown = true;
          _sendOptions();
        },
        onError: (Object _) {
          // The defaults stay: the options are still sent.
          _settingsKnown = true;
          _sendOptions();
        },
      );
    }
    unawaited(_announceReady());
  }

  final EpisodeAudioHandler _handler;

  /// The settings whose skip intervals and speed go to native; without them
  /// the defaults are sent.
  final PlaybackSettingsRepository? _settings;
  StreamSubscription<PlaybackSettings>? _settingsSub;
  StreamSubscription<PlaybackState>? _playerSub;
  var _current = const PlaybackSettings();
  var _settingsKnown = false;
  late PlaybackState _playerState;
  var _ready = false;
  Map<String, Object>? _lastOptions;
  final MethodChannel _channel;

  /// The tree's texts (the handler's language rule), for `emptyTitle`.
  final BrowseStrings Function() _browseStrings;

  /// The cover cache's lookup (the handler's own: a `file:` URI of the stored
  /// thumbnail, null on a miss).
  final Future<Uri?> Function(Uri remote)? _coverFile;

  /// All the lookups of one `children` answer share this deadline; a cover
  /// not found by then is sent without `artPath`.
  final Duration coverLookupTimeout;
  final _watching = <String, StreamSubscription<void>>{};

  Future<void> _announceReady() async {
    try {
      await _channel.invokeMethod<void>('ready');
    } catch (_) {
      // No native side (it asks on its own when it connects): nothing to do.
    }
    _ready = true;
    _sendOptions();
  }

  /// Sends `playbackOptions` when the channel is ready, the settings are
  /// known and the options differ from the last ones sent.
  void _sendOptions() {
    if (!_ready || !_settingsKnown) return;
    final loaded = _playerState.episode != null;
    final options = _playerState.live
        ? <String, Object>{
            'live': true,
            'skipBackSeconds': 0,
            'skipForwardSeconds': 0,
            'speeds': const <double>[],
            'speed': 1.0,
          }
        : <String, Object>{
            'skipBackSeconds': _current.skipBack,
            'skipForwardSeconds': _current.skipForward,
            'speeds': speedPresets,
            'speed': loaded ? _playerState.speed : _current.speed,
          };
    final last = _lastOptions;
    if (last != null &&
        last.length == options.length &&
        [for (final k in options.keys) last[k] == options[k]].every((s) => s)) {
      return;
    }
    _lastOptions = options;
    unawaited(_invokeQuietly('playbackOptions', options));
  }

  Future<void> _invokeQuietly(String method, Object? arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (_) {
      // No native side (or it is gone): nothing to update.
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    try {
      final args = call.arguments;
      final map = args is Map ? args : const <Object?, Object?>{};
      switch (call.method) {
        case 'children':
          final parent = map['parentId'];
          return parent is String ? await _children(parent) : const [];
        case 'play':
          final id = map['id'];
          return id is String && await _play(id);
        case 'cycleSpeed':
          return await _cycleSpeed();
        case 'nowPlayingPodcast':
          final now = _handler.nowPlayingPodcast;
          return now == null ? null : {'id': now.id, 'title': now.title};
      }
    } catch (_) {
      // A car command must not throw across the channel.
    }
    return switch (call.method) {
      'play' => false,
      'cycleSpeed' => null,
      _ => const [],
    };
  }

  /// The rate button: the next of [speedPresets] after the speed the player
  /// runs at (the one `playbackOptions` reports), through the handler's
  /// `setSpeed` (the system's path). The options are resent by the player's
  /// state change, which updates the native side and the button.
  Future<double> _cycleSpeed() async {
    // A live station has no speed to cycle.
    if (_playerState.live) return _playerState.speed;
    final current = _playerState.episode != null
        ? _playerState.speed
        : _current.speed;
    final next = nextSpeedPreset(current);
    await _handler.setSpeed(next);
    return next;
  }

  Future<List<Map<String, Object?>>> _children(String parent) async {
    final items = await _handler.getChildren(parent);
    _watch(parent);
    final paths = await Future.wait([for (final i in items) _artPath(i)]);
    final empty = parent == browseRootId ? _browseStrings().emptyTitles : null;
    return [
      for (var n = 0; n < items.length; n++)
        {
          ..._json(items[n], paths[n]),
          'emptyTitle': ?_emptyTitle(empty, items[n].id),
        },
    ];
  }

  /// The cached cover file of [item]'s http(s) art, or null (no lookup, a
  /// miss, an error, a timeout or anything but a `file:` URI). Plain http
  /// covers are looked up too: the file is local, so App Transport Security
  /// does not apply (only their http artUri is withheld, see [_json]).
  Future<String?> _artPath(audio.MediaItem item) async {
    final lookup = _coverFile;
    final art = item.artUri;
    final web = art != null && (art.isScheme('https') || art.isScheme('http'));
    if (lookup == null || !web) return null;
    try {
      final file = await lookup(art).timeout(coverLookupTimeout);
      return file != null && file.isScheme('file') ? file.toFilePath() : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _play(String id) async {
    if (await _handler.getMediaItem(id) == null) return false;
    await _handler.playFromMediaId(id);
    return true;
  }

  /// Tells the native side when [parent]'s items change; one listener per node.
  void _watch(String parent) {
    _watching.putIfAbsent(
      parent,
      () => _handler.subscribeToChildren(parent).listen((_) async {
        try {
          await _channel.invokeMethod<void>('changed', {'parentId': parent});
        } catch (_) {
          // No native side (or it is gone): nothing to refresh.
        }
      }, onError: (Object _) {}),
    );
  }

  static String? _emptyTitle(Map<BrowseTab, String>? titles, String id) {
    if (titles == null) return null;
    for (final tab in BrowseTab.values) {
      if (browseTabId(tab) == id) return titles[tab];
    }
    return null;
  }

  static Map<String, Object?> _json(audio.MediaItem item, String? artPath) => {
    'id': item.id,
    'title': item.title,
    'subtitle': ?item.displaySubtitle,
    'playable': item.playable ?? false,
    // `browseArtUri` already drops file: URIs and secrets; iOS also blocks
    // plain http (App Transport Security), so only https goes to CarPlay.
    'artUri': ?(item.artUri?.isScheme('https') ?? false
        ? item.artUri.toString()
        : null),
    'artPath': ?artPath,
    'durationMs': ?item.duration?.inMilliseconds,
    'completion': ?item.extras?[completionPercentageExtra],
    'section': ?item.extras?[groupTitleExtra],
  };

  void dispose() {
    unawaited(_settingsSub?.cancel());
    unawaited(_playerSub?.cancel());
    _channel.setMethodCallHandler(null);
    for (final sub in _watching.values) {
      unawaited(sub.cancel());
    }
    _watching.clear();
  }
}
