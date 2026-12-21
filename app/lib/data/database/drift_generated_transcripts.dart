import 'package:drift/drift.dart';

import '../../domain/generated_transcript_sync.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'app_database.dart';
import 'sync_keys.dart';

/// The sync metadata of the generated transcripts (D35, v18): a row per
/// episode in `generated_transcripts`, stamped (corrected clock, this
/// installation) and queued in the sync outbox in the same transaction as the
/// change, like every synced kind. Rows are never deleted: deleting a
/// transcript sets the `removed` tombstone. The files are the transcript
/// store's; this class never touches them.
class DriftGeneratedTranscripts
    implements GeneratedTranscriptLedger, GeneratedTranscriptSyncState {
  /// [platform] names the platform this device generates on (`macos`, `ios`,
  /// `android`, `windows` or `linux`; null when it cannot tell): recorded with
  /// every transcript generated here and sent with its item.
  DriftGeneratedTranscripts(
    this._db, {
    DateTime Function()? clock,
    this._platform,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final String? _platform;
  final DateTime Function() _clock;

  static const _quotaKey = LocalSettings.generatedTranscriptsQuotaFull;

  @override
  Future<void> recordSaved(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  }) => _record(feedUrl, guid, vtt, language, model, null, replace: true);

  @override
  Future<void> recordExisting(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
    DateTime? created,
  }) => _record(feedUrl, guid, vtt, language, model, created, replace: false);

  Future<void> _record(
    Uri feedUrl,
    String guid,
    Uint8List vtt,
    String? language,
    String? model,
    DateTime? created, {
    required bool replace,
  }) async {
    // The ledger exists to sync (and to count the server quota): a file of My
    // files keeps its transcript on the device only (S4).
    if (isLocalFeedUrl(feedUrl)) return;
    try {
      final feed = normalizeFeedUrl(feedUrl).toString();
      final id = generatedTranscriptId(feedUrl, guid);
      final deviceId = await _db.deviceId();
      await _db.transaction(() async {
        final stored = await (_db.select(
          _db.generatedTranscripts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (!replace && stored != null) return;
        final (stamp: at, time: now) = await _db.allocateStampAt(
          _clock(),
          after: stored?.updatedAt,
        );
        await _db
            .into(_db.generatedTranscripts)
            .insertOnConflictUpdate(
              GeneratedTranscriptsCompanion.insert(
                id: id,
                feedUrl: feed,
                guid: guid,
                language: Value(transcriptLabel(language, 16)),
                model: Value(transcriptLabel(model, 64)),
                size: vtt.length,
                sha256: transcriptSha256(vtt),
                createdAt: created?.toUtc() ?? now,
                updatedAt: at,
                deviceId: deviceId,
                originDeviceId: Value(deviceId),
                originPlatform: Value(_platform),
                downloaded: const Value(true),
                removed: const Value(false),
              ),
            );
        await _db.enqueueSync(SyncKind.generatedTranscript, id);
      });
    } catch (_) {
      // The file is kept; the next start records it again.
    }
  }

  @override
  Future<void> recordDeleted(Uri feedUrl, String guid) =>
      _tombstone([(feedUrl, guid)]);

  /// Tombstones the live rows of [episodes], one stamp each, in one
  /// transaction.
  Future<void> _tombstone(List<(Uri, String)> episodes) async {
    episodes = [
      for (final e in episodes)
        if (!isLocalFeedUrl(e.$1)) e,
    ];
    if (episodes.isEmpty) return;
    try {
      final deviceId = await _db.deviceId();
      await _db.transaction(() async {
        for (final (feedUrl, guid) in episodes) {
          final id = generatedTranscriptId(feedUrl, guid);
          final row = await (_db.select(
            _db.generatedTranscripts,
          )..where((t) => t.id.equals(id))).getSingleOrNull();
          if (row == null || row.removed) continue;
          final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
          await (_db.update(
            _db.generatedTranscripts,
          )..where((t) => t.id.equals(id))).write(
            GeneratedTranscriptsCompanion(
              removed: const Value(true),
              updatedAt: Value(at),
              deviceId: Value(deviceId),
              downloaded: const Value(false),
            ),
          );
          await _db.enqueueSync(SyncKind.generatedTranscript, id);
        }
      });
    } catch (_) {
      // The file is gone; nothing more can be done here.
    }
  }

  @override
  Future<void> recordAllDeleted(List<(Uri, String)> episodes) =>
      _tombstone(episodes);

  @override
  Future<Set<String>> recordedIds() async => {
    for (final r in await (_db.selectOnly(
      _db.generatedTranscripts,
    )..addColumns([_db.generatedTranscripts.id])).get())
      r.read(_db.generatedTranscripts.id)!,
  };

  @override
  Stream<bool> watchQuotaFull() =>
      (_db.select(_db.settings)..where((s) => s.key.equals(_quotaKey)))
          .watchSingleOrNull()
          .map((row) => row?.value == 'true')
          .distinct();

  @override
  Future<GeneratedTranscriptSyncInfo?> info(Uri feedUrl, String guid) async {
    final id = generatedTranscriptId(feedUrl, guid);
    final row = await (_db.select(
      _db.generatedTranscripts,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null || row.removed) return null;
    final own = await _db.deviceId();
    return GeneratedTranscriptSyncInfo(
      originDeviceId: row.originDeviceId,
      originPlatform: row.originPlatform,
      fromOtherDevice: row.originDeviceId != own,
      downloaded: row.downloaded,
    );
  }
}

extension TranscriptQuotaState on AppDatabase {
  /// Remembers that the server's transcript quota is full.
  Future<void> setTranscriptQuotaFull() =>
      into(settings).insertOnConflictUpdate(
        SettingsCompanion(
          key: const Value(LocalSettings.generatedTranscriptsQuotaFull),
          value: const Value('true'),
        ),
      );

  /// Forgets it: a transcript was deleted, uploads are tried again.
  Future<void> clearTranscriptQuotaFull() =>
      (delete(settings)..where(
            (s) => s.key.equals(LocalSettings.generatedTranscriptsQuotaFull),
          ))
          .go();

  Future<bool> transcriptQuotaFull() async =>
      (await (select(settings)..where(
                (s) =>
                    s.key.equals(LocalSettings.generatedTranscriptsQuotaFull),
              ))
              .getSingleOrNull())
          ?.value ==
      'true';
}
