import '../api/generated/exports.dart';

/// `POST /v1/sync` for one signed-in user. Failures are
/// [SyncException](../../domain/sync.dart)s; nothing from the request or the
/// answer is put in them.
abstract interface class SyncTransport {
  Future<SyncResponse> sync(String accessToken, SyncRequest request);
}

/// A sync answer from its decoded JSON. The `podcast_settings`, `smart_list`,
/// `bookmark`, `folder` and `podcast_folder` entries are decoded one by one: an entry that does not parse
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
