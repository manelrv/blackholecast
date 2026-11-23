import 'dart:async';

import 'package:drift/drift.dart';

import '../../domain/episode_state_repository.dart';
import '../../domain/podcast_repository.dart';
import 'app_database.dart';
import 'sync_keys.dart';

/// [EpisodeStateRepository] on the device database. Every write stamps
/// `updated_at` (UTC, from [clock] plus the learned server clock offset) and
/// the installation's `device_id`, and records the episode in the sync outbox
/// in the same transaction.
class DriftEpisodeStateRepository implements EpisodeStateRepository {
  DriftEpisodeStateRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  final _played = StreamController<EpisodeRef>.broadcast();

  @override
  Stream<EpisodeRef> get playedEvents => _played.stream;

  String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async {
    final key = _key(feedUrl);
    final row =
        await (_db.select(_db.episodeStates)
              ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
            .getSingleOrNull();
    if (row == null) return const EpisodeState();
    return EpisodeState(
      position: Duration(milliseconds: row.positionMs),
      played: row.played,
      playedAt: row.playedAt?.toUtc(),
    );
  }

  @override
  Stream<Map<String, EpisodeState>> watchPodcast(Uri feedUrl) {
    final key = _key(feedUrl);
    final query = _db.select(_db.episodeStates)
      ..where((s) => s.feedUrl.equals(key));
    return query.watch().map(
      (rows) => {
        for (final row in rows)
          row.guid: EpisodeState(
            position: Duration(milliseconds: row.positionMs),
            played: row.played,
            playedAt: row.playedAt?.toUtc(),
          ),
      },
    );
  }

  @override
  Future<void> savePosition(Uri feedUrl, String guid, Duration position) async {
    final ms = position.isNegative ? 0 : position.inMilliseconds;
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    await _db.transaction(() async {
      final now = await _db.allocateStamp(_clock());
      await _db
          .into(_db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: key,
              guid: guid,
              positionMs: Value(ms),
              updatedAt: now,
              deviceId: deviceId,
            ),
            onConflict: DoUpdate(
              (old) => EpisodeStatesCompanion(
                positionMs: Value(ms),
                updatedAt: Value(now),
                deviceId: Value(deviceId),
              ),
            ),
          );
      await _db.enqueueSync(SyncKind.episodeState, episodeStateKey(key, guid));
    });
  }

  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async {
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    final transition = await _db.transaction(() async {
      final now = await _db.allocateStamp(_clock());
      final before =
          await (_db.select(_db.episodeStates)
                ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
              .getSingleOrNull();
      await _db
          .into(_db.episodeStates)
          .insertOnConflictUpdate(
            EpisodeStatesCompanion.insert(
              feedUrl: key,
              guid: guid,
              positionMs: const Value(0),
              played: const Value(true),
              playedAt: Value(now),
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.episodeState, episodeStateKey(key, guid));
      return before?.played != true;
    });
    // After the commit, and only for a real change to played.
    if (transition) _played.add(EpisodeRef(feedUrl, guid));
  }
}
