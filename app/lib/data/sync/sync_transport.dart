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

/// The entry of `capabilities` of a server that stores the episode order (the
/// `episode_sort` kind and the `default_episode_sort` setting). A server from
/// before it sends no list, and the app sends it neither of them.
const episodeSortCapability = 'episode_sort';

/// The entry of `capabilities` of a server that stores the favourite radio
/// stations (the `radio_favourite` kind). A server from before it sends no such
/// entry, ignores the kind and answers 200, so the app sends it none.
const radioFavouriteCapability = 'radio_favourite';

/// The entry of `capabilities` of a server that stores the `last_station`
/// setting. A server from before it refuses the key (and with it the whole
/// request), so the app sends it only after an answer that lists this.
const lastStationCapability = 'last_station';

/// A sync answer from its decoded JSON. The `podcast_settings`, `smart_list`,
/// `bookmark`, `folder`, `podcast_folder`, `episode_sort`, `radio_favourite` and `generated_transcript` entries are decoded one by one: an entry that does not parse
/// (a fractional number where an integer is required, a wrong type, a colour,
/// icon or sort this build does not know) is dropped, so one bad item never rejects
/// the page and its valid siblings still apply. Every other part of the
/// answer is decoded strictly, as the generated models do.
SyncResponse decodeSyncResponse(Map<String, Object?> json) {
  final changes = json['changes'];
  if (changes is Map<String, Object?>) {
    final kept = <String, Object?>{};
    for (final (key, parses) in <(String, bool Function(Object?))>[
      ('podcast_settings', _parsesAsPodcastSettings),
      ('smart_list', _parsesAsSmartList),
      ('bookmark', _parsesAsBookmark),
      ('folder', _parsesAsFolder),
      ('podcast_folder', _parsesAsPodcastFolder),
      ('episode_sort', _parsesAsEpisodeSort),
      ('radio_favourite', _parsesAsRadioFavourite),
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

bool _parsesAsEpisodeSort(Object? item) {
  try {
    SyncEpisodeSort.fromJson(item! as Map<String, Object?>);
    return true;
  } catch (_) {
    return false;
  }
}

bool _parsesAsRadioFavourite(Object? item) {
  try {
    SyncRadioFavourite.fromJson(item! as Map<String, Object?>);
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
