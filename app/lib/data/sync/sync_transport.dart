import 'dart:typed_data';

import '../api/generated/exports.dart';

/// `POST /v1/sync` for one signed-in user. Failures are
/// [SyncException](../../domain/sync.dart)s; nothing from the request or the
/// answer is put in them.
abstract interface class SyncTransport {
  Future<SyncResponse> sync(String accessToken, SyncRequest request);
}

/// The bytes of a generated transcript (`PUT` and `GET /v1/transcripts/{id}`).
/// Failures are [SyncException](../../domain/sync.dart)s of a fixed kind
/// (`quotaExceeded`, `payloadTooLarge`, `notFound`, `unauthorized`, ...);
/// nothing from the request or the answer is put in them.
abstract interface class TranscriptTransport {
  /// Uploads [gzipped] (the compressed WebVTT) as the blob [id];
  /// [sha256] is the hash of the decompressed text.
  Future<void> putTranscript(
    String accessToken,
    String id,
    String sha256,
    Uint8List gzipped,
  );

  /// The compressed bytes of the blob [id] and the `X-Sha256` the server
  /// sent (null when it sent none).
  Future<({Uint8List gzipped, String? sha256})> getTranscript(
    String accessToken,
    String id,
  );
}

/// The entry of `capabilities` of a server that stores the episode order
/// (`episode_sort` of `podcast_settings` and the `default_episode_sort`
/// setting). A server from before it sends no list.
const episodeSortCapability = 'episode_sort';

/// Key put in `SyncPodcastSettings.additionalProperties` of a pulled (or
/// imported) item that carries no episode order: the key was missing or its
/// value is one this build does not know. Applying such an item keeps the
/// local order (S8(b)); an explicit null, which clears it, carries no marker.
/// The generated model cannot tell a missing key from a null one.
const episodeSortAbsentKey = '_episode_sort_absent';

/// The JSON of [request]. The generated model leaves a null `episode_sort`
/// out, but a missing key means "keep the stored order" to the server, so the
/// app writes the key on every podcast settings item: null is how it clears.
Map<String, Object?> encodeSyncRequest(SyncRequest request) {
  final json = request.toJson();
  final changes = json['changes'];
  if (changes is Map<String, Object?> &&
      changes['podcast_settings'] is List<Object?>) {
    json['changes'] = {
      ...changes,
      'podcast_settings': [
        for (final item in changes['podcast_settings']! as List<Object?>)
          if (item is Map<String, Object?>)
            {'episode_sort': null, ...item}
          else
            item,
      ],
    };
  }
  return json;
}

/// [item] with the episode order made safe to parse: a missing key or a value
/// this build does not know becomes "no order in this item" (see
/// [episodeSortAbsentKey]), so the item is applied with its other fields
/// rather than dropped (a dropped item is lost: the cursor moves past it).
Object? _withReadableSort(Object? item) {
  if (item is! Map<String, Object?>) return item;
  final sort = item['episode_sort'];
  final known =
      sort == null ||
      (sort is String &&
          SyncPodcastSettingsEpisodeSort.values.any((s) => s.value == sort));
  if (item.containsKey('episode_sort') && known) return item;
  return {...item, 'episode_sort': null, episodeSortAbsentKey: true};
}

/// A sync answer from its decoded JSON. The `podcast_settings`, `smart_list`,
/// `bookmark`, `folder`, `podcast_folder` and `generated_transcript` entries are decoded one by one: an entry that does not parse
/// (a fractional number where an integer is required, a wrong type, a colour,
/// icon or sort this build does not know) is dropped, so one bad item never rejects
/// the page and its valid siblings still apply. Every other part of the
/// answer is decoded strictly, as the generated models do.
SyncResponse decodeSyncResponse(Map<String, Object?> json) {
  final rawChanges = json['changes'];
  if (rawChanges is Map<String, Object?>) {
    var changes = rawChanges;
    final kept = <String, Object?>{};
    if (changes['podcast_settings'] case final List<Object?> items) {
      changes = {
        ...changes,
        'podcast_settings': [for (final i in items) _withReadableSort(i)],
      };
      json = {...json, 'changes': changes};
    }
    for (final (key, parses) in <(String, bool Function(Object?))>[
      ('podcast_settings', _parsesAsPodcastSettings),
      ('smart_list', _parsesAsSmartList),
      ('bookmark', _parsesAsBookmark),
      ('folder', _parsesAsFolder),
      ('podcast_folder', _parsesAsPodcastFolder),
      ('generated_transcript', _parsesAsGeneratedTranscript),
    ]) {
      if (changes[key] is List) {
        kept[key] = [
          for (final item in changes[key]! as List)
            if (parses(item)) item,
        ];
      }
    }
    if (kept.isNotEmpty) {
      json = {
        ...json,
        'changes': {...changes, ...kept},
      };
    }
  }
  return SyncResponse.fromJson(json);
}

bool _parsesAsPodcastSettings(Object? item) {
  try {
    SyncPodcastSettings.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}

bool _parsesAsSmartList(Object? item) {
  try {
    SyncSmartList.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}

bool _parsesAsBookmark(Object? item) {
  try {
    SyncBookmark.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}

bool _parsesAsFolder(Object? item) {
  try {
    SyncFolder.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}

bool _parsesAsPodcastFolder(Object? item) {
  try {
    SyncPodcastFolder.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}

bool _parsesAsGeneratedTranscript(Object? item) {
  try {
    SyncGeneratedTranscript.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}
