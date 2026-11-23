import '../api/generated/exports.dart';

/// `POST /v1/sync` for one signed-in user. Failures are
/// [SyncException](../../domain/sync.dart)s; nothing from the request or the
/// answer is put in them.
abstract interface class SyncTransport {
  Future<SyncResponse> sync(String accessToken, SyncRequest request);
}

/// A sync answer from its decoded JSON. The `podcast_settings` entries are
/// decoded one by one: an entry that does not parse (a fractional number
/// where an integer is required, a wrong type) is dropped, so one bad item
/// never rejects the page and its valid siblings still apply. Every other
/// part of the answer is decoded strictly, as the generated models do.
SyncResponse decodeSyncResponse(Map<String, Object?> json) {
  final changes = json['changes'];
  if (changes is Map<String, Object?> && changes['podcast_settings'] is List) {
    final kept = [
      for (final item in changes['podcast_settings']! as List)
        if (_parsesAsPodcastSettings(item)) item,
    ];
    json = {
      ...json,
      'changes': {...changes, 'podcast_settings': kept},
    };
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
