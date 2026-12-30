import '../../domain/local_files.dart' show isLocalFeedUrl;

/// The kinds of item in `sync_outbox` (one per synced item type).
abstract final class SyncKind {
  /// Key: the normalized feed URL.
  static const subscription = 'subscription';

  /// Key: [episodeStateKey].
  static const episodeState = 'episode_state';

  /// Key: empty (the whole queue is one item).
  static const queue = 'queue';

  /// Key: the setting key, one of [SyncedSettings.keys].
  static const setting = 'setting';

  /// Key: the normalized feed URL.
  static const podcastSettings = 'podcast_settings';

  /// Key: [episodeStateKey] (feed URL and GUID of the episode).
  static const history = 'history';

  /// Key: [statsKey] (day, feed URL and device id of the counters).
  static const listeningStats = 'listening_stats';

  /// Key: [episodeStateKey] (feed URL and GUID of the episode).
  static const episodeArchive = 'episode_archive';

  /// Key: the list id (lower-case UUID).
  static const smartList = 'smart_list';

  /// Key: the bookmark id (lower-case UUID).
  static const bookmark = 'bookmark';

  /// Key: the folder id (lower-case UUID).
  static const folder = 'folder';

  /// Key: the normalized feed URL of the podcast.
  static const podcastFolder = 'podcast_folder';

  /// Key: the normalized feed URL of the podcast (D45).
  static const episodeSort = 'episode_sort';

  /// Key: the station id (live radio, D52).
  static const radioFavourite = 'radio_favourite';

  /// Key: the transcript id ([generatedTranscriptId]).
  static const generatedTranscript = 'generated_transcript';
}

/// `sync_outbox.item_key` of an episode state: feed URL, a line feed, GUID.
/// Neither part can hold a line feed in practice, and the pair stays
/// unambiguous because a normalized URL never contains one.
String episodeStateKey(String feedUrl, String guid) => '$feedUrl\n$guid';

/// `sync_outbox.item_key` of a listening statistics row: day, feed URL and
/// device id, each followed by a line feed except the last (see
/// [episodeStateKey]; a day and a device id never hold one).
String statsKey(String day, String feedUrl, String deviceId) =>
    '$day\n$feedUrl\n$deviceId';

/// Splits a [statsKey]; null when it is not one.
(String day, String feedUrl, String deviceId)? parseStatsKey(String key) {
  final first = key.indexOf('\n');
  final last = key.lastIndexOf('\n');
  if (first <= 0 || last <= first + 1 || last == key.length - 1) return null;
  return (
    key.substring(0, first),
    key.substring(first + 1, last),
    key.substring(last + 1),
  );
}

/// Splits an [episodeStateKey]; null when it is not one.
(String feedUrl, String guid)? parseEpisodeStateKey(String key) {
  final i = key.indexOf('\n');
  if (i <= 0 || i == key.length - 1) return null;
  return (key.substring(0, i), key.substring(i + 1));
}

/// Whether the outbox item [kind] / [itemKey] belongs to My files (I42, S4):
/// its feed URL is the reserved one (`isLocalFeedUrl`). Such an item never
/// syncs: every writer of `sync_outbox` (`AppDatabase.enqueueSync`, the full
/// snapshot, clearing the history) and the plan that builds requests ask this
/// one rule. Kinds whose key holds no feed URL are never local.
bool isLocalOnlySyncItem(String kind, String itemKey) {
  final feedUrl = switch (kind) {
    SyncKind.subscription ||
    SyncKind.podcastSettings ||
    SyncKind.podcastFolder ||
    SyncKind.episodeSort => itemKey,
    SyncKind.episodeState ||
    SyncKind.history ||
    SyncKind.episodeArchive => parseEpisodeStateKey(itemKey)?.$1,
    SyncKind.listeningStats => parseStatsKey(itemKey)?.$2,
    _ => null,
  };
  return isLocalFeedUrl(feedUrl);
}

/// Sync bookkeeping kept in the `settings` key/value table (device-local).
abstract final class SyncKeys {
  /// Prefix of the settings key that remembers the stamp bound an imported
  /// archive was clamped to (followed by the archive's SHA-256).
  static const importClampPrefix = 'import_clamp_';

  /// The opaque cursor of the last applied page; absent means "everything".
  static const cursor = 'sync_cursor';

  /// Median of the last [clockSamples] offsets (server minus local time, ms).
  static const clockOffsetMs = 'sync_clock_offset_ms';

  /// The last offsets, comma separated, newest last.
  static const clockSamples = 'sync_clock_samples';

  /// The user id the cursor belongs to.
  static const accountId = 'sync_account_id';

  /// The last `enqueued_at` handed out. Only ever grows (never derived from
  /// the rows left in the outbox, never reset), so a generation is never
  /// reused after a clean-up.
  static const outboxSeq = 'sync_outbox_seq';

  /// The last stamp (ms) this installation gave a synced change; the next one
  /// is at least one millisecond later.
  static const lastStamp = 'sync_last_stamp_ms';

  /// Local wall-clock time of the last successful sync, ms since the epoch.
  static const lastSyncedAt = 'sync_last_synced_at';

  /// Present once this build completed a run that started from a null cursor
  /// (L10): an older build advanced the account cursor past history items it
  /// could not store, so the first run of a build with history pulls
  /// everything again. Merging is idempotent. Never reset: it describes this
  /// installation's build, not an account.
  ///
  /// Its value is the kinds level the full pull covered: `1` history, `2`
  /// history and listening statistics, `3` also archived episodes, `4` also
  /// smart lists, `5` also bookmarks, `6` also the trim fields of
  /// `listening_stats` and `podcast_settings`, `7` also folders and podcast
  /// folders, `8` also `skip_sponsor_chapters` of `podcast_settings`, `9` also generated
  /// transcripts, `10` also the episode orders (`episode_sort`). A lower (or no) value pulls
  /// again once: an older build may also have moved the cursor past other
  /// devices' `listening_stats`, `episode_archive`, `smart_list`, `bookmark`,
  /// `folder` or `podcast_folder` rows (another device may have archived, made a
  /// list, bookmarked or filed a podcast in a folder before this one was
  /// upgraded), and a build before 6 dropped the trim fields of
  /// the stats and podcast settings rows it pulled.
  static const historyPulled = 'sync_history_full_pull_done';

  /// The level this build needs (see [historyPulled]).
  static const fullPullLevel = '10';

  /// Set while the full pull that a level bump started has not reached its
  /// last page: every pass until then applies in replay mode, even when it
  /// resumes from the stored cursor after a failure between pages.
  static const fullPullInProgress = 'sync_full_pull_in_progress';

  /// Set when a server that does not list the `episode_sort` capability
  /// answered after the full pull of level 10 was done (a rollback): it may
  /// have moved the cursor past episode orders it did not return. The first
  /// answer that lists the capability again lowers [historyPulled] so the next
  /// run pulls everything once more, and the replay that reaches its last page
  /// with the capability clears this.
  static const episodeSortGap = 'sync_episode_sort_gap';

  /// Set when a page of a replay (a full pull) came from a server that did not
  /// list the `episode_sort` capability: it may have left episode orders out,
  /// so the replay does not count as complete. The last page of the replay
  /// then lowers [historyPulled] so the next run replays again, and clears
  /// this.
  static const episodeSortReplayDirty = 'sync_episode_sort_replay_dirty';

  /// Present once a full pull (a replay) of this installation reached its last
  /// page with every page answered by a server that lists the `radio_favourite`
  /// capability, and no later answer lacked it (a rollback deletes it). A
  /// server without the capability does not return favourites and the cursor
  /// moves past those another device wrote (an older build of this app, or a
  /// server that was rolled back, never saw them), so the first answer that
  /// lists the capability while this is absent lowers [historyPulled] to `9`:
  /// the next run pulls everything once.
  static const radioPulled = 'sync_radio_favourite_pulled';

  /// Set when a page of a replay came from a server that did not list the
  /// `radio_favourite` capability: the replay does not count as complete, so
  /// its last page lowers [historyPulled] again instead of setting
  /// [radioPulled].
  static const radioReplayDirty = 'sync_radio_favourite_replay_dirty';
}

/// `settings` keys that never sync and belong to no other feature: they
/// describe this device only (see [SyncedSettings], which is the whole list of
/// what syncs).
abstract final class LocalSettings {
  /// Prefix of the keys that hold the transcript language chosen for a
  /// podcast (transcripts T2): `transcript_language:` plus the normalized feed
  /// URL, the value a language tag. A device preference, never synced.
  static const transcriptLanguagePrefix = 'transcript_language:';

  /// The last searches of the Search tab (S7): a JSON list of strings, most
  /// recent first, at most five. Never holds a URL (a private feed URL can
  /// carry a token) and is never in [SyncedSettings.keys].
  static const recentSearches = 'recent_searches';

  /// The appearance (S9): `system`, `dark` or `light`; anything else reads as
  /// `system`. A device preference, never in [SyncedSettings.keys].
  static const themeMode = 'theme_mode';

  /// The chosen theme (community themes, S6): the id of a bundled theme;
  /// anything else reads as `standard`. A device preference, never in
  /// [SyncedSettings.keys].
  static const themeId = 'theme_id';

  /// Silence trimming level (listen-better, S2): `off`, `light`, `medium` or
  /// `strong`; anything else reads as `off`. Device only until T3d syncs it.
  static const trimLevel = 'trim_level';

  /// Voice boost (S3): `true` or `false`; anything else reads as off. Device
  /// only until T3d syncs it.
  static const voiceBoost = 'voice_boost';

  /// The model the "Transcribe" action uses (on-device transcription, S2): a
  /// `TranscriptionModelId` name; anything else reads as `standard`. A device
  /// preference, never in [SyncedSettings.keys].
  static const transcriptionModel = 'transcription_model';

  /// Prefix of the keys that hold the measured speed of a transcription model
  /// on this device (android-transcription T3): plus the
  /// `TranscriptionModelId` name, the value the real-time factor (processing
  /// time / audio time) as a decimal. A device measurement, never synced.
  static const transcriptionSpeedPrefix = 'transcription_speed:';

  /// The general setting of automatic transcription (D35, S12): the time it
  /// was turned on, in UTC milliseconds; absent (or anything else) is off.
  /// Device only, never in [SyncedSettings.keys].
  static const autoTranscription = 'auto_transcription';

  /// How the My files list is ordered and grouped, and which groups are open
  /// (I42, S10, S12): one JSON object (`sort`, `group`, `expanded`); anything
  /// unreadable reads as the defaults. A device preference, never in
  /// [SyncedSettings.keys].
  static const myFilesView = 'my_files_view';

  /// The folder of the last file added to My files (I42, S17), a plain path:
  /// the desktop picker opens there. A device preference (a path names this
  /// device's folders), never in [SyncedSettings.keys].
  static const myFilesImportFolder = 'my_files_import_folder';

  /// The two automatic-deletion settings of My files (I42, S9): one JSON object
  /// (`played`, `unplayed`, enum names); anything unreadable or unknown reads
  /// as Never. A device preference, never in [SyncedSettings.keys].
  static const myFilesAutoDelete = 'my_files_auto_delete';

  /// What the device remembers per file for that deletion (I42, S9): one JSON
  /// object (`warned`: file id to the UTC milliseconds it entered "Will be
  /// deleted soon"; `kept`: the ids the user keeps). File ids of this device,
  /// so never in [SyncedSettings.keys].
  static const myFilesAutoDeleteMarks = 'my_files_auto_delete_marks';

  /// Written with the first clean marks row and never removed: "the marks row
  /// has existed". A missing marks row with this present means lost Keeps, not
  /// "never set up" (I42, S9). Device only, never in [SyncedSettings.keys].
  static const myFilesAutoDeleteMarksExisted =
      'my_files_auto_delete_marks_existed';

  /// The Android folder watched for new audio (I42, T7): a JSON object `{uri,
  /// name}`, the document tree URI the user chose and its display name. A
  /// device preference (a persisted permission names this device's storage),
  /// never in [SyncedSettings.keys].
  static const watchedFolder = 'watched_folder';

  /// The documents of each watched folder already handled (I42, T7): a JSON
  /// object `{treeUri: {documentId: lastModifiedMs}}`, so nothing is imported
  /// twice, even after the copy was deleted from My files. Never in
  /// [SyncedSettings.keys].
  static const watchedFolderImported = 'watched_folder_imported';

  /// Why the watched folder was turned off (a `WatchedFolderProblem` name),
  /// until the user chooses a folder again. Never in [SyncedSettings.keys].
  static const watchedFolderProblem = 'watched_folder_problem';

  /// The Library's podcast view: `folders` or `all`; anything else reads as
  /// `folders`. A device preference, never in [SyncedSettings.keys].
  static const libraryView = 'library_view';

  /// The sort of the Library's all-podcasts list (a `PodcastSort` name);
  /// anything else reads as the latest episode. Never in [SyncedSettings.keys].
  static const librarySort = 'library_sort';

  /// The podcast screen's tab (an `EpisodeFilter` name), one for every
  /// podcast; anything else reads as `unplayed`. Never in
  /// [SyncedSettings.keys].
  static const podcastFilter = 'podcast_filter';

  /// The device-only episode order the listener picked before D45 (an
  /// `EpisodeSort` name), one for every podcast. No longer written: the order
  /// is now per podcast (`podcast_playback_settings.episode_sort`) with the
  /// synced default [SyncedSettings.defaultEpisodeSort]. It is still read, when
  /// no default was chosen since, as that default, so an upgrade keeps the
  /// listener's choice; it is never rewritten or deleted. Never in
  /// [SyncedSettings.keys].
  static const podcastSort = 'podcast_sort';

  /// The podcast screen's "Show archived": `true`; anything else is off.
  /// Never in [SyncedSettings.keys].
  static const podcastShowArchived = 'podcast_show_archived';

  /// The normalized feed URL of History's podcast filter; absent shows every
  /// podcast. Never in [SyncedSettings.keys].
  static const historyFeed = 'history_feed';

  /// `true` while the server refused a transcript upload for the user's
  /// storage quota (D35): uploads wait until a transcript is deleted. Device
  /// state, cleared with the account and never in [SyncedSettings.keys].
  static const generatedTranscriptsQuotaFull =
      'generated_transcripts_quota_full';

  /// The shell's sidebar folded to the rail: `true`; anything else is
  /// expanded. Never in [SyncedSettings.keys].
  static const sidebarCollapsed = 'sidebar_collapsed';

  /// The first-run welcome was shown, skipped or finished, or was never
  /// needed (an existing user): `true`; anything else is not seen. Never in
  /// [SyncedSettings.keys]: each device decides for itself.
  static const welcomeSeen = 'welcome_seen';

  /// When the last foreground refresh of every feed that reached the network
  /// started (T3 of `odd/tasks/build-23.md`): an ISO 8601 UTC time. A cold
  /// start within `FeedRefreshController.staleAfter` of it does not refresh;
  /// anything unparsable reads as never. Never in [SyncedSettings.keys]: it is
  /// about this device's copy of the feeds.
  static const lastFullRefresh = 'last_full_refresh';

  /// The latest build whose what's-new was handled (shown, or recorded with
  /// nothing to show), as an integer. Never in [SyncedSettings.keys]: each
  /// device updates on its own.
  static const whatsNewBuild = 'whats_new_build';

  /// Prefix of the keys that hold the Discover cache (T5): `discover_cache:`
  /// plus a name, the value JSON text (trending, categories, podcasts by
  /// GUID). Everything in it comes from the directory; a device cache, never
  /// in [SyncedSettings.keys].
  static const discoverCachePrefix = 'discover_cache:';

  /// The last good list of server announcements (D53): JSON text, shown
  /// filtered by date on the device when the server cannot be reached. A
  /// device cache, never in [SyncedSettings.keys].
  static const announcementsCache = 'announcements_cache';

  /// The ids of the announcements the user closed (D53, S1): a JSON list of
  /// strings, device only and never synced; the server learns nothing about
  /// it. Never in [SyncedSettings.keys].
  static const announcementsDismissed = 'announcements_dismissed';
}

/// The playback settings that sync (D14): everything else in `settings`
/// stays on the device.
abstract final class SyncedSettings {
  static const speed = 'playback_speed';
  static const skipBack = 'skip_back_seconds';
  static const skipForward = 'skip_forward_seconds';
  static const autoplayQueue = 'autoplay_queue';
  static const continueWithPodcast = 'continue_with_podcast';
  static const headsetButtons = 'headset_buttons';

  /// The episode order of every episodic podcast without its own (D45).
  static const defaultEpisodeSort = 'default_episode_sort';

  static const keys = {
    speed,
    skipBack,
    skipForward,
    autoplayQueue,
    continueWithPodcast,
    headsetButtons,
    defaultEpisodeSort,
  };

  /// The station that played last (live radio D52, S4.8.1): synced, but kept
  /// out of [keys] because it is not a playback setting the user chose (the
  /// data export neither writes nor reads it). The stored value is JSON text:
  /// `null` (an episode played after it, or nothing) or the station.
  static const lastStation = 'last_station';

  /// Every key the sync engine sends and applies: [keys] and [lastStation].
  static const syncedKeys = {...keys, lastStation};
}
