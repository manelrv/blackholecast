import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/sync.dart';

/// An in-memory `POST /v1/sync` with the contract of the real server
/// (`server/api/openapi.yaml`): per-user items stored only when their
/// `(updated_at, device_id)` is greater than the stored pair, a sequence
/// number per stored change, cursor paging across the five kinds (the caller's
/// own items included), `server_time`, the 2-minute clamp, `invalid_cursor`
/// and the request limits. Requests and answers go through JSON, like on the
/// wire.
///
/// The bearer token `token-<user>` identifies the user.
class FakeSyncServer implements SyncTransport, TranscriptTransport {
  FakeSyncServer({DateTime Function()? clock, this.pageSize = 500})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  int pageSize;

  /// Every request as the server saw it (decoded JSON), in order.
  final requests = <Map<String, Object?>>[];

  /// Failures to throw for the next requests, oldest first.
  final failures = <SyncException>[];

  /// Called at the start of each request, before it is handled.
  Future<void> Function(Map<String, Object?> request)? onRequest;

  /// Replaces `server_time`; default is the server clock.
  int Function()? serverTimeOverride;

  /// Advances the (fake) clock while a request is "in flight".
  void Function()? duringRequest;

  /// What happened, in order: `sync` for every `POST /v1/sync`, `put:<id>`
  /// and `get:<id>` for the blob routes.
  final events = <String>[];

  /// Awaited by every blob upload once the server has the bytes, before it
  /// answers: a test holds an upload "in flight" here.
  Future<void> Function(String id)? duringPut;

  /// Failures to throw for the next blob uploads / downloads, oldest first.
  final putFailures = <SyncException>[];
  final getFailures = <SyncException>[];

  /// The limits of the blob routes (the server's defaults are 1 MiB, 100 MiB
  /// and 1000 blobs).
  int maxBlobBytes = 1024 * 1024;
  int quotaBytes = 100 * 1024 * 1024;
  int quotaCount = 1000;

  final _users = <String, _User>{};

  _User _user(String id) => _users.putIfAbsent(id, _User.new);

  static String tokenFor(String userId) => 'token-$userId';

  int lastSeq(String userId) => _user(userId).lastSeq;

  /// Subscription as stored: `(title, added, removed, updatedAt, deviceId)`.
  Map<String, Object?>? subscription(String userId, String feedUrl) =>
      _user(userId).subscriptions[feedUrl]?.json;

  Map<String, Object?>? episodeState(
    String userId,
    String feedUrl,
    String guid,
  ) => _user(userId).states['$feedUrl\n$guid']?.json;

  Map<String, Object?>? queue(String userId) => _user(userId).queue?.json;

  Map<String, Object?>? setting(String userId, String key) =>
      _user(userId).settings[key]?.json;

  /// Per-podcast settings as stored, null when the server has none.
  Map<String, Object?>? podcastSettings(String userId, String feedUrl) =>
      _user(userId).podcastSettings[feedUrl]?.json;

  /// A history entry as stored, null when the server has none.
  Map<String, Object?>? history(String userId, String feedUrl, String guid) =>
      _user(userId).history['$feedUrl\n$guid']?.json;

  /// Every stored history entry of [userId] (tombstones included).
  List<Map<String, Object?>> allHistory(String userId) => [
    for (final e in _user(userId).history.values) e.json,
  ];

  /// A listening statistics row as stored, null when the server has none.
  Map<String, Object?>? listeningStat(
    String userId,
    String day,
    String feedUrl,
    String deviceId,
  ) => _user(userId).stats['$day\n$feedUrl\n$deviceId']?.json;

  /// Every stored listening statistics row of [userId].
  List<Map<String, Object?>> allListeningStats(String userId) => [
    for (final e in _user(userId).stats.values) e.json,
  ];

  /// A generated transcript item as stored, null when the server has none.
  Map<String, Object?>? generatedTranscript(String userId, String id) =>
      _user(userId).transcripts[id]?.json;

  /// The WebVTT of a stored blob (inflated), null when there is none.
  Uint8List? blob(String userId, String id) {
    final stored = _user(userId).blobs[id];
    return stored == null
        ? null
        : Uint8List.fromList(gzip.decode(stored.gzipped));
  }

  /// Stores a blob as another device would have uploaded it (the sha256 is
  /// computed) and returns its hash.
  String seedBlob(String userId, String id, List<int> vtt) {
    final sha = transcriptSha256(vtt);
    _user(userId).blobs[id] = _Blob(Uint8List.fromList(gzip.encode(vtt)), sha);
    return sha;
  }

  /// Stores a blob with these (possibly wrong) bytes and header hash.
  void seedRawBlob(String userId, String id, List<int> gzipped, String sha) =>
      _user(userId).blobs[id] = _Blob(Uint8List.fromList(gzipped), sha);

  /// Seeds a generated transcript item as another device stored it.
  void seedGeneratedTranscript(
    String userId, {
    required String feedUrl,
    required String guid,
    required String sha256,
    int size = 10,
    String language = 'es',
    String model = 'standard',
    bool removed = false,
    int createdAt = 0,
    required int updatedAt,
    String deviceId = 'other-device',
    String? platform,
  }) => _store(userId, {
    'generated_transcript': [
      {
        'id': generatedTranscriptId(Uri.parse(feedUrl), guid),
        'feed_url': feedUrl,
        'guid': guid,
        'language': language,
        'model': model,
        'size': size,
        'sha256': sha256,
        'created_at': createdAt,
        'removed': removed,
        'updated_at': updatedAt,
        'device_id': deviceId,
        'platform': platform,
      },
    ],
  });

  /// Stores a generated transcript item as it is, even a malformed one.
  void seedRawGeneratedTranscript(String userId, Map<String, Object?> item) =>
      _store(userId, {
        'generated_transcript': [item],
      });

  @override
  Future<void> putTranscript(
    String accessToken,
    String id,
    String sha256,
    Uint8List gzipped,
  ) async {
    final user = _user(_userOf(accessToken));
    events.add('put:$id');
    if (putFailures.isNotEmpty) throw putFailures.removeAt(0);
    if (gzipped.length > maxBlobBytes) {
      throw const SyncException(SyncFailureKind.payloadTooLarge);
    }
    final Uint8List text;
    try {
      text = Uint8List.fromList(gzip.decode(gzipped));
    } catch (_) {
      throw const SyncException(SyncFailureKind.invalidRequest);
    }
    if (transcriptSha256(text) != sha256) {
      throw const SyncException(SyncFailureKind.invalidRequest);
    }
    final others = [
      for (final other in user.blobs.keys)
        if (other != id) user.blobs[other]!,
    ];
    if (others.length + 1 > quotaCount ||
        others.fold<int>(0, (n, b) => n + b.gzipped.length) + gzipped.length >
            quotaBytes) {
      throw const SyncException(SyncFailureKind.quotaExceeded);
    }
    user.blobs[id] = _Blob(Uint8List.fromList(gzipped), sha256);
    await duringPut?.call(id);
  }

  @override
  Future<({Uint8List gzipped, String? sha256})> getTranscript(
    String accessToken,
    String id,
  ) async {
    events.add('get:$id');
    if (getFailures.isNotEmpty) throw getFailures.removeAt(0);
    final blob = _user(_userOf(accessToken)).blobs[id];
    if (blob == null) throw const SyncException(SyncFailureKind.notFound);
    return (gzipped: blob.gzipped, sha256: blob.sha256);
  }

  static String _userOf(String accessToken) {
    if (!accessToken.startsWith('token-')) {
      throw const SyncException(SyncFailureKind.unauthorized);
    }
    return accessToken.substring('token-'.length);
  }

  /// Stores [item] as another device would have pushed it.
  void seedSubscription(
    String userId, {
    required String feedUrl,
    String title = 'Seeded',
    int addedAt = 1,
    bool removed = false,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'subscriptions': [
      {
        'feed_url': feedUrl,
        'title': title,
        'added_at': addedAt,
        'removed': removed,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  void seedEpisodeState(
    String userId, {
    required String feedUrl,
    required String guid,
    int positionMs = 0,
    bool played = false,
    int? playedAt,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'episode_states': [
      {
        'feed_url': feedUrl,
        'guid': guid,
        'position_ms': positionMs,
        'played': played,
        'played_at': playedAt,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  void seedQueue(
    String userId, {
    required List<(String feedUrl, String guid)> items,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'queue': {
      'items': [
        for (final (f, g) in items) {'feed_url': f, 'guid': g},
      ],
      'updated_at': updatedAt,
      'device_id': deviceId,
    },
  });

  void seedSetting(
    String userId, {
    required String key,
    required Object? value,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'settings': [
      {
        'key': key,
        'value': value,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  void seedPodcastSettings(
    String userId, {
    required String feedUrl,
    double? speed,
    int skipIntroSeconds = 0,
    int skipOutroSeconds = 0,
    String? trimLevel,
    bool? voiceBoost,
    bool? skipSponsorChapters,
    String? autoTranscribe,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'podcast_settings': [
      {
        'feed_url': feedUrl,
        'speed': speed,
        'skip_intro_seconds': skipIntroSeconds,
        'skip_outro_seconds': skipOutroSeconds,
        'trim_level': trimLevel,
        'voice_boost': voiceBoost,
        'skip_sponsor_chapters': skipSponsorChapters,
        'auto_transcribe': autoTranscribe,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  void seedListeningStat(
    String userId, {
    required String day,
    required String feedUrl,
    String deviceId = 'other-device',
    int listenedMs = 0,
    int speedSavedMs = 0,
    int skipSavedMs = 0,
    int trimSavedMs = 0,
    required int updatedAt,
  }) => _store(userId, {
    'listening_stats': [
      {
        'day': day,
        'feed_url': feedUrl,
        'device_id': deviceId,
        'listened_ms': listenedMs,
        'speed_saved_ms': speedSavedMs,
        'skip_saved_ms': skipSavedMs,
        'trim_saved_ms': trimSavedMs,
        'updated_at': updatedAt,
      },
    ],
  });

  void seedEpisodeArchive(
    String userId, {
    required String feedUrl,
    required String guid,
    bool archived = true,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'episode_archive': [
      {
        'feed_url': feedUrl,
        'guid': guid,
        'archived': archived,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// An archive item as stored, null when the server has none.
  Map<String, Object?>? episodeArchive(
    String userId,
    String feedUrl,
    String guid,
  ) => _user(userId).archive['$feedUrl\n$guid']?.json;

  /// Seeds a smart list item as another device stored it. [definition] is
  /// stored as given (a newer app may add keys); the fake server refuses
  /// unknown keys only in requests, like the real one.
  void seedSmartList(
    String userId, {
    required String id,
    String name = 'Seeded',
    String colour = 'sky',
    required Map<String, Object?> definition,
    bool removed = false,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'smart_list': [
      {
        'id': id,
        'name': name,
        'colour': colour,
        'definition': definition,
        'removed': removed,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// A smart list item as stored, null when the server has none.
  Map<String, Object?>? smartList(String userId, String id) =>
      _user(userId).smartLists[id]?.json;

  /// Seeds a bookmark item as another device stored it.
  void seedBookmark(
    String userId, {
    required String id,
    String feedUrl = 'https://a.example.com/feed',
    String guid = 'ep-1',
    int positionMs = 1000,
    String note = '',
    int createdAt = 0,
    bool removed = false,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'bookmark': [
      {
        'id': id,
        'feed_url': feedUrl,
        'guid': guid,
        'position_ms': positionMs,
        'note': note,
        'created_at': createdAt,
        'removed': removed,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// Seeds a bookmark item as given, with no check (a newer app may store
  /// values this build refuses).
  void seedBookmarkRaw(String userId, Map<String, Object?> item) =>
      _store(userId, {
        'bookmark': [item],
      });

  /// A bookmark item as stored, null when the server has none.
  Map<String, Object?>? bookmark(String userId, String id) =>
      _user(userId).bookmarks[id]?.json;

  void seedHistory(
    String userId, {
    required String feedUrl,
    required String guid,
    required int listenedAt,
    String episodeTitle = 'Seeded episode',
    String podcastTitle = 'Seeded podcast',
    String imageUrl = '',
    String? enclosureUrl,
    int durationMs = 0,
    int? publishedAt,
    bool removed = false,
    int? updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'history': [
      {
        'feed_url': feedUrl,
        'guid': guid,
        'listened_at': listenedAt,
        'episode_title': episodeTitle,
        'podcast_title': podcastTitle,
        'image_url': imageUrl,
        'enclosure_url': enclosureUrl ?? 'https://cdn.example.com/$guid.mp3',
        'duration_ms': durationMs,
        'published_at': publishedAt,
        'removed': removed,
        'updated_at': updatedAt ?? listenedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// Whether this server stores the `episode_sort` kind and the
  /// `default_episode_sort` setting, and says so (`capabilities`). False plays
  /// a server from before D45: it ignores the kind (and keeps none), refuses
  /// the setting with a `400`, and advertises nothing. The kind and the setting
  /// it was sent anyway are counted in [unsupportedSortsReceived].
  bool supportsEpisodeSort = true;

  /// How many `episode_sort` items and `default_episode_sort` settings an old
  /// server (see [supportsEpisodeSort]) was sent: an app that waits for the
  /// capability sends none.
  int unsupportedSortsReceived = 0;

  /// Whether this server stores the `radio_favourite` kind and says so
  /// (`capabilities`). False plays a server from before live radio (or one
  /// rolled back): it ignores the kind, answers 200 and advertises nothing
  /// about it (what it stored stays stored). The items it was sent anyway are
  /// counted in [unsupportedRadioReceived].
  bool supportsRadioFavourite = true;

  /// How many `radio_favourite` items a server that does not support the kind
  /// was sent: an app that waits for the capability sends none.
  int unsupportedRadioReceived = 0;

  /// Whether this server stores the `last_station` setting and says so
  /// (`capabilities`). False plays a server from before it: it refuses the key
  /// with a `400` (the whole request fails) and advertises nothing about it.
  /// The settings it was sent anyway are counted in
  /// [unsupportedLastStationReceived].
  bool supportsLastStation = true;

  /// How many `last_station` settings a server that does not support it was
  /// sent: an app that waits for the capability sends none.
  int unsupportedLastStationReceived = 0;

  /// Stores [item] as it is, even a malformed one (a server from outside our
  /// contract): the answer carries it as such.
  void seedRawPodcastSettings(String userId, Map<String, Object?> item) =>
      _store(userId, {
        'podcast_settings': [item],
      });

  @override
  Future<SyncResponse> sync(String accessToken, SyncRequest request) async {
    if (!accessToken.startsWith('token-')) {
      throw const SyncException(SyncFailureKind.unauthorized);
    }
    final userId = accessToken.substring('token-'.length);
    final body =
        jsonDecode(jsonEncode(request.toJson())) as Map<String, Object?>;
    requests.add(body);
    events.add('sync');
    await onRequest?.call(body);
    duringRequest?.call();
    if (failures.isNotEmpty) throw failures.removeAt(0);

    final user = _user(userId);
    final changes = (body['changes'] as Map<String, Object?>?) ?? const {};
    if (!supportsEpisodeSort) {
      unsupportedSortsReceived +=
          ((changes['episode_sort'] as List?) ?? const []).length;
      // A server from before D45 refuses the setting it does not know.
      for (final s in (changes['settings'] as List?) ?? const []) {
        if ((s as Map)['key'] == 'default_episode_sort') {
          unsupportedSortsReceived++;
          throw const SyncException(SyncFailureKind.invalidRequest);
        }
      }
    }
    for (final s in (changes['settings'] as List?) ?? const []) {
      final item = s as Map;
      if (item['key'] != 'last_station') continue;
      if (!supportsLastStation) {
        unsupportedLastStationReceived++;
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
      if (!_validLastStation(item['value'])) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    if (!supportsRadioFavourite) {
      unsupportedRadioReceived +=
          ((changes['radio_favourite'] as List?) ?? const []).length;
    }
    var count = 0;
    for (final k in [
      'subscriptions',
      'episode_states',
      'settings',
      'podcast_settings',
      'history',
      'listening_stats',
      'episode_archive',
      'smart_list',
      'bookmark',
      'folder',
      'podcast_folder',
      'episode_sort',
      'radio_favourite',
      'generated_transcript',
    ]) {
      count += ((changes[k] as List?) ?? const []).length;
    }
    if (changes['queue'] != null) count++;
    if (count > 1000) {
      throw const SyncException(SyncFailureKind.invalidRequest);
    }
    final cursor = body['cursor'];
    var from = 0;
    if (cursor != null) {
      final parsed = cursor is String ? int.tryParse(cursor) : null;
      if (parsed == null || parsed < 0 || parsed > user.lastSeq) {
        throw const SyncException(SyncFailureKind.invalidCursor);
      }
      from = parsed;
    }
    for (final raw in (changes['smart_list'] as List?) ?? const []) {
      if (!_validSmartList(raw)) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    for (final raw in (changes['bookmark'] as List?) ?? const []) {
      if (!_validBookmark(raw)) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    for (final raw in (changes['folder'] as List?) ?? const []) {
      if (!_validFolder(raw)) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    for (final raw in (changes['podcast_folder'] as List?) ?? const []) {
      if (!_validPodcastFolder(raw)) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    for (final raw in (changes['episode_sort'] as List?) ?? const []) {
      if (supportsEpisodeSort && !_validEpisodeSort(raw)) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    for (final raw in (changes['radio_favourite'] as List?) ?? const []) {
      if (supportsRadioFavourite && !_validRadioFavourite(raw)) {
        throw const SyncException(SyncFailureKind.invalidRequest);
      }
    }
    _store(userId, changes);

    final items = <(int seq, String kind, Map<String, Object?> json)>[
      for (final e in user.subscriptions.values)
        if (e.seq > from) (e.seq, 'subscriptions', e.json),
      for (final e in user.states.values)
        if (e.seq > from) (e.seq, 'episode_states', e.json),
      if (user.queue case final q? when q.seq > from) (q.seq, 'queue', q.json),
      for (final e in user.settings.values)
        if (e.seq > from) (e.seq, 'settings', e.json),
      for (final e in user.podcastSettings.values)
        if (e.seq > from) (e.seq, 'podcast_settings', e.json),
      for (final e in user.history.values)
        if (e.seq > from) (e.seq, 'history', e.json),
      for (final e in user.stats.values)
        if (e.seq > from) (e.seq, 'listening_stats', e.json),
      for (final e in user.archive.values)
        if (e.seq > from) (e.seq, 'episode_archive', e.json),
      for (final e in user.smartLists.values)
        if (e.seq > from) (e.seq, 'smart_list', e.json),
      for (final e in user.bookmarks.values)
        if (e.seq > from) (e.seq, 'bookmark', e.json),
      for (final e in user.folders.values)
        if (e.seq > from) (e.seq, 'folder', e.json),
      for (final e in user.podcastFolders.values)
        if (e.seq > from) (e.seq, 'podcast_folder', e.json),
      // A server from before D45 (or one rolled back) does not list the kind;
      // what it stored stays stored.
      if (supportsEpisodeSort)
        for (final e in user.episodeSorts.values)
          if (e.seq > from) (e.seq, 'episode_sort', e.json),
      if (supportsRadioFavourite)
        for (final e in user.radioFavourites.values)
          if (e.seq > from) (e.seq, 'radio_favourite', e.json),
      for (final e in user.transcripts.values)
        if (e.seq > from) (e.seq, 'generated_transcript', e.json),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final page = items.take(pageSize).toList();
    final out = <String, Object?>{
      'subscriptions': <Object?>[],
      'episode_states': <Object?>[],
      'queue': null,
      'settings': <Object?>[],
      'podcast_settings': <Object?>[],
      'history': <Object?>[],
      'listening_stats': <Object?>[],
      'episode_archive': <Object?>[],
      'smart_list': <Object?>[],
      'bookmark': <Object?>[],
      'folder': <Object?>[],
      'podcast_folder': <Object?>[],
      if (supportsEpisodeSort) 'episode_sort': <Object?>[],
      if (supportsRadioFavourite) 'radio_favourite': <Object?>[],
      'generated_transcript': <Object?>[],
    };
    for (final (_, kind, json) in page) {
      if (kind == 'queue') {
        out['queue'] = json;
      } else {
        (out[kind]! as List<Object?>).add(json);
      }
    }
    final response = {
      'cursor': page.isEmpty ? '$from' : '${page.last.$1}',
      'server_time': (serverTimeOverride ?? _serverNow)(),
      'more': items.length > page.length,
      'changes': out,
      if (supportsEpisodeSort || supportsRadioFavourite || supportsLastStation)
        'capabilities': [
          if (supportsEpisodeSort) 'episode_sort',
          if (supportsRadioFavourite) 'radio_favourite',
          if (supportsLastStation) 'last_station',
        ],
    };
    return decodeSyncResponse(
      jsonDecode(jsonEncode(response)) as Map<String, Object?>,
    );
  }

  int _serverNow() => _clock().millisecondsSinceEpoch;

  void _store(String userId, Map<String, Object?> changes) {
    final user = _user(userId);
    final limit = _serverNow() + const Duration(minutes: 2).inMilliseconds;
    bool wins(Map<String, Object?> incoming, _Item? stored) {
      if (stored == null) return true;
      final a = (
        incoming['updated_at']! as int,
        incoming['device_id']! as String,
      );
      final b = (
        stored.json['updated_at']! as int,
        stored.json['device_id']! as String,
      );
      return a.$1 != b.$1 ? a.$1 > b.$1 : a.$2.compareTo(b.$2) > 0;
    }

    _Item? put(Map<String, Object?> item, _Item? old) {
      final json = Map<String, Object?>.of(item);
      if ((json['updated_at']! as int) > limit) {
        json['updated_at'] = _serverNow();
      }
      if (!wins(json, old)) return null;
      return _Item(json, ++user.lastSeq);
    }

    for (final raw in (changes['subscriptions'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final key = item['feed_url']! as String;
      final stored = put(item, user.subscriptions[key]);
      if (stored != null) user.subscriptions[key] = stored;
    }
    for (final raw in (changes['episode_states'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final key = '${item['feed_url']}\n${item['guid']}';
      final stored = put(item, user.states[key]);
      if (stored != null) user.states[key] = stored;
    }
    if (changes['queue'] case final Map<String, Object?> queue) {
      final stored = put(queue, user.queue);
      if (stored != null) user.queue = stored;
    }
    for (final raw in (changes['settings'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final key = item['key']! as String;
      final stored = put(item, user.settings[key]);
      if (stored != null) user.settings[key] = stored;
    }
    for (final raw in (changes['podcast_settings'] as List?) ?? const []) {
      final item = Map<String, Object?>.of(raw as Map<String, Object?>);
      if (!supportsEpisodeSort) item.remove('episode_sort');
      final key = item['feed_url']! as String;
      final stored = put(item, user.podcastSettings[key]);
      if (stored != null) user.podcastSettings[key] = stored;
    }
    for (final raw in (changes['history'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final key = '${item['feed_url']}\n${item['guid']}';
      final json = Map<String, Object?>.of(item);
      // The server clamps listened_at like updated_at (stored as the bound).
      if ((json['listened_at']! as int) > limit) {
        json['listened_at'] = limit;
      }
      final stored = put(json, user.history[key]);
      if (stored != null) user.history[key] = stored;
    }
    for (final raw in (changes['listening_stats'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final key = '${item['day']}\n${item['feed_url']}\n${item['device_id']}';
      final stored = put(item, user.stats[key]);
      if (stored != null) user.stats[key] = stored;
    }
    for (final raw in (changes['episode_archive'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final key = '${item['feed_url']}\n${item['guid']}';
      final stored = put(item, user.archive[key]);
      if (stored != null) user.archive[key] = stored;
    }
    for (final raw in (changes['smart_list'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final stored = put(item, user.smartLists[item['id']! as String]);
      if (stored != null) user.smartLists[item['id']! as String] = stored;
    }
    for (final raw in (changes['bookmark'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final stored = put(item, user.bookmarks[item['id']! as String]);
      if (stored != null) user.bookmarks[item['id']! as String] = stored;
    }
    for (final raw in (changes['folder'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final stored = put(item, user.folders[item['id']! as String]);
      if (stored != null) user.folders[item['id']! as String] = stored;
    }
    for (final raw in (changes['podcast_folder'] as List?) ?? const []) {
      final item = Map<String, Object?>.of(raw as Map<String, Object?>);
      // The server always sends the key: an omitted one is null.
      item.putIfAbsent('folder_id', () => null);
      final key = item['feed_url']! as String;
      final stored = put(item, user.podcastFolders[key]);
      if (stored != null) user.podcastFolders[key] = stored;
    }
    // A server from before D45 ignores the kind.
    for (final raw
        in supportsEpisodeSort
            ? (changes['episode_sort'] as List?) ?? const []
            : const []) {
      final item = Map<String, Object?>.of(raw as Map<String, Object?>);
      // The server always sends the key: an omitted one is null.
      item.putIfAbsent('sort', () => null);
      final key = item['feed_url']! as String;
      final stored = put(item, user.episodeSorts[key]);
      if (stored != null) user.episodeSorts[key] = stored;
    }
    // A server from before live radio ignores the kind.
    for (final raw
        in supportsRadioFavourite
            ? (changes['radio_favourite'] as List?) ?? const []
            : const []) {
      final item = Map<String, Object?>.of(raw as Map<String, Object?>);
      // The server always sends these keys: an omitted one is null.
      item.putIfAbsent('favicon', () => null);
      item.putIfAbsent('country_code', () => null);
      final key = item['station_id']! as String;
      final stored = put(item, user.radioFavourites[key]);
      if (stored != null) user.radioFavourites[key] = stored;
    }
    for (final raw in (changes['generated_transcript'] as List?) ?? const []) {
      final item = raw as Map<String, Object?>;
      final id = item['id']! as String;
      final stored = put(item, user.transcripts[id]);
      if (stored == null) continue;
      user.transcripts[id] = stored;
      // The winner decides the blob: a tombstone, or another hash, drops it.
      final blob = user.blobs[id];
      if (blob != null &&
          (stored.json['removed'] == true ||
              blob.sha256 != stored.json['sha256'])) {
        user.blobs.remove(id);
      }
    }
  }

  static final _uuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  /// The strict part of the real server's check of a folder: a lower-case
  /// UUID, a name of 1 to 40 characters without control characters, a known
  /// colour and icon, a position from 0 to 2^53-1.
  static bool _validFolder(Object? raw) {
    if (raw is! Map) return false;
    final id = raw['id'];
    final name = raw['name'];
    final position = raw['position'];
    return id is String &&
        _uuidPattern.hasMatch(id) &&
        name is String &&
        name.runes.isNotEmpty &&
        name.runes.length <= 40 &&
        !RegExp(r'[\u0000-\u001f\u007f-\u009f]').hasMatch(name) &&
        const {
          'mist',
          'sky',
          'sage',
          'sand',
          'rose',
          'violet',
        }.contains(raw['colour']) &&
        const {
          'folder',
          'star',
          'heart',
          'news',
          'tech',
          'sports',
          'music',
          'kids',
          'learn',
          'comedy',
        }.contains(raw['icon']) &&
        position is int &&
        position >= 0 &&
        position <= 9007199254740991 &&
        raw['removed'] is bool &&
        raw['updated_at'] is int &&
        raw['device_id'] is String &&
        (raw['device_id']! as String).isNotEmpty;
  }

  /// The strict part of the real server's check of a membership: an http(s)
  /// feed URL without credentials and a lower-case UUID or null (or absent).
  static bool _validPodcastFolder(Object? raw) {
    if (raw is! Map) return false;
    final feed = raw['feed_url'];
    final folder = raw['folder_id'];
    return feed is String &&
        RegExp(r'^https?://[^\s@]+$').hasMatch(feed) &&
        (folder == null ||
            (folder is String && _uuidPattern.hasMatch(folder))) &&
        raw['updated_at'] is int &&
        raw['device_id'] is String &&
        (raw['device_id']! as String).isNotEmpty;
  }

  static const _sorts = {'newest', 'oldest', 'longest', 'shortest'};

  /// The strict part of the real server's check of an episode sort: an
  /// http(s) feed URL without credentials and a known name or null.
  static bool _validEpisodeSort(Object? raw) {
    if (raw is! Map) return false;
    final feed = raw['feed_url'];
    final sort = raw['sort'];
    return feed is String &&
        RegExp(r'^https?://[^\s@]+$').hasMatch(feed) &&
        (sort == null || (sort is String && _sorts.contains(sort))) &&
        raw['updated_at'] is int &&
        raw['device_id'] is String &&
        (raw['device_id']! as String).isNotEmpty;
  }

  /// Seeds an episode sort item as another device stored it.
  void seedEpisodeSort(
    String userId, {
    required String feedUrl,
    String? sort,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'episode_sort': [
      {
        'feed_url': feedUrl,
        'sort': sort,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// Stores [item] as it is, even a malformed one (a server from outside our
  /// contract): the answer carries it as such.
  void seedRawEpisodeSort(String userId, Map<String, Object?> item) =>
      _store(userId, {
        'episode_sort': [item],
      });

  /// An episode sort item as stored, null when the server has none.
  Map<String, Object?>? episodeSort(String userId, String feedUrl) =>
      _user(userId).episodeSorts[feedUrl]?.json;

  /// The strict part of the real server's check of a favourite station: id
  /// and name of 1 to 128 and 1 to 200 characters, http(s) URLs without
  /// credentials, a null or upper-case two-letter country, at most ten
  /// languages, a position from 0 to 2^53-1, a flag and a stamp.
  /// The `last_station` value rules of the server: null, or a station with
  /// the limits of a favourite and `played_at`.
  static bool _validLastStation(Object? raw) {
    if (raw == null) return true;
    if (raw is! Map) return false;
    bool text(Object? v, int max) =>
        v is String && v.isNotEmpty && v.runes.length <= max;
    bool url(Object? v) =>
        v is String &&
        v.length <= 2048 &&
        (v.startsWith('http://') || v.startsWith('https://')) &&
        !v.contains('@');
    final languages = raw['languages'];
    final playedAt = raw['played_at'];
    return text(raw['id'], 128) &&
        text(raw['name'], 200) &&
        url(raw['stream_url']) &&
        (raw['favicon'] == null || url(raw['favicon'])) &&
        (raw['country_code'] == null ||
            RegExp(r'^[A-Z]{2}$').hasMatch('${raw['country_code']}')) &&
        languages is List &&
        languages.length <= 10 &&
        languages.every((l) => text(l, 32)) &&
        raw['hls'] is bool &&
        playedAt is int &&
        playedAt >= 0;
  }

  static bool _validRadioFavourite(Object? raw) {
    if (raw is! Map) return false;
    final id = raw['station_id'];
    final name = raw['name'];
    final stream = raw['stream_url'];
    final favicon = raw['favicon'];
    final country = raw['country_code'];
    final languages = raw['languages'];
    final position = raw['position'];
    final url = RegExp(r'^https?://[^\s@]+$');
    return id is String &&
        id.isNotEmpty &&
        id.runes.length <= 128 &&
        name is String &&
        name.isNotEmpty &&
        name.runes.length <= 200 &&
        stream is String &&
        stream.length <= 2048 &&
        url.hasMatch(stream) &&
        (favicon == null ||
            (favicon is String &&
                favicon.length <= 2048 &&
                url.hasMatch(favicon))) &&
        (country == null ||
            (country is String && RegExp(r'^[A-Z]{2}$').hasMatch(country))) &&
        languages is List &&
        languages.length <= 10 &&
        languages.every(
          (l) => l is String && l.isNotEmpty && l.runes.length <= 32,
        ) &&
        raw['hls'] is bool &&
        raw['removed'] is bool &&
        position is int &&
        position >= 0 &&
        position <= 9007199254740991 &&
        raw['updated_at'] is int &&
        raw['device_id'] is String &&
        (raw['device_id']! as String).isNotEmpty;
  }

  /// Seeds a favourite station item as another device stored it.
  void seedRadioFavourite(
    String userId, {
    required String stationId,
    String name = 'Seeded',
    String streamUrl = 'https://radio.example/seeded',
    String? favicon,
    String? countryCode,
    List<String> languages = const [],
    bool hls = false,
    int position = 0,
    bool removed = false,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'radio_favourite': [
      {
        'station_id': stationId,
        'name': name,
        'stream_url': streamUrl,
        'favicon': favicon,
        'country_code': countryCode,
        'languages': languages,
        'hls': hls,
        'position': position,
        'removed': removed,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// Stores [item] as it is, even a malformed one: the answer carries it.
  void seedRawRadioFavourite(String userId, Map<String, Object?> item) =>
      _store(userId, {
        'radio_favourite': [item],
      });

  /// A favourite station item as stored, null when the server has none.
  Map<String, Object?>? radioFavourite(String userId, String stationId) =>
      _user(userId).radioFavourites[stationId]?.json;

  /// Seeds a folder item as another device stored it.
  void seedFolder(
    String userId, {
    required String id,
    String name = 'Seeded',
    String colour = 'sky',
    String icon = 'folder',
    int position = 0,
    bool removed = false,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'folder': [
      {
        'id': id,
        'name': name,
        'colour': colour,
        'icon': icon,
        'position': position,
        'removed': removed,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// A folder item as stored, null when the server has none.
  Map<String, Object?>? folder(String userId, String id) =>
      _user(userId).folders[id]?.json;

  /// Seeds a membership item as another device stored it.
  void seedPodcastFolder(
    String userId, {
    required String feedUrl,
    String? folderId,
    required int updatedAt,
    String deviceId = 'other-device',
  }) => _store(userId, {
    'podcast_folder': [
      {
        'feed_url': feedUrl,
        'folder_id': folderId,
        'updated_at': updatedAt,
        'device_id': deviceId,
      },
    ],
  });

  /// A membership item as stored, null when the server has none.
  Map<String, Object?>? podcastFolder(String userId, String feedUrl) =>
      _user(userId).podcastFolders[feedUrl]?.json;

  /// The strict part of the real server's check: a lower-case UUID, an http(s)
  /// feed URL, a note of at most 1000 characters with no control character but
  /// LF, CR and tab, a position from 0 to 2^53-1, a non-empty device id.
  static bool _validBookmark(Object? raw) {
    if (raw is! Map) return false;
    final id = raw['id'];
    final note = raw['note'];
    final position = raw['position_ms'];
    final feed = raw['feed_url'];
    final device = raw['device_id'];
    return id is String &&
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(id) &&
        feed is String &&
        RegExp(r'^https?://[^\s@]+$').hasMatch(feed) &&
        raw['guid'] is String &&
        (raw['guid']! as String).isNotEmpty &&
        position is int &&
        position >= 0 &&
        position <= 9007199254740991 &&
        note is String &&
        note.runes.length <= 1000 &&
        !RegExp(r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]')
            .hasMatch(note) &&
        raw['created_at'] is int &&
        raw['removed'] is bool &&
        raw['updated_at'] is int &&
        device is String &&
        device.isNotEmpty;
  }

  static const _smartListKeys = {
    'podcasts',
    'states',
    'downloaded_only',
    'include_archived',
    'min_minutes',
    'max_minutes',
    'published_within_days',
    'include_words',
    'exclude_words',
    'sort',
    'limit',
    'auto_download',
    'keep',
    'notify_new',
  };

  /// The strict part of the real server's check: the 14 keys (and `folders`
  /// when present: 1 to 50 distinct UUIDs), a
  /// lower-case UUID, a name of 1 to 80 characters, a known colour.
  static bool _validSmartList(Object? raw) {
    if (raw is! Map) return false;
    final definition = raw['definition'];
    final id = raw['id'];
    final name = raw['name'];
    final folders = definition is Map ? definition['folders'] : null;
    final withFolders = definition is Map && definition.containsKey('folders');
    return definition is Map &&
        definition.length == _smartListKeys.length + (withFolders ? 1 : 0) &&
        definition.keys.every(
          (k) => _smartListKeys.contains(k) || k == 'folders',
        ) &&
        (!withFolders ||
            (folders is List &&
                folders.isNotEmpty &&
                folders.length <= 50 &&
                folders.toSet().length == folders.length &&
                folders.every(
                  (f) => f is String && _uuidPattern.hasMatch(f),
                ))) &&
        id is String &&
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(id) &&
        name is String &&
        name.runes.isNotEmpty &&
        name.runes.length <= 80 &&
        const {
          'mist',
          'sky',
          'sage',
          'sand',
          'rose',
          'violet',
        }.contains(raw['colour']);
  }
}

class _Item {
  _Item(this.json, this.seq);

  final Map<String, Object?> json;
  final int seq;
}

class _User {
  int lastSeq = 0;
  final subscriptions = <String, _Item>{};
  final states = <String, _Item>{};
  final settings = <String, _Item>{};
  final podcastSettings = <String, _Item>{};
  final history = <String, _Item>{};
  final stats = <String, _Item>{};
  final archive = <String, _Item>{};
  final smartLists = <String, _Item>{};
  final bookmarks = <String, _Item>{};
  final folders = <String, _Item>{};
  final podcastFolders = <String, _Item>{};
  final episodeSorts = <String, _Item>{};
  final radioFavourites = <String, _Item>{};
  final transcripts = <String, _Item>{};
  final blobs = <String, _Blob>{};
  _Item? queue;
}

class _Blob {
  _Blob(this.gzipped, this.sha256);

  final Uint8List gzipped;
  final String sha256;
}
