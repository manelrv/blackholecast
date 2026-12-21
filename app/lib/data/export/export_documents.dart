/// The JSON documents of the data export (T1 of `odd/tasks/data-export.md`).
///
/// Every document is a map ready for `jsonEncode`: `formatVersion`,
/// `exportedAt` and one list per data type. Field names, units and merge
/// stamps are documented in `export_readme.dart` (the README inside the ZIP)
/// and in `docs/architecture.md`, "Data export". Rows are read whole from the
/// database, tombstones included, because import (T2) needs the stamp of a
/// deletion to merge newest-wins. Only the fields named here leave the
/// database; device-local columns (refresh validators, credentials flag,
/// download state, sync bookkeeping) never do.
library;

import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../../domain/data_export.dart';
import '../../domain/generated_transcript_sync.dart' show generatedTranscriptId;
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../database/app_database.dart';
import '../database/drift_radio_favourites_repository.dart'
    show DriftRadioFavouritesRepository;
import '../database/sync_keys.dart';

/// ISO 8601 in UTC, milliseconds (`2026-11-01T10:00:00.123Z`).
String? _iso(DateTime? time) => time == null
    ? null
    : DateTime.fromMillisecondsSinceEpoch(
        time.millisecondsSinceEpoch,
        isUtc: true,
      ).toIso8601String();

Map<String, Object?> _doc(DateTime now, Map<String, Object?> body) => {
  'formatVersion': exportFormatVersion,
  'exportedAt': _iso(now),
  ...body,
};

/// [url] without `user:password@`. Feed URLs are stored normalized, which
/// already removes userinfo (`normalizeFeedUrl`), and may keep a token in the
/// path or query (the approved exception, D14); every other URL (images,
/// enclosures, a podcast's site) passes through here so a password someone's
/// feed put in one never leaves the device in an archive.
String stripUserInfo(String url) => url.replaceFirstMapped(
  RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*://)[^/?#]*@'),
  (m) => m.group(1)!,
);

/// The prefix of the identifier an export writes in place of a GUID that
/// embeds a password (S5 of `odd/tasks/data-export.md`); an import skips every
/// item whose GUID starts with it.
const redactedGuidPrefix = 'redacted:';

/// Whether [guid] is an http(s) URL with `user:password@` in it (a feed
/// without episode identifiers uses the audio URL as the GUID).
bool guidHasUserInfo(String guid) =>
    RegExp(r'^https?://[^/?#]*@', caseSensitive: false).hasMatch(guid);

/// Gives each GUID that embeds a password an opaque marker for one export:
/// `redacted:` and 128 random bits (never a hash of the GUID, which could be
/// guessed), one marker per `(feed URL, GUID)` and the same in every file of
/// the export, so the archive stays consistent and two identities that differ
/// only by their credentials stay two. The stored GUID is never changed. Also
/// counts the episodes whose data was actually written, by feed URL.
class GuidRedactions {
  GuidRedactions([Random? random]) : _random = random ?? Random.secure();

  final Random _random;
  final _markers = <(String, String), String>{};
  final _written = <String, Set<String>>{};

  /// The identifier to write for [guid] of [feedUrl]: [guid] itself, or its
  /// marker.
  String markerFor(String feedUrl, String guid) {
    if (!guidHasUserInfo(guid)) return guid;
    return _markers.putIfAbsent((feedUrl, guid), () {
      while (true) {
        final marker =
            '$redactedGuidPrefix${[for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
        if (!_markers.containsValue(marker)) return marker;
      }
    });
  }

  /// [markerFor], for a GUID that is written to the archive right now.
  String apply(String feedUrl, String guid) {
    final out = markerFor(feedUrl, guid);
    if (out != guid) _written.putIfAbsent(feedUrl, () => {}).add(guid);
    return out;
  }

  /// The data of the episode [guid] of [feedUrl] was written (a transcript
  /// that was added to the archive).
  void written(String feedUrl, String guid) {
    if (guidHasUserInfo(guid)) {
      _written.putIfAbsent(feedUrl, () => {}).add(guid);
    }
  }

  /// Episodes whose data was written, by feed URL.
  Map<String, int> get counts => {
    for (final e in _written.entries) e.key: e.value.length,
  };
}

Object? _decode(String json) {
  try {
    return jsonDecode(json);
  } on FormatException {
    return null;
  }
}

/// The documents by file name (every JSON file except the transcripts
/// index, which the writer builds from what it could add).
Future<Map<String, Map<String, Object?>>> buildExportDocuments(
  AppDatabase db,
  DateTime now, {
  GuidRedactions? redactions,
}) async {
  final redact = (redactions ?? GuidRedactions()).apply;
  final podcasts = await (db.select(
    db.podcasts,
  )..orderBy([(p) => OrderingTerm.asc(p.feedUrl)])).get();
  final titles = {
    for (final e in await db.select(db.episodes).get())
      (e.feedUrl, e.guid): e.title,
  };
  final states = {
    for (final s in await db.select(db.episodeStates).get())
      if (!isLocalFeedUrl(s.feedUrl)) (s.feedUrl, s.guid): s,
  };
  final archives = {
    for (final a in await db.select(db.episodeArchive).get())
      if (!isLocalFeedUrl(a.feedUrl)) (a.feedUrl, a.guid): a,
  };
  final episodeKeys = {...states.keys, ...archives.keys}.toList()
    ..sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });

  final history =
      await (db.select(db.listeningHistory)..orderBy([
              (h) => OrderingTerm.asc(h.feedUrl),
              (h) => OrderingTerm.asc(h.guid),
            ]))
            .get()
        // My files stay on the device (S4 of `odd/tasks/i42-local-audio.md`):
        // an archive imported elsewhere would name files that are not there.
        ..removeWhere((h) => isLocalFeedUrl(h.feedUrl));
  final stats =
      await (db.select(db.listeningStats)..orderBy([
              (s) => OrderingTerm.asc(s.day),
              (s) => OrderingTerm.asc(s.feedUrl),
              (s) => OrderingTerm.asc(s.deviceId),
            ]))
            .get()
        ..removeWhere((s) => isLocalFeedUrl(s.feedUrl));
  final bookmarks = await (db.select(
    db.bookmarks,
  )..orderBy([(b) => OrderingTerm.asc(b.id)])).get();
  final queueItems = await (db.select(
    db.queueItems,
  )..orderBy([(q) => OrderingTerm.asc(q.position)])).get();
  final queueMeta = await (db.select(
    db.queueMeta,
  )..where((q) => q.id.equals(1))).getSingleOrNull();
  final lists = await (db.select(
    db.smartLists,
  )..orderBy([(l) => OrderingTerm.asc(l.id)])).get();
  final folders =
      await (db.select(db.folders)..orderBy([
            (f) => OrderingTerm.asc(f.position),
            (f) => OrderingTerm.asc(f.id),
          ]))
          .get();
  final members = await (db.select(
    db.podcastFolders,
  )..orderBy([(m) => OrderingTerm.asc(m.feedUrl)])).get();
  final episodeSorts = await (db.select(
    db.podcastEpisodeSorts,
  )..orderBy([(e) => OrderingTerm.asc(e.feedUrl)])).get();
  final radioFavourites =
      await (db.select(db.radioFavourites)..orderBy([
            (f) => OrderingTerm.asc(f.position),
            (f) => OrderingTerm.asc(f.stationId),
          ]))
          .get();
  final stampsByKey = {
    for (final row in await db.select(db.settingStamps).get()) row.key: row,
  };
  final settings =
      await (db.select(db.settings)
            ..where((row) => row.key.isIn(SyncedSettings.keys))
            ..orderBy([(row) => OrderingTerm.asc(row.key)]))
          .get();
  final podcastSettings = await (db.select(
    db.podcastPlaybackSettings,
  )..orderBy([(p) => OrderingTerm.asc(p.feedUrl)])).get();

  // My files stay on the device (S4 of `odd/tasks/i42-local-audio.md`): every
  // section with a feed URL drops the reserved one, by the same rule the sync
  // outbox uses. Sections read above (episodes, history, stats) filter where
  // they are read.
  bookmarks.removeWhere((b) => isLocalFeedUrl(b.feedUrl));
  queueItems.removeWhere((q) => isLocalFeedUrl(q.feedUrl));
  members.removeWhere(
    (m) => isLocalOnlySyncItem(SyncKind.podcastFolder, m.feedUrl),
  );
  episodeSorts.removeWhere(
    (e) => isLocalOnlySyncItem(SyncKind.episodeSort, e.feedUrl),
  );
  podcastSettings.removeWhere(
    (p) => isLocalOnlySyncItem(SyncKind.podcastSettings, p.feedUrl),
  );

  return {
    'subscriptions.json': _doc(now, {
      'subscriptions': [
        for (final p in podcasts)
          {
            'feedUrl': p.feedUrl,
            'title': p.title,
            'addedAt': _iso(p.addedAt),
            'removed': p.removed,
            'updatedAt': _iso(p.updatedAt),
            'deviceId': p.deviceId,
          },
      ],
    }),
    'episodes.json': _doc(now, {
      'episodes': [
        for (final k in episodeKeys)
          {
            'feedUrl': k.$1,
            'guid': redact(k.$1, k.$2),
            'title': titles[k],
            'played': states[k]?.played ?? false,
            'playedAt': _iso(states[k]?.playedAt),
            'positionMs': states[k]?.positionMs ?? 0,
            'updatedAt': _iso(states[k]?.updatedAt),
            'deviceId': states[k]?.deviceId,
            'archived': archives[k]?.archived,
            'archivedUpdatedAt': _iso(archives[k]?.updatedAt),
            'archivedDeviceId': archives[k]?.deviceId,
          },
      ],
    }),
    'history.json': _doc(now, {
      'history': [
        for (final h in history)
          {
            'feedUrl': h.feedUrl,
            'guid': redact(h.feedUrl, h.guid),
            'listenedAt': _iso(h.listenedAt),
            'episodeTitle': h.episodeTitle,
            'podcastTitle': h.podcastTitle,
            'imageUrl': stripUserInfo(h.imageUrl),
            'enclosureUrl': stripUserInfo(h.enclosureUrl),
            'durationMs': h.durationMs,
            'publishedAt': _iso(h.publishedAt),
            'removed': h.removed,
            'updatedAt': _iso(h.updatedAt),
            'deviceId': h.deviceId,
          },
      ],
    }),
    'stats.json': _doc(now, {
      'stats': [
        for (final s in stats)
          {
            'day': s.day,
            'feedUrl': s.feedUrl,
            'deviceId': s.deviceId,
            'listenedMs': s.listenedMs,
            'speedSavedMs': s.speedSavedMs,
            'skipSavedMs': s.skipSavedMs,
            'trimSavedMs': s.trimSavedMs,
            'updatedAt': _iso(s.updatedAt),
          },
      ],
    }),
    'bookmarks.json': _doc(now, {
      'bookmarks': [
        for (final b in bookmarks)
          {
            'id': b.id,
            'feedUrl': b.feedUrl,
            'guid': redact(b.feedUrl, b.guid),
            'positionMs': b.positionMs,
            'note': b.note,
            'createdAt': _iso(b.createdAt),
            'removed': b.removed,
            'updatedAt': _iso(b.updatedAt),
            'deviceId': b.deviceId,
          },
      ],
    }),
    'queue.json': _doc(now, {
      'updatedAt': _iso(queueMeta?.updatedAt),
      'deviceId': queueMeta?.deviceId,
      'items': [
        // The positions of the projected queue (My files left out): what a
        // local-only edit does not change.
        for (final (i, q) in queueItems.indexed)
          {
            'feedUrl': q.feedUrl,
            'guid': redact(q.feedUrl, q.guid),
            'position': i,
            'addedAt': _iso(q.addedAt),
          },
      ],
    }),
    'lists.json': _doc(now, {
      'lists': [
        for (final l in lists)
          {
            'id': l.id,
            'name': l.name,
            'colour': l.colour,
            'definition': _decode(l.definitionJson),
            'removed': l.removed,
            'updatedAt': _iso(l.updatedAt),
            'deviceId': l.deviceId,
          },
      ],
    }),
    'folders.json': _doc(now, {
      'folders': [
        for (final f in folders)
          {
            'id': f.id,
            'name': f.name,
            'colour': f.colour,
            'icon': f.icon,
            'position': f.position,
            'removed': f.removed,
            'updatedAt': _iso(f.updatedAt),
            'deviceId': f.deviceId,
          },
      ],
      'podcastFolders': [
        for (final m in members)
          {
            'feedUrl': m.feedUrl,
            'folderId': m.folderId,
            'updatedAt': _iso(m.updatedAt),
            'deviceId': m.deviceId,
          },
      ],
    }),
    // The favourite radio stations (D52), tombstones included, with the
    // snapshot of each station.
    'radio.json': _doc(now, {
      'radioFavourites': [
        for (final f in radioFavourites)
          {
            'stationId': f.stationId,
            'name': f.name,
            'streamUrl': stripUserInfo(f.streamUrl),
            'favicon': f.favicon == null ? null : stripUserInfo(f.favicon!),
            'countryCode': f.countryCode,
            'languages':
                DriftRadioFavouritesRepository.decodeLanguages(f.languages) ??
                const <String>[],
            'hls': f.hls,
            'position': f.position,
            'removed': f.removed,
            'updatedAt': _iso(f.updatedAt),
            'deviceId': f.deviceId,
          },
      ],
    }),
    'settings.json': _doc(now, {
      'settings': [
        for (final row in settings)
          {
            'key': row.key,
            'value': row.value,
            'updatedAt': _iso(stampsByKey[row.key]?.updatedAt),
            'deviceId': stampsByKey[row.key]?.deviceId,
          },
      ],
      'podcastSettings': [
        for (final p in podcastSettings)
          {
            'feedUrl': p.feedUrl,
            'speed': p.speed,
            'skipIntroSeconds': p.skipIntroSeconds,
            'skipOutroSeconds': p.skipOutroSeconds,
            'trimLevel': p.trimLevel,
            'voiceBoost': p.voiceBoost,
            'skipSponsorChapters': p.skipSponsorChapters,
            'autoTranscribe': p.autoTranscribe,
            'updatedAt': _iso(p.updatedAt),
            'deviceId': p.deviceId,
          },
      ],
      // The episode order of each podcast (D45), with its own stamp; null is
      // "back to the default order".
      'episodeSorts': [
        for (final e in episodeSorts)
          {
            'feedUrl': e.feedUrl,
            'sort': e.sort,
            'updatedAt': _iso(e.updatedAt),
            'deviceId': e.deviceId,
          },
      ],
    }),
  };
}

/// The transcripts index document (written after the files, from the ones
/// that were added). [entries] are the index rows, in JSON shape.
Map<String, Object?> transcriptsIndexDocument(
  DateTime now,
  List<Map<String, Object?>> entries,
) => _doc(now, {'transcripts': entries});

/// One row of the transcripts index, for a stored generated transcript. A
/// GUID that embeds a password is written without it, and the file is named
/// by the id of that episode identity, so the archive stays self-consistent
/// (the import checks the id against the feed URL and GUID).
Map<String, Object?> transcriptIndexEntry(
  GeneratedTranscriptRow r, [
  GuidRedactions? redactions,
]) {
  final guid = (redactions ?? GuidRedactions()).markerFor(r.feedUrl, r.guid);
  final id = guid == r.guid
      ? r.id
      : generatedTranscriptId(Uri.parse(r.feedUrl), guid);
  return {
    'file': 'transcripts/$id.vtt',
    'feedUrl': r.feedUrl,
    'guid': guid,
    'language': r.language,
    'model': r.model,
    'size': r.size,
    'sha256': r.sha256,
    'createdAt': _iso(r.createdAt),
    'updatedAt': _iso(r.updatedAt),
    'deviceId': r.deviceId,
  };
}
