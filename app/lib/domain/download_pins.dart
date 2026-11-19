import 'download_manager.dart' show DeletionReason;
import 'podcast_repository.dart' show normalizeFeedUrl;

/// The episodes the player holds (S11, S12) and the automatic deletions that
/// wait for them.
///
/// A pinned episode's download is never deleted automatically: the reasons for
/// deleting it are kept pending, per episode as a set of (attempt, reason),
/// and handed back by [unpin] to be evaluated again by the manager.
class DownloadPins {
  final _pinned = <(Uri, String)>{};
  final _pending = <(Uri, String), Set<(String, DeletionReason)>>{};

  (Uri, String) _key(Uri feedUrl, String guid) =>
      (normalizeFeedUrl(feedUrl), guid);

  bool isPinned(Uri feedUrl, String guid) =>
      _pinned.contains(_key(feedUrl, guid));

  void pin(Uri feedUrl, String guid) => _pinned.add(_key(feedUrl, guid));

  /// Releases the episode; returns the reasons that were waiting for it.
  Set<(String, DeletionReason)> unpin(Uri feedUrl, String guid) {
    final key = _key(feedUrl, guid);
    _pinned.remove(key);
    return _pending.remove(key) ?? const {};
  }

  /// Keeps [reasons] pending for when the episode is unpinned; they add to
  /// the ones already waiting (the same (attempt, reason) is kept once).
  void defer(Uri feedUrl, String guid, Set<(String, DeletionReason)> reasons) =>
      (_pending[_key(feedUrl, guid)] ??= {}).addAll(reasons);
}
