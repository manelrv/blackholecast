import '../../domain/download.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/feed_refresh.dart' show NewEpisode;
import '../../domain/smart_list_automation.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'app_database.dart';
import 'drift_folder_repository.dart';
import 'drift_smart_list_repository.dart';
import 'row_mapping.dart';

/// Everything the smart list automation reads, loaded in one go: the lists
/// that can be evaluated, the episodes of the subscribed podcasts, the states
/// that matter, the archive and the completed downloads.
class SmartListAutomationData {
  const SmartListAutomationData({
    required this.lists,
    required this.episodes,
    required this.states,
    required this.archived,
    required this.downloads,
    this.folderOf = const {},
  });

  /// Lists that are not deleted and whose stored definition can be read and
  /// passes the validation (an invalid list does nothing).
  final List<SmartList> lists;
  final List<SmartListEpisode> episodes;
  final Map<EpisodeRef, EpisodeState> states;
  final Set<EpisodeRef> archived;
  final List<EpisodeDownload> downloads;

  /// The folder of each podcast (normalized feed URL to the id of an existing
  /// folder), for the lists with a folder filter.
  final Map<String, String> folderOf;

  /// The lists with auto-download on.
  List<SmartList> get autoDownloadLists => [
    for (final l in lists)
      if (l.definition.autoDownload) l,
  ];

  /// [smartListAutoDownloadPicks] of [list] over this data.
  List<SmartListEpisode> picks(SmartList list, DateTime now) =>
      smartListAutoDownloadPicks(
        list,
        episodes: episodes,
        states: states,
        archived: archived,
        downloads: downloads,
        folderOf: folderOf,
        now: now,
      );

  /// The episodes kept by any auto-download list.
  Set<EpisodeRef> keptRefs(DateTime now) => smartListKeptRefs(
    lists,
    episodes: episodes,
    states: states,
    archived: archived,
    downloads: downloads,
    folderOf: folderOf,
    now: now,
  );

  /// [smartListNewCounts] over this data.
  List<SmartListNewCount> newCounts(Set<EpisodeRef> newRefs, DateTime now) =>
      smartListNewCounts(
        lists,
        newRefs,
        episodes: episodes,
        states: states,
        archived: archived,
        downloads: downloads,
        folderOf: folderOf,
        now: now,
      );
}

/// Loads the data of the smart lists' automation from [db] (reads only; call
/// it inside a transaction when the decision must be atomic). With
/// [onlyIf], lists are kept only when it returns true for them, and nothing
/// else is read when none is kept.
Future<SmartListAutomationData> loadSmartListAutomationData(
  AppDatabase db, {
  bool Function(SmartList list)? onlyIf,
}) async {
  final lists =
      [
        for (final row in await (db.select(
          db.smartLists,
        )..where((l) => l.removed.equals(false))).get())
          if (DriftSmartListRepository.fromRow(row) case final list?)
            if (list.isValid && (onlyIf?.call(list) ?? true)) list,
      ]..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
  if (lists.isEmpty) {
    return const SmartListAutomationData(
      lists: [],
      episodes: [],
      states: {},
      archived: {},
      downloads: [],
    );
  }
  final podcasts = await (db.select(
    db.podcasts,
  )..where((p) => p.removed.equals(false))).get();
  final byFeed = <String, List<EpisodeRow>>{};
  for (final e in await db.select(db.episodes).get()) {
    (byFeed[e.feedUrl] ??= []).add(e);
  }
  final episodes = [
    for (final p in podcasts)
      for (final e in byFeed[p.feedUrl] ?? const <EpisodeRow>[])
        SmartListEpisode(podcastFromRow(p, const []), episodeFromRow(e)),
  ];
  final states = <EpisodeRef, EpisodeState>{};
  for (final s in await db.select(db.episodeStates).get()) {
    states[EpisodeRef(Uri.parse(s.feedUrl), s.guid)] = EpisodeState(
      position: Duration(milliseconds: s.positionMs),
      played: s.played,
    );
  }
  final archived = {
    for (final a in await (db.select(
      db.episodeArchive,
    )..where((a) => a.archived.equals(true))).get())
      EpisodeRef(Uri.parse(a.feedUrl), a.guid),
  };
  final downloads = [
    for (final d in await (db.select(
      db.downloads,
    )..where((d) => d.state.equals(DownloadStatus.downloaded.name))).get())
      EpisodeDownload(
        feedUrl: normalizeFeedUrl(Uri.parse(d.feedUrl)),
        guid: d.guid,
        status: DownloadStatus.downloaded,
        bytes: d.bytes,
        totalBytes: d.total,
        createdAt: d.createdAt,
        completedAt: d.completedAt,
        auto: d.auto,
      ),
  ];
  return SmartListAutomationData(
    lists: lists,
    episodes: episodes,
    states: states,
    archived: archived,
    downloads: downloads,
    folderOf: await DriftFolderRepository.loadMemberships(db),
  );
}

/// How many of the [recent] new episodes entered each smart list with
/// `notify_new` on, read from [db] (the lists as stored now, evaluated over
/// everything the refresh stored). For the background refresh's notification.
Future<List<SmartListNewCount>> smartListNewCountsFromDatabase(
  AppDatabase db,
  List<NewEpisode> recent,
  DateTime now,
) async {
  final data = await loadSmartListAutomationData(
    db,
    onlyIf: (l) => l.definition.notifyNew,
  );
  return data.newCounts({
    for (final e in recent) EpisodeRef(e.feedUrl, e.episode.guid),
  }, now);
}
